"""Checks that the Bash coverage report measures a whole script, or fails."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


COVERAGE = Path(__file__).with_name("coverage.sh")
AWK = """function {name}() {{
    printf 'word\\n' | awk '
        {{ print "first" }}
        {{ print }}{end}
}}
"""
REST = """function check() {
    if false; then
        echo no
    elif true \\
        && true; then
        echo yes
    fi
}
"""
COMMAND = """value=$(
    echo word
)
"""
CALLS = "first\ncheck\n"


class CoverageTests(unittest.TestCase):
    def measure(self, script):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            (root / "tests").mkdir()
            shutil.copy(COVERAGE, root / "tests")
            (root / "hash-cracker.sh").write_text(script)
            (root / "tests" / "smoke.sh").write_text(f"bash '{root}/hash-cracker.sh'\n")
            result = subprocess.run(
                ["bash", str(root / "tests" / "coverage.sh")],
                env={"PATH": os.environ["PATH"], "TMPDIR": str(root)},
                capture_output=True, text=True,
            )
            report = root / "coverage" / "coverage.json"
            files = json.loads(report.read_text())["files"] if report.exists() else None
            return result, files

    def test_measures_everything_after_an_awk_program(self):
        for end in ("\n    '", "\n    ' | cat", "\n    '; echo done"):
            with self.subTest(end=end):
                result, files = self.measure(
                    AWK.format(name="first", end=end) + REST + COMMAND + CALLS
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(files[0]["total_functions"], 2)
                # awk, "if", both "echo" lines, "value", and the two calls.
                self.assertEqual(files[0]["total_lines"], 7)

    def test_fails_when_a_part_is_not_measured(self):
        # The parser does not find a closing quote in the middle of a line.
        lost = AWK.format(name="first", end="'")
        for script, message in (
            (lost + REST + CALLS, "line 2 starts a block without an end."),
            ("cat <<EOF\nword\n", "line 1 starts a block without an end."),
            (COMMAND.replace(")\n", ") || exit\n"), "line 1 starts a block without an end."),
            (
                lost + REST + AWK.format(name="last", end="\n    '") + CALLS,
                "line 6 starts check(), which has no measured lines.",
            ),
        ):
            with self.subTest(message=message):
                result, files = self.measure(script)
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertIn(f"hash-cracker.sh: {message}", result.stderr)
                self.assertIsNone(files)


if __name__ == "__main__":
    unittest.main()
