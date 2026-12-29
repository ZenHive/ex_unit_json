defmodule ExUnitJSON.Config do
  @moduledoc """
  Centralized configuration handling for ExUnitJSON.

  Provides option parsing, validation, and retrieval. Options are stored
  in Application environment during test runs (single-instance, so this
  is acceptable).

  ## Options

    * `:summary_only` - When true, omit individual test results
    * `:failures_only` - When true, include only failed tests
    * `:first_failure` - When true, include only the first failed test
    * `:filter_out` - List of patterns to mark matching failures as filtered
    * `:output` - File path to write JSON output (default: stdout)
    * `:compact` - When true, output JSONL with minimal fields
    * `:group_by_error` - When true, add error_groups array grouping failures by message
    * `:quiet` - When true, suppress Logger output for clean JSON
    * `:hint` - Hint message string suggesting `--failed` (set by the Mix task,
      surfaced as a top-level `hint` key in the JSON output)
    * `:retry` - When false (via `--no-retry`), disable auto-retry of failed tests
    * `:merge_output` - When true (set by the Mix task in umbrella projects), merge
      into the document already in `:output` instead of overwriting it

  """

  @typedoc "Valid option keys for ExUnitJSON configuration"
  @type option ::
          :summary_only
          | :failures_only
          | :first_failure
          | :filter_out
          | :output
          | :compact
          | :group_by_error
          | :quiet
          | :hint
          | :retry
          | :merge_output

  @typedoc "Keyword list of ExUnitJSON options"
  @type opts :: [
          summary_only: boolean(),
          failures_only: boolean(),
          first_failure: boolean(),
          filter_out: [String.t()],
          output: String.t() | nil,
          compact: boolean(),
          group_by_error: boolean(),
          quiet: boolean(),
          hint: String.t(),
          retry: boolean(),
          merge_output: boolean()
        ]

  @valid_options [
    :summary_only,
    :failures_only,
    :first_failure,
    :filter_out,
    :output,
    :compact,
    :group_by_error,
    :quiet,
    :hint,
    :retry,
    :merge_output
  ]

  @doc """
  Gets options from Application environment.

  Returns validated options, filtering out any invalid keys.

  ## Examples

      Application.put_env(:ex_unit_json, :opts, summary_only: true)
      ExUnitJSON.Config.get_opts()
      #=> [summary_only: true]

      Application.put_env(:ex_unit_json, :opts, invalid_key: "ignored")
      ExUnitJSON.Config.get_opts()
      #=> []

  """
  @spec get_opts() :: opts()
  def get_opts do
    :ex_unit_json
    |> Application.get_env(:opts, [])
    |> validate_opts()
  end

  @doc """
  Checks if automatic retry-on-flaky is enabled via project config.

  Reads `config :ex_unit_json, :retry` directly from the application
  environment (default `true`), mirroring how `:enforce_failed` is read. This
  is a project-level setting evaluated before per-invocation `:opts` are stored,
  so it deliberately does not consult `get_opts/0`. The `--no-retry` flag is
  honored separately as a per-invocation opt by `Mix.Tasks.Test.Json`.
  """
  @spec retry?() :: boolean()
  def retry? do
    Application.get_env(:ex_unit_json, :retry, true)
  end

  @doc false
  # Validates and filters options to only known keys
  defp validate_opts(opts) when is_list(opts) do
    Keyword.take(opts, @valid_options)
  end

  defp validate_opts(_), do: []
end
