defmodule ExUnitJSON.TraceTest do
  # async: false — touches the singleton Store and :ex_unit_json env.
  use ExUnit.Case, async: false

  alias ExUnitJSON.Formatter
  alias ExUnitJSON.Trace
  alias ExUnitJSON.Trace.Recorder
  alias ExUnitJSON.Trace.Store

  setup do
    Store.ensure_started()
    Store.clear()

    original = Application.get_env(:ex_unit_json, :opts)

    on_exit(fn ->
      if original == nil do
        Application.delete_env(:ex_unit_json, :opts)
      else
        Application.put_env(:ex_unit_json, :opts, original)
      end
    end)

    :ok
  end

  describe "Store" do
    test "ensure_started/0 is idempotent" do
      assert :ok = Store.ensure_started()
      assert :ok = Store.ensure_started()
      assert is_pid(GenServer.whereis(Store))
    end

    test "put/take round-trips and removes the entry" do
      assert :ok = Store.put({:m, :t}, %{messages: []})
      assert %{messages: []} = Store.take({:m, :t})
      assert nil == Store.take({:m, :t})
    end

    test "take/1 returns nil for an unknown key" do
      assert nil == Store.take({:nope, :nope})
    end

    test "same-parameter executions can be consumed out of order" do
      test = failed_test(SomeMod, :same, %{trace_messages: true})
      Store.put({SomeMod, :same, %{}, 100, make_ref()}, :first)
      Store.put({SomeMod, :same, %{}, 200, make_ref()}, :second)
      assert Store.take(test) == :first
      assert Store.take(%{test | time: 200}) == :second
    end

    test "does not guess when two results are indistinguishable" do
      test = failed_test(SomeMod, :same, %{trace_messages: true})
      first = {SomeMod, :same, %{}, 100, make_ref()}
      second = {SomeMod, :same, %{}, 100, make_ref()}
      Store.put(first, :first)
      Store.put(second, :second)
      assert Store.take(test) == nil
      assert Store.take(first) == :first
      assert Store.take(second) == :second
    end

    test "fallback handles overlapping parameters and repeated setup with additional context" do
      test = failed_test(SomeMod, :same, %{trace_messages: true})
      Store.put({SomeMod, :same, %{a: 1}, nil, self()}, :old)
      Store.put({SomeMod, :same, %{a: 1, setup: true}, nil, self()}, :new)
      Store.put({SomeMod, :same, %{a: 1, b: 2}, nil, make_ref()}, :specific)
      assert Store.take(%{test | parameters: %{a: 1, b: 2}}) == :specific
      assert Store.take(%{test | parameters: %{a: 1}}) == :new
    end

    test "evicts the oldest unconsumed trace without suite cleanup" do
      for n <- 1..1_025, do: Store.put(n, n)
      assert Store.take(1) == nil
      assert Store.take(2) == 2
      assert Store.take(1_025) == 1_025
    end

    test "clear/0 drops all entries" do
      Store.put({:a, :a}, %{messages: []})
      Store.put({:b, :b}, %{messages: []})
      assert :ok = Store.clear()
      assert nil == Store.take({:a, :a})
      assert nil == Store.take({:b, :b})
    end
  end

  describe "Recorder" do
    test "captures send/receive of the traced tree and stores on monitored DOWN" do
      key = {__MODULE__, :recorder_basic}

      target =
        spawn(fn ->
          receive do
            {:go, from} ->
              send(from, :ack)

              receive do
                :stop -> :ok
              end
          end
        end)

      {:ok, recorder} = Recorder.start(key, cap: 10)
      :ok = Recorder.attach(recorder, [target], target)
      tref = Process.monitor(target)

      send(target, {:go, self()})
      assert_receive :ack
      send(target, :stop)
      # Wait for the target to die so the recorder's own DOWN is enqueued before
      # await/1, then flush+store deterministically (delivery confirmation inside).
      assert_receive {:DOWN, ^tref, :process, ^target, _}, 1_000
      :ok = Recorder.await(recorder)

      data = Store.take(key)
      assert %{messages: messages, overflow: false} = data
      refute messages == []
      assert Enum.any?(messages, &(&1[:dir] == :send and &1.msg == :ack))
      assert Enum.any?(messages, &(&1[:dir] == :receive and &1.msg == {:go, self()}))
      # all events carry a non-negative relative timestamp
      assert Enum.all?(messages, &(is_integer(&1.t_us) and &1.t_us >= 0))
    end

    test "ring buffer is bounded by :cap and reports dropped count" do
      key = {__MODULE__, :recorder_cap}

      target =
        spawn(fn ->
          loop = fn loop ->
            receive do
              :stop -> :ok
              _other -> loop.(loop)
            end
          end

          loop.(loop)
        end)

      {:ok, recorder} = Recorder.start(key, cap: 3)
      :ok = Recorder.attach(recorder, [target], target)
      tref = Process.monitor(target)

      for n <- 1..20, do: send(target, {:msg, n})
      send(target, :stop)
      assert_receive {:DOWN, ^tref, :process, ^target, _}, 1_000
      :ok = Recorder.await(recorder)

      data = Store.take(key)
      assert Enum.map(data.messages, & &1.msg) == [{:msg, 19}, {:msg, 20}, :stop]
      assert data.dropped == 18
    end

    test "samples descendants and reports backlogs without copying oversized queues or inspecting external destinations" do
      parent = self()
      key = make_ref()

      sink = fn ->
        receive do
          :stop -> :ok
        end
      end

      external = spawn_link(sink)
      send(external, :private)

      target =
        spawn(fn ->
          receive do
            :go ->
              child = spawn(sink)
              busy = spawn(sink)
              send(external, :external)
              send(child, :pending)
              for n <- 1..4, do: send(busy, n)
              send(parent, {:ready, child, busy})

              receive do
                :crash -> exit(:boom)
              end
          end
        end)

      {:ok, recorder} = Recorder.start(key, cap: 3)
      :ok = Recorder.attach(recorder, [target], target)
      ref = Process.monitor(target)
      send(target, :go)
      assert_receive {:ready, child, busy}, 1_000
      on_exit(fn -> for pid <- [child, busy, external], do: send(pid, :stop) end)
      assert {:message_queue_len, 4} = Process.info(busy, :message_queue_len)
      assert {:message_queue_len, 2} = Process.info(external, :message_queue_len)
      send(target, :crash)
      assert_receive {:DOWN, ^ref, :process, ^target, :boom}, 1_000
      assert :ok = Recorder.await(recorder)
      boxes = Map.new(Store.take(key).mailboxes, &{&1.pid, &1})
      assert map_size(boxes) == 2
      refute Map.has_key?(boxes, external)
      assert %{approx: true, messages: [:pending], message_queue_len: 1} = boxes[child]
      assert %{approx: true, messages: [], message_queue_len: 4} = boxes[busy]
    end

    test "await propagates recorder failure" do
      {:ok, recorder} = Recorder.start(make_ref())
      ref = Process.monitor(recorder)
      Process.exit(recorder, :kill)
      assert_receive {:DOWN, ^ref, :process, ^recorder, :killed}
      assert {:noproc, _} = catch_exit(Recorder.await(recorder))
    end

    test "hard event budget stops tracing and flags overflow" do
      key = {__MODULE__, :recorder_budget}
      target = spawn(echo_loop())

      {:ok, recorder} = Recorder.start(key, cap: 100, budget: 3)
      :ok = Recorder.attach(recorder, [target], target)
      tref = Process.monitor(target)

      for n <- 1..50, do: send(target, {:m, n})
      send(target, :stop)
      assert_receive {:DOWN, ^tref, :process, ^target, _}, 1_000
      :ok = Recorder.await(recorder)

      data = Store.take(key)
      # overflow is the "incomplete, unknown remainder" signal; with budget <= cap
      # no ring eviction occurs, so `dropped` (eviction count) stays 0.
      assert data.overflow == true
    end

    test "infrastructure io messages are filtered out" do
      key = {__MODULE__, :recorder_noise}
      target = spawn(echo_loop())

      {:ok, recorder} = Recorder.start(key, cap: 50)
      :ok = Recorder.attach(recorder, [target], target)
      tref = Process.monitor(target)

      send(target, {:io_request, self(), make_ref(), {:put_chars, :unicode, "noise"}})
      send(target, {:real, 1})
      send(target, :stop)
      assert_receive {:DOWN, ^tref, :process, ^target, _}, 1_000
      :ok = Recorder.await(recorder)

      data = Store.take(key)
      refute Enum.any?(data.messages, &match?({:io_request, _, _, _}, &1.msg))
      assert Enum.any?(data.messages, &(&1.msg == {:real, 1}))
    end

    test "ignores unexpected messages and clamps a non-positive cap" do
      {:ok, recorder} = Recorder.start({__MODULE__, :recorder_misc}, cap: 0)
      send(recorder, :unexpected_message)
      assert %{cap: 50} = :sys.get_state(recorder)
      GenServer.stop(recorder)
      assert %{messages: []} = Store.take({__MODULE__, :recorder_misc})
    end

    test "captures a send to a dead process (send_to_non_existing_process)" do
      key = {__MODULE__, :recorder_dead_send}

      # A pid that is already dead by the time the traced process sends to it.
      dead = spawn(fn -> :ok end)
      dref = Process.monitor(dead)
      assert_receive {:DOWN, ^dref, :process, ^dead, _}

      target =
        spawn(fn ->
          receive do
            {:go, d} ->
              send(d, :into_the_void)

              receive do
                :stop -> :ok
              end
          end
        end)

      {:ok, recorder} = Recorder.start(key, cap: 50)
      :ok = Recorder.attach(recorder, [target], target)
      tref = Process.monitor(target)

      send(target, {:go, dead})
      send(target, :stop)
      assert_receive {:DOWN, ^tref, :process, ^target, _}, 1_000
      :ok = Recorder.await(recorder)

      data = Store.take(key)
      assert Enum.any?(data.messages, &(&1.msg == :into_the_void))
    end
  end

  describe "Trace.setup/1 no-op" do
    test "is a zero-cost no-op without a truthy tag" do
      assert :ok = Trace.setup(%{})
      assert :ok = Trace.setup(%{trace_messages: nil})
      assert :ok = Trace.setup(%{trace_messages: false})
    end
  end

  # Exercises the truthy `setup` path in a real test process (so `on_exit` and
  # the test-supervisor lookup work, and the code is covered). The actual JSON
  # emission is asserted by the subprocess integration test in test_json_test.exs.
  describe "Trace.setup/1 wired into a real test" do
    setup {Trace, :setup}

    @tag trace_messages: true
    test "a traced test runs normally and exchanges messages" do
      parent = self()
      pid = spawn(fn -> receive(do: ({:ping, from} -> send(from, :pong))) end)
      send(pid, {:ping, parent})
      assert_receive :pong
    end
  end

  test "concurrent ExUnit variants share a session name and retain separate ten-event rings" do
    # Delay both formatter lookups until both on_exit callbacks have flushed.
    code = ~S"""
    defmodule Variants do
      use ExUnit.Case, async: true, parameterize: [%{variant: :left}, %{variant: :right}]
      setup {ExUnitJSON.Trace, :setup}

      @tag trace_messages: 10
      test "exchange", %{variant: variant} do
        send(:coordinator, {:ready, self()})
        assert_receive :go, 5_000
        for i <- 1..20, do: send(:coordinator, {variant, i})
        flunk("intentional")
      end
    end

    run = Task.async(fn -> ExUnit.run() end)
    pids = for _ <- 1..2 do
      receive do {:ready, pid} -> pid after 5_000 -> raise "no overlap" end
    end
    [_, _] = for {:ex_unit_json_trace, id} <- :trace.session_info(:all), do: id
    Enum.each(pids, &send(&1, :go))
    %{failures: 2} = Task.await(run)
    for _ <- 1..2 do
      receive do
        {:done, test} ->
          {:noreply, %{tests: [encoded]}} =
            ExUnitJSON.Formatter.handle_cast({:test_finished, test}, %ExUnitJSON.Formatter{})
          IO.puts(:json.encode(%{variant: test.parameters.variant, trace: encoded.trace}))
      after
        1_000 -> raise "missing result"
      end
    end
    """

    results = run_fixture(code)
    assert Enum.sort(Enum.map(results, & &1["variant"])) == ["left", "right"]

    for %{"variant" => variant, "trace" => trace} <- results do
      msgs = Enum.map(trace["messages"], & &1["msg"])
      assert length(msgs) == 10
      assert trace["dropped"] > 0
      assert "{:#{variant}, 20}" in msgs
      refute "{:#{variant}, 1}" in msgs
      other = if variant == "left", do: "right", else: "left"
      refute Enum.any?(msgs, &String.starts_with?(&1, "{:#{other},"))
    end
  end

  test "duplicate template and module setup preserve the trace for one execution" do
    code = ~S"""
    defmodule TracedCase do
      use ExUnit.CaseTemplate
      setup {ExUnitJSON.Trace, :setup}
    end

    defmodule Duplicate do
      use TracedCase
      setup {ExUnitJSON.Trace, :setup}

      @tag trace_messages: true
      test "duplicate" do
        send(:coordinator, :marker)
        flunk("intentional")
      end
    end

    %{failures: 1} = ExUnit.run()
    receive do
      {:done, test} ->
        %{messages: events} = ExUnitJSON.Trace.Store.take(test)
        nil = ExUnitJSON.Trace.Store.take(test)
        IO.puts(:json.encode(Enum.count(events, &(&1.msg == :marker))))
    after
      1_000 -> raise "missing result"
    end
    """

    assert run_fixture(code) == [1]
  end

  test "timeout and budget overflow retain each parameterized execution without a result timestamp" do
    code = ~S"""
    # Timed-out test supervisors log their expected :killed exit.
    Logger.configure(level: :critical)

    defmodule Fallback do
      use ExUnit.Case, async: true, parameterize: [%{variant: :left}, %{variant: :right}]
      setup {ExUnitJSON.Trace, :setup}
      @moduletag trace_messages: true

      @tag timeout: 500
      test "timeout", %{variant: variant} do
        send(:coordinator, {:marker, variant})
        receive do :never -> :ok end
      end

      test "overflow", %{variant: variant} do
        for _ <- 1..5_100, do: send(:coordinator, {:marker, variant})
        flunk("intentional")
      end
    end

    %{failures: 4} = ExUnit.run()
    for _ <- 1..4 do
      receive do
        {:done, test} ->
          if test.name == :"test timeout" do
            {:failed, [{:error, %ExUnit.TimeoutError{}, _}]} = test.state
          end
          %{messages: messages, overflow: overflow} = ExUnitJSON.Trace.Store.take(test)
          markers = for %{msg: {:marker, value}} <- messages, do: value
          IO.puts(:json.encode([test.name, test.parameters.variant, overflow, Enum.uniq(markers)]))
      after
        1_000 -> raise "missing result"
      end
    end
    """

    assert Enum.sort(run_fixture(code)) == [
             ["test overflow", "left", true, ["left"]],
             ["test overflow", "right", true, ["right"]],
             ["test timeout", "left", false, ["left"]],
             ["test timeout", "right", false, ["right"]]
           ]
  end

  describe "Formatter + encoder integration" do
    test "failing traced test emits a trace block" do
      key = {SomeMod, :"test fails with trace", %{}, 100, make_ref()}
      Store.put(key, sample_trace())

      output =
        run_formatter([
          failed_test(SomeMod, :"test fails with trace", %{trace_messages: true})
        ])

      test = single_test(output)
      assert test["state"] == "failed"
      assert %{"messages" => [_ | _], "overflow" => false} = test["trace"]
    end

    test "passing traced test discards the trace block" do
      key = {SomeMod, :"test passes with trace", %{}, 100, make_ref()}
      Store.put(key, sample_trace())

      output =
        run_formatter(
          [passed_test(SomeMod, :"test passes with trace", %{trace_messages: true})],
          failures_only: false
        )

      test = single_test(output)
      assert test["state"] == "passed"
      refute Map.has_key?(test, "trace")
      # the buffer was consumed from the Store even though it was not emitted
      assert nil == Store.take(key)
    end

    test "failing untagged test is unchanged (no trace, no Store lookup)" do
      output =
        run_formatter([
          failed_test(SomeMod, :"test fails untagged", %{})
        ])

      test = single_test(output)
      assert test["state"] == "failed"
      refute Map.has_key?(test, "trace")
    end
  end

  describe "JSONEncoder.encode_test/2" do
    test "nil trace data yields the same map as encode_test/1" do
      test = failed_test(SomeMod, :t, %{})
      assert ExUnitJSON.JSONEncoder.encode_test(test, nil) == ExUnitJSON.JSONEncoder.encode_test(test)
    end

    test "shapes messages and mailboxes into JSON-safe values" do
      test = failed_test(SomeMod, :t, %{trace_messages: true})
      encoded = ExUnitJSON.JSONEncoder.encode_test(test, sample_trace())

      assert %{
               messages: [
                 %{dir: "send", from: _, to: _, msg: _, t_us: 0},
                 %{dir: "recv", pid: _, msg: _, t_us: 1}
               ],
               mailboxes: [%{pid: _, registered: "my_server", messages: [_], approx: true}],
               overflow: false,
               dropped: 0
             } = encoded.trace
    end
  end

  # --- helpers ---

  @spec run_fixture(String.t()) :: list()
  defp run_fixture(body) do
    code =
      ~S"""
      ExUnit.start(autorun: false, formatters: [Relay], max_cases: 2)
      Process.register(self(), :coordinator)
      Code.ensure_loaded!(Exception)
      Code.ensure_loaded!(ExUnit.AssertionError)

      defmodule Relay do
        use GenServer
        def init(_), do: {:ok, nil}
        def handle_cast({:test_finished, test}, state) do
          send(:coordinator, {:done, test})
          {:noreply, state}
        end
        def handle_cast(_, state), do: {:noreply, state}
      end

      """ <> body

    path = Application.app_dir(:ex_unit_json, "ebin")
    {output, status} = System.cmd("elixir", ["--erl", "+S 2", "-pa", path, "-e", code], stderr_to_stdout: true)
    assert status == 0, output
    output |> String.split("\n", trim: true) |> Enum.map(&:json.decode/1)
  end

  defp sample_trace do
    %{
      messages: [
        %{dir: :send, from: self(), to: self(), msg: {:req, 1}, t_us: 0},
        %{dir: :receive, pid: self(), msg: {:reply, :ok}, t_us: 1}
      ],
      mailboxes: [%{pid: self(), registered: :my_server, messages: [:pending], approx: true}],
      overflow: false,
      dropped: 0
    }
  end

  defp failed_test(module, name, tags) do
    %ExUnit.Test{
      name: name,
      module: module,
      state: {:failed, [{:error, %RuntimeError{message: "boom"}, []}]},
      time: 100,
      tags: Map.merge(%{file: "test/x_test.exs", line: 1, async: false}, tags)
    }
  end

  defp passed_test(module, name, tags) do
    %ExUnit.Test{
      name: name,
      module: module,
      state: nil,
      time: 100,
      tags: Map.merge(%{file: "test/x_test.exs", line: 1, async: false}, tags)
    }
  end

  defp run_formatter(tests, extra_opts \\ []) do
    output_file = Path.join(System.tmp_dir!(), "trace_test_#{:erlang.unique_integer([:positive])}.json")
    Application.put_env(:ex_unit_json, :opts, [output: output_file] ++ extra_opts)
    pid = start_supervised!({Formatter, []})
    on_exit(fn -> File.rm(output_file) end)
    Enum.each(tests, fn test -> GenServer.cast(pid, {:test_finished, test}) end)

    GenServer.cast(pid, {:suite_finished, %{async: 1000, sync: 500}})
    GenServer.call(pid, :get_state)

    output_file |> File.read!() |> :json.decode()
  end

  defp single_test(%{"tests" => [test]}), do: test

  # A process that consumes any message until told to stop.
  defp echo_loop do
    fn ->
      loop = fn loop ->
        receive do
          :stop -> :ok
          _other -> loop.(loop)
        end
      end

      loop.(loop)
    end
  end
end
