# PROJ-015 — Phase 1 on-demand session metrics

## Decisions

- Run `skills/agent-coordination/scripts/session-metrics.ps1` from the project root. Both installed copies use the same Python standard-library reader. No model calls, new hooks, scheduler or rule changes.
- Cache only sanitized usage summaries outside the project. Reuse unchanged session trees. Use `-NoSave` for a fresh read without a cache and `-Json` for individual observations.
- Codex checks cumulative counts against per-call increments and follows spawned threads into project subdirectories. Exclude auxiliary threads and flag incomplete trees. Claude deduplicates assistant records by request ID.
- Report board QA and review separately. A session can span multiple tasks. Missing logs and ungraded trees limit coverage. These metrics alone cannot establish cost savings or quality changes.

## Verification

- Live Codex totals matched the last counters of four threads. Claude usage matched an independent count by message ID. No transcripts or live usage snapshots are included in the repository.
- Independent review passed after correcting child directory handling and rejecting ambiguous ancestry. Tests cover privacy, duplicate records, cache reuse, counter gaps and cross-project boundaries.
- Repository validation and the session metrics, shared skill install, dispatch insights and offline comparison scripts passed on Windows PowerShell 5.1 and PowerShell 7. Link tests skipped because symbolic links were unavailable.
- Both Copy installations passed validation on both hosts. The installed commands reused the same cache. Global rules, hooks, runtime settings and skill entry points retained their original hashes.
