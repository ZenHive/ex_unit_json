# ex_unit_json

**Status:** Phase 2 In Progress (Published to Hex.pm)

> This roadmap is managed by [`rmap`](https://crates.io/crates/rmap). The task
> tables below are rendered from `roadmap/tasks.toml` (canonical source) — edit
> tasks there (or via `rmap` commands), then run `rmap render`. Prose outside the
> marker pairs is preserved.

## Project Overview

**Goal:** Provide AI-friendly JSON test output for ExUnit, enabling AI editors like Claude Code to efficiently parse and reason about test results.

**Target Users:**
- AI editors (Claude Code, Cursor, etc.)
- CI/CD systems needing structured test output
- Developers wanting machine-parseable test results

**Success Metrics:**
- Claude Code can parse output without grep/tail/sed
- All ExUnit test states correctly represented in JSON
- Package published to Hex.pm
- Stable JSON Schema v1 documented and enforced by tests

**Tech Stack:**
- Elixir 1.18+ (for built-in `:json` module)
- ExUnit (formatter API)
- No external dependencies for core functionality

<!-- FOCUS:BEGIN -->
**Focus phase:** 2 — Future Enhancements (15 of 26 done · 0 in progress)

**Last shipped:** Task 32 — Deliver one coherent JSON document across umbrella, quiet, output, and --cover modes, Task 34 — GitHub Actions CI matrix and dev/fixture dependency advisory remediation, Task 35 — Preserve trustworthy suite verdicts across retries and Mix exit policies, Task 36 — Make JSON encoding total and settle v1 value semantics, Task 37 — Harden BEAM message tracing isolation and resource lifecycle on 2026-12-29

**Up next:** Task 33 — Machine-readable output schema + conformance test [D:5/B:10/U:9 → Eff:1.9] 🚀
<!-- FOCUS:END -->

<!-- MILESTONES:BEGIN -->
### v1_0 — 1.0 — stable JSON contract

- **target_version:** 1.0.0
- **status:** 🔄 active
- **hypothesis:** Tests whether AI agents and CI can act on mix test.json output alone: its verdict and exit code agree with mix test (except intentional flaky healing), every invocation yields one valid document across single-app and umbrella projects, and a shipped machine-readable schema describes every emitted key.
- **pinned tasks:** 4/5 done
<!-- MILESTONES:END -->

---

## Phase 1: MVP Core Features

**Goal:** Working JSON formatter with basic filtering options via `mix test.json`.

**Success Criteria:**
- [x] `mix test.json` outputs valid JSON with all test results
- [x] `--summary-only` flag works
- [x] `--failures-only` flag works
- [x] All edge cases handled (Unicode, long values, setup failures)
- [x] Tests pass with good coverage
- [x] Published to Hex.pm (v0.1.3)
- [x] Output ordering is deterministic (file, line, name)

The `ai_output` bundle folds in the former "Phase 1.5: AI-Friendly Enhancements"
(relative paths, tighter truncation, `--compact`), all shipped in the v0.1.x line.

<!-- TASKS:BEGIN phase=1 -->
> 11 tasks. See [CHANGELOG.md](CHANGELOG.md#phase-1-mvp-core-features).
<!-- TASKS:END -->

---

## Phase 2: Future Enhancements

**Note:** Prioritized by ROI — `rmap` computes `Eff = (B+U)/(2·D)`. Done features
shipped across the v0.1.x–v0.6.x line; pending features sorted by efficiency.

**Success Criteria** — the gate for cutting 1.0. Phase 2 is otherwise an open
bucket; these are what close it:

- [ ] A machine-readable schema artifact ships in the package and is validated
      against real output by a test (Task 33)
- [ ] Every emitted key is documented — including `trace`, `filtered`, and the
      `--compact` key set (Task 33)
- [ ] CI runs `mix ci` on push and PR across the supported Elixir/OTP matrix
      (Task 34)
- [ ] No pending task promises support the project will not deliver

Feature work beyond that gate (`--filter-in`, `--min-duration`, `--list`,
`--include-logs`, error classification, custom templates) is post-1.0 and
additive by design — the conformance test makes adding a key safe.

<!-- TASKS:BEGIN phase=2 -->
| Task | Status | Notes |
|------|--------|-------|
| Task 13 | ✅ | 🎁 **output_fields** · Default to failures-only output [D:3/B:9/U:9 → Eff:3.0?] 🎯 |
| Task 17 | ✅ | 🎁 **output_fields** · --first-failure quick-iteration mode [D:2/B:5/U:5 → Eff:2.5?] 🎯 |
| Task 18 | ✅ | 🎁 **output_fields** · --filter-out 'pattern' [D:4/B:8/U:8 → Eff:2.0?] 🎯 |
| Task 20 | ⛔ | 🎁 **output_fields** · Per-test failure_message convenience field [D:2/B:5/U:4 → Eff:2.25?] 🎯 |
| Task 21 | ⛔ | 🎁 **output_fields** · --filter-in 'pattern' [D:2/B:5/U:5 → Eff:2.5?] 🎯 |
| Task 22 | ⛔ | 🎁 **output_fields** · --min-duration MS filter [D:2/B:4/U:4 → Eff:2.0?] 🎯 |
| Task 15 | ✅ | 🎁 **failed_iteration** · Warn-by-default for --failed usage [D:3/B:9/U:9 → Eff:3.0?] 🎯 |
| Task 16 | ✅ | 🎁 **failed_iteration** · Smart --failed hint [D:2/B:6/U:6 → Eff:3.0?] 🎯 |
| Task 19 | ✅ | 🎁 **error_grouping** · --group-by-error [D:6/B:7/U:7 → Eff:1.17?] 📋 |
| Task 23 | ⬜ | 🎁 **error_grouping** · Expose exception module name in structured failures [D:3/B:6/U:4 → Eff:1.67] 🚀 |
| Task 24 | ⛔ | 🎁 **error_grouping** · --group-by TAG option [D:6/B:6/U:6 → Eff:1.0?] 📋 |
| Task 12 | ✅ | 🎁 **infrastructure** · Umbrella project support [D:3/B:7/U:7 → Eff:2.33?] 🎯 |
| Task 14 | ✅ | 🎁 **infrastructure** · Code coverage with --cover [D:5/B:7/U:7 → Eff:1.4?] 📋 |
| Task 25 | ⬜ | 🎁 **future** · Support test discovery via --dry-run / --list [D:3/B:5/U:4 → Eff:1.5] 🚀 |
| Task 26 | ⬜ | 🎁 **future** · Captured logs inclusion (--include-logs) [D:3/B:5/U:4 → Eff:1.5] 🚀 |
| Task 27 | ⛔ | 🎁 **future** · CI systems integration [D:4/B:5/U:5 → Eff:1.25?] 📋 |
| Task 28 | ⛔ | 🎁 **future** · Custom output templates [D:6/B:4/U:4 → Eff:0.67?] ⚠️ |
| Task 29 | ⛔ | 🎁 **future** · Optional Jason fallback [D:4/B:5/U:5 → Eff:1.25?] 📋 |
| Task 30 | ✅ | 🎁 **failed_iteration** · Automatic retry-on-flaky (default ON) [D:7/B:9/U:9 → Eff:1.29?] 📋 |
| Task 31 | ✅ | 🎁 **future** · BEAM message flight-recorder (@tag trace_messages) [D:7/B:6/U:5 → Eff:0.79?] ⚠️ |
| Task 32 | ✅ | 🎁 **infrastructure** · 🚀 **v1_0** · 🐛 Deliver one coherent JSON document across umbrella, quiet, output, and --cover modes [D:7/B:9/U:9 → Eff:1.29] 📋 |
| Task 33 | ⬜ | 🎁 **infrastructure** · 🚀 **v1_0** · Machine-readable output schema + conformance test [D:5/B:10/U:9 → Eff:1.9] 🚀 |
| Task 34 | ✅ | 🎁 **infrastructure** · 🚀 **v1_0** · 🔒 GitHub Actions CI matrix and dev/fixture dependency advisory remediation [D:4/B:9/U:9 → Eff:2.25] 🎯 |
| Task 35 | ✅ | 🎁 **failed_iteration** · 🚀 **v1_0** · 🐛 Preserve trustworthy suite verdicts across retries and Mix exit policies [D:6/B:10/U:10 → Eff:1.67] 🚀 |
| Task 36 | ✅ | 🎁 **output_fields** · 🚀 **v1_0** · 🐛 Make JSON encoding total and settle v1 value semantics [D:4/B:9/U:8 → Eff:2.12] 🎯 |
| Task 37 | ✅ | 🎁 **future** · 🐛 Harden BEAM message tracing isolation and resource lifecycle [D:5/B:7/U:6 → Eff:1.3] 📋 |
<!-- TASKS:END -->

---

## Technical Decisions

### Architecture Patterns
- **GenServer Formatter:** Accumulate all results, output at end (buffered, not streaming)
- **Separate Encoder:** JSON encoding logic isolated for testability
- **Application.get_env for Options:** Pass options from Mix task to formatter
- **Config Module:** Centralize option parsing/validation in `ExUnitJSON.Config`
- **Codec Boundary:** Encoder returns plain maps/lists; actual JSON serialization only in formatter

### Key Libraries/Dependencies
- **Primary:** Elixir 1.18+'s built-in `:json` module (no runtime dependencies)
- **ex_doc:** Documentation only (dev dependency)

### Compatibility
- **Elixir 1.18 / OTP 27:** Required. The built-in `:json` module sets the Elixir
  floor; `:trace.session_create` (message tracing) sets the OTP floor.
- **Earlier versions:** Not supported, and not planned. A `Jason` fallback was on
  the roadmap as Task 29 and was superseded on 2026-08-22 — Elixir 1.18 shipped
  well before the current 1.20 line, and carrying an optional-dependency codepath
  to reach releases nobody is starting new projects on is a cost with no named
  consumer asking for it.

---

## Risk Assessment

| Risk | Likelihood | Impact | Mitigation |
|------|-----------|--------|------------|
| ExUnit / Mix internals change under us | Low | High | ⚠️ **Unmitigated.** The stated mitigation ("test against multiple Elixir versions") has never been implemented — there is no CI at all. Task 34 closes this. Exposure is wider than the formatter callbacks: `--cover` reads Mix coverage internals and tracing uses OTP-27 trace sessions. |
| Large test suites produce huge JSON | Medium | Low | ✅ Mitigated by failures-only-by-default (Task 13), `--compact` JSONL (Task 11), and `--first-failure`. Streaming was considered and is not planned — buffering is what makes the summary whole-suite accurate. |
| Non-serializable values in assertions | Medium | Medium | ✅ Robust `inspect/1` fallback for all values, with documented truncation limits |
| Emitted keys drift from documented schema | **High** | Medium | ⚠️ **Has already happened** — `trace`, `filtered` and the compact key set shipped undocumented. Task 33 replaces prose-plus-goodwill with an artifact and a conformance test. |

---

## Open Questions

- [x] Hex package vs Elixir core? → Hex package
- [x] Streaming vs buffered JSON? → Buffered (with filtering options)
- [x] Should we truncate very long assertion values? → Yes, with sensible, documented defaults
- [x] Include captured logs by default or opt-in? → Opt-in; tracked as Task 26
- [x] Support Elixir below 1.18 via a Jason fallback? → No; Task 29 superseded 2026-08-22

No open questions. New ones belong here only while genuinely undecided — once
answered, the answer moves into a task or a Technical Decision and the row is
checked off.

---

## References

- [ExUnit.Formatter docs](https://hexdocs.pm/ex_unit/ExUnit.Formatter.html)
- [ExUnit source - CLIFormatter](https://github.com/elixir-lang/elixir/blob/main/lib/ex_unit/lib/ex_unit/cli_formatter.ex)

---

## Output Schema v1

> **Status:** prose is currently the only schema source — there is no machine-readable
> artifact and no conformance test yet (Task 33). Until that lands, real
> `mix test.json` output wins: a disagreement with this section is a bug *here*.
> Last reconciled against the emitter on 2026-08-22 (v0.6.1).

### Root

- `version`: integer (1)
- `seed`: integer
- `summary`: object
- `tests`: array of test objects (omitted with `--summary-only`; filtered with `--failures-only`)
- `flaky`: array of test/module objects that failed then passed on retry (only when a retry healed something; module-scoped entries carry `"scope": "module"`)
- `retry`: object — `ran`/`passes`/`retried`/`confirmed`/`flaky` (only when a retry ran)
- `module_failures`: array of `setup_all` failure objects (only when present)
- `error_groups`: array of error group objects (only with `--group-by-error`)
- `coverage`: object (only with `--cover`)
- `hint`: string (only when previous failures exist and auto-retry is off)

### Summary

- `total`: integer
- `passed`: integer
- `failed`: integer (confirmed failures, after retry if one ran)
- `skipped`: integer
- `excluded`: integer
- `invalid`: integer (tests invalidated by a `setup_all` failure)
- `filtered`: integer (only with `--filter-out`, when non-zero)
- `flaky`: integer (only when a retry ran)
- `duration_us`: integer (microseconds)
- `result`: string (`"passed"` | `"failed"`)

### Test

- `name`: string
- `module`: string
- `file`: string
- `line`: integer
- `state`: string (`"passed"` | `"failed"` | `"skipped"` | `"excluded"` | `"invalid"`)
- `duration_us`: integer (microseconds)
- `tags`: object (filtered — internal ExUnit keys and `ex_*` keys removed)
- `failures`: array of failure objects (only when failed)
- `filtered`: boolean — present only when the test matched a `--filter-out` pattern, and then always `true`
- `trace`: object — present only on a **failing** test that opted in via `@tag trace_messages` (see below)

### Failure

- `kind`: string (e.g. `"error"`, `"exit"`, `"throw"`, `"assertion"`)
- `message`: string
- `assertion`: object (optional; for assertion errors)
  - `left`: string (inspected/truncated)
  - `right`: string (inspected/truncated)
  - `expr`: string
- `stacktrace`: array of frames

### Frame

- `file`: string
- `line`: integer
- `module`: string (optional)
- `function`: string (optional)
- `arity`: integer (optional)
- `app`: string (optional)

### Trace (only with `@tag trace_messages`, failing tests, OTP 27+)

- `messages`: array of trace message objects
- `mailboxes`: array of mailbox snapshot objects
- `overflow`: boolean — the ring buffer wrapped, so the oldest messages were dropped
- `dropped`: integer — events discarded after the per-test event budget was exhausted

Trace message
- `dir`: string (`"send"` | `"recv"`)
- `from`: string (inspected pid — `"send"` only)
- `to`: string (inspected pid or registered name — `"send"` only)
- `pid`: string (inspected pid — `"recv"` only)
- `msg`: string (inspected, truncated)
- `t_us`: integer (microseconds, relative to trace start)

Mailbox snapshot
- `pid`: string (inspected pid)
- `registered`: string | null (registered name when the process has one)
- `messages`: array of strings (inspected, truncated)
- `approx`: boolean — always `true`. The snapshot is a best-effort near-failure
  sample of still-alive processes and races ongoing execution; the dead test
  process's own pending mailbox is never reconstructed.

### Coverage (only with `--cover`)

- `total_percentage`: float
- `total_lines`: integer
- `covered_lines`: integer
- `modules`: array of
  - `module`: string
  - `file`: string
  - `percentage`: float
  - `uncovered_lines`: array of integers

### Error Group (only with `--group-by-error`)

- `pattern`: string (first line of error message, max 200 chars)
- `count`: integer
- `example`: object
  - `name`: string
  - `module`: string
  - `file`: string
  - `line`: integer

Groups are sorted by `count`, descending.

### Compact output (`--compact`)

JSONL, **not** a single JSON document: one object per line, then a trailing
summary line `{"summary": {...}}` carrying the Summary object above. With
`--summary-only`, the summary line is the only line.

Per-test line
- `f`: string (`"file:line"`)
- `n`: string (test name)
- `s`: string (state)
- `e`: string (first line of the first failure's message — failed tests only)
- `x`: boolean — present only when the test matched a `--filter-out` pattern, and then always `true`

### Truncation limits

Internal encoder constants, not emitted in the output.

- `value_char_limit`: 500
- `expr_char_limit`: 200
- `collection_item_limit`: 50
- `printable_limit`: 500

### Ordering

Tests are sorted by `file`, then `line`, then `name`, for determinism.

### Versioning

`version` is bumped only on a **breaking** change and noted in CHANGELOG.
Adding a key is additive and keeps the current version — the precedent is
Task 30, which added `flaky[]` and `retry{}` under schema v1.
