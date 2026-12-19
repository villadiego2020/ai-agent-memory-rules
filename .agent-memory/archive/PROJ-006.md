# PROJ-006 - Poteto-inspired shared workflow

**Status:** Completed 2026-12-19

**Source:** `skills/agent-coordination/scripts/orchestrate.ps1`
**Source:** `skills/agent-coordination/scripts/coordination.ps1`

## Scope

- Upgrade the opt-in pilot into an installed common workflow for Claude and Codex, with playbooks, model routing, real bounded CLI adapters, worktree-aware ownership, independent review, executable QA, and CI.
- Preserve existing rules, Memory scope, custom configuration, legacy manifests, and v1 task evidence without treating it as v2 verification.

## Decisions

- Adopt selected Poteto principles in a tool-agnostic skill; do not import Cursor-specific permissions, models, or automatic delegation.
- One common execution board across Git worktrees; durable Memory stays project/branch-local.
- Independent reviewer identity and QA bind to actual source fingerprint; identity is a cooperative protocol, not authentication.
- No automatic model loops, commits, merges, deployment, or external messaging.

## Historical findings and resolutions

- Earlier Claude authentication and CLI path issues were resolved in the live rounds below.
- 2026-12-05: from a Claude Code session shell, `claude` 2.1.288 is on PATH but `codex` is not; Claude-to-Codex dispatch needs `orchestrate.ps1 -CliPath` or a PATH entry.
- 2026-12-05: all three v2 board tasks (T-000001..3) were Codex-owned and Codex-reviewed with zero handoffs; before this date no cross-runtime review had occurred.
- 2026-12-05: first live cross-runtime round passed on an isolated scratch fixture: `orchestrate -Execute` ran Codex CLI 0.167 (`%LOCALAPPDATA%\OpenAI\Codex\bin\<build>\codex.exe`, gpt-6.2-sol/medium, 99 s, only the owned file changed); an interactive Claude Code session reviewed as `claude:*`, then board QA and complete passed.
- 2026-12-05: reverse direction passed on the same fixture: a Claude Code session owned and implemented T-000002, `orchestrate -Phase review -Runtime codex` ran a read-only gpt-6.2-sol/high review (49 s, pass, no file changes) and board QA and complete passed.
- 2026-12-05: installed Claude manifest was stale after files were hand-copied for the model retune; a Copy `-Force` reinstall of both runtimes restored passing installed validation.
- 2026-12-05: fully CLI-dispatched round passed after `claude auth login`: `orchestrate -Runtime claude` implemented T-000003 (sonnet, 24 s, correct owned-file diff), `-Runtime codex` reviewed it (pass, 104 s), then board QA and complete passed.
- Confirmed defect: on Windows PowerShell 5.1, `claude` resolves to the npm `claude.ps1` shim, whose `& claude.exe $args` strips embedded quotes; `--mcp-config '{"mcpServers":{}}'` arrives as a file path and the CLI exits before inference. Passing `-CliPath` to `%APPDATA%\npm\node_modules\@anthropic-ai\claude-code\bin\claude.exe` works.
- Observed limit: the Claude implement worker runs with `acceptEdits` and no prompt surface, so it cannot run Bash checks and returns `needs-input`; board QA still runs the checks.

- 2026-12-05: dispatch now resolves npm `.ps1` shims to their native executable and falls back to the newest `%LOCALAPPDATA%\OpenAI\Codex\bin\*\codex.exe`; independent byte-level probes passed, and live runs worked without `-CliPath`.
- 2026-12-05: live mid-task handoff passed (T-000004): Codex unit 1, `handoff` + `claim`, Claude CLI unit 2 from the handoff, then a default-routed Codex review returned `fail` on a real precision defect the tests missed.
- Confirmed workflow gap, now fixed: a failing CLI review was not recorded and low-risk tasks still completed. `orchestrate` now records `fail` verdicts, and any failing review blocks QA/completion until a passing review replaces it.
- Default division of labor recorded in the skill and both rule files: one Claude coordinator session per project; Codex implements code/images/Computer Use/Managed Player; Claude plans; the non-implementing runtime reviews.
- Commit `d440f40` changed Claude `hard` to fable without updating `tests/coordination-runtime.ps1`; CI failed for `d440f40` and `8868ca7` until the expectation was corrected.

## Final verification on 2026-12-19

- Direct nested Windows launches reported unavailable app runtime provisioning despite successful CLI exits. The same CLI ran real commands through an opt-in standard-user Windows Terminal window with the original phase sandbox. Direct provisioning failures now invalidate the result.
- Installed Claude and Codex each implemented and reviewed the other runtime's work on PowerShell 5.1 and 7. All four isolated tasks passed exact random-input checks, peer preservation, scoped QA and completion. The first 5.1 edit timed out and was inspected before resumption. Reviewer guidance now separates edit ownership from necessary evidence reads.
- Real elevated Link lifecycle checks passed for both runtimes on both hosts in isolated homes. Use the physical checkout wrapper for Terminal dispatch with Link. Global homes stayed in Copy mode with unchanged config, settings, hooks and local overlay. Manifest reads preserve UTF-8 paths on 5.1.

## Implemented

- Installed skill package, central model policy, six task playbooks, principles, and paired role contracts. Current tiers are defined in `model-policy.json`.
- Preflight verifies local CLI, login and named executables. Supplemental QA scopes select checks conservatively. Resume and reconciliation inspect evidence without rewriting state.
- A worker with only a planned-check permission blocker can request coordinator QA. Other missing inputs still block. Review and QA remain separate gates.
- Dispatch budgets bound the prompt by role. Board insights distinguish repeated dispatches from follow-up implementation after a failed verdict. Missing provider metrics stay unknown. Suggestions are for human review only.
- Offline comparisons require matching evaluator, fixture and run IDs. Coverage changes are separate from pass/fail transitions.
- Shared primary-checkout board, overlap-checked file ownership, explicit v1 migration, independent reviewer actor, and source-bound review/QA.
- Real bounded phase dispatch, literal argv/stdin transport, read-only peer defaults, executable QA, local artifacts, safe worktree creation, and Windows CI matrix.
- Corrected the pilot limitation: its owner-authored reviewer label was an attestation rather than an independent review event.
- Snapshot hashing runs outside the board lock; task-version checks guard against changed contracts before applying results.
- High risk uses the careful tier; the hard tier requires a named difficult problem. Review keeps its independent peer tier.

## Evidence so far

- 2026-12-19: Both CLIs returned valid analysis results and usage on PowerShell 5.1 and 7.7. Codex did not report a served model or cost. A 42-check preview compacted to under 4,300 characters per runtime while retaining the tested contract fields. A completed fixture with two failed checks and a passing retry yielded a read-only suggestion on both installations.

- 2026-12-19: Two isolated worktrees completed targeted QA and peer review. Claude returned the check-only permission marker. A blocked Codex CLI edit was handed to the parent Codex session. Claude reviewed the corrected Codex work and an independent Codex tester reviewed the Claude work. The two-process barrier test verified overlapping QA, isolation and stale evidence rejection.

- 2026-12-19: Resolved the Windows PowerShell 5.1 stdin issue. Both installed CLI adapters returned Thai, a Thai digit and an emoji exactly on 5.1 and 7.7. Byte tests cover code pages 437 and 65001, including empty input.

- Independent full runner passed repository validation and all 11 test scripts on both PowerShell 7 and Windows PowerShell 5.1, with affected tests repeated after transport corrections.
- Skill creator validator passed. Installer Copy lifecycle, backups, custom preservation, old manifests and profile policy parity passed; Link is unavailable in this Windows session.
- Installed both real global homes: 35 Codex and 34 Claude managed files. Installed validation passed; Codex config.toml and Claude settings.json hashes stayed unchanged.
- Live Claude 2.1.288 rejected the canonical JSON Schema draft URI before inference. Adapter now omits optional schema metadata while retaining result-shape constraints; independent adapter regressions passed on both hosts.
- Live Claude accepted the adjusted schema, then stopped before inference because its OAuth session expired. Diagnostic parsing reports the authentication action without echoing private error text.
- Live Codex analysis passed against an isolated fixture: result 42 and the exact shared-contract marker. Its real result/evidence were recorded in a handoff to Claude; live receiver verification remains blocked by authentication.
- Final independent routing regressions passed on both PowerShell hosts: careful for high risk, hard only with named difficulty, unchanged peer review tier, and legacy task without hardProblem. Coordination, runtime, profile contracts and repository validator exited 0.
- Final Copy reinstall and installed validation passed for both runtimes; all 14 coordination skill files match the repository in both installations. Configuration/settings hashes remained unchanged.
