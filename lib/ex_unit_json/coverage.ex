defmodule ExUnitJSON.Coverage do
  @moduledoc """
  Coverage collection for ExUnitJSON.

  Note: Unit tests for this module directly manipulate `:cover` state.
  They work fine with coverage OFF (default) but conflict with `--cover`.
  Run with: `mix test.json test/ex_unit_json/coverage_test.exs`

  Provides functions to start, collect, and stop code coverage analysis
  using Erlang's `:cover` module. Outputs machine-readable coverage data
  that can be merged into JSON test output.

  ## Usage

  Coverage is typically managed by the `mix test.json` task:

      # Coverage off by default (faster)
      mix test.json

      # Enable coverage
      mix test.json --cover

  ## Direct Usage

      ExUnitJSON.Coverage.start()
      # ... run tests ...
      coverage = ExUnitJSON.Coverage.collect()
      ExUnitJSON.Coverage.stop()

  """

  @doc """
  Starts cover instrumentation for local modules.

  Compiles all modules of the current (non-umbrella) project for coverage analysis.
  Uses `:cover.local_only/0` to avoid distributed coverage.

  Returns `:ok` on success, `{:error, reason}` on failure.
  """
  @spec start() :: :ok | {:error, term()}
  def start do
    # Use local_only mode to avoid distributed coverage issues.
    # Note: local_only() starts the cover server, so start() will return {:already_started}.
    :cover.local_only()

    case :cover.start() do
      {:ok, _pid} ->
        # Fresh start - compile modules for coverage
        compile_project_modules()

      {:error, {:already_started, _pid}} ->
        # Cover is already running. Check if modules need to be compiled.
        # - If modules list is empty, we started it (via local_only) and need to compile
        # - If modules list is not empty, it was started externally with modules already
        #   compiled, so skip to avoid process kills from recompilation
        if :cover.modules() == [] do
          compile_project_modules()
        else
          :ok
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Collects coverage data from instrumented modules.

  Returns a map with coverage statistics suitable for JSON output.

  ## Ignoring modules

  `ignore_modules` follows Mix's `test_coverage: [ignore_modules: ...]`: atoms
  match one module exactly, regexes are matched against `inspect(module)`.

  ## Return Value

      %{
        "total_percentage" => 96.96,
        "total_lines" => 330,
        "covered_lines" => 320,
        "modules" => [
          %{
            "module" => "ExUnitJSON.Formatter",
            "file" => "lib/ex_unit_json/formatter.ex",
            "percentage" => 92.68,
            "uncovered_lines" => [45, 67, 89]
          }
        ]
      }

  Project modules that could not be instrumented or analysed, or whose beam file
  does not name its source, are listed under `"unmeasured_modules"` (omitted when empty), so incomplete data is never
  mistaken for full coverage. For the same reason a run without any measured
  line reports `0.0` percent.
  """
  @spec collect(ignore_modules :: [module() | Regex.t()]) :: map()
  def collect(ignore_modules \\ []) do
    results =
      for {module, file} <- project_modules(), not ignored?(module, ignore_modules) do
        {module, collect_module_coverage(module, file)}
      end

    module_data = for {_module, {:ok, data}} <- results, do: data
    unmeasured = for {module, :error} <- results, do: inspect(module)

    # Calculate totals
    {total_covered, total_lines} =
      Enum.reduce(module_data, {0, 0}, fn mod, {covered, total} ->
        mod_total = length(mod["uncovered_lines"]) + mod["covered_lines"]
        {covered + mod["covered_lines"], total + mod_total}
      end)

    total_percentage =
      if total_lines > 0 do
        Float.round(total_covered / total_lines * 100, 2)
      else
        0.0
      end

    coverage = %{
      "total_percentage" => total_percentage,
      "total_lines" => total_lines,
      "covered_lines" => total_covered,
      "modules" => Enum.sort_by(module_data, & &1["module"])
    }

    if unmeasured == [], do: coverage, else: Map.put(coverage, "unmeasured_modules", Enum.sort(unmeasured))
  end

  @doc """
  Stops cover and clears all coverage data.

  Call this after collecting coverage to clean up resources.
  Safe to call even if cover is not running.

  Note: :cover.stop() can kill linked processes, so we run it in a
  separate unlinked process to avoid killing the caller.
  """
  @stop_timeout_ms 1000

  @spec stop() :: :ok
  def stop do
    # Run cover.stop in a separate unlinked process to avoid killing the caller.
    # When cover stops, it terminates all cover-compiled modules which can
    # send exit signals to linked processes.
    parent = self()
    ref = make_ref()

    spawn(fn ->
      Process.flag(:trap_exit, true)

      try do
        :cover.stop()
      catch
        :exit, _ -> :ok
      end

      send(parent, {ref, :stopped})
    end)

    # Wait briefly for the stop to complete
    receive do
      {^ref, :stopped} -> :ok
    after
      @stop_timeout_ms -> :ok
    end
  end

  # Private helpers

  @doc false
  # Compiles all project modules for coverage
  @spec compile_project_modules() :: :ok | {:error, term()}
  defp compile_project_modules do
    # Pass the beam file path directly (not module atom) so :cover can find it
    results = Enum.map(beam_files(), &instrument/1)

    # Check for errors
    errors = Enum.filter(results, &match?({:error, _}, &1))

    if errors == [] do
      :ok
    else
      {:error, {:compile_failed, errors}}
    end
  end

  # :cover crashes on files that are not valid beam files, so check first.
  defp instrument(beam) do
    case :beam_lib.info(beam) do
      {:error, :beam_lib, reason} -> {:error, reason}
      _info -> :cover.compile_beam(beam)
    end
  end

  defp beam_files do
    Mix.Project.compile_path()
    |> Path.join("*.beam")
    |> Path.wildcard()
    |> Enum.map(&String.to_charlist/1)
  end

  # Modules compiled from the project's lib/ directory with their relative source,
  # or nil when the beam file does not tell where it came from.
  # Read from the beam files rather than from :cover, which does not know about
  # modules it failed to instrument.
  defp project_modules do
    root = File.cwd!()
    lib_path = Path.join(root, "lib") <> "/"

    for beam <- beam_files(),
        {module, source} = read_source(beam),
        is_nil(source) or String.starts_with?(source, lib_path) do
      {module, source && Path.relative_to(source, root)}
    end
  end

  # sobelow_skip ["DOS.StringToAtom"]
  defp read_source(beam) do
    case :beam_lib.chunks(beam, [:compile_info]) do
      {:ok, {module, [compile_info: info]}} ->
        {module, info[:source] && to_string(info[:source])}

      # Stripped or damaged beam files
      {:error, :beam_lib, _reason} ->
        {beam |> Path.basename(".beam") |> String.to_atom(), nil}
    end
  end

  # Same semantics as Mix's own coverage tool.
  defp ignored?(module, ignores) do
    Enum.any?(ignores, fn
      %Regex{} = regex -> Regex.match?(regex, inspect(module))
      ignored -> module == ignored
    end)
  end

  @doc false
  # Collects coverage data for a single module
  @spec collect_module_coverage(module(), String.t() | nil) :: {:ok, map()} | :error
  defp collect_module_coverage(_module, nil), do: :error

  defp collect_module_coverage(module, file) do
    case :cover.analyse(module, :coverage, :line) do
      {:ok, line_data} ->
        # line_data is [{Module, Line}, {Covered, NotCovered}]
        # Filter out line 0 (module definition/generated code)
        valid_lines =
          line_data
          |> Enum.reject(fn {{_mod, line}, _} -> line == 0 end)
          |> Enum.uniq_by(fn {{_mod, line}, _} -> line end)

        # Separate covered and uncovered
        {covered_count, uncovered_lines} =
          Enum.reduce(valid_lines, {0, []}, &classify_line_coverage/2)

        total_lines = length(valid_lines)
        uncovered_lines = Enum.sort(uncovered_lines)

        percentage =
          if total_lines > 0 do
            Float.round(covered_count / total_lines * 100, 2)
          else
            100.0
          end

        {:ok,
         %{
           "module" => inspect(module),
           "file" => file,
           "percentage" => percentage,
           "covered_lines" => covered_count,
           "uncovered_lines" => uncovered_lines
         }}

      {:error, _reason} ->
        :error
    end
  end

  @doc false
  # Classifies a line as covered or uncovered for the reduce accumulator
  @spec classify_line_coverage({{module(), integer()}, {integer(), integer()}}, {integer(), [integer()]}) ::
          {integer(), [integer()]}
  defp classify_line_coverage({{_mod, line}, {cov, not_cov}}, {covered, uncovered}) do
    cond do
      cov > 0 ->
        {covered + 1, uncovered}

      not_cov > 0 ->
        {covered, [line | uncovered]}

      true ->
        # Line was never executed but also not counted as uncovered
        # This can happen with certain constructs - count as covered
        {covered + 1, uncovered}
    end
  end
end
