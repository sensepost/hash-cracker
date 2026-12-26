"""Reads how many rule files a job uses, for tests that count the Hashcat runs of a job."""
import re
from pathlib import Path

CONFIG = Path(__file__).resolve().parents[1] / "scripts" / "rules" / "unique" / "jobs.config"


def rule_file_count(job):
    files = re.search(rf"^JOB_{job}_RULES=\((.*?)^\)", CONFIG.read_text(), re.M | re.S)[1]
    return files.count('.rule"')
