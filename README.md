# AI Agent Memory Rules

ชุดกติกา โปรไฟล์เอเจนต์ และสกิลสำหรับ Codex และ Claude Code บน Windows ติดตั้งใน configuration ของผู้ใช้ครั้งเดียว แล้วใช้ข้ามโปรเจกต์ได้ แต่ละโปรเจกต์เลือกใช้ Memory และบอร์ดส่งต่องานได้ตามความจำเป็น

| สิ่งที่มีใน repo | ใช้เมื่อ |
| --- | --- |
| กติกาและโปรไฟล์เอเจนต์ | เลือกผู้ลงมือและวิธีตรวจตามความเสี่ยง มี 13 บทบาทร่วม และอีก 2 บทบาทเฉพาะ Codex สำหรับภาพ raster และ Computer Use [ดูบทบาทและค่าโมเดล](agents/README.md) |
| `agent-coordination` | วางแผน ส่งต่องาน และเก็บหลักฐาน review กับ QA ระหว่าง Claude และ Codex [ดู workflow](coordination/README.md) |
| `game-workflow` | ทำงาน Unity ด้าน gameplay, architecture, UI, networking และ verification [ดูสกิลและคู่มือย่อย](skills/game-workflow/SKILL.md) |
| Project Memory | เก็บข้อเท็จจริงและสถานะงานของแต่ละโปรเจกต์ [ดูวิธีเริ่มใช้](#project-memory) |
| สกิลใน checkout | เลือกวิธีตรวจจาก Git diff สร้างไดอะแกรม หรือรีวิว UI [ดูสกิลใน repository](#repository-skills) |

## ติดตั้งบน Windows

รันจาก root ของ repo ด้วย Windows PowerShell 5.1 หรือ PowerShell 7 ตัวอย่างนี้ใช้ `powershell.exe` และแทนด้วย `pwsh` ได้ เลือก `-Platform Codex` หรือ `-Platform Claude` หากใช้เพียง runtime เดียว

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\validate.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1 -Platform Both -Mode Copy -WhatIf
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1 -Platform Both -Mode Copy
```

| ไฟล์ที่ติดตั้ง | Codex | Claude Code |
| --- | --- | --- |
| กติกา | `<CodexHome>/AGENTS.md` จาก [codex/AGENTS.md](codex/AGENTS.md) | `<ClaudeHome>/CLAUDE.md` จาก [RULES.md](RULES.md) |
| โปรไฟล์ | `<CodexHome>/agents/*.toml` | `<ClaudeHome>/agents/*.md` |
| สกิลร่วม | `<userprofile>/.agents/skills/{game-workflow,agent-coordination}/` | `<ClaudeHome>/skills/{game-workflow,agent-coordination}/` |
| โหลด Memory | hooks `SessionStart` และ `SubagentStart` | อ่านตามกติกาใน `CLAUDE.md` |

ใช้ `-CodexHome` หรือ `-ClaudeHome` เพื่อระบุ configuration root เอง ค่าเริ่มต้นอ่าน `CODEX_HOME` หรือ `CLAUDE_CONFIG_DIR` หากตั้งไว้ และใช้ directory มาตรฐานใต้ user profile ในกรณีอื่น สำหรับ Codex ให้ใช้ `-CodexSkillsHome` หากต้องการเปลี่ยนตำแหน่งสกิล แล้วใช้ค่าเดียวกันตอน validate หรือ uninstall

โหมด `Copy` เก็บสำเนาไว้ใน configuration หากต้องการอัปเดต ให้ตรวจ diff แล้วรันคำสั่งติดตั้งด้วย `-Force` โหมด `Link` ชี้มาที่ source และอาจต้องเปิด Windows Developer Mode เมื่อไฟล์ปลายทางขัดแย้ง installer จะหยุดก่อนแทนที่ ส่วน `-Force` จะสำรองไฟล์พร้อม manifest ไว้ใต้ `<configuration home>/.ai-agent-memory-rules/backups/` ตัวติดตั้งรวม Codex hooks และเก็บ custom profiles, hooks และ skill files ที่อยู่นอกขอบเขตของแพ็กเกจไว้

กติกา Codex เฉพาะเครื่อง เช่น path ของเครื่องหรือ workflow ของโปรเจกต์ส่วนตัว ให้เขียนใน `<CodexHome>/AGENTS.local.md` แทนการแก้ `AGENTS.md` ที่ติดตั้งไว้ โหมด `Copy` จะต่อไฟล์นี้ท้ายกติการ่วมพร้อมหมายเหตุกำกับ และ manifest บันทึก hash ของผลรวม เมื่อแก้ไฟล์ overlay ให้รันติดตั้งใหม่ด้วย `-Force` ไฟล์ overlay เป็นของผู้ใช้ จึงไม่ถูกลบตอนถอนการติดตั้ง โหมด `Link` จะหยุดเมื่อพบไฟล์นี้ ส่วน Claude ใช้ `<ClaudeHome>/rules/*.md` ได้โดยตรง

หลังติดตั้ง ให้เปิด session ใหม่เพื่อโหลดกติกาและโปรไฟล์ล่าสุด ตรวจ Codex hooks ผ่าน `/hooks` หาก runtime ขอให้ยืนยันความเชื่อถือ

ถ้าโปรเจกต์กำหนด scratch root ไว้ กติกา Codex ให้เก็บงานชั่วคราวและหลักฐานตรวจในโฟลเดอร์ย่อยของงานนั้น ส่วนผล build จาก Unity MCP Managed Player ใช้ storage root ของระบบ Managed Player [ดูนโยบายพื้นที่ชั่วคราว](codex/AGENTS.md#local-scratch-storage)

### ตรวจและถอนการติดตั้ง

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\validate.ps1 -Installed -Platform Codex
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\validate.ps1 -Installed -Platform Claude
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\uninstall.ps1 -Platform Both -WhatIf
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\uninstall.ps1 -Platform Both
```

คำสั่งถอนจัดการเฉพาะไฟล์ที่ installer เป็นเจ้าของตาม manifest และ allowlist หากไฟล์ถูกแก้หลังติดตั้ง คำสั่งจะหยุด ใช้ `-Force` เมื่อต้องการสำรองแล้วถอน Project Memory และไฟล์ที่เพิ่มเองในโฟลเดอร์สกิลยังเก็บอยู่

## เลือก workflow ตามงาน

- งานอ่าน วิเคราะห์ หรือแก้เฉพาะจุดที่ย้อนกลับได้ ให้เอเจนต์หลักทำตรงและตรวจเฉพาะส่วนที่เปลี่ยน
- งานเสี่ยงต่อพฤติกรรม เช่น save compatibility, network, security หรือ UI สำคัญ ใช้ lead ตาม stack และผู้ตรวจอิสระ งานใหญ่ข้ามระบบให้ planner ระบุ dependency และ ownership ก่อนเริ่ม
- งานบั๊กเริ่มจากอาการที่คาดหวัง อาการจริง และหลักฐานยืนยันสาเหตุ งาน feature ความเสี่ยงกลางหรือสูงระบุ requirements, non-goals และวิธีตรวจแต่ละเงื่อนไขรับงาน [ดู readiness contract](skills/agent-coordination/references/readiness.md)
- งาน 3D ที่ส่งต่อกันเป็นลำดับ ให้ผู้ใช้ตรวจผลงานแต่ละขั้นก่อนเริ่มขั้นถัดไป

นโยบายโมเดลเลือกตามขั้นตอนที่กำลังทำ เช่น Codex ใช้ GPT-6.2 Sol/medium สำหรับเขียนโค้ดทั่วไป, GPT-6.3 Astra/high สำหรับ Review, Network และงานเสี่ยงสูง, GPT-6.3 Astra/medium สำหรับสร้างภาพ raster และ GPT-6.1 Terra/medium สำหรับ Computer Use ค่าในโปรไฟล์ Codex มีลำดับเหนือค่า spawn และ global defaults การ dispatch ผ่าน CLI เลือก workload ด้วย `-Workload` และความสามารถของเครื่องมือขึ้นกับ runtime ที่เรียก [ดู model policy](skills/agent-coordination/model-policy.json)

### ส่งต่องานระหว่าง Claude และ Codex

บอร์ด `.agent-coordination/` อยู่ใน Git checkout หลักและใช้ร่วมกันได้จาก linked worktrees บันทึกขอบเขตไฟล์และ checks ในแผน ส่งต่องานด้วยหลักฐาน แล้วให้ผู้ตรวจอิสระตรวจ source ก่อนรัน QA และปิดงาน Review และ QA ผูกกับ source snapshot, แผนงาน และ environment descriptor ที่ระบุไว้ หาก validation ล้มเหลวสองรอบติดในงานที่เข้า gate ให้กลับไปหาหลักฐานใหม่และปรับแผน [ดูวิธีใช้บอร์ด](coordination/README.md)

`orchestrate.ps1` แสดง prompt ให้ตรวจเป็นค่าเริ่มต้น ส่วน `-Execute` เรียก CLI ทีละ phase ภายใต้ timeout และสิทธิ์ของ runtime การอนุมัติ ปิดงาน หรือเผยแพร่เป็นการดำเนินการแยกตามสิทธิ์ที่ได้รับ [ดูตัวอย่างคำสั่ง](skills/agent-coordination/references/commands.md)

### งาน Unity

- **Gameplay และ playtest ใน Codex** ใช้ owned Managed Player ผ่าน `AIUnityMCPServer` โดยเลือก session ส่วนตัว รอ build แล้วจึงเปิด Player ส่วน Shared Main Editor Play Mode ต้องได้เจตนาจากผู้ใช้อย่างชัดเจน [ดูกติกา Codex](codex/AGENTS.md#unity-gameplay-orchestration)
- **Unity Test Framework** ระบุ EditMode และ PlayMode พร้อมชื่อ test หรือ suite ที่เกี่ยวข้อง ให้ผู้ใช้เลือกว่าจะให้ AI รันหรือรันเองใน Test Runner เมื่อยังไม่มีสิทธิ์ที่ครอบคลุม ตรวจว่ารายการที่เลือกตรงกับแผนก่อนรัน และตรวจผลราย test เมื่อจบ [ดูคู่มือทดสอบ Unity](skills/game-workflow/references/testing.md)

## Repository skills

เรียกสกิลเหล่านี้จาก checkout นี้โดยระบุชื่อสกิลกับเอเจนต์ สกิลอยู่ใน `.agents/skills/` ส่วน installer ด้านบนติดตั้งสกิลร่วมจาก `skills/`

| สกิล | ใช้ทำอะไร |
| --- | --- |
| [Git Diff Checks](.agents/skills/git-diff-checks/SKILL.md) | อ่าน diff แล้วหาเทสต์และคำสั่งตรวจที่มีอยู่จริง พร้อมบอกว่าควรตรวจอะไรและเพราะอะไร ใช้ `$git-diff-checks` เพื่อขอสรุปโดยไม่รันเทสต์ |
| [Archify 3.2](.agents/skills/archify/SKILL.md) | สร้างไดอะแกรมและ explainer แบบ standalone HTML เช่น architecture, data flow หรือ workflow |
| [Impeccable 4.10.0](.agents/skills/impeccable/SKILL.md) | วิจารณ์และปรับ UI รวมถึงตรวจผลที่ render จริงด้าน layout, accessibility และ responsive behavior |

[ตัวอย่าง handoff-to-QA](.archify/workflow-handoff-qa-pilot/candidate.json) เป็น candidate ของ Archify และมีหลักฐานตรวจหน้า [เดสก์ท็อป](.archify/workflow-handoff-qa-pilot/screenshots/1280x800.png) กับ [มือถือ](.archify/workflow-handoff-qa-pilot/screenshots-after/390x844.png) ใน repo

ชุดตรวจ repository ตรวจ SHA-256 ของ Impeccable engine สำหรับ Windows x64 ที่รวมมากับ checkout [ดูตัวตรวจ](scripts/validate.ps1)

## Project Memory

Memory เป็นทางเลือกและอยู่ใน `<project-root>/.agent-memory/` เท่านั้น เอเจนต์อ่าน `MEMORY.md`, `user_and_feedback.md`, `project_open_work.md` และ `project_archive.md` ตามลำดับ แล้วเปิดรายละเอียดใน `work/`, `archive/` หรือ `analysis/` ตามงาน เอเจนต์หลักดูแลการเขียน ส่วน subagents อ่านได้อย่างเดียว

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\initialize-memory.ps1 -ProjectPath "<path-to-project>"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\validate.ps1 -ProjectPath "<path-to-project>"
```

หากย้าย Memory เก่า ให้ตรวจด้วย `.\scripts\migrate-memory.ps1 -LegacyMemoryPath "<source>" -ProjectPath "<project>" -WhatIf` ก่อนรันจริง เก็บเฉพาะข้อมูลที่ยืนยันและเปิดเผยกับโมเดลได้ และใช้ policy ของโปรเจกต์ตัดสินใจว่าจะ version ไฟล์ใด

## ตรวจ repository

ใช้ชุดตรวจเดียวกับ Windows CI ซึ่งรันบน PowerShell 5.1 และ 7 ชุดตรวจใช้ temporary homes, โปรเจกต์และ CLI จำลอง ครอบคลุม installer, manifest, Memory, profiles และ coordination

```powershell
pwsh -NoProfile -File .\scripts\test.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\test.ps1
```

[Offline evaluation](docs/offline-evaluation.md) ใช้ตรวจและสรุป evidence manifest ที่เตรียมไว้ พร้อมรายงานผล canary, token usage และแหล่งที่มาของ model attribution

## Commit และ license

ใช้ข้อกำหนดต่อไปนี้เมื่อได้รับอนุญาตให้ commit ทุก commit ที่ Codex สร้างต้องมี `Co-authored-by` trailer พร้อมชื่อโมเดลจริงที่ตรวจสอบได้ [ดูข้อกำหนด](codex/AGENTS.md#commit-convention)

- Work files and Memory must be separate commits by default.
- Follow the project's commit message convention when one is defined. Otherwise, write a concise, action-oriented subject that describes the change, without a required type prefix.
- Use a subject that describes the update for commits containing only `.agent-memory/**`, for example `Record Unity verification results`.
- Keep unrelated changes in separate commits.
- Commit Memory to the current project repository and branch.
- Push follows the current project's normal authorization and policy. Never auto-push merely because Memory changed.

โค้ดของ repo ใช้ [MIT License](LICENSE) ส่วนสกิลที่รวมจากภายนอกมี license และ notices กำกับในโฟลเดอร์ของ [Archify](.agents/skills/archify/NOTICE) และ [Impeccable](.agents/skills/impeccable/NOTICE.md)
