#!/usr/bin/env python3
"""Audits the whole history of a repository before it is published (F2-OPS-02, ADR-0018).

    python3 scripts/audit-history.py [--repo DIR] [--public CONFIG] [--allow FILE]

Scans every text blob reachable from any ref and every commit's identity and message for:

- secrets: provider API keys, tokens, private keys;
- personal data: e-mail addresses and home directory paths (`/Users/<name>`, `/home/<name>`);
- with `--public CONFIG` (the export settings): paths that must not be published, commits whose author
  or committer is not the configured identity, a missing `Signed-off-by`, forbidden message text, and
  a withdrawn path (`withdraw.paths`, ADR-0026) in the tip of the public branch.

Values that belong in the repository (test placeholders, `example.com`) are listed in the allow file.
Output is always masked: a finding never prints a secret or a full address. Exit status 1 when there
is a finding. Standard library only.
"""

from __future__ import annotations

import argparse
import fnmatch
import json
import re
import subprocess
import sys
import tempfile
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_ALLOW = ROOT / "scripts" / "audit-history.allow"

SECRETS = {
    "anthropic-key": re.compile(rb"sk-ant-[A-Za-z0-9_-]{16,}"),
    "openai-key": re.compile(rb"sk-(?:proj-)?[A-Za-z0-9_-]{20,}"),
    "google-key": re.compile(rb"AIza[0-9A-Za-z_-]{30,}"),
    "github-token": re.compile(rb"gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{20,}"),
    "aws-key": re.compile(rb"AKIA[0-9A-Z]{16}"),
    "slack-token": re.compile(rb"xox[abprs]-[A-Za-z0-9-]{10,}"),
    "private-key": re.compile(rb"-----BEGIN [A-Z ]*PRIVATE KEY-----"),
}
EMAIL = re.compile(rb"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}")
# A home directory at the root of a path; `$TMP/home/.zshrc` in a test is not one.
HOME = re.compile(rb"(?<![A-Za-z0-9._$}/-])/(?:Users|home)/([A-Za-z0-9_-][A-Za-z0-9._-]*)")
NOT_A_DOMAIN = (".png", ".jpg", ".jpeg", ".svg", ".gif", ".webp", ".pdf")


class Allow:
    """`secret-path <glob>`, `email-domain <domain>`, `home-user <name>` lines; `#` comments."""

    def __init__(self, path: Path):
        self.rules: dict[str, list[str]] = defaultdict(list)
        if path.exists():
            for raw in path.read_text(encoding="utf-8").splitlines():
                line = raw.split("#", 1)[0].strip()
                if line:
                    kind, value = line.split(None, 1)
                    self.rules[kind].append(value.strip())

    def secret_path(self, path: str) -> bool:
        return any(fnmatch.fnmatch(path, glob) for glob in self.rules["secret-path"])

    def email(self, address: str) -> bool:
        domain = address.rsplit("@", 1)[-1].lower()
        return domain.endswith(NOT_A_DOMAIN) or any(
            domain == d or domain.endswith("." + d) for d in self.rules["email-domain"])

    def home(self, name: str) -> bool:
        return name in self.rules["home-user"]


def mask(kind: str, value: str) -> str:
    if kind == "email":
        user, _, domain = value.partition("@")
        return f"{user[:1]}***@{domain[:1]}***"
    if kind == "home":
        return f"/…/{value[:1]}***"
    return value[:4] + "…"


def git(repo: Path, *args: str, binary: bool = False):
    result = subprocess.run(["git", "-C", str(repo), *args], capture_output=True, check=True)
    return result.stdout if binary else result.stdout.decode("utf-8", "replace")


def blobs(repo: Path):
    """(sha, first path) of every blob reachable from any ref, with its content."""
    listing = git(repo, "rev-list", "--all", "--objects").splitlines()
    first_path: dict[str, str] = {}
    for line in listing:
        sha, _, path = line.partition(" ")
        if path and sha not in first_path:
            first_path[sha] = path
    # The names go in through a file. Written to a pipe, they fill it while `cat-file` is blocked on
    # its own full output pipe, and on a repository with thousands of objects both sides wait forever.
    with tempfile.TemporaryFile() as names:
        names.write("".join(f"{sha}\n" for sha in first_path).encode())
        names.seek(0)
        batch = subprocess.Popen(["git", "-C", str(repo), "cat-file", "--batch"], stdin=names,
                                 stdout=subprocess.PIPE)
        for sha, path in first_path.items():
            header = batch.stdout.readline().split()
            size = int(header[2])
            data = batch.stdout.read(size)
            batch.stdout.read(1)
            if header[1] == b"blob":
                yield sha, path, data
        batch.wait()


def all_paths(repo: Path) -> set[str]:
    return {line.partition(" ")[2] for line in git(repo, "rev-list", "--all", "--objects").splitlines()
            if " " in line}


def commits(repo: Path):
    raw = git(repo, "log", "--all", "--format=%H%x00%an%x00%ae%x00%cn%x00%ce%x00%B%x1e")
    for record in raw.split("\x1e"):
        record = record.strip("\n")
        if record:
            sha, an, ae, cn, ce, message = record.split("\x00", 5)
            yield sha, an, ae, cn, ce, message


def audit(repo: Path, allow: Allow, public: dict | None) -> list[str]:
    findings: list[str] = []
    for _, path, data in blobs(repo):
        if b"\0" in data[:8000]:
            continue
        for kind, pattern in SECRETS.items():
            for match in set(pattern.findall(data)):
                if not allow.secret_path(path):
                    findings.append(f"secret  {kind:14} {mask(kind, match.decode('utf-8', 'replace'))}  in {path}")
        for match in set(EMAIL.findall(data)):
            address = match.decode("utf-8", "replace")
            if not allow.email(address) and not (public and address == public["identity"]["email"]):
                findings.append(f"personal email          {mask('email', address)}  in {path}")
        for match in set(HOME.findall(data)):
            name = match.decode("utf-8", "replace")
            if not allow.home(name):
                findings.append(f"personal home path      {mask('home', name)}  in {path}")
    if public:
        rules = public["exclude"]
        for path in sorted(all_paths(repo)):
            if any(fnmatch.fnmatchcase(path, r) if "*" in r else path.startswith(r) if r.endswith("/") else path == r
                   for r in rules):
                findings.append(f"private path in history  {path}")
        # Withdrawn paths (ADR-0026) may stay in older commits but never in the public tip.
        withdrawn = public.get("withdraw", {}).get("paths", [])
        if withdrawn:
            tip = git(repo, "ls-tree", "-r", "--name-only", public.get("branch", "main")).splitlines()
            for path in tip:
                if any(path.startswith(r) if r.endswith("/") else path == r for r in withdrawn):
                    findings.append(f"withdrawn path at tip    {path}")
        identity = (public["identity"]["name"], public["identity"]["email"])
        signoff = f"Signed-off-by: {identity[0]} <{identity[1]}>"
        forbidden = [re.compile(p) for p in public.get("forbiddenInMessages", [])]
        for sha, an, ae, cn, ce, message in commits(repo):
            if (an, ae) != identity or (cn, ce) != identity:
                findings.append(f"identity {sha[:10]} author/committer is not the public identity")
            if public.get("signoff", True) and signoff not in message:
                findings.append(f"signoff  {sha[:10]} has no Signed-off-by of the public identity")
            for pattern in forbidden:
                if pattern.search(message):
                    findings.append(f"message  {sha[:10]} matches a forbidden pattern ({pattern.pattern[:20]}…)")
    else:
        identities = {(an, ae) for _, an, ae, _, _, _ in commits(repo)} | {(cn, ce) for *_, cn, ce, _ in commits(repo)}
        for name, address in sorted(identities):
            print(f"info     identity in history: {name[:1]}*** <{mask('email', address)}>")
    return findings


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--repo", type=Path, default=ROOT, help="repository or bare repository to audit")
    parser.add_argument("--public", type=Path, metavar="CONFIG", help="export settings: also check paths, identity, messages")
    parser.add_argument("--allow", type=Path, default=DEFAULT_ALLOW)
    args = parser.parse_args(argv)
    public = json.loads(args.public.read_text(encoding="utf-8")) if args.public else None
    findings = audit(args.repo, Allow(args.allow), public)
    for finding in findings:
        print(finding)
    commit_count = git(args.repo, "rev-list", "--all", "--count").strip()
    print(f"audit-history: {commit_count} commits, {len(findings)} finding(s)")
    return 1 if findings else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
