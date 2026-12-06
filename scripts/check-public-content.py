#!/usr/bin/env python3
"""Catch common secrets and machine paths in Git without printing their values."""
import argparse
import re
import subprocess
import sys

PATTERNS = {
    "provider token": rb"(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{60,}|sk-(?:proj-|ant-)?[A-Za-z0-9_-]{32,}|(?:AKIA|ASIA)[A-Z0-9]{16}|AIza[A-Za-z0-9_-]{35}|xox[baprs]-[A-Za-z0-9-]{16,}|hf_[A-Za-z0-9]{34,}|npm_[A-Za-z0-9]{35,}|sk_live_[A-Za-z0-9]{20,})",
    "private key": rb"-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----",
    "webhook": rb"https://(?:discord(?:app)?\.com/api/webhooks/[0-9]+/[\w-]+|hooks\.slack\.com/services/[\w/-]+)",
    "machine-local path": rb"(?:file:///(?:[A-Z]:/|home/|Users/)|[A-Z]:[\\/]+(?:Users|Work)[\\/]+[A-Za-z0-9._-]+)",
}
SENSITIVE_NAME = re.compile(
    r"(?:^|/)(?:id_(?:rsa|dsa|ecdsa|ed25519)|\.env(?:\.(?!example$|template$)[^/]+)?)$"
    r"|\.(?:pem|key|p12|pfx)$", re.I
)


def git(*args):
    return subprocess.check_output(("git", *args))


def check(contents, name):
    problems = []
    if SENSITIVE_NAME.search(name):
        problems.append("sensitive filename")
    if contents.startswith((b"\xff\xfe", b"\xfe\xff")):
        contents = contents.decode("utf-16", errors="replace").encode("utf-8")
    if b"\0" not in contents[:4096]:
        problems.extend(label for label, rx in PATTERNS.items() if re.search(rx, contents, re.I))
    return problems


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--staged", action="store_true", help="scan the Git index instead of HEAD")
    args = parser.parse_args()
    tree = git("ls-files", "--stage", "-z") if args.staged else git("ls-tree", "-rz", "HEAD")
    failed = False
    for entry in filter(None, tree.split(b"\0")):
        meta, name = entry.split(b"\t", 1)
        mode, middle, last = meta.split()
        if mode == b"160000":
            continue
        if args.staged and last != b"0":
            print("Unmerged index: resolve conflicts before checking.", file=sys.stderr)
            return 1
        path = name.decode("utf-8", "replace")
        for problem in check(git("cat-file", "blob", (middle if args.staged else last).decode()), path):
            print(f"{problem}: {path!r}", file=sys.stderr)
            failed = True
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
