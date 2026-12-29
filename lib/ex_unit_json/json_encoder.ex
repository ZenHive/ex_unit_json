defmodule ExUnitJSON.JSONEncoder do
  @moduledoc """
  Encodes ExUnit test structures to JSON-serializable maps.

  This module handles the conversion of ExUnit structs (tests, failures,
  stacktraces) into plain maps that can be serialized to JSON using
  Elixir's built-in `JSON` module.

  Encoding is total: any term ExUnit can hand over (struct tags, improper lists,
  arbitrary map keys, invalid UTF-8) yields a map that `JSON.encode!/1` accepts.
  Absent values are `nil` and serialize as `null`.
  """

  # Truncation limits for large values in assertion errors
  # Kept small to reduce JSON output size for AI agents
  @value_char_limit 500
  @expr_char_limit 200
  @collection_item_limit 50
  @printable_limit 500

  # Placeholder ExUnit stores in fields that carry no value (e.g. after flunk/1)
  @no_value :ex_unit_no_meaningful_value

  # Internal ExUnit tag keys to filter out (moved to top-level or metadata)
  @internal_tag_keys [
    :registered,
    :file,
    :line,
    :describe,
    :describe_line,
    :async,
    :module,
    :test,
    :test_type,
    :test_group
  ]

  @typedoc "An ExUnit test struct"
  @type test :: %ExUnit.Test{}

  @typedoc """
  Test state as returned by ExUnit.

  - `nil` - test passed
  - `{:failed, failures}` - test failed with list of failure tuples
  - `{:skipped, message}` - test was skipped
  - `{:excluded, message}` - test was excluded by filters
  - `{:invalid, module}` - test module is invalid
  """
  @type test_state ::
          nil
          | {:failed, list()}
          | {:skipped, binary()}
          | {:excluded, binary()}
          | {:invalid, module()}

  @typedoc "JSON-serializable test result map"
  @type encoded_test :: %{
          name: String.t(),
          module: String.t(),
          file: String.t() | nil,
          line: non_neg_integer() | nil,
          state: String.t(),
          duration_us: non_neg_integer(),
          tags: map(),
          failures: list(map())
        }

  @doc """
  Encodes an `ExUnit.Test` struct to a JSON-serializable map.

  ## Examples

      test = %ExUnit.Test{name: :"test example", state: nil, time: 1000}
      encode_test(test)
      %{name: "test example", state: "passed", duration_us: 1000, ...}

  """
  @spec encode_test(test()) :: encoded_test()
  def encode_test(%ExUnit.Test{} = test) do
    %{
      name: to_string(test.name),
      module: inspect(test.module),
      file: make_relative(test.tags[:file]),
      line: test.tags[:line],
      state: encode_state(test.state),
      duration_us: test.time,
      tags: encode_tags(test.tags),
      failures: encode_failure(test.state)
    }
  end

  @doc """
  Encodes a test struct and attaches captured message-trace data (if any).

  `trace_data` is the map produced by `ExUnitJSON.Trace.Recorder` (or `nil`). When
  present, a `"trace"` key is added alongside `failures`. Used by the formatter for
  failing tests that opted into `@tag trace_messages`.
  """
  @spec encode_test(test(), map() | nil) :: map()
  def encode_test(%ExUnit.Test{} = test, nil), do: encode_test(test)

  def encode_test(%ExUnit.Test{} = test, trace_data) when is_map(trace_data) do
    test
    |> encode_test()
    |> Map.put(:trace, encode_trace(trace_data))
  end

  @doc false
  # Encodes recorder trace data to a JSON-safe map.
  @spec encode_trace(map()) :: map()
  defp encode_trace(%{messages: messages, mailboxes: mailboxes, overflow: overflow, dropped: dropped}) do
    %{
      messages: Enum.map(messages, &encode_trace_message/1),
      mailboxes: Enum.map(mailboxes, &encode_mailbox/1),
      overflow: overflow,
      dropped: dropped
    }
  end

  @doc false
  defp encode_trace_message(%{dir: :send, from: from, to: to, msg: msg, t_us: t_us}) do
    %{dir: "send", from: inspect(from), to: inspect(to), msg: truncate_and_inspect(msg), t_us: t_us}
  end

  defp encode_trace_message(%{dir: :receive, pid: pid, msg: msg, t_us: t_us}) do
    %{dir: "recv", pid: inspect(pid), msg: truncate_and_inspect(msg), t_us: t_us}
  end

  @doc false
  defp encode_mailbox(%{pid: pid, registered: registered, messages: messages, approx: approx}) do
    %{
      pid: inspect(pid),
      registered: encode_registered(registered),
      messages: Enum.map(messages, &truncate_and_inspect/1),
      approx: approx
    }
  end

  @doc false
  defp encode_registered(nil), do: nil
  defp encode_registered(name) when is_atom(name), do: to_string(name)

  @doc """
  Encodes a test state to a string representation.

  ## State mappings

  - `nil` -> `"passed"`
  - `{:failed, _}` -> `"failed"`
  - `{:skipped, _}` -> `"skipped"`
  - `{:excluded, _}` -> `"excluded"`
  - `{:invalid, _}` -> `"invalid"`
  """
  @spec encode_state(test_state()) :: String.t()
  def encode_state(nil), do: "passed"
  def encode_state({:failed, _}), do: "failed"
  def encode_state({:skipped, _}), do: "skipped"
  def encode_state({:excluded, _}), do: "excluded"
  def encode_state({:invalid, _}), do: "invalid"

  @doc """
  Encodes test tags, filtering out internal ExUnit keys.

  Removes internal ExUnit keys and converts remaining tags to JSON-safe values.
  Keys starting with `:ex_` are also filtered as they are ExUnit internal.
  """
  @spec encode_tags(map()) :: map()
  def encode_tags(tags) when is_map(tags) do
    tags
    |> Enum.reject(&internal_tag?/1)
    |> Map.new(&encode_tag_entry/1)
  end

  def encode_tags(_), do: %{}

  @doc false
  # Checks if a tag entry should be filtered out
  defp internal_tag?({_key, @no_value}), do: true
  defp internal_tag?({key, _value}) when key in @internal_tag_keys, do: true

  defp internal_tag?({key, _value}) when is_atom(key) do
    key |> Atom.to_string() |> String.starts_with?("ex_")
  end

  defp internal_tag?(_), do: false

  @doc false
  # Converts a tag key-value pair to JSON-safe format
  defp encode_tag_entry({key, value}) do
    {stringify(key), encode_tag_value(value)}
  end

  @doc false
  # Converts tag values to JSON-serializable format
  # NOTE: nil and booleans must come before stringify/1 since they are atoms
  defp encode_tag_value(value) when is_nil(value) or is_boolean(value) or is_number(value), do: value

  defp encode_tag_value(value) when is_list(value) do
    if List.improper?(value), do: stringify(value), else: Enum.map(value, &encode_tag_value/1)
  end

  defp encode_tag_value(value) when is_map(value) and not is_struct(value) do
    Map.new(value, &encode_tag_entry/1)
  end

  defp encode_tag_value(value), do: stringify(value)

  @doc false
  # Converts any term to a valid UTF-8 string
  @spec stringify(term()) :: String.t()
  defp stringify(value) when is_binary(value), do: String.replace_invalid(value)
  defp stringify(value) when is_atom(value), do: Atom.to_string(value)
  defp stringify(value), do: safe_inspect(value)

  @doc false
  # Custom Inspect implementations may return arbitrary bytes, throw or exit
  # (inspect/2 only guards against raises). `structs: false` bypasses them.
  @spec safe_inspect(term(), keyword()) :: String.t()
  defp safe_inspect(value, opts \\ []) do
    value |> inspect(opts) |> String.replace_invalid()
  catch
    _kind, _reason -> inspect(value, Keyword.put(opts, :structs, false))
  end

  @doc """
  Encodes failure details from a failed test.

  Handles assertion errors specially to extract left/right values.
  """
  @spec encode_failure(test_state()) :: list(map())
  def encode_failure({:failed, failures}) when is_list(failures) do
    Enum.map(failures, &encode_single_failure/1)
  end

  def encode_failure(_state), do: []

  @doc false
  # Encodes a single failure tuple {kind, error, stacktrace}
  defp encode_single_failure({kind, error, stacktrace}) do
    base = %{
      kind: encode_failure_kind(kind, error),
      message: format_error_message(error),
      stacktrace: encode_stacktrace(stacktrace)
    }

    maybe_add_assertion(base, error)
  end

  @doc false
  # Maps failure kind to string, detecting assertion errors
  defp encode_failure_kind(_kind, %ExUnit.AssertionError{}), do: "assertion"
  defp encode_failure_kind(:error, _error), do: "error"
  defp encode_failure_kind(:exit, _error), do: "exit"
  defp encode_failure_kind(:throw, _error), do: "throw"
  defp encode_failure_kind(kind, _error), do: safe_inspect(kind)

  @doc false
  # Safely extracts error message. message/1 callbacks may throw or exit, e.g.
  # when they inspect a value whose Inspect implementation does.
  defp format_error_message(error) when is_exception(error) do
    error |> Exception.message() |> String.replace_invalid()
  catch
    _kind, _reason -> safe_inspect(error)
  end

  defp format_error_message(error), do: safe_inspect(error)

  @doc false
  # Adds assertion details for ExUnit.AssertionError
  defp maybe_add_assertion(base, %ExUnit.AssertionError{} = error) do
    assertion = %{
      left: encode_operand(error.left),
      right: encode_operand(error.right),
      expr: format_expr(error.expr)
    }

    Map.put(base, :assertion, assertion)
  end

  defp maybe_add_assertion(base, _error), do: base

  @doc false
  # Inspects an assertion operand. Absent operands become nil (JSON null), which
  # keeps them distinct from an actual nil operand ("nil").
  defp encode_operand(@no_value), do: nil
  defp encode_operand(value), do: truncate_and_inspect(value)

  @doc false
  # Formats assertion expression to string with truncation
  defp format_expr(expr) when expr in [nil, @no_value], do: nil

  defp format_expr(expr) do
    str = expr_to_string(expr)

    if String.length(str) > @expr_char_limit do
      String.slice(str, 0, @expr_char_limit) <> "..."
    else
      str
    end
  end

  @doc false
  # Libraries can raise AssertionError with an expr that is not valid AST,
  # which Macro.to_string/1 rejects by raising.
  defp expr_to_string(expr) do
    expr |> Macro.to_string() |> String.replace_invalid()
  catch
    _kind, _reason -> safe_inspect(expr)
  end

  @doc false
  # Inspects value with truncation limits for JSON safety
  defp truncate_and_inspect(value) do
    inspected = safe_inspect(value, limit: @collection_item_limit, printable_limit: @printable_limit)

    if String.length(inspected) > @value_char_limit do
      String.slice(inspected, 0, @value_char_limit) <> "..."
    else
      inspected
    end
  end

  @doc """
  Encodes a stacktrace to a list of frame maps.

  Each frame contains file, line, and optionally module, function, arity, and app.
  """
  @spec encode_stacktrace(list()) :: list(map())
  def encode_stacktrace(stacktrace) when is_list(stacktrace) do
    Enum.map(stacktrace, &encode_stacktrace_frame/1)
  end

  def encode_stacktrace(_), do: []

  @doc false
  # Encodes a single stacktrace frame
  defp encode_stacktrace_frame({module, function, arity, location}) do
    %{
      module: if(module != nil, do: safe_inspect(module)),
      function: if(function != nil, do: stringify(function)),
      arity: normalize_arity(arity),
      file: get_location_file(location),
      line: get_location_line(location),
      app: get_app(module)
    }
  end

  defp encode_stacktrace_frame(_) do
    %{module: nil, function: nil, arity: nil, file: nil, line: nil, app: nil}
  end

  @doc false
  # Normalizes arity (can be integer or list of args)
  defp normalize_arity(arity) when is_integer(arity), do: arity
  defp normalize_arity(args) when is_list(args), do: if(!List.improper?(args), do: length(args))
  defp normalize_arity(_), do: nil

  @doc false
  # Extracts file from stacktrace location and makes it relative
  defp get_location_file(location), do: location |> get_location(:file) |> make_relative()

  @doc false
  # Extracts line from stacktrace location
  defp get_location_line(location) do
    case get_location(location, :line) do
      line when is_integer(line) -> line
      _ -> nil
    end
  end

  @doc false
  # Reads a location entry, tolerating locations that are not proper lists
  defp get_location(location, key) when is_list(location) do
    if !List.improper?(location), do: Keyword.get(location, key)
  end

  defp get_location(_, _key), do: nil

  @doc false
  # Gets application name for a module
  defp get_app(module) when is_atom(module) do
    case :application.get_application(module) do
      {:ok, app} -> to_string(app)
      :undefined -> nil
    end
  end

  defp get_app(_), do: nil

  @doc false
  # Makes file paths relative to the current working directory.
  # Reduces JSON output size and improves readability for AI agents.
  @spec make_relative(term()) :: String.t() | nil
  def make_relative(nil), do: nil

  def make_relative(path) do
    path
    |> path_to_string()
    |> Path.relative_to_cwd()
    |> String.replace_invalid()
  end

  @doc false
  # Erlang stacktraces carry charlist paths; hand-built ones can hold any term
  defp path_to_string(path) do
    IO.chardata_to_string(path)
  rescue
    _ -> safe_inspect(path)
  end
end
