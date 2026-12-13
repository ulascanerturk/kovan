#!/usr/bin/env python3
"""Builds the public copy of the repository as a filtered export of a branch (ADR-0018).

    python3 scripts/export-public.py [--repo DIR] [--config FILE] [--out DIR]

`git fast-export` of the branch → filter → `git fast-import` into a bare repository (default
`build/public.git`). The filter, per commit:

- sets author and committer to the configured identity (dates are kept);
- drops message lines that match the configured patterns and adds a DCO `Signed-off-by` trailer;
- drops changes to the configured paths (a prefix ending in `/` is a directory);
- skips a commit that changes nothing else, so the public history has no empty commits.

Paths can also be withdrawn from a point on (`withdraw`: `after` a source commit, `paths` as rules;
ADR-0026): commits up to and including `after` keep them; right before the first commit after it, one
added public commit (`withdraw.message`, dated like that commit) deletes them; later changes to them are
left out. Earlier public commits stay the same, so the push is still a fast-forward.

The public history starts at `publicStart` (settings): every commit up to it becomes one root commit
that carries the filtered tree of that moment; later commits follow one by one. With no `publicStart`
yet, the whole branch becomes that one commit, and its source commit is printed — record it as
`publicStart` after the first push, so later exports keep the same public commits.

The same input always gives the same commits, so a later export only adds commits and can be pushed
as a fast-forward. Nothing is pushed here. Standard library only.
"""

from __future__ import annotations

import argparse
import fnmatch
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_CONFIG = ROOT / "scripts" / "public-export.private.json"
DEFAULT_OUT = ROOT / "build" / "public.git"
IDENTITY_LINE = re.compile(rb"^(author|committer) (.*) <(.*)> (\d+ [+-]\d{4})$")


def load_config(path: Path) -> dict:
    config = json.loads(path.read_text(encoding="utf-8"))
    config["_drop"] = [re.compile(p) for p in config.get("dropMessageLines", [])]
    return config


def unquote(path: bytes) -> bytes:
    """A path as git writes it: plain, or C-quoted with backslash and octal escapes."""
    if not path.startswith(b'"'):
        return path
    body, out, i = path[1:-1], bytearray(), 0
    escapes = {ord("n"): 10, ord("t"): 9, ord('"'): 34, ord("\\"): 92, ord("a"): 7, ord("b"): 8,
               ord("f"): 12, ord("r"): 13, ord("v"): 11}
    while i < len(body):
        c = body[i]
        if c == 92 and i + 1 < len(body):
            n = body[i + 1]
            if 48 <= n <= 55 and i + 3 <= len(body):
                out.append(int(body[i + 1:i + 4], 8))
                i += 4
                continue
            out.append(escapes.get(n, n))
            i += 2
            continue
        out.append(c)
        i += 1
    return bytes(out)


def rule_matches(path: str, rule: str) -> bool:
    """A rule ending in `/` is a directory, one with `*` a glob (`*` also crosses `/`), else a file."""
    if "*" in rule:
        return fnmatch.fnmatchcase(path, rule)
    return path.startswith(rule) if rule.endswith("/") else path == rule


def excluded(path: bytes, rules: list[str]) -> bool:
    text = path.decode("utf-8", "surrogateescape")
    return any(rule_matches(text, rule) for rule in rules)


# The mark of the commit that deletes withdrawn paths; far above the marks `git fast-export` hands out.
WITHDRAW_MARK = b":2000000000"
WITHDRAW_MESSAGE = "chore(repo): remove withdrawn paths from the public repository"

INITIAL_MESSAGE = b"""Initial public release of Kovan

The public history of Kovan starts here; earlier development happened in a
private repository.
"""


def rewrite_message(message: bytes, config: dict) -> bytes:
    lines = message.decode("utf-8", "surrogateescape").split("\n")
    kept = [line for line in lines if not any(p.search(line) for p in config["_drop"])]
    while kept and not kept[-1].strip():
        kept.pop()
    identity = config["identity"]
    signoff = f"Signed-off-by: {identity['name']} <{identity['email']}>"
    if config.get("signoff", True) and signoff not in kept:
        # Join an existing trailer block ("Refs: …"), otherwise start one.
        last_paragraph = []
        for line in reversed(kept):
            if not line.strip():
                break
            last_paragraph.append(line)
        is_trailer_block = bool(last_paragraph) and len(kept) > len(last_paragraph) and all(
            re.match(r"^[A-Za-z][A-Za-z-]*: ", line) for line in last_paragraph)
        if not is_trailer_block:
            kept.append("")
        kept.append(signoff)
    return ("\n".join(kept) + "\n").encode("utf-8", "surrogateescape")


class Stream:
    """Reads a fast-export stream: lines, and data blocks of a given length."""

    def __init__(self, raw):
        self.raw = raw
        self.pushed: bytes | None = None

    def line(self) -> bytes | None:
        if self.pushed is not None:
            line, self.pushed = self.pushed, None
            return line
        line = self.raw.readline()
        return line[:-1] if line.endswith(b"\n") else (line or None)

    def push(self, line: bytes) -> None:
        self.pushed = line

    def data(self, header: bytes) -> bytes:
        assert header.startswith(b"data "), header
        size = int(header[5:])
        payload = self.raw.read(size)
        return payload


def resolve_start(config: dict, repo: Path, branch: str) -> str:
    """The source commit the public history starts at; the branch tip when none is recorded yet."""
    def rev(name: str) -> str:
        return subprocess.run(["git", "-C", str(repo), "rev-parse", "--verify", f"{name}^{{commit}}"],
                              capture_output=True, text=True, check=True).stdout.strip()
    tip = rev(f"refs/heads/{branch}")
    start = rev(config["publicStart"]) if config.get("publicStart") else tip
    ancestor = subprocess.run(["git", "-C", str(repo), "merge-base", "--is-ancestor", start, tip])
    if ancestor.returncode != 0:
        raise SystemExit(f"export-public: publicStart {start[:12]} is not on {branch}: the history was rewritten")
    return start


def resolve_withdraw(config: dict, repo: Path, branch: str, start: str) -> tuple[bytes, list[str], bytes] | None:
    """The source commit after which `withdraw.paths` leave the public tree, those paths and the message
    of the commit that deletes them."""
    withdraw = config.get("withdraw")
    if not withdraw:
        return None
    after = subprocess.run(["git", "-C", str(repo), "rev-parse", "--verify", f"{withdraw['after']}^{{commit}}"],
                           capture_output=True, text=True, check=True).stdout.strip()
    for older, newer, what in ((start, after, "publicStart"), (after, f"refs/heads/{branch}", branch)):
        if subprocess.run(["git", "-C", str(repo), "merge-base", "--is-ancestor", older, newer]).returncode != 0:
            raise SystemExit(f"export-public: withdraw.after {after[:12]} must come after {what} on {branch}")
    message = (withdraw.get("message") or WITHDRAW_MESSAGE).strip() + "\n"
    return after.encode(), list(withdraw["paths"]), message.encode("utf-8")


def export(config: dict, out: Path, repo: Path = ROOT) -> dict:
    branch = config.get("branch", "main")
    start = resolve_start(config, repo, branch).encode()
    rules = config["exclude"]
    withdraw = resolve_withdraw(config, repo, branch, start.decode())
    # Withdrawn paths: deleted by one added commit before the first commit after `withdraw.after`, then
    # filtered like `rules`.
    withdrawn, pending_delete = False, False
    name = config["identity"]["name"].encode("utf-8")
    email = config["identity"]["email"].encode("utf-8")

    if not out.exists():
        subprocess.run(["git", "init", "--bare", "--quiet", "--initial-branch", branch, str(out)], check=True)
    source = subprocess.Popen(
        ["git", "fast-export", "--reencode=yes", "--signed-tags=strip", "--use-done-feature", "--show-original-ids",
         f"refs/heads/{branch}"],
        cwd=repo, stdout=subprocess.PIPE)
    sink = subprocess.Popen(["git", "--git-dir", str(out), "fast-import", "--quiet", "--force"],
                            stdin=subprocess.PIPE)
    write = sink.stdin.write
    stream = Stream(source.stdout)
    blobs: dict[bytes, bytes] = {}
    written: set[bytes] = set()
    alias: dict[bytes, bytes] = {}
    last_kept: dict[bytes, bytes] = {}  # per ref: the mark of the last commit written
    stats = {"commits": 0, "kept": 0, "skipped": 0, "dropped_changes": 0, "squashed": 0, "start": start.decode()}
    # Until the start commit, changes are folded into one tree: path → (mode, dataref, path as written).
    squashing = True
    tree: dict[bytes, tuple[bytes, bytes, bytes]] = {}
    squashed_marks: list[bytes] = []

    def resolve(ref: bytes) -> bytes:
        while ref in alias:
            ref = alias[ref]
        return ref

    while (line := stream.line()) is not None:
        if not line:
            continue
        if line.startswith(b"feature ") or line == b"done":
            write(line + b"\n")
        elif line == b"blob":
            mark = None
            while True:
                field = stream.line()
                if field.startswith(b"mark "):
                    mark = field[5:]
                elif field.startswith(b"original-oid "):
                    continue
                else:
                    blobs[mark] = stream.data(field)
                    break
        elif line.startswith(b"reset "):
            write(line + b"\n")
            following = stream.line()
            if following is not None and following.startswith(b"from "):
                write(b"from " + resolve(following[5:]) + b"\n\n")
            elif following is not None:
                stream.push(following)
        elif line.startswith(b"commit "):
            ref = line[7:]
            stats["commits"] += 1
            mark = parent = original = None
            merges: list[bytes] = []
            identities: list[bytes] = []
            message = b""
            changes: list[bytes] = []
            active = rules + withdraw[1] if withdrawn else rules
            while True:
                field = stream.line()
                if field is None or field == b"":
                    break
                if field.startswith(b"mark "):
                    mark = field[5:]
                elif field.startswith(b"original-oid "):
                    original = field[13:]
                elif field.startswith(b"encoding "):
                    continue
                elif field.startswith(b"author ") or field.startswith(b"committer "):
                    match = IDENTITY_LINE.match(field)
                    assert match, field
                    identities.append(match.group(1) + b" " + name + b" <" + email + b"> " + match.group(4))
                elif field.startswith(b"data "):
                    message = stream.data(field)
                elif field.startswith(b"from "):
                    parent = resolve(field[5:])
                elif field.startswith(b"merge "):
                    merges.append(resolve(field[6:]))
                elif field == b"deleteall":
                    changes.append(field)
                elif field.startswith(b"M "):
                    _, mode, dataref, path = field.split(b" ", 3)
                    if excluded(unquote(path), active):
                        stats["dropped_changes"] += 1
                    else:
                        changes.append(field)
                elif field.startswith(b"D "):
                    if excluded(unquote(field[2:]), active):
                        stats["dropped_changes"] += 1
                    else:
                        changes.append(field)
                else:
                    # A command of the next object (fast-export may omit the blank line).
                    stream.push(field)
                    break
            if pending_delete:
                # Before the first commit after `withdraw.after`: one commit that only removes the withdrawn
                # paths, with this commit's identities and dates; this commit then follows it.
                pending_delete = False
                withdraw_message = rewrite_message(withdraw[2], config)
                write(b"commit " + ref + b"\nmark " + WITHDRAW_MARK + b"\n")
                for identity in identities:
                    write(identity + b"\n")
                write(b"data " + str(len(withdraw_message)).encode() + b"\n" + withdraw_message)
                if parent is not None:
                    write(b"from " + parent + b"\n")
                for path in withdraw[1]:
                    write(b"D " + path.rstrip("/").encode("utf-8") + b"\n")
                write(b"\n")
                stats["kept"] += 1
                last_kept[ref] = WITHDRAW_MARK
                parent = WITHDRAW_MARK
            if withdraw and original == withdraw[0]:
                withdrawn = pending_delete = True
            if squashing:
                for change in changes:
                    if change == b"deleteall":
                        tree.clear()
                    elif change.startswith(b"M "):
                        _, mode, dataref, path = change.split(b" ", 3)
                        tree[unquote(path)] = (mode, dataref, path)
                    else:
                        tree.pop(unquote(change[2:]), None)
                stats["squashed"] += 1
                if original != start:
                    squashed_marks.append(mark)
                    continue
                # The start commit: one root commit with the tree of this moment.
                squashing = False
                for earlier in squashed_marks:
                    alias[earlier] = mark
                changes = [b"deleteall"] + [
                    b"M " + mode + b" " + dataref + b" " + path for _, (mode, dataref, path) in sorted(tree.items())]
                message, parent, merges = INITIAL_MESSAGE, None, []
            elif not changes and not merges and mark is not None and stats["kept"] > 0:
                # Nothing public changed: the commit disappears and its children hang on its parent.
                stats["skipped"] += 1
                if parent is not None:
                    alias[mark] = parent
                else:
                    alias[mark] = last_kept[ref]
                continue
            for change in changes:
                if change.startswith(b"M "):
                    dataref = change.split(b" ", 3)[2]
                    if dataref.startswith(b":") and dataref not in written:
                        payload = blobs[dataref]
                        write(b"blob\nmark " + dataref + b"\ndata " + str(len(payload)).encode() + b"\n" + payload + b"\n")
                        written.add(dataref)
            new_message = rewrite_message(message, config)
            write(b"commit " + ref + b"\n")
            if mark is not None:
                write(b"mark " + mark + b"\n")
            for identity in identities:
                write(identity + b"\n")
            write(b"data " + str(len(new_message)).encode() + b"\n" + new_message)
            if parent is not None:
                write(b"from " + parent + b"\n")
            for merge in merges:
                write(b"merge " + merge + b"\n")
            for change in changes:
                write(change + b"\n")
            write(b"\n")
            stats["kept"] += 1
            last_kept[ref] = mark
        else:
            raise SystemExit(f"export-public: unexpected stream command {line[:60]!r}")

    sink.stdin.close()
    if source.wait() != 0 or sink.wait() != 0:
        raise SystemExit("export-public: git fast-export / fast-import failed")
    subprocess.run(["git", "--git-dir", str(out), "gc", "--prune=now", "--quiet"], check=True)
    return stats


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--repo", type=Path, default=ROOT, help="the private repository to export (default: this one)")
    parser.add_argument("--config", type=Path, default=DEFAULT_CONFIG)
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT)
    args = parser.parse_args(argv)
    config = load_config(args.config)
    stats = export(config, args.out.resolve(), args.repo.resolve())
    head = subprocess.run(["git", "--git-dir", str(args.out), "rev-parse", config.get("branch", "main")],
                          capture_output=True, text=True).stdout.strip()
    print(f"export-public: {stats['kept']} public commits from {stats['commits']} ({stats['squashed']} folded into the "
          f"initial commit, {stats['skipped']} skipped: only private paths); {stats['dropped_changes']} private file "
          f"changes left out → {args.out} @ {head[:12]}")
    if not config.get("publicStart"):
        print(f"export-public: no publicStart recorded; the initial public commit stands for {stats['start']}."
              " Record it as publicStart once this export is pushed.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
