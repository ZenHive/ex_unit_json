defmodule ExUnitJSON.Trace.Store do
  @moduledoc """
  Bounded handoff from recorders to the formatter. The owner serializes writes,
  eviction and destructive reads, retaining at most 1,024 unconsumed traces.
  """

  use GenServer

  @limit 1_024

  @doc "Starts the store once, even when several tests start concurrently."
  @spec ensure_started() :: :ok
  def ensure_started do
    case GenServer.start(__MODULE__, [], name: __MODULE__) do
      {:ok, _pid} -> :ok
      {:error, {:already_started, _pid}} -> :ok
    end
  end

  @doc "Stores a trace, evicting the oldest outstanding entry at capacity."
  @spec put(term(), term()) :: :ok
  def put(key, value), do: GenServer.call(__MODULE__, {:put, key, value}, :infinity)

  @doc "Consumes a trace by execution key or finished ExUnit test."
  @spec take(term()) :: term() | nil
  def take(%ExUnit.Test{} = test) do
    GenServer.call(__MODULE__, {:finished, test.module, test.name, test.parameters, test.time})
  end

  def take(key), do: GenServer.call(__MODULE__, {:take, key})

  @doc "Drops outstanding entries at suite finish."
  @spec clear() :: :ok
  def clear, do: GenServer.call(__MODULE__, :clear)

  @impl GenServer
  def init([]), do: {:ok, []}

  @impl GenServer
  def handle_call({:put, key, value}, _from, entries) do
    rest = entries |> discard_previous(key) |> Enum.take(@limit - 1)
    {:reply, :ok, [{key, value} | rest]}
  end

  # ExUnit omits the test pid and setup context from formatter events. Prefer
  # the exact result sent to the runner. Overflow or a killed test can leave
  # only the parameter identity. Never guess between indistinguishable runs.
  def handle_call({:finished, mod, name, params, time}, _from, entries) do
    exact = for {{^mod, ^name, ^params, ^time, _} = key, _} <- entries, do: key

    case exact do
      [key] -> pop(entries, key)
      [] -> take_fallback(entries, mod, name, params)
      _ -> {:reply, nil, entries}
    end
  end

  def handle_call({:take, key}, _from, entries), do: pop(entries, key)
  def handle_call(:clear, _from, _entries), do: {:reply, :ok, []}

  # Two setup callbacks can see different context fields in the same process.
  @spec discard_previous(list(), term()) :: list()
  defp discard_previous(entries, {mod, name, _, _, pid}) when is_pid(pid) do
    Enum.reject(entries, &match?({{^mod, ^name, _, _, ^pid}, _}, &1))
  end

  defp discard_previous(entries, key), do: List.keydelete(entries, key, 0)

  @spec take_fallback(list(), module(), atom(), map()) :: {:reply, term(), list()}
  defp take_fallback(entries, mod, name, params) do
    fields = Map.keys(params)

    matches =
      for {{^mod, ^name, context, nil, _} = key, _} <- entries,
          Map.take(context, fields) === params,
          do: key

    case matches do
      [key] -> pop(entries, key)
      _ -> {:reply, nil, entries}
    end
  end

  @spec pop(list(), term()) :: {:reply, term(), list()}
  defp pop(entries, key) do
    case List.keytake(entries, key, 0) do
      {{_, value}, rest} -> {:reply, value, rest}
      nil -> {:reply, nil, entries}
    end
  end
end
