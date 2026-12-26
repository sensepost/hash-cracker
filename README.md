# hash-cracker

Simple Bash wrapper around `hashcat` for running a curated set of cracking workflows from an interactive menu. Background and usage philosophy are covered in [this blog post](https://sensepost.com/blog/2023/hash-cracker-password-cracking-done-effectively/).

Useful wordlist sources:

- <https://weakpass.com/>
- <https://hashmob.net/>

Potfile-based processors decode valid `$HEX[...]` records automatically before generating candidates. To inspect these values yourself, see [hex-to-readable](https://github.com/crypt0rr/hex-to-readable) or use [CyberChef](https://cyberchef.offsec.nl/).

## Installation

```bash
git clone https://github.com/crypt0rr/hash-cracker
cd hash-cracker
chmod +x hash-cracker.sh
```

## Requirements

### Mandatory

- `hashcat` must be installed and executable
- `hash-cracker.conf` must exist in the repository root

At startup, `hash-cracker` checks that:

- `HASHCAT` points to an executable `hashcat` binary
- `POTFILE` is a regular file with read/write access, or can be created for a normal run
- the required config keys are set in `hash-cracker.conf`

When a normal run starts with a missing potfile, hash-cracker creates an empty
file with owner-only permissions and reports the path before continuing. The
parent directory must already exist and be writable. A directory, broken
symlink, or file without read/write access causes startup to fail. Dry runs,
doctor checks, and campaign execution or resume leave missing potfiles alone.

### Optional Dependencies

These are only needed for specific menu options.

#### Linux

- `python3`
  - Needed for options `9`–`14`, `17`, and `19` (plaintext extraction and processing)
  - Option `12` requires `pyenchant`:
  - `python3 -m pip install pyenchant==3.3.0`
- `cewl`
  - Needed for option `18`
- `common-substr` (bundled, for x86-64 and ARM64)
  - Needed for options `10` and `11`
- `mkpass` (bundled, for x86-64 and ARM64)
  - Needed for option `17` (Markov password generation)

#### macOS

- Bundled native helpers support Apple Silicon (`arm64`) only; Intel macOS is not supported for those workflows.
- `python3`
  - Needed for options `9`–`14`, `17`, and `19` (plaintext extraction and processing)
  - Option `12` requires `pyenchant`:
  - `python3 -m pip install pyenchant==3.3.0`
- `cewl` command in PATH, or `scripts/extensions/cewl/cewl.rb`
  - Needed for option `18`
- `common-substr` (bundled)
  - Needed for options `10` and `11`
- `mkpass` (bundled)
  - Needed for option `17` (Markov password generation)

#### Bundled helper programs

| Program | Source and commit | Licence |
| --- | --- | --- |
| `common-substr` | [sensepost/common-substr@a43aedc](https://github.com/sensepost/common-substr/tree/a43aedc2e423228f66f8ed186a40cf0a9d02ee40) | GPL-3.0 |
| `mkpass` | [bujimuji/markov-passwords@93fb3a7](https://github.com/bujimuji/markov-passwords/tree/93fb3a700c93fcb41161b991cadbb55c3b7b0bb5) | MIT |

[build.sh](scripts/extensions/build.sh) builds them with a fixed Go version, so everyone
gets the same files. CI builds them again when they change and compares the result with
[SHA256SUMS](scripts/extensions/SHA256SUMS). To check them yourself, with Go installed:

```bash
scripts/extensions/build.sh /tmp/helpers
diff /tmp/helpers/SHA256SUMS scripts/extensions/SHA256SUMS
(cd scripts/extensions && sha256sum --check SHA256SUMS)   # macOS: shasum -a 256 --check
```

For another processor, build the programs yourself and set `COMMON_SUBSTR_BIN` and
`MKPASS_BIN` to their paths in the environment.

The default smoke suite simulates Darwin on Linux and verifies the portable
shell filesystem paths without invoking native helpers. CI also runs the campaign
tests, and options `10`, `11`, and `17` with the bundled helpers, on Linux (x86-64 and
ARM64) and on Apple Silicon with macOS 26. All of these use a stand-in for Hashcat. Before
closing a macOS release validation, run option `12` with `pyenchant` and one job
with a real Hashcat on an Apple Silicon host; Intel macOS is not a supported target.

Notes:

- Option `13` uses the bundled PACK scripts and generates masks from the existing potfile. Set `MASK_SPEED` for slow hashes.

## Configuration

`hash-cracker.conf` is required and is loaded automatically on every start.

The configuration is sourced as trusted Bash code. Only use a configuration file you created or reviewed locally; do not point `HASH_CRACKER_CONFIG` at untrusted input.

The file must live in the repository root and define these settings:

- `HASHCAT` - path to the `hashcat` binary, preferably as a quoted Bash array assignment such as `HASHCAT=("/path with spaces/hashcat")`. Options do not work here; use `HASHCAT_ARGS`
- `DEVICE` - value passed to `hashcat -d`
- `HASHTYPE` - hash mode, for example `1000` for NTLM
- `HASHLIST` - file containing target hashes
- `POTFILE` - path to the potfile; a normal run creates it when it is missing
- `WORDLIST` - primary wordlist path
- `WORDLIST2` - secondary wordlist path used by combinator-style workflows

These settings are optional:

- `HASHCAT_ARGS` - extra options for every Hashcat attack, as a Bash array with options and values as separate elements, for example `HASHCAT_ARGS=(--username -w 3)`. Options that conflict with hash-cracker, such as `--session`, `--potfile-path`, `-m`, and `--speed-only`, are refused. Do not use `--remove` in a campaign: it changes the hashlist, and then a stopped campaign cannot be resumed.
- `MASK_SPEED` - guesses per second that job `13` calculates with (default `14000000000`, which fits a fast hash such as NTLM). Set it to the speed that Hashcat shows for your hash type; for salted hashes, divide it by the number of salts.
- `MASK_SECONDS` - the longest time that one mask of job `13` may take at that speed (default `1000`). The job stops adding masks once their total passes the same limit.

Current example:

```bash
# Hashcat path
HASHCAT=("/usr/local/bin/hashcat")

# Device to Use (hashcat -d $DEVICE)
DEVICE=1

# Hashtype
HASHTYPE=1000

# File containing target hashes
HASHLIST="input"

# Potfile you want to use
POTFILE="hash-cracker.pot"

# Wordlist(s)
WORDLIST="wordlists/ignis-1M.txt"
WORDLIST2="wordlists/ignis-1K.txt"
```

## Usage

Run from the repository root:

```bash
./hash-cracker.sh
```

With flags:

```bash
./hash-cracker.sh [FLAG]
```

Help:

```bash
./hash-cracker.sh --help
```

Show module descriptions:

```bash
./hash-cracker.sh --module-info
```

Search the hash types of the configured Hashcat:

```bash
./hash-cracker.sh --search ntlm
```

Run in dry-run mode:

```bash
./hash-cracker.sh --dry-run
```

List available jobs and exit:

```bash
./hash-cracker.sh --list-jobs
```

Run one job non-interactively:

```bash
./hash-cracker.sh --job 1
```

This works for jobs `1`, `9`-`14`, `16`, `19`, and `99`. The other jobs ask questions and need a terminal. Jobs `9`-`14` and `19` also need cracked passwords in the potfile.

List built-in presets:

```bash
./hash-cracker.sh --list-presets
```

Run a built-in preset:

```bash
./hash-cracker.sh --preset quick
```

Preset runs print a compact execution summary with each executed job, result, exit code, and duration.

Run with session logging disabled:

```bash
./hash-cracker.sh --no-session-log
```

Export stats JSON to a file:

```bash
./hash-cracker.sh --stats-export /tmp/hash-cracker-stats.json
```

Export stats JSON with full log history:

```bash
./hash-cracker.sh --stats-export /tmp/hash-cracker-stats.json --stats-export-scope all
```

Show how many hashes and accounts of the configured hashlist are cracked. Cracked passwords
of other hashlists in the same potfile do not count:

```bash
./hash-cracker.sh --results
./hash-cracker.sh --results --output working/cracked.txt
```

```text
Results for working/ntds.txt (1000 NTLM)
  Hashes:    412 of 1370 cracked (30.1%)
  Accounts:  655 of 1822 cracked (35.9%)
```

The first command shows numbers only. The second one also writes the cracked accounts with
their passwords to a new file that only you can read. Accounts are counted for NTDS dumps,
and for other hashlists when `HASHCAT_ARGS` contains `--username`. The number of accounts
includes computer accounts and password history when they are in the hashlist. For LM (`3000`),
only completely cracked hashes count, and accounts without an LM hash are left out. Hashes
that `--remove` deleted from the hashlist are not counted.

Run non-interactive health checks. With a preset or job, the tools for it must be
present. Otherwise, a missing optional tool only gives a warning:

```bash
./hash-cracker.sh --self-test
./hash-cracker.sh --self-test --preset deep
```

Create and run a reproducible campaign plan (requires `python3`):

```bash
./hash-cracker.sh --plan deep-plus --output working/campaign.json
./hash-cracker.sh --execute working/campaign.json
./hash-cracker.sh --resume working/campaign.json
```

Show how far a campaign is, for example while it runs in another terminal:

```bash
./hash-cracker.sh --campaign-status working/campaign.json
```

This lists the state, finished commands, and time of every step, whether a paused command has a checkpoint, and how to continue. It needs no configuration and never changes the campaign. It finds the process that runs the campaign only on the same machine.

To pause a campaign, press Ctrl+C, or use Hashcat's own keys `q` (quit), `c` (checkpoint), or `f` (finish the current word list or mask first). `--resume` continues the same command from its checkpoint. Versions before v6.17.1 lose the progress of the current command after `q` and `f`; use Ctrl+C there.

Finish a campaign before you update hash-cracker: only the version that planned it can run it. If you did update, `--campaign-status` and `--resume` name that version. Go back to it, finish the campaign, and then return to the latest version. If a version before v6.13.0 planned it, create a new plan instead: those versions repeat every attack that leaves hashes uncracked. For a campaign that v6.17.1 planned:

```bash
git checkout v6.17.1
./hash-cracker.sh --resume working/campaign.json
git checkout master
```

Campaign files can contain cracked passwords, client paths, and command lines. Keep them in `working/`, which is created when needed and ignored by Git. Elsewhere in the repository, Git ignores only `campaign*.json` and the `<manifest>.state` directories, so a manifest with another name can be committed by accident.

Campaign manifests record the ordered jobs, resolved Hashcat commands, immutable input fingerprints, optional execution-artifact fingerprints, per-step exit codes, and command-level execution state. Plans never execute Hashcat. Planning refuses an output path that already exists, so it cannot replace a paused campaign; choose a new path, or continue the existing campaign with `--resume`. During execution, every Hashcat command receives a deterministic session name and restore-file path. A stop with a checkpoint, recorded as interrupted, resumes with the same session and logical attempt; the accepted restore file must still exist. If that file disappears, resume fails before changing campaign state or invoking Hashcat. A command left running without a checkpoint is recorded as an unknown, abandoned attempt, then retried with a new session and attempt using the same registered inputs. Other failed commands are retried with a new session and attempt. Generated processor inputs used by an interrupted command are retained unchanged until that campaign step completes.

Each command stores an `attempt_outcomes` entry for every known logical attempt, with the attempt number, session, start and finish times, outcome, raw exit code, duration, and a SHA-256 reference to the argv vector. The current attempt entry is updated as that attempt pauses or finishes; native pauses are also recorded separately with their attempt and session, so repeated checkpoint resumes remain part of one logical attempt. The digest is SHA-256 over the UTF-8 argv entries joined by NUL bytes; argv values and candidate contents are not copied into each history entry. When a process disappears without a recorded result, the attempt has outcome `unknown`, null exit code and duration, and a detection timestamp. History is not truncated and grows with retries. Older schema 1 and 2 manifests without attempt history remain readable.

New manifests include a private artifact workspace under `<manifest>.state/workspace`; generated processor inputs and interrupted-command state are kept there with restrictive permissions. Manifest-controlled workspace, restore-file, session, and preserved-input paths are rejected if they escape that private state. Older manifests without a workspace retain compatibility only for user-owned generated temporary inputs whose names begin with `hash-cracker-campaign-`; other external preserved-input paths are rejected. Campaign sidecar state is stored beside the manifest under `<manifest>.state`. Planning or executing the same campaign uses an exclusive lock; another owner fails fast. A campaign that another version planned is refused. New manifests reject changed configuration, runtime flags (including `FINGERPRINT_SEGMENT_MAX`, `HASHCAT_ARGS`, `MASK_SPEED`, and `MASK_SECONDS`), hashlist, wordlist, Hashcat, processor, selector, rule-file contents, or referenced helper artifacts. These content fingerprints do not record native-binary source commits or toolchain provenance. The potfile contents are mutable campaign state, but its canonical target path must remain stable. Appending to or replacing contents at that path is allowed; reductions trigger a safe statistics recount. Campaign sources are built-in presets or non-interactive job IDs: `1`, `9`, `10`, `11`, `12`, `13`, `14`, `16`, and `19`.

Generated inputs are registered with SHA-256 digests before their first command and retained until the entire step completes. Recovery after a crash, a failed command, or an interruption between commands reuses the registered bytes even if the potfile has grown. Missing, changed, or incomplete registered inputs stop recovery with an error. An already-started step without recorded inputs must be replanned rather than silently regenerated.

When a step completes, all files it left in the campaign workspace are deleted. If a deletion fails, the campaign stops with an error and the manifest keeps the paths. `--resume` retries the deletion before anything else. This also works when no steps remain, or when the campaign can no longer be resumed because an input or hash-cracker itself changed. It does not run completed Hashcat commands again.

Hashcat stops after quit (exit `2`), checkpoint (exit `3`), its runtime limit (exit `4`), and finish (exit `5`) pause a campaign when a restore file exists. The wrapper returns `130`, stores Hashcat's raw exit code and interruption history, and stops remaining commands. `--resume` loads an accepted restore file with the same session and attempt. Hashcat 8 and newer only print the stored command after `--restore`, so with those versions `--resume` runs the recorded command again with `--restore-position`. When Hashcat does not start, `--resume` stops and keeps the checkpoint. The same stops without a restore file fail the step; a later explicit resume retries that command with a new session using the same registered inputs. Exhaustion (exit `1`) completes a search normally.

Manifest symlinks use the canonical target for sidecar state, locking, and atomic writes; writing through an alias preserves the symlink. Stats exports cannot target the active manifest or anything in its `.state` directory, including symlink and hardlink aliases of state files.

Potfile-derived iteration, prefix/suffix, common-substring, PACK, fingerprint, Markov, and digit-removal preprocessing share a byte-oriented Python plaintext reader. Potfile records use the last colon-delimited field; Markov wordlist records retain their entire contents, including colons. Valid `$HEX[...]` values decode before transformations, preserving encoded colons and non-ASCII bytes. Empty encodings are valid. In processor mode, valid encodings that decode to NUL, LF, or CR are skipped with line-numbered byte-category warnings and an aggregate count; processing continues with representable records and fails if all source records are skipped. Malformed or odd-length encodings and raw embedded NUL/CR bytes remain fatal. The standalone reader remains strict by default. Ordinary LF and CRLF record endings are accepted. This reader does not interpret bytes as Unicode characters or change helper input formats.

Run the smoke suite with Bash coverage (requires `python3`):

```bash
make coverage
```

The report is written to `coverage/` and includes HTML and JSON output, including executable-line and function coverage. Coverage uses Bash’s execution trace so nested `bash -lc` test cases and sourced processor scripts are attributed to the application files. The measured application scope excludes bundled wordlists, rules, and third-party helper binaries; it also excludes shell-only syntax, here-document data, and embedded `awk` source that Bash cannot execute or trace as Bash lines. The run fails when it cannot measure a script completely, for example because it does not find the end of an `awk` program: start a line with the closing quote. When `coverage-baseline.txt` or `function-coverage-baseline.txt` is absent, the run writes a candidate under `coverage/`; once a baseline is committed, subsequent coverage runs fail if the corresponding metric decreases.

Python campaign coverage is measured separately with:

```bash
make coverage-python
```

The Python report covers only first-party `scripts/campaign.py` logic and is written to `coverage/python/`. If `python-coverage-baseline.txt` is absent, the run writes a candidate there; once committed, its independent baseline keeps Python and Bash metrics separate.

### Optional real Hashcat integration

The default tests use a stand-in for Hashcat. A separate check runs a real
Hashcat. It needs Linux and an OpenCL or CUDA driver:

```bash
HASHCAT_INTEGRATION_DEVICE=1 \
HASHCAT_INTEGRATION_REQUIRE_GPU=1 \
make test-integration
```

The check creates isolated temporary inputs, runs real Hashcat-backed mask,
wordlist/rules, hybrid, and combinator paths against known MD5 test values,
and verifies the cracked results in a temporary potfile. It checks `--search` and
`--results`. It also stops a campaign
with a time limit, `q`, `f`, and Ctrl+C, and resumes it from the checkpoint. It does
not use the developer configuration or modify repository data.
`HASHCAT_INTEGRATION_REQUIRE_GPU=0` permits a CPU OpenCL backend.

The [Hashcat Integration workflow](.github/workflows/hashcat-integration.yml) runs
this check every week, and for pull requests that change the scripts, on a
GitHub-hosted runner with a CPU driver. It uses the Hashcat package of Ubuntu
(version 6.2.6) and the official release of Hashcat 8.1.0.

To use a GPU, start the workflow by hand and select `self-hosted`. This needs a
trusted Linux runner with the labels `self-hosted`, `linux`, `x64`, and `hashcat`.
The form defaults to GPU validation; select `0` for `require_gpu` to use a CPU
OpenCL backend. Select `1` for `token_mask` to run the interactive cases and the
Token Mask cases instead of the campaign checkpoint check. The Hashcat of Ubuntu
is too old for Token Mask. For a local run with Hashcat v8.1.0, use:

```bash
HASHCAT_INTEGRATION_HASHCAT=/path/to/hashcat-8.1.0/hashcat.bin \
HASHCAT_INTEGRATION_TOKEN_MASK=1 \
make test-integration
```

The Token Mask check requires a binary that advertises mode 13 and Hashcat's
shipped `emoji.tokenset`. If the token set directory is installed separately,
point `HASHCAT_INTEGRATION_TOKENSETS` at it.

## Flags

By default, `hash-cracker` enables optimized kernels, enables loopback, disables hardware monitoring, and shows cracked hashes on stdout.

- `-l`, `--no-loopback` - disable loopback functionality
- `-n`, `--no-limit` - disable optimized kernels
- `--hwmon-enable` - enable hardware monitoring
- `-m`, `--module-info` - print descriptions of the available modules and exit
- `-s [hash-name]`, `--search [hash-name]` - search the hash types of the configured Hashcat and exit. Without a usable Hashcat, this searches the bundled list of Hashcat 8.1.0
- `-d`, `--disable-cracked` - suppress cracked hashes on stdout by writing them to `/dev/null`
- `--dry-run` - print the resolved hashcat commands without executing them; preprocessor file/tool actions are reported and skipped
- `--no-session-log` - disable session stats logging to file
- `--session-log-keep [N]`, `--session-log-keep=N` - keep last `N` auto-created session logs in `logs/` (default: `0`, no pruning)
- `--stats-debug` - print whether stats refresh used incremental update or full recount
- `--stats-export [PATH]`, `--stats-export=PATH` - export machine-readable session stats JSON to `PATH`
- `--stats-export-scope [latest|all]`, `--stats-export-scope=...` - export latest snapshot only (`latest`, default) or include all parsed entries from `logs/session-*.log` (`all`)
- `--job [ID]`, `--job=ID` - run one menu option and exit. Supports `1-23` and `99`. Prompting jobs require a terminal.
- `--list-jobs` - print available job IDs and exit
- `--preset [NAME]`, `--preset=NAME` - run a built-in non-interactive job preset and exit
- `--list-presets` - print available built-in presets and exit
- `--plan [PRESET|JOB] --output PATH` - create a versioned campaign manifest without executing Hashcat
- `--execute PATH` - execute a campaign manifest from its first incomplete step
- `--resume PATH` - resume an interrupted or failed campaign manifest
- `--campaign-status PATH` - show the progress of a campaign manifest without changing it
- `--results` - show how many hashes and accounts of the hashlist are cracked and exit. Add `--output PATH` to write the cracked lines with their passwords to a private file
- `--self-test`, `--doctor` - check the configuration and tools without cracking. Exit code `0` means ready, also with warnings about optional tools; `1` means that something is missing or wrong. Add `--preset NAME` or `--job ID` to require the tools of those jobs.

## Built-In Presets

Presets run safe non-interactive jobs in sequence, stop on the first failed job, and print a run summary with timings.

- `quick` - baseline and iteration coverage (`1,9`)
- `quick-plus` - quick coverage plus common substring pass (`1,9,11`)
- `deep` - baseline, iteration, prefix/suffix, substring, and digit-remover coverage (`1,9,10,11,19`)
- `deep-plus` - extended potfile-driven coverage with prefix/suffix and substring passes (`1,9,10,11,14,19,9`)

After job `1`, every preset builds candidates from cracked passwords in the
potfile. If there are none yet, or too few for a job, the preset stops at that job
and says so. Run a wordlist job such as `2` first.

## Menu Options

When the tool starts successfully, it opens an interactive menu with these options:

1. Brute force
2. Light rules
3. Heavy rules
4. Enter specific word/name/company
5. Enter specific word/name/company (brute force)
6. Hybrid
7. Toggle-case
8. Combinator
9. Iterate results
10. Prefix suffix
11. Common substring
12. PACK rulegen
13. PACK mask
14. Fingerprint attack
15. Directory of word lists plain and then with `OneRuleToRuleThemStill`
16. Username iteration (only complete NTDS)
17. Markov-chain passwords generator
18. CeWL wordlist generator
19. Digit remover
20. Stacker
21. Custom brute force
22. Directory of word lists plain and then with `buka_400k`
23. Token Mask
99. Session stats dashboard

## Module Notes

- Options `2`, `3`, `6`, `7`, and `20` ask whether to use a single wordlist or multiple wordlists.
- Option `8` uses `WORDLIST` and `WORDLIST2` from the config file.
- Options `15` and `22` accept either a directory of wordlists or a single wordlist file.
- Options `4` and `5` prompt for a custom word or company name.
- Option `16` expects an NTDS-style input file and extracts usernames from `HASHLIST`.
- Option `17` can generate candidates from either the potfile or a selected wordlist.
- Option `18` prompts for a URL, output wordlist name, spider depth, and minimum word length.
- Option `21` prompts for a decimal brute-force length from `1` to `99` and whether increment mode should be enabled; leading zeros are normalized.
- Option `14` generates fingerprint fragments internally from the potfile. Set `FINGERPRINT_SEGMENT_MAX` to a decimal value from `1` to `64` to tune the fragment length limit; leading zeros are normalized. The default is `8`, producing combinator candidates up to `16` characters.
- Options `2`, `3`, `4`, `7`, `9`, `16`, `17`, `19`, and `20` try each of their rules once, although many rules are in more than one source file. For this they use the generated files in `scripts/rules/unique/`. With loopback, Hashcat applies only the rules of the current file to passwords that it just found. Run option `9` afterwards to try more rules on those passwords.
- `--job` mode runs selected options directly without entering the interactive menu.
- In non-interactive contexts, prompt-dependent jobs (for example `4`, `5`, `8`, `15`, `17`, `18`, `21`, `22`, `23`) fail fast with a clear message.

### Token Mask (job 23)

Hashcat v8.1.0 is the first stable release with **13 | Token Mask** under Attack
Modes. Job 23 checks for that entry in Hashcat's help. Older builds can still
run the existing jobs. Install [Hashcat](https://hashcat.net/hashcat/) with its
runtime files and set `HASHCAT=("/path/to/hashcat-8.1.0/hashcat.bin")` in your config.
Use an isolated hashlist and potfile when testing. From a terminal, check
availability and start the job with the same config:

```bash
HASH_CRACKER_CONFIG=/path/to/hash-cracker.conf ./hash-cracker.sh --doctor
HASH_CRACKER_CONFIG=/path/to/hash-cracker.conf ./hash-cracker.sh --job 23
```

Press Enter at the mask prompt to run the demo. Hashcat prints combinations
from the [bundled token set](examples/token-mask.tokenset), each followed by
one digit. The demo passes no hashlist or potfile to Hashcat.

To run a custom job, enter a single inline mask using the standard Hashcat
placeholders. Use at least one custom slot (`?1` through `?8`). Enter a token-file
path for each slot at its prompt, in slot order. Relative paths are resolved
from the directory where you ran hash-cracker. Paste paths and masks as text
without shell quotes, even when they contain spaces. Each line of the file is
one token. To use a token set shipped with Hashcat, enter its full path under
the Hashcat installation, for example `/opt/hashcat/tokensets/emoji.tokenset`.

Increment is off by default. Enabling it tries shorter prefixes in mask-position
order, starting with one position. A custom token occupies one position even
when it uses several UTF-8 bytes. Multibyte text entered directly in the mask is
counted byte by byte by Hashcat. Candidate length is limited by the chosen hash
mode in bytes. Job 23 uses pure kernels because Hashcat's Token Mask device engine
requires them for some modes. Hashcat decides whether to generate candidates on
the device or on the host.

Use `--dry-run` with job 23 to preview the arguments without launching or probing
Hashcat. File checks still run. If the live check reports an unavailable or
unreadable capability, check the executable configured in `HASHCAT` and confirm
that its `--help` completes and shows mode 13. See the version-matched
[Hashcat Token Mask reference](https://github.com/hashcat/hashcat/blob/v8.1.0/docs/hashcat-tokenmask.md)
for native mask syntax and limitations.

## Runtime Status Output

- At startup, before initial counters are built, the tool prints:
  - `Preparing session stats (counting potfile and input hashes)...`
- After a job, if the potfile changed and unique plaintext recount is needed, the tool prints:
  - `Refreshing session stats (recounting unique potfile plaintexts, this may take a moment)...`
- Potfile totals stay correct when the potfile is replaced, truncated, or edited between jobs. Each refresh compares a checksum of the already counted part, and recounts everything if it changed. Appended records are counted on their own.
- The session delta compares the potfile with its state at startup, also after a replacement. New lines and unique plaintexts never go below zero.
- Option `99` prints a dedicated ASCII dashboard with:
  - session delta (`new ... lines`, `... unique`, `... bytes`)
  - total cracked passwords in potfile (`... lines`)
  - unique input hashes from the active `HASHLIST`
  - log status/retention/current log file
- Session stats are written to a timestamped log file:
  - Default per-session file: `logs/session-YYYYmmdd-HHMMSS-PID.log`
  - Convenience pointer: `logs/latest.log` points to the current session file
  - Retention for auto-created logs defaults to `0` (no pruning)
  - Set `--session-log-keep [N]` to tune retention. Values are decimal integers from `0` to `2147483647`; leading zeros are normalized (`08` means `8`). Out-of-range values fail before logs are created or pruned
  - Override path with `SESSION_STATS_LOGFILE`
  - Set `--no-session-log` to disable file logging
- With `--stats-debug`, the tool prints which refresh path was used (`incremental` or `full recount`).
- With `--stats-export`, current stats are written as JSON on each refresh cycle.
- Session logs and requested JSON exports are local audit artifacts. JSON export write failures are fatal; default session-log failures are reported as warnings so a cracking run is not mistaken for a missing audit record.
- Exported JSON includes a top-level `"schema_version"` for stable downstream parsing.
- With `--stats-export-scope latest` (default), JSON contains the latest snapshot only.
- With `--stats-export-scope all`, JSON also includes parsed history from `session-*.log` files in the configured session-log directory.

## Example Hashes

Sample hashes are provided in `example-hashes/`:

- MD5 (`-m 0`)
- SHA1 (`-m 100`)
- NTLM (`-m 1000`)

For large public datasets, see [Have I Been Pwned Passwords](https://haveibeenpwned.com/Passwords).

## Version Log

See [VERSION.md](VERSION.md).

## Maintainer Quality Checks

These checks are maintainer-only and are not required for end users running `hash-cracker`.

```bash
make lint
make format-check
make format
make qa
make test-smoke
```

- `make lint` runs `shellcheck` on project shell scripts.
- `make format-check` verifies formatting with `shfmt`.
- `make format` applies `shfmt` formatting changes.
- `make verify-tools` checks ShellCheck `0.10.0` and shfmt `3.8.0`.
- `make test-smoke` runs non-interactive menu and dry-run smoke checks.
- `make coverage-python` measures first-party campaign coverage separately from Bash coverage.
- `python3 scripts/rules/unique.py` writes the rule files in `scripts/rules/unique/` again. Run it after a change to a source rule file or to a `JOB_<ID>_SOURCES` list in `scripts/rules/rules.config`. A test fails when the generated files do not match their sources.
- CI installs the pinned lint and format tool releases with checksum verification.
- CI runs the maintainer checks, campaign tests, and separate Bash/Python coverage jobs automatically on pull requests, `master`, and `v*` tags; `workflow_dispatch` is available for a manual rerun.

## License

GNU GPLv3
