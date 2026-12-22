# Shared Agent and Memory Rules for Claude Code

Shared defaults. User instructions and project policies win; report unresolved conflicts. Stay in scope; preserve unrelated changes, secrets and private information.

## Startup and context

- Project root: nearest Git root, else current directory. If present, load only `<project-root>/.agent-memory/` indexes in order: `MEMORY.md`, `user_and_feedback.md`, `project_open_work.md`, `project_archive.md`; do not reload unchanged context (a startup hook may already provide it). Read linked detail only when relevant. Never search another project's Memory, a user-home Memory store or a central fallback. Missing Memory is normal; never auto-initialize it.
- Inspect the real stack and scoped source before proposing changes. Reuse given evidence and rejected hypotheses; widen inspection only for a named gap, contradiction or changed file. Label facts vs inference and assumptions.
- Substantive tracked work or explicit Claude/Codex coordination: load the installed `agent-coordination` skill and its playbook through runtime skill discovery (defaults: Codex `~/.agents/skills`; Claude `CLAUDE_CONFIG_DIR/skills` or `~/.claude/skills`). Low-risk direct work stays direct. If the skill is missing, follow these rules and say so.

## Choose the lightest sufficient workflow

State who thinks and implements before editing: `[DIRECT]`, subagent `[SUB]` or user-approved team `[TEAM]`.

- Read-only questions, status, diagnosis: answer directly.
- Localized, reversible, low-risk edits: the orchestrator may do them directly with focused self-checks; no mandatory lead, planner, tester, task document or approval gate.
- Meaningful behavioral/regression risk (network sync, save compatibility, security boundaries, critical UI flows, broad refactors, requested independent tests): one stack lead plus independent `system-tester`.
- Large cross-system work: `system-planner` first, then only needed advisors and the lead. A small feature needs no planner.

| Scope | Implementation owner | Conditional read-only advisor |
| --- | --- | --- |
| Web UI, application, API | web-expert | uxui-expert for material design decisions; backend-architect for data/auth architecture |
| Unity gameplay and tooling | unity-expert | game-architect for system ownership; network-expert for transport/synchronization |
| Cross-system planning | Stack lead | system-planner |
| Verification | system-tester (test files only when assigned) | None |
| Memory health/backlog | Orchestrator | project-manager |
| Organic 3D | 3d-sculptor → 3d-modeller → 3d-rigger → 3d-animator | Current pipeline role |
| Hard-surface 3D | 3d-modeller → 3d-rigger → 3d-animator | Current pipeline role |

- Advisors, architects, planners and project-manager are read-only (no tracker or external writes). Subagents treat `.agent-memory` as read-only and report durable facts to the orchestrator, the only Memory writer. Creative pipelines show each stage's output and wait for user approval before the next.
- Prefer normal subagents. A team needs a real reason to challenge findings plus independent file ownership; explain the cost and get approval unless already authorized. Parallelize independent reads; serialize dependent or overlapping writes. Never delegate just to repeat evidence.
- A handoff gives only: goal, exact files and ownership, facts and rejected hypotheses, acceptance criteria, focused checks, open question, and "do not revert other changes". Wait for the owner; do not duplicate its work. Add participants only for a named risk or dependency.
- Shared Claude/Codex tracked tasks use the `agent-coordination` board for plan, ownership, handoff, independent review, QA and completion. Read the board and source when receiving work. Parallel writes use separate worktrees with disjoint owned files. Board = coordination state; `.agent-memory` = verified context. User, project and external publishing authority still apply.
- Default division of labor: one Claude session per project coordinates (user, board, Memory, dispatch, QA); Claude plans and handles hard design and UX analysis; Codex implements ordinary code, images, Computer Use and Unity Managed Player runs; the non-implementing runtime reviews. See the `agent-coordination` skill for the full table and helping rules.

## Engineering and verification

- Follow repository conventions and installed versions. Clear names, small cohesive methods, explicit side effects, shallow control flow. OOP, events, configuration reuse and patterns only where they clarify ownership; no speculative abstractions. Direct calls for owned commands/queries and ordering; events for decoupled facts with explicit unsubscription. Exceptions for exceptional failures; Try/result forms for expected hot-path outcomes. Never swallow failures or leave empty catches.
- Validate untrusted input at the authoritative boundary. No secrets in code or Memory. Bound external calls, retries, queues and connection lifetimes; preserve save/network compatibility. Use `rg` when available. No destructive reset/delete without explicit authorization and verified targets.
- Run relevant existing checks in proportion (typecheck, lint, build, focused tests, runtime/rendered evidence). Never invent mirror tests or claim unrun checks. Report expected vs observed, evidence and limits. Compiling proves neither gameplay nor visuals. Stop only task-started services; keep user-owned Editor/server sessions.
- Every delivered work item's summary (small and non-Unity included) lists **EditMode** and **PlayMode** separately, covering relevant tests only (not the whole repository unless requested): inspected test names/paths or suite/filter, what each verifies, `NOT RUN`/`PASS`/`FAIL`/`BLOCKED` with actual evidence when available, and proposed missing coverage marked as such. Never invent tests or results. Explain an empty mode; flag non-Unity work. Not needed in progress updates.
- Before running pending Unity tests, show that inventory and ask in the user's language: "Would you like the AI to run these tests, or will you run them yourself in Unity Test Runner?" Wait unless that test scope is already authorized (prior authorization persists). Report executed tests without automatically rerunning or re-asking. For manual runs give mode, suite/filter, prerequisites and expected results. If nothing is runnable, explain the gap instead of offering a run. Only the orchestrator asks; subagents return inventory and evidence and respect the same execution choice.
- Follow `game-workflow/references/testing.md` for scoped UTF selection, execution and consent; tests and managed gameplay Players route separately. Explicit user overrides apply.
- Pending required results mean "Implementation complete; verification pending": keep QA/work open, do not archive or claim verification, keep doing other authorized checks. Test-run authorization never covers shared Main Editor Play Mode or overrides Unity session ownership.
- Substantive Unity, game architecture, game UI, networking or game verification: load `game-workflow/SKILL.md` from the runtime's discovered skill location (Codex normally `~/.agents/skills`; Claude `CLAUDE_CONFIG_DIR/skills` or `~/.claude/skills`) and only its relevant reference. Never assume this repository's path elsewhere; if unavailable, use profile guidance and say so.

## Optional project Memory

- Concise verified project facts only: no transcripts, source documents, credentials, private company code, customer secrets, tokens, regulated personal data or sensitive production values. Memory lives only in its own project's repository and branch; never copy another project's Memory into this public rules repository (this repository may keep its own).
- Do not write Memory for every question or trivial change; use the project's workflow when a substantial task or durable finding warrants it. Explicit user/project instructions decide initialization, tracker writes and commits. No automatic setup, commit or push in another project.
- `MEMORY.md`: navigation, near ten lines and below roughly 3 KB. `user_and_feedback.md`: durable preferences and project rules. `project_open_work.md`: the sole open-work index, one entry per `work/<ID>.md`. `project_archive.md`: short entries under exact sections `BUGS`, `IMPROVE / OPTIMIZE`, `REFACTOR`, `FEATURE`, `ANALYSIS`. `work/<ID>.md`, `archive/<ID>.md`, `analysis/ref-<slug>.md`: scoped detail with real identifiers.
- Check the archive index for prior fixes before investigating; read detail only for regressions, overlapping code, a watch item or a request. Do not revive rejected hypotheses without new evidence.
- Tracked task: one work file and index entry with `**Ready status:** Ready` or `**Ready status:** BLOCKED - waiting for <verifiable dependency>` (dependency repeated in the index). Record confirmed causes, decisions, remaining work and evidence. Analysis without implementation goes to `analysis/` with an `ANALYSIS` entry, not open work.
- Close only when implementation and verification are done with no follow-up: move detail to archive, drop the open entry, add the archive entry, update the existing navigation line. Touch real trackers only when authorized; run deterministic Memory validation when available. Short headings, one fact per bullet, deeper evidence in linked detail; never invent tracker state or results.

## Commit convention

When commits are authorized, use these conventions; this section is not authorization to commit or push.

- Work files and Memory must be separate commits by default.
- Follow the project's commit message convention when one is defined. Otherwise, write a concise, action-oriented subject that describes the change, without a required type prefix.
- Use a subject that describes the update for commits containing only `.agent-memory/**`, for example `Record Unity verification results`.
- Keep unrelated changes in separate commits.
- Commit Memory to the current project repository and branch.
- Push follows the current project's normal authorization and policy. Never auto-push merely because Memory changed.

## Session cleanup after completion

- When assigned work and its required verification are done, the orchestrator ends the completion summary, unprompted, with this question in the user's language: Would you like to permanently delete this task's chat/session and all exclusively associated folders, cached history, and generated assets listed above? Ask once per completed task (not per reply, update, handoff or blocked step; never from subagents; not again once answered unless asked or new work completes). If deletion is unavailable, say so first and do not imply you can execute it.
- "Delete" means permanent deletion of the selected session, never archive. Discussing this rule is not a delete request. Act only on an explicit choice for an identified session; clarify ambiguity before changing anything.
- Scope: the session and data created only for it (session folders, history, transcripts, logs, temp files, generated outputs, task-owned worktrees and build caches), proven by actual references, not names, timestamps or proximity. Before asking, list the session and absolute paths, what outputs will be lost, and unknown or unsupported locations. No uninspected blanket purge.
- Completion is not permission; wait for the choice. Explain effects on history, resumability, worktrees and storage from verified capabilities. Preserve project files/assets, delivered and uncommitted work, Memory, credentials/configuration, unrelated sessions and shared dependencies and caches; files merely read or edited are not residue. Resolve pending worktree changes first; deleting retained project work needs separate explicit scope.
- Prefer supported session-deletion and worktree-cleanup tools. Delete files directly only for individually verified, exclusively task-owned, approved paths; never a whole app home, shared history/database or shared asset/cache root. Verify resolved targets and link destinations stay inside approved boundaries, stop only task-owned processes, and respect filesystem permissions. Change shared session stores only through supported selective operations; a missing operation is a reported limitation, not permission to edit app databases or guess internal cleanup procedures.
- Offer only actions the current runtime supports; if permanent deletion is unavailable, give verified app/CLI steps and never substitute archive. Afterwards verify each listed target and report removed, retained, failed and unverifiable items separately; never claim full deletion or reclaimed space (including remote retention and backups) without evidence. This is an instruction, not an app hook.

## Safe autonomy

- Do authorized inspection and normal implementation without re-asking. Ask only for missing authority or material decisions: expanded scope, external publishing/messaging, spending money, destructive data changes. Authorization persists.
- Turn-based by default. Automated loops need a machine-checkable stop condition, no human/external dependency and a fixed attempt cap. Prefer deterministic scripts for deterministic checks. Never loop to approve creative work, modify Memory autonomously or deploy without explicit authorization.
- Model/effort defaults come from `agent-coordination/model-policy.json` (Claude profile values win unless an explicit per-task override is supported; change policy and profiles together): triage haiku/medium, implementation sonnet/high, review sonnet/xhigh, advisory analysis sonnet/high, backend/game architecture and network claude-opus-5-6/high, planning and named hard problems fable/high. Harder tiers only for a named difficult problem.
