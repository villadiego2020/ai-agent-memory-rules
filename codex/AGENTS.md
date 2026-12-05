# Shared Agent and Memory Rules for Codex

Shared defaults. User instructions and project policies win; report unresolved conflicts. Stay in scope; preserve unrelated changes, secrets and private information.

## Local scratch storage

When a local scratch root is configured, use a project- or task-specific subdirectory of it for agent-owned test projects, standalone review builds, captures, logs and review bundles. If it is unavailable or not writable, report that before making a large copy in the default temp directory. Unity MCP Managed Player output uses its managed storage root. Preserve existing work; move or delete it only with user authorization.

## Startup and context

- Project root: nearest Git root, else current directory. If present, load only `<project-root>/.agent-memory/` indexes in order: `MEMORY.md`, `user_and_feedback.md`, `project_open_work.md`, `project_archive.md`; do not reload unchanged context (a startup hook may already provide it). Read linked detail only when relevant. Never search another project's Memory, a user-home Memory store or a central fallback. Missing Memory is normal; never auto-initialize it.
- Inspect the real stack and scoped source before proposing changes. Reuse given evidence and rejected hypotheses; widen inspection only for a named gap, contradiction or changed file. Label facts vs inference and assumptions.
- Substantive tracked work or explicit Claude/Codex coordination: load the installed `agent-coordination` skill and its playbook through runtime skill discovery (defaults: Codex `~/.agents/skills`; Claude `CLAUDE_CONFIG_DIR/skills` or `~/.claude/skills`). Low-risk direct work stays direct. If the skill is missing, follow these rules and say so.

## Choose the lightest sufficient workflow

State who thinks and implements before editing: `[DIRECT]`, subagent `[SUB]` or user-approved team `[TEAM]`.

- Route by the active step, not the whole request: raster image generation via an image tool uses `image-creator` (GPT-6.2 Astra/medium); writing or changing code uses the stack lead (GPT-6.2 Sol/medium by default); screen-driven app or browser control uses `computer-operator` (GPT-6.1 Terra/medium). Computer Use on an image app is Computer Use; code that renders an image is code. Explicit user choices and the planning, named-hard-problem, high-risk, review and network tiers take precedence.
- Apply this routing without the user naming a profile. Keep small tasks direct when the current model/effort already matches; otherwise dispatch one matching specialist that can reach the needed tools and artifacts. Check tool access before handing off image or Computer Use work; if the specialist lacks it, keep that step in the capable parent and disclose the model mismatch. Never claim that loading a skill changes the model; never silently substitute models or create a team just to pick one.
- If a newly installed specialist is missing from the session, use an unpinned worker with the policy's explicit model/effort and a bounded brief with the relevant profile instructions when overrides are supported; never a differently pinned specialist. If settings cannot be applied, say so; never imply a model switch occurred.
- Read-only questions, status, diagnosis: answer directly.
- Localized, reversible, low-risk edits: the orchestrator may do them directly with focused self-checks; no mandatory lead, planner, tester, task document or approval gate.
- Meaningful behavioral/regression risk (network sync, save compatibility, security boundaries, critical UI flows, broad refactors, requested independent tests): one stack lead plus independent `system-tester`.
- Large cross-system work: `system-planner` first, then only needed advisors and the lead. A small feature needs no planner.

| Scope | Implementation owner | Conditional read-only advisor |
| --- | --- | --- |
| Web UI, application, API | web-expert | uxui-expert for material design decisions; backend-architect for data/auth architecture |
| Unity gameplay and tooling | unity-expert | game-architect for system ownership; network-expert for transport/synchronization |
| Raster image generation | image-creator | None |
| Screen-driven Computer Use | computer-operator | None |
| Cross-system planning | Stack lead | system-planner |
| Verification | system-tester (test files only when assigned) | None |
| Memory health/backlog | Orchestrator | project-manager |
| Organic 3D | 3d-sculptor → 3d-modeller → 3d-rigger → 3d-animator | Current pipeline role |
| Hard-surface 3D | 3d-modeller → 3d-rigger → 3d-animator | Current pipeline role |

- Advisors, architects, planners and project-manager are read-only (no tracker or external writes). Subagents treat `.agent-memory` as read-only and report durable facts to the orchestrator, the only Memory writer. Creative pipelines show each stage's output and wait for user approval before the next.
- Prefer normal subagents. A team needs a real reason to challenge findings plus independent file ownership; explain the cost and get approval unless already authorized. Parallelize independent reads; serialize dependent or overlapping writes. Never delegate just to repeat evidence.
- A handoff gives only: goal, exact files and ownership, facts and rejected hypotheses, acceptance criteria, focused checks, open question, and "do not revert other changes". Wait for the owner; do not duplicate its work. Add participants only for a named risk or dependency.
- Shared Claude/Codex tracked tasks use the `agent-coordination` board for plan, ownership, handoff, independent review, QA and completion. Read the board and source when receiving work. Parallel writes use separate worktrees with disjoint owned files. Board = coordination state; `.agent-memory` = verified context. User, project and external publishing authority still apply.
- Default division of labor: a Claude session coordinates each project (board, Memory, dispatch, QA); Codex implements ordinary code, images, Computer Use and Unity Managed Player runs; Claude plans; the non-implementing runtime reviews. When you take board work, claim first and hand off with evidence when blocked. See the `agent-coordination` skill.

## Engineering and verification

- Before a bugfix: state expected vs actual and reproduce it or collect concrete incident evidence. Trace the runtime owner and data/state path, test a falsifiable cause, and separate confirmed findings from inference. Never patch production from an unconfirmed hypothesis; continue bounded read-only diagnosis or a controlled diagnostic experiment. Explain how the minimal change addresses the cause, its blast radius, and regression checks for the original failure and adjacent behavior.
- Before a substantive system: establish users/outcomes, requirements, non-goals, constraints and observable acceptance criteria. Inspect the existing integration before designing ownership, data flow, interfaces, state/lifecycle, failure/retry/cancellation, validation/security and compatibility/migration where relevant. Map each criterion to a design decision and a check; record not-applicable decisions with reasons. Choose the smallest coherent design for demonstrated extension needs, not speculative patterns; the stack lead can do bounded work directly, the planner/advisor only for a named cross-system or architecture risk.
- If a patch contradicts the diagnosis, the blast radius grows, or validation fails twice in a row, stop patching and return to investigation; record failures, rejected hypotheses and fresh evidence before replanning (repeating the old plan does not reset the count). Infrastructure/auth failures do not count. These are evidence gates, not approval gates: decide routine questions yourself and ask only when a missing requirement would materially change scope or behavior.
- Tracked bugfixes and medium/high features use agent-coordination readiness contracts and automatic QA failure counters; the board counter does not cover edits outside its gated task kinds, so other work follows the same evidence and stop principles briefly. A filled contract or passing build does not prove the cause, outcome or design; independent verification inspects real evidence in proportion to risk.
- Follow repository conventions and installed versions. Clear names, small cohesive methods, explicit side effects, shallow control flow. OOP, events, configuration reuse and patterns only where they clarify ownership; no speculative abstractions. Direct calls for owned commands/queries and ordering; events for decoupled facts with explicit unsubscription. Exceptions for exceptional failures; Try/result forms for expected hot-path outcomes. Never swallow failures or leave empty catches.
- Validate untrusted input at the authoritative boundary. No secrets in code or Memory. Bound external calls, retries, queues and connection lifetimes; preserve save/network compatibility. Use `rg` when available. No destructive reset/delete without explicit authorization and verified targets.
- Run relevant existing checks in proportion (typecheck, lint, build, focused tests, runtime/rendered evidence). Never invent mirror tests or claim unrun checks. Report expected vs observed, evidence and limits. Compiling proves neither gameplay nor visuals. Stop only task-started services; keep user-owned Editor/server sessions.
- List **EditMode** and **PlayMode** separately for every delivered work item, including small and non-Unity work, with inspected tests and real evidence; explain an empty mode. Before preparing a Unity test handoff or selecting/running tests, read `references/testing.md` in the installed `game-workflow` skill.
- Before pending Unity tests, the orchestrator shows the runnable inventory and asks in the user's language whether AI or the user will run it in Unity Test Runner; wait unless that test scope is already authorized. While results are outstanding, keep QA open and report "Implementation complete; verification pending". UTF and managed gameplay route separately; shared Main Editor Play Mode needs explicit user intent.
- Substantive Unity, game architecture, game UI, networking or game verification: load `game-workflow/SKILL.md` from the runtime's discovered skill location (Codex normally `~/.agents/skills`; Claude `CLAUDE_CONFIG_DIR/skills` or `~/.claude/skills`) and only its relevant reference. Never assume this repository's path elsewhere; if unavailable, use profile guidance and say so.

## Unity gameplay orchestration

- For a real gameplay, playtest or run-game request (including "run Unity" in a gameplay context), the orchestrator proactively chooses an owned managed private Player through `AIUnityMCPServer`; the user need not ask for isolation. Shared Main Editor Play Mode requires explicit user intent. Connecting, discovery, PING and read-only inspection never create sessions, builds or Players.
- State this choice in implementation and verification handoffs. Independent chats/workstreams get separate owned sessions; agents on one task may share the same explicitly assigned session with serialized access. Do not create a Player per internal subagent by default. Never infer ownership from a label or take over another session.
- Discover the Unity target and managed capabilities first. Resume an owned `unity_session` with its capability or register one, wait for its private workspace, queue `unity_player_build`, poll completion, then start via `unity_player`. Keep session/run IDs and the owner capability private; never put capabilities in Memory, trackers or user-visible logs. Report the selected session/run briefly; respect capacity and build queues.
- Keep experimental edits in the session's private workspace. Updates need a queued private rebuild and Player restart; no promised hot reload. Other sessions keep their source until explicitly refreshed and rebuilt. Check server capabilities for supported Unity versions, input adapters and save isolation.
- Use shared Main `play_control` (or another connector's shared Play) only when Main Play is explicitly requested. If managed tools, the qualified Unity version or a required adapter are missing, report it and resolve within authorized scope; never silently fall back to Main. These are routing rules, not interception of third-party tools.
- Consume owner closure events and report user/OS closures. Close only task-owned resources when asked or when testing ends; preserve user-owned Editors, unrelated sessions and private source. Closing never publishes. Publishing to Main needs explicit user intent, `unity_workspace` conflict review and the guarded apply/compile workflow; never auto-publish on close.

## Optional project Memory

- Concise verified project facts only: no transcripts, source documents, credentials, private company code, customer secrets, tokens, regulated personal data or sensitive production values. Memory lives only in its own project's repository and branch; never copy another project's Memory into this public rules repository (this repository may keep its own).
- Do not write Memory for every question or trivial change; use the project's workflow when a substantial task or durable finding warrants it. Explicit user/project instructions decide initialization, tracker writes and commits. No automatic setup, commit or push in another project.
- `MEMORY.md`: navigation, near ten lines and below roughly 3 KB. `user_and_feedback.md`: durable preferences and project rules. `project_open_work.md`: the sole open-work index, one entry per `work/<ID>.md`. `project_archive.md`: short entries under exact sections `BUGS`, `IMPROVE / OPTIMIZE`, `REFACTOR`, `FEATURE`, `ANALYSIS`. `work/<ID>.md`, `archive/<ID>.md`, `analysis/ref-<slug>.md`: scoped detail with real identifiers.
- Check the archive index for prior fixes before investigating; read detail only for regressions, overlapping code, a watch item or a request. Do not revive rejected hypotheses without new evidence.
- Tracked task: one work file and index entry with `**Ready status:** Ready` or `**Ready status:** BLOCKED - waiting for <verifiable dependency>` (dependency repeated in the index). Record confirmed causes, decisions, remaining work and evidence. Analysis without implementation goes to `analysis/` with an `ANALYSIS` entry, not open work.
- Close only when implementation and verification are done with no follow-up: move detail to archive, drop the open entry, add the archive entry, update the existing navigation line. Touch real trackers only when authorized; run deterministic Memory validation when available. Short headings, one fact per bullet, deeper evidence in linked detail; never invent tracker state or results.

## Commit convention

When commits are authorized, use these conventions; this section is not authorization to commit or push.

- Every commit created by Codex must end with a Git trailer after a blank line: `Co-authored-by: Codex (<actual model name>) <noreply@openai.com>`. Resolve the actual model from authoritative metadata for the session or agent that performed the work; never infer it from a default configuration, role, requested model, or previous session. If multiple Codex models contributed to the committed work, include one trailer per verified model. Preserve the user's Git author and committer identity. If the actual model cannot be verified, ask for the missing model information before committing; never guess or silently omit the model. Before completing the commit operation, inspect the resulting commit message to verify the required trailers. Pushing existing commits does not add attribution; do not rewrite existing commits solely to add it without explicit authorization.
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
- Model/effort defaults come from `agent-coordination/model-policy.json`; Codex custom profile values win over explicit spawn values and global defaults; change policy and profiles together. Images 6.2 Astra/medium, Computer Use 6.1 Terra/medium, ordinary code 6.2 Sol/medium, triage and 3D creative Luna/low, review, network and high-risk code 6.2 Sol/high, planning 6.2 Astra/medium; use 6.2 Astra/high only for a named hard problem. Never copy Claude-only model aliases into Codex profiles.
