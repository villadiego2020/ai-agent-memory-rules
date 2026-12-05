# PROJ-006 - Poteto-inspired shared workflow

**Ready status:** BLOCKED - waiting for authorized Claude Code account access and successful live peer handoff

## Scope

- Upgrade the opt-in pilot into an installed common workflow for Claude and Codex, with playbooks, model routing, real bounded CLI adapters, worktree-aware ownership, independent review, executable QA, and CI.
- Preserve existing rules, Memory scope, custom configuration, legacy manifests, and v1 task evidence without treating it as v2 verification.

## Decisions

- Adopt selected Poteto principles in a tool-agnostic skill; do not import Cursor-specific permissions, models, or automatic delegation.
- One common execution board across Git worktrees; durable Memory stays project/branch-local.
- Independent reviewer identity and QA bind to actual source fingerprint; identity is a cooperative protocol, not authentication.
- No automatic model loops, commits, merges, deployment, or external messaging.

## Remaining work

- User deferred Claude authentication because the account belongs to their company and is inaccessible. Resume the isolated live peer handoff only after authorized account access is available.
- 2026-12-05: from a Claude Code session shell, `claude` 2.1.288 is on PATH but `codex` is not; Claude-to-Codex dispatch needs `orchestrate.ps1 -CliPath` or a PATH entry.
- 2026-12-05: all three v2 board tasks (T-000001..3) were Codex-owned and Codex-reviewed with zero handoffs; before this date no cross-runtime review had occurred.
- 2026-12-05: first live cross-runtime round passed on an isolated scratch fixture: `orchestrate -Execute` ran Codex CLI 0.167 (`%LOCALAPPDATA%\OpenAI\Codex\bin\<build>\codex.exe`, gpt-6.2-sol/medium, 99 s, only the owned file changed); an interactive Claude Code session reviewed as `claude:*`, then board QA and complete passed.
- 2026-12-05: reverse direction passed on the same fixture: a Claude Code session owned and implemented T-000002, `orchestrate -Phase review -Runtime codex` ran a read-only gpt-6.2-sol/high review (49 s, pass, no file changes) and board QA and complete passed.
- 2026-12-05: installed Claude manifest was stale after files were hand-copied for the model retune; a Copy `-Force` reinstall of both runtimes restored passing installed validation.
- Still unverified: dispatching Claude as a CLI worker. `claude auth status` reports `loggedIn: false`; the user must run `claude auth login` with an authorized account.

## Implemented

- Installed skill package, central model policy, six task playbooks, principles, and 13 paired role contracts. Codex implementation/advisory/review/network profiles used GPT-6.1 Sol at the time; since 2026-11-18 they use GPT-6.2 Sol per `model-policy.json`. Luna/Astra and Claude families remain role-specific.
- Shared primary-checkout board, overlap-checked file ownership, explicit v1 migration, independent reviewer actor, and source-bound review/QA.
- Real bounded phase dispatch, literal argv/stdin transport, read-only peer defaults, executable QA, local artifacts, safe worktree creation, and Windows CI matrix.
- Corrected the pilot limitation: its owner-authored reviewer label was an attestation rather than an independent review event.
- Snapshot hashing runs outside the board lock; task-version checks guard against changed contracts before applying results.
- High risk uses the careful tier; the hard tier requires a named difficult problem. Review keeps its independent peer tier.

## Evidence so far

- Independent full runner passed repository validation and all 11 test scripts on both PowerShell 7 and Windows PowerShell 5.1, with affected tests repeated after transport corrections.
- Skill creator validator passed. Installer Copy lifecycle, backups, custom preservation, old manifests and profile policy parity passed; Link is unavailable in this Windows session.
- Installed both real global homes: 35 Codex and 34 Claude managed files. Installed validation passed; Codex config.toml and Claude settings.json hashes stayed unchanged.
- Live Claude 2.1.288 rejected the canonical JSON Schema draft URI before inference. Adapter now omits optional schema metadata while retaining result-shape constraints; independent adapter regressions passed on both hosts.
- Live Claude accepted the adjusted schema, then stopped before inference because its OAuth session expired. Diagnostic parsing reports the authentication action without echoing private error text.
- Live Codex analysis passed against an isolated fixture: result 42 and the exact shared-contract marker. Its real result/evidence were recorded in a handoff to Claude; live receiver verification remains blocked by authentication.
- Final independent routing regressions passed on both PowerShell hosts: careful for high risk, hard only with named difficulty, unchanged peer review tier, and legacy task without hardProblem. Coordination, runtime, profile contracts and repository validator exited 0.
- Final Copy reinstall and installed validation passed for both runtimes; all 14 coordination skill files match the repository in both installations. Configuration/settings hashes remained unchanged.
