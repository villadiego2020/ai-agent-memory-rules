---
name: git-diff-checks
description: Recommend focused tests and verification from a Git diff by finding existing tests, scripts, and CI commands. Use when asked what to test or verify for local changes, a commit, or a branch comparison. Produces a plan without running tests or checks.
---

# Choose checks from a Git diff

Read the diff, trace the affected behavior, and recommend the smallest set of existing checks that covers the material risks. Use read-only inspection. Leave tests, builds, linters, CI jobs, and application sessions for a separately authorized execution step.

## Establish the scope

- Identify the Git root and name the comparison in the report. Honor an explicit path, commit, range, staged-only request, or supplied diff. Preserve the user's range semantics. For a merge commit, use the requested parent or the first parent by default and state which was used. For a branch comparison without an established base, report the limitation and the local changes you can see. Use currently available refs without fetching.
- For an unspecified local review, inspect `git status --short --untracked-files=all`, the staged diff (`git diff --cached`), and the unstaged diff (`git diff`). Use `git diff HEAD` when useful to understand the net tracked change, if HEAD exists. Use `--no-ext-diff --no-textconv` when reading patches. Read relevant untracked files separately because Git diff omits them. Account for renamed and deleted paths using file status and scoped diff hunks. If changes cancel out between the index and working tree, state which snapshot each finding applies to. If the selected scope is empty, report it.
- Trace changed behavior through its normal entry points before ranking checks. Include adjacent regressions when the diff establishes a risk, such as a changed default, data contract, or shared entry point. For docs-only changes, look for an existing link, example, or documentation check relevant to the edit.

## Find and rank evidence

- Search scoped source and test directories for changed symbols, paths, or behavior. Read candidate test names and assertions, then inspect the runner entry point, package/task configuration, contributor instructions, or CI workflow that selects them.
- For each proposed command, confirm the script or target exists, the runner supports the selection flags, and the named test or suite belongs to that selection. State the working directory and prerequisites when they matter. If the repository only supports a broad command, label its scope and explain the relevant coverage. Mark runtime availability or test discovery as unverified unless already established by evidence.
- Prioritize checks that directly cover changed behavior. Add regression or integration checks for distinct risks. Describe what a structural or compile check can establish. If no existing check covers an important risk, report the gap and propose a concrete manual observation or test, clearly labelled as proposed coverage.
- For Unity changes, list EditMode and PlayMode separately. Include source-inspected candidate paths and fixture/test names, plus the assembly if known. Record compiled discovery as unverified and explain any mode without applicable coverage. Follow the project's Unity testing guidance when available.

## Report

Summarize the comparison and changed behavior, then order checks by priority. For each, give the change or risk, confirmed command or runner selection, evidence location, and expected observable result. Mark checks **Not run**. List coverage gaps and unverified prerequisites separately. Keep the report proportional to the diff.
