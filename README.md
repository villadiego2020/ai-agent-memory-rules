# AI Agent Memory Rules

**Single-Agent by default. Multi-Agent by evidence**

Shared rules, agent profiles, and PowerShell tools for **Codex and Claude Code on Windows**. Install once per user. Each project can opt into a shared task board, project-local Memory, or both.

| Component | When to use it |
| --- | --- |
| [Rules and agent profiles](agents/README.md) | Choose who does the work and how to verify it. There are 13 shared roles and two Codex-specific roles for raster images and Computer Use. |
| [Agent coordination](#how-claude-and-codex-work-together) | Plan work, transfer ownership, review changes, and run QA across runtimes. |
| [Game workflow](skills/game-workflow/SKILL.md) | Work on Unity gameplay, architecture, UI, networking, and verification. |
| [Project Memory](#project-memory) | Keep verified decisions and task history with the project. |
| [Repository skills](#repository-skills) | Select checks from a Git diff, diagram a workflow, or review a UI. |

## Install on Windows

From the repository root, use Windows PowerShell 5.1 (`powershell.exe`) or PowerShell 7 (`pwsh`). Preview the changes with `-WhatIf` before installing. For one runtime, replace `Both` with `Codex` or `Claude`.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\validate.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1 -Platform Both -Mode Copy -WhatIf
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1 -Platform Both -Mode Copy
```

| Installed component | Codex | Claude Code |
| --- | --- | --- |
| Rules | `<CodexHome>/AGENTS.md` from [codex/AGENTS.md](codex/AGENTS.md) | `<ClaudeHome>/CLAUDE.md` from [RULES.md](RULES.md) |
| Profiles | `<CodexHome>/agents/*.toml` | `<ClaudeHome>/agents/*.md` |
| Shared skills | `<userprofile>/.agents/skills/{game-workflow,agent-coordination}/` | `<ClaudeHome>/skills/{game-workflow,agent-coordination}/` |
| Memory loading | `SessionStart` and `SubagentStart` hooks | Instructions in `CLAUDE.md` |

Override the configuration roots with `-CodexHome` and `-ClaudeHome`. Otherwise, the installer uses `CODEX_HOME` and `CLAUDE_CONFIG_DIR` when set, then falls back to the standard user directories. If you override `-CodexSkillsHome`, use the same path for validation and removal.

- **Copy** keeps a snapshot in each configuration directory. To update, inspect the diff and rerun the installation with `-Force`.
- **Link** points managed files at this checkout. Keep the checkout available. Run the [Link Mode test](#link-mode) to verify symbolic link support in isolated homes.
- **Conflicts** stop installation. With `-Force`, the installer backs up affected files and the manifest under `<configuration home>/.ai-agent-memory-rules/backups/`. It merges Codex hooks and preserves unrelated custom profiles, hooks, and skill files.

Put machine-specific Codex rules in `<CodexHome>/AGENTS.local.md`. Copy mode appends them to the shared rules and records a hash of the combined file. Reinstall with `-Force` after editing the overlay. Link mode stops if the overlay exists. Uninstall preserves it. Claude reads local rules from `<ClaudeHome>/rules/*.md`.

Start a new session to load updated rules and profiles. Review Codex hooks with `/hooks` if prompted to trust them.

If a project defines a [scratch root](codex/AGENTS.md#local-scratch-storage), use a task-specific subdirectory for temporary work and evidence. Unity MCP Managed Player builds use their own managed storage.

### Validate an installation

The validator compares installed files with the manifest and checkout. It also checks the composed Codex rules in Copy mode. If a copy is stale, review the diff, reinstall with `-Platform Both -Mode Copy -Force`, and repeat both checks.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\validate.ps1 -Installed -Platform Codex
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\validate.ps1 -Installed -Platform Claude
```

### Uninstall

Preview the removal first. Run the second command only when you want to uninstall.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\uninstall.ps1 -Platform Both -WhatIf
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\uninstall.ps1 -Platform Both
```

Uninstall only removes managed files covered by the manifest and allowlist. It stops on modified files unless you use `-Force` to back them up first. Project Memory and user-added skill files remain in place.

## Choose a workflow

- The session that receives the request owns it through verification. Keep questions and small, low-risk, reversible changes direct, even if the current model differs from the suggested profile. Use scripts for deterministic checks.
- Report evidence for the affected stack. Reserve EditMode and PlayMode inventories for Unity work. Offer [cleanup](skills/agent-coordination/references/cleanup.md) only on request or for significant task-owned residue.
- For save compatibility, networking, security, or critical UI changes, use a stack lead and independent verification. One eligible reviewer can inspect the diff and verify behavior. Plan cross-system dependencies first and add a planner for unresolved complexity.
- For bugs, record expected and observed behavior and confirm the cause. For medium- and high-risk features, define requirements, non-goals, and a check for each acceptance criterion. See the [readiness contracts](skills/agent-coordination/references/readiness.md).
- For a staged 3D pipeline, show each stage to the user and wait for approval before continuing.

The [model policy](skills/agent-coordination/model-policy.json) guides new sessions and necessary delegations by role and risk. Think in four levels of work, from economical triage through standard implementation and advanced planning to critical review. The exact roles and explicit workload overrides remain available. Codex defaults include GPT-6.2 Sol/medium for ordinary implementation, GPT-6.3 Astra/high for review and high-risk work, GPT-6.3 Astra/medium for raster generation, and GPT-6.1 Terra/medium for Computer Use. Codex profile settings take precedence over spawn arguments and global defaults. Use `-Workload code`, `image`, or `computer` for explicit Codex implementation routing. Tool availability depends on the runtime.

## How Claude and Codex work together

Either runtime can finish work alone. Use the shared board for a requested handoff, a necessary cross-runtime capability or independent cross-runtime review. The receiving session coordinates unless the user or project assigns another owner. The two runtimes exchange task records and artifact paths through `.agent-coordination/` in the primary Git checkout. Linked worktrees share that board. Each session can resume from the recorded evidence without access to the other session's chat.

```mermaid
flowchart TD
    A[User goal] --> B{Needs coordination?}
    B -->|No| C[Direct work and focused checks]
    B -->|Yes| D[Coordinator records plan, owner and checks]
    D --> E{Implementation owner}
    E -->|Codex| F[Codex edits owned files]
    E -->|Claude| G[Claude edits owned files]
    F --> H{Independent review needed?}
    G --> H
    H -->|Yes| I[Eligible reviewer inspects source and evidence]
    H -->|No| L
    I --> J{Review passed?}
    J -->|No| K[Inspect evidence and revise]
    K --> E
    J -->|Yes| L[Coordinator runs planned QA]
    L --> M{Checks pass on current snapshot?}
    M -->|No| K
    M -->|Yes| N[Complete task and record verified findings]
```

The diagram shows a two-runtime task with independent review. Each transition requires an explicit action. The workflow never starts an automatic retry loop, commits changes, or publishes a branch on its own.

| Stage | Who acts | What the next person or agent receives |
| --- | --- | --- |
| 1. Scope and plan | Claude normally handles planning, design, and UX analysis. | Initialize the board once with `init`. Record the goal, acceptance criteria, risk, owner, and owned files with `new`. Attach evidence, readiness details where required, and checks with `plan`. |
| 2. Implement | Codex normally handles code, images, Computer Use, and managed gameplay. Claude can own implementation instead. | The owner may read necessary worktree evidence and edit only assigned files. Parallel writers use separate worktrees with disjoint ownership. The worker reports changes, evidence, and limitations. |
| 3. Transfer if blocked | The current owner records `handoff`. The recipient reads the task and runs `claim`. | Include artifact paths, rejected hypotheses, completed checks, and the next question. Changing owners invalidates prior review and QA. A new task already has an owner. |
| 4. Review | For non-analysis work above low risk an independent reviewer inspects the actual diff and evidence. CLI review defaults to the other runtime. | Review leaves ownership in place. A failed verdict blocks QA and completion. Resolve findings and review the revised source. If both runtimes edited the work, use an eligible independent reviewer. |
| 5. Verify and close | The coordinator runs `qa` and then `complete` against the verified snapshot. | Check the source, plan, and declared environment for changes. Refresh stale evidence. After two consecutive gated validation failures, investigate and replan before patching. Record durable findings in project Memory when appropriate. |

**Example.** For a save-loading bug, Claude records a failing old-save fixture, the expected result, and the checks. Codex edits the loader. Claude examines the diff against the fixture. The coordinator runs the required compatibility checks before closing. In the reverse direction, a Claude-owned change receives a Codex review. Only a permission block limited to planned checks can use the `pending-qa` path. Missing inputs or tools still require resolution.

### Dispatch and recovery

`orchestrate.ps1` previews the prompt by default. `-Preflight` checks the CLI, sign-in, and required tools. `-Execute` runs one phase with a timeout and the runtime's permissions. A successful preflight cannot establish provider entitlement or guarantee that a shell will start.

Use `coordination.ps1 resume -Id T-000001 -Json` to inspect evidence and next steps. Use `coordination.ps1 reconcile -Json` to compare the board, Memory, and project files. Both are read-only. See the [board guide](coordination/README.md) and [command reference](skills/agent-coordination/references/commands.md).

### Efficiency and evidence

| Mechanism | What to measure |
| --- | --- |
| Direct handling for small changes and one worker per phase | Dispatch count and elapsed time. Independent review adds a provider call, so reserve it for work that warrants it. |
| Role-specific prompt budgets and concise handoffs | Inspect preview omissions and reported input tokens. Adjust `-ContextBudgetChars` if a critical detail would be omitted. Character limits and token counts are different measures. |
| Path-scoped supplemental checks | Compare selected checks with planned checks. Keep core checks unscoped so they always run. Use broader coverage when dependencies are uncertain. |
| Snapshot-bound review and QA | Track stale evidence, failed reviews, repeated dispatches, and implementation after a failed review separately. |

**Live verification on Windows, 19 December 2026.** Each host ran two isolated tasks. Each implementer read a random value from a file and wrote the expected result to its owned file. The peer reviewed it independently. QA checked the exact value, the untouched peer file, and the diff.

| Coordinator host | Codex implements, Claude reviews | Claude implements, Codex reviews | QA checks run / planned |
| --- | --- | --- | --- |
| Windows PowerShell 5.1 | Passed after a timed-out edit was inspected and resumed | Passed | 4 / 6 |
| PowerShell 7 | Passed | Passed after clarifying read access for review | 4 / 6 |

All four tasks reached `complete`. The board recorded ten provider dispatches across eight implementation and review phases, including the timeout and one `needs-input` result. QA ran the core diff check and the relevant file check on every task, omitting four unrelated checks. These small fixtures demonstrate routing and recovery. They do not establish a speedup or cost saving against a single-agent baseline. Codex cost data was unavailable in this run.

Run these commands from a project with a board, using the checkout path and task ID for your project.

```powershell
$ToolRoot = 'C:\path\to\ai-agent-memory-rules'
pwsh -NoProfile -File "$ToolRoot/scripts/coordination.ps1" insights -ProjectPath . -Id T-000001 -Json
pwsh -NoProfile -File "$ToolRoot/scripts/coordination.ps1" insights -ProjectPath . -Json
```

Read [dispatch metrics](skills/agent-coordination/references/commands.md#context-budgets-and-measured-outcomes) alongside the underlying receipts. Compare similar tasks and include failed attempts. Missing provider usage or cost stays unknown. Suggestions require human review and never change policy automatically.

### On-demand session metrics

Run from the project root after a Copy install. Either installed copy reads both runtimes. No board setup, model calls, scheduled tasks, hooks or prompt changes are required. Use PowerShell 5.1 or 7 with Python 3.10+ (standard library only). The launcher checks the bundled Codex interpreter, then `python` on PATH. Use `-PythonPath` to override it.

```powershell
$metrics = "$HOME/.agents/skills/agent-coordination/scripts/session-metrics.ps1"
# Claude-only installation: use "$HOME/.claude/skills/agent-coordination/scripts/session-metrics.ps1"
& $metrics
& $metrics -Runtime Claude -NoSave -Json
```

- Select a project with `-ProjectPath` (default current directory). Choose `-Runtime Codex`, `Claude` or `Both` (default). The reader scans local Codex rollout headers and the matching Claude project directory under the configured homes. It reads matching JSONL records locally and retains only usage metadata. It does not read project Memory.
- The table shows median token counts per observed session tree. One tree can span multiple tasks. A single observed thread does not prove no delegation occurred. Parent and child counts include only available local logs. Missing, archived or externally launched sessions may be invisible. Do not combine provider totals or add cache columns to input.
- Codex uses the last cumulative count per thread, checking increments against individual calls. Explicit spawned threads count separately; auxiliary threads such as approval checks are excluded. Claude deduplicates repeated assistant records by request ID across the session and its child files. Conflicts, missing evidence, unsupported formats, cross-project trees and oversized records (32 MiB per line) can leave trees ungraded. Check coverage notes and rerun after active writes stop.
- `-Json` includes per-tree counts, model where unambiguous, first observed usage day and elapsed span between usage records (including idle time). Separate board outcomes are recorded evidence only. No task linkage is inferred. Use board insights above for measured retries and rework. These observations alone cannot establish cost savings or a quality improvement.
- The default disposable JSONL cache uses `D:\AI-Workspace\Metrics` when that workspace exists, otherwise local application data under `ai-agent-memory-rules/metrics`. Use `-DataDirectory` outside the project or `-NoSave` for fresh in-memory results. A file per runtime and hashed project holds the latest snapshot, without chat text, raw IDs or project paths. Unchanged trees reuse file sizes and modification times. Changed trees are reread to handle rewrites safely. Keep the cache private and use one writer per project.

### When a nested Codex CLI cannot start its shell

If Codex Desktop reports `app runtime provisioning service is unavailable`, inspect the task and worktree for partial changes before retrying. A matching failed command event invalidates the run even if the CLI exits with code 0.

From a project with a planned task, set `$ToolRoot` to this repository's physical checkout. Substitute the actual task ID and owner.

```powershell
$ToolRoot = 'C:\path\to\ai-agent-memory-rules'
pwsh -NoProfile -File "$ToolRoot/scripts/coordination.ps1" resume -ProjectPath . -Id T-000001 -Json
pwsh -NoProfile -File "$ToolRoot/scripts/orchestrate.ps1" -ProjectPath . -Id T-000001 -Phase implement -Preflight -RequiredTool git -Json
```

Once `ready` is `true` and you have confirmed that no previous worker is still running, launch the phase in a standard-user Windows Terminal window.

```powershell
pwsh -NoProfile -File "$ToolRoot/scripts/orchestrate.ps1" -ProjectPath . -Id T-000001 -Phase implement -Actor codex:lead -Execute -WindowsTerminal
```

Use `-WindowsTerminal` only for Codex phases, including [Codex review of Claude work](skills/agent-coordination/references/commands.md#windows-desktop-shell-access). This requires the Windows Terminal execution alias and the Codex Desktop package CLI on PATH. The launcher preserves the phase sandbox and never retries automatically. It rejects elevated sessions, custom CLI paths, and symlinked entry scripts. For Link installations, use the physical checkout wrapper shown above.

### Unity

- **Gameplay and playtesting.** Codex uses an owned private Managed Player through `AIUnityMCPServer`. Wait for the build before starting the Player. Shared Main Editor Play Mode requires explicit user intent. See [gameplay orchestration](codex/AGENTS.md#unity-gameplay-orchestration).
- **Unity Test Framework.** List EditMode and PlayMode tests separately. Unless the scope is already authorized, ask whether the AI or the user should run the selected tests. Verify the selection and individual results in the [testing guide](skills/game-workflow/references/testing.md).

## Repository skills

Invoke these skills by name from this checkout. They live under `.agents/skills/`. The installer distributes the shared skills under `skills/`.

| Skill | Purpose |
| --- | --- |
| [Git Diff Checks](.agents/skills/git-diff-checks/SKILL.md) | Request `$git-diff-checks` to identify relevant existing tests and commands without executing them. |
| [Archify 3.2](.agents/skills/archify/SKILL.md) | Create standalone HTML diagrams for architecture, data flow, and workflows. |
| [Impeccable 4.10.0](.agents/skills/impeccable/SKILL.md) | Review rendered interfaces for layout, accessibility, and responsive behavior. |

The [Archify handoff-to-QA example](.archify/workflow-handoff-qa-pilot/candidate.json) includes [desktop](.archify/workflow-handoff-qa-pilot/screenshots/1280x800.png) and [mobile](.archify/workflow-handoff-qa-pilot/screenshots-after/390x844.png) captures.

[Repository validation](scripts/validate.ps1) checks the SHA-256 hash of the bundled Windows x64 Impeccable engine.

## Project Memory

Memory is optional and lives only in `<project-root>/.agent-memory/`. At startup both Codex hooks and the Claude instructions select only `MEMORY.md` and `user_and_feedback.md`. Check `project_open_work.md` for development or status and search `project_archive.md` before investigating bugs or changing existing systems. Open only relevant details. See the [Memory procedure](skills/agent-coordination/references/memory.md). From the project directory Codex can request one screened index with `<CodexHome>/hooks/load-project-memory.ps1 -Index OpenWork` or `-Index Archive`. Both return the same bounded hook JSON as startup. Only the coordinator writes Memory. Subagents have read-only access.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\initialize-memory.ps1 -ProjectPath "<path-to-project>"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\validate.ps1 -ProjectPath "<path-to-project>"
```

Preview a migration with `.\scripts\migrate-memory.ps1 -LegacyMemoryPath "<source>" -ProjectPath "<project>" -WhatIf`. Keep only verified information suitable for model access. Follow project policy when deciding what to version.

## Verify the repository

Run the same suite as Windows CI on PowerShell 5.1 and 7. It uses temporary homes, test projects, and simulated CLIs to check installation, manifests, Memory, profiles, and coordination.

```powershell
pwsh -NoProfile -File .\scripts\test.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\test.ps1
```

### Link Mode

Run from the repository root with `TEMP` and `TMP` pointing to writable scratch storage. The regular suite can report `SKIPPED` when symbolic link creation is unavailable. Use `-RequireLink` to make that condition fail the test.

```powershell
pwsh -NoProfile -File .\tests\link-mode.ps1 -RequireLink
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\link-mode.ps1 -RequireLink
```

Both commands use isolated Claude and Codex homes. They verify real links, repeat installation, source updates, rejection of links to the wrong target even with identical contents, and preservation of user files on uninstall. If Windows denies link creation, use an authorized elevated session only for this test. The live installation stays unchanged.

### Offline evaluation

[Offline evaluation](docs/offline-evaluation.md) validates supplied evidence manifests and reports canary outcomes, token usage, and the source of model attribution.

For a [before-and-after comparison](docs/offline-evaluation.md#comparing-two-runs), match the evaluator, fixture, and run IDs. Report changes in coverage separately from changes in outcomes.

## Commits and license

When authorized to commit, Codex includes a `Co-authored-by` trailer for each verified contributing model. See the [commit convention](codex/AGENTS.md#commit-convention).

- Work files and Memory must be separate commits by default.
- Follow the project's commit message convention when one is defined. Otherwise, write a concise, action-oriented subject that describes the change, without a required type prefix.
- Use a subject that describes the update for commits containing only `.agent-memory/**`, for example `Record Unity verification results`.
- Keep unrelated changes in separate commits.
- Commit Memory to the current project repository and branch.
- Push follows the current project's normal authorization and policy. Never auto-push merely because Memory changed.

The repository uses the [MIT License](LICENSE). See the bundled notices for [Archify](.agents/skills/archify/NOTICE) and [Impeccable](.agents/skills/impeccable/NOTICE.md).
