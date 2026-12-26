#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COVERAGE_DIR="${COVERAGE_DIR:-$REPO_ROOT/coverage}"
BASELINE_FILE="${COVERAGE_BASELINE_FILE:-$REPO_ROOT/coverage-baseline.txt}"
FUNCTION_BASELINE_FILE="${COVERAGE_FUNCTION_BASELINE_FILE:-$REPO_ROOT/function-coverage-baseline.txt}"

if ! command -v python3 >/dev/null 2>&1; then
    echo "python3 is required for Bash coverage reporting." >&2
    exit 1
fi

rm -rf -- "$COVERAGE_DIR"
mkdir -p -- "$COVERAGE_DIR"

COVERAGE_TMP_ROOT="${COVERAGE_TMP_ROOT:-${TMPDIR:-/tmp}}"
TMP_DIR="$(mktemp -d "$COVERAGE_TMP_ROOT/hash-cracker-coverage.XXXX")"
trap 'rm -rf -- "$TMP_DIR"' EXIT

TRACE_FILE="$TMP_DIR/bash-trace.log"
TRACE_INIT="$TMP_DIR/bash-env"

cat >"$TRACE_INIT" <<'EOF'
exec 9>>"$HASH_CRACKER_TRACE_FILE"
PS4='+${BASH_SOURCE[0]}:${LINENO}: '
BASH_XTRACEFD=9
export BASH_XTRACEFD PS4
set -x
EOF

echo "Running smoke tests with nested Bash tracing..."
HASH_CRACKER_TRACE_FILE="$TRACE_FILE" \
    BASH_ENV="$TRACE_INIT" \
    bash "$REPO_ROOT/tests/smoke.sh"

python3 - "$REPO_ROOT" "$TRACE_FILE" "$COVERAGE_DIR" "$BASELINE_FILE" "$FUNCTION_BASELINE_FILE" <<'PY'
import datetime as dt
import html
import json
import re
import sys
from pathlib import Path

root = Path(sys.argv[1]).resolve()
trace_path = Path(sys.argv[2])
output_dir = Path(sys.argv[3])
baseline_path = Path(sys.argv[4])

source_files = [root / "hash-cracker.sh"]
source_files.extend(sorted((root / "scripts").glob("*.sh")))
source_files.extend(sorted((root / "scripts" / "processors").glob("*.sh")))
source_files.extend(sorted((root / "scripts" / "selectors").glob("*.sh")))

source_files = [path.resolve() for path in source_files]
source_map = {str(path): path for path in source_files}
covered = {path: set() for path in source_files}
trace_pattern = re.compile(r"^\++([^:]+):(\d+): ")

for raw_line in trace_path.read_text(errors="replace").splitlines():
    match = trace_pattern.match(raw_line)
    if not match:
        continue

    traced_path = Path(match.group(1))
    if not traced_path.is_absolute():
        traced_path = (root / traced_path).resolve()
    traced_path = str(traced_path)
    if traced_path in source_map:
        covered[source_map[traced_path]].add(int(match.group(2)))


def fail(path, line, message):
    """Report no numbers when the parser missed a part of a script: they would be wrong."""
    raise SystemExit(f"Cannot measure {path}: line {line} starts {message}.")


def measured_lines(path):
    lines = path.read_text(errors="replace").splitlines()
    measured = set()
    heredoc_marker = None
    awk_quote = None
    array_literal = False
    continuation = False
    block_start = None

    for number, line in enumerate(lines, 1):
        stripped = line.strip()

        if heredoc_marker:
            if stripped == heredoc_marker:
                heredoc_marker = None
            continue

        if awk_quote:
            if stripped.startswith(awk_quote):
                awk_quote = None
            continue

        if array_literal:
            if stripped == ")":
                array_literal = False
            continue

        if continuation:
            continuation = line.rstrip().endswith("\\")
            continue

        if not stripped or stripped.startswith("#"):
            continue

        if stripped in {
            "{",
            "}",
            "(",
            ")",
            "fi",
            "done",
            "esac",
            ";;",
            "then",
            "do",
            "if ! {",
            "}; then",
        }:
            continue
        if stripped == "else" or stripped.startswith("elif "):
            continue
        if re.match(r"^done(?:\s+<<<|\s+<)", stripped):
            continue
        if stripped.endswith(";;") and stripped[:-2].rstrip().endswith(")"):
            continue
        if re.match(r"^(function\s+)?[A-Za-z_][A-Za-z0-9_-]*\s*\(\)\s*\{$", stripped):
            continue
        if re.match(r"^(?:local\s+)?[A-Za-z_][A-Za-z0-9_]*=\($", stripped):
            array_literal = True
            block_start = number
            continue
        if stripped.startswith(("for ", "while ", "until ", "case ")):
            continuation = line.rstrip().endswith("\\")
            continue
        if stripped.endswith(")") and not stripped.startswith(
            ("if ", "echo ", "printf ", "return ", "exit ", "source ")
        ):
            continue

        heredoc_match = re.search(
            r"<<-?\s*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\1", line
        )
        if heredoc_match:
            heredoc_marker = heredoc_match.group(2)
            block_start = number
            measured.add(number)
            continue

        if re.search(r"\bawk\b.*\s['\"]\s*$", line):
            awk_quote = line.rstrip()[-1]
            block_start = number
            if not line.lstrip().startswith("awk ") or not number > 1 or not lines[number - 2].strip().endswith("$("):
                measured.add(number)
            continue

        measured.add(number)
        continuation = line.rstrip().endswith("\\")

    if heredoc_marker or awk_quote or array_literal:
        fail(path, block_start, "a block without an end")
    return measured


def logical_line_map(path):
    lines = path.read_text(errors="replace").splitlines()
    line_map = {}
    continuation_start = None
    command_substitution_start = None
    multiline_awk_start = None
    awk_quote = None

    for number, line in enumerate(lines, 1):
        stripped = line.strip()

        if continuation_start is not None:
            line_map[number] = continuation_start
            if not line.rstrip().endswith("\\"):
                continuation_start = None
            continue

        if command_substitution_start is not None:
            line_map[number] = command_substitution_start
            if stripped == ")":
                command_substitution_start = None
            continue

        if multiline_awk_start is not None:
            line_map[number] = multiline_awk_start
            if stripped.startswith(awk_quote):
                multiline_awk_start = None
            continue

        line_map[number] = number
        if stripped.endswith("$("):
            command_substitution_start = number
        elif re.search(r"\bawk\b.*\s['\"]\s*$", line):
            multiline_awk_start = number
            awk_quote = line.rstrip()[-1]

        if line.rstrip().endswith("\\"):
            continuation_start = number

    block_start = command_substitution_start or multiline_awk_start
    if block_start is not None:
        fail(path, block_start, "a block without an end")
    return line_map


def function_ranges(path):
    lines = path.read_text(errors="replace").splitlines()
    functions = []
    function_pattern = re.compile(
        r"^\s*(?:function\s+)?([A-Za-z_][A-Za-z0-9_-]*)\s*\(\)\s*\{"
    )

    for start, line in enumerate(lines):
        match = function_pattern.match(line)
        if not match:
            continue

        heredoc_marker = None
        end = len(lines)
        for candidate in range(start + 1, len(lines)):
            candidate_line = lines[candidate]
            stripped = candidate_line.strip()
            if heredoc_marker:
                if stripped == heredoc_marker:
                    heredoc_marker = None
                continue
            heredoc_match = re.search(
                r"<<-?\s*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\1", candidate_line
            )
            if heredoc_match:
                heredoc_marker = heredoc_match.group(2)
                continue
            if stripped == "}":
                end = candidate + 1
                break

        functions.append((match.group(1), start + 1, end))

    return functions


file_rows = []
total_lines = 0
total_covered = 0
total_functions = 0
total_functions_covered = 0
for path in source_files:
    line_map = logical_line_map(path)
    # A command that spans several lines counts once.
    measured = {number for number in measured_lines(path) if line_map[number] == number}
    covered_line_numbers = {
        line_map.get(number, number) for number in covered[path]
    } & measured
    covered_lines = len(covered_line_numbers)
    functions = []
    for name, start, end in function_ranges(path):
        if not measured & set(range(start, end + 1)):
            fail(path, start, f"{name}(), which has no measured lines")
        function_covered = bool(covered_line_numbers & set(range(start + 1, end)))
        functions.append(
            {
                "name": name,
                "start_line": start,
                "end_line": end,
                "covered": function_covered,
            }
        )
    functions_covered = sum(1 for function in functions if function["covered"])
    total_lines += len(measured)
    total_covered += covered_lines
    total_functions += len(functions)
    total_functions_covered += functions_covered
    percent = (covered_lines / len(measured) * 100) if measured else 100.0
    function_percent = (
        functions_covered / len(functions) * 100 if functions else 100.0
    )
    file_rows.append(
        {
            "path": str(path.relative_to(root)),
            "covered_lines": covered_lines,
            "total_lines": len(measured),
            "percent_covered": round(percent, 2),
            "covered_functions": functions_covered,
            "total_functions": len(functions),
            "function_percent_covered": round(function_percent, 2),
            "uncovered_lines": sorted(measured - covered_line_numbers),
            "functions": functions,
        }
    )

percent = (total_covered / total_lines * 100) if total_lines else 100.0
function_percent = (
    total_functions_covered / total_functions * 100 if total_functions else 100.0
)
summary = {
    "schema_version": "2",
    "tool": "bash-xtrace-executable-lines",
    "generated_at": dt.datetime.now(dt.timezone.utc).isoformat(),
    "covered_lines": total_covered,
    "total_lines": total_lines,
    "percent_covered": round(percent, 2),
    "functions": {
        "covered": total_functions_covered,
        "total": total_functions,
        "percent_covered": round(function_percent, 2),
    },
    "files": file_rows,
}

(output_dir / "coverage.json").write_text(json.dumps(summary, indent=2) + "\n")
(output_dir / "line-percent.txt").write_text(f"{percent:.2f}\n")
(output_dir / "function-percent.txt").write_text(f"{function_percent:.2f}\n")

rows = "\n".join(
    "<tr><td>{}</td><td>{}</td><td>{}</td><td>{:.2f}%</td><td>{}</td><td>{}</td><td>{:.2f}%</td></tr>".format(
        html.escape(row["path"]),
        row["covered_lines"],
        row["total_lines"],
        row["percent_covered"],
        row["covered_functions"],
        row["total_functions"],
        row["function_percent_covered"],
    )
    for row in file_rows
)
(output_dir / "index.html").write_text(
    "<!doctype html><html><head><meta charset='utf-8'><title>hash-cracker Bash coverage</title>"
    "<style>body{font:14px sans-serif;margin:2rem}table{border-collapse:collapse}"
    "th,td{border:1px solid #ccc;padding:.4rem;text-align:left}</style></head><body>"
    f"<h1>Bash executable-line coverage: {percent:.2f}%</h1>"
    f"<p>Covered {total_covered} of {total_lines} executable Bash lines.</p>"
    f"<p>Covered {total_functions_covered} of {total_functions} functions ({function_percent:.2f}%).</p>"
    "<table><thead><tr><th>File</th><th>Lines covered</th><th>Lines total</th><th>Line coverage</th>"
    "<th>Functions covered</th><th>Functions total</th><th>Function coverage</th></tr></thead>"
    f"<tbody>{rows}</tbody></table></body></html>\n"
)

print(f"Bash executable-line coverage: {percent:.2f}%")
print(f"Bash function coverage: {function_percent:.2f}%")
print(f"Coverage report: {output_dir}")

def read_baseline(path):
    if not path.is_file():
        return None
    value = path.read_text().strip()
    if not re.fullmatch(r"[0-9]+(?:\.[0-9]+)?", value):
        return None
    return float(value)


baseline = read_baseline(baseline_path)
function_baseline_path = Path(sys.argv[5])
function_baseline = read_baseline(function_baseline_path)
line_regressed = False
function_regressed = False

if baseline is None:
    (output_dir / "coverage-baseline-candidate.txt").write_text(f"{percent:.2f}\n")
    print(f"No committed coverage baseline found; candidate written to {output_dir}/coverage-baseline-candidate.txt")
else:
    reported_percent = float(f"{percent:.2f}")
    line_regressed = reported_percent < baseline
    if line_regressed:
        print(f"Coverage regressed: {percent:.2f}% < baseline {baseline:.2f}%", file=sys.stderr)
    else:
        print(f"Coverage baseline satisfied: {baseline:.2f}%")

if function_baseline is None:
    (output_dir / "function-coverage-baseline-candidate.txt").write_text(
        f"{function_percent:.2f}\n"
    )
    print(
        "No committed function coverage baseline found; candidate written to "
        f"{output_dir}/function-coverage-baseline-candidate.txt"
    )
else:
    reported_function_percent = float(f"{function_percent:.2f}")
    function_regressed = reported_function_percent < function_baseline
    if function_regressed:
        print(
            f"Function coverage regressed: {function_percent:.2f}% < "
            f"baseline {function_baseline:.2f}%",
            file=sys.stderr,
        )
    else:
        print(f"Function coverage baseline satisfied: {function_baseline:.2f}%")

if line_regressed or function_regressed:
    raise SystemExit(1)
PY
