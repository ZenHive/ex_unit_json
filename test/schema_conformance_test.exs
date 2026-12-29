defmodule ExUnitJSON.SchemaConformanceTest do
  @moduledoc """
  Validates real `mix test.json` output against the shipped `priv/schemas/v1.json`.

  Every scenario is one subprocess run. Its stdout (or `--output` file) is decoded
  as is: anything besides the results on stdout fails the decoding.
  """

  use ExUnit.Case, async: false

  alias ExJsonSchema.Validator

  @moduletag :integration

  @root Path.expand("..", __DIR__)
  @coverage_app Path.join(@root, "test_apps/coverage_app")
  @umbrella_app Path.join(@root, "test_apps/umbrella_app")
  @schema_path "priv/schemas/v1.json"
  @schema @root |> Path.join(@schema_path) |> File.read!() |> JSON.decode!()

  @green """
  defmodule ConformanceGreenTest do
    use ExUnit.Case

    @tag owner: nil, day: ~D[2024-01-01], nested: %{list: [1, :two, 3.5], on: true}
    test "passes", do: assert(true)

    @tag :skip
    test "skipped", do: flunk("not run")

    @tag :slow
    test "excluded", do: flunk("not run")
  end
  """

  @failing """
  defmodule ConformanceFailingTest do
    use ExUnit.Case

    test "assertion", do: assert(Enum.count([1]) == 2)
    test "nil operand", do: assert(List.first([]) == 1)
    test "flunk", do: flunk("credentials missing")
    test "error", do: _ = String.to_integer("x")
    test "exit", do: exit(:stop)
    test "throw", do: throw(:ball)

    test "linked exit" do
      spawn_link(fn -> exit(:boom) end)
      receive do: (:never -> :ok)
    end
  end

  defmodule ConformanceSetupAllTest do
    use ExUnit.Case, parameterize: [%{n: 1}, %{n: 2}]

    setup_all %{n: n}, do: if(n == 2, do: raise("setup_all failed\\nwith details"), else: :ok)
    test "variant", do: assert(true)
  end
  """

  # The retry is the only run started with --failed.
  @flaky """
  defmodule ConformanceFlakyTest do
    use ExUnit.Case

    test "heals", do: assert("--failed" in System.argv())
  end

  defmodule ConformanceFlakySetupAllTest do
    use ExUnit.Case, parameterize: [%{n: 1}]

    setup_all do
      assert "--failed" in System.argv()
      :ok
    end

    test "heals with its module", do: assert(true)
  end
  """

  @traced """
  defmodule ConformanceTraceTest do
    use ExUnit.Case

    setup {ExUnitJSON.Trace, :setup}

    @tag trace_messages: true
    test "mailboxes" do
      parent = self()

      for name <- [nil, :conformance_inbox] do
        child =
          spawn(fn ->
            if name, do: Process.register(self(), name)
            send(parent, :ready)
            receive do: (:never -> :ok)
          end)

        assert_receive :ready
        send(child, {:pending, name})
      end

      flunk("traced")
    end

    @tag trace_messages: 5
    test "evictions" do
      for n <- 1..20, do: send(self(), n)
      flunk("traced")
    end

    @tag trace_messages: true
    test "event budget" do
      for n <- 1..5_000, do: send(self(), n)
      flunk("traced")
    end

    @tag trace_messages: true
    test "passes", do: send(self(), :discarded)
  end
  """

  @on_exit """
  defmodule ConformanceOnExitTest do
    use ExUnit.Case

    setup_all do
      on_exit(fn -> raise "on_exit failed" end)
    end

    test "passes", do: assert(true)
  end
  """

  # {scenario, fixture, args, expected exit status}, run in this order: `hint`
  # needs the failures manifest left behind by the run before it.
  @scenarios [
    {:green, :green, ["--all", "--exclude", "slow"], 0},
    {:default, :green, ["--exclude", "slow"], 0},
    {:failing, :failing, ["--quiet", "--all", "--no-retry"], 2},
    {:hint, nil, ["--quiet", "--no-retry"], 0},
    {:confirmed, :failing, ["--quiet"], 2},
    {:flaky, :flaky, ["--quiet", "--all"], 0},
    {:filtered, :failing, ["--quiet", "--filter-out", "credentials"], 2},
    {:error_groups, :failing, ["--quiet", "--group-by-error"], 2},
    {:first_failure, :failing, ["--quiet", "--first-failure"], 2},
    {:truncated, :failing, ["--quiet", "--max-failures", "1"], 2},
    {:summary_only, :failing, ["--quiet", "--summary-only"], 2},
    {:on_exit, :on_exit, ["--quiet", "--no-retry"], 2},
    {:trace, :traced, ["--quiet", "--all", "--no-retry"], 2},
    {:coverage, :green, ["--quiet", "--exclude", "slow", "--cover"], 0},
    {:no_suite, nil, ["--quiet", "test/missing_test.exs"], 1}
  ]

  @compact_scenarios [
    {:compact, :failing, ["--quiet", "--compact", "--all", "--filter-out", "credentials"], 2},
    {:compact_green, :green, ["--compact", "--all", "--exclude", "slow"], 0},
    {:compact_on_exit, :on_exit, ["--quiet", "--compact"], 2},
    {:compact_summary_only, :failing, ["--quiet", "--compact", "--summary-only"], 2}
  ]

  setup_all do
    # ExUnit's :tmp_dir is per test, but all tests share these runs.
    suffix = Base.url_encode64(:rand.bytes(12))
    tmp_dir = Path.join(System.tmp_dir!(), "ex_unit_json_schema_#{System.pid()}_#{suffix}")
    File.mkdir!(tmp_dir)
    on_exit(fn -> File.rm_rf!(tmp_dir) end)

    fixtures =
      for {name, source} <- [green: @green, failing: @failing, flaky: @flaky, traced: @traced, on_exit: @on_exit],
          into: %{nil => []} do
        path = Path.join(tmp_dir, "#{name}_test.exs")
        File.write!(path, source)
        {name, [path]}
      end

    # A private build gives the runs their own failures manifest. Without debug
    # info CoverageApp.Uncovered cannot be measured.
    env = [{"MIX_BUILD_PATH", Path.join(tmp_dir, "build")}, {"COVERAGE_APP_NO_DEBUG_INFO", "1"}]
    compile!(@coverage_app, env)
    compile!(@umbrella_app, [])

    run_all = fn scenarios, decode ->
      for {name, fixture, args, status} <- scenarios, into: %{} do
        {name, decode.(run!(@coverage_app, args ++ fixtures[fixture], env, status))}
      end
    end

    docs = run_all.(@scenarios, &JSON.decode!/1)
    compact = run_all.(@compact_scenarios, &decode_lines/1)

    threshold_args = ["--quiet", "--exclude", "slow", "--cover", "--cover-threshold", "80" | fixtures.green]
    threshold = run!(@coverage_app, threshold_args, [{"COVERAGE_APP_IGNORE", "none"} | env], 2)

    file = Path.join(tmp_dir, "result.json")
    "" = run!(@coverage_app, ["--quiet", "--no-retry", "--output", file | fixtures.failing], env, 2)

    umbrella = fn args -> run!(@umbrella_app, args, [{"UMBRELLA_FAILURES", "1"}], 2) end

    docs =
      Map.merge(docs, %{
        coverage_threshold: JSON.decode!(threshold),
        output_file: file |> File.read!() |> JSON.decode!(),
        umbrella: JSON.decode!(umbrella.(["--all", "--group-by-error", "--filter-out", "setup"]))
      })

    compact = Map.put(compact, :umbrella_compact, decode_lines(umbrella.(["--compact", "--all"])))

    %{docs: docs, compact: compact, schema: ExJsonSchema.Schema.resolve(@schema)}
  end

  test "the schema is part of the Hex package" do
    files = Mix.Project.config()[:package][:files]
    assert Enum.any?(files, &(@schema_path == &1 or String.starts_with?(@schema_path, &1 <> "/")))
  end

  describe "conformance" do
    test "every document is valid", %{schema: schema, docs: docs} do
      for {name, doc} <- docs do
        assert {name, :ok} == {name, validate(schema, "document", doc)}
        assert Validator.valid?(schema, doc)
      end
    end

    test "every compact line is valid and the summary comes last", %{schema: schema, compact: compact} do
      for {name, lines} <- compact do
        {tests, [summary]} = Enum.split(lines, -1)
        for test <- tests, do: assert({name, :ok} == {name, validate(schema, "compact_test", test)})
        assert {name, :ok} == {name, validate(schema, "compact_summary", summary)}
        for line <- lines, do: assert(Validator.valid?(schema, line))
      end
    end

    test "the runs emit every key the schema describes", %{schema: schema, docs: docs, compact: compact} do
      described =
        for {name, %{"properties" => properties}} <- @schema["definitions"], key <- Map.keys(properties), do: {name, key}

      emitted =
        for value <- Map.values(docs) ++ Enum.concat(Map.values(compact)), do: emitted_keys(@schema, value, schema)

      assert described -- Enum.concat(emitted) == []
    end
  end

  describe "scenarios produce what they are named after" do
    test "states, tags and empty failures", %{docs: docs} do
      states = Map.new(docs.green["tests"], &{&1["name"], &1["state"]})
      assert states == %{"test passes" => "passed", "test skipped" => "skipped", "test excluded" => "excluded"}
      assert Enum.all?(docs.green["tests"], &(&1["failures"] == []))

      passed = Enum.find(docs.green["tests"], &(&1["state"] == "passed"))
      nested = %{"list" => [1, "two", 3.5], "on" => true}
      assert %{"owner" => nil, "day" => "~D[2024-01-01]", "nested" => ^nested} = passed["tags"]
      assert docs.default["tests"] == []
    end

    test "failure kinds and null values", %{docs: docs} do
      failures = for %{"name" => name, "failures" => [failure]} <- docs.failing["tests"], into: %{}, do: {name, failure}

      assert %{"kind" => "error", "stacktrace" => frames} = failures["test error"]
      assert Enum.any?(frames, &match?(%{"function" => "binary_to_integer", "file" => nil, "line" => nil}, &1))
      assert %{"kind" => "exit"} = failures["test exit"]
      assert %{"kind" => "throw"} = failures["test throw"]
      assert failures["test linked exit"]["kind"] =~ ~r/^\{:EXIT, #PID<.*>\}$/
      assert %{"left" => "1", "right" => "2"} = failures["test assertion"]["assertion"]
      assert %{"left" => "nil", "right" => "1"} = failures["test nil operand"]["assertion"]
      assert failures["test flunk"]["assertion"] == %{"left" => nil, "right" => nil, "expr" => nil}
    end

    test "module failures and parameter ids", %{docs: docs} do
      assert [%{"name" => "ConformanceSetupAllTest", "parameter_id" => id}] = docs.failing["module_failures"]
      assert %{"passed" => 1, "invalid" => 1} = docs.failing["summary"]

      variants =
        for %{"name" => "test variant"} = test <- docs.failing["tests"], do: {test["state"], test["parameter_id"]}

      assert [{"invalid", ^id}, {"passed", other}] = Enum.sort(variants)
      assert other != id
      assert %{"confirmed" => 8, "flaky" => 0} = docs.confirmed["retry"]
    end

    test "a module-level on_exit failure is a module failure although all tests passed", %{docs: docs, compact: compact} do
      assert %{"passed" => 1, "failed" => 0, "invalid" => 0, "result" => "failed"} = docs.on_exit["summary"]
      assert [%{"failures" => [%{"message" => "on_exit failed"}]}] = docs.on_exit["module_failures"]
      assert [%{"module_failures" => [%{"e" => "on_exit failed"}]}] = compact.compact_on_exit
    end

    test "flaky tests and modules", %{docs: docs} do
      assert %{"result" => "passed", "flaky" => 2, "failed" => 0} = docs.flaky["summary"]
      assert [%{"name" => "test heals"}, %{"scope" => "module", "parameter_id" => _}] = docs.flaky["flaky"]
    end

    test "filters", %{docs: docs} do
      assert docs.filtered["summary"]["filtered"] == 1
      assert [%{"name" => "test flunk"}] = Enum.filter(docs.filtered["tests"], & &1["filtered"])
      assert Enum.any?(docs.error_groups["error_groups"], &(&1["pattern"] == "credentials missing"))
      assert [_] = docs.first_failure["tests"]
      assert docs.truncated["summary"]["truncated"]
      refute Map.has_key?(docs.summary_only, "tests")
      assert docs.hint["hint"] =~ "Use --failed"
      assert %{"tests" => [], "summary" => %{"total" => 0, "result" => "failed"}} = docs.no_suite
    end

    test "trace overflow is the event budget, dropped counts ring evictions", %{docs: docs} do
      traces = Map.new(docs.trace["tests"], &{&1["name"], &1["trace"]})

      assert %{"overflow" => false, "dropped" => 0, "mailboxes" => mailboxes} = traces["test mailboxes"]
      assert mailboxes |> Enum.map(& &1["registered"]) |> Enum.sort() == [nil, "conformance_inbox"]

      assert %{"overflow" => false, "dropped" => dropped, "messages" => messages} = traces["test evictions"]
      assert dropped > 0
      assert length(messages) == 5

      assert %{"overflow" => true, "dropped" => 4950} = traces["test event budget"]
      assert traces["test passes"] == nil
    end

    test "coverage", %{docs: docs} do
      assert %{"modules" => [%{"module" => "CoverageApp", "uncovered_lines" => [_ | _]}]} = docs.coverage["coverage"]
      refute Map.has_key?(docs.coverage["coverage"], "threshold")

      assert %{"threshold" => 80.0, "threshold_met" => false, "unmeasured_modules" => ["CoverageApp.Uncovered"]} =
               docs.coverage_threshold["coverage"]
    end

    test "compact lines", %{compact: compact} do
      {tests, [summary]} = Enum.split(compact.compact, -1)
      assert [%{"n" => "test flunk", "e" => "credentials missing"}] = Enum.filter(tests, & &1["x"])
      assert [%{"n" => "ConformanceSetupAllTest", "e" => "setup_all failed" <> _}] = summary["module_failures"]
      assert [%{"summary" => %{"failed" => 7}, "module_failures" => [_]}] = compact.compact_summary_only
    end
  end

  describe "negative controls" do
    test "an unknown key is rejected in every object except tags", %{schema: schema, docs: docs, compact: compact} do
      for {name, doc} <- docs, path <- object_paths(doc) do
        assert {:error, _} = validate(schema, "document", put_in(doc, path ++ ["bogus"], 1)), "#{name}: #{inspect(path)}"
      end

      {tests, [summary]} = Enum.split(compact.compact, -1)
      for test <- tests, do: assert({:error, _} = validate(schema, "compact_test", Map.put(test, "bogus", 1)))

      for path <- object_paths(summary) do
        assert {:error, _} = validate(schema, "compact_summary", put_in(summary, path ++ ["bogus"], 1))
      end

      tagged = put_in(docs.green, ["tests", Access.at(0), "tags", "bogus"], 1)
      assert :ok = validate(schema, "document", tagged)
    end

    test "wrong nullability, types and enum values are rejected", %{schema: schema, docs: docs} do
      test = ["tests", Access.at(0)]
      failure = test ++ ["failures", Access.at(0)]
      frame = failure ++ ["stacktrace", Access.at(0)]
      trace = test ++ ["trace"]
      module = ["coverage", "modules", Access.at(0)]

      for {scenario, path, value} <- [
            # "nil" is what the emitter used to write instead of null
            {:failing, ["seed"], "nil"},
            {:failing, test ++ ["line"], "nil"},
            {:failing, frame ++ ["line"], "nil"},
            {:failing, frame ++ ["arity"], "nil"},
            {:failing, test ++ ["name"], nil},
            {:failing, failure ++ ["message"], nil},
            {:failing, ["summary", "failed"], nil},
            {:failing, ["hint"], nil},
            {:trace, trace ++ ["dropped"], "nil"},
            {:coverage, module ++ ["file"], nil},
            {:failing, ["version"], 2},
            {:failing, ["summary", "result"], "ok"},
            {:failing, ["summary", "total"], "9"},
            {:failing, ["summary", "total"], -1},
            {:failing, test ++ ["state"], "errored"},
            {:failing, test ++ ["state"], "passed"},
            {:failing, test ++ ["duration_us"], 1.5},
            {:failing, test ++ ["tags"], []},
            {:failing, test ++ ["parameter_id"], "abc"},
            {:failing, failure ++ ["kind"], "error"},
            {:failing, ["module_failures"], []},
            {:filtered, test ++ ["filtered"], false},
            {:truncated, ["summary", "truncated"], false},
            {:trace, trace ++ ["overflow"], 0},
            {:trace, trace ++ ["messages", Access.at(0), "dir"], "receive"},
            {:trace, trace ++ ["mailboxes"], nil},
            {:coverage, module ++ ["uncovered_lines"], ["45"]},
            {:coverage, module ++ ["percentage"], 100.1},
            {:coverage_threshold, ["coverage", "threshold_met"], "false"},
            {:flaky, ["flaky", Access.at(1), "scope"], "test"},
            {:flaky, ["retry", "ran"], false}
          ] do
        broken = put_in(docs[scenario], path, value)
        assert broken != docs[scenario]
        assert {:error, _} = validate(schema, "document", broken), "#{scenario}: #{inspect(path)} = #{inspect(value)}"
      end
    end

    test "missing required keys are rejected", %{schema: schema, docs: docs} do
      test = ["tests", Access.at(0)]

      for path <- [
            ["version"],
            ["summary"],
            ["summary", "invalid"],
            test ++ ["failures"],
            test ++ ["failures", Access.at(0), "assertion"],
            test ++ ["failures", Access.at(0), "stacktrace", Access.at(0), "app"]
          ] do
        {_, broken} = pop_in(docs.failing, path)
        assert {:error, _} = validate(schema, "document", broken), inspect(path)
      end
    end

    test "blank lines and a missing final newline are rejected in compact output" do
      assert [%{}, %{}] = decode_lines("{}\n{}\n")
      for raw <- ["{}\n\n", "{}\n\n{}\n"], do: assert_raise(JSON.DecodeError, fn -> decode_lines(raw) end)
      assert_raise ExUnit.AssertionError, fn -> decode_lines("{}") end
    end

    test "malformed compact lines are rejected", %{schema: schema, compact: compact} do
      line = Enum.find(compact.compact, & &1["x"])

      for {key, value} <- [{"f", nil}, {"n", 1}, {"s", "errored"}, {"s", "passed"}, {"e", nil}, {"x", false}] do
        broken = Map.put(line, key, value)
        assert {:error, _} = validate(schema, "compact_test", broken), inspect({key, value})
        refute Validator.valid?(schema, broken)
      end

      refute Validator.valid?(schema, %{})
    end
  end

  defp compile!(dir, env) do
    {output, status} = System.cmd("mix", ["compile"], cd: dir, stderr_to_stdout: true, env: [{"MIX_ENV", "test"} | env])
    assert status == 0, output
  end

  # Returns stdout only. stderr carries warnings and tips and is not part of the contract.
  defp run!(dir, args, env, expected_status) do
    {stdout, status} = System.cmd("mix", ["test.json" | args], cd: dir, env: [{"MIX_ENV", "test"} | env])
    assert status == expected_status, "mix test.json #{Enum.join(args, " ")} exited with #{status}: #{stdout}"
    stdout
  end

  # Removes exactly one trailing newline, so that blank lines fail the decoding.
  defp decode_lines(stdout) do
    assert String.ends_with?(stdout, "\n")
    stdout |> String.replace_suffix("\n", "") |> String.split("\n") |> Enum.map(&JSON.decode!/1)
  end

  defp validate(schema, definition, value) do
    Validator.validate_fragment(schema, "#/definitions/#{definition}", value)
  end

  # Collects {definition, key} for every key of `value`, following the raw schema.
  defp emitted_keys(%{"$ref" => "#/definitions/" <> name}, value, resolved) do
    definition = @schema["definitions"][name]

    own = if is_map(value) and definition["properties"], do: for(key <- Map.keys(value), do: {name, key}), else: []
    own ++ emitted_keys(definition, value, resolved)
  end

  defp emitted_keys(%{"oneOf" => branches}, value, resolved) do
    branches
    |> Enum.find(&Validator.valid_fragment?(resolved, &1["$ref"], value))
    |> emitted_keys(value, resolved)
  end

  defp emitted_keys(%{"properties" => properties}, value, resolved) when is_map(value) do
    Enum.flat_map(value, fn {key, child} -> emitted_keys(properties[key], child, resolved) end)
  end

  defp emitted_keys(%{"items" => items}, value, resolved) when is_list(value) do
    Enum.flat_map(value, &emitted_keys(items, &1, resolved))
  end

  defp emitted_keys(_schema, _value, _resolved), do: []

  # Access paths of all objects in `value`. Tags are open, so their content is left out.
  defp object_paths(value) when is_map(value) do
    nested = for {key, child} <- value, key != "tags", path <- object_paths(child), do: [key | path]
    [[] | nested]
  end

  # The first elements cover the shapes: list items share one schema.
  defp object_paths(value) when is_list(value) do
    for {child, index} <- value |> Enum.take(3) |> Enum.with_index(), path <- object_paths(child) do
      [Access.at(index) | path]
    end
  end

  defp object_paths(_value), do: []
end
