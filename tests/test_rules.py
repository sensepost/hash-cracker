"""Checks that every job has each of its rules exactly once."""

import importlib.util
import subprocess
import unittest
from pathlib import Path


REPO = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("unique", REPO / "scripts" / "rules" / "unique.py")
unique = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(unique)

RUN_AGAIN = "run: python3 scripts/rules/unique.py"


class RuleTests(unittest.TestCase):
    def test_every_job_has_each_rule_of_its_sources_once(self):
        sources = unique.job_files("SOURCES", unique.RULES / "rules.config")
        generated = unique.job_files("RULES", unique.OUTPUT / "jobs.config")
        self.assertIn(9, sources)
        self.assertEqual(list(sources), list(generated), RUN_AGAIN)
        self.assertEqual(
            sorted(unique.OUTPUT.glob("*.rule")),
            sorted({path for paths in generated.values() for path in paths}), RUN_AGAIN)

        # One bit per job. A generated file removes its jobs from its rules, so that nothing is
        # left when all is well. A repeated or unknown rule has no such bit left.
        def bits(files):
            result = {}
            for job, paths in files.items():
                self.assertEqual(len(paths), len(set(paths)), f"job {job} has a file twice")
                for path in paths:
                    result[path] = result.get(path, 0) | 1 << job
            return result

        missing = {}
        for path, jobs in bits(sources).items():
            for rule in unique.rule_lines(path):
                key = unique.normalize(rule)
                missing[key] = missing.get(key, 0) | jobs
        self.assertGreater(len(missing), 4_000_000)
        for path, jobs in bits(generated).items():
            for rule in unique.rule_lines(path):
                left = missing.get(unique.normalize(rule), 0)
                if left & jobs != jobs:
                    self.fail(f"{path.name} repeats or adds the rule {rule!r}; {RUN_AGAIN}")
                missing[unique.normalize(rule)] = left ^ jobs
        lost = next((rule for rule, jobs in missing.items() if jobs), None)
        self.assertIsNone(lost, f"a job lost this rule; {RUN_AGAIN}")

    def test_processors_use_the_generated_files(self):
        for job in unique.job_files("SOURCES", unique.RULES / "rules.config"):
            with self.subTest(job=job):
                processor = next((REPO / "scripts" / "processors").glob(f"{job}-*.sh")).read_text()
                self.assertIn(f'RULELIST=("${{JOB_{job}_RULES[@]}}")\n', processor)

    def test_only_spaces_between_functions_are_ignored(self):
        same = (
            (b"$1 $2", b"$1$2"), (b"c  $! ", b"c$!"), (b" sa@ so0", b"sa@so0"),
            (b"$  $1", b"$ $1"), (b"i0  T3", b"i0 T3"), (b"s  l", b"s  l"), (b"o3 u", b"o3 u"),
            (b"x04 } *12", b"x04}*12"), (b": :", b"::"),
        )
        for rule, expected in same:
            with self.subTest(rule=rule):
                self.assertEqual(unique.normalize(rule), expected)
        # Unknown functions, wrong positions, and other bytes: Hashcat versions differ here.
        for rule in (b"a $1", b"T! u", b"$\xc3\xa9 $1", b"$\\x41 u", b"S $1", b"$1 $", b">4 u"):
            with self.subTest(rule=rule):
                self.assertEqual(unique.normalize(rule), b" " + rule)

    def test_small_and_large_groups_become_files_without_repeats(self):
        limits = unique.SMALLEST_FILE, unique.LARGEST_FILE
        self.addCleanup(lambda: vars(unique).update(SMALLEST_FILE=limits[0], LARGEST_FILE=limits[1]))
        unique.SMALLEST_FILE, unique.LARGEST_FILE = 2, 2
        groups = {
            frozenset({3}): [(b"a", "x"), (b"b", "x"), (b"c", "y")],
            frozenset({3, 4}): [(b"d", "x"), (b"e", "x")],
            frozenset({4, 9}): [(b"f", "y")],
        }
        files = unique.plan_files(groups)
        self.assertEqual(
            [(name, jobs, b"".join(rule for rule, _ in rules)) for name, jobs, rules in files],
            [("job-4-other.rule", (4,), b"f"), ("job-9-other.rule", (9,), b"f"),
             ("jobs-3-4.rule", (3, 4), b"de"), ("jobs-3-part1.rule", (3,), b"ab"),
             ("jobs-3-part2.rule", (3,), b"c")])

    def test_job_7_needs_only_the_largest_toggle_file(self):
        small, large = (
            set(unique.rule_lines(unique.RULES / f"toggles{number}.rule")) for number in (1, 2))
        self.assertLess(small, large)

    def test_the_configuration_works_in_the_oldest_supported_bash(self):
        for config in ("rules.config", "unique/jobs.config"):
            result = subprocess.run(
                ["/bin/bash", "-uc", f"source scripts/rules/{config}"], cwd=REPO,
                capture_output=True, text=True)
            self.assertEqual((result.returncode, result.stderr), (0, ""))


if __name__ == "__main__":
    unittest.main()
