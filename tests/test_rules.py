"""Checks that every rule file of a job adds rules that the job has not tried yet."""

import re
import subprocess
import unittest
from collections import Counter
from pathlib import Path


REPO = Path(__file__).resolve().parents[1]


def rule_lines(path):
    with (REPO / path).open("rb") as stream:
        for line in stream:
            line = line.rstrip(b"\r\n")
            if line and not line.startswith(b"#"):
                yield line


def rule_files(source):
    """Return the files in the RULELIST of a processor, in run order."""
    script = f'source scripts/rules/rules.config\n{source}\nprintf "%s\\n" "${{RULELIST[@]}}"'
    result = subprocess.run(
        ["bash", "-c", script], cwd=REPO, capture_output=True, text=True, check=True
    )
    return result.stdout.splitlines()


class RuleTests(unittest.TestCase):
    def test_every_rule_file_adds_rules_to_its_job(self):
        jobs = {}
        for processor in sorted((REPO / "scripts" / "processors").glob("*.sh")):
            rulelist = re.search(r"^RULELIST=\(.*\)$", processor.read_text(), re.M)
            if rulelist:
                jobs[processor.name] = rule_files(rulelist[0])
        self.assertIn("9-iterate.sh", jobs)

        # Give every file one bit, and count the rules per combination of files.
        # Millions of rules then become some thousands of combinations.
        files = sorted({path for paths in jobs.values() for path in paths})
        bits = {path: 1 << number for number, path in enumerate(files)}
        found_in = {}
        for path in files:
            for rule in rule_lines(path):
                found_in[rule] = found_in.get(rule, 0) | bits[path]
        combinations = Counter(found_in.values())

        for name, paths in jobs.items():
            tried = 0
            for path in paths:
                with self.subTest(job=name, file=path):
                    self.assertTrue(
                        any(
                            combination & bits[path] and not combination & tried
                            for combination in combinations
                        ),
                        "earlier files of this job already contain all these rules",
                    )
                tried |= bits[path]

    def test_job_7_needs_only_the_largest_toggle_file(self):
        small, large = (
            set(rule_lines(f"scripts/rules/toggles{number}.rule")) for number in (1, 2)
        )
        self.assertLess(small, large)


if __name__ == "__main__":
    unittest.main()
