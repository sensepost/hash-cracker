# Version log

## Unreleased

## v6.19.0 - Full Count

### Added

- `--results` shows how many hashes and accounts of the hashlist are cracked. Cracked
  passwords of other projects in the same potfile do not count. Add `--output PATH` to write
  the cracked accounts with their passwords to a private file. (#159)
- The helper programs of jobs `10`, `11`, and `17` also run on ARM64 Linux. (#166)

### Changed

- Jobs `2`, `3`, `4`, `7`, `9`, `16`, `17`, `19`, and `20` try each of their rules once,
  although many rules are in more than one source file. This saves 26 to 30% of the rules in
  jobs `3`, `4`, `9`, and `16`, and 11 to 17% in jobs `2`, `7`, `17`, and `19`. The new rule
  files take 43 MB. (#153)
- `--search` shows the hash types that the configured Hashcat knows. Without a usable
  Hashcat it searches the bundled list, which now has the 786 hash types of Hashcat 8.1.0
  and the older numbers that still work. The banner and self-test also know newer types. (#168)
- The helper programs are built from a known source commit with
  `scripts/extensions/build.sh`. CI builds them again and compares the checksums. The new
  `common-substr` is up to 40% faster and gives the same candidates. (#166)
- The dashboard line "Unique input hashes" is now "Unique input lines", because an account
  list has more lines than hashes. (#159)

### Fixed

- `--resume` continues a stopped attack with Hashcat 8 and newer. Before, Hashcat only
  printed the command, and the campaign recorded the attack as completed without trying the
  remaining candidates. Run an attack again if you resumed it with Hashcat 8. (#178)
- The self-test and the jobs refuse a helper program that cannot run on this computer.
  Before, the self-test accepted it, and the job failed later. (#166)

## v6.18.1 - Clear Checks

### Fixed

- `--self-test` gives a warning, not an error, for a missing optional tool. With
  `--preset` or `--job`, the tools for those jobs are required. A `HASHTYPE` that is not a
  number is now an error. (#163)
- A start from another directory stops with a clear message. Before, it showed a menu in
  which every job failed. (#161)
- `hash-cracker.conf` always comes from the current directory. Bash took a file with that
  name from a directory in `PATH` first. (#161)
- When the check of a saved campaign file fails, the file stays. Before, it was deleted, and
  the campaign could not continue. (#162)
- After a crash, `--campaign-status` no longer names an unrelated process as the owner of the
  campaign. (#162)

### Changed

- CI now also tests against a real Hashcat: every week, and for each pull request that
  changes the scripts. The test covers the `q`, `f`, and Ctrl+C keys. (#160)
- CI restarts the Mac tests by itself when GitHub had no Mac runner. (#165)

### Removed

- The interactive questions for the hash type, hashlist, and first wordlist, which nobody
  could reach since v4.3. (#167)

## v6.18.0 - Focused Attacks

### Added

- `HASHCAT_ARGS` in the configuration passes extra options to every Hashcat attack,
  for example `HASHCAT_ARGS=(--username -w 3)`. Options in `HASHCAT` were silently
  ignored; now a warning appears. Campaigns record the options. (#158)
- `MASK_SPEED` and `MASK_SECONDS` set the speed that job `13` calculates with and
  the longest time for one mask. The defaults fit a fast hash such as NTLM. (#154)

### Changed

- Jobs `2`, `3`, `4`, `7`, `9`, and `16` no longer run rule files that add nothing
  to the other files of the job. This saves 3 to 11% of the rules in jobs `3`, `4`, `7`,
  `9`, and `16`. With loopback, a repeated file also tried its rules on passwords
  that were just found; job `9` covers most of those. (#153)
- Job `12` runs every different rule once, the most frequent ones first. (#153)
- The CI workflow for lint, tests, and coverage can only read the repository, and
  its jobs stop after 20 minutes. (#164)

### Fixed

- Job `13` respects its time limit. Before, the last mask could have any size: three
  cracked passwords were enough for a mask that takes years. (#154)
- The menu and README name the rule file of job `15` correctly:
  `OneRuleToRuleThemStill`. (#153)
- The Bash coverage report measures every script to its end again. Since v6.16.11
  it left out the last third of `hash-cracker.sh`. `make coverage` now fails when
  it cannot measure a part. (#157)

## v6.17.1 - Paused Campaigns

### Fixed

- Quitting Hashcat with `q` pauses a campaign and keeps the checkpoint, and
  `--resume` continues the same command. Before, the progress of that command was
  lost. The finish key `f` also pauses the campaign. Before, the next command
  started at once. (#152)
- Installing or removing CeWL, or another `MKPASS_BIN`, no longer blocks a campaign
  that v6.17.1 or later planned. Campaigns do not use these tools. If another file
  was added or is missing, the error names it. (#155)
- After an update, `--campaign-status` and `--resume` name the version that planned
  the campaign, and how to go back to it. The status recommended a command that
  could not work, and the error did not explain why. If you go back to a version
  before v6.17.1, pause with Ctrl+C there, not with `q` or `f`. (#156)
- `--resume` of a finished campaign no longer fails after an update. It deletes
  files that were left, and reports that nothing remains. (#156)

## v6.17.0 - Campaign Status

### Added

- `--campaign-status PATH` shows how far a campaign is: the state, finished
  commands, and time of every step, whether a paused command has a checkpoint, and
  how to continue. It works while the campaign runs, needs no configuration, and
  never changes the campaign. (#135)

### Changed

- PACK jobs 12 and 13 use one copy of the PACK scripts on Linux and macOS, with the
  same results as before. Job 12 now also explains on Linux that an English
  dictionary is missing. With Python 3.12 and newer, both jobs no longer print a
  `SyntaxWarning`. (#136)

### Removed

- The bundled `hashcat-utils` binaries, which no job used. If you ran them by hand,
  get them from [hashcat-utils](https://github.com/hashcat/hashcat-utils). (#136)

## v6.16.11 - Faster Stats History

### Fixed

- `--stats-export-scope all` exports a long log history in well under a second.
  5,000 log lines took about a minute, at every menu refresh. (#133)
- On macOS, the stats export keeps non-ASCII characters in file names and log
  messages. It replaced them with wrong codes. (#133)
- Brute-force job 1 no longer runs the mask `?l?l?l?l?l?d?d?d?d` twice. (#134)

### Changed

- The README shows a job that runs without a terminal, lists the jobs that do, and
  explains that a normal run creates a missing potfile. (#132)

## v6.16.10 - macOS Reliability

### Fixed

- A campaign no longer reports by mistake that another process owns it. On a busy
  machine, hash-cracker could read the lock status before it was written, and then
  refused to start. If the lock check takes too long, the message now says so.
  (#146)
- Prefix/suffix job 10, common-substring job 11, and username job 16 keep passwords
  and usernames that are not valid UTF-8 as they are. On macOS, jobs 10 and 11
  silently changed them, and so tried the wrong candidates. Job 16 stopped with an
  error. The unique password count could be too low. (#129)
- Session log names contain the process ID on macOS, as documented. Two sessions
  started in the same second shared one log. (#130)

### Changed

- CI runs the campaign tests on Apple Silicon with macOS 26 as well. (#131)

## v6.16.9 - Ignored Campaign Files

### Fixed

- Git ignores campaign files and all `*.pot` files, so `git add .` no longer
  stages cracked passwords from a campaign in the repository. The README example
  now writes its campaign to the ignored `working/` directory. (#128)

## v6.16.8 - Unique Candidates

### Fixed

- Username job 16, Markov job 17, and digit remover job 19 send each candidate to
  Hashcat only once. Duplicates repeated the same work, in jobs 16 and 19 for
  every rule and mask. Job 17 can now try fewer passwords than requested, and
  shows how many are unique. (#127)

## v6.16.7 - Private PACK Work Directory

### Security

- PACK rule job 12 always creates its own private work directory. Outside
  campaigns, it accepted a directory that already existed. On a host shared with
  untrusted users, someone else could prepare that directory, and then read words
  derived from cracked passwords or have the job overwrite another file.
  Campaigns were not affected. (#126)

## v6.16.6 - Complete Campaign Cleanup

### Fixed

- Campaigns delete every file that a completed step left in the workspace. Job 12
  always left files with cracked plaintexts behind. If a deletion fails, or the
  process stops before it is done, `--resume` retries it, also when no steps
  remain. To remove files left by earlier versions, run `--resume` on those
  campaigns, even if it then reports that hash-cracker has changed. (#125)

## v6.16.5 - Accurate Potfile Counts

### Fixed

- The number of unique plaintexts in the dashboard and the JSON export is correct
  after the potfile is replaced, recreated, or edited during a session, even if
  its size stays the same. It is also correct when the potfile ends in an
  incomplete line, or when the temporary statistics cache is removed. (#124)

## v6.16.4 - Complete PACK Rules

### Fixed

- PACK rule job 12 waits until every password has been analyzed and every rule
  has been saved. Previously, on Linux and macOS, it could lose rules without an
  error, or stop with a `ZeroDivisionError`, mostly with only a few cracked
  passwords. (#140)

### Changed

- CI runs once per pull request update instead of twice, and also on `master` and
  release tags. Its macOS job uses macOS 26 and runs options 10, 11, and 17 with
  the bundled Apple Silicon helpers. (#139)

## v6.16.3 - Empty Potfile Handling

### Fixed

- Jobs that build candidates from the potfile stop with a clear message, before
  starting Hashcat, when nothing has been cracked yet or when the cracked
  plaintexts yield no candidates. Presets stop at that job. Campaigns no longer
  save the empty input, so `--resume` works once the potfile has usable records.
  Campaigns already stopped on an empty input need a new plan. (#123)

## v6.16.2 - Campaign Safeguards

### Fixed

- `--plan` refuses an output path that already exists instead of replacing the
  campaign stored there. A paused campaign keeps its checkpoint reference,
  saved inputs, and attempt history. Scripts that reuse a plan path must choose a new one or
  remove the old manifest first. (#121)
- PACK jobs 12 and 13 on Linux accept plaintexts that are not valid UTF-8, as
  the macOS copies already did. Previously job 12 hung and job 13 failed.
  PACK rulegen also exits when it cannot read its input instead of waiting for
  its workers. (#122)

## v6.16.1 - Potfile Setup

### Fixed

- Normal runs create a missing potfile with owner-only permissions, warn, and
  continue when its parent directory already exists and is writable.

## v6.16.0 - Token Mask

### Added

- Added interactive Token Mask job 23 for file-backed UTF-8 token sets. Press
  Enter at the mask prompt to run the bundled demo, or enter a custom mask.
  Hashcat v8.1.0 is the first stable build with mode 13. The doctor reports mode
  availability as an optional capability. (#118)

## v6.15.2 - Binary Plaintext Handling

### Fixed

- Processor jobs skip valid `$HEX[...]` plaintexts that decode to NUL, LF, or
  CR, report each line and byte category plus an aggregate skip count, and
  continue with representable records. Extraction fails before Hashcat when no
  usable records remain; malformed HEX and raw embedded NUL/CR remain fatal.
  The standalone reader remains strict by default. (#116, follow-up to #113)

## v6.15.1 - Portable Plaintext Extraction

### Fixed

- Replaced the AWK plaintext decoder with a byte-oriented Python reader so
  potfile and wordlist extraction behaves consistently across Linux and macOS.
  Added native macOS and Linux regression coverage for jobs 10 and 19. (#113)
- Use six-character `mktemp` templates so temporary files also work with BSD
  `mktemp` on supported macOS systems. (#113)

## v6.15.0 - Campaign Integrity

### Added

- Recorded command outcome history with logical attempt/session identity,
  timestamps, raw exit codes, durations, and argv fingerprints. Native
  interruptions remain attached to their attempt; unclean attempts are recorded
  as unknown without guessing an exit code or duration. (#111)

### Fixed

- Failed closed when a checkpoint disappears after an exit-3/4 pause was saved,
  without changing the paused manifest or invoking Hashcat. Unclean running
  commands without a checkpoint now receive an unknown outcome and a new
  attempt/session while reusing registered inputs. (#107)
- Persisted command completion before removing restore and argv recovery files,
  then retried leftover cleanup for completed commands without rerunning
  Hashcat. (#108)
- Normalized positive decimal fingerprint and custom brute-force lengths before
  arithmetic, bounded them to 1–64 and 1–99 respectively, and stored
  fingerprint settings in canonical decimal form. (#109)
- Validated the canonical potfile target when resuming while allowing its
  contents to change at that same path. (#110)

## v6.14.0 - Durable Recovery

### Added

- Introduced a shared byte-oriented plaintext reader for potfile-derived
  processors, decoding valid `$HEX[...]` before transformations and rejecting
  malformed or unrepresentable text records with line-numbered diagnostics.
  Markov wordlist input preserves complete records, including colons. (#104)
- Added real Hashcat runtime checkpoint/restore integration coverage, plus
  regressions for native stops, crashes, interruption between commands,
  generated-input integrity, aliases, and decimal retention.

### Fixed

- Protected the entire active campaign sidecar from stats exports, including
  symlink and hardlink aliases of its state files. (#99)
- Resumed native Hashcat checkpoint/runtime stops with the same session and
  attempt using restore-only arguments, retaining raw exit-code history and
  stopping subsequent commands until explicit resume. (#100)
- Registered generated campaign inputs with SHA-256 digests before their first
  consumer and retained them through step completion, rejecting missing or
  changed files instead of regenerating from a growing potfile. (#101)
- Normalized session-log retention as decimal and bounded values before log
  creation or pruning, preventing invalid JSON, octal arithmetic, and overflow.
  (#102)
- Used one canonical manifest identity for symlink locking, workspace paths,
  and atomic writes while preserving the alias itself. (#103)

## v6.13.0 - Execution Reliability

### Fixed

- Prevented stats exports from overwriting active inputs, Hashcat, session logs,
  or campaign manifests, including through path aliases. (#91)
- Preserved interrupted campaign candidate files unchanged until their step
  completes, so resume reuses the original inputs. (#92)
- Treated Hashcat's exhausted-candidates exit code as a successful attack
  outcome while retaining its raw code in campaign history. (#93)
- Fingerprinted rule-file contents and recorded `FINGERPRINT_SEGMENT_MAX` in
  campaign runtime metadata to detect resume drift. (#94, #95)
- Replaced the unsupported single-writer campaign assumption with an exclusive
  ownership lock that rejects a competing planner or executor. (#96)
- Corrected README references to missing coverage baselines and a removed audit
  document. (#97)

## v6.12.0 - Real Integration

### Added

- Expanded the opt-in real Hashcat integration check to cover mask,
  wordlist/rules, hybrid, and combinator attack paths, with a manual CPU
  OpenCL option.

## v6.11.0 - Review Hardening

### Fixed

- Corrected direct combinator dispatch and made interactive processor prompts
  fail clearly when standard input closes.
- Rejected unsafe dry-run campaign execution, invalid campaign indexes, and
  legacy preserved-input paths outside the temporary root.
- Made campaign command history resume-safe, deterministic, and resistant to
  duplicate records.
- Fixed digit-remover potfile extraction for salted and multi-field entries.
- Made stats JSON valid for signed deltas, control characters, and all-history
  exports; staging is now symlink-safe.
- Standardized locale-sensitive sorting and removed an unused search helper.

### Added

- Added focused smoke and campaign tests for CLI controls, dependency and
  self-test outcomes, stats exports, potfile rotation, and all 22 processors.
- Added a committed Bash function-coverage baseline alongside the executable
  line-coverage baseline.

## v6.10.0 - Portability Guardrails

### Fixed

- Added fail-closed potfile validation before normal Hashcat execution.
- Added consistent runtime validation for wordlist-mode processors and the
  Markov helper dependency.
- Standardized runtime temporary paths on `TMPDIR` and removed GNU-only
  filesystem probes from session-log and multi-wordlist paths.
- Made the interactive menu exit cleanly when standard input reaches EOF.
- Confined manifest-controlled campaign workspaces and cleanup paths to
  private campaign state, with a restricted legacy temporary-file fallback.

## v6.9.0 - Private Artifact Lifecycle

### Added

- Added private per-campaign artifact workspaces with restrictive permissions,
  symlink checks, and legacy-manifest path compatibility.

### Changed

- Tightened permissions for newly created session logs, statistics exports,
  campaign manifests, and campaign state files.

## v6.8.0 - Hardware Bridge

### Added

- Added an independent Python campaign line-coverage report and baseline ratchet.
- Added a manual workflow trigger and explicit ShellCheck/shfmt version verification for maintainer CI.
- Added an operational audit-artifact policy for session logs and JSON statistics exports.
- Added an opt-in real Hashcat integration check and manual self-hosted runner workflow.

### Changed

- Pinned GitHub Actions to immutable commit references for repository policy compliance.
- Made CI lint and format tool installation versioned and checksum-verified.
- Updated pinned GitHub Actions to Node.js 24-compatible releases.

## v6.7.0 - Execution Confidence

### Added

- Added deterministic isolated smoke fixtures and direct campaign contract tests that cover all 22 processors without GPU hardware, real Hashcat execution, network access, or developer-local configuration.
- Added executable-line and function coverage reporting with a no-regression baseline ratchet and CI artifacts.
- Added campaign execution-artifact fingerprints and exact argument validation to detect drift before resuming a campaign.

### Changed

- Hashcat and processor paths now preserve argument boundaries, including paths containing spaces.
- Processor, helper, campaign, session-log, and JSON-export failures now propagate or report explicit status instead of being silently ignored.
- Potfile statistics safely recount after rotation or byte-only growth, while normal sessions continue to expect append-only potfiles.
- Trusted local configuration, Apple Silicon-only macOS support, single-writer campaign manifests, and audit-output behavior are now documented.

## v6.6.0 - Campaign Control

### Added

- Added reproducible campaign manifests with command previews, input fingerprints, atomic step state, execution, and resume support.
- Added command-level campaign checkpoints with deterministic Hashcat sessions and restore-file support for exact interrupted-command resume.

## v6.5.0 - Coverage Gate

### Added

- Added deterministic smoke-test fixtures that work without a developer-local configuration file.
- Added coverage reporting with nested Bash execution tracing, per-file HTML/JSON output, and baseline regression checks.
- Added CI coverage artifact publication and coverage baseline enforcement.
- Expanded automated coverage across all 22 processors and CLI failure paths.

### Changed

- Dry-run PACK workflows no longer require Python or `pyenchant` when their preprocessing is skipped.
- Hashcat failures now propagate through processors and stop failing presets correctly.
- Configuration, optional dependency, and session-log paths can be overridden for isolated test runs.

## v6.4.1 - Run Ledger

### Fixed

- Session stats incremental refresh now runs `comm` with `LC_ALL=C`, matching the sorted plaintext cache collation and preventing false "input is not in sorted order" warnings after jobs add potfile entries.

## v6.4 - Run Ledger

### Added

- Preset runs now print a compact execution summary table with each executed job, result, exit code, and duration.
- Non-interactive `--job` runs now print a completion or failure timing line.
- Interactive menu jobs now print a completion or failure timing line when the selected job returns.

### Changed

- Runtime release label/banner now reports `v6.4 "Run Ledger"`.

## v6.3 - Preset Rail

### Added

- New flag: `--list-presets`
  - Prints available built-in preset names, descriptions, and job sequences.
- New flag: `--preset [NAME]` (also supports `--preset=NAME`)
  - Runs a built-in non-interactive job preset and exits.
- Built-in presets:
  - `quick`: baseline and iteration coverage with jobs `1,9`.
  - `quick-plus`: quick coverage plus common substring pass with jobs `1,9,11`.
  - `deep`: baseline, iteration, prefix/suffix, substring, and digit-remover coverage with jobs `1,9,10,11,19`.
  - `deep-plus`: extended potfile-driven coverage with jobs `1,9,10,11,14,19,9`.

### Changed

- Runtime release label/banner now reports `v6.3 "Preset Rail"`.
- Preset runs stop on the first failed job and report the preset name, job ID, and job label.

## v6.2 - Long Reach

### Changed

- Option `14` (Fingerprint attack) now generates fingerprint fragments internally instead of relying on bundled `expander.bin`.
- Option `14` default fragment length increased to `8`, producing combinator candidates up to `16` characters.
- Added `FINGERPRINT_SEGMENT_MAX` to tune option `14` fragment length.
- Runtime release label/banner now reports `v6.2 "Long Reach"`.

## v6.1 - Command Forge

### Highlights

- Removed Linux Python 2 dependency from PACK workflows by migrating bundled PACK scripts to Python 3.

### Changed

- Option `12` (PACK rulegen) now requires `python3` and `pyenchant` on Linux.
- Option `13` (PACK mask) now runs with `python3` on Linux.
- Bundled Linux PACK scripts under `scripts/extensions/pack-linux` were refreshed from `packv2`.
- Runtime release label/banner now reports `v6.1 "Command Forge"`.
- Option `12` (PACK rulegen) is now enabled on macOS with `python3` + `pyenchant`.
- Option `12` macOS rulegen multiprocessing now prefers `fork` context to avoid Python `spawn` pickling failures.
- Job-specific dependency checks now correctly select macOS/Linux binaries for options `10`, `11`, and `14`.

## v6.0 - Command Forge

### Highlights

- Added first-class non-interactive execution for automation workflows.

### Added

- New flag: `--list-jobs`
  - Prints available job IDs and descriptions, then exits.
- New flag: `--job [ID]` (also supports `--job=ID`)
  - Runs a single option non-interactively and exits.
  - Supports all menu jobs `1-22` and dashboard `99`.
- New flag: `--stats-debug`
  - Prints whether session stats refresh used incremental update or full recount.
- New flag: `--stats-export [PATH]` (also supports `--stats-export=PATH`)
  - Exports machine-readable session stats as JSON on each refresh cycle.
- New flag: `--stats-export-scope [latest|all]` (also supports `--stats-export-scope=...`)
  - `latest` (default): exports only the current snapshot JSON.
  - `all`: includes parsed history entries from `logs/session-*.log` in JSON output.

### Changed

- Startup and dashboard release label updated to `v6.0 "Command Forge"`.
- Non-interactive job runs now reuse existing dependency validation and session-stats logging behavior.
- Prompt-dependent jobs now fail fast in non-interactive `--job` mode with clear guidance.
- Session stats unique-count refresh now uses incremental cache updates on append growth, with automatic full-recount fallback on non-append changes.
- Stats export JSON now includes top-level `"schema_version": "1"` for downstream compatibility checks.

## v5.1.3 - Iron Pulse

### Highlights

- Added a dedicated stats dashboard menu option (`99`) for richer, cleaner session visibility.

### Added

- New menu option `99`:
  - Displays an ASCII stats dashboard with setup, session deltas, potfile totals, input-hash totals, and logging settings.

### Changed

- Removed inline `Session stats:` line from the main menu.
- Session stats continue to be logged per menu iteration.
- Session log retention default changed to `0` (no pruning).
- Banner version updated to `v5.1.3 "Iron Pulse"`.

## v5.1.2 - Iron Pulse

### Highlights

- Added smarter session-log controls with opt-out and retention.

### Added

- New flag: `--no-session-log`
  - Disables writing session stats lines to log files.
- New flag: `--session-log-keep [N]` (also supports `--session-log-keep=N`)
  - Controls retention for auto-created `logs/session-*.log` files.
  - Default is `50`.
  - `0` disables pruning.

### Changed

- Session log pruning now runs before creating each new auto log file.
- Banner version updated to `v5.1.2 "Iron Pulse"`.

## v5.1.1 - Iron Pulse

### Highlights

- Added timestamped session-stats logging for menu visibility and audit trail.

### Added

- Session-stats log file output:
  - Every rendered `Session stats: ...` line is now appended with a timestamp.
  - Applies at startup and on each menu return after jobs.
- Default log target:
  - `logs/session-YYYYmmdd-HHMMSS-PID.log`
  - `logs/latest.log` points to the current session log.
- Optional log target override:
  - Set `SESSION_STATS_LOGFILE` to write to a custom path.

### Changed

- Banner version updated to `v5.1.1 "Iron Pulse"`.

## v5.1 - Iron Pulse

### Highlights

- Session-stats clarity improvements in the main menu.
- Better user feedback during expensive stats recount operations.
- Release codename update in the startup banner.

### Added

- Input hash visibility in session stats:
  - Shows unique hash count from the active input hashlist.
- Startup progress feedback:
  - `Preparing session stats (counting potfile and input hashes)...`
- Recount progress feedback after jobs when potfile changed:
  - `Refreshing session stats (recounting unique potfile plaintexts, this may take a moment)...`

### Changed

- Menu layout polish:
  - Added a blank line between `Current setup` and `Session stats`.
- Session stats wording:
  - `total cracked passwords in potfile: <N> lines`
  - This makes clear the total value is read from the configured potfile.
- Banner version/codename updated to `v5.1 "Iron Pulse"`.

## v5.0 - Steel Menu

### Highlights

- Major menu/runner stability and UX polish.
- Stronger dependency validation with precise per-job fix guidance.
- New non-interactive health checks (`--self-test` / `--doctor`).
- Maintainer quality gates and CI automation.

### Added

- Dynamic hashtype naming in setup output:
  - Startup now shows mode + name, for example `Hashtype: 1000 NTLM`.
- New ASCII intro banner behavior:
  - Version included in banner (`v5.0`).
  - Dynamic banner status based on selected hash mode, for example `status: cracking NTLM (1000)`.
  - Center alignment fixes for version/progress/status lines.
- Per-job dependency validation:
  - Checks only what the selected option needs.
  - Returns precise fix messages on failure.
- New non-interactive health-check mode:
  - `--self-test` / `--doctor`.
  - Validates config and dependencies and exits with pass/fail status.
- Maintainer tooling:
  - `make lint`, `make format-check`, `make format`, `make qa`, `make test-smoke`.
- CI workflow:
  - Runs lint, format-check, and smoke tests on push/pull request.
- Smoke test suite:
  - Menu exit and invalid-option recovery.
  - Dry-run combinator execution checks.
  - Self-test execution checks.
  - Ctrl+C regression check during a running job.

### Changed

- Release version updated to `v5.0`.
- Menu UX polish:
  - Dry-run marker in prompt.
  - Better spacing between setup summary and job selection.
- Colorized status output (Linux/macOS compatible):
  - Green for successful checks.
  - Red for errors/missing requirements.
  - Safe no-color fallback in unsupported terminals.
- Processor architecture cleanup:
  - Shared processor bootstrap helper (`processor_bootstrap`).
  - Shared hashcat base runner (`hashcat_base`).
  - Shared interrupt/cleanup helpers (`processor_interrupt`, `processor_cleanup`).
- Dry-run hardening:
  - Preprocessor/file/tool side effects are skipped and shown as `[DRY-RUN] would ...`.
  - Startup no longer creates potfile in dry-run mode; reports `would create`.

### Fixed

- Ctrl+C handling issues that could result in poor post-job menu behavior.
- Inconsistent processor trap/cleanup patterns.
- Broken cleanup path in option `5` interrupt handling.
- Options `15` and `22` now support both:
  - Directory of wordlists.
  - Single wordlist file.
- Additional shell safety and consistency fixes across processors and selectors.

### Internal

- Reduced duplication across processor scripts.
- Standardized processor startup and hashcat execution flow.

## v4.3 - Static By Default

- `hash-cracker.conf` is now required at startup
- Removed the `--static` flag and always load the configuration file by default

## v4.2 - Extra Wordlists

- Added [rockyou.txt](https://github.com/brannondorsey/naive-hashcat/releases/download/data/rockyou.txt) split in two parts `rockyou_p1.txt` / `rockyou_p2.txt`
- Added [NetZwerg.txt](https://weakpass.com/wordlist/510)

## v4.1 - To Show or not to Show

- Added option `-d` / `--disable-cracked`, this will stop cracked hashes being shown, preventing flooding of the console.
- Minor fixes

## v4.0 - The Merge

- Merge of [hash-cracker-apple-silicon](https://github.com/sensepost/hash-cracker-apple-silicon) into hash-cracker

## v3.9 - Custom Brute Force

- For the heavy lifters, you can now do custom length brute force attacks
- Changed the behavior of `trap` to not only clean temporary files but keep hash-cracker alive when intentionally or unintentionally `CTRL+C` is pressed

## v3.8 - Keep it Static

- Even more ability to set static parameters
- Added link to new [blog](https://sensepost.com/blog/2023/hash-cracker-password-cracking-done-effectively/)

## v3.7 - Just Before

- Introduced `hash-cracker.conf` to set a static config yourself
- Merged `mandatory-checks.sh` and `optional-checks.sh` into `parameters.sh`
- Changed all processors to use the static config file if chosen
- Option to use the static config `--static`

## v3.6 - World Password Day

- New rule - [stacking58](https://github.com/hashcat/hashcat/blob/master/rules/stacking58.rule)
- Added Stacker based on new rule
- Hashcat hardware monitoring can be enabled from now upon

## v3.5 - New hashes

- Updated supported hash types, based on hashcat `v6.2.6-420-gdc51a1a97`

## v3.4 - No More tmp_ and More Flexibility

- Moved from `tmp_` files to proper temporary file handling
- Handling of `CTRL+C` - will remove temporary file(s)
- Renamed processors to match with menu option number
- Added `cracklib.txt`
- Added new `parameters.sh` checking script that handles parameters given by the user
- Added option to disable `--loopback` (default: Enabled)

## v3.3.1 - Small Effective Adjustments

- Changes to `digitremover.sh`

## v3.3 - 1234567890

- Added `digitremover.sh`

## v3.2 - Custom Word List Generator

- Added Polish [wordlist](https://raw.githubusercontent.com/sigo/polish-dictionary/master/dist/pl.txt)
- Added missing `--hwmon-disable` flag to `markov-generator.sh`
- Replaced OneRuleToRuleThemAll with [OneRuleToRuleThemStill](https://github.com/stealthsploit/OneRuleToRuleThemStill)
- Split `requirements.sh` into two files `mandatory` and `optional`
- Added Custom Word List Generator - [CeWL](https://github.com/digininja/CeWL/)

## v3.1 - To speed or not to speed #kernels

- Optimized kernels are used by default but can be disabled with the `-n` or `--no-limit` flag
- Help menu implemented
- Moved search functionality
- Added Markov-chain password generator based on [bujimuji/markov-passwords](https://github.com/bujimuji/markov-passwords)
- Added [Dutch OpenTaal wordlist](https://github.com/OpenTaal/opentaal-wordlist/blob/master/wordlist.txt)

## v3.0 - 🚀

Besides some small changes you can now chose if you want to run things with a single or multiple word lists. As you can imagine, this will take much longer, but it is worth it.

- Added multi word list support
- Added `german.txt` word list
- Added two new, FaceBook based rules, thanks [@singe](https://twitter.com/singe)
- Disabled hardware monitoring (`--hwmon-disable`) for all processors
- Added word list `brutas-combined` - combining all lists in the 'passwords' category from [brutas](https://github.com/tasooshi/brutas/tree/master/wordlists/passwords)

## v2.9.4 - Fixed issue

- Fixed issue with splitting usernames from source file
- Added Russian word list

## v2.9.3 - Dump Optimization

- Moved from showing cracked hashes with hashcat for use as input to directly taking the potfile
  - Performance gain +/- 15%

## v2.9.2 - Additional word lists

- Added two Afrikaans word lists
- Extended public email providers list based on:
  - [Kikobeats/free-email-domains](https://github.com/Kikobeats/free-email-domains/blob/master/domains.json)
  - [ammarshah/all_email_provider_domains.txt](https://gist.github.com/ammarshah/f5c2624d767f91a7cbdc4e54db8dd0bf)

## v2.9.1 - AWK

- Moved from `cut` to `awk` since previously it was not compatible with multiple outputs

## v2.9 - More better

- Added `keyboardwalk.txt`
- Added `email-domains`
- Added descriptive text for combinator in `showinfo.sh`
- Added `?a` to brute-force pattern
- Added multiple brute-force patterns

## v2.8 - 3-rule

- Added `3.rule`
- Updated `light.sh` and `iterate.sh` with `3.rule`
- Added COVID-19 related word list (2 parts)
- Added `Robot_MyFavorite.rule`

## v2.7 - Username as Password

- Added support for username as password (currently only NTLM tested)
  - Extended the username as password with rules

## v2.6 - No more colors

- Added working directory for easy removal after finishing project
- Added new rule
- Removed coloring

## v2.5 - Small fixes/extras

- Added extra brute force task
- Fixed issue where the variable was not cleared properly on self restart of the 'selector' scripts
- Fixed issue with hash type selector not restarting on not-known hash type
- Added `multiple-wordlists.sh` processor - option 15
- Changed starting point after finishing task to 'main' instead of 'menu'
- Added three new word lists

## v2.4 - Mask Attack

- Removed standalone usage of `rulegen.py`
- Added complete [PACK](https://github.com/iphelix/pack) (Password Analysis and Cracking Kit by Peter Kacherginsky) repo
- Added [Mask Attack](https://hashcat.net/wiki/doku.php?id=mask_attack)
- Added NTLM (-m1000) example hashes

## v2.3 - Fingerprinting

- Added [Fingerprint Attack](https://hashcat.net/wiki/doku.php?id=fingerprint_attack)
- Added [hashcat-utils](https://github.com/hashcat/hashcat-utils)

## v2.2 - Potfile

- Added specific [potfile](https://hashcat.net/wiki/doku.php?id=frequently_asked_questions#what_is_a_potfile) instead of default

## v2.1 - Extra rules for iterating

- Added 4 rules
- Extended the iterating processor

## v2.0 - Redone way of working

- Took everything from the script and put it into separate scripts
- Changed from hardcoding hashcat path to dynamically with `command -v`
- Minor rearrange of menu options
- Search function showing sorted on number instead of source file
- Removed exporting results for now - will be back in future update

## v1.7 - PACK

- Added [PACK](https://github.com/iphelix/pack) (Password Analysis and Cracking Kit by Peter Kacherginsky) `rulegen.py`
- `rulegen.py` implemented and tested for NTLM (mode 1000)
- Moved some things around

## v1.6 - Again new rules

- Introducing new rules

## v1.5 - Some new rules

- Introducing some new rules
- Small changes
- New word lists
- Added search function to easily find the right hash type mode you need
- Renamed `processor.sh` to `hash-cracker.sh`

## v1.4 - Lets enter something yourself v2

- Added function to enter a specific word as input and brute force in front and after it
- Menu rearrange

## v1.3 - Lets enter something yourself

- Added function to enter a specific word as input and randomize it
- Extended hybrid processing with non-caps jobs

## v1.2 - Optimizing

- Removed `plain processing`
- Removed plain hashes from MD5 example
- Changed `-i` to `--increment` hybrid

## v1.1 - Added rule

- Added new rule - `OptimizedUpToDate.rule`
- Small changes in list and rule lists

## v1.0 - Release fully working state

- Fully working state

## v0.9 - Light and heavy lifting

- Made light and heavy rules separate job
- Added `fordyv1.rule`

## v0.8 - Combinator

- Added combination attack support
- Reduced information directly in the menu moved to separate overview
- Added simple information about the options

## v0.7 - Loop the loop

- Added `--loopback` to rule based cracking
- Extended brute force digits from 8 to 10

## v0.6 - Added Prefix and suffix

- Implemented prefix and suffix processing
- Reordered some functions

## v0.5 - Added Toggle-Case attack

- Adjusted default `bitmap-max` size to 24
- Added two brute force defaults
- Added the following rules (leetspeak, toggles1, toggles2)
- Added new rules to default processing job
- Added basic Toggle-Case attack

## v0.4 - Added Hybrid attack

- Added hybrid attack support
- Removed line for uniq hashes output because not showing correct numbers depending on input
- Reordered start menu

## v0.3 - Added plain processing

- Added the ability to process a plain word/password list against input hashes
- Added tab completion for hash list and word list selector

## v0.2 - Multiple changes

- New improved way of performing actions
- Requirements checker
- Iterations of results put into a separate function
- Added function for result processing / output
- Results to `final.txt` removed, must now use option to show results

## v0.1 - Initial release

- Initial release
