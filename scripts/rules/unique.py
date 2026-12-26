#!/usr/bin/env python3
"""Write the rule files that the jobs use, so that no job tries a rule twice.

This is a maintainer tool. rules.config lists the source files of every job. After a change
to that list or to a source file, run: python3 scripts/rules/unique.py

A rule goes into one file per combination of jobs that need it. A combination with few rules
gets no file of its own: its rules go into the "other" file of each of its jobs.
"""

import re
import subprocess
import sys
from collections import defaultdict
from pathlib import Path


RULES = Path(__file__).resolve().parent
REPO = RULES.parents[1]
OUTPUT = RULES / "unique"
SMALLEST_FILE = 5_000
LARGEST_FILE = 1_000_000

# Functions that mean the same in every Hashcat version, with printable ASCII arguments.
# Hashcat skips spaces between functions. It skips other rules, or reads them differently
# per version, so those only count as equal when all their bytes are.
CHARACTER = rb"[ -\[\]-~]"
FUNCTION = re.compile(
    rb"[:lucCtrdf{}\[\]qkKE]"
    rb"|[TpD'zZLR+\-.,yY][0-9A-Z]"
    rb"|[$^@e]" + CHARACTER + rb"|[xO*][0-9A-Z][0-9A-Z]"
    rb"|[io3][0-9A-Z]" + CHARACTER + rb"|s" + CHARACTER + CHARACTER
)
KNOWN_RULE = re.compile(rb"(?: *(?:" + FUNCTION.pattern + rb"))+ *")


def normalize(rule: bytes) -> bytes:
    """Remove the spaces between functions, so that equal rules become equal bytes."""
    if b" " not in rule:
        return rule
    if KNOWN_RULE.fullmatch(rule) is None:
        # The space keeps it apart from all normalized rules.
        return b" " + rule
    functions = []
    position = 0
    while position < len(rule):
        if rule[position : position + 1] == b" ":
            position += 1
            continue
        match = FUNCTION.match(rule, position)
        functions.append(match.group())
        position = match.end()
    return b"".join(functions)


def rule_lines(path: Path):
    """Yield the rules of a file as Hashcat reads them, without comments and empty lines."""
    with path.open("rb") as stream:
        for line in stream:
            line = line.rstrip(b"\r\n")
            if line and not line.startswith(b"#"):
                yield line


def job_files(suffix: str, config: Path) -> dict[int, list[Path]]:
    """Read the arrays JOB_<number>_<suffix> from a Bash configuration."""
    script = (
        'source "$1"; for name in ${!JOB_@}; do list="$name[@]"; '
        'for path in "${!list}"; do printf "%s %s\\n" "$name" "$path"; done; done'
    )
    result = subprocess.run(
        ["bash", "-c", script, "_", str(config)],
        cwd=REPO, capture_output=True, text=True, check=True,
    )
    jobs = defaultdict(list)
    for line in result.stdout.splitlines():
        name, path = line.split(" ", 1)
        if name.endswith(f"_{suffix}"):
            jobs[int(name.split("_")[1])].append(REPO / path)
    return dict(sorted(jobs.items()))


def collect(sources: dict[int, list[Path]]) -> dict[frozenset, list[tuple[bytes, str]]]:
    """Group the rules by the jobs that need them. The first spelling of a rule stays."""
    jobs_of_file = defaultdict(set)
    for job, paths in sources.items():
        for path in paths:
            jobs_of_file[path].add(job)
    first = {}
    jobs_of_rule = {}
    # The small files hold the rules that are known to work best, so they come first.
    for path in sorted(jobs_of_file, key=lambda path: (path.stat().st_size, path.name)):
        jobs = frozenset(jobs_of_file[path])
        for rule in rule_lines(path):
            key = normalize(rule)
            known = jobs_of_rule.get(key)
            if known is None:
                first[key] = (rule, path.name)
                jobs_of_rule[key] = jobs
            elif not jobs <= known:
                jobs_of_rule[key] = known | jobs
    groups = defaultdict(list)
    for key, jobs in jobs_of_rule.items():
        groups[jobs].append(first[key])
    return groups


def plan_files(groups: dict[frozenset, list]) -> list[tuple[str, tuple[int, ...], list]]:
    """Return the name, jobs, and rules of every file, in the order in which jobs run them."""
    files = []
    other = defaultdict(list)
    # Rules that many jobs need come first: they are the most useful ones.
    for jobs, rules in sorted(groups.items(), key=lambda item: (-len(item[0]), sorted(item[0]))):
        if len(rules) < SMALLEST_FILE:
            for job in jobs:
                other[job].extend(rules)
            continue
        name = "jobs-" + "-".join(map(str, sorted(jobs)))
        parts = [rules[at : at + LARGEST_FILE] for at in range(0, len(rules), LARGEST_FILE)]
        for number, part in enumerate(parts, start=1):
            suffix = f"-part{number}" if len(parts) > 1 else ""
            files.append((f"{name}{suffix}.rule", tuple(sorted(jobs)), part))
    return [(f"job-{job}-other.rule", (job,), rules) for job, rules in sorted(other.items())] + files


def main() -> int:
    sources = job_files("SOURCES", RULES / "rules.config")
    files = plan_files(collect(sources))
    OUTPUT.mkdir(exist_ok=True)
    for path in OUTPUT.glob("*.rule"):
        path.unlink()
    for name, jobs, rules in files:
        origins = sorted({origin for _, origin in rules}, key=str.lower)
        with (OUTPUT / name).open("wb") as stream:
            stream.write(
                b"# Generated by scripts/rules/unique.py, do not edit. Jobs: "
                + ", ".join(map(str, jobs)).encode() + b"\n"
                + b"# From: " + ", ".join(origins).encode() + b"\n"
            )
            stream.writelines(rule + b"\n" for rule, _ in rules)
        print(f"{name}: {len(rules)} rules")
    with (OUTPUT / "jobs.config").open("w", encoding="utf-8") as stream:
        stream.write(
            "# Generated by scripts/rules/unique.py, do not edit. Every job has each rule once.\n"
        )
        for job in sources:
            stream.write(f"\nJOB_{job}_RULES=(\n")
            for name, jobs, _ in files:
                if job in jobs:
                    stream.write(f'    "scripts/rules/unique/{name}"\n')
            stream.write(")\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
