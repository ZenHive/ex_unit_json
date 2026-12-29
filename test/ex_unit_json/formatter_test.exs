defmodule ExUnitJSON.FormatterTest do
  use ExUnit.Case, async: false

  alias ExUnitJSON.Formatter

  # Store original config to restore after each test
  setup do
    original = Application.get_env(:ex_unit_json, :opts)
    on_exit(fn -> Application.put_env(:ex_unit_json, :opts, original) end)

    # Stop any existing formatter process
    case GenServer.whereis(Formatter) do
      nil -> :ok
      pid -> GenServer.stop(pid)
    end

    :ok
  end

  describe "init/1" do
    test "creates initial state with empty collections" do
      Application.put_env(:ex_unit_json, :opts, [])
      {:ok, pid} = Formatter.start_link()
      state = GenServer.call(pid, :get_state)

      assert state.tests == []
      assert state.modules == []
      assert state.seed == nil
      assert is_integer(state.start_time)
    end

    test "merges options from Application env" do
      Application.put_env(:ex_unit_json, :opts, summary_only: true)
      {:ok, pid} = Formatter.start_link()
      state = GenServer.call(pid, :get_state)

      assert Keyword.get(state.opts, :summary_only) == true
    end

    test "merges options from start_link argument" do
      Application.put_env(:ex_unit_json, :opts, [])
      {:ok, pid} = Formatter.start_link(failures_only: true)
      state = GenServer.call(pid, :get_state)

      assert Keyword.get(state.opts, :failures_only) == true
    end

    test "start_link opts override Application env opts" do
      Application.put_env(:ex_unit_json, :opts, summary_only: true)
      {:ok, pid} = Formatter.start_link(summary_only: false)
      state = GenServer.call(pid, :get_state)

      assert Keyword.get(state.opts, :summary_only) == false
    end
  end

  describe "handle_cast {:suite_started, opts}" do
    test "captures seed from suite options" do
      Application.put_env(:ex_unit_json, :opts, [])
      {:ok, pid} = Formatter.start_link()

      GenServer.cast(pid, {:suite_started, seed: 12_345, max_cases: 8})
      state = GenServer.call(pid, :get_state)

      assert state.seed == 12_345
    end

    test "handles missing seed gracefully" do
      Application.put_env(:ex_unit_json, :opts, [])
      {:ok, pid} = Formatter.start_link()

      GenServer.cast(pid, {:suite_started, []})
      state = GenServer.call(pid, :get_state)

      assert state.seed == nil
    end
  end

  describe "handle_cast {:test_finished, test}" do
    test "accumulates passed test" do
      Application.put_env(:ex_unit_json, :opts, [])
      {:ok, pid} = Formatter.start_link()

      test = build_test(name: :"test passes", state: nil)
      GenServer.cast(pid, {:test_finished, test})
      state = GenServer.call(pid, :get_state)

      assert length(state.tests) == 1
      [encoded] = state.tests
      assert encoded.name == "test passes"
      assert encoded.state == "passed"
    end

    test "accumulates failed test" do
      Application.put_env(:ex_unit_json, :opts, [])
      {:ok, pid} = Formatter.start_link()

      error = %RuntimeError{message: "boom"}
      test = build_test(name: :"test fails", state: {:failed, [{:error, error, []}]})
      GenServer.cast(pid, {:test_finished, test})
      state = GenServer.call(pid, :get_state)

      assert length(state.tests) == 1
      [encoded] = state.tests
      assert encoded.name == "test fails"
      assert encoded.state == "failed"
      assert length(encoded.failures) == 1
    end

    test "accumulates multiple tests in order" do
      Application.put_env(:ex_unit_json, :opts, [])
      {:ok, pid} = Formatter.start_link()

      test1 = build_test(name: :"test one", state: nil)
      test2 = build_test(name: :"test two", state: nil)
      test3 = build_test(name: :"test three", state: nil)

      GenServer.cast(pid, {:test_finished, test1})
      GenServer.cast(pid, {:test_finished, test2})
      GenServer.cast(pid, {:test_finished, test3})
      state = GenServer.call(pid, :get_state)

      assert length(state.tests) == 3

      # Tests are prepended for O(1) insertion during accumulation.
      # The final output (Task 5) will reverse to restore chronological order.
      names = Enum.map(state.tests, & &1.name)
      assert names == ["test three", "test two", "test one"]
    end

    test "accumulates skipped test" do
      Application.put_env(:ex_unit_json, :opts, [])
      {:ok, pid} = Formatter.start_link()

      test = build_test(name: :"test skipped", state: {:skipped, "not implemented"})
      GenServer.cast(pid, {:test_finished, test})
      state = GenServer.call(pid, :get_state)

      [encoded] = state.tests
      assert encoded.state == "skipped"
    end

    test "accumulates excluded test" do
      Application.put_env(:ex_unit_json, :opts, [])
      {:ok, pid} = Formatter.start_link()

      test = build_test(name: :"test excluded", state: {:excluded, "tag filter"})
      GenServer.cast(pid, {:test_finished, test})
      state = GenServer.call(pid, :get_state)

      [encoded] = state.tests
      assert encoded.state == "excluded"
    end
  end

  describe "handle_cast {:module_finished, module}" do
    test "tracks module with setup_all failure" do
      Application.put_env(:ex_unit_json, :opts, [])
      {:ok, pid} = Formatter.start_link()

      error = %RuntimeError{message: "setup_all failed"}
      module = build_module(state: {:failed, [{:error, error, []}]})

      GenServer.cast(pid, {:module_finished, module})
      state = GenServer.call(pid, :get_state)

      assert length(state.modules) == 1
      [encoded] = state.modules
      assert encoded.state == "failed"
      assert length(encoded.failures) == 1
    end

    test "ignores module without failures" do
      Application.put_env(:ex_unit_json, :opts, [])
      {:ok, pid} = Formatter.start_link()

      module = build_module(state: nil)
      GenServer.cast(pid, {:module_finished, module})
      state = GenServer.call(pid, :get_state)

      assert state.modules == []
    end

    test "encodes module name and file" do
      Application.put_env(:ex_unit_json, :opts, [])
      {:ok, pid} = Formatter.start_link()

      error = %RuntimeError{message: "boom"}

      module = %ExUnit.TestModule{
        name: MyApp.FailingModuleTest,
        file: "test/failing_module_test.exs",
        state: {:failed, [{:error, error, []}]},
        tags: %{}
      }

      GenServer.cast(pid, {:module_finished, module})
      state = GenServer.call(pid, :get_state)

      [encoded] = state.modules
      assert encoded.name == "MyApp.FailingModuleTest"
      assert encoded.file == "test/failing_module_test.exs"
    end
  end

  describe "handle_cast unknown events" do
    test "ignores :test_started event" do
      Application.put_env(:ex_unit_json, :opts, [])
      {:ok, pid} = Formatter.start_link()

      GenServer.cast(pid, {:test_started, %{}})
      state = GenServer.call(pid, :get_state)

      # Should not crash, state unchanged
      assert state.tests == []
    end

    test "ignores :case_started event" do
      Application.put_env(:ex_unit_json, :opts, [])
      {:ok, pid} = Formatter.start_link()

      GenServer.cast(pid, {:case_started, %{}})
      state = GenServer.call(pid, :get_state)

      assert state.tests == []
    end

    test "ignores :sigquit event" do
      Application.put_env(:ex_unit_json, :opts, [])
      {:ok, pid} = Formatter.start_link()

      GenServer.cast(pid, {:sigquit, []})
      state = GenServer.call(pid, :get_state)

      assert state.tests == []
    end

    test "ignores completely unknown event" do
      Application.put_env(:ex_unit_json, :opts, [])
      {:ok, pid} = Formatter.start_link()

      GenServer.cast(pid, {:completely_unknown, :random, :data})
      state = GenServer.call(pid, :get_state)

      assert state.tests == []
    end
  end

  describe "handle_cast {:suite_finished, times_us}" do
    # Unified helper to run formatter with file output and read JSON result.
    # Options:
    #   :opts - additional formatter options (default: [])
    #   :times_us - custom times_us map (default: %{async: 1000, sync: 500})
    defp run_formatter(setup_fn, options \\ []) do
      output_file = Path.join(System.tmp_dir!(), "test_#{:rand.uniform(1_000_000)}.json")
      formatter_opts = Keyword.get(options, :opts, [])
      times_us = Keyword.get(options, :times_us, %{async: 1000, sync: 500})

      merged_opts = Keyword.put(formatter_opts, :output, output_file)
      Application.put_env(:ex_unit_json, :opts, merged_opts)
      {:ok, pid} = Formatter.start_link()

      setup_fn.(pid)

      GenServer.cast(pid, {:suite_finished, times_us})
      # Block until cast is processed
      GenServer.call(pid, :get_state)

      {:ok, content} = File.read(output_file)
      File.rm!(output_file)
      :json.decode(content)
    end

    test "outputs valid JSON with version and seed" do
      json =
        run_formatter(fn pid ->
          GenServer.cast(pid, {:suite_started, seed: 12_345})
          GenServer.cast(pid, {:test_finished, build_test(name: :"test passes", state: nil)})
        end)

      assert json["version"] == 1
      assert json["seed"] == 12_345
    end

    test "calculates summary statistics correctly" do
      json =
        run_formatter(fn pid ->
          GenServer.cast(pid, {:suite_started, seed: 1})
          # 2 passed, 1 failed, 1 skipped, 1 excluded
          GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: nil)})
          GenServer.cast(pid, {:test_finished, build_test(name: :t2, state: nil)})
          GenServer.cast(pid, {:test_finished, build_test(name: :t3, state: {:failed, [{:error, %RuntimeError{}, []}]})})
          GenServer.cast(pid, {:test_finished, build_test(name: :t4, state: {:skipped, "pending"})})
          GenServer.cast(pid, {:test_finished, build_test(name: :t5, state: {:excluded, "tag"})})
        end)

      summary = json["summary"]

      assert summary["total"] == 5
      assert summary["passed"] == 2
      assert summary["failed"] == 1
      assert summary["skipped"] == 1
      assert summary["excluded"] == 1
      assert summary["invalid"] == 0
      assert summary["duration_us"] == 1500
      assert summary["result"] == "failed"
    end

    test "result is 'passed' when no failures" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})
            GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: nil)})
            GenServer.cast(pid, {:test_finished, build_test(name: :t2, state: {:skipped, "pending"})})
          end,
          times_us: %{async: 100, sync: 50}
        )

      assert json["summary"]["result"] == "passed"
    end

    test "sorts tests deterministically by file, line, name" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})
            # Add tests in random order
            GenServer.cast(pid, {:test_finished, build_test_at(name: :z_test, file: "b.exs", line: 10)})
            GenServer.cast(pid, {:test_finished, build_test_at(name: :a_test, file: "b.exs", line: 10)})
            GenServer.cast(pid, {:test_finished, build_test_at(name: :m_test, file: "a.exs", line: 20)})
            GenServer.cast(pid, {:test_finished, build_test_at(name: :m_test, file: "a.exs", line: 10)})
          end,
          times_us: %{async: 0, sync: 0},
          # Use --all behavior to see all tests
          opts: [failures_only: false]
        )

      names = Enum.map(json["tests"], & &1["name"])

      # a.exs:10 < a.exs:20 < b.exs:10 (a_test) < b.exs:10 (z_test)
      assert names == ["m_test", "m_test", "a_test", "z_test"]
    end

    test "summary_only omits tests array" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})
            GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: nil)})
          end,
          opts: [summary_only: true]
        )

      assert Map.has_key?(json, "summary")
      refute Map.has_key?(json, "tests")
    end

    test "failures_only filters to failed tests" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})
            GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: nil)})

            GenServer.cast(
              pid,
              {:test_finished, build_test(name: :t2, state: {:failed, [{:error, %RuntimeError{}, []}]})}
            )

            GenServer.cast(pid, {:test_finished, build_test(name: :t3, state: nil)})
          end,
          opts: [failures_only: true]
        )

      # Summary includes all tests
      assert json["summary"]["total"] == 3
      assert json["summary"]["passed"] == 2
      assert json["summary"]["failed"] == 1

      # Tests array only has failures
      assert length(json["tests"]) == 1
      assert hd(json["tests"])["name"] == "t2"
    end

    test "empty test suite produces valid output" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 99})
          end,
          times_us: %{async: 0, sync: 0}
        )

      assert json["summary"]["total"] == 0
      assert json["summary"]["result"] == "passed"
      assert json["tests"] == []
    end

    test "all excluded tests result in 'passed'" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})
            GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: {:excluded, "tag"})})
            GenServer.cast(pid, {:test_finished, build_test(name: :t2, state: {:excluded, "tag"})})
          end,
          times_us: %{async: 0, sync: 0}
        )

      assert json["summary"]["result"] == "passed"
      assert json["summary"]["excluded"] == 2
    end

    test "handles new ExUnit times_us format with :run key" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})
            GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: nil)})
          end,
          times_us: %{run: 5000, async: 1000, load: 500}
        )

      # New format uses :run for total duration
      assert json["summary"]["duration_us"] == 5000
    end

    test "handles times_us with only :async key" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})
            GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: nil)})
          end,
          times_us: %{async: 3000}
        )

      assert json["summary"]["duration_us"] == 3000
    end

    test "handles empty times_us map" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})
            GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: nil)})
          end,
          times_us: %{}
        )

      assert json["summary"]["duration_us"] == 0
    end

    test "handles invalid test state" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})
            GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: {:invalid, SomeModule})})
          end,
          times_us: %{async: 0, sync: 0}
        )

      assert json["summary"]["invalid"] == 1
      assert json["summary"]["result"] == "failed"
    end

    test "includes module_failures when present" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})
            GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: nil)})

            error = %RuntimeError{message: "setup_all failed"}

            module = %ExUnit.TestModule{
              name: FailingSetup.Test,
              file: "test/failing_test.exs",
              state: {:failed, [{:error, error, []}]},
              tags: %{}
            }

            GenServer.cast(pid, {:module_finished, module})
          end,
          times_us: %{async: 0, sync: 0}
        )

      assert %{"failed" => 0, "invalid" => 0, "result" => "failed"} = json["summary"]
      assert Map.has_key?(json, "module_failures")
      assert length(json["module_failures"]) == 1
      assert hd(json["module_failures"])["name"] == "FailingSetup.Test"
    end

    test "normalizes module_failures file relative to cwd" do
      files = [Path.join(File.cwd!(), "test/a_test.exs"), File.cwd!() <> "_other/a_test.exs"]

      json =
        run_formatter(fn pid ->
          for file <- files do
            module = %{build_module(state: {:failed, [{:error, %RuntimeError{}, []}]}) | file: file}
            GenServer.cast(pid, {:module_finished, module})
          end
        end)

      assert Enum.map(json["module_failures"], & &1["file"]) == ["test/a_test.exs", List.last(files)]
    end

    test "survives tags and messages that are not JSON-safe" do
      test = build_test(name: :t1, state: {:failed, [{:error, %RuntimeError{message: <<"bad ", 255>>}, []}]})
      tags = Map.merge(test.tags, %{day: ~D[2024-01-01], pair: [1 | 2], map: %{{1, 2} => <<255>>}, test_group: nil})

      json = run_formatter(fn pid -> GenServer.cast(pid, {:test_finished, %{test | tags: tags}}) end)

      # No :suite_started event was sent, so the seed is absent
      assert json["seed"] == :null
      assert [%{"tags" => encoded_tags, "failures" => [%{"message" => "bad \uFFFD"}]}] = json["tests"]
      assert encoded_tags == %{"day" => "~D[2024-01-01]", "pair" => "[1 | 2]", "map" => %{"{1, 2}" => "\uFFFD"}}
    end

    test "includes hint in output when hint opt is present" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})
            GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: nil)})
          end,
          opts: [hint: "3 previous failure(s) exist. Consider: mix test.json --failed"]
        )

      assert json["hint"] == "3 previous failure(s) exist. Consider: mix test.json --failed"
    end

    test "omits hint from output when hint opt is nil" do
      json =
        run_formatter(fn pid ->
          GenServer.cast(pid, {:suite_started, seed: 1})
          GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: nil)})
        end)

      refute Map.has_key?(json, "hint")
    end

    test "writes to specified output file" do
      output_file = Path.join(System.tmp_dir!(), "explicit_test_output_#{:rand.uniform(100_000)}.json")
      Application.put_env(:ex_unit_json, :opts, output: output_file)
      {:ok, pid} = Formatter.start_link()

      GenServer.cast(pid, {:suite_started, seed: 42})
      GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: nil)})
      GenServer.cast(pid, {:suite_finished, %{async: 100, sync: 50}})
      GenServer.call(pid, :get_state)

      assert File.exists?(output_file)

      {:ok, content} = File.read(output_file)
      json = :json.decode(content)
      assert json["seed"] == 42

      File.rm!(output_file)
    end

    test "merges results when output file already exists (umbrella support)" do
      output_file = Path.join(System.tmp_dir!(), "merge_test_#{:rand.uniform(100_000)}.json")

      # Simulate first app's suite writing to the file
      Application.put_env(:ex_unit_json, :opts, output: output_file, merge_output: true, failures_only: false)
      {:ok, pid1} = Formatter.start_link()

      GenServer.cast(pid1, {:suite_started, seed: 100})
      GenServer.cast(pid1, {:test_finished, build_test(name: :"app_a test one", state: nil)})
      GenServer.cast(pid1, {:test_finished, build_test(name: :"app_a test two", state: nil)})
      GenServer.cast(pid1, {:suite_finished, %{async: 1000, sync: 500}})
      GenServer.call(pid1, :get_state)
      GenServer.stop(pid1)

      # Simulate second app's suite writing to the same file
      Application.put_env(:ex_unit_json, :opts, output: output_file, merge_output: true, failures_only: false)
      {:ok, pid2} = Formatter.start_link()

      GenServer.cast(pid2, {:suite_started, seed: 200})
      GenServer.cast(pid2, {:test_finished, build_test(name: :"app_b test one", state: nil)})
      GenServer.cast(pid2, {:suite_finished, %{async: 2000, sync: 0}})
      GenServer.call(pid2, :get_state)
      GenServer.stop(pid2)

      {:ok, content} = File.read(output_file)
      json = :json.decode(content)

      # Summary should be merged (2 + 1 = 3 tests)
      assert json["summary"]["total"] == 3
      assert json["summary"]["passed"] == 3
      assert json["summary"]["duration_us"] == 1500 + 2000

      # Tests array should contain all 3 tests
      assert length(json["tests"]) == 3

      # Seed from last app should be used
      assert json["seed"] == 200

      File.rm!(output_file)
    end

    test "merge preserves failed result when any app has failures" do
      output_file = Path.join(System.tmp_dir!(), "merge_fail_#{:rand.uniform(100_000)}.json")

      # First app: passing
      Application.put_env(:ex_unit_json, :opts, output: output_file, merge_output: true, failures_only: false)
      {:ok, pid1} = Formatter.start_link()
      GenServer.cast(pid1, {:suite_started, seed: 1})
      GenServer.cast(pid1, {:test_finished, build_test(name: :passing, state: nil)})
      GenServer.cast(pid1, {:suite_finished, %{async: 0, sync: 100}})
      GenServer.call(pid1, :get_state)
      GenServer.stop(pid1)

      # Second app: has a failure
      error = %RuntimeError{message: "boom"}
      Application.put_env(:ex_unit_json, :opts, output: output_file, merge_output: true, failures_only: false)
      {:ok, pid2} = Formatter.start_link()
      GenServer.cast(pid2, {:suite_started, seed: 2})
      GenServer.cast(pid2, {:test_finished, build_test(name: :failing, state: {:failed, [{:error, error, []}]})})
      GenServer.cast(pid2, {:suite_finished, %{async: 0, sync: 200}})
      GenServer.call(pid2, :get_state)
      GenServer.stop(pid2)

      {:ok, content} = File.read(output_file)
      json = :json.decode(content)

      assert json["summary"]["total"] == 2
      assert json["summary"]["passed"] == 1
      assert json["summary"]["failed"] == 1
      assert json["summary"]["result"] == "failed"

      File.rm!(output_file)
    end

    test "umbrella merge with --first-failure keeps only one failure across apps" do
      output_file = Path.join(System.tmp_dir!(), "merge_ff_#{:rand.uniform(100_000)}.json")
      error = %RuntimeError{message: "boom"}

      # First app: one failure (already capped to first failure by its own run)
      Application.put_env(:ex_unit_json, :opts, output: output_file, merge_output: true, first_failure: true)
      {:ok, pid1} = Formatter.start_link()
      GenServer.cast(pid1, {:suite_started, seed: 1})
      GenServer.cast(pid1, {:test_finished, build_test(name: :app_a_fail, state: {:failed, [{:error, error, []}]})})
      GenServer.cast(pid1, {:suite_finished, %{async: 0, sync: 100}})
      GenServer.call(pid1, :get_state)
      GenServer.stop(pid1)

      # Second app: another failure
      Application.put_env(:ex_unit_json, :opts, output: output_file, merge_output: true, first_failure: true)
      {:ok, pid2} = Formatter.start_link()
      GenServer.cast(pid2, {:suite_started, seed: 2})
      GenServer.cast(pid2, {:test_finished, build_test(name: :app_b_fail, state: {:failed, [{:error, error, []}]})})
      GenServer.cast(pid2, {:suite_finished, %{async: 0, sync: 200}})
      GenServer.call(pid2, :get_state)
      GenServer.stop(pid2)

      {:ok, content} = File.read(output_file)
      json = :json.decode(content)

      # --first-failure must hold across the merged document, not once per app
      assert length(json["tests"]) == 1
      assert hd(json["tests"])["name"] == "app_a_fail"

      File.rm!(output_file)
    end

    test "umbrella merge keeps an empty tests array and a truncated flag" do
      output_file = Path.join(System.tmp_dir!(), "merge_empty_#{System.unique_integer([:positive])}.json")
      on_exit(fn -> File.rm(output_file) end)
      opts = [output: output_file, merge_output: true]

      run_suite(opts, [build_test(name: :app_a, state: nil)], [:max_failures_reached])
      run_suite(opts, [build_test(name: :app_b, state: nil)])

      json = output_file |> File.read!() |> JSON.decode!()
      assert json["tests"] == []
      assert %{"total" => 2, "truncated" => true, "result" => "failed"} = json["summary"]
    end

    test "parameterized variants are ordered independently of completion order" do
      output_file = Path.join(System.tmp_dir!(), "params_#{System.unique_integer([:positive])}.json")
      on_exit(fn -> File.rm(output_file) end)
      variants = for n <- 1..5, do: %{build_test(name: :variant, state: nil) | parameters: %{n: n}}

      ids = fn runs, opts ->
        File.rm(output_file)
        Enum.each(runs, &run_suite([output: output_file, failures_only: false] ++ opts, &1))
        Enum.map(JSON.decode!(File.read!(output_file))["tests"], & &1["parameter_id"])
      end

      expected = ids.([variants], [])
      assert length(Enum.uniq(expected)) == 5
      assert ids.([Enum.reverse(variants)], []) == expected

      {first, second} = Enum.split(variants, 2)
      assert ids.([first, second], merge_output: true) == expected
      assert ids.([second, first], merge_output: true) == expected
    end

    test "a second programmatic run overwrites the previous output" do
      output_file = Path.join(System.tmp_dir!(), "programmatic_#{System.unique_integer([:positive])}.json")
      on_exit(fn -> File.rm(output_file) end)
      error = %RuntimeError{message: "boom"}

      run_suite([output: output_file], [build_test(name: :fails, state: {:failed, [{:error, error, []}]})])
      assert %{"summary" => %{"result" => "failed"}} = output_file |> File.read!() |> JSON.decode!()

      run_suite([output: output_file], [build_test(name: :passes, state: nil)])
      json = output_file |> File.read!() |> JSON.decode!()
      assert %{"result" => "passed", "total" => 1, "failed" => 0} = json["summary"]
      assert json["tests"] == []
    end

    test "umbrella merge re-sorts error_groups by count descending" do
      output_file = Path.join(System.tmp_dir!(), "merge_eg_#{:rand.uniform(100_000)}.json")
      error_a = %RuntimeError{message: "rare error"}
      error_b = %RuntimeError{message: "common error"}

      # First app: one failure with the rare error
      Application.put_env(:ex_unit_json, :opts, output: output_file, merge_output: true, group_by_error: true)
      {:ok, pid1} = Formatter.start_link()
      GenServer.cast(pid1, {:suite_started, seed: 1})
      GenServer.cast(pid1, {:test_finished, build_test(name: :a1, state: {:failed, [{:error, error_a, []}]})})
      GenServer.cast(pid1, {:suite_finished, %{async: 0, sync: 100}})
      GenServer.call(pid1, :get_state)
      GenServer.stop(pid1)

      # Second app: two failures with the common error — its group must sort first
      Application.put_env(:ex_unit_json, :opts, output: output_file, merge_output: true, group_by_error: true)
      {:ok, pid2} = Formatter.start_link()
      GenServer.cast(pid2, {:suite_started, seed: 2})
      GenServer.cast(pid2, {:test_finished, build_test(name: :b1, state: {:failed, [{:error, error_b, []}]})})
      GenServer.cast(pid2, {:test_finished, build_test(name: :b2, state: {:failed, [{:error, error_b, []}]})})
      GenServer.cast(pid2, {:suite_finished, %{async: 0, sync: 200}})
      GenServer.call(pid2, :get_state)
      GenServer.stop(pid2)

      {:ok, content} = File.read(output_file)
      json = :json.decode(content)

      counts = Enum.map(json["error_groups"], & &1["count"])
      assert counts == Enum.sort(counts, :desc)
      assert hd(json["error_groups"])["count"] == 2

      File.rm!(output_file)
    end

    test "outputs to stdout when no output file specified" do
      # Use file output for testing to avoid polluting test output.
      # The stdout code path is implicitly tested via `mix test.json`.
      output_file = Path.join(System.tmp_dir!(), "stdout_test_#{:rand.uniform(1_000_000)}.json")
      Application.put_env(:ex_unit_json, :opts, output: output_file)
      {:ok, pid} = Formatter.start_link()

      GenServer.cast(pid, {:suite_started, seed: 1})
      GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: nil)})
      GenServer.cast(pid, {:suite_finished, %{async: 0, sync: 0}})
      GenServer.call(pid, :get_state)

      {:ok, content} = File.read(output_file)
      File.rm!(output_file)

      json = :json.decode(content)
      assert json["version"] == 1
      assert json["seed"] == 1
    end
  end

  describe "compact mode" do
    # Helper for compact output testing
    defp run_compact_to_file(setup_fn, extra_opts \\ []) do
      output_file = Path.join(System.tmp_dir!(), "test_#{:rand.uniform(1_000_000)}.jsonl")
      base_opts = [output: output_file, compact: true]
      Application.put_env(:ex_unit_json, :opts, Keyword.merge(base_opts, extra_opts))
      {:ok, pid} = Formatter.start_link()

      setup_fn.(pid)

      GenServer.cast(pid, {:suite_finished, %{async: 1000, sync: 500}})
      GenServer.call(pid, :get_state)

      {:ok, content} = File.read(output_file)
      File.rm!(output_file)
      content
    end

    test "outputs one JSON object per line" do
      content =
        run_compact_to_file(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})
            GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: nil)})
            GenServer.cast(pid, {:test_finished, build_test(name: :t2, state: nil)})
          end,
          # Use --all behavior to see all tests
          failures_only: false
        )

      lines = String.split(content, "\n", trim: true)
      # 2 tests + 1 summary line
      assert length(lines) == 3

      # Each line is valid JSON
      for line <- lines do
        assert {:ok, _} = json_decode(line)
      end
    end

    test "test lines have compact keys (f, n, s)" do
      content =
        run_compact_to_file(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})
            GenServer.cast(pid, {:test_finished, build_test(name: :"test example", state: nil)})
          end,
          # Use --all behavior to see all tests
          failures_only: false
        )

      lines = String.split(content, "\n", trim: true)
      {:ok, test_line} = json_decode(hd(lines))

      # Compact keys
      assert Map.has_key?(test_line, "f")
      assert Map.has_key?(test_line, "n")
      assert Map.has_key?(test_line, "s")
      # File:line format
      assert test_line["f"] =~ ~r/.+:\d+/
      assert test_line["n"] == "test example"
      assert test_line["s"] == "passed"
    end

    test "failed tests include error message (e key)" do
      content =
        run_compact_to_file(fn pid ->
          GenServer.cast(pid, {:suite_started, seed: 1})

          error = %RuntimeError{message: "something went wrong\nwith more details"}
          test = build_test(name: :t1, state: {:failed, [{:error, error, []}]})

          GenServer.cast(pid, {:test_finished, test})
        end)

      lines = String.split(content, "\n", trim: true)
      {:ok, test_line} = json_decode(hd(lines))

      # Has error key with first line only
      assert Map.has_key?(test_line, "e")
      assert test_line["e"] == "something went wrong"
      assert test_line["s"] == "failed"
    end

    test "passed tests do not include error message" do
      content =
        run_compact_to_file(fn pid ->
          GenServer.cast(pid, {:suite_started, seed: 1})
          GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: nil)})
        end)

      lines = String.split(content, "\n", trim: true)
      {:ok, test_line} = json_decode(hd(lines))

      refute Map.has_key?(test_line, "e")
    end

    test "summary line at end has summary key" do
      content =
        run_compact_to_file(fn pid ->
          GenServer.cast(pid, {:suite_started, seed: 1})
          GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: nil)})
          GenServer.cast(pid, {:test_finished, build_test(name: :t2, state: {:failed, [{:error, %RuntimeError{}, []}]})})
        end)

      lines = String.split(content, "\n", trim: true)
      {:ok, summary_line} = json_decode(List.last(lines))

      assert Map.has_key?(summary_line, "summary")
      assert summary_line["summary"]["total"] == 2
      assert summary_line["summary"]["passed"] == 1
      assert summary_line["summary"]["failed"] == 1
    end

    test "summary_only in compact mode omits test lines" do
      output_file = Path.join(System.tmp_dir!(), "test_#{:rand.uniform(1_000_000)}.jsonl")
      Application.put_env(:ex_unit_json, :opts, output: output_file, compact: true, summary_only: true)
      {:ok, pid} = Formatter.start_link()

      GenServer.cast(pid, {:suite_started, seed: 1})
      GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: nil)})
      GenServer.cast(pid, {:test_finished, build_test(name: :t2, state: nil)})
      GenServer.cast(pid, {:suite_finished, %{async: 0, sync: 0}})
      GenServer.call(pid, :get_state)

      {:ok, content} = File.read(output_file)
      File.rm!(output_file)

      lines = String.split(content, "\n", trim: true)
      # Only summary line
      assert length(lines) == 1
      {:ok, summary} = json_decode(hd(lines))
      assert Map.has_key?(summary, "summary")
    end
  end

  defp run_suite(opts, tests, events \\ []) do
    Application.put_env(:ex_unit_json, :opts, opts)
    {:ok, pid} = Formatter.start_link()
    GenServer.cast(pid, {:suite_started, seed: 1})
    Enum.each(tests, &GenServer.cast(pid, {:test_finished, &1}))
    Enum.each(events, &GenServer.cast(pid, &1))
    GenServer.cast(pid, {:suite_finished, %{async: 0, sync: 100}})
    GenServer.stop(pid)
  end

  describe "quiet mode" do
    test "leaves the global Logger level alone" do
      level = Logger.level()
      {:ok, handler} = :logger.get_handler_config(:default)

      on_exit(fn ->
        Logger.configure(level: level)
        :logger.set_handler_config(:default, :level, handler.level)
      end)

      Logger.configure(level: :warning)

      run_suite([quiet: true, output: "/dev/null"], [])

      assert Logger.level() == :warning
      assert {:ok, %{level: :none}} = :logger.get_handler_config(:default)
    end
  end

  describe "integration: full event sequence" do
    test "handles complete test suite lifecycle" do
      # Use file output to avoid polluting test output with JSON
      output_file = Path.join(System.tmp_dir!(), "integration_test_#{:rand.uniform(1_000_000)}.json")
      Application.put_env(:ex_unit_json, :opts, output: output_file)
      {:ok, pid} = Formatter.start_link()

      # 1. Suite starts
      GenServer.cast(pid, {:suite_started, seed: 54_321, max_cases: 4})

      # 2. Tests run and finish
      test1 = build_test(name: :"test one passes", state: nil, time: 100)
      test2 = build_test(name: :"test two passes", state: nil, time: 200)

      error = %ExUnit.AssertionError{
        message: "Expected 1, got 2",
        left: 1,
        right: 2,
        expr: quote(do: 1 == 2)
      }

      test3 = build_test(name: :"test three fails", state: {:failed, [{:error, error, []}]}, time: 300)
      test4 = build_test(name: :"test four skipped", state: {:skipped, "pending"}, time: 0)

      GenServer.cast(pid, {:test_finished, test1})
      GenServer.cast(pid, {:test_finished, test2})
      GenServer.cast(pid, {:test_finished, test3})
      GenServer.cast(pid, {:test_finished, test4})

      # 3. Module finishes (with a setup_all failure in a different module)
      setup_error = %RuntimeError{message: "setup_all exploded"}

      module = %ExUnit.TestModule{
        name: FailingSetup.Test,
        file: "test/failing_setup_test.exs",
        state: {:failed, [{:error, setup_error, []}]},
        tags: %{}
      }

      GenServer.cast(pid, {:module_finished, module})

      # 4. Suite finishes
      GenServer.cast(pid, {:suite_finished, %{async: 1000, sync: 500}})
      state = GenServer.call(pid, :get_state)

      # Verify JSON was written to file
      {:ok, content} = File.read(output_file)
      File.rm!(output_file)

      json = :json.decode(content)
      assert json["version"] == 1
      assert json["seed"] == 54_321

      # Check seed was captured
      assert state.seed == 54_321

      # Check all tests accumulated
      assert length(state.tests) == 4

      # Tests are prepended for O(1) insertion; Task 5 reverses for final output
      test_names = Enum.map(state.tests, & &1.name)
      assert test_names == ["test four skipped", "test three fails", "test two passes", "test one passes"]

      # Check states
      test_states = Enum.map(state.tests, & &1.state)
      assert test_states == ["skipped", "failed", "passed", "passed"]

      # Check module failure was tracked
      assert length(state.modules) == 1
      [mod] = state.modules
      assert mod.name == "FailingSetup.Test"
      assert mod.state == "failed"
    end
  end

  # Helper to decode JSON, returns {:ok, decoded} for pattern matching
  defp json_decode(string) do
    {:ok, :json.decode(string)}
  rescue
    e in [ArgumentError, ErlangError] -> {:error, {:decode_failed, Exception.message(e)}}
  end

  # Helper to build ExUnit.Test structs for testing
  defp build_test(opts) do
    name = Keyword.get(opts, :name, :"test example")
    module = Keyword.get(opts, :module, __MODULE__.FakeTest)
    state = Keyword.get(opts, :state, nil)
    time = Keyword.get(opts, :time, 1000)

    tags = %{
      file: "test/fake_test.exs",
      line: 10,
      module: module,
      test: name,
      test_type: :test,
      async: false,
      registered: %{}
    }

    %ExUnit.Test{
      name: name,
      module: module,
      state: state,
      time: time,
      tags: tags,
      logs: ""
    }
  end

  # Helper to build ExUnit.TestModule structs for testing
  defp build_module(opts) do
    name = Keyword.get(opts, :name, __MODULE__.FakeModule)
    state = Keyword.get(opts, :state, nil)

    %ExUnit.TestModule{
      name: name,
      file: "test/fake_module_test.exs",
      state: state,
      tags: %{}
    }
  end

  # Helper to build ExUnit.Test with custom file/line for sorting tests
  defp build_test_at(opts) do
    name = Keyword.get(opts, :name, :test_example)
    file = Keyword.get(opts, :file, "test/fake_test.exs")
    line = Keyword.get(opts, :line, 10)
    state = Keyword.get(opts, :state, nil)

    tags = %{
      file: file,
      line: line,
      module: __MODULE__.FakeTest,
      test: name,
      test_type: :test,
      async: false,
      registered: %{}
    }

    %ExUnit.Test{
      name: name,
      module: __MODULE__.FakeTest,
      state: state,
      time: 100,
      tags: tags,
      logs: ""
    }
  end

  describe "group_by_error mode" do
    test "adds error_groups when failures exist" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})

            error = %RuntimeError{message: "connection refused"}
            test = build_test(name: :t1, state: {:failed, [{:error, error, []}]})

            GenServer.cast(pid, {:test_finished, test})
          end,
          opts: [group_by_error: true],
          times_us: %{async: 0, sync: 0}
        )

      assert Map.has_key?(json, "error_groups")
      assert length(json["error_groups"]) == 1
    end

    test "omits error_groups when no failures" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})
            GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: nil)})
          end,
          opts: [group_by_error: true],
          times_us: %{async: 0, sync: 0}
        )

      refute Map.has_key?(json, "error_groups")
    end

    test "groups failures by first line of error message" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})

            # 3 tests with same error message
            error1 = %RuntimeError{message: "connection refused\ndetails here"}

            for i <- 1..3 do
              test = build_test(name: :"t#{i}", state: {:failed, [{:error, error1, []}]})
              GenServer.cast(pid, {:test_finished, test})
            end

            # 1 test with different error
            error2 = %RuntimeError{message: "timeout exceeded"}
            test = build_test(name: :t4, state: {:failed, [{:error, error2, []}]})
            GenServer.cast(pid, {:test_finished, test})
          end,
          opts: [group_by_error: true],
          times_us: %{async: 0, sync: 0}
        )

      assert length(json["error_groups"]) == 2

      # Sorted by count descending
      [group1, group2] = json["error_groups"]
      assert group1["count"] == 3
      assert group1["pattern"] == "connection refused"
      assert group2["count"] == 1
      assert group2["pattern"] == "timeout exceeded"
    end

    test "error_groups include example with test details" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})

            error = %RuntimeError{message: "boom"}

            test =
              build_test_at(
                name: :example_test,
                file: "test/example.exs",
                line: 42,
                state: {:failed, [{:error, error, []}]}
              )

            GenServer.cast(pid, {:test_finished, test})
          end,
          opts: [group_by_error: true],
          times_us: %{async: 0, sync: 0}
        )

      [group] = json["error_groups"]

      assert Map.has_key?(group, "example")
      assert group["example"]["name"] == "example_test"
      assert group["example"]["file"] == "test/example.exs"
      assert group["example"]["line"] == 42
    end

    test "works with failures_only filter" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})

            # Mix of passed and failed
            GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: nil)})

            error = %RuntimeError{message: "error"}
            GenServer.cast(pid, {:test_finished, build_test(name: :t2, state: {:failed, [{:error, error, []}]})})
          end,
          opts: [group_by_error: true, failures_only: true],
          times_us: %{async: 0, sync: 0}
        )

      # tests array only has failures due to failures_only
      assert length(json["tests"]) == 1
      # error_groups still works
      assert length(json["error_groups"]) == 1
    end

    test "handles tests with no failure message" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})

            # Create a failed test with empty failures list (edge case)
            test = build_test(name: :t1, state: {:failed, []})
            GenServer.cast(pid, {:test_finished, test})
          end,
          opts: [group_by_error: true],
          times_us: %{async: 0, sync: 0}
        )

      # Should handle gracefully - "(unknown error)" pattern
      assert length(json["error_groups"]) == 1
      assert hd(json["error_groups"])["pattern"] == "(unknown error)"
    end

    test "truncates very long error patterns" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})

            # Error message longer than 200 chars
            long_message = String.duplicate("x", 300)
            error = %RuntimeError{message: long_message}
            test = build_test(name: :t1, state: {:failed, [{:error, error, []}]})

            GenServer.cast(pid, {:test_finished, test})
          end,
          opts: [group_by_error: true],
          times_us: %{async: 0, sync: 0}
        )

      [group] = json["error_groups"]
      # Should be truncated to 200 chars + "..."
      assert String.length(group["pattern"]) == 203
      assert String.ends_with?(group["pattern"], "...")
    end

    test "filter_out excludes matching failures from error_groups" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})

            # 2 failures with credentials error (should be filtered)
            cred_error = %RuntimeError{message: "credentials missing"}
            GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: {:failed, [{:error, cred_error, []}]})})
            GenServer.cast(pid, {:test_finished, build_test(name: :t2, state: {:failed, [{:error, cred_error, []}]})})

            # 1 failure with different error (should appear in groups)
            timeout_error = %RuntimeError{message: "timeout exceeded"}
            GenServer.cast(pid, {:test_finished, build_test(name: :t3, state: {:failed, [{:error, timeout_error, []}]})})

            # 1 passed test
            GenServer.cast(pid, {:test_finished, build_test(name: :t4, state: nil)})
          end,
          # Use --all to see all tests including passing
          opts: [group_by_error: true, filter_out: ["credentials"], failures_only: false],
          times_us: %{async: 0, sync: 0}
        )

      # Only the timeout error should appear in error_groups
      assert length(json["error_groups"]) == 1
      [group] = json["error_groups"]
      assert group["pattern"] == "timeout exceeded"
      assert group["count"] == 1

      # Tests array should have all 4 tests (filtered ones marked)
      assert length(json["tests"]) == 4
      filtered_tests = Enum.filter(json["tests"], & &1["filtered"])
      assert length(filtered_tests) == 2
    end

    test "filter_out with multiple patterns excludes all matching from groups" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})

            cred_error = %RuntimeError{message: "credentials missing"}
            GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: {:failed, [{:error, cred_error, []}]})})

            api_error = %RuntimeError{message: "API key invalid"}
            GenServer.cast(pid, {:test_finished, build_test(name: :t2, state: {:failed, [{:error, api_error, []}]})})

            timeout_error = %RuntimeError{message: "timeout exceeded"}
            GenServer.cast(pid, {:test_finished, build_test(name: :t3, state: {:failed, [{:error, timeout_error, []}]})})
          end,
          opts: [group_by_error: true, filter_out: ["credentials", "API key"]],
          times_us: %{async: 0, sync: 0}
        )

      # Only the timeout error should appear in error_groups
      assert length(json["error_groups"]) == 1
      [group] = json["error_groups"]
      assert group["pattern"] == "timeout exceeded"
    end

    test "filter_out removes all groups when all failures match patterns" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})

            cred_error = %RuntimeError{message: "credentials missing"}
            GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: {:failed, [{:error, cred_error, []}]})})
            GenServer.cast(pid, {:test_finished, build_test(name: :t2, state: {:failed, [{:error, cred_error, []}]})})
          end,
          opts: [group_by_error: true, filter_out: ["credentials"]],
          times_us: %{async: 0, sync: 0}
        )

      # No error_groups when all failures are filtered
      refute Map.has_key?(json, "error_groups")
    end
  end

  describe "filtered count in summary" do
    test "includes filtered count when filter_out matches failures" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})

            cred_error = %RuntimeError{message: "credentials missing"}
            GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: {:failed, [{:error, cred_error, []}]})})
            GenServer.cast(pid, {:test_finished, build_test(name: :t2, state: {:failed, [{:error, cred_error, []}]})})

            timeout_error = %RuntimeError{message: "timeout exceeded"}
            GenServer.cast(pid, {:test_finished, build_test(name: :t3, state: {:failed, [{:error, timeout_error, []}]})})

            GenServer.cast(pid, {:test_finished, build_test(name: :t4, state: nil)})
          end,
          opts: [filter_out: ["credentials"]],
          times_us: %{async: 0, sync: 0}
        )

      summary = json["summary"]
      assert summary["total"] == 4
      assert summary["failed"] == 3
      assert summary["filtered"] == 2
    end

    test "filtered count absent when no filter_out patterns" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})

            error = %RuntimeError{message: "some error"}
            GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: {:failed, [{:error, error, []}]})})
          end,
          opts: [],
          times_us: %{async: 0, sync: 0}
        )

      refute Map.has_key?(json["summary"], "filtered")
    end

    test "filtered count absent when patterns don't match any failures" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})

            error = %RuntimeError{message: "timeout exceeded"}
            GenServer.cast(pid, {:test_finished, build_test(name: :t1, state: {:failed, [{:error, error, []}]})})
          end,
          opts: [filter_out: ["credentials"]],
          times_us: %{async: 0, sync: 0}
        )

      refute Map.has_key?(json["summary"], "filtered")
    end

    test "filtered count only counts failed tests, not passed" do
      json =
        run_formatter(
          fn pid ->
            GenServer.cast(pid, {:suite_started, seed: 1})

            # Passed test (should not be counted even if name contains pattern)
            GenServer.cast(pid, {:test_finished, build_test(name: :"test credentials work", state: nil)})

            # Failed test matching pattern
            cred_error = %RuntimeError{message: "credentials missing"}
            GenServer.cast(pid, {:test_finished, build_test(name: :t2, state: {:failed, [{:error, cred_error, []}]})})
          end,
          opts: [filter_out: ["credentials"]],
          times_us: %{async: 0, sync: 0}
        )

      # Only 1 filtered (the failed one, not the passed one)
      assert json["summary"]["filtered"] == 1
    end
  end
end
