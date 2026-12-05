# User and Project Rules

> Record durable, non-secret project guidance only. This file is versioned with the project and may become model-visible context.

- Maintain both Codex and Claude global agent configurations for personal, cross-project use on this machine.
- Do not copy configuration into or push changes to other project repositories without an explicit request.
- Prefer direct execution for small, low-risk work; delegate and test in proportion to actual risk.
- Keep shared game-development guidance on demand; improve UX fidelity, proportionate architecture, networking analysis, and understandable test evidence.
- Generalize lessons from external repositories without importing private project code, history, or Memory.
- Route Codex raster image generation to GPT-6.2 Astra/medium, ordinary code implementation to GPT-6.2 Sol/medium, and screen-driven Computer Use to GPT-6.1 Terra/medium; `skills/agent-coordination/model-policy.json` is authoritative for all tiers; classify mixed work by its active step while preserving stricter risk/review tiers.
- Keep machine-specific Codex rules in `<CodexHome>/AGENTS.local.md`; never hand-edit the installed `AGENTS.md`, which Copy install composes from the shared source plus that overlay.
- Confirm bug causes with reproduction/incident and causal evidence before production fixes; after contradictory evidence or repeated failed validation, investigate again rather than stacking patches.
- Establish requirements/non-goals and acceptance-mapped ownership/interfaces/state/failure/compatibility design before substantive implementation; prefer maintainable boundaries over speculative abstractions.
