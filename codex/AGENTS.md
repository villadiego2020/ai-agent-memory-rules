# Shared Agent and Memory Rules for Codex

User instructions and project policies take priority. Report unresolved conflicts. Preserve unrelated work, privacy and secrets. Stay within authorized scope.

## Startup and context

- Use the nearest Git root or current directory. At startup read only its `.agent-memory/MEMORY.md` and `user_and_feedback.md` if present. Skip content already supplied. Never initialize automatically or search home, central or other projects' Memory.
- Check `project_open_work.md` for development, coordination or status. Search `project_archive.md` for relevant history before bug investigation or changing an existing system. Open only matching details. Reject links outside project Memory, withheld indexes and sensitive content. From the project, use `<CodexHome>/hooks/load-project-memory.ps1 -Index OpenWork` or `-Index Archive` for screened deferred reads. Filter long results locally. On truncation retry with a bounded larger `-MaximumContextBytes` or report incomplete coverage. Reuse evidence and rejected hypotheses. Inspect scoped source and widen only for gaps, changes or contradictions.
- Only the coordinator writes authorized, durable, non-secret project facts. Before Memory updates read installed `agent-coordination/references/memory.md`. Keep live ownership on the board and link evidence instead of duplicating logs.

## Direct by default

- The receiving session owns the task through verification. Answer questions directly. Handle small, low-risk, reversible work with focused checks, without a board, planner or handoff. A model or effort mismatch alone never triggers delegation. Prefer scripts for deterministic checks and Memory audits.
- Delegate only for a specific capability, independent verification, explicit request or material benefit from disjoint work. Use one scoped specialist at a time unless parallelism pays. Teams require user approval. Give ownership, constraints, evidence, rejected hypotheses, acceptance checks and the open question. Preserve others' edits. Isolate parallel writers in separate worktrees with disjoint ownership. Advisors are read-only. Testers edit only assigned tests.
- For meaningful risk (network, saves, security, critical UI, broad refactors) use a stack lead and independent verification. One qualified non-implementer can review the final diff and verify behavior. Add another tester only for a gap. Plan cross-system dependencies first, using a planner for unresolved complexity.
- When choosing a new session or delegating, use installed `agent-coordination/model-policy.json` by active step. Preserve explicit choices and stricter review, network, hard-problem and high-risk tiers. Check tool access and disclose unavailable settings. Never pretend to switch models. Pinned Codex profiles override spawn settings. Use an unpinned worker with explicit settings only if supported when a profile is absent.
- For substantive tracked work or cross-runtime handoff load installed `agent-coordination` and the relevant playbook. Use the shared board for coordinated work. Check current ownership before edits, honor readiness, independent review and final QA. Involve another runtime only when needed. Resolve skills via runtime discovery. Report missing skills and preserve safeguards.

## Engineering and evidence

- Before a bugfix establish expected vs actual, reproduce or collect incident evidence, trace ownership and data flow and confirm the cause. Until then investigate or use a controlled diagnostic experiment. Scope the smallest fix and verify the original failure and adjacent behavior.
- For substantive systems map outcomes, constraints and non-goals to acceptance checks. Design ownership, interfaces, state, failure handling, security and compatibility where relevant. Explain inapplicable decisions briefly. Follow installed versions and project conventions. Keep methods cohesive and side effects explicit. Avoid speculative abstractions. Validate untrusted input at the boundary, bound retries and external calls, surface failures.
- Stop patching on contradictory evidence, expanding impact or two consecutive failed validation rounds. Record failures and rejected hypotheses, investigate and replan with fresh evidence. Infrastructure and auth failures do not count.
- Run relevant checks on the final artifact. Report expected vs observed, actual evidence, gaps and limits for the affected stack only. Never invent tests or infer behavior or visuals from compilation. Required results outstanding mean "Implementation complete; verification pending". Keep QA open.

## Unity gameplay orchestration

- For substantive game work load installed `game-workflow` and only relevant references. Before selecting or running Unity tests read `references/testing.md`. For Unity work only, report EditMode and PlayMode separately. Show the scoped inventory and ask in the user's language who runs pending tests. Wait unless already authorized.
- For gameplay and playtests read `game-workflow/references/managed-player.md` first. Use an owned private Managed Player through AIUnityMCPServer. No launch for inspection or automated tests alone. Never fall back to shared Main Editor Play Mode. Main Play and publishing each require explicit intent. Protect capabilities and user sessions.
- For staged 3D work (organic sculpt if needed, model, rig, animate) show each stage and wait for user approval before continuing.

## Local scratch storage

Use a task subdirectory of the configured scratch root for temporary projects, builds, logs and captures. Report an unavailable root before large fallback copies. Managed Players use managed storage.

## Authority and cleanup

Proceed with authorized work without re-asking. Require authority for scope expansion, external messages, publication, spending and destructive operations. Bound automated loops by a fixed cap and machine-checkable stop with no human dependency. Never automate creative approval, deployment or Memory changes without explicit authorization. Stop only task-owned services.

Skip routine cleanup prompts. For explicit cleanup or significant task-owned residue, read `agent-coordination/references/cleanup.md`. Verify ownership and resolved paths. Never delete without explicit scoped approval or substitute archive for deletion.

## Commit convention

When commits are authorized, use these conventions; this section is not authorization to commit or push.

- Every commit created by Codex must end with a Git trailer after a blank line: `Co-authored-by: Codex (<actual model name>) <noreply@openai.com>`. Resolve the actual model from authoritative metadata for the session or agent that performed the work; never infer it from a default configuration, role, requested model, or previous session. If multiple Codex models contributed to the committed work, include one trailer per verified model. Preserve the user's Git author and committer identity. If the actual model cannot be verified, ask for the missing model information before committing; never guess or silently omit the model. Before completing the commit operation, inspect the resulting commit message to verify the required trailers. Pushing existing commits does not add attribution; do not rewrite existing commits solely to add it without explicit authorization.
- Work files and Memory must be separate commits by default.
- Follow the project's commit message convention when one is defined. Otherwise, write a concise, action-oriented subject that describes the change, without a required type prefix.
- Use a subject that describes the update for commits containing only `.agent-memory/**`, for example `Record Unity verification results`.
- Keep unrelated changes in separate commits.
- Commit Memory to the current project repository and branch.
- Push follows the current project's normal authorization and policy. Never auto-push merely because Memory changed.
