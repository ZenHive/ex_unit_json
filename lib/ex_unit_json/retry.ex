defmodule ExUnitJSON.Retry do
  @moduledoc """
  Merges a first test run with an automatic retry run to distinguish
  *flaky* failures from *confirmed* ones.

  `mix test.json` re-runs the previously-failed tests (ExUnit's native
  `--failed`) after a run with failures, then calls `merge/2` to overlay the
  two result documents. The goal is to never block an AI agent on a failure
  that heals on re-run, while never hiding a failure that doesn't.

  ## Classification

  Tests are matched by module, name and parameter identity. Duplicate keys
  in either run are ambiguous and cannot heal.

    * **confirmed** — failed run 1 and did *not* pass run 2. Stays in `tests`
      and keeps run 1's failure detail. Counts toward `summary.failed`.
    * **flaky** — failed run 1 but passed run 2. Moved out of `tests` into a
      top-level `flaky` array (run 1's failure detail preserved so the agent
      sees what flaked). Counted in `summary.flaky`, never in `summary.failed`.

  A test that failed run 1 but was not re-verified as passing (e.g. `--failed`
  could not re-run it) stays **confirmed** — conservative by design: nothing is
  marked flaky we could not observe passing.

  A module failure heals only when all its affected tests are uniquely
  verified as passing and the module itself does not fail again. The task
  retains invalid tests in the retry buffer even for failures-only output.
  Missing identities never count as resolved. New failures are included.

  ## Output shape (additive to schema v1)

  The merged document is run 1's document with:

    * `tests` — flaky entries removed; healed/re-failed invalid entries replaced
      by their run-2 selves (passing/confirmed entries preserved, so `--all`
      runs keep their passing tests)
    * `module_failures` — all unverified, recurring and new failures, omitted if none
    * `flaky` — flaky tests and modules, omitted when empty
    * `summary.failed` — confirmed test count; `summary.flaky` — flaky count;
      `summary.passed` / `summary.invalid` — adjusted for healed invalid tests;
      `summary.result` — `"passed"` iff nothing is confirmed and nothing is
      still invalid
    * `retry` — `%{"ran" => true, "passes" => 1, "retried" => N, "confirmed" => X, "flaky" => Y}`
      where `retried` counts the failed tests, invalid tests, and failed modules
      that were re-run

  All functions are pure — the orchestration (subprocess spawn, file IO, exit
  code) lives in `Mix.Tasks.Test.Json`.
  """

  @typedoc "A decoded (string-keyed) JSON result document."
  @type document :: %{optional(String.t()) => term()}

  @doc """
  Merges run 1 and run 2 result documents into a single document distinguishing
  confirmed failures from flaky ones.

  Both arguments are string-keyed maps (as produced by `:json.decode/1` on a
  buffered run). Run 2 is expected to have been produced with `--all` so every
  re-run test carries its `"state"`.
  """
  @spec merge(document(), document()) :: document()
  def merge(run1, run2) do
    run1_tests = Map.get(run1, "tests", [])
    run2_tests = Map.get(run2, "tests", [])
    first = Enum.group_by(run1_tests, &id/1)
    second = Enum.group_by(run2_tests, &id/1)

    verified =
      for {key, [_]} <- first, [retry] <- [second[key]], into: %{}, do: {key, retry}

    {flaky_tests, kept} =
      Enum.split_with(run1_tests, fn test ->
        test["state"] == "failed" and match?(%{"state" => "passed"}, verified[id(test)])
      end)

    kept = Enum.map(kept, &resolve_test(&1, verified[id(&1)]))
    tests = append_new_failures(kept, run2_tests, &id/1)
    new_invalid = Enum.filter(run2_tests, &(&1["state"] == "invalid" and not Map.has_key?(first, id(&1))))
    tests = tests ++ new_invalid
    modules = Map.get(run1, "module_failures", [])
    retry_modules = Map.get(run2, "module_failures", [])
    {flaky_modules, confirmed} = classify_modules(modules, retry_modules, run1_tests, run2_tests, verified)
    flaky = flaky_tests ++ Enum.map(flaky_modules, &Map.put(&1, "scope", "module"))

    summary =
      run1
      |> merge_summary(run2, tests, confirmed, flaky)
      |> Map.update!("total", &max(&1, length(tests) + length(flaky_tests)))

    run1
    |> Map.put("tests", tests)
    |> put_or_drop("module_failures", confirmed)
    |> put_or_drop("flaky", flaky)
    |> Map.put("summary", summary)
    |> Map.put("retry", %{
      "ran" => true,
      "passes" => 1,
      "retried" => Map.get(run1["summary"], "failed", 0) + Map.get(run1["summary"], "invalid", 0) + length(modules),
      "confirmed" => summary["failed"] + length(confirmed),
      "flaky" => length(flaky)
    })
  end

  defp id(test), do: {test_module_id(test), test["name"]}
  defp test_module_id(test), do: {test["module"], test["parameter_id"]}
  defp module_id(mod), do: {mod["name"], mod["parameter_id"]}

  defp classify_modules(modules, retry_modules, run1_tests, run2_tests, verified) do
    by_module = Enum.group_by(run1_tests, &test_module_id/1)
    retry_by_module = Enum.group_by(run2_tests, &test_module_id/1)
    module_counts = Enum.frequencies_by(modules, &module_id/1)
    recurring = MapSet.new(retry_modules, &module_id/1)

    {flaky_modules, confirmed} =
      Enum.split_with(modules, fn mod ->
        name = module_id(mod)

        module_counts[name] == 1 and name not in recurring and
          verified_module?(by_module[name], retry_by_module[name], verified)
      end)

    {flaky_modules, append_new_failures(confirmed, retry_modules, &module_id/1)}
  end

  defp resolve_test(%{"state" => "failed"} = test, _), do: test
  defp resolve_test(_, %{"state" => "failed"} = retry), do: retry
  defp resolve_test(%{"state" => "invalid"}, %{"state" => "passed"} = retry), do: retry
  defp resolve_test(_, %{"state" => "invalid"} = retry), do: retry
  defp resolve_test(test, _), do: test

  defp verified_module?(first, second, verified) do
    inactive? = &(&1["state"] in ["excluded", "skipped"])
    affected = Enum.reject(first || [], inactive?)
    rerun = Enum.reject(second || [], inactive?)

    affected != [] and Enum.all?(affected, &match?(%{"state" => "passed"}, verified[id(&1)])) and
      Enum.all?(rerun, &(&1["state"] == "passed"))
  end

  # Match failures one for one so ambiguous variants cannot hide additional failures.
  defp append_new_failures(kept, retries, key) do
    counts = kept |> Enum.filter(&(&1["state"] == "failed")) |> Enum.frequencies_by(key)

    extra =
      retries
      |> Enum.filter(&(&1["state"] == "failed"))
      |> Enum.group_by(key)
      |> Enum.flat_map(fn {id, entries} -> Enum.drop(entries, Map.get(counts, id, 0)) end)

    if extra == [], do: kept, else: Enum.sort_by(kept ++ extra, &{&1["file"], &1["line"], &1["name"]})
  end

  defp merge_summary(run1, run2, tests, confirmed, flaky) do
    counts = Enum.frequencies_by(tests, & &1["state"])
    summary = run1["summary"]

    # The task buffers every test. Older failures-only documents may lack
    # invalid identities, which cannot be cleared by any observed pass.
    missing = Map.get(summary, "invalid", 0) - Enum.count(run1["tests"], &(&1["state"] == "invalid"))

    summary =
      summary
      |> Map.put("failed", Map.get(counts, "failed", 0))
      |> Map.put("passed", Map.get(counts, "passed", 0))
      |> Map.put("invalid", Map.get(counts, "invalid", 0) + max(missing, 0))

    failed? =
      summary["failed"] > 0 or summary["invalid"] > 0 or confirmed != [] or
        summary["truncated"] == true or run2["summary"]["result"] != "passed"

    summary
    |> Map.put("flaky", length(flaky))
    |> Map.put("result", if(failed?, do: "failed", else: "passed"))
  end

  @doc false
  # Sets a key to a non-empty list, or removes it when the list is empty
  # (matches the formatter's omit-when-empty convention for module_failures/flaky).
  @spec put_or_drop(map(), String.t(), [term()]) :: map()
  defp put_or_drop(doc, key, []), do: Map.delete(doc, key)
  defp put_or_drop(doc, key, list), do: Map.put(doc, key, list)
end
