"""Read local CLI telemetry on demand. No provider, subprocess or network access."""
import argparse
from collections import Counter, defaultdict
from datetime import datetime, timezone
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import stat
from statistics import median
import tempfile

FIELDS = ("inputTokens", "outputTokens", "cacheReadTokens", "cacheWriteTokens")
MODEL = re.compile(r"(?:gpt-|claude-|o[1-9]|opus|sonnet|haiku|fable)[a-zA-Z0-9._-]{0,60}")
MAX_LINE = 32 * 1024 * 1024
ERRORS = (OSError, ValueError, TypeError, AttributeError, KeyError, RecursionError, OverflowError)


def digest(value):
    return sha256(value.encode()).hexdigest()


def local(path):
    # Do not traverse symlinks, junctions or other reparse points.
    for part in (path, *path.parents):
        try:
            info = part.lstat()
        except FileNotFoundError:
            continue
        if stat.S_ISLNK(info.st_mode) or getattr(info, "st_file_attributes", 0) & 1024:
            return False
    return True


def events(path):
    with path.open("rb") as stream:
        while line := stream.readline(MAX_LINE + 1):
            if len(line) > MAX_LINE:
                raise ValueError("oversize record")
            if line.strip():
                item = json.loads(line)
                if not isinstance(item, dict):
                    raise ValueError("unexpected record")
                yield item


def same_project(cwd, project):
    return isinstance(cwd, str) and os.path.isabs(cwd) and os.path.normcase(os.path.normpath(cwd)) == project


def within_project(cwd, project):
    return isinstance(cwd, str) and Path(os.path.normcase(os.path.normpath(cwd))).is_relative_to(project)


def scan(root, levels):
    # Check each directory before descending, including Windows junctions.
    for entry in os.scandir(root):
        info = entry.stat(follow_symlinks=False)
        if stat.S_ISLNK(info.st_mode) or getattr(info, "st_file_attributes", 0) & 1024:
            continue
        if levels and entry.name.isdecimal() and stat.S_ISDIR(info.st_mode):
            yield from scan(entry.path, levels - 1)
        elif not levels and entry.name.startswith("rollout-") and entry.name.endswith(".jsonl") and stat.S_ISREG(info.st_mode):
            yield Path(entry.path)


def codex_groups(home, project, issues):
    roots, children, occurrences = {}, defaultdict(list), Counter()
    root = home / "sessions"
    if not root.is_dir() or not local(root):
        issues["unavailableRoot"] += 1
        return
    for path in scan(root, 3):
        try:
            meta = next(events(path), {}).get("payload", {})
            key = meta["id"]
            if not isinstance(key, str) or not key:
                raise ValueError()
            occurrences[key] += 1
            cwd = meta.get("cwd")
            source = meta.get("source")
            sub = source.get("subagent") if isinstance(source, dict) else None
            if sub and (not isinstance(sub, dict) or "thread_spawn" not in sub):
                if within_project(cwd, project):
                    issues["auxiliaryExcluded"] += 1
                continue
            spawn = sub["thread_spawn"] if sub else {}
            parent = meta.get("parent_thread_id") or spawn.get("parent_thread_id")
            if sub and not parent:
                raise ValueError()
            if parent:
                valid = within_project(cwd, project) and spawn.get("parent_thread_id", parent) == parent
                children[parent].append((key, path if valid else None))
            elif same_project(cwd, project):
                if meta.get("forked_from_id"):
                    issues["unattributedFork"] += 1
                else:
                    roots[key] = path
        except ERRORS:
            issues["unreadableHeader"] += 1

    # Resolve ancestry before filtering child directories. A known missing or
    # ambiguous child invalidates the tree rather than creating a false single.
    for key, path in roots.items():
        pending, tree, seen = [(key, path)], [], set()
        while pending:
            member, member_path = pending.pop()
            if not member_path or member in seen or occurrences[member] != 1:
                issues["incompleteTree"] += 1
                break
            tree.append(member_path)
            seen.add(member)
            pending.extend(children.get(member, ()))
        else:
            yield tree


def claude_groups(home, project, issues):
    root = home / "projects"
    if not root.is_dir() or not local(root):
        issues["unavailableRoot"] += 1
        return
    for folder in root.iterdir():
        if folder.name.lower() != re.sub("[^a-zA-Z0-9]", "-", project).lower() or not local(folder):
            continue
        for path in folder.glob("*.jsonl"):
            if local(path):
                children = path.with_suffix("") / "subagents"
                if not local(children):
                    issues["unsafeTree"] += 1
                    continue
                yield [path, *children.glob("agent-*.jsonl")]


def number(value):
    return value if type(value) is int and 0 <= value <= 2**63 - 1 else None


def tokens(usage, runtime):
    read, write = (("cached_input_tokens", "cache_write_input_tokens") if runtime == "codex"
                   else ("cache_read_input_tokens", "cache_creation_input_tokens"))
    return tuple(number(usage.get(k)) for k in ("input_tokens", "output_tokens", read, write))


def combine(items):
    return [sum(values) if None not in values else None for values in zip(*items)] if items else [None]*4


def measure(paths, runtime, project):
    models, times, counts = set(), [], []
    requests = {}
    for path in paths:
        previous = None
        seen_project = False
        ordinal = 0
        for index, event in enumerate(events(path)):
            kind = event.get("type")
            if runtime == "codex":
                data = event.get("payload", {})
                if index == 0:
                    if kind != "session_meta" or not within_project(data.get("cwd"), project):
                        raise ValueError()
                    ordinal = data.get("subagent_history_start_ordinal", 0)
                    if data.get("forked_from_id") and not ordinal:
                        raise ValueError()
                # Inherited fork history is not a new request.
                if index < ordinal:
                    continue
                if kind == "turn_context":
                    if data.get("cwd") and not within_project(data["cwd"], project):
                        raise ValueError()
                    models.add(data.get("model"))
                if kind != "event_msg" or data.get("type") != "token_count" or not data.get("info"):
                    continue
                info = data["info"]
                current = tokens(info["total_token_usage"], runtime)
                if current == previous:
                    continue
                # Only combine trees when each per-thread increment is explained
                # by its own request. Reject resets, gaps and inclusive counters.
                last = tokens(info.get("last_token_usage", {}), runtime)
                before = previous or (0, 0, 0, 0)
                for i in range(4):
                    if i >= 2 and current[i] is None and before[i] in (None, 0):
                        continue
                    if current[i] is None or last[i] is None or current[i] != before[i] + last[i]:
                        raise ValueError()
                previous = current
            else:
                if event.get("cwd"):
                    if not within_project(event["cwd"], project):
                        raise ValueError()
                    if not seen_project and path == paths[0] and not same_project(event["cwd"], project):
                        raise ValueError()
                    seen_project = True
                if kind != "assistant":
                    continue
                if not event.get("cwd") or event.get("sessionId") != paths[0].stem:
                    raise ValueError()
                if path != paths[0] and "agent-" + event.get("agentId", "") != path.stem:
                    raise ValueError()
                msg = event["message"]
                if msg.get("model") == "<synthetic>":
                    continue
                request = event.get("requestId")
                if not isinstance(request, str) or not request:
                    raise ValueError()
                models.add(msg.get("model"))
                current = tokens(msg["usage"], runtime)
                value = (msg.get("model"), current, path == paths[0])
                if requests.setdefault(request, value) != value:
                    raise ValueError()
                previous = current
            stamp = event.get("timestamp")
            if stamp:
                times.append(datetime.fromisoformat(stamp.replace("Z", "+00:00")).timestamp())
        if previous is None or (runtime == "claude" and not seen_project):
            raise ValueError()
        counts.append(previous)
    parent = counts[0]

    if runtime == "claude":
        counts = [item[1] for item in requests.values()]
        parent = combine([item[1] for item in requests.values() if item[2]])
    totals = combine(counts)
    model = next(iter(models)) if len(models) == 1 else None
    return dict(zip(FIELDS, totals), model=model if isinstance(model, str) and MODEL.fullmatch(model) else None,
                usageDayUtc=datetime.fromtimestamp(min(times), timezone.utc).date().isoformat() if times else None,
                childInputTokens=totals[0]-parent[0] if totals[0] is not None else None,
                childOutputTokens=totals[1]-parent[1] if totals[1] is not None else None,
                modelMix=len(models) > 1, observedSpanSeconds=round(max(times)-min(times)) if len(times)>1 else None)


def board_evidence(project, issues):
    # Board tasks do not share a reliable session key. Never attach by timestamp.
    results = []
    folder = Path(project) / ".agent-coordination" / "tasks"
    if not local(folder):
        issues["unsafeBoard"] += 1
        return results
    for path in folder.glob("T-*.json"):
        try:
            if not local(path) or path.stat().st_size > 4 * 1024 * 1024:
                raise ValueError()
            task = json.loads(path.read_bytes())
            qa = (task.get("qa") or {}).get("passed")
            review = (task.get("review") or {}).get("verdict")
            failures = task.get("validationFailures")
            kind, risk = task.get("kind"), task.get("risk")
            results.append({
                "taskType": kind if kind in ("feature","bugfix","refactor","analysis","performance","prototype") else None,
                "risk": risk if risk in ("low","medium","high") else None,
                "qaPassed": qa if type(qa) is bool else None,
                "review": review if review in ("pass","fail") else None,
                "validationFailures": len(failures) if isinstance(failures, list) else None,
            })
        except ERRORS:
            issues["invalidBoardRecord"] += 1
    return results


def read_cache(path):
    if not path or not path.exists():
        return {}
    cached = {}
    for row in events(path):
        if row.get("schema") != 1 or not re.fullmatch("[0-9a-f]{64}", row["fingerprint"]):
            raise ValueError("unexpected metrics file")
        if row.get("model") is not None and not MODEL.fullmatch(row["model"]):
            raise ValueError("invalid cached model")
        data = {k: number(row[k]) for k in (*FIELDS, "observedSpanSeconds", "childInputTokens", "childOutputTokens")}
        day = row.get("usageDayUtc")
        if day is not None and not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", day):
            raise ValueError("invalid date")
        cached[row["fingerprint"]] = dict(data, model=row.get("model"), modelMix=row.get("modelMix") is True,
                                          usageDayUtc=day)
    return cached


def save(path, rows):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile("w", encoding="ascii", dir=path.parent, delete=False) as stream:
        temp = Path(stream.name)
        try:
            for row in rows:
                print(json.dumps(row, sort_keys=True), file=stream)
            stream.close()
            os.replace(temp, path)
        finally:
            temp.unlink(missing_ok=True)


def fingerprint(paths):
    stats = [(str(p), p.stat().st_size, p.stat().st_mtime_ns) for p in paths]
    return digest(json.dumps(sorted(stats)))


def collect(runtime, home, project, store):
    issues = Counter()
    groups = codex_groups if runtime == "codex" else claude_groups
    path = store / (runtime + "-" + digest(project)[:20] + ".jsonl") if store else None
    if path and not local(path):
        raise ValueError("unsafe destination")
    cached = read_cache(path)
    rows, reused = [], 0
    for paths in groups(home, project, issues):
        try:
            if not all(local(p) for p in paths):
                raise ValueError()
            key = fingerprint(paths)
            if key in cached:
                metrics = cached[key]
                reused += 1
            else:
                metrics = measure(paths, runtime, project)
                if key != fingerprint(paths):
                    issues["changedDuringRead"] += 1
                    continue
            rows.append(dict(metrics, schema=1, runtime=runtime, fingerprint=key,
                             session=digest(str(paths[0]))[:20], agentCount=len(paths)))
        except ERRORS:
            issues["ungradedTrees"] += 1
    if path and (reused != len(rows) or len(rows) != len(cached)) and not issues["unavailableRoot"]:
        save(path, rows)
    return {"runtime": runtime, "sessions": rows, "reused": reused, "issues": dict(issues)}


def show(report):
    print("Median tokens per observed session tree. '?' = unknown. No task attribution or price estimates.")
    print("Runtime  Agents  Trees       Input      Output  Cache read Cache write   Child out")
    for run in report["usage"]:
        for label in ("1", "2+"):
            sample = [r for r in run["sessions"] if (r["agentCount"] == 1) == (label == "1")]
            values = ""
            for field in (*FIELDS, "childOutputTokens"):
                numbers = [r[field] for r in sample]
                value = median(numbers) if numbers and None not in numbers else "?"
                values += f"{value:>12}"
            print(f"{run['runtime']:<9}{label:<8}{len(sample):>5}{values}")
        print("  Reused:", run["reused"], "Coverage notes:", run["issues"])
    board = report.get("board")
    if board is not None:
        print("Separate board evidence:", len(board), "tasks,",
              sum(t["qaPassed"] is True for t in board), "recorded QA passes,",
              sum(t["review"] == "pass" for t in board), "recorded review passes.", report["boardIssues"])


def main():
    cli = argparse.ArgumentParser()
    cli.add_argument("--project", type=Path, required=True)
    cli.add_argument("--runtime", choices=("codex", "claude", "both"), default="both")
    cli.add_argument("--store", type=Path)
    cli.add_argument("--json", action="store_true")
    args = cli.parse_args()
    if not args.project.is_dir() or not local(args.project.absolute()):
        raise ValueError("invalid project")
    project = os.path.normcase(str(args.project.resolve()))
    store = args.store.absolute() if args.store else None
    if store and (not local(store) or store.resolve().is_relative_to(project)):
        raise ValueError("store must be outside the project")
    homes = {"codex": Path(os.environ.get("CODEX_HOME") or Path.home()/".codex"),
             "claude": Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home()/".claude")}
    report = {"usage": [collect(r, h, project, store) for r, h in homes.items()
                        if args.runtime in ("both", r)]}
    issues = Counter()
    report["board"] = board_evidence(project, issues)
    report["boardIssues"] = dict(issues)
    if args.json:
        print(json.dumps(report))
    else:
        show(report)


if __name__ == "__main__":
    try:
        main()
    except ERRORS:
        raise SystemExit("Metrics unavailable. Check local paths, permissions, data format and cache.")
