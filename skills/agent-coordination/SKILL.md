---
name: agent-coordination
description: Choose a proportionate work playbook and coordinate tracked tasks, ownership, handoffs and QA between Claude and Codex.
---

# Agent coordination

Load this skill for substantive tracked work, explicit Claude/Codex coordination, or a request to run the shared board. Keep small, low-risk, reversible changes direct. The user's instructions and project rules take precedence.

This adapts the observe, playbook, evidence and context economy principles of [pstack Poteto Mode](https://github.com/cursor/plugins/blob/main/pstack/skills/poteto-mode/SKILL.md) to Claude and Codex. It does not import Cursor agents, hooks or model routing.

## Decision and work contract

1. Observe the actual repository, relevant rules, current task, and prior evidence before asking for context. Distinguish facts from inference.
2. Choose one playbook from `references/playbooks.md`. Define the result, acceptance criteria, risk, owned files, and the smallest verifiable unit. Use the existing direct path for low-risk work. Before tracked bugfix implementation, collect reproduction/incident and confirming causal evidence; before medium/high feature implementation, establish requirements and a proportionate design mapped to acceptance checks. Read [readiness contracts](references/readiness.md) for the required plan input and retry recovery; read-only investigation remains available before confirmation.
3. For tracked coordination, use the shared `.agent-coordination/` board in the primary Git checkout, resolved from any linked worktree. The caller's project directory is used when it is not a Git checkout. Claim file ownership before editing. Worktrees isolate parallel source edits; one task owner integrates. Respect user-owned worktrees and changes.
4. Route one bounded phase at a time. Use `model-policy.json` for model/effort defaults. When delegating Codex execution, route raster generation through `image-creator`, screen-driven Computer Use through `computer-operator`, and code through the stack implementation lead. Classify mixed requests by the active step: an image-generation tool call is image work, UI control is Computer Use even when it produces an image, and code that renders an image is code work. Planning, named hard problems, independent review, and high-risk verification retain their existing tiers. Runtime-specific profiles retain their documented override precedence. No unconditional parallel fanout.
5. Handoff with concrete artifact paths, decisions, rejected hypotheses, remaining question, and checks. Independent reviewer checks the actual diff and evidence.
6. Run configured QA against the final artifact, record outcomes, then complete only when the gate passes. If evidence contradicts the diagnosis, scope expands, or validation fails twice consecutively, stop patching and investigate. Replan with fresh diagnostic evidence rather than repeating the old plan. CLI/auth/infrastructure failures are not failed validation rounds. A build alone does not prove behavior or visual correctness; structural readiness checks do not establish semantic truth.

## When coordination adds value

For a shell-dependent Codex CLI phase launched from Codex Desktop on Windows, use the [Windows Terminal procedure](references/commands.md#windows-desktop-shell-access) when a separate standard-user window is allowed. Keep the phase sandbox and existing owner. If a direct launch reports unavailable app runtime provisioning, inspect partial work and the lease before any explicit retry. Never assume that CLI exit 0 proves a shell command ran.

Preview the phase budget before sending a large brief. Inspect omission notices and narrow the task or increase the budget if critical evidence would be missing. After a substantial task or repeated failures, run `coordination.ps1 insights -Id <task> -Json`. Review recurring signals against the referenced receipts before proposing a specific change to the user. Never let a suggestion change rules, routing or Memory automatically.

Before large dispatches, use `orchestrate -Preflight` with required tool names. Verify tool access in the actual runtime when it matters. For interrupted work use `coordination resume -Id ... -Json` and inspect current source before continuing. Run `coordination reconcile` for suspected Memory drift. These reports neither claim a task nor approve a gate.

Keep core checks unscoped. Use optional `paths` only for supplemental checks whose dependencies are understood. If implementation returns `pendingQa`, the coordinator must inspect the evidence, arrange required independent review and run the planned QA. A successful dispatch alone never closes a task. See [commands](references/commands.md) for the exact steps.

The receiving session coordinates by default, including user communication, authorized Memory updates and final QA. Either runtime can implement or plan. Stay direct for small, low-risk, reversible work. A model or effort mismatch alone never triggers delegation. Prefer deterministic validation and reconciliation before requesting a project-manager interpretation.

Use another runtime for an explicit handoff, a needed tool or justified independent perspective. For a coordinated implementation, one qualified independent reviewer can also inspect test coverage and verify results. Add a specialist only for uncovered risk. The CLI review phase defaults to the other runtime. Never use an implementer as independent reviewer. Run configured QA even after a passing review.

Read only the relevant procedure for [Memory updates](references/memory.md) or [optional cleanup](references/cleanup.md).

Create the task with an owner from the runtime that should implement it (`codex:<session>` or `claude:<session>`), because dispatch uses the owner's runtime unless the phase is review. Separate sessions of either runtime pick up work from the board: read the task and latest handoff, claim before editing, and honor owned files. When blocked, preserve evidence and rejected hypotheses. Investigate failed validation before resuming. Transfer ownership only if needed. The other runtime may help with read-only analysis at any time; only the claimed owner edits owned files.

When starting a session or delegating, choose by need: economical triage, standard implementation, advanced planning or critical review and high-risk work. Resolve the exact runtime role and effort from model-policy.json. Keep specialized image and Computer Use routing and stricter tiers. Confirm tool access before handing off image or Computer Use work. A skill cannot change the current session's model. If the child lacks the required tool, disclose the mismatch and keep that tool step in the capable parent rather than claiming successful model routing. CLI dispatch accepts an explicit implementation workload; it does not infer arbitrary natural-language requests or guarantee desktop-only tool access.

When a newly installed profile is missing from the active session's agent registry, a normal unpinned worker may receive the policy's explicit model/effort plus scoped profile instructions if the runtime supports overrides. A differently pinned profile is not a substitute. Report unsupported settings or missing tools explicitly.

See `references/principles.md` for the decision rules, `references/commands.md` for PowerShell examples and `references/playbooks.md` for task-specific procedures. The board records coordination state; `.agent-memory` remains a project facts index, written by the orchestrator under project policy.

The file lock coordinates local filesystem writers. Identity fields communicate responsibility, not authentication. Never put secrets or sensitive content in prompts or board records. External messages, deploys, merges, commits, and destructive changes still require their own authority.
