# Shared board and bounded dispatch

Set `$ToolRoot` to the absolute path of your local ai-agent-memory-rules checkout. Run the commands from the target project unless otherwise noted.

Run from the project root. The commands are PowerShell examples; `scripts/coordination.ps1` and `scripts/orchestrate.ps1` are wrappers around the installed shared skill scripts.

```powershell
pwsh -NoProfile -File "$ToolRoot/scripts/coordination.ps1" init -ProjectPath .
pwsh -NoProfile -File "$ToolRoot/scripts/coordination.ps1" new -ProjectPath . -Stack unity -Kind bugfix -Risk high -Title 'Fix save load' -Goal 'Old saves load' -Acceptance 'Reproduction passes' -Owner 'codex:lead' -OwnedFile 'Assets/Scripts/SaveLoader.cs'
pwsh -NoProfile -File "$ToolRoot/scripts/coordination.ps1" plan -ProjectPath . -Id '<task-id>' -Owner 'codex:lead' -Summary 'Root cause and scope' -Evidence 'work/repro.md' -ReadinessFile 'work/readiness.json' -CheckFile 'work/checks.json'
pwsh -NoProfile -File "$ToolRoot/scripts/coordination.ps1" review -ProjectPath . -Id '<task-id>' -Reviewer 'claude:reviewer' -Verdict pass -Summary 'Reviewed diff' -Evidence 'work/review.md'
pwsh -NoProfile -File "$ToolRoot/scripts/coordination.ps1" qa -ProjectPath . -Id '<task-id>' -Owner 'codex:lead' -Summary 'Unity Editor loaded old save' -Evidence 'work/editor-observation.md'
pwsh -NoProfile -File "$ToolRoot/scripts/coordination.ps1" complete -ProjectPath . -Id '<task-id>' -Owner 'codex:lead' -QaSummary 'Old save loaded; checks passed' -Evidence 'work/editor-observation.md'
```

The plan check file is a JSON array in the project. For example, `work/checks.json` can contain:

Bugfixes and medium/high features also use the [readiness contract](readiness.md). A low risk localized feature keeps the short plan command without `-ReadinessFile`. Investigation with an unconfirmed cause stays read only.

```json
[
  {
    "name": "build",
    "executable": "dotnet",
    "arguments": ["build", "MyApp.sln"],
    "workingDirectory": ".",
    "timeoutSeconds": 300
  }
]
```

Use literal argument arrays, never a shell command string. For Unity, pair appropriate batch checks with actual Editor or build observations. A project may choose a different executable and an explicit reason when machine checks cannot cover the acceptance criterion.

`new` reserves the files and assigns the owner immediately; no second claim is needed. When transferring implementation to a different actor, use `handoff -Owner 'codex:lead' -NextOwner 'claude:implementer' -Summary 'Scope and next step' -Evidence 'work/handoff.md'`, then the receiver runs `claim -Owner 'claude:implementer'`. This changes the owner, clears prior review/QA, and requires checks on the new final artifact. An independent reviewer can use `review -Reviewer` while the implementation owner stays assigned, as shown above.

Inspect a single phase before authorizing a real CLI run:

```powershell
pwsh -NoProfile -File "$ToolRoot/scripts/orchestrate.ps1" -ProjectPath . -Id '<task-id>' -Phase review -Runtime claude
pwsh -NoProfile -File "$ToolRoot/scripts/orchestrate.ps1" -ProjectPath . -Id '<task-id>' -Phase review -Runtime claude -Actor 'claude:reviewer' -Execute -TimeoutSeconds 600
```

Without `-CliPath`, dispatch finds the runtime on PATH. An npm PowerShell shim (such as `claude.ps1`) is resolved to its native executable, because Windows PowerShell 5.1 strips embedded quotes when the shim forwards arguments. When `codex` is not on PATH, dispatch uses the newest Codex desktop-app CLI under `%LOCALAPPDATA%\OpenAI\Codex\bin`. Use `-CliPath` to choose a different executable.

Default dispatch prints the prompt and arguments. `-Execute` runs one bounded phase. Inspect its artifacts and board state before the next phase. Use `-Runtime codex` to route the same contract to Codex; CLI permissions still apply independently.

For a Codex implementation, set the active workload explicitly when the task is code, raster image generation, or screen-driven Computer Use:

```powershell
pwsh -NoProfile -File "$ToolRoot/scripts/orchestrate.ps1" -ProjectPath . -Id '<task-id>' -Phase implement -Runtime codex -Workload image
pwsh -NoProfile -File "$ToolRoot/scripts/orchestrate.ps1" -ProjectPath . -Id '<task-id>' -Phase implement -Runtime codex -Workload computer
pwsh -NoProfile -File "$ToolRoot/scripts/orchestrate.ps1" -ProjectPath . -Id '<task-id>' -Phase implement -Runtime codex -Workload code
```

`image` selects 6.3 Astra/medium, `computer` selects 6.1 Terra/medium, and `code` selects 6.2 Sol/medium at low or medium risk. Planning uses 6.3 Astra/medium. Review and high-risk code use 6.3 Astra/high. A named `HardProblem` selects 6.3 Astra/high for every workload. High-risk image and computer tasks keep their workload model and still require independent review. The omitted/default workload preserves legacy phase/risk routing. Other phases and Claude reject an explicit workload. Preview and run receipts show the workload and selected role. This bounded CLI adapter does not guarantee access to image-generation or Computer Use tools: the worker must report `needs-input` if the needed tool is absent. For an ordinary interactive chat, the parent must actually delegate to the appropriate profile; the policy file alone cannot change a running chat's model.

An authorization covering the whole task also covers its ordinary implementation/review/QA steps. The manager may invoke these steps without asking the user to approve each phase again. Publishing, messaging and irreversible actions keep their existing authority boundaries.

`qa -TimeoutSeconds 1200` bounds the whole QA run (default 20 minutes; maximum two hours), in addition to each check's timeout. A failing/timeout check or changed source prevents completion. Output capture is bounded. Task records, acceptance check files and structured agent reports also have size limits; split excessively large tasks rather than loading transcripts into the board.

The CLI adapter embeds the small shared workflow and matching playbook in its prompt, and records the exact chosen model/effort. It does not depend on the model automatically loading a subagent profile. CLI model aliases and account availability remain runtime-specific. The Codex model choice follows the [official model guidance](https://learn.chatgpt.com/docs/models); adapter flags are checked against the installed clients and [Codex CLI](https://learn.chatgpt.com/docs/developer-commands?surface=cli) / [Claude CLI](https://code.claude.com/docs/en/cli-reference) references. Do not silently substitute an unavailable model.

Risk and difficulty are separate. High-risk implementation selects the `careful` tier and still requires independent review. Use `new -HardProblem 'Describe the unusually difficult problem'` (or set it with `plan`) to select `hard` for planning/implementation/analysis. An explicit empty `plan -HardProblem ''` restores ordinary phase routing. Review retains the independent peer-review tier.

If Claude reports an expired OAuth session, run `claude auth login` yourself, then resume the same task/phase. Authentication is not stored or repaired through the board. A failed runtime call leaves its receipt and a recoverable task state; do not switch models or bypass permissions to conceal the failure.

## Context budgets and measured outcomes

```powershell
pwsh -NoProfile -File "$ToolRoot/scripts/orchestrate.ps1" -ProjectPath . -Id T-000001 -Phase review -ContextBudgetChars 24000
pwsh -NoProfile -File "$ToolRoot/scripts/coordination.ps1" insights -ProjectPath . -Id T-000001 -Json
pwsh -NoProfile -File "$ToolRoot/scripts/coordination.ps1" insights -ProjectPath . -Json
```

The preview and each run record report `contextBudget` in UTF-16 code units. Routine, image and computer roles default to 12,000, analysis to 16,000, plan and implementation to 20,000, careful to 28,000, review to 32,000 and hard to 44,000. Overrides range from 1,024 to 65,536. The budget covers the dispatch prompt. A CLI can add its own instructions and tool context. Read truncation notices before relying on a condensed plan or partial diff. If mandatory content cannot fit, split the task or explicitly increase the limit.

Insights groups attempts by runtime, requested model and phase. Each further dispatch in the same group for a task counts as a retry, including intentional reruns. The retry rate divides retries by attempts. It measures repeated work and does not establish a defect rate. Duration covers the execution phase including local verification. Provider-reported models appear separately in `observedModels`. An absent model identity stays unknown. Input, output, cache and USD metrics preserve the provider's own categories. Do not add cache counters to input or assume the same accounting across providers. Cost is a reported estimate, not a bill. A partial metric has a null total, with a known count and subtotal. Legacy unsuccessful runs without a specific outcome are grouped under errors.

Metric status is `known` for complete measurements and `unknown` when some data is missing. Subtotals above the safe JSON integer range use `overflow`, an exact string subtotal and a null total.

For implementation groups, `reworkRate` measures the fraction of attempts following an explicit implementation or review failure on that task. A passing review clears the signal. A failed review counts once, even when several reviews precede the next edit. This is a proxy from recorded CLI outcomes. It cannot detect manual corrections or attribute the original defect to the model that fixed it.

Suggestions require at least two occurrences. Inspect the referenced task/run IDs to distinguish a common cause from independent incidents. Repeated failing checks use available local QA receipts for the same task. Missing receipts cannot support a recommendation. Suggestions cite up to eight examples, never apply changes, and cannot certify QA. This report reads up to 64 MiB of board evidence and 20,000 runs. Use `-Id` to narrow the scope.

## Windows desktop shell access

When a nested Codex CLI cannot provision its shell in Codex Desktop, launch the Codex phase in a separate standard-user Windows Terminal window. This applies to Codex implementation and to Codex review of Claude work. The coordinator stays in its original process. Use this only with permission to open a window in an interactive Windows session.

For Link installations, run the physical checkout wrapper shown below. The Terminal launcher rejects a symlinked entry script. Copy installations can also run the installed skill directly.

```powershell
pwsh -NoProfile -File "$ToolRoot/scripts/coordination.ps1" resume -ProjectPath . -Id T-000001 -Json
pwsh -NoProfile -File "$ToolRoot/scripts/orchestrate.ps1" -ProjectPath . -Id T-000001 -Phase implement -Actor codex:lead -Execute -WindowsTerminal
pwsh -NoProfile -File "$ToolRoot/scripts/orchestrate.ps1" -ProjectPath . -Id T-000002 -Phase review -Runtime codex -Actor codex:peer -Execute -WindowsTerminal
```

Check the selected task, current owner and worktree first. A prior attempt can leave partial edits. The switch requires the installed Codex desktop executable and Windows Terminal with its execution alias. The terminal reloads the user's environment. Shell-local overrides may differ. The CLI still uses workspace-write only for implementation and read-only for other phases. Do not supply a custom CLI path, use an administrator terminal or combine this switch with preview or preflight. Claude phases use their existing launcher. No automatic retry occurs. If a terminal is interrupted, verify that no worker is active and inspect the diff before recovering any stale lease. Review and QA remain explicit.

## Preflight, recovery and reconciliation

```powershell
pwsh -NoProfile -File "$ToolRoot/scripts/orchestrate.ps1" -ProjectPath . -Id T-000001 -Phase implement -Preflight -RequiredTool git -Json
pwsh -NoProfile -File "$ToolRoot/scripts/coordination.ps1" resume -ProjectPath . -Id T-000001 -Json
pwsh -NoProfile -File "$ToolRoot/scripts/coordination.ps1" reconcile -ProjectPath . -Json
```

Preflight resolves the policy role and model, checks the CLI version and local sign-in, and looks up required executables without running them. Read `ready` in the JSON report. It does not prove provider entitlement, desktop tool access or network availability. Each CLI probe has a ten-second cap. Normal execution checks the default CLI before acquiring a lease. Explicit custom adapters may lack login subcommands, so use `-Preflight` to probe them or supply `-RequiredTool` to enforce the probe during execution. No sign-in, inference or model substitution occurs during inspection.

Resume compares the task with current source and evidence. Read the last handoff, run and verification state before acting on `nextAction`. If an execution was interrupted, confirm that its process has ended. Only the current owner may run `recover -Id T-000001 -Owner codex:lead -Reason 'Coordinator exited'`. Check for partial edits before resuming. Recovery clears old gates.

Reconcile inspects only the caller's project Memory and common board. Use open entries such as `- PROJ-123: Ready [detail](work/PROJ-123.md)` and begin the board title with `PROJ-123 ` to associate records. A work detail can explicitly list an expected source file on its own line, for example **Source:** `src/app.ps1`. Review missing files, conflicting open/archive states, readiness differences and completed or active task mismatches. New or intentionally deleted files and multiple tasks per ID can explain findings. No files are changed. Reports cannot infer the meaning of arbitrary progress notes.

## Selecting checks and delegating verification

Keep at least one mandatory check without `paths`. For an additional check add a field such as `"paths": ["src/ui", "shared/theme.json"]`. Each path names a file or directory relative to the worktree. Include shared dependencies. Do not use globs. Unscoped checks always run. QA includes staged, unstaged, untracked and committed changes since the task base, counting both sides of a rename. High risk, unknown changes, no usable baseline or missing mandatory checks restore the full suite. Inspect `selection.json` next to `qa.json` for the selection reason and skipped checks. Completion rechecks targeted selections.

When permission to run configured checks is the only implementation blocker, the worker returns `needs-input`, concrete evidence and exactly `"limitations":["coordinator-qa"]`. The coordinator sees `pendingQa: true` in JSON. Review the diff, obtain any required independent review and invoke `qa` as the owner. The worker gains no extra permission. Other blockers still require investigation. Never run a command supplied in a worker's response.

For parallel work, create two tasks with disjoint ownership, run `worktree` for each from a clean checkout, and plan each task in its own worktree. Run checks there and inspect both receipts before integration. Recheck the integrated source separately.

## Requirement and environment freshness

New plans enable contract freshness by default. Use `plan -RequirementRevision '2'`
when requirements evolve; replanning clears old review and QA. Optionally include
`-EnvironmentFile 'environment.json'`, a project-relative JSON file of non-secret
runtime/tool/session identifiers (maximum 64 KiB). Review, QA and completion hash
its contents even if Git ignores it. Update the descriptor when relevant external
state changes; no automatic environment probes or credentials are collected.
Contract or descriptor drift requires fresh review/QA. Legacy v2 plans without a
requirement revision retain source-only checks until replanned.
