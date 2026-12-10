#!/usr/bin/env python3
r"""Obsidian vault helper for Kovan.

The project vault is the `kovan-vault/` folder at the repository root (open that
folder as a vault in the Obsidian app; Obsidian keeps its own settings in
`kovan-vault/.obsidian/`, which this helper ignores). Every project document — design docs,
roadmap, ADRs, runbooks, reference maps, domain hubs, work logs — lives there
and is cross-linked with [[wikilinks]] so the Graph view shows the project map.

This helper lets agents (and the lead) read LESS and know MORE:
resolve wikilinks, print one section or one ^block instead of a whole file,
summarise a note's one-hop neighbourhood, query notes by frontmatter
properties and validate the link graph.

Usage (from the repository root, Python 3.9+, stdlib only):
    python3 scripts/vault.py <command> [args]

Commands:
    home                         HOME note properties + outline (vault entry point)
    ls [filters]                 List notes; filters: --type --project --domain --tag --status
    outline NOTE                 Headings with line numbers
    section NOTE#Heading         Print one section incl. sub-sections
                                 (also: section NOTE "Heading", section NOTE#^block-id)
    props NOTE                   Frontmatter properties
    links NOTE                   Outgoing links (resolved / unresolved)
    backlinks NOTE               Notes linking to NOTE, with the linking line
    context NOTE [--depth N]     Props + outline + one-line summary of every neighbour
    search REGEX [filters]       Case-insensitive regex search, grouped by note
    todos [NOTE] [--match RE]    Open "- [ ]" items grouped by note
                                 (--match "REVIEW NEEDED" → review items only;
                                  --match "\*\*F\d" → open roadmap work packages)
    check [--strict] [FILES..]   Broken links/anchors/blocks, duplicate names,
                                 missing frontmatter, orphans. Exit 1 on errors.
    stats                        Note counts by type / project / status

NOTE may be a basename (`backend-map`), an alias, a
vault-relative path (`references/backend-map.md`) or a full [[wikilink]].
Vault root: --vault PATH, env KOVAN_VAULT, or auto-detected `kovan-vault/`
(searched from the current directory upwards; also works from inside the vault).
"""

from __future__ import annotations

import argparse
import os
import re
import sys
from collections import defaultdict
from pathlib import Path
from urllib.parse import unquote

DEFAULT_VAULT = "kovan-vault"
SKIP_DIRS = {".obsidian", ".trash", ".git", "node_modules"}  # .obsidian = Obsidian app config inside the vault
TEMPLATE_DIRS = {"_templates"}
FENCE_RE = re.compile(r"^\s*(```|~~~)")
INLINE_CODE_RE = re.compile(r"`[^`\n]*`")
COMMENT_RE = re.compile(r"%%.*?%%", re.S)
HEADING_RE = re.compile(r"^(#{1,6})\s+(.*?)\s*#*\s*$")
WIKILINK_RE = re.compile(r"(!?)\[\[([^\[\]\n]+?)\]\]")
MDLINK_RE = re.compile(r"(?<!!)\[(?:[^\]\[]|\[[^\]]*\])*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)")
BLOCK_ID_RE = re.compile(r"(?:^|\s)\^([A-Za-z0-9-]+)\s*$")
TASK_RE = re.compile(r"^\s*[-*]\s+\[ \]\s+(.*)$")
ANCHOR_STRIP_RE = re.compile(r"[#|^:\[\]]|%%")


# --------------------------------------------------------------------------- vault

def find_vault(explicit: str | None) -> Path:
    if explicit:
        p = Path(explicit).expanduser().resolve()
        if not p.is_dir():
            sys.exit(f"vault not found: {p}")
        return p
    env = os.environ.get("KOVAN_VAULT")
    if env:
        return find_vault(env)
    cwd = Path.cwd().resolve()
    for p in [cwd, *cwd.parents]:
        if p.name == DEFAULT_VAULT:
            return p  # already inside the vault
        cand = p / DEFAULT_VAULT
        if cand.is_dir():
            return cand
    for p in [cwd, *cwd.parents]:  # any other Obsidian vault we are standing in
        if (p / ".obsidian").is_dir() and any(p.rglob("*.md")):
            return p
    sys.exit(f"No vault found. Run from the repository root (expects ./{DEFAULT_VAULT}/) or pass --vault.")


def norm(text: str) -> str:
    return re.sub(r"\s+", " ", text).strip().lower()


def norm_anchor(text: str) -> str:
    return norm(ANCHOR_STRIP_RE.sub(" ", text))


class Note:
    def __init__(self, vault: Path, path: Path):
        self.vault = vault
        self.path = path
        self.rel = path.relative_to(vault).as_posix()
        self.name = path.stem
        self.text = path.read_text(encoding="utf-8", errors="replace")
        self.lines = self.text.splitlines()
        self.props, self.body_start = parse_frontmatter(self.lines)
        self.is_template = bool(TEMPLATE_DIRS.intersection(Path(self.rel).parts))
        self._headings: list[tuple[int, int, str]] | None = None
        self._blocks: dict[str, int] | None = None
        self._links: list[dict] | None = None

    # -- structure ---------------------------------------------------------
    def code_mask(self) -> list[bool]:
        mask, in_fence = [], False
        for i, line in enumerate(self.lines):
            if i < self.body_start:
                mask.append(True)
                continue
            if FENCE_RE.match(line):
                mask.append(True)
                in_fence = not in_fence
                continue
            mask.append(in_fence)
        return mask

    @property
    def headings(self) -> list[tuple[int, int, str]]:
        if self._headings is None:
            out, mask = [], self.code_mask()
            for i, line in enumerate(self.lines):
                if mask[i]:
                    continue
                m = HEADING_RE.match(line)
                if m:
                    out.append((i, len(m.group(1)), m.group(2)))
            self._headings = out
        return self._headings

    @property
    def blocks(self) -> dict[str, int]:
        if self._blocks is None:
            out, mask = {}, self.code_mask()
            for i, line in enumerate(self.lines):
                if mask[i]:
                    continue
                m = BLOCK_ID_RE.search(line)
                if m:
                    out[m.group(1)] = i
            self._blocks = out
        return self._blocks

    @property
    def links(self) -> list[dict]:
        if self._links is None:
            out, mask = [], self.code_mask()
            # frontmatter links count too (Obsidian properties show in graph/backlinks)
            for i in range(self.body_start):
                for m in WIKILINK_RE.finditer(self.lines[i]):
                    out.append(parse_wikilink(m, i, embed=False))
            for i, line in enumerate(self.lines):
                if mask[i]:
                    continue
                clean = COMMENT_RE.sub("", INLINE_CODE_RE.sub("", line))
                for m in WIKILINK_RE.finditer(clean):
                    out.append(parse_wikilink(m, i, embed=bool(m.group(1))))
                for m in MDLINK_RE.finditer(clean):
                    target = m.group(1)
                    if re.match(r"^[a-z][a-z0-9+.-]*:", target):
                        continue  # external URL / mailto / obsidian:// — not checked
                    file_part, _, anchor = target.partition("#")
                    out.append({"kind": "md", "target": unquote(file_part), "anchor": unquote(anchor),
                                "line": i, "raw": m.group(0), "embed": False})
            self._links = out
        return self._links

    def title(self) -> str:
        if self.props.get("title"):
            return str(self.props["title"])
        for _, lvl, text in self.headings:
            if lvl == 1:
                return text
        return self.name

    def summary(self, width: int = 110) -> str:
        if self.props.get("description"):
            s = str(self.props["description"])
        else:
            mask, s = self.code_mask(), ""
            for i, line in enumerate(self.lines):
                if mask[i] or not line.strip() or HEADING_RE.match(line) or line.lstrip().startswith(("|", ">", "---", "```")):
                    continue
                s = line.strip()
                break
        s = re.sub(r"\s+", " ", s)
        return s if len(s) <= width else s[: width - 1] + "…"

    def badge(self) -> str:
        bits = [str(self.props.get(k)) for k in ("type", "project", "status") if self.props.get(k)]
        return " · ".join(bits) if bits else "no-props"


def parse_wikilink(m: re.Match, line: int, embed: bool) -> dict:
    inner = m.group(2).replace("\\|", "|")
    target_part, _, alias = inner.partition("|")
    target, _, anchor = target_part.partition("#")
    return {"kind": "wiki", "target": target.strip(), "anchor": anchor.strip(), "alias": alias.strip(),
            "line": line, "raw": m.group(0), "embed": embed}


def parse_frontmatter(lines: list[str]) -> tuple[dict, int]:
    if not lines or lines[0].strip() != "---":
        return {}, 0
    props: dict = {}
    key = None
    for i in range(1, len(lines)):
        line = lines[i]
        if line.strip() == "---":
            return props, i + 1
        if re.match(r"^\s+-\s+", line) and key:
            props.setdefault(key, [])
            if not isinstance(props[key], list):
                props[key] = [props[key]] if props[key] else []
            props[key].append(unquote_yaml(re.sub(r"^\s+-\s+", "", line)))
            continue
        m = re.match(r"^([A-Za-z0-9_-]+):\s*(.*)$", line)
        if m:
            key, val = m.group(1), m.group(2).strip()
            if val.startswith("[") and val.endswith("]"):
                props[key] = [unquote_yaml(v) for v in split_inline_list(val[1:-1])]
            else:
                props[key] = unquote_yaml(val) if val else []
    return {}, 0  # unterminated frontmatter → treat as none


def split_inline_list(s: str) -> list[str]:
    items, buf, depth, quote = [], "", 0, None
    for ch in s:
        if quote:
            buf += ch
            if ch == quote:
                quote = None
            continue
        if ch in "\"'":
            quote = ch
            buf += ch
        elif ch == "[":
            depth += 1
            buf += ch
        elif ch == "]":
            depth -= 1
            buf += ch
        elif ch == "," and depth == 0:
            items.append(buf.strip())
            buf = ""
        else:
            buf += ch
    if buf.strip():
        items.append(buf.strip())
    return items


def unquote_yaml(v: str) -> str:
    v = v.strip()
    if len(v) >= 2 and v[0] == v[-1] and v[0] in "\"'":
        return v[1:-1]
    return v


class Vault:
    def __init__(self, root: Path):
        self.root = root
        self.notes: list[Note] = []
        self.attachments: dict[str, list[Path]] = defaultdict(list)
        for dirpath, dirnames, filenames in os.walk(root):
            dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS and not d.startswith("."))
            for fn in sorted(filenames):
                p = Path(dirpath) / fn
                if fn.endswith(".md"):
                    self.notes.append(Note(root, p))
                elif not fn.startswith("."):
                    self.attachments[fn.lower()].append(p)
        self.by_name: dict[str, list[Note]] = defaultdict(list)
        self.by_alias: dict[str, list[Note]] = defaultdict(list)
        self.by_rel: dict[str, Note] = {}
        for n in self.notes:
            self.by_name[n.name.lower()].append(n)
            self.by_rel[n.rel.lower()] = n
            self.by_rel[n.rel[:-3].lower()] = n
            aliases = n.props.get("aliases") or []
            for a in aliases if isinstance(aliases, list) else [aliases]:
                if a:
                    self.by_alias[str(a).lower()].append(n)

    def resolve(self, target: str, source: Note | None = None) -> Note | None:
        t = target.strip()
        if t.startswith("[[") and t.endswith("]]"):
            t = t[2:-2].split("|")[0].split("#")[0]
        if not t:
            return source
        key = t.lower()
        if key.endswith(".md"):
            key_noext = key[:-3]
        else:
            key_noext = key
        if "/" in key_noext:
            if source is not None:
                rel = (source.path.parent / unquote(t)).resolve()
                try:
                    relkey = rel.relative_to(self.root).as_posix().lower()
                    if relkey in self.by_rel or relkey + ".md" in self.by_rel:
                        return self.by_rel.get(relkey) or self.by_rel.get(relkey + ".md")
                except ValueError:
                    pass
            hit = self.by_rel.get(key_noext) or self.by_rel.get(key)
            if hit:
                return hit
            key_noext = key_noext.rsplit("/", 1)[-1]
        cands = self.by_name.get(key_noext) or self.by_alias.get(key_noext.replace("-", " ")) or self.by_alias.get(t.lower())
        if cands:
            if source is not None and len(cands) > 1:
                same_dir = [c for c in cands if c.path.parent == source.path.parent]
                if same_dir:
                    return same_dir[0]
            return cands[0]
        return None

    def is_attachment(self, target: str, source: Note) -> bool:
        name = Path(unquote(target)).name.lower()
        if not Path(name).suffix or name.endswith(".md"):
            return False
        if name in self.attachments:
            return True
        return (source.path.parent / unquote(target)).exists()

    def get(self, spec: str) -> tuple[Note, str]:
        """Return (note, anchor) for 'name', 'name#Heading', '[[name#^id]]'."""
        s = spec.strip()
        if s.startswith("[[") and s.endswith("]]"):
            s = s[2:-2].split("|")[0]
        name, _, anchor = s.partition("#")
        note = self.resolve(name)
        if note is None:
            close = [n.name for n in self.notes if name.lower() in n.name.lower()][:8]
            hint = f" Did you mean: {', '.join(close)}" if close else ""
            sys.exit(f"note not found: {name}.{hint}")
        return note, anchor

    def backlinks(self, note: Note) -> list[tuple[Note, dict]]:
        out, seen = [], set()
        for n in self.notes:
            if n is note:
                continue
            for link in n.links:
                if link["kind"] == "md" and not link["target"]:
                    continue
                if (n.rel, link["line"]) in seen:
                    continue
                if self.resolve(link["target"], n) is note:
                    seen.add((n.rel, link["line"]))
                    out.append((n, link))
        return out


# --------------------------------------------------------------------------- sections

def section_range(note: Note, heading: str) -> tuple[int, int] | None:
    parts = [p for p in heading.split("#") if p.strip()]
    want = norm_anchor(parts[-1]) if parts else ""
    hs = note.headings
    for idx, (line, lvl, text) in enumerate(hs):
        if norm_anchor(text) == want:
            end = len(note.lines)
            for line2, lvl2, _ in hs[idx + 1:]:
                if lvl2 <= lvl:
                    end = line2
                    break
            return line, end
    # fallback: prefix match (e.g. "8" → "8. Rezervasyon")
    for idx, (line, lvl, text) in enumerate(hs):
        if norm_anchor(text).startswith(want) and want:
            end = len(note.lines)
            for line2, lvl2, _ in hs[idx + 1:]:
                if lvl2 <= lvl:
                    end = line2
                    break
            return line, end
    return None


def block_range(note: Note, block_id: str) -> tuple[int, int] | None:
    i = note.blocks.get(block_id)
    if i is None:
        return None
    line = note.lines[i]
    if line.strip() == f"^{block_id}":  # standalone id → previous block
        j = i - 1
        while j >= 0 and not note.lines[j].strip():
            j -= 1
        k = j
        while k > 0 and note.lines[k - 1].strip():
            k -= 1
        return k, i + 1
    if line.lstrip().startswith("|"):  # table row → header + row
        k = i
        while k > 0 and note.lines[k - 1].lstrip().startswith("|"):
            k -= 1
        return (k, i + 1) if k + 2 > i else (k, k + 2, i)  # type: ignore[return-value]
    return i, i + 1


def print_range(note: Note, rng, label: str) -> None:
    if len(rng) == 3:  # table header + row
        k, hdr_end, row = rng
        print(f"<!-- vault: {note.rel} L{k + 1}-L{hdr_end} + L{row + 1} ({label}) -->")
        print("\n".join(note.lines[k:hdr_end]))
        print(note.lines[row])
        return
    start, end = rng
    print(f"<!-- vault: {note.rel} L{start + 1}-L{end} ({label}) -->")
    print("\n".join(note.lines[start:end]).rstrip())


# --------------------------------------------------------------------------- commands

def matches_filters(n: Note, a) -> bool:
    def has(key, want):
        if not want:
            return True
        v = n.props.get(key)
        vals = v if isinstance(v, list) else [v]
        return any(str(x).lower() == want.lower() for x in vals if x is not None)

    if not has("type", a.type) or not has("project", a.project) or not has("status", a.status):
        return False
    if a.domain and not has("domains", a.domain) and not has("domain", a.domain):
        return False
    if a.tag:
        tags = n.props.get("tags") or []
        tags = tags if isinstance(tags, list) else [tags]
        body_tags = set(re.findall(r"(?<![\w/])#([\w/-]+)", n.text))
        want = a.tag.lstrip("#").lower()
        if not any(str(t).lower().lstrip("#") == want or str(t).lower().startswith(want + "/") for t in tags) \
                and not any(t.lower() == want or t.lower().startswith(want + "/") for t in body_tags):
            return False
    return True


def cmd_ls(v: Vault, a) -> int:
    rows = [n for n in v.notes if not n.is_template and matches_filters(n, a)]
    for n in rows:
        print(f"{n.rel:<48} {n.badge():<40} {n.title()}")
    print(f"-- {len(rows)} note(s)")
    return 0


def cmd_outline(v: Vault, a) -> int:
    note, _ = v.get(a.note)
    print(f"{note.rel} — {note.title()} [{note.badge()}]")
    for line, lvl, text in note.headings:
        if lvl <= a.max_level:
            print(f"L{line + 1:<5} {'  ' * (lvl - 1)}{'#' * lvl} {text}")
    return 0


def cmd_section(v: Vault, a) -> int:
    note, anchor = v.get(a.note)
    if a.heading:
        anchor = a.heading
    if not anchor:
        sys.exit("section needs NOTE#Heading, NOTE#^block-id or NOTE \"Heading\"")
    if anchor.startswith("^"):
        rng = block_range(note, anchor[1:])
        if rng is None:
            sys.exit(f"block ^{anchor[1:]} not found in {note.rel}")
        print_range(note, rng, anchor)
        return 0
    rng = section_range(note, anchor)
    if rng is None:
        print(f"heading '{anchor}' not found in {note.rel}. Headings:", file=sys.stderr)
        for line, lvl, text in note.headings:
            print(f"  {'#' * lvl} {text}", file=sys.stderr)
        return 1
    print_range(note, rng, anchor)
    return 0


def cmd_props(v: Vault, a) -> int:
    note, _ = v.get(a.note)
    print(f"{note.rel}")
    if not note.props:
        print("  (no frontmatter)")
    for k, val in note.props.items():
        print(f"  {k}: {val}")
    return 0


def cmd_links(v: Vault, a) -> int:
    note, _ = v.get(a.note)
    seen = set()
    for link in note.links:
        if link["kind"] == "md" and not link["target"]:
            continue
        target = v.resolve(link["target"], note)
        anchor = f"#{link['anchor']}" if link["anchor"] else ""
        key = (target.rel if target else link["target"], anchor)
        if key in seen:
            continue
        seen.add(key)
        if target:
            print(f"  → {target.name}{anchor:<30} [{target.badge()}] {target.rel}")
        elif v.is_attachment(link["target"], note):
            print(f"  → {link['target']} (attachment)")
        else:
            print(f"  ✗ {link['target']}{anchor} (UNRESOLVED, L{link['line'] + 1})")
    return 0


def cmd_backlinks(v: Vault, a) -> int:
    note, _ = v.get(a.note)
    bl = v.backlinks(note)
    for n, link in bl:
        line = n.lines[link["line"]].strip()
        print(f"  ← {n.name} L{link['line'] + 1}: {line[:140]}")
    print(f"-- {len(bl)} backlink(s) to {note.name}")
    return 0


def neighbours(v: Vault, note: Note) -> tuple[list[Note], list[Note], list[str]]:
    out, unresolved = [], []
    for link in note.links:
        if link["kind"] == "md" and not link["target"]:
            continue
        t = v.resolve(link["target"], note)
        if t is None:
            if not v.is_attachment(link["target"], note):
                unresolved.append(link["target"])
        elif t is not note and t not in out:
            out.append(t)
    back = []
    for n, _ in v.backlinks(note):
        if n not in back:
            back.append(n)
    return out, back, sorted(set(unresolved))


def cmd_context(v: Vault, a) -> int:
    note, _ = v.get(a.note)
    print(f"══ {note.name} — {note.title()}  ({note.rel})")
    for k, val in note.props.items():
        if k not in ("title",):
            print(f"   {k}: {val}")
    print("── outline")
    for line, lvl, text in note.headings:
        if lvl <= 3:
            print(f"   L{line + 1:<5}{'  ' * (lvl - 1)}{text}")
    frontier, visited = [note], {note.rel}
    for depth in range(1, a.depth + 1):
        nxt = []
        for cur in frontier:
            out, back, unresolved = neighbours(v, cur)
            label = "" if cur is note else f" (via {cur.name})"
            if out:
                print(f"── outgoing{label} [depth {depth}]")
                for t in out:
                    print(f"   → {t.name:<34} [{t.badge()}] {t.summary()}")
            if back:
                print(f"── backlinks{label} [depth {depth}]")
                for t in back:
                    print(f"   ← {t.name:<34} [{t.badge()}] {t.summary()}")
            if unresolved:
                print(f"── unresolved{label}: {', '.join(unresolved)}")
            for t in out + back:
                if t.rel not in visited:
                    visited.add(t.rel)
                    nxt.append(t)
        frontier = nxt
    return 0


def cmd_search(v: Vault, a) -> int:
    rx = re.compile(a.pattern, re.I)
    total = 0
    for n in v.notes:
        if not matches_filters(n, a):
            continue
        hits = [(i, line) for i, line in enumerate(n.lines) if rx.search(line)]
        if not hits:
            continue
        print(f"== {n.rel} [{n.badge()}]")
        for i, line in hits[: a.limit]:
            # nearest heading for orientation
            head = ""
            for hl, _, ht in n.headings:
                if hl <= i:
                    head = ht
                else:
                    break
            print(f"   L{i + 1:<5} {('§ ' + head + ' │ ') if head else ''}{line.strip()[:160]}")
        if len(hits) > a.limit:
            print(f"   … {len(hits) - a.limit} more")
        total += len(hits)
    print(f"-- {total} match(es)")
    return 0


def cmd_todos(v: Vault, a) -> int:
    notes = [v.get(a.note)[0]] if a.note else v.notes
    total = 0
    for n in notes:
        if n.is_template:
            continue
        mask = n.code_mask()
        rx = re.compile(a.match, re.I) if a.match else None
        items = [(i, m.group(1)) for i, line in enumerate(n.lines)
                 if not mask[i] and (m := TASK_RE.match(line)) and (rx is None or rx.search(m.group(1)))]
        if items:
            print(f"== {n.rel}")
            for i, t in items:
                print(f"   L{i + 1:<5} [ ] {t.strip()[:160]}")
            total += len(items)
    print(f"-- {total} open item(s)")
    return 0


def cmd_stats(v: Vault, a) -> int:
    for key in ("type", "project", "status"):
        counts: dict[str, int] = defaultdict(int)
        for n in v.notes:
            if n.is_template:
                continue
            val = n.props.get(key) or "—"
            counts[str(val)] += 1
        print(f"{key}: " + ", ".join(f"{k}={c}" for k, c in sorted(counts.items())))
    links = sum(len(n.links) for n in v.notes)
    print(f"notes={sum(1 for n in v.notes if not n.is_template)} templates={sum(1 for n in v.notes if n.is_template)} links={links} attachments={sum(len(x) for x in v.attachments.values())}")
    return 0


def cmd_home(v: Vault, a) -> int:
    for cand in ("HOME", "home", "index"):
        n = v.resolve(cand)
        if n:
            a.note, a.depth = n.name, 1
            return cmd_context(v, a)
    print("No HOME note yet — run /init-references to bootstrap the vault.")
    return 1


def cmd_check(v: Vault, a) -> int:
    errors, warnings = [], []
    scope = v.notes
    if a.files:
        wanted = {Path(f).resolve() for f in a.files}
        scope = [n for n in v.notes if n.path.resolve() in wanted]
    for name, notes in v.by_name.items():
        real = [n for n in notes if not n.is_template]
        if len(real) > 1:
            errors.append(f"duplicate note name '{name}': " + ", ".join(n.rel for n in real))
    inbound: dict[str, int] = defaultdict(int)
    for n in v.notes:
        for link in n.links:
            if link["kind"] == "md" and not link["target"]:
                continue
            t = v.resolve(link["target"], n)
            if t is not None and t is not n:
                inbound[t.rel] += 1
    for n in scope:
        if n.is_template:
            continue
        if not n.props:
            (errors if a.strict else warnings).append(f"{n.rel}: no frontmatter (type/status/updated expected)")
        elif not n.props.get("type"):
            warnings.append(f"{n.rel}: frontmatter has no 'type'")
        outgoing = 0
        for link in n.links:
            loc = f"{n.rel}:{link['line'] + 1}"
            if link["kind"] == "md":
                if not link["target"]:
                    if link["anchor"] and section_range(n, link["anchor"]) is None:
                        errors.append(f"{loc}: missing heading '#{link['anchor']}'")
                    continue
                dest = (n.path.parent / link["target"]).resolve()
                if not dest.exists():
                    errors.append(f"{loc}: markdown link target missing '{link['target']}'")
                elif dest.suffix == ".md":
                    outgoing += 1
                continue
            target = v.resolve(link["target"], n)
            if target is None:
                if v.is_attachment(link["target"], n):
                    continue
                if a.ignore_missing and re.search(a.ignore_missing, link["target"]):
                    continue  # a note this copy of the vault does not carry (see --ignore-missing)
                errors.append(f"{loc}: unresolved link {link['raw']}")
                continue
            outgoing += 1
            anc = link["anchor"]
            if anc:
                if anc.startswith("^"):
                    if anc[1:] not in target.blocks:
                        errors.append(f"{loc}: block '{anc}' not found in {target.rel}")
                elif section_range(target, anc) is None:
                    errors.append(f"{loc}: heading '#{anc}' not found in {target.rel}")
        if outgoing == 0 and inbound.get(n.rel, 0) == 0:
            warnings.append(f"{n.rel}: orphan note (no links in or out — invisible in Graph)")
    for w in warnings:
        print(f"WARN  {w}")
    for e in errors:
        print(f"ERROR {e}")
    print(f"Checked {len(scope)} note(s) in {v.root} — {len(errors)} error(s), {len(warnings)} warning(s).")
    return 1 if errors else 0


# --------------------------------------------------------------------------- main

def main(argv: list[str]) -> int:
    p = argparse.ArgumentParser(prog="vault.py", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--vault", help=f"vault root (default: ./{DEFAULT_VAULT})")
    sub = p.add_subparsers(dest="cmd", required=True)

    def filters(sp):
        sp.add_argument("--type")
        sp.add_argument("--project")
        sp.add_argument("--domain")
        sp.add_argument("--tag")
        sp.add_argument("--status")

    sp = sub.add_parser("home"); sp.set_defaults(fn=cmd_home)
    sp = sub.add_parser("ls"); filters(sp); sp.set_defaults(fn=cmd_ls)
    sp = sub.add_parser("outline"); sp.add_argument("note"); sp.add_argument("--max-level", type=int, default=6); sp.set_defaults(fn=cmd_outline)
    sp = sub.add_parser("section"); sp.add_argument("note"); sp.add_argument("heading", nargs="?"); sp.set_defaults(fn=cmd_section)
    sp = sub.add_parser("props"); sp.add_argument("note"); sp.set_defaults(fn=cmd_props)
    sp = sub.add_parser("links"); sp.add_argument("note"); sp.set_defaults(fn=cmd_links)
    sp = sub.add_parser("backlinks"); sp.add_argument("note"); sp.set_defaults(fn=cmd_backlinks)
    sp = sub.add_parser("context"); sp.add_argument("note"); sp.add_argument("--depth", type=int, default=1); sp.set_defaults(fn=cmd_context)
    sp = sub.add_parser("search"); sp.add_argument("pattern"); sp.add_argument("--limit", type=int, default=12); filters(sp); sp.set_defaults(fn=cmd_search)
    sp = sub.add_parser("todos"); sp.add_argument("note", nargs="?"); sp.add_argument("--match"); sp.set_defaults(fn=cmd_todos)
    sp = sub.add_parser("check"); sp.add_argument("--strict", action="store_true")
    sp.add_argument("--ignore-missing", metavar="REGEX",
                    help="links to missing notes whose name matches REGEX are not errors (a vault copy that leaves some notes out)")
    sp.add_argument("files", nargs="*"); sp.set_defaults(fn=cmd_check)
    sp = sub.add_parser("stats"); sp.set_defaults(fn=cmd_stats)

    a = p.parse_args(argv)
    v = Vault(find_vault(a.vault))
    return a.fn(v, a)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
