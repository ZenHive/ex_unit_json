defmodule ExUnitJSON.CompactOutput do
  @moduledoc """
  Compact JSONL output format for ExUnitJSON.

  Provides functionality for the `--compact` option, which outputs one JSON
  object per line with minimal fields for efficient streaming and parsing.

  ## Format

  Each test is output as a single line JSON object with compact keys:
  - `f` - File path with line number (e.g., "test/my_test.exs:42")
  - `n` - Test name
  - `s` - Test state (passed, failed, skipped, excluded, invalid)
  - `e` - Error message first line (only for failed tests)
  - `x` - Filtered flag (only when true)

  The last line is a summary object: `{"summary": {...}}`. When a module failed
  as a whole (e.g. in `setup_all`), it also has a `module_failures` list whose
  entries use the same `f` (without line), `n`, `s` and `e` keys.
  """

  @doc """
  Renders a decoded result document as compact JSONL.

  Returns one JSON object per line, ending with the summary. Documents without
  `"tests"` (`--summary-only`) render as just the summary line.

  ## Examples

      build_compact_output(%{
        "tests" => [%{"name" => "test", "file" => "test.exs", "line" => 1, "state" => "passed", ...}],
        "summary" => %{"total" => 1, "passed" => 1, ...}
      })
      #=> "{\\"f\\":\\"test.exs:1\\",\\"n\\":\\"test\\",\\"s\\":\\"passed\\"}\\n{\\"summary\\":{...}}\\n"

  """
  @spec build_compact_output(ExUnitJSON.Retry.document()) :: iodata()
  def build_compact_output(%{"summary" => summary} = doc) do
    test_lines = for test <- Map.get(doc, "tests", []), do: compact_entry(test, "#{test["file"]}:#{test["line"]}")

    summary_line =
      case Map.get(doc, "module_failures", []) do
        [] -> %{"summary" => summary}
        modules -> %{"summary" => summary, "module_failures" => Enum.map(modules, &compact_entry(&1, &1["file"]))}
      end

    Enum.map(test_lines ++ [summary_line], &[JSON.encode_to_iodata!(&1), "\n"])
  end

  defp compact_entry(entry, location) do
    base = %{"f" => location, "n" => entry["name"], "s" => entry["state"]}
    base = if entry["filtered"], do: Map.put(base, "x", true), else: base

    # Add error message (first line only) for failed entries
    case entry do
      %{"state" => "failed", "failures" => [failure | _]} -> Map.put(base, "e", first_line(failure["message"] || ""))
      _ -> base
    end
  end

  defp first_line(message) do
    message |> String.trim() |> String.split("\n", parts: 2) |> hd() |> String.trim()
  end
end
