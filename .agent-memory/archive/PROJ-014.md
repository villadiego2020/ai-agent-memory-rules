# PROJ-014 — Simplify Codex and Claude workflows

## Decisions

- Both runtimes handle small, low-risk changes directly. Keep the existing profiles and model tiers for justified delegation. One qualified independent reviewer can also verify behavior.
- Load navigation and feedback at startup. Check open work for development or status and search history for relevant prior decisions. Codex supports screened, bounded reads via `-Index OpenWork` and `-Index Archive`.
- Keep diagnosis, retry limits, QA, Unity consent and ownership safeguards. Report Unity modes only on Unity work and skip routine cleanup prompts.
- The README carries the repository slogan “Single-Agent by default. Multi-Agent by evidence”.

## Evidence

- Independent review passed after clarifying that routing applies when delegating and that direct changes must be low risk.
- Windows PowerShell 5.1 and PowerShell 7 completed the 30-script suite and repository validation. Link tests skipped because Windows denied symbolic link creation.
- Both Copy installations passed installed validation on both hosts. Personal configuration and the Codex overlay were preserved.
- Installed rules shrank from 21,837 to 9,786 bytes for Codex and 13,754 to 6,663 for Claude. The same project snapshot produced 4,873 then 2,075 bytes of startup Memory before this archive update. These measurements describe text size only. Live costs and task success rates were not measured.
