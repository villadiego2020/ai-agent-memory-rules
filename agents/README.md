# Paired agent profiles

The 13 shared roles are provided as Claude Code Markdown here and Codex TOML in `codex/agents/`. Codex also has workload-specific `image-creator` and `computer-operator` profiles. Their model/effort settings follow the shared `skills/agent-coordination/model-policy.json`: Claude uses sonnet/medium for creative stages, haiku/medium for triage, sonnet/high for implementation and UX/UI analysis, sonnet/xhigh for review, claude-opus-5-6/high for backend/game architecture and network, and fable/high for planning and named hard problems. Codex uses 6.3 Astra/medium for raster image generation, 6.1 Terra/medium for Computer Use, Luna/low for 3D creative stages and triage, 6.2 Sol/medium for ordinary code implementation and analysis, 6.3 Astra/high for high-risk implementation, review, network and named hard problems, and 6.3 Astra/medium for planning and architecture. A model or effort pinned in a Codex profile takes precedence over explicit spawn values and global defaults; change the policy and profile together. Claude's supported per-task model override remains available.

| Role | Responsibility |
| --- | --- |
| web-expert | Web implementation |
| unity-expert | Unity/C# implementation |
| image-creator (Codex) | Raster image generation and editing |
| computer-operator (Codex) | Screen-driven application and browser workflows |
| backend-architect | Read-only backend/data/auth design |
| game-architect | Read-only game ownership, state, scenes and saves |
| network-expert | Read-only version-aware networking contracts |
| uxui-expert | Read-only UI specification and rendered acceptance |
| system-planner | Read-only cross-system planning |
| system-tester | Risk-based verification; assigned test files only |
| project-manager | Read-only project Memory/backlog evidence |
| 3d-sculptor | Organic sculpt stage |
| 3d-modeller | Mesh, topology, UV and LOD stage |
| 3d-rigger | Skeleton, controls and skinning stage |
| 3d-animator | Animation and export stage |

Keep localized reversible low-risk work direct, regardless of the default model tier. The receiving session owns the work. Choose a profile only when delegation adds value. Use one lead and independent testing for meaningful risk. One independent reviewer can also verify behavior. Planning specialists and advisors are conditional. Every delegation carries scoped ownership, facts, acceptance criteria and focused checks. All agents preserve unrelated changes and treat project-local Memory as read-only. Advisors may not use shell access to bypass their read-only role.

The on-demand [game-workflow skill](../skills/game-workflow/SKILL.md) covers Unity runtime, architecture, UX/UI, networking and testing. For a gameplay or playtest request in Codex, follow the [owned Managed Player workflow](../codex/AGENTS.md#unity-gameplay-orchestration). For automated Unity tests, use the [focused EditMode and PlayMode handoff](../skills/game-workflow/references/testing.md) and the authorized Unity Test Runner target.

The shared `agent-coordination` skill is loaded for substantive tracked work or explicit Claude/Codex coordination. It supplies proportionate playbooks, the board/handoff contract, bounded dispatch examples and `model-policy.json`; profile model and effort values follow that policy. The ordinary direct path stays available for small reversible edits. A reviewer uses the board and current artifact, records independent findings, and the owner runs configured QA before completion.

See the root [README](../README.md) for installation. The [model policy](../skills/agent-coordination/model-policy.json) defines the workload and risk tiers. Check child tool access before assigning image generation or Computer Use. If the required tool is available only in the parent, report the limitation and the model used. Sequential creative stages retain user approval between stages.
