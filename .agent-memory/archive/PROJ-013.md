# PROJ-013: Coordination snapshots on large repositories

**Status:** Complete

## Scope

- User asked to fix the board after it failed on a large Unity project, then to install and commit the fix (2026-12-07); push not requested.
- Orchestrator implemented directly; tests and installed copies verified on this machine.

## Confirmed cause

- Review, QA, complete and dispatch all threw "Agent/check output exceeded the bounded capture limit" on a ~56k-file Unity repository.
- `Get-CoordinationSnapshot` reads `git ls-files --stage -z` (~6.99 M characters there) through `Invoke-CoordinationProcess`, whose 4 Mi-character bound is meant for agent and check output.
- With the bound raised alone, one snapshot of that repository ran past 21 minutes: a per-file ancestor walk with `Get-Item` (~17 min extrapolated) plus a full SHA-256 reread of ~21 GB at ~20 MB/s cold (~16 min).

## Fix

- Commit 5c68619: git calls get their own 64 Mi-character bound; agent and check output keep 4 Mi (`-MaximumOutputCharacters`).
- Reparse checks remember verified directories within one snapshot and use `File.GetAttributes`; not-found paths are skipped as before, other errors now fail closed.
- Content hashes are cached per checkout in `<board>/artifacts/snapshot-cache/<root-key>.tsv` and reused only while length and write time match and the file was written at least 2 s before it was hashed.
- Snapshot values are byte-identical to the previous algorithm, so stored receipts stay valid.
- Known trade-off (documented in coordination/README.md): an edit that keeps both length and the old write time is not detected, the same stat-cache limit Git has.

## Evidence

- Old vs new snapshot values identical on this repository (425 files, 53.4 s -> 3.5 s) and on a fixture with modified, untracked and deleted files.
- New tests: `coordination-large-output.ps1` fails on the old code with the incident error and passes on the fix; `coordination-snapshot-cache.ps1` fails when the 2 s racy-write guard is removed.
- Full runner on Windows PowerShell 5.1: repository validation plus 22 of 23 test scripts pass; `coordination-freshness-crosshost.ps1` cannot run locally because `pwsh` is not installed (CI covers it).
- Installed Copy mode for Codex and Claude with `-Force` backups; both installed validations pass and installed lib files match the source.
- Not measured: a full cold-cache snapshot of the large Unity repository with the new code.
