#!/usr/bin/env python3
"""Tests of the judging in scripts/perf.py, and of the files and the footprint it measures with. Starts no app."""

import contextlib
import os
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import perf  # noqa: E402

BY_KEY = {measure.key: measure for measure in perf.MEASURES}


class FakeBench:
    """Answers `collect` with prepared rounds, in the order the apps are asked for."""

    def __init__(self, *rounds):
        self.rounds, self.asked, self.notes, self.display_hz, self.covered = list(rounds), [], [], 120, set()

    def collect(self, apps, groups, launches):
        self.asked.append((tuple(apps), tuple(groups)))
        found = self.rounds.pop(0)
        return [found[app] for app in apps]


class Arguments:
    base, head, runs, relative_only, json = "base", "head", 1, True, None


def gate(*rounds, covered=(), idle=95.0, mains=True, relative_only=True):
    perf.machine = lambda: {"chip": "test", "cores": 1, "macOS": "0", "idlePercent": idle, "onMains": mains}
    bench = FakeBench(*({"base": base, "head": head} for base, head in rounds))
    bench.covered = set(covered)
    arguments = Arguments()
    arguments.relative_only = relative_only
    with open(os.devnull, "w") as nothing, contextlib.redirect_stdout(nothing), contextlib.redirect_stderr(nothing):
        return perf.run_gate(arguments, bench), bench.asked


class Statistics(unittest.TestCase):
    def test_percentile_is_the_nearest_rank(self):
        self.assertEqual(perf.stat(list(range(1, 101)), "p95"), 95)
        self.assertEqual(perf.stat([7], "p95"), 7)
        self.assertEqual(perf.stat([3, 1, 2]), 2)
        self.assertIsNone(perf.stat([]))
        self.assertIsNone(perf.stat(None, "p95"))


class Comparison(unittest.TestCase):
    def test_worse_needs_more_than_a_fifth(self):
        launch = BY_KEY["launch"]
        self.assertEqual(perf.compare(launch, [200], [240]), "ok")
        self.assertEqual(perf.compare(launch, [200], [241]), "worse")
        self.assertEqual(perf.compare(launch, [200], [100]), "ok")

    def test_a_difference_below_the_noise_floor_is_none(self):
        self.assertEqual(perf.compare(BY_KEY["idle"], [0.04], [0.3]), "ok")
        self.assertEqual(perf.compare(BY_KEY["idle"], [0.04], [2]), "worse")

    def test_higher_is_better_for_the_pace(self):
        self.assertEqual(perf.compare(BY_KEY["scale"], [100], [79]), "worse")
        self.assertEqual(perf.compare(BY_KEY["scale"], [70], [100]), "ok")

    def test_what_is_missing(self):
        launch = BY_KEY["launch"]
        self.assertEqual(perf.compare(launch, [1], None), "lost")
        self.assertEqual(perf.compare(launch, None, [1]), "new")
        self.assertEqual(perf.compare(launch, None, None), "unmeasured")


class Targets(unittest.TestCase):
    def test_typing_is_judged_by_its_slowest_twentieth(self):
        self.assertTrue(perf.meets_target(BY_KEY["typing"], [1] * 96 + [20] * 4))
        self.assertFalse(perf.meets_target(BY_KEY["typing"], [1] * 90 + [20] * 10))

    def test_no_target_and_no_sample_are_not_passed(self):
        self.assertIsNone(perf.meets_target(BY_KEY["utf8"], [1]))
        self.assertIsNone(perf.meets_target(BY_KEY["ascii"], []))

    def test_the_pace(self):
        self.assertTrue(perf.meets_target(BY_KEY["scale"], [99]))
        self.assertFalse(perf.meets_target(BY_KEY["scale"], [80]))

    def test_only_a_quiet_machine_on_mains_judges(self):
        self.assertIsNone(perf.busy_reason(90, True))
        self.assertIn("busy", perf.busy_reason(40, True))
        self.assertIn("battery", perf.busy_reason(90, False))
        self.assertIn("unknown", perf.busy_reason(None, True))


class Gate(unittest.TestCase):
    good, slow = {"launch": [200], "typing": [1]}, {"launch": [300], "typing": [1]}

    def test_the_same_speed_passes_in_one_round(self):
        code, asked = gate((self.good, self.good))
        self.assertEqual((code, len(asked)), (0, 1))

    def test_slower_twice_fails(self):
        self.assertEqual(gate((self.good, self.slow), (self.good, self.slow))[0], 1)

    def test_slower_once_passes_and_only_its_group_runs_again_the_other_way_round(self):
        code, asked = gate((self.good, self.slow), (self.good, self.good))
        self.assertEqual(code, 0)
        self.assertEqual(asked[1], (("head", "base"), ("launch",)))

    def test_another_measure_that_is_slow_only_in_the_second_round_does_not_fail(self):
        spawn = {"launch": [200], "spawn": [90]}
        self.assertEqual(
            gate(({"launch": [200], "spawn": [20]}, {"launch": [300], "spawn": [20]}),
                 ({"launch": [200], "spawn": [20]}, spawn))[0], 0)

    def test_a_measure_the_head_lost_fails(self):
        lost = {"launch": [200]}
        self.assertEqual(gate((self.good, lost), (self.good, lost))[0], 1)

    def test_a_covered_window_is_not_the_fault_of_the_build(self):
        code, asked = gate((self.good, {"launch": [200]}), covered=("typing",))
        self.assertEqual((code, len(asked)), (0, 1))

    def test_a_base_without_the_probe_does_not_fail(self):
        self.assertEqual(gate(({"launch": [200]}, self.good))[0], 0)

    def test_a_build_that_does_not_start_fails(self):
        self.assertEqual(gate((self.good, {}))[0], 1)
        self.assertEqual(gate(({}, {}))[0], 2)

    def test_a_missed_target_fails_only_where_targets_are_judged(self):
        missed = {"launch": [500]}
        code, asked = gate((missed, missed), (missed, missed), relative_only=False)
        self.assertEqual((code, len(asked)), (1, 2))
        self.assertEqual(gate((missed, missed), relative_only=False, idle=30.0)[0], 0)
        self.assertEqual(gate((missed, missed), relative_only=True)[0], 0)


    def test_a_target_missed_once_does_not_fail(self):
        quiet, spike = {"launch": [200], "idle": [0.1]}, {"launch": [200], "idle": [5.3]}
        code, asked = gate((quiet, spike), (quiet, quiet), relative_only=False)
        self.assertEqual((code, asked[1][1]), (0, ("inside",)))

    def test_missed_once_and_worse_once_in_different_rounds_does_not_fail(self):
        # First over the target but no worse than the base, then worse than the base but within the target.
        self.assertEqual(
            gate(({"launch": [450]}, {"launch": [450]}), ({"launch": [200]}, {"launch": [300]}),
                 relative_only=False)[0], 0)


class Instruments(unittest.TestCase):
    def test_the_printed_files(self):
        with tempfile.TemporaryDirectory() as directory:
            perf.write_text_files(directory, megabytes=1)
            read = {}
            for name in ("ascii", "ansi", "utf8"):
                with open(os.path.join(directory, name), "rb") as file:
                    read[name] = file.read()
        for data in read.values():
            self.assertGreaterEqual(len(data), perf.MB)
            self.assertTrue(data.endswith(b"\n"))
        self.assertTrue(all(len(line) == 79 for line in read["ascii"].splitlines()))
        self.assertIn(b"\x1b[38;5;", read["ansi"])
        self.assertIn("İstanbul", read["utf8"].decode())

    def test_footprint_counts_what_this_process_holds(self):
        before = perf.footprint(os.getpid())
        held = bytearray(os.urandom(perf.MB)) * 40
        self.assertGreater(perf.footprint(os.getpid()) - before, 30 * perf.MB)
        self.assertEqual(len(held), 40 * perf.MB)

    def test_footprint_of_no_process(self):
        with self.assertRaises(OSError):
            perf.footprint(-1)


if __name__ == "__main__":
    unittest.main()
