"""Byte-level contract for shared potfile and wordlist decoding."""
import hashlib
import json
import math
import os
import platform
import shlex
import shutil
import subprocess
import sys
import unittest
from pathlib import Path

from rule_files import rule_file_count

REPO = Path(__file__).resolve().parents[1]
READER = REPO / "scripts" / "plaintexts.py"


class PlaintextTests(unittest.TestCase):
    def decode(self, data, kind="potfile", skip_unrepresentable_hex=False):
        command = [sys.executable, str(READER)]
        if skip_unrepresentable_hex:
            command.append("--skip-unrepresentable-hex")
        command.extend(("--input-kind", kind))
        return subprocess.run(
            command,
            input=data,
            capture_output=True,
            cwd=REPO,
            env=dict(os.environ, LC_ALL="C", PYTHONDONTWRITEBYTECODE="1"),
        )

    def test_plain_and_hex_records_preserve_bytes_and_last_colon(self):
        result = self.decode(
            b"h:salt:password\r\n"
            b"h:$HEX[70617373776f7264]\n"
            b"h:$HEX[613A62]\n"
            b"h:$HEX[c3a9]\n"
            b"h:$HEX[]\n"
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, b"password\npassword\na:b\n\xc3\xa9\n\n")
        self.assertEqual(result.stderr, b"")

    def test_wordlist_preserves_colons_and_empty_records(self):
        result = self.decode(b"a:b\n$HEX[613A62]\n\nlast", "wordlist")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, b"a:b\na:b\n\nlast\n")

    def test_plain_high_bytes_and_final_record_without_newline(self):
        result = self.decode(b"h:\xff\nlast\xfe")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, b"\xff\nlast\xfe\n")

    def test_malformed_hex_and_unrepresentable_bytes_fail(self):
        cases = (
            (b"h:$HEX[gg]\n", b"malformed $HEX record"),
            (b"h:$HEX[41\n", b"malformed $HEX record"),
            (b"h:$HEX[1]\n", b"odd-length $HEX record"),
            (
                b"h:$HEX[00]\n",
                b"NUL, LF and CR bytes cannot be transformed as text lines",
            ),
            (
                b"h:$HEX[0a]\n",
                b"NUL, LF and CR bytes cannot be transformed as text lines",
            ),
            (
                b"h:$HEX[0d]\n",
                b"NUL, LF and CR bytes cannot be transformed as text lines",
            ),
            (
                b"h:raw\x00word\n",
                b"NUL and CR bytes cannot be transformed as text lines",
            ),
            (
                b"h:raw\rword\n",
                b"NUL and CR bytes cannot be transformed as text lines",
            ),
        )
        for data, diagnostic in cases:
            with self.subTest(data=data):
                result = self.decode(data)
                self.assertEqual(result.returncode, 1)
                self.assertEqual(result.stdout, b"")
                self.assertEqual(
                    result.stderr,
                    b"plaintext reader: line 1: " + diagnostic + b"\n",
                )

    def test_invalid_later_line_reports_its_number_after_prior_output(self):
        result = self.decode(b"h:valid\nh:raw\x00invalid\n")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, b"valid\n")
        self.assertEqual(
            result.stderr,
            b"plaintext reader: line 2: "
            b"NUL and CR bytes cannot be transformed as text lines\n",
        )

    def test_processor_mode_skips_valid_hex_controls_and_preserves_safe_records(self):
        result = self.decode(
            b"h:first\n"
            b"h:$HEX[610062]\n"
            b"h:$HEX[610a62]\n"
            b"h:$HEX[610d62]\n"
            b"h:$HEX[]\n"
            b"h:last",
            skip_unrepresentable_hex=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, b"first\n\nlast\n")
        self.assertEqual(
            result.stderr,
            b"plaintext reader: line 2: skipping valid $HEX candidate with decoded "
            b"NUL byte(s); it cannot be transformed as a text line\n"
            b"plaintext reader: line 3: skipping valid $HEX candidate with decoded "
            b"LF byte(s); it cannot be transformed as a text line\n"
            b"plaintext reader: line 4: skipping valid $HEX candidate with decoded "
            b"CR byte(s); it cannot be transformed as a text line\n"
            b"plaintext reader: skipped 3 valid $HEX candidate(s) with "
            b"unrepresentable decoded bytes\n",
        )

    def test_processor_mode_keeps_wordlist_binary_skip_and_fatal_checks(self):
        wordlist = self.decode(
            b"a:b\n$HEX[410a42]\nlast\n",
            "wordlist",
            skip_unrepresentable_hex=True,
        )
        self.assertEqual(wordlist.returncode, 0, wordlist.stderr)
        self.assertEqual(wordlist.stdout, b"a:b\nlast\n")
        self.assertIn(b"line 2: skipping valid $HEX candidate", wordlist.stderr)

        malformed = self.decode(
            b"h:before\nh:$HEX[00]\nh:$HEX[610]\nh:after\n",
            skip_unrepresentable_hex=True,
        )
        self.assertEqual(malformed.returncode, 1)
        self.assertEqual(malformed.stdout, b"before\n")
        self.assertEqual(
            malformed.stderr,
            b"plaintext reader: line 2: skipping valid $HEX candidate with decoded "
            b"NUL byte(s); it cannot be transformed as a text line\n"
            b"plaintext reader: line 3: odd-length $HEX record\n"
            b"plaintext reader: skipped 1 valid $HEX candidate(s) with "
            b"unrepresentable decoded bytes\n",
        )

        for data, diagnostic in (
            (b"h:raw\x00word\n", b"NUL and CR bytes cannot be transformed"),
            (b"h:raw\rword\n", b"NUL and CR bytes cannot be transformed"),
        ):
            with self.subTest(data=data):
                raw = self.decode(data, skip_unrepresentable_hex=True)
                self.assertEqual(raw.returncode, 1)
                self.assertEqual(raw.stdout, b"")
                self.assertIn(diagnostic, raw.stderr)

    def test_processor_mode_fails_when_every_record_is_unrepresentable(self):
        result = self.decode(
            b"h:$HEX[00]\nh:$HEX[0a]\nh:$HEX[0d]\n",
            skip_unrepresentable_hex=True,
        )
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, b"")
        self.assertIn(b"skipped 3 valid $HEX candidate(s)", result.stderr)
        self.assertIn(b"no transformable plaintext records remain", result.stderr)


class PlaintextProcessorTests(unittest.TestCase):
    def setUp(self):
        import tempfile

        self.temp = tempfile.TemporaryDirectory(prefix="hash-cracker-plaintext-")
        self.root = Path(self.temp.name)
        self.tmp_dir = self.root / "tmp"
        self.tmp_dir.mkdir()
        self.capture_dir = self.root / "captures"
        self.capture_dir.mkdir()
        self.potfile = self.root / "potfile"
        self.hashlist = self.root / "hashes"
        self.wordlist = self.root / "words"
        self.wordlist2 = self.root / "words2"
        self.hashcat_calls = self.root / "hashcat-calls"
        self.preprocess_capture = self.root / "preprocessed-input"
        self.common_substr = self.root / "common-substr"
        self.fake_hashcat = self.root / "hashcat"

        self.hashlist.write_bytes(b"hash\n")
        self.wordlist.write_bytes(b"password\n")
        self.wordlist2.write_bytes(b"welcome\n")
        self.common_substr.write_text(
            "#!/bin/sh\n"
            "set -eu\n"
            "for path do :; done\n"
            "cp \"$path\" \"$PREPROCESS_CAPTURE\"\n"
            "printf 'generated\\n'\n"
        )
        self.common_substr.chmod(0o700)
        self.fake_hashcat.write_text(
            "#!/bin/sh\n"
            "set -eu\n"
            "printf 'call\\n' >>\"$HASHCAT_CALLS\"\n"
            "call_count=$(wc -l <\"$HASHCAT_CALLS\" | tr -d '[:space:]')\n"
            "for argument do\n"
            "    case \"$argument\" in\n"
            "        *hash-cracker-tmp.*)\n"
            "            if [ -f \"$argument\" ]; then\n"
            "                cp \"$argument\" \"$HASHCAT_CAPTURE_DIR/input-$call_count\"\n"
            "                break\n"
            "            fi\n"
            "            ;;\n"
            "    esac\n"
            "done\n"
        )
        self.fake_hashcat.chmod(0o700)
        config = self.root / "hash-cracker.conf"
        config.write_text(
            "\n".join(
                (
                    f"HASHCAT=({shlex.quote(str(self.fake_hashcat))})",
                    "DEVICE=1",
                    "HASHTYPE=1000",
                    f"HASHLIST={shlex.quote(str(self.hashlist))}",
                    f"POTFILE={shlex.quote(str(self.potfile))}",
                    f"WORDLIST={shlex.quote(str(self.wordlist))}",
                    f"WORDLIST2={shlex.quote(str(self.wordlist2))}",
                )
            )
            + "\n"
        )
        self.env = dict(
            os.environ,
            HASH_CRACKER_CONFIG=str(config),
            SESSION_LOG_DIR=str(self.root / "logs"),
            COMMON_SUBSTR_BIN=str(self.common_substr),
            HASHCAT_CALLS=str(self.hashcat_calls),
            HASHCAT_CAPTURE_DIR=str(self.capture_dir),
            PREPROCESS_CAPTURE=str(self.preprocess_capture),
            TMPDIR=str(self.tmp_dir),
            LC_ALL="en_US.UTF-8",
            NO_COLOR="1",
            PYTHONDONTWRITEBYTECODE="1",
        )

    def tearDown(self):
        self.temp.cleanup()

    def run_job(self, job, input_data=None):
        return self.run_cli("--job", str(job), input_data=input_data)

    def run_cli(self, *args, input_data=None):
        return subprocess.run(
            ["/bin/bash", "./hash-cracker.sh", "--no-session-log", *args],
            cwd=REPO,
            env=self.env,
            input=input_data,
            capture_output=True,
            text=True,
            timeout=60,
        )

    def test_jobs_10_and_19_process_plain_and_hex_candidates(self):
        self.potfile.write_bytes(
            b"hash:password123\n"
            b"hash:$HEX[70617373776f72643037]\n"
            b"hash:$HEX[c3a9]\n"
        )

        prefix_suffix = self.run_job(10)
        self.assertEqual(
            prefix_suffix.returncode, 0, prefix_suffix.stdout + prefix_suffix.stderr
        )
        self.assertEqual(
            self.preprocess_capture.read_bytes(),
            b"password07\npassword123\n\xc3\xa9\n",
        )
        self.assertEqual(self.hashcat_calls.read_text().splitlines(), ["call", "call"])

        self.hashcat_calls.unlink()
        self.preprocess_capture.unlink()
        for path in self.capture_dir.iterdir():
            path.unlink()

        digit_removal = self.run_job(19)
        self.assertEqual(
            digit_removal.returncode, 0, digit_removal.stdout + digit_removal.stderr
        )
        self.assertEqual(
            (self.capture_dir / "input-1").read_bytes(),
            b"password\n\xc3\xa9\n",
        )
        self.assertEqual(len(self.hashcat_calls.read_text().splitlines()), 6 + rule_file_count(19))

    def test_jobs_accept_passwords_and_usernames_that_are_not_utf8(self):
        self.hashlist.write_bytes(b"HOST\\Andr\xe9:500:aa:bb:::\nzoe:501:aa:cc:::\n")
        self.potfile.write_bytes(
            b"hash:zebra1\nhash:$HEX[436166e931]\nhash:\xe9t\xe9\nhash:Zebra2\nhash:apple\n"
        )
        words = b"Caf\xe91\nZebra2\napple\nzebra1\n\xe9t\xe9\n"

        for job, expected in (
            (9, words),
            (10, words),
            (11, words),
            (16, b"Andr\xe9\nzoe\n"),
            (19, b"Caf\xe9\nZebra\napple\nzebra\n\xe9t\xe9\n"),
        ):
            with self.subTest(job=job):
                result = self.run_job(job)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertEqual(result.stderr, "")
                source = self.capture_dir / "input-1"
                if job in (10, 11):
                    source = self.preprocess_capture
                self.assertEqual(source.read_bytes(), expected)
                self.assertEqual(list(self.tmp_dir.iterdir()), [])
                self.hashcat_calls.unlink()

    def test_jobs_16_17_and_19_send_each_candidate_once(self):
        self.hashlist.write_text(
            "HOST1\\Administrator:500:aa:bb:::\n"
            "HOST2\\Administrator:500:aa:cc:::\n"
            "HOST2\\backup:1001:aa:dd:::\n"
            "backup:1001:aa:ee:::\n"
        )
        # Digits only: the empty base word makes Hashcat try the masks alone.
        passwords = [f"Summer{year}" for year in range(2000, 2025)] + ["123456"]
        self.potfile.write_text("".join(f"hash:{word}\n" for word in passwords))
        markov_helper = self.root / "mkpass"
        markov_helper.write_text(
            "#!/bin/sh\nprintf 'red\\nblue\\nred\\n\\303\\251\\nblue\\nred\\n'\n"
        )
        markov_helper.chmod(0o700)
        self.env["MKPASS_BIN"] = str(markov_helper)

        for job, arguments, input_data, calls, expected in (
            (16, ("--job", "16"), None, 1 + rule_file_count(16), b"Administrator\nbackup\n"),
            (17, (), "17\np\n2\n6\nn\n0\n", 1, b"blue\nred\n\xc3\xa9\n"),
            (19, ("--job", "19"), None, 6 + rule_file_count(19), b"\nSummer\n"),
        ):
            with self.subTest(job=job):
                self.hashcat_calls.unlink(missing_ok=True)
                result = self.run_cli(*arguments, input_data=input_data)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertEqual(
                    len(self.hashcat_calls.read_text().splitlines()), calls
                )
                for call in range(1, calls + 1):
                    self.assertEqual(
                        (self.capture_dir / f"input-{call}").read_bytes(), expected
                    )
                if job == 17:
                    self.assertIn("Markov passwords: 3 unique of 6", result.stdout)
                self.assertEqual(list(self.tmp_dir.iterdir()), [])

    def use_enchant_stand_in(self):
        """Provide the pyenchant calls PACK rulegen makes, without its dictionaries."""
        modules = self.root / "modules"
        modules.mkdir()
        (modules / "enchant.py").write_text(
            "class Dict:\n"
            "    class provider:\n"
            "        name = desc = file = 'stand-in'\n"
            "    def __init__(self, *args): pass\n"
            "    def check(self, word): return True\n"
            "    def suggest(self, word): return [word]\n"
            "class Broker:\n"
            "    def set_ordering(self, *args): pass\n"
        )
        self.env["PYTHONPATH"] = str(modules)

    def test_pack_jobs_accept_plaintexts_that_are_not_utf8(self):
        self.use_enchant_stand_in()
        self.potfile.write_bytes(b"hash:Password1\nhash:$HEX[436166e931]\n")

        for job in (12, 13):
            with self.subTest(job=job):
                self.hashcat_calls.unlink(missing_ok=True)
                result = self.run_job(job)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                # Python 3.12 and newer print a warning for invalid escape sequences.
                self.assertEqual(result.stderr, "")
                self.assertEqual(self.hashcat_calls.read_text().splitlines(), ["call"])
                self.assertEqual(list(self.tmp_dir.iterdir()), [])
                if job == 12:
                    self.assertIn(
                        "Skipped 1 passwords with non ascii characters", result.stdout
                    )
                else:
                    self.assertIn(
                        b"?u?l?l?l?l?l?l?l?d\n",
                        (self.capture_dir / "input-1").read_bytes(),
                    )

    def test_pack_rule_job_creates_its_own_work_directory(self):
        self.use_enchant_stand_in()
        self.potfile.write_bytes(b"hash:Password123\nhash:Summer2024!\n")
        other = self.root / "other-file"
        directory_mode = self.root / "directory-mode"
        self.env["OTHER_FILE"] = str(other)
        self.env["DIRECTORY_MODE"] = str(directory_mode)
        self.fake_hashcat.write_text(
            "#!/bin/sh\n"
            "set -eu\n"
            "for argument do\n"
            "    case \"$argument\" in\n"
            "        */analysis-sorted.rule)\n"
            "            ls -ld \"${argument%/*}\" >\"$DIRECTORY_MODE\"\n"
            "            cp \"$argument\" \"$HASHCAT_CAPTURE_DIR/rules\"\n"
            "            ;;\n"
            "    esac\n"
            "done\n"
        )
        # Prepare a directory next to each temporary file before the job uses it.
        binaries = self.root / "bin"
        binaries.mkdir()
        wrapper = binaries / "mktemp"
        wrapper.write_text(
            "#!/bin/sh\n"
            f"path=$({shlex.quote(shutil.which('mktemp'))} \"$@\") || exit 1\n"
            "if [ -f \"$path\" ]; then\n"
            "    mkdir \"$path.work\"\n"
            "    ln -s \"$OTHER_FILE\" \"$path.work/analysis-sorted.rule\"\n"
            "fi\n"
            "printf '%s\\n' \"$path\"\n"
        )
        wrapper.chmod(0o700)
        manifest = self.root / "campaign.json"
        workspace = Path(f"{manifest}.state") / "workspace"
        stale = workspace / "step-001-job-12-packrule-0.work"

        for mode in ("job", "campaign"):
            with self.subTest(mode):
                other.write_text("keep\n")
                directory_mode.unlink(missing_ok=True)
                if mode == "job":
                    path = self.env["PATH"]
                    self.env["PATH"] = f"{binaries}{os.pathsep}{path}"
                    result = self.run_job(12)
                    self.env["PATH"] = path
                else:
                    planned = self.run_cli("--plan", "12", "--output", str(manifest))
                    self.assertEqual(planned.returncode, 0, planned.stdout + planned.stderr)
                    stale.mkdir(parents=True, mode=0o755)
                    (stale / "analysis-sorted.rule").symlink_to(other)
                    result = self.run_cli("--execute", str(manifest))
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertEqual(other.read_text(), "keep\n")
                self.assertEqual((self.capture_dir / "rules").read_bytes(), b":\n")
                self.assertTrue(directory_mode.read_text().startswith("drwx------"))
        self.assertEqual(list(workspace.rglob("*")), [])
        left = [path.name for path in self.tmp_dir.iterdir()]
        self.assertTrue(left)
        self.assertEqual([name for name in left if not name.endswith(".work")], [])

    def test_pack_rule_campaign_leaves_no_plaintext_files(self):
        self.use_enchant_stand_in()
        self.potfile.write_bytes(b"hash:Password123\nhash:Summer2024!\n")
        manifest = self.root / "campaign.json"
        for arguments in (("--plan", "12", "--output"), ("--execute",)):
            result = self.run_cli(*arguments, str(manifest))
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(json.loads(manifest.read_text())["status"], "completed")
        self.assertTrue(self.hashcat_calls.exists())
        workspace = Path(f"{manifest}.state") / "workspace"
        self.assertEqual(list(workspace.rglob("*")), [])

    def test_potfile_jobs_explain_an_empty_potfile(self):
        self.use_enchant_stand_in()
        self.potfile.write_bytes(b"")

        for job in (9, 10, 11, 12, 13, 14, 19):
            with self.subTest(job=job):
                result = self.run_job(job)
                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                self.assertIn(
                    "No cracked plaintexts available yet; "
                    "run a wordlist or brute-force job first.",
                    result.stderr,
                )
                self.assertNotIn("Traceback", result.stdout + result.stderr)
                self.assertFalse(self.hashcat_calls.exists())
                self.assertEqual(list(self.tmp_dir.iterdir()), [])

    def test_jobs_explain_when_no_candidates_can_be_derived(self):
        self.use_enchant_stand_in()
        self.common_substr.write_text("#!/bin/sh\nexit 0\n")
        self.potfile.write_bytes(b"hash:\n")

        for job in (10, 11, 12, 13, 14):
            with self.subTest(job=job):
                result = self.run_job(job)
                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                self.assertIn("there are not enough cracked plaintexts", result.stdout)
                self.assertNotIn("Traceback", result.stdout + result.stderr)
                self.assertFalse(self.hashcat_calls.exists())
                self.assertEqual(list(self.tmp_dir.iterdir()), [])

    def test_preset_stops_with_an_explanation_when_nothing_is_cracked(self):
        self.potfile.write_bytes(b"")

        result = self.run_cli("--preset", "quick")

        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("No cracked plaintexts available yet", result.stderr)
        self.assertIn("planned: 2 | completed: 1 | failed: 1", result.stdout)

    def test_pack_rule_job_runs_every_different_rule_once(self):
        self.use_enchant_stand_in()
        # An empty queue does not mean that the analysis is finished.
        with (self.root / "modules" / "enchant.py").open("a") as module:
            module.write(
                "import multiprocessing.queues, time\n"
                "multiprocessing.queues.Queue.empty = lambda queue: True\n"
                "def slow_check(self, word):\n"
                "    time.sleep(0.5)\n"
                "    return False\n"
                "Dict.check = slow_check\n"
                "Dict.suggest = lambda self, word: [word.lower()]\n"
            )
        self.potfile.write_bytes(
            b"hash:Password1\nhash:Welcome2\nhash:Summer3\nhash:Winter3\n"
        )

        result = self.run_job(12)

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        rules = (self.capture_dir / "input-1").read_text().splitlines()
        self.assertEqual(rules[0], "c $3", "the most frequent rule comes first")
        self.assertEqual(sorted(rules), ["c $1", "c $2", "c $3"])

    def test_pack_mask_job_keeps_every_mask_within_the_limit(self):
        sizes = {"l": 26, "u": 26, "d": 10, "s": 33}

        def masks(passwords, **settings):
            self.potfile.write_text("".join(f"hash:{word}\n" for word in passwords))
            self.hashcat_calls.unlink(missing_ok=True)
            self.env.update(settings)
            result = self.run_job(13)
            if result.returncode != 0:
                self.assertFalse(self.hashcat_calls.exists())
                return result.stdout
            return (self.capture_dir / "input-1").read_text().splitlines()

        def seconds(mask, speed=14_000_000_000):
            return math.prod(sizes[name] for name in mask[1::2]) / speed

        ten = (
            "Welcome01 Welcome1 Summer2024 Summer24 Winter2023 "
            "password letmein football dragon123 Autumn2022!"
        ).split()
        for passwords in (ten, ["Welcome01", "Rotterdam2023!", "Correct-Horse-9"]):
            found = masks(passwords)
            self.assertIn("?u?l?l?l?l?l?l?d?d", found)
            self.assertLess(max(map(seconds, found)), 1001)

        slower = masks(ten, MASK_SPEED="100000000")
        self.assertLess(len(slower), len(masks(ten, MASK_SPEED="14000000000")))
        self.assertLess(max(seconds(mask, 100_000_000) for mask in slower), 1001)
        shorter = masks(ten, MASK_SECONDS="10")
        self.assertLess(max(map(seconds, shorter)), 11)
        self.assertIn(
            "No mask of the cracked passwords fits in 10 seconds", masks(ten, MASK_SPEED="1")
        )

    def test_exported_potfile_totals_match_a_fresh_recount(self):
        start = b"h1:aaa\nh2:bbb\n"
        incremental = "Stats refresh mode: incremental"
        recount = "Stats refresh mode: full recount"
        cases = (
            # name, potfile before, change made while the job runs, refresh path
            ("append", start, "printf 'h3:ddd\\nh4:aaa\\n' >>\"$P\"", incremental),
            ("append not UTF-8", start, "printf 'h3:\\351t\\351\\n' >>\"$P\"", incremental),
            ("not UTF-8", b"h1:\xe9\nh2:bbb\n", "printf 'h1:aaa\\n' >\"$P\"", recount),
            ("append to empty", b"", "printf 'h3:ddd\\n' >>\"$P\"", incremental),
            (
                "append without final newline",
                start,
                "printf 'h3:ddd\\nh4:eee' >>\"$P\"",
                incremental,
            ),
            (
                "append to incomplete line",
                b"h1:aaa\nh2:bb",
                "printf 'b\\nh3:ddd\\n' >>\"$P\"",
                recount,
            ),
            (
                "same-size replacement",
                start,
                "printf 'h1:ccc\\nh2:ccc\\n' >\"$P.new\"; mv \"$P.new\" \"$P\"",
                recount,
            ),
            (
                "delete and recreate",
                start,
                "rm \"$P\"; printf 'h1:ccc\\nh2:ccc\\n' >\"$P\"",
                recount,
            ),
            (
                "same-size edit in place",
                start,
                "printf 'h1:ccc\\nh2:ccc\\n' >\"$P\"",
                recount,
            ),
            (
                "larger replacement",
                start,
                "printf 'h1:x\\nh2:x\\nh3:x\\nh4:x\\nh5:x\\n' >\"$P\"",
                recount,
            ),
            ("truncation", start, "printf 'h1:aaa\\n' >\"$P\"", recount),
            (
                "append after losing the cache",
                start,
                "rm \"$TMPDIR\"/hash-cracker-unique.*; printf 'h3:aaa\\n' >>\"$P\"",
                recount,
            ),
            ("unchanged", start, ":", None),
        )
        export = self.root / "stats.json"
        self.env["P"] = str(self.potfile)
        for name, before, change, path in cases:
            with self.subTest(name):
                self.potfile.write_bytes(before)
                self.hashcat_calls.unlink(missing_ok=True)
                self.fake_hashcat.write_text(
                    "#!/bin/sh\n"
                    "set -eu\n"
                    "[ ! -e \"$HASHCAT_CALLS\" ] || exit 0\n"
                    ": >\"$HASHCAT_CALLS\"\n"
                    f"{change}\n"
                )
                result = self.run_cli(
                    "--stats-debug", "--stats-export", str(export), "--job", "1"
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertTrue(self.hashcat_calls.exists())
                self.assertEqual(result.stderr, "")
                after = self.potfile.read_bytes()
                self.assertEqual(
                    json.loads(export.read_text())["potfile_totals"],
                    {
                        "lines": after.count(b"\n"),
                        "unique_plaintexts": len(
                            {line.rsplit(b":", 1)[-1] for line in after.splitlines()}
                        ),
                        "bytes": len(after),
                    },
                )
                # The first count of the session is always a full one.
                refreshes = [
                    line for line in result.stdout.splitlines() if "refresh mode" in line
                ][1:]
                if path is None:
                    self.assertEqual(refreshes, [])
                else:
                    self.assertTrue(refreshes)
                    for line in refreshes:
                        self.assertIn(path, line)

    def test_json_text_keeps_non_ascii_characters(self):
        text = 'caf\u00e9 \u20ac "C:\\new"\n\r\t\x01\x1f\x7f'
        result = subprocess.run(
            ["/bin/bash", "-c", 'source hash-cracker.sh; json_escape "$1"', "_", text],
            cwd=REPO, env=self.env, capture_output=True, timeout=60,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(b'"' + result.stdout + b'"'), text)

    def test_export_includes_a_long_log_history(self):
        logs = self.root / "logs \u00e9"
        logs.mkdir()
        self.env["SESSION_LOG_DIR"] = str(logs)
        stamp = "2026-01-01 00:00:00+0000"
        lines, history = [], []
        for number in range(5000):
            message = (
                f"Session stats: new +{number} lines, -2 unique, +7 bytes | total cracked "
                f"passwords in potfile: {number + 5} lines | input hashes: 4 unique"
            )
            lines.append(f"[{stamp}] {message}")
            history.append(
                {
                    "timestamp": stamp,
                    "message": message,
                    "session": {
                        "new_cracks_lines": number, "new_unique": -2, "growth_bytes": 7,
                    },
                    "potfile": {"total_cracked_lines": number + 5},
                    "input_hashes": {"unique": 4},
                }
            )
        message = 'caf\u00e9 "C:\\new" & %s\ttab \x01\x1f\x7f\r'
        lines += [f"[{stamp}] {message}", message, ""]
        history += [
            {"timestamp": stamp, "message": message},
            {"timestamp": "", "message": message},
            {"timestamp": "", "message": ""},
        ]
        older = logs / "session-20260101-000000-1.log"
        newer = logs / "session-20260102-000000-1.log"
        older.write_bytes("".join(f"{line}\n" for line in lines[:4000]).encode())
        newer.write_bytes("".join(f"{line}\n" for line in lines[4000:]).encode())
        for index, entry in enumerate(history):
            entry["source"] = str(older if index < 4000 else newer)
        self.potfile.write_bytes(b"hash:password\n")
        export = self.root / "stats \u00e9.json"

        # The time limit of run_cli applies: a slow exporter needs a minute or more.
        result = self.run_cli(
            "--stats-export", str(export), "--stats-export-scope", "all", "--job", "99"
        )

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(result.stderr, "")
        self.assertEqual(json.loads(export.read_text("utf-8"))["history"], history)

    def run_rulegen(self):
        return subprocess.run(
            [
                sys.executable,
                str(REPO / "scripts/extensions/pack/rulegen.py"),
                str(self.root / "missing"),
            ],
            cwd=self.root,
            env=self.env,
            capture_output=True,
            text=True,
            timeout=60,
        )

    def test_rulegen_exits_when_its_input_cannot_be_opened(self):
        self.use_enchant_stand_in()
        result = self.run_rulegen()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("FileNotFoundError", result.stderr)

    def test_rulegen_explains_a_missing_dictionary(self):
        self.use_enchant_stand_in()
        with (self.root / "modules" / "enchant.py").open("a") as module:
            module.write(
                "class errors:\n"
                "    class DictNotFoundError(Exception): pass\n"
                "def Dict(*args):\n"
                "    raise errors.DictNotFoundError\n"
            )
        result = self.run_rulegen()
        self.assertEqual(result.returncode, 1)
        self.assertIn("No English dictionary found", result.stderr)
        self.assertNotIn("Traceback", result.stderr)

    def test_bundled_helpers_match_their_checksums(self):
        # CI builds the helpers from their sources and compares them with the same checksums.
        extensions = REPO / "scripts" / "extensions"
        expected = {}
        for line in (extensions / "SHA256SUMS").read_text().splitlines():
            checksum, name = line.split()
            expected[name] = checksum
        helpers = [*extensions.glob("common-substr-*"), *extensions.glob("mkpass-*")]
        self.assertEqual(len(helpers), 6)
        self.assertEqual(
            {path.name: hashlib.sha256(path.read_bytes()).hexdigest() for path in helpers},
            expected,
        )

    @unittest.skipUnless(
        (platform.system(), platform.machine())
        in {("Darwin", "arm64"), ("Linux", "x86_64"), ("Linux", "aarch64")},
        "no bundled helpers for this platform",
    )
    def test_bundled_helpers_generate_candidates(self):
        del self.env["COMMON_SUBSTR_BIN"]
        self.potfile.write_bytes(
            b"hash:red2025\nhash:blue2024\nhash:red2024\nhash:blue2025\n"
        )
        prefixes = "bl blu blue blue2 blue20 blue202 re red red2 red20 red202"
        suffixes = "24 25 024 025 2024 2025"
        substrings = (
            f"{prefixes} {suffixes} 02 20 202 d2 d20 d202 e2 e20 e202 "
            "ed ed2 ed20 ed202 lu lue lue2 lue20 lue202 ue ue2 ue20 ue202"
        )

        # The helpers write their results in no fixed order.
        for job, expected in ((10, (prefixes, suffixes)), (11, (substrings,))):
            with self.subTest(job=job):
                self.hashcat_calls.unlink(missing_ok=True)
                result = self.run_job(job)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                for call, candidates in enumerate(expected, start=1):
                    captured = (self.capture_dir / f"input-{call}").read_text()
                    self.assertEqual(
                        sorted(captured.splitlines()), sorted(candidates.split())
                    )
                self.assertEqual(list(self.tmp_dir.iterdir()), [])

        with self.subTest(job=17):
            self.hashcat_calls.unlink(missing_ok=True)
            # Potfile, minimum length 2, 500 passwords, no rules, then quit.
            result = self.run_cli(input_data="17\np\n2\n500\nn\n0\n")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("Markov-chain processing done", result.stdout)
            generated = (self.capture_dir / "input-1").read_text().splitlines()
            # Four short passwords cannot give 500 different ones.
            self.assertIn(
                f"Markov passwords: {len(generated)} unique of 500", result.stdout
            )
            self.assertEqual(len(generated), len(set(generated)))
            self.assertTrue(0 < len(generated) < 500)
            for password in generated:
                self.assertRegex(password, r"\A[bluerd0245]{2,}\Z")
            self.assertEqual(list(self.tmp_dir.iterdir()), [])

    def test_invalid_job_10_and_19_inputs_skip_hashcat_and_clean_candidates(self):
        for job in (10, 19):
            with self.subTest(job=job):
                self.potfile.write_bytes(b"hash:valid\nhash:raw\x00invalid\n")
                result = self.run_job(job)
                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                self.assertIn("plaintext reader: line 2:", result.stderr)
                self.assertFalse(self.hashcat_calls.exists())
                self.assertFalse(self.preprocess_capture.exists())
                self.assertEqual(list(self.tmp_dir.iterdir()), [])

    def test_job_9_skips_binary_candidates_and_processes_safe_records(self):
        self.potfile.write_bytes(
            b"hash:ordinary\n"
            b"hash:$HEX[610062]\n"
            b"hash:later\n"
        )

        result = self.run_job(9)

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn(
            "plaintext reader: line 2: skipping valid $HEX candidate with decoded NUL",
            result.stderr,
        )
        self.assertIn("skipped 1 valid $HEX candidate(s)", result.stderr)
        self.assertTrue(self.hashcat_calls.exists())
        self.assertEqual(
            (self.capture_dir / "input-1").read_bytes(), b"later\nordinary\n"
        )
        self.assertEqual(list(self.tmp_dir.iterdir()), [])

    def test_jobs_9_10_and_19_all_binary_candidates_skip_hashcat_and_clean(self):
        for job in (9, 10, 19):
            with self.subTest(job=job):
                self.potfile.write_bytes(b"hash:$HEX[610062]\n")
                result = self.run_job(job)

                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                self.assertIn("no transformable plaintext records remain", result.stderr)
                self.assertFalse(self.hashcat_calls.exists())
                self.assertFalse(self.preprocess_capture.exists())
                self.assertEqual(list(self.tmp_dir.iterdir()), [])

    def test_job_9_later_malformed_hex_after_skip_still_blocks_hashcat(self):
        self.potfile.write_bytes(
            b"hash:ordinary\n"
            b"hash:$HEX[610062]\n"
            b"hash:$HEX[610]\n"
            b"hash:later\n"
        )

        result = self.run_job(9)

        self.assertEqual(result.returncode, 1)
        self.assertIn(
            "plaintext reader: line 3: odd-length $HEX record", result.stderr
        )
        self.assertEqual(
            result.stderr.count("plaintext reader: skipped 1 valid $HEX candidate(s)"),
            1,
        )
        self.assertNotIn("610062", result.stderr)
        self.assertNotIn("ordinary", result.stderr)
        self.assertFalse(self.hashcat_calls.exists())
        self.assertEqual(list(self.tmp_dir.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
