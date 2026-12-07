# Shared Claude/Codex coordination

The installed `agent-coordination` skill is the canonical workflow. This directory preserves the original pilot entry points and schema links. Read [the skill](../skills/agent-coordination/SKILL.md), [commands](../skills/agent-coordination/references/commands.md), [playbooks](../skills/agent-coordination/references/playbooks.md), and [principles](../skills/agent-coordination/references/principles.md).

## Using the board

- Schema v2 keeps one board at the primary checkout's `.agent-coordination/` for all linked Git worktrees. It refuses ambiguous existing per-worktree boards.
- Ownership uses explicit file/directory scopes and session identities. `new` reserves the whole source by default for code tasks; choose disjoint scopes for parallel work. This is a cooperative protocol, not an OS permission boundary.
- `plan` records acceptance commands as an executable plus literal argument arrays. `qa` runs them with time and output bounds and stores exit codes and logs.
- A reviewer records their own identity, separate from implementation participants. Review and QA are tied to HEAD, the index and tracked or nonignored untracked source content. New plans also bind receipts to the task contract and an optional environment descriptor.
- `orchestrate.ps1` dispatches one bounded phase through either CLI, with a preview by default and explicit `-Execute`. Review defaults to the other runtime. It does not approve its own QA or complete tasks from agent prose.
- Selected Poteto principles and task-specific playbooks are installed for both runtimes. Model routing comes from one `model-policy.json`; existing profile responsibilities remain.

Run these commands from the rules repository root to initialize a board in another checkout and list its tasks:

```powershell
pwsh -NoProfile -File .\scripts\coordination.ps1 init -ProjectPath '<path-to-project>'
pwsh -NoProfile -File .\scripts\coordination.ps1 list -ProjectPath '<path-to-project>'
```

Use the [command walkthrough](../skills/agent-coordination/references/commands.md) for `new`, `plan`, `claim`, handoff, review, QA and `complete`. Tracked bugfixes and medium/high-risk features use [readiness contracts](../skills/agent-coordination/references/readiness.md) and a two-failure QA recovery gate.

## Verification freshness

New plans record `-RequirementRevision` (default `1`, 1–128 characters). Replan with a new revision when requirements change. Replanning clears prior review and QA. Receipts fingerprint the goal, acceptance criteria, kind, risk, stack, owned paths and plan contents, even though the board is excluded from source snapshots.

Use `plan -EnvironmentFile environment.json` to additionally fingerprint a project-relative JSON descriptor of up to 64 KiB. Record non-secret tool, runtime or session version identifiers chosen by the project. The tool checks the file at review, QA and completion, including when Git ignores it. Missing or invalid descriptors require restoring the file or replanning. A change during QA invalidates the receipt without counting as a failed implementation attempt.

The descriptor tracks the recorded bytes. Live environment probes and credentials are outside the descriptor workflow. Legacy v2 plans without `requirementRevision` keep source-only verification until replanned. Both manual and CLI review produce freshness receipts. [See command examples](../skills/agent-coordination/references/commands.md)

## Compatibility and migration

The original `scripts/coordination.ps1` is a wrapper around the packaged implementation. `show` and `list` read pilot v1 records. Use `migrate -Id T-000001` explicitly before mutating a v1 task. Migration backs up the original, preserves handoff/history, and resets review/QA because the old owner's reviewer-name field did not prove independence. Resolve duplicate per-worktree boards manually without dropping either copy. Do not merge IDs automatically.

## Scope and limits

Use a local Windows filesystem and Git. The exclusive handle serializes board mutations; only tasks with non-overlapping ownership should run concurrently. Worktree creation never copies dirty changes or merges/commits/deletes branches. Model calls, checks, and final completion remain bounded explicit operations. A crashed execution lease can be recovered only after the coordinator PID/start time is no longer active.

Manual Editor/rendered evidence is labelled as an attestation. A passing build is not proof of gameplay, visual fidelity, or acceptance in production. CLI tools still enforce their own permissions; no bypass flags are used. Actor strings are not authenticated users, so the board cannot stop a participant from falsifying records outside the protocol.

Durable `.agent-memory` stays branch-local and orchestrator-owned. Shared task JSON is execution state. Raw prompts/process logs are local artifacts, ignored by default; share selected evidence deliberately and keep secrets out of all records. Snapshots hash all Git tracked/nonignored untracked files and reject reparse paths/submodules that cannot be certified. Large Unity assets can make the first snapshot of a checkout expensive; generated directories should follow the project's Git ignore policy. Later snapshots reuse a file's content hash from `artifacts/snapshot-cache/` only while its length and write time are unchanged and it was written at least two seconds before it was hashed; an edit that keeps both the length and the old write time is not detected (the same stat-cache trade-off Git makes). Delete that directory to force a full rehash. Snapshot values are identical with or without the cache. Git output is read up to 64 Mi characters so the listings of a repository near the 100,000-file guard fit; agent and check output keeps its 4 Mi-character bound.

The [offline evaluator](../docs/offline-evaluation.md) processes supplied evidence manifests separately from the board workflow.
