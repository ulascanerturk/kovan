#!/usr/bin/env python3
"""Measures a release build of Kovan and judges the numbers (ADR-0037).

    perf.py measure --app <Kovan binary> [--runs 5] [--json FILE]
        Measures one build and compares it with the targets (NFR-01 … NFR-07).
    perf.py gate --base <binary> --head <binary> [--relative-only] [--json FILE]
        Measures two builds in turns on this machine and fails when the second one is worse.

Use scripts/measure-nfr.sh and scripts/perf-gate.sh, which build the binaries first.

A measure regressed when it is more than 20 % worse than the base, by more than its noise floor, in two rounds
in a row; a target the gate finds missed has to be missed in both rounds as well. A target is judged only on a
quiet machine on mains power; otherwise it is reported and marked as not judged. What could not be measured is
listed as such and never counts as passed.

Exit status: 0 passed, 1 a regression or a missed target, 2 nothing could be measured.

Kovan runs with a temporary home and data directory: neither the user's shell files and CLI configuration nor
Kovan's own data are read or written. Its windows come to the front for a moment; one that is covered draws
nothing, and its frame measures are then missing. Standard library only.
"""

import argparse
import ctypes
import json
import os
import re
import shutil
import signal
import statistics
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass

REGRESSION = 0.20  # the lead's decision of 2026-12-23
QUIET_IDLE = 70.0  # percent of all cores that must be idle before a target is judged
MB = 1024 * 1024


@dataclass(frozen=True)
class Measure:
    key: str
    label: str
    unit: str
    group: str  # what has to run again to measure it
    floor: float  # a smaller difference is noise, whatever its share
    target: float | None = None
    target_stat: str = "median"
    higher_is_better: bool = False


MEASURES = [
    Measure("launch", "NFR-02 launch → first prompt (warm)", "ms", "launch", 15, 400),
    Measure("spawn", "NFR-03 new tab → running process", "ms", "launch", 3, 60),
    Measure("footprint", "NFR-05 memory per idle session", "MB", "memory", 1, 25),
    Measure("typing", "NFR-01 key → finished frame, typing", "ms", "inside", 0.5, 8, "p95"),
    Measure("fastTyping", "NFR-01 key → finished frame, key repeat", "ms", "inside", 0.5, 8, "p95"),
    Measure("ascii", "NFR-06 cat 100 MB, 80 columns ASCII", "s", "inside", 0.05, 1.5),
    Measure("ansi", "       cat 100 MB, coloured", "s", "inside", 0.05),
    Measure("utf8", "       cat 100 MB, UTF-8", "s", "inside", 0.05),
    Measure("idle", "NFR-07 CPU while idle, 10 tabs", "%", "inside", 0.5, 1),
    # The target is the pace of the display the window is on (NFR-04 names 120 Hz); 95 % of it counts as kept.
    Measure("scale", "NFR-04 main thread pace, 50 tabs, 10 printing", "% of display", "scale", 3, 95,
            higher_is_better=True),
]
GROUPS = ["launch", "memory", "inside", "scale"]


# --- Judging (pure; scripts/test-perf.py) ---------------------------------------------------------------------


def stat(samples, name="median"):
    """The median or the 95th percentile (nearest rank); None without samples."""
    if not samples:
        return None
    if name == "median":
        return statistics.median(samples)
    ordered = sorted(samples)
    return ordered[max(-(-len(ordered) * 95 // 100) - 1, 0)]


def compare(measure, base, head):
    """'ok', 'worse', 'lost' (only the base could be measured), 'new' or 'unmeasured'. Medians are compared:
    a 95th percentile of a hundred samples is five of them."""
    old, new = stat(base), stat(head)
    if new is None:
        return "unmeasured" if old is None else "lost"
    if old is None:
        return "new"
    loss = old - new if measure.higher_is_better else new - old
    return "worse" if loss > measure.floor and loss > REGRESSION * abs(old) else "ok"


def meets_target(measure, samples):
    """True, False, or None when there is no target or no sample."""
    value = stat(samples, measure.target_stat)
    if measure.target is None or value is None:
        return None
    return value >= measure.target if measure.higher_is_better else value < measure.target


def suspects(base, head, covered=()):
    """The measures that need a second round. One that is missing because the window was covered says nothing
    about the build."""
    verdicts = [(m, compare(m, base.get(m.key), head.get(m.key))) for m in MEASURES]
    return [m for m, v in verdicts if v == "worse" or (v == "lost" and m.key not in covered)]


def missed_targets(samples):
    return [m for m in MEASURES if meets_target(m, samples.get(m.key)) is False]


def busy_reason(idle_percent, on_mains):
    """Why the targets cannot be judged now; None on a quiet machine."""
    if idle_percent is None:
        return "the load of the machine is unknown"
    if idle_percent < QUIET_IDLE:
        return f"the machine is busy ({idle_percent:.0f} % idle, {QUIET_IDLE:.0f} % needed)"
    return None if on_mains else "the Mac runs on battery"


# --- Measuring ------------------------------------------------------------------------------------------------

RC = r"""
PS1='$ '
__kovan_measure() { [ -n "$MEASURE_MARK" ] && [ ! -e "$MEASURE_MARK" ] && : > "$MEASURE_MARK"; return 0; }
if [ -n "$ZSH_VERSION" ]; then precmd_functions+=(__kovan_measure); else PROMPT_COMMAND=__kovan_measure; fi
if [ -n "$MEASURE_FILL" ]; then seq 1 "$MEASURE_FILL"; echo x >> "$MEASURE_FILLED"; fi
"""


class Rusage(ctypes.Structure):
    # rusage_info_v0 of <sys/resource.h>
    _fields_ = [("uuid", ctypes.c_uint8 * 16)] + [
        (name, ctypes.c_uint64)
        for name in ("user", "system", "idle_wakeups", "interrupt_wakeups", "pageins", "wired", "resident",
                     "footprint", "start", "exit")
    ]


def footprint(pid):
    """The physical footprint in bytes, Activity Monitor's "Memory". Not the resident size: macOS compresses idle
    pages, and `ps` then shows a session as almost free."""
    info = Rusage()
    if ctypes.CDLL(None, use_errno=True).proc_pid_rusage(pid, 0, ctypes.byref(info)) != 0:
        raise OSError(ctypes.get_errno(), "proc_pid_rusage")
    return info.footprint


def write_text_files(directory, megabytes=100):
    """The files the output steps print: always the same bytes."""
    state = 0x9E3779B97F4A7C15

    def draw(limit):
        nonlocal state
        state = (state * 6364136223846793005 + 1442695040888963407) % 2**64
        return (state >> 33) % limit

    words = "değişiklik ölçüm İstanbul ığdır çalışıyor şema güncelle ─┼─ ✓ 🐝".split()

    def ascii_line():
        return "".join(chr(32 + draw(95)) for _ in range(79))

    def ansi_line():
        cells = ("".join(chr(33 + draw(94)) for _ in range(8)) for _ in range(10))
        return "".join(f"\x1b[38;5;{draw(256)}m{cell}" for cell in cells) + "\x1b[0m"

    def utf8_line():
        line = ""
        while len(line) < 70:
            line += words[draw(len(words))] + " "
        return line

    for name, make in (("ascii", ascii_line), ("ansi", ansi_line), ("utf8", utf8_line)):
        block = b""
        while len(block) < MB // 4:
            block += "".join(make() + "\n" for _ in range(200)).encode()
        with open(os.path.join(directory, name), "wb") as file:
            for _ in range(megabytes * MB // len(block) + 1):
                file.write(block)
    with open(os.path.join(directory, "scale"), "w") as file:
        file.writelines(ansi_line() + "\n" for _ in range(100))


class Bench:
    """Starts builds in a temporary home and collects samples."""

    def __init__(self, work, tabs=50):
        self.work, self.tabs, self.count = work, tabs, 0
        self.home, self.files = os.path.join(work, "home"), os.path.join(work, "files")
        os.makedirs(self.home)
        os.makedirs(self.files)
        for name in (".zshrc", ".bash_profile"):
            with open(os.path.join(self.home, name), "w") as file:
                file.write(RC)
        self.notes = []
        self.display_hz = None
        self.covered = set()  # measures a covered window cost

    def start(self, app, **extra):
        self.count += 1
        directory = os.path.join(self.work, f"run-{self.count}")
        os.makedirs(directory)
        # This may itself run in a Kovan tab: none of that session's variables may reach the measured app.
        environment = {k: v for k, v in os.environ.items() if not k.startswith("KOVAN_") and k != "ZDOTDIR"}
        environment.update(HOME=self.home, KOVAN_DATA_DIR=os.path.join(directory, "data"), **extra)
        with open(os.path.join(directory, "app.log"), "w") as log:
            started = time.time()
            process = subprocess.Popen([app], cwd=directory, env=environment, stdout=log, stderr=log,
                                       start_new_session=True)
        return process, directory, started

    @staticmethod
    def stop(process):
        process.send_signal(signal.SIGTERM)
        try:
            process.wait(5)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
        time.sleep(0.5)

    @staticmethod
    def wait(process, condition, seconds):
        end = time.time() + seconds
        while time.time() < end:
            if condition():
                return True
            if process.poll() is not None:
                return False
            time.sleep(0.05)
        return False

    def launch(self, app):
        mark = os.path.join(self.work, f"mark-{self.count}")
        timing = os.path.join(self.work, f"timing-{self.count}")
        process, _, started = self.start(app, MEASURE_MARK=mark, KOVAN_TIMING=timing, KOVAN_AUTOSTART_SHELLS="10")

        def spawned():
            try:
                with open(timing) as file:
                    return [float(line.split()[1]) for line in file if line.startswith("spawn ")]
            except OSError:
                return []

        try:
            found = {}
            if self.wait(process, lambda: os.path.exists(mark), 15):
                found["launch"] = [(os.stat(mark).st_mtime - started) * 1000]
            self.wait(process, lambda: len(spawned()) >= 10, 10)
            if spawned():
                found["spawn"] = spawned()
            return found
        finally:
            self.stop(process)

    def memory(self, app):
        """The footprint of eleven idle tabs less that of one, each with 10,000 lines of scrollback."""

        def with_tabs(tabs):
            filled = os.path.join(self.work, f"filled-{self.count}")
            process, _, _ = self.start(app, MEASURE_FILL="10000", MEASURE_FILLED=filled,
                                       KOVAN_AUTOSTART_SHELLS=str(tabs))
            try:
                if not self.wait(process, lambda: os.path.exists(filled) and os.path.getsize(filled) >= 2 * tabs, 30):
                    return None
                time.sleep(4)
                return footprint(process.pid)
            finally:
                self.stop(process)

        one, eleven = with_tabs(1), with_tabs(11)
        return {} if one is None or eleven is None else {"footprint": [(eleven - one) / 10 / MB]}

    def probe(self, app, steps, tabs):
        """What the app measured itself; a run whose window was covered is repeated once."""
        result = self.probe_once(app, steps, tabs)
        if result and result["windowWasCovered"]:
            result = self.probe_once(app, steps, tabs)
        if result is None:
            return None
        self.display_hz = result["displayHz"]
        if result["windowWasCovered"]:
            self.notes.append("the window was covered or the screen locked: no frame measures from that run")
            self.covered.update(("typing", "fastTyping", "scale"))
            for key in ("typing", "fastTyping", "scaleFramesPerSecond"):
                result.pop(key, None)
        elif not result["frames"]:
            self.notes.append("no frame was finished on this machine")
        return result

    def probe_once(self, app, steps, tabs):
        out = os.path.join(self.work, f"probe-{self.count}.json")
        process, _, _ = self.start(app, KOVAN_MEASURE=steps, KOVAN_MEASURE_OUT=out, KOVAN_MEASURE_FILES=self.files,
                                   KOVAN_AUTOSTART_SHELLS=str(tabs))
        try:
            if not self.wait(process, lambda: os.path.exists(out), 120):
                return None
            with open(out) as file:
                return json.load(file)
        finally:
            self.stop(process)

    def inside(self, app):
        result = self.probe(app, "idle,typing,fast-typing,output:ascii,output:ansi,output:utf8", 10)
        if result is None:
            return {}
        found = {key: result[key] for key in ("typing", "fastTyping") if result.get(key)}
        found.update(result["output"])
        if "idleCPUPercent" in result:
            found["idle"] = [result["idleCPUPercent"]]
        return found

    def scale(self, app):
        result = self.probe(app, "scale", self.tabs)
        if result is None or not result.get("scaleFramesPerSecond") or not self.display_hz:
            return {}
        if result["scaleSessions"] < self.tabs:
            self.notes.append(f"only {result['scaleSessions']} of {self.tabs} tabs were running")
            return {}
        return {"scale": [result["scaleFramesPerSecond"] / self.display_hz * 100]}

    def collect(self, apps, groups, launches):
        """Samples per app. The apps take turns, so that whatever else the machine does meets all of them."""
        samples = [{} for _ in apps]
        for group in groups:
            for turn in range(launches if group == "launch" else 1):
                order = list(enumerate(apps))
                for index, app in order if turn % 2 == 0 else reversed(order):
                    for key, values in getattr(self, group)(app).items():
                        samples[index].setdefault(key, []).extend(values)
        return samples


def machine():
    """What the numbers depend on."""

    def output(*command):
        try:
            return subprocess.run(command, capture_output=True, text=True, timeout=20).stdout.strip()
        except (OSError, subprocess.TimeoutExpired):
            return ""

    # The first sample of `top` covers the time since the start of the Mac.
    idle = re.findall(r"([\d.]+)% idle", output("top", "-l", "2", "-s", "2", "-n", "0"))
    return {
        "model": output("sysctl", "-n", "hw.model"),
        "chip": output("sysctl", "-n", "machdep.cpu.brand_string"),
        "cores": os.cpu_count(),
        "macOS": output("sw_vers", "-productVersion"),
        "idlePercent": float(idle[-1]) if len(idle) > 1 else None,
        "onMains": "Battery Power" not in output("pmset", "-g", "batt"),
    }


def show(measure, samples):
    if not samples:
        return "not measured"
    text = f"{stat(samples):.2f}"
    if len(samples) >= 20:
        text += f" (p95 {stat(samples, 'p95'):.2f})"
    return f"{text} {measure.unit}"


def report_targets(samples, busy, missed):
    """Prints the targets. `missed` are the measures that fail; one that missed only once is named as such."""
    for measure in MEASURES:
        values, verdict = samples.get(measure.key), ""
        met = meets_target(measure, values)
        if measure.target is not None:
            sign = "≥" if measure.higher_is_better else "<"
            stat_name = " p95" if measure.target_stat == "p95" else ""
            verdict = f"target{stat_name} {sign} {measure.target:g}"
            if met is not None:
                verdict += ": " + ("not judged" if busy else "met" if met else "MISSED" if measure in missed
                                   else "missed once, not in the second round")
        print(f"  {measure.label:<46} {show(measure, values):<30} {verdict}")
    if busy:
        print(f"  Targets are not judged: {busy}.")


def finish(arguments, bench, payload, code):
    for note in dict.fromkeys(bench.notes):
        print(f"  Note: {note}.")
    if arguments.json:
        with open(arguments.json, "w") as file:
            json.dump(payload, file, indent=1, sort_keys=True)
        print(f"==> Samples in {arguments.json}")
    return code


def run_measure(arguments, bench):
    host = machine()
    print(f"==> {host['chip']}, {host['cores']} cores, macOS {host['macOS']}")
    samples = bench.collect([arguments.app], GROUPS, arguments.runs)[0]
    if not samples:
        print("Nothing could be measured.", file=sys.stderr)
        return finish(arguments, bench, {}, 2)
    print(f"  Display: {bench.display_hz} Hz")
    busy = busy_reason(host["idlePercent"], host["onMains"])
    missed = [] if busy else missed_targets(samples)
    report_targets(samples, busy, missed)
    return finish(arguments, bench, {"machine": host, "displayHz": bench.display_hz, "samples": samples},
                  1 if missed else 0)


def run_gate(arguments, bench):
    host = machine()
    print(f"==> {host['chip']}, {host['cores']} cores, macOS {host['macOS']}: base and head in turns")
    apps = [arguments.base, arguments.head]
    rounds = [bench.collect(apps, GROUPS, arguments.runs)]
    base, head = rounds[0]
    if not head.get("launch"):
        print("The build did not start a shell.", file=sys.stderr)
        return finish(arguments, bench, {}, 1 if base.get("launch") else 2)
    busy = "the comparison is what counts here" if arguments.relative_only else busy_reason(
        host["idlePercent"], host["onMains"])
    worse = suspects(base, head, bench.covered)
    missed = [] if busy else missed_targets(head)
    confirmed = []
    flagged = [m for m in MEASURES if m in worse or m in missed]
    if flagged:
        print("==> Second round for: " + ", ".join(m.key for m in flagged))
        groups = [g for g in GROUPS if any(m.group == g for m in flagged)]
        # The other one first this time.
        again = bench.collect(apps[::-1], groups, arguments.runs)[::-1]
        rounds.append(again)
        repeated = suspects(*again, bench.covered)
        confirmed = [m for m in worse if m in repeated]
        missed_again = missed_targets(again[1])
        missed = [m for m in missed if m in missed_again]
    print("==> Against the base")
    unmeasured = []
    for measure in MEASURES:
        old, new = base.get(measure.key), head.get(measure.key)
        verdict = compare(measure, old, new)
        if measure in confirmed:
            verdict = "REGRESSION" if verdict == "worse" else "LOST: the base can be measured, the head cannot"
        elif verdict == "lost" and measure.key in bench.covered:
            unmeasured.append(measure.key)
            verdict = "unmeasured: the window was covered"
        elif verdict in ("worse", "lost"):
            verdict = f"{verdict} once, not in the second round"
        elif verdict == "unmeasured":
            unmeasured.append(measure.key)
        change = f"{(stat(new) / stat(old) - 1) * 100:+.0f} %" if old and new and stat(old) else ""
        print(f"  {measure.label:<46} {show(measure, old):<30} → {show(measure, new):<30} {change:>6}  {verdict}")
    print("==> Against the targets")
    report_targets(head, busy, missed)
    failed = [m.key for m in MEASURES if m in confirmed or m in missed]
    if unmeasured:
        print("  Not measured, so not passed either: " + ", ".join(unmeasured))
    print("PERFORMANCE GATE " + ("FAILED: " + ", ".join(failed) if failed else "PASSED"))
    payload = {"machine": host, "displayHz": bench.display_hz, "failed": failed, "unmeasured": unmeasured,
               "rounds": [{"base": b, "head": h} for b, h in rounds]}
    return finish(arguments, bench, payload, 1 if failed else 0)


def main():
    parser = argparse.ArgumentParser(description="Measures Kovan (ADR-0037).")
    commands = parser.add_subparsers(dest="command", required=True)
    one = commands.add_parser("measure")
    one.add_argument("--app", required=True)
    one.add_argument("--runs", type=int, default=5, help="launches")
    two = commands.add_parser("gate")
    two.add_argument("--base", required=True)
    two.add_argument("--head", required=True)
    two.add_argument("--runs", type=int, default=8, help="launches per build and round")
    two.add_argument("--relative-only", action="store_true", help="report the targets without judging them")
    for command in (one, two):
        command.add_argument("--json", help="write every sample to this file")
    arguments = parser.parse_args()
    for name in ("app", "base", "head"):
        if hasattr(arguments, name):
            path = os.path.abspath(getattr(arguments, name))
            if not os.access(path, os.X_OK):
                parser.error(f"{path} is no program")  # exit status 2
            setattr(arguments, name, path)
    work = tempfile.mkdtemp(prefix="kovan-perf.")
    try:
        bench = Bench(work)
        write_text_files(bench.files)
        return (run_measure if arguments.command == "measure" else run_gate)(arguments, bench)
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
