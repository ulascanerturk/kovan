#!/usr/bin/env python3
"""Turns raw hook recordings (scripts/hook-recorder.sh) into scrubbed contract fixtures.

    scrub-hook-fixtures.py --agent claude-code|codex --version X.Y.Z --raw DIR --out DIR
                           [--home DIR] [--project DIR]

The structure, field names and value types of every payload are kept; what identifies the user or the
session is replaced:

- session, turn, tool-use and prompt ids → stable placeholders (also inside paths such as transcript_path);
- the recording project → /Users/kovan/project, the home directory → /Users/kovan, the login name → kovan
  (also where a CLI spells a path as a directory name, every other character a dash: `-Users-kovan-project`);
- e-mail addresses → kovan@example.com;
- prompts, assistant messages, tool output and file contents → short placeholders.

One fixture is kept per event and variant (the session source, the notification type, the tool name, the
end reason), the first one seen; of the status line the first and the last. A tool call whose command spans
several lines is a variant of its own (`<tool>_multiline`), so that such a request is always among the fixtures. The fixture of the first
variant of an event is `<Event>.json`, the others `<Event>.<variant>.json`. SOURCE.txt records the CLI
version, the date and which installed events never arrived. Stops with an error if anything from the
home directory, the login name or an e-mail address is left in the output.
"""

from __future__ import annotations

import argparse
import datetime
import getpass
import json
import os
import re
import sys
from pathlib import Path

INSTALLED = {
    "claude-code": [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
        "PermissionRequest", "Notification", "Stop", "StopFailure", "SessionEnd", "StatusLine",
    ],
    "codex": [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest",
        "PreCompact", "Stop", "SessionEnd",
    ],
}

ID_KEYS = {
    "session_id": "00000000-0000-4000-8000-0000000000{:02d}",
    "turn_id": "turn-{:02d}",
    "tool_use_id": "toolu-{:02d}",
    "prompt_id": "prompt-{:02d}",
    "agent_id": "agent-{:02d}",
}
# Free text written by the user or the model.
TEXT_KEYS = {"prompt": "<istem>", "last_assistant_message": "<asistan yanıtı>", "custom_instructions": "<talimat>"}
# Inside tool_input: file contents and edits.
CONTENT_KEYS = {"content", "new_string", "old_string", "edits", "new_source", "patch", "input"}
VARIANT_KEYS = {
    "SessionStart": "source",
    "Notification": "notification_type",
    "PreToolUse": "tool_name",
    "PostToolUse": "tool_name",
    "PostToolUseFailure": "tool_name",
    "PermissionRequest": "tool_name",
    "SessionEnd": "reason",
}
EMAIL = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")


def slug(path: str) -> str:
    """A path as a CLI writes it into a directory name: every character but letters and digits is a dash."""
    return re.sub(r"[^A-Za-z0-9]", "-", path)


def variants(path: str) -> set[str]:
    """The spellings of a path a CLI may report: as given, normalised (no `//`) and resolved (`/private/var`)."""
    return {path, os.path.normpath(path), os.path.realpath(path)}


class Scrubber:
    def __init__(self, home: str, project: str | None) -> None:
        self.ids: dict[str, dict[str, str]] = {key: {} for key in ID_KEYS}
        self.login = getpass.getuser()
        pairs: list[tuple[str, str]] = []
        self.project_paths = variants(project) if project else set()
        self.home_paths = variants(home)
        for path in self.project_paths:
            pairs.append((path, "/Users/kovan/project"))
            pairs.append((slug(path), slug("/Users/kovan/project")))
        for path in self.home_paths:
            pairs.append((path, "/Users/kovan"))
            pairs.append((slug(path), slug("/Users/kovan")))
        # Longest first, so the project wins over the home directory that contains it.
        self.paths = sorted(pairs, key=lambda pair: len(pair[0]), reverse=True)

    def placeholder(self, key: str, value: str) -> str:
        seen = self.ids[key]
        if value not in seen:
            seen[value] = ID_KEYS[key].format(len(seen) + 1)
        return seen[value]

    def collect(self, value: object) -> None:
        """Registers every id first, so that paths containing an id are rewritten consistently."""
        if isinstance(value, dict):
            for key, item in value.items():
                if key in ID_KEYS and isinstance(item, str) and item:
                    self.placeholder(key, item)
                self.collect(item)
        elif isinstance(value, list):
            for item in value:
                self.collect(item)

    def text(self, value: str) -> str:
        for original, replacement in self.paths:
            value = value.replace(original, replacement)
        for key in ID_KEYS:
            for original, replacement in self.ids[key].items():
                value = value.replace(original, replacement)
        value = EMAIL.sub("kovan@example.com", value)
        if len(self.login) > 2:
            value = re.sub(rf"\b{re.escape(self.login)}\b", "kovan", value)
        return value

    def scrub(self, value: object, key: str | None = None, inside: str | None = None) -> object:
        if isinstance(value, dict):
            return {k: self.scrub(v, k, key if inside is None else inside) for k, v in value.items()}
        if isinstance(value, list):
            return [self.scrub(item, key, inside) for item in value]
        if not isinstance(value, str):
            return value
        if key in ID_KEYS and value:
            return self.placeholder(key, value)
        if inside is None and key in TEXT_KEYS:
            return TEXT_KEYS[key]
        if inside == "tool_response":
            return "<çıktı>" if value else value
        if inside == "tool_input" and key in CONTENT_KEYS:
            return "<içerik>"
        return self.text(value)


def read_raw(raw: Path) -> list[tuple[str, dict]]:
    records = []
    for path in sorted(raw.glob("*.json"), key=lambda p: (p.stat().st_mtime, p.name)):
        parts = path.name.split(".")
        event = parts[-2] if len(parts) >= 5 else "unknown"
        try:
            payload = json.loads(path.read_text(encoding="utf-8"))
        except (ValueError, UnicodeDecodeError):
            print(f"  skipped (not JSON): {path.name}", file=sys.stderr)
            continue
        if isinstance(payload, dict):
            records.append((event, payload))
    return records


def choose(records: list[tuple[str, dict]]) -> dict[str, dict]:
    chosen: dict[str, dict] = {}
    first_variant: dict[str, str] = {}
    status_lines = [payload for event, payload in records if event == "StatusLine"]
    if status_lines:
        chosen["StatusLine.early"] = status_lines[0]
        chosen["StatusLine"] = status_lines[-1]
    for event, payload in records:
        if event == "StatusLine":
            continue
        variant = str(payload.get(VARIANT_KEYS.get(event, ""), "") or "")
        tool_input = payload.get("tool_input")
        command = tool_input.get("command") if isinstance(tool_input, dict) else None
        if event in ("PreToolUse", "PermissionRequest") and isinstance(command, str) and "\n" in command.strip():
            variant += "_multiline"
        variant = re.sub(r"[^A-Za-z0-9_-]", "_", variant)
        if event not in first_variant:
            first_variant[event] = variant
            chosen[event] = payload
        elif variant != first_variant[event]:
            chosen.setdefault(f"{event}.{variant or 'other'}", payload)
    return chosen


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--agent", required=True, choices=sorted(INSTALLED))
    parser.add_argument("--version", required=True)
    parser.add_argument("--raw", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--home", default=str(Path.home()))
    parser.add_argument("--project")
    args = parser.parse_args()

    records = read_raw(args.raw)
    if not records:
        print(f"error: no recorded payloads in {args.raw}", file=sys.stderr)
        return 1
    scrubber = Scrubber(args.home, args.project)
    for _, payload in records:
        scrubber.collect(payload)
    chosen = choose(records)

    args.out.mkdir(parents=True, exist_ok=False)
    leaks = sorted(scrubber.home_paths | scrubber.project_paths)
    leaks += sorted({slug(path) for path in scrubber.home_paths | scrubber.project_paths})
    for name, payload in sorted(chosen.items()):
        text = json.dumps(scrubber.scrub(payload), ensure_ascii=False, indent=2) + "\n"
        problems = [leak for leak in leaks if leak and leak in text]
        if EMAIL.search(text.replace("kovan@example.com", "")):
            problems.append("e-mail address")
        if len(scrubber.login) > 2 and re.search(rf"\b{re.escape(scrubber.login)}\b", text) and scrubber.login != "kovan":
            problems.append("login name")
        if problems:
            print(f"error: {name}.json still contains {', '.join(problems)}", file=sys.stderr)
            return 1
        (args.out / f"{name}.json").write_text(text, encoding="utf-8")

    seen = sorted({event for event, _ in records})
    missing = [event for event in INSTALLED[args.agent] if event not in seen]
    counts = ", ".join(f"{event} ×{sum(1 for e, _ in records if e == event)}" for event in seen)
    today = datetime.date.today().isoformat()
    (args.out / "SOURCE.txt").write_text(
        f"Recorded from a running {args.agent} {args.version} on {today} with scripts/record-hook-fixtures.sh\n"
        "and scrubbed with scripts/scrub-hook-fixtures.py (ids, paths, login, e-mail addresses, prompts,\n"
        "assistant messages, tool output and file contents replaced). The hooks printed no decision.\n"
        f"Received: {counts}.\n"
        f"Installed but never received: {', '.join(missing) if missing else 'none'}.\n",
        encoding="utf-8",
    )
    print(f"{len(chosen)} fixtures → {args.out}")
    print(f"received: {counts}")
    print(f"installed but never received: {', '.join(missing) if missing else 'none'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
