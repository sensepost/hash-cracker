#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REAL_PYTHON3="$(command -v python3)"
export REAL_PYTHON3
unset FINGERPRINT_SEGMENT_MAX MASK_SPEED MASK_SECONDS
cd "$REPO_ROOT"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/hash-cracker-smoke.XXXX")"
CONFIG_PATH="$TMP_DIR/hash-cracker.conf"
export HASH_CRACKER_CONFIG="$CONFIG_PATH"
export SESSION_LOG_DIR="$TMP_DIR/logs"
export COMMON_SUBSTR_BIN="$TMP_DIR/common-substr.sh"
export CEWL="$TMP_DIR/cewl"

cat >"$COMMON_SUBSTR_BIN" <<'EOF'
#!/usr/bin/env bash
if [ "${COMMON_SUBSTR_FAIL:-0}" = '1' ]; then
    exit 23
fi
printf 'preview\n'
EOF
chmod +x "$COMMON_SUBSTR_BIN"

cat >"$CEWL" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$CEWL"

printf 'hash:password\n' >"$TMP_DIR/input"
printf 'hash:password1\n' >"$TMP_DIR/hash-cracker.pot"
printf 'password\n' >"$TMP_DIR/wordlist.txt"
printf 'test\n' >"$TMP_DIR/wordlist2.txt"

cat >"$CONFIG_PATH" <<EOF
HASHCAT=($TMP_DIR/fake-hashcat)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF

cat >"$TMP_DIR/fake-hashcat" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$TMP_DIR/fake-hashcat"

TTY_TRACE_ENV="$TMP_DIR/tty-trace-env"
cat >"$TTY_TRACE_ENV" <<'EOF'
unset BASH_XTRACEFD
exec 2>>"${HASH_CRACKER_TRACE_FILE:-/dev/null}"
PS4='+${BASH_SOURCE[0]}:${LINENO}: '
export PS4
set -x
EOF

FIND_FAIL_BIN="$TMP_DIR/find-failure-bin"
mkdir -p "$FIND_FAIL_BIN"
cat >"$FIND_FAIL_BIN/find" <<'EOF'
#!/usr/bin/env bash
exit 127
EOF
chmod +x "$FIND_FAIL_BIN/find"

restore_config() {
    cat >"$CONFIG_PATH" <<EOF
HASHCAT=("$TMP_DIR/fake-hashcat")
DEVICE=1
HASHTYPE=1000
HASHLIST="$TMP_DIR/input"
POTFILE="$TMP_DIR/hash-cracker.pot"
WORDLIST="$TMP_DIR/wordlist.txt"
WORDLIST2="$TMP_DIR/wordlist2.txt"
EOF
}

cleanup() {
    restore_config
    rm -rf "$TMP_DIR"
}

trap cleanup EXIT

LAST_LOG=""
LAST_RC=0

run_case() {
    local name="$1"
    shift
    LAST_LOG="$TMP_DIR/$name.log"

    set +e
    "$@" >"$LAST_LOG" 2>&1
    LAST_RC=$?
    set -e
}

assert_rc_eq() {
    local expected="$1"
    if [ "$LAST_RC" -ne "$expected" ]; then
        echo "[FAIL] expected rc=$expected, got rc=$LAST_RC"
        cat "$LAST_LOG"
        exit 1
    fi
}

assert_contains() {
    local needle="$1"
    if ! grep -Fq -- "$needle" "$LAST_LOG"; then
        echo "[FAIL] expected output to contain: $needle"
        cat "$LAST_LOG"
        exit 1
    fi
}

assert_not_contains() {
    local needle="$1"
    if grep -Fq -- "$needle" "$LAST_LOG"; then
        echo "[FAIL] expected output not to contain: $needle"
        cat "$LAST_LOG"
        exit 1
    fi
}

echo "[smoke] campaign execution failure controls are explicit"
CAMPAIGN_MISSING_PATH="$TMP_DIR/missing-campaign.json"
run_case campaign_missing_manifest bash -lc "./hash-cracker.sh --execute '$CAMPAIGN_MISSING_PATH'"
assert_rc_eq 1
assert_contains "Campaign manifest not found: $CAMPAIGN_MISSING_PATH"

fail_with_log() {
    local message="$1"
    local log_file="$2"
    echo "[FAIL] $message"
    [ -f "$log_file" ] && cat "$log_file"
    exit 1
}

echo "[smoke] sourceable helpers cover defensive branches"
run_case helper_negative_duration bash -lc 'source ./hash-cracker.sh; [ "$(format_duration -1)" = "00:00:00" ]'
assert_rc_eq 0

run_case helper_read_prompt_eof bash -lc "source '$REPO_ROOT/hash-cracker.sh'; exec </dev/null; if read_prompt 'fixture prompt' VALUE 'Unable to read fixture input.'; then exit 1; else test \"\$?\" -eq 1; fi"
assert_rc_eq 0
assert_contains "Unable to read fixture input."

run_case helper_validate_potfile_success bash -lc "source ./hash-cracker.sh; validate_potfile '$TMP_DIR/hash-cracker.pot'"
assert_rc_eq 0

run_case helper_validate_potfile_empty bash -lc "source ./hash-cracker.sh; if validate_potfile ''; then exit 1; else exit 0; fi"
assert_rc_eq 0
assert_contains "Potfile path is empty."

run_case helper_validate_potfile_missing bash -lc "source ./hash-cracker.sh; if validate_potfile '$TMP_DIR/missing-validation-potfile'; then exit 1; else exit 0; fi"
assert_rc_eq 0
assert_contains "Potfile is missing: $TMP_DIR/missing-validation-potfile"

VALIDATION_DIRECTORY_POTFILE="$TMP_DIR/validation-directory-potfile"
mkdir -p "$VALIDATION_DIRECTORY_POTFILE"
run_case helper_validate_potfile_directory bash -lc "source ./hash-cracker.sh; if validate_potfile '$VALIDATION_DIRECTORY_POTFILE'; then exit 1; else exit 0; fi"
assert_rc_eq 0
assert_contains "Potfile is not a regular file: $VALIDATION_DIRECTORY_POTFILE"

run_case helper_validate_potfile_unreadable bash -lc "source ./hash-cracker.sh; potfile_is_readable() { return 1; }; if validate_potfile '$TMP_DIR/hash-cracker.pot'; then exit 1; else exit 0; fi"
assert_rc_eq 0
assert_contains "Potfile is not readable: $TMP_DIR/hash-cracker.pot"

run_case helper_validate_potfile_unwritable bash -lc "source ./hash-cracker.sh; potfile_is_writable() { return 1; }; if validate_potfile '$TMP_DIR/hash-cracker.pot'; then exit 1; else exit 0; fi"
assert_rc_eq 0
assert_contains "Potfile is not writable: $TMP_DIR/hash-cracker.pot"

HELPER_PRUNE_DIR="$TMP_DIR/helper-prune"
mkdir -p "$HELPER_PRUNE_DIR"
touch "$HELPER_PRUNE_DIR/session-20200101-000000-1.log"
run_case helper_prune_branches bash -lc "source ./hash-cracker.sh; prune_session_logs '$HELPER_PRUNE_DIR' invalid; prune_session_logs '$HELPER_PRUNE_DIR' 5"
assert_rc_eq 0

run_case helper_invalid_processor bash -lc 'source ./hash-cracker.sh; if run_processor 999; then exit 1; else exit 0; fi'
assert_rc_eq 0

run_case helper_invalid_processor_path bash -lc 'source ./hash-cracker.sh; if processor_path_by_id 999; then exit 1; else exit 0; fi'
assert_rc_eq 0

run_case helper_unsupported_preset bash -lc 'source ./hash-cracker.sh; preset_entries() { printf "invalid|Invalid fixture|2\\n"; }; if run_preset_mode invalid; then exit 1; else exit 0; fi'
assert_rc_eq 0

run_case helper_unknown_preset_job bash -lc 'source ./hash-cracker.sh; preset_entries() { printf "invalid|Invalid fixture|999\\n"; }; preset_job_supported() { return 0; }; if run_preset_mode invalid; then exit 1; else exit 0; fi'
assert_rc_eq 0

run_case helper_dynamic_bootstrap bash -lc "source ./hash-cracker.sh; printf '1000\\n$TMP_DIR/input\\n' | processor_bootstrap"
assert_rc_eq 0

HELPER_INTERRUPT_FILE="$TMP_DIR/helper-interrupt"
printf 'temporary\n' >"$HELPER_INTERRUPT_FILE"
run_case helper_interrupt bash -lc "source ./hash-cracker.sh; processor_interrupt '$HELPER_INTERRUPT_FILE'"
assert_rc_eq 130
if [ -e "$HELPER_INTERRUPT_FILE" ]; then
    fail_with_log "processor interrupt did not clean its temporary file" "$LAST_LOG"
fi

HELPER_CAMPAIGN_INTERRUPT_PROCESSOR="$TMP_DIR/helper-campaign-interrupt-processor.sh"
HELPER_CAMPAIGN_INTERRUPT_MARKER="$TMP_DIR/helper-campaign-interrupt.marker"
printf 'processor_interrupt\n' >"$HELPER_CAMPAIGN_INTERRUPT_PROCESSOR"
run_case helper_campaign_interrupt bash -lc "source '$REPO_ROOT/hash-cracker.sh'; menu_entries() { printf '1|Interrupt fixture|$HELPER_CAMPAIGN_INTERRUPT_PROCESSOR\\n'; }; CAMPAIGN_INTERRUPT_MARKER='$HELPER_CAMPAIGN_INTERRUPT_MARKER'; if run_processor 1; then exit 1; else test \"\$?\" -eq 130; fi"
assert_rc_eq 0
if [ ! -f "$HELPER_CAMPAIGN_INTERRUPT_MARKER" ]; then
    fail_with_log "campaign interrupt marker was not created" "$LAST_LOG"
fi

run_case helper_campaign_unknown_job bash -lc "source '$REPO_ROOT/hash-cracker.sh'; campaign_jobs_for_source() { printf '999'; }; if run_campaign_plan fixture '$TMP_DIR/unknown-job.json'; then exit 1; else exit 0; fi"
assert_rc_eq 0

run_case helper_campaign_dependency_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; campaign_jobs_for_source() { printf '1'; }; check_job_dependencies() { return 1; }; if run_campaign_plan fixture '$TMP_DIR/dependency-failure.json'; then exit 1; else exit 0; fi"
assert_rc_eq 0

run_case helper_campaign_plan_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; campaign_jobs_for_source() { printf '1'; }; check_job_dependencies() { return 0; }; run_processor() { return 1; }; if run_campaign_plan fixture '$TMP_DIR/plan-failure.json'; then exit 1; else exit 0; fi"
assert_rc_eq 0

run_case helper_campaign_plan_workspace_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; campaign_jobs_for_source() { printf '1'; }; check_job_dependencies() { return 0; }; run_processor() { return 0; }; init_campaign_workspace() { return 1; }; if run_campaign_plan fixture '$TMP_DIR/plan-workspace-failure.json'; then exit 1; else exit 0; fi"
assert_rc_eq 0

CAMPAIGN_WORKSPACE_COMMAND_MANIFEST="$TMP_DIR/workspace-command-failure.json"
: >"$CAMPAIGN_WORKSPACE_COMMAND_MANIFEST"
run_case helper_campaign_workspace_command_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; campaign_artifact_args() { CAMPAIGN_ARTIFACT_ARGS=(); }; python3() { case \"\${2:-}\" in validate) return 0 ;; workspace) return 1 ;; esac; }; if run_campaign_execute '$CAMPAIGN_WORKSPACE_COMMAND_MANIFEST' Executing; then exit 1; else exit 0; fi"
assert_rc_eq 0

run_case helper_campaign_workspace_secure_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; campaign_artifact_args() { CAMPAIGN_ARTIFACT_ARGS=(); }; python3() { case \"\${2:-}\" in validate) return 0 ;; workspace) printf '$TMP_DIR/private-workspace' ;; esac; }; ensure_private_directory() { return 1; }; if run_campaign_execute '$CAMPAIGN_WORKSPACE_COMMAND_MANIFEST' Executing; then exit 1; else exit 0; fi"
assert_rc_eq 0

PORTABLE_TMP_DIR="$TMP_DIR/portable-tmp"
mkdir -p "$PORTABLE_TMP_DIR"
run_case helper_temporary_path bash -lc "source '$REPO_ROOT/hash-cracker.sh'; TMPDIR='$PORTABLE_TMP_DIR/'; test \"\$(temporary_path marker)\" = '$PORTABLE_TMP_DIR/marker'; test \"\$(temporary_file_template custom)\" = '$PORTABLE_TMP_DIR/hash-cracker-custom.XXXXXX'"
assert_rc_eq 0
run_case helper_temporary_path_root bash -lc "source '$REPO_ROOT/hash-cracker.sh'; TMPDIR='/'; test \"\$(temporary_path marker)\" = '/marker'"
assert_rc_eq 0
run_case helper_temporary_file_allocation bash -lc "source '$REPO_ROOT/hash-cracker.sh'; TMPDIR='$PORTABLE_TMP_DIR/'; DRYRUN=''; path=\$(dryrun_tempfile allocation); case \"\$path\" in '$PORTABLE_TMP_DIR'/hash-cracker-tmp.*) test -f \"\$path\" ;; *) exit 1 ;; esac; rm -f -- \"\$path\""
assert_rc_eq 0
INVALID_TMP_DIR="$TMP_DIR/missing-tmpdir"
run_case helper_invalid_tmpdir bash -lc "source '$REPO_ROOT/hash-cracker.sh'; TMPDIR='$INVALID_TMP_DIR'; DRYRUN=''; if path=\$(dryrun_tempfile invalid); then exit 1; else exit 0; fi"
assert_rc_eq 0
run_case helper_legacy_campaign_tempfile bash -lc "source '$REPO_ROOT/hash-cracker.sh'; TMPDIR='$PORTABLE_TMP_DIR/'; CAMPAIGN_MODE=execute; CAMPAIGN_MANIFEST=legacy; CAMPAIGN_CURRENT_STEP=step-001; CAMPAIGN_TEMP_INDEX=0; path=\$(dryrun_tempfile input); case \"\$path\" in '$PORTABLE_TMP_DIR'/hash-cracker-campaign-*) exit 0 ;; *) exit 1 ;; esac"
assert_rc_eq 0

run_case helper_campaign_command_start_noop bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CAMPAIGN_MODE=plan; campaign_command_start"
assert_rc_eq 0

run_case helper_campaign_command_start_missing_manifest bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CAMPAIGN_MODE=execute; unset CAMPAIGN_MANIFEST; if campaign_command_start; then exit 1; else exit 0; fi"
assert_rc_eq 0

run_case helper_campaign_command_start_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CAMPAIGN_MODE=execute; CAMPAIGN_MANIFEST=fixture; CAMPAIGN_STEP_INDEX=0; CAMPAIGN_STEP_ID=step-001; CAMPAIGN_COMMAND_INDEX=0; python3() { return 1; }; if campaign_command_start; then exit 1; else exit 0; fi"
assert_rc_eq 0

run_case helper_campaign_command_record_noop bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CAMPAIGN_MODE=plan; campaign_command_record 0 fixture"
assert_rc_eq 0

run_case helper_campaign_command_record_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CAMPAIGN_MODE=execute; CAMPAIGN_MANIFEST=fixture; CAMPAIGN_STEP_INDEX=0; CAMPAIGN_STEP_ID=step-001; python3() { return 1; }; if campaign_command_record 0 fixture; then exit 1; else exit 0; fi"
assert_rc_eq 0

run_case helper_campaign_preserve_noop bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CAMPAIGN_MODE=plan; campaign_command_preserve_inputs '$TMP_DIR/input'"
assert_rc_eq 0

run_case helper_campaign_preserve_empty bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CAMPAIGN_MODE=execute; campaign_command_preserve_inputs"
assert_rc_eq 0

run_case helper_campaign_preserve_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CAMPAIGN_MODE=execute; CAMPAIGN_MANIFEST=fixture; CAMPAIGN_STEP_INDEX=0; CAMPAIGN_STEP_ID=step-001; CAMPAIGN_ACTIVE_COMMAND_INDEX=0; CAMPAIGN_PRESERVED_PATHS=(); python3() { return 1; }; if campaign_command_preserve_inputs '$TMP_DIR/input'; then exit 1; else exit 0; fi"
assert_rc_eq 0

run_case helper_processor_interrupt_preserve_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CAMPAIGN_MODE=execute; CAMPAIGN_ACTIVE_COMMAND_INDEX=0; CAMPAIGN_INTERRUPT_MARKER='$TMP_DIR/interrupt-preserve-failure'; campaign_command_preserve_inputs() { return 1; }; processor_interrupt '$TMP_DIR/input'"
assert_rc_eq 1
assert_contains "Unable to preserve interrupted campaign inputs; cleanup was skipped."

INTERRUPT_MARKER_DIRECTORY="$TMP_DIR/interrupt-marker-directory"
mkdir -p "$INTERRUPT_MARKER_DIRECTORY"
run_case helper_processor_interrupt_marker_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CAMPAIGN_MODE=execute; CAMPAIGN_ACTIVE_COMMAND_INDEX=-1; CAMPAIGN_INTERRUPT_MARKER='$INTERRUPT_MARKER_DIRECTORY'; processor_interrupt '$TMP_DIR/input'"
assert_rc_eq 1
assert_contains "Unable to preserve interrupted campaign inputs; cleanup was skipped."

run_case helper_campaign_command_finish_noop bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CAMPAIGN_MODE=plan; campaign_command_finish 0 0 0"
assert_rc_eq 0

run_case helper_campaign_command_finish_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CAMPAIGN_MODE=execute; CAMPAIGN_MANIFEST=fixture; CAMPAIGN_STEP_INDEX=0; CAMPAIGN_STEP_ID=step-001; python3() { return 1; }; if campaign_command_finish 0 0 0; then exit 1; else exit 0; fi"
assert_rc_eq 0

run_case helper_run_hashcat_checkpoint_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; source '$REPO_ROOT/scripts/parameters.sh' --dry-run; CAMPAIGN_MODE=execute; CAMPAIGN_COMMAND_INDEX=0; campaign_command_start() { return 1; }; if run_hashcat fixture; then exit 1; else test \"\$?\" -eq 1; fi"
assert_rc_eq 0

run_case helper_run_hashcat_finish_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; source '$REPO_ROOT/scripts/parameters.sh'; CAMPAIGN_MODE=execute; CAMPAIGN_COMMAND_INDEX=0; campaign_command_start() { CAMPAIGN_COMMAND_STATE=running; CAMPAIGN_SESSION_NAME=fixture; CAMPAIGN_RESTORE_FILE='$TMP_DIR/fixture.restore'; CAMPAIGN_RESTORE=0; CAMPAIGN_COMMAND_ARGS_FILE=; return 0; }; campaign_command_record() { return 0; }; campaign_command_finish() { return 1; }; if run_hashcat fixture; then exit 1; else test \"\$?\" -eq 1; fi"
assert_rc_eq 0

run_case helper_run_hashcat_record_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; source '$REPO_ROOT/scripts/parameters.sh'; CAMPAIGN_MODE=execute; CAMPAIGN_COMMAND_INDEX=-1; CAMPAIGN_COMMAND_FILE=fixture; CAMPAIGN_COMMAND_STATE=running; CAMPAIGN_SESSION_NAME=fixture; CAMPAIGN_RESTORE_FILE='$TMP_DIR/fixture.restore'; CAMPAIGN_RESTORE=0; CAMPAIGN_COMMAND_ARGS_FILE=; campaign_command_start() { return 0; }; campaign_record_command() { return 1; }; if run_hashcat fixture; then exit 1; else test \"\$?\" -eq 1; fi"
assert_rc_eq 0

run_case helper_run_hashcat_checkpoint_record_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; source '$REPO_ROOT/scripts/parameters.sh'; CAMPAIGN_MODE=execute; CAMPAIGN_COMMAND_INDEX=0; CAMPAIGN_COMMAND_STATE=running; CAMPAIGN_SESSION_NAME=fixture; CAMPAIGN_RESTORE_FILE='$TMP_DIR/fixture.restore'; CAMPAIGN_RESTORE=0; CAMPAIGN_COMMAND_ARGS_FILE=; campaign_command_start() { return 0; }; campaign_command_record() { return 1; }; if run_hashcat fixture; then exit 1; else test \"\$?\" -eq 1; fi"
assert_rc_eq 0

CAMPAIGN_RESTORE_MISMATCH_FILE="$TMP_DIR/campaign-restore-mismatch"
printf 'wrong-hashcat\0' >"$CAMPAIGN_RESTORE_MISMATCH_FILE"
run_case helper_run_hashcat_restore_mismatch bash -lc "source '$REPO_ROOT/hash-cracker.sh'; source '$REPO_ROOT/scripts/parameters.sh'; CAMPAIGN_MODE=execute; CAMPAIGN_COMMAND_INDEX=0; campaign_command_start() { CAMPAIGN_COMMAND_STATE=running; CAMPAIGN_COMMAND_ARGS_FILE='$CAMPAIGN_RESTORE_MISMATCH_FILE'; CAMPAIGN_RESTORE=0; return 0; }; if run_hashcat fixture; then exit 1; else test \"\$?\" -eq 1; fi"
assert_rc_eq 0

CAMPAIGN_RESTORE_EXISTING_FILE="$TMP_DIR/campaign-restore-existing"
printf '%s\0--restore\0' "$TMP_DIR/fake-hashcat" >"$CAMPAIGN_RESTORE_EXISTING_FILE"
run_case helper_run_hashcat_existing_restore bash -lc "source '$REPO_ROOT/hash-cracker.sh'; source '$REPO_ROOT/scripts/parameters.sh'; CAMPAIGN_MODE=execute; CAMPAIGN_COMMAND_INDEX=0; campaign_command_start() { CAMPAIGN_COMMAND_STATE=running; CAMPAIGN_COMMAND_ARGS_FILE='$CAMPAIGN_RESTORE_EXISTING_FILE'; CAMPAIGN_RESTORE=1; return 0; }; campaign_command_record() { return 0; }; campaign_command_finish() { return 0; }; run_hashcat fixture"
assert_rc_eq 0

PROCESSOR_SOURCE_FAILURE="$TMP_DIR/processor-source-failure.sh"
printf 'exit 7\n' >"$PROCESSOR_SOURCE_FAILURE"
run_case helper_run_processor_source_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; menu_entries() { printf '1|Fixture|$PROCESSOR_SOURCE_FAILURE\\n'; }; if run_processor 1; then exit 1; else test \"\$?\" -eq 7; fi"
assert_rc_eq 0

PROCESSOR_RETURN_FAILURE="$TMP_DIR/processor-return-failure.sh"
printf 'return 7\n' >"$PROCESSOR_RETURN_FAILURE"
run_case helper_run_processor_return_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; menu_entries() { printf '1|Fixture|$PROCESSOR_RETURN_FAILURE\\n'; }; run_processor 1"
assert_rc_eq 7

PROCESSOR_STATE_FAILURE="$TMP_DIR/processor-state-failure.sh"
printf 'PROCESSOR_FAILURE=1\n' >"$PROCESSOR_STATE_FAILURE"
run_case helper_run_processor_state_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; menu_entries() { printf '1|Fixture|$PROCESSOR_STATE_FAILURE\\n'; }; if run_processor 1; then exit 1; else test \"\$?\" -eq 1; fi"
assert_rc_eq 0

PROCESSOR_MARKER_FAILURE="$TMP_DIR/processor-marker-failure.sh"
printf 'exit 7\n' >"$PROCESSOR_MARKER_FAILURE"
PROCESSOR_MARKER="$TMP_DIR/processor-marker"
: >"$PROCESSOR_MARKER"
run_case helper_run_processor_marker_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; menu_entries() { printf '1|Fixture|$PROCESSOR_MARKER_FAILURE\\n'; }; CAMPAIGN_INTERRUPT_MARKER='$PROCESSOR_MARKER'; if run_processor 1; then exit 1; else test \"\$?\" -eq 7; fi"
assert_rc_eq 0

run_case helper_processor_require_file_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; PROCESSOR_FAILURE=0; if processor_require_file '$TMP_DIR/no-generated-output' Fixture; then exit 1; else test \"\$?\" -eq 1 && test \"\$PROCESSOR_FAILURE\" -eq 1; fi"
assert_rc_eq 0

CAMPAIGN_RECORD_FILE="$TMP_DIR/campaign-record-failure"
: >"$CAMPAIGN_RECORD_FILE"
run_case helper_campaign_record_command_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CAMPAIGN_CURRENT_STEP=step-001; CAMPAIGN_COMMAND_FILE='$CAMPAIGN_RECORD_FILE'; python3() { return 1; }; if campaign_record_command preview argument; then exit 1; else exit 0; fi"
assert_rc_eq 0

run_case helper_campaign_command_record_mktemp_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CAMPAIGN_MODE=execute; CAMPAIGN_MANIFEST=fixture; mktemp() { return 1; }; if campaign_command_record 0 preview argument; then exit 1; else exit 0; fi"
assert_rc_eq 0

run_case helper_campaign_command_record_printf_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CAMPAIGN_MODE=execute; CAMPAIGN_MANIFEST=fixture; mktemp() { /usr/bin/mktemp \"\$@\"; }; printf() { if [ \"\${1:-}\" = '%s\\0' ]; then return 1; else builtin printf \"\$@\"; fi; }; if campaign_command_record 0 preview argument; then exit 1; else exit 0; fi"
assert_rc_eq 0

run_case helper_campaign_plan_mktemp_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; campaign_jobs_for_source() { printf '1'; }; mktemp() { return 1; }; if run_campaign_plan fixture '$TMP_DIR/plan-mktemp-failure.json'; then exit 1; else exit 0; fi"
assert_rc_eq 0

run_case helper_campaign_plan_command_mktemp_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; campaign_jobs_for_source() { printf '1'; }; run_processor() { return 0; }; mktemp() { case \"\${1:-}\" in *campaign-steps.*) /usr/bin/mktemp \"\$@\" ;; *campaign-commands.*) return 1 ;; *) /usr/bin/mktemp \"\$@\" ;; esac; }; if run_campaign_plan fixture '$TMP_DIR/plan-command-mktemp-failure.json'; then exit 1; else exit 0; fi"
assert_rc_eq 0

run_case helper_private_directory_empty bash -lc "source '$REPO_ROOT/hash-cracker.sh'; if ensure_private_directory ''; then exit 1; else exit 0; fi"
assert_rc_eq 0

PRIVATE_DIRECTORY_FILE="$TMP_DIR/private-directory-file"
printf 'not a directory\n' >"$PRIVATE_DIRECTORY_FILE"
run_case helper_private_directory_file bash -lc "source '$REPO_ROOT/hash-cracker.sh'; if ensure_private_directory '$PRIVATE_DIRECTORY_FILE'; then exit 1; else exit 0; fi"
assert_rc_eq 0

PRIVATE_DIRECTORY_PARENT_BLOCKER="$TMP_DIR/private-directory-parent-blocker"
printf 'not a directory\n' >"$PRIVATE_DIRECTORY_PARENT_BLOCKER"
run_case helper_private_directory_mkdir_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; if ensure_private_directory '$PRIVATE_DIRECTORY_PARENT_BLOCKER/child'; then exit 1; else exit 0; fi"
assert_rc_eq 0

run_case helper_private_directory_owner_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; private_directory_owned() { return 1; }; if ensure_private_directory '$TMP_DIR/private-directory-owner-failure'; then exit 1; else exit 0; fi"
assert_rc_eq 0

run_case helper_private_directory_chmod_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; chmod() { return 1; }; if ensure_private_directory '$TMP_DIR/private-directory-chmod-failure'; then exit 1; else exit 0; fi"
assert_rc_eq 0

WORKSPACE_PARENT_BLOCKER="$TMP_DIR/workspace-parent-blocker"
printf 'not a directory\n' >"$WORKSPACE_PARENT_BLOCKER"
run_case helper_workspace_manifest_mkdir_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; if init_campaign_workspace '$WORKSPACE_PARENT_BLOCKER/manifest.json'; then exit 1; else exit 0; fi"
assert_rc_eq 0

WORKSPACE_CD_FAILURE="$TMP_DIR/workspace-cd-failure/manifest.json"
run_case helper_workspace_manifest_resolution_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; python3() { return 1; }; if campaign_workspace_for_manifest '$WORKSPACE_CD_FAILURE'; then exit 1; else exit 0; fi"
assert_rc_eq 0

run_case helper_campaign_workspace_resolution_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; campaign_workspace_for_manifest() { return 1; }; if init_campaign_workspace fixture; then exit 1; else exit 0; fi"
assert_rc_eq 0

CAMPAIGN_EXECUTE_MKTEMP_MANIFEST="$TMP_DIR/execute-mktemp-failure.json"
: >"$CAMPAIGN_EXECUTE_MKTEMP_MANIFEST"
run_case helper_campaign_execute_mktemp_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; campaign_artifact_args() { CAMPAIGN_ARTIFACT_ARGS=(); }; python3() { case \"\${2:-}\" in validate|mark-running) return 0 ;; next) printf '0|step-001|1|Fixture\\n' ;; esac; }; mktemp() { return 1; }; if run_campaign_execute '$CAMPAIGN_EXECUTE_MKTEMP_MANIFEST' Executing; then exit 1; else exit 0; fi"
assert_rc_eq 0

run_case helper_stats_export_cat_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; STATSEXPORT='$TMP_DIR/helper-cat-export.json'; SESSION_LOG_DISABLED=1; SESSION_LOG_AVAILABLE=0; SESSION_NEW_CRACKS=0; SESSION_NEW_UNIQUE=0; SESSION_GROWTH_BYTES=0; SESSION_POT_LINES_CUR=0; SESSION_POT_UNIQUE_CUR=0; SESSION_POT_BYTES_CUR=0; SESSION_HASHLIST_INPUT_UNIQUE=0; cat() { return 1; }; if export_session_stats_json; then exit 1; else test \"\$?\" -eq 1; fi"
assert_rc_eq 0
run_case helper_stats_export_mktemp_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; STATSEXPORT='$TMP_DIR/helper-mktemp-export.json'; SESSION_LOG_DISABLED=1; SESSION_LOG_AVAILABLE=0; SESSION_NEW_CRACKS=0; SESSION_NEW_UNIQUE=0; SESSION_GROWTH_BYTES=0; SESSION_POT_LINES_CUR=0; SESSION_POT_UNIQUE_CUR=0; SESSION_POT_BYTES_CUR=0; SESSION_HASHLIST_INPUT_UNIQUE=0; mktemp() { return 1; }; if export_session_stats_json; then exit 1; else test \"\$?\" -eq 1; fi"
assert_rc_eq 0
assert_contains "Unable to allocate stats export staging file"

run_case helper_stats_export_mv_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; STATSEXPORT='$TMP_DIR/helper-mv-export.json'; SESSION_LOG_DISABLED=1; SESSION_LOG_AVAILABLE=0; SESSION_NEW_CRACKS=0; SESSION_NEW_UNIQUE=0; SESSION_GROWTH_BYTES=0; SESSION_POT_LINES_CUR=0; SESSION_POT_UNIQUE_CUR=0; SESSION_POT_BYTES_CUR=0; SESSION_HASHLIST_INPUT_UNIQUE=0; mv() { return 1; }; if export_session_stats_json; then exit 1; else test \"\$?\" -eq 1; fi"
assert_rc_eq 0

run_case helper_session_log_link_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; SESSION_LOG_DIR='$TMP_DIR/helper-link-logs'; SESSION_STATS_LOGFILE=''; SESSION_LOG_DISABLED=0; ln() { return 1; }; init_session_stats_logfile"
assert_rc_eq 0
assert_contains "Unable to update latest session log link: $TMP_DIR/helper-link-logs/latest.log"

DEFAULT_LOG_CWD="$TMP_DIR/default-log-cwd"
mkdir -p "$DEFAULT_LOG_CWD"
run_case helper_default_session_log_dir bash -lc "cd '$DEFAULT_LOG_CWD'; source '$REPO_ROOT/hash-cracker.sh'; unset SESSION_LOG_DIR; SESSION_STATS_LOGFILE=''; SESSION_LOG_DISABLED=0; init_session_stats_logfile; test -d logs"
assert_rc_eq 0

run_case helper_default_session_log_failure bash -lc "cd '$DEFAULT_LOG_CWD'; source '$REPO_ROOT/hash-cracker.sh'; unset SESSION_LOG_DIR; SESSION_STATS_LOGFILE=''; SESSION_LOG_DISABLED=0; ensure_private_directory() { return 1; }; if init_session_stats_logfile; then exit 1; else exit 0; fi"
assert_rc_eq 0

run_case helper_session_cache_mktemp_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; HASHLIST='$TMP_DIR/input'; POTFILE='$TMP_DIR/hash-cracker.pot'; mktemp() { return 1; }; if init_session_stats; then exit 1; else exit 0; fi"
assert_rc_eq 0

FAILING_MKTEMP_BIN="$TMP_DIR/failing-mktemp-bin"
mkdir -p "$FAILING_MKTEMP_BIN"
cat >"$FAILING_MKTEMP_BIN/mktemp" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$FAILING_MKTEMP_BIN/mktemp"
run_case session_cache_mktemp_cli_failure bash -lc "PATH='$FAILING_MKTEMP_BIN:\$PATH' ./hash-cracker.sh --dry-run --job 1"
assert_rc_eq 1
assert_contains "Unable to allocate private session statistics cache."

HELPER_CACHE="$TMP_DIR/helper-cache"
run_case helper_hashlist_refresh bash -lc "source ./hash-cracker.sh; HASHLIST='$TMP_DIR/input'; POTFILE=/dev/null; SESSION_POT_UNIQUE_CACHE='$HELPER_CACHE'; SESSION_POT_LINES_LAST=0; SESSION_POT_BYTES_LAST=0; SESSION_POT_LINES_BASE=0; SESSION_POT_UNIQUE_BASE=0; SESSION_POT_BYTES_BASE=0; SESSION_POT_UNIQUE_CUR=0; SESSION_HASHLIST_PATH_LAST='$TMP_DIR/old-hashlist'; refresh_session_stats"
assert_rc_eq 0
run_case helper_incremental_empty_delta bash -lc "source ./hash-cracker.sh; if update_unique_plaintexts_incremental 0; then exit 0; else exit 1; fi"
assert_rc_eq 0

HELPER_INCREMENTAL_POT="$TMP_DIR/helper-incremental-pot"
printf 'hash:new\n' >"$HELPER_INCREMENTAL_POT"
run_case helper_incremental_cache_creation bash -lc "source ./hash-cracker.sh; POTFILE='$HELPER_INCREMENTAL_POT'; SESSION_POT_UNIQUE_CACHE='$TMP_DIR/missing-incremental-cache'; SESSION_POT_BYTES_CUR=9; SESSION_POT_UNIQUE_CUR=0; update_unique_plaintexts_incremental 1 0; test \"\$SESSION_POT_UNIQUE_CUR\" -eq 1"
assert_rc_eq 0

run_case helper_missing_pack_files bash -lc "source '$REPO_ROOT/hash-cracker.sh'; cd '$TMP_DIR'; MACHINE=Linux; DRYRUN=' '; if check_job_dependencies 12; then exit 1; else exit 0; fi"
assert_rc_eq 0
run_case helper_missing_pack_mask_files bash -lc "source '$REPO_ROOT/hash-cracker.sh'; cd '$TMP_DIR'; MACHINE=Linux; DRYRUN=' '; if check_job_dependencies 13; then exit 1; else exit 0; fi"
assert_rc_eq 0

NO_PYTHON_PATH="$TMP_DIR/no-python-path"
mkdir -p "$NO_PYTHON_PATH"
for plaintext_job in 9 10 11 12 13 14 17 19; do
    run_case "helper_missing_python_$plaintext_job" bash -lc "source '$REPO_ROOT/hash-cracker.sh'; MACHINE=Linux; DRYRUN=''; PATH='$NO_PYTHON_PATH'; if check_job_dependencies '$plaintext_job'; then exit 1; else exit 0; fi"
    assert_rc_eq 0
    assert_contains "Option $plaintext_job requires 'python3'."
done
run_case helper_missing_markov_helper bash -lc "source '$REPO_ROOT/hash-cracker.sh'; MACHINE=Linux; MKPASS_BIN='$TMP_DIR/missing-markov-helper'; if check_job_dependencies 17; then exit 1; else exit 0; fi"
assert_rc_eq 0
assert_contains "Option 17 requires '$TMP_DIR/missing-markov-helper'."

run_case helper_self_test_hashcat_available bash -lc "source '$REPO_ROOT/hash-cracker.sh'; DRYRUN=''; HASHCAT_BIN=/bin/true; HASHTYPE=1000; HASHTYPE_DISPLAY='1000 NTLM'; HASHLIST='$TMP_DIR/input'; WORDLIST='$TMP_DIR/wordlist.txt'; WORDLIST2='$TMP_DIR/wordlist2.txt'; MACHINE=Linux; CEWL='$CEWL'; check_job_dependencies() { return 0; }; run_self_test"
assert_rc_eq 0
assert_contains "Self-test passed: all checks succeeded."
run_case helper_self_test_hashcat_missing bash -lc "source '$REPO_ROOT/hash-cracker.sh'; DRYRUN=''; HASHCAT_BIN='$TMP_DIR/missing-helper-hashcat'; HASHTYPE=1000; HASHTYPE_DISPLAY='1000 NTLM'; HASHLIST='$TMP_DIR/input'; WORDLIST='$TMP_DIR/wordlist.txt'; WORDLIST2='$TMP_DIR/wordlist2.txt'; MACHINE=Linux; CEWL='$CEWL'; check_job_dependencies() { return 0; }; run_self_test"
assert_rc_eq 1
assert_contains "HASHCAT executable missing/unusable"
assert_contains "Self-test failed: 1 issue(s) found, 0 warning(s)."

DIGIT_CONFIG="$TMP_DIR/digitremover.conf"
DIGIT_POTFILE="$TMP_DIR/digitremover.pot"
DIGIT_CAPTURE="$TMP_DIR/digitremover-candidates"
printf 'user::domain:challenge:proof:pass123\n' >"$DIGIT_POTFILE"
cat >"$DIGIT_CONFIG" <<EOF
HASHCAT=$TMP_DIR/fake-hashcat
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$DIGIT_POTFILE
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case digitremover_potfile_extraction bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CONFIGFILE='$DIGIT_CONFIG'; CAPTURE='$DIGIT_CAPTURE'; run_hashcat() { local argument; for argument in \"\$@\"; do if [ -f \"\$argument\" ] && [ \"\$argument\" != \"\$HASHLIST\" ] && [ \"\$argument\" != \"\$POTFILE\" ] && [ ! -f \"\$CAPTURE\" ]; then cat \"\$argument\" >\"\$CAPTURE\"; return 0; fi; done; return 0; }; source '$REPO_ROOT/scripts/processors/19-digitremover.sh'"
assert_rc_eq 0
if ! grep -Fxq 'pass' "$DIGIT_CAPTURE"; then
    fail_with_log "digit-remover did not extract the final potfile field" "$LAST_LOG"
fi

run_case parameters_list_jobs_case bash -lc "source '$REPO_ROOT/hash-cracker.sh'; source '$REPO_ROOT/scripts/parameters.sh' --list-jobs"
assert_rc_eq 0
run_case parameters_list_presets_case bash -lc "source '$REPO_ROOT/hash-cracker.sh'; source '$REPO_ROOT/scripts/parameters.sh' --list-presets"
assert_rc_eq 0

echo "[smoke] help output includes self-test flag"
run_case help bash -lc "./hash-cracker.sh --help"
assert_rc_eq 0
assert_contains "--self-test / --doctor"
assert_contains "--stats-debug"
assert_contains "--stats-export-scope [latest|all]"
assert_contains "--preset [NAME]"
assert_contains "--list-presets"
assert_contains "--campaign-status PATH"

echo "[smoke] stats debug flag is accepted"
run_case stats_debug bash -lc "printf '0\n' | ./hash-cracker.sh --dry-run --stats-debug"
assert_rc_eq 0
assert_contains "Stats debug output enabled"
assert_contains "Bye..."

echo "[smoke] color initialization works in a terminal"
run_case colors_tty env -u NO_COLOR BASH_ENV="$TTY_TRACE_ENV" TERM=xterm script -qec './hash-cracker.sh --dry-run --job 1' /dev/null
assert_rc_eq 0
assert_contains "Brute force processing done"

echo "[smoke] fresh-checkout configuration failures are clear"
run_case missing_config bash -lc "HASH_CRACKER_CONFIG='$TMP_DIR/missing.conf' ./hash-cracker.sh --dry-run"
assert_rc_eq 1
assert_contains "Missing required configuration file"

INCOMPLETE_CONFIG="$TMP_DIR/incomplete.conf"
printf 'HASHCAT=(%s)\nDEVICE=1\n' "$TMP_DIR/fake-hashcat" >"$INCOMPLETE_CONFIG"
run_case incomplete_config bash -lc "HASH_CRACKER_CONFIG='$INCOMPLETE_CONFIG' ./hash-cracker.sh --dry-run"
assert_rc_eq 1
assert_contains "Missing required setting 'HASHTYPE'"

echo "[smoke] missing flag values fail before startup"
run_case missing_flag_value bash -lc "./hash-cracker.sh --stats-export"
assert_rc_eq 1
assert_contains "Missing value for --stats-export"

run_case campaign_missing_plan_value bash -lc "./hash-cracker.sh --plan"
assert_rc_eq 1
assert_contains "Missing value for --plan"

run_case campaign_missing_plan_equals_value bash -lc "./hash-cracker.sh --plan="
assert_rc_eq 1
assert_contains "Missing value for --plan"

run_case campaign_missing_plan_output bash -lc "./hash-cracker.sh --plan quick"
assert_rc_eq 1
assert_contains "Campaign plans require --output PATH."

run_case campaign_missing_output_value bash -lc "./hash-cracker.sh --output"
assert_rc_eq 1
assert_contains "Missing value for --output"

run_case campaign_missing_output_equals_value bash -lc "./hash-cracker.sh --output="
assert_rc_eq 1
assert_contains "Missing value for --output"

run_case campaign_missing_execute_value bash -lc "./hash-cracker.sh --execute"
assert_rc_eq 1
assert_contains "Missing value for --execute"

run_case campaign_missing_execute_equals_value bash -lc "./hash-cracker.sh --execute="
assert_rc_eq 1
assert_contains "Missing value for --execute"

run_case campaign_missing_resume_value bash -lc "./hash-cracker.sh --resume"
assert_rc_eq 1
assert_contains "Missing value for --resume"

run_case campaign_missing_resume_equals_value bash -lc "./hash-cracker.sh --resume="
assert_rc_eq 1
assert_contains "Missing value for --resume"

run_case campaign_output_without_plan bash -lc "./hash-cracker.sh --output campaign.json"
assert_rc_eq 1
assert_contains "--output is only valid with --plan or --results."

run_case campaign_execute_resume_conflict bash -lc "./hash-cracker.sh --execute one.json --resume two.json"
assert_rc_eq 1
assert_contains "Use either --execute or --resume"

run_case campaign_plan_execute_conflict bash -lc "./hash-cracker.sh --plan quick --output plan.json --execute plan.json"
assert_rc_eq 1
assert_contains "Use either --plan or --execute/--resume"

run_case campaign_plan_job_conflict bash -lc "./hash-cracker.sh --plan quick --output plan.json --job 1"
assert_rc_eq 1
assert_contains "Use either --plan or --preset/--job"

run_case campaign_execute_job_conflict bash -lc "./hash-cracker.sh --execute plan.json --job 1"
assert_rc_eq 1
assert_contains "Use either --execute/--resume or --preset/--job"

run_case campaign_resume_preset_conflict bash -lc "./hash-cracker.sh --resume plan.json --preset quick"
assert_rc_eq 1
assert_contains "Use either --execute/--resume or --preset/--job"

run_case campaign_missing_status_value bash -lc "./hash-cracker.sh --campaign-status"
assert_rc_eq 1
assert_contains "Missing value for --campaign-status"

run_case campaign_missing_status_equals_value bash -lc "./hash-cracker.sh --campaign-status="
assert_rc_eq 1
assert_contains "Missing value for --campaign-status"

run_case campaign_status_resume_conflict bash -lc "./hash-cracker.sh --campaign-status=plan.json --resume plan.json"
assert_rc_eq 1
assert_contains "--campaign-status cannot be combined with"

run_case campaign_status_missing_manifest bash -lc "./hash-cracker.sh --campaign-status '$TMP_DIR/missing-campaign.json'"
assert_rc_eq 1
assert_contains "cannot read manifest $TMP_DIR/missing-campaign.json"

run_case campaign_status_without_python bash -lc "command() { [ \"\$2\" != python3 ] && builtin command \"\$@\"; }; source '$REPO_ROOT/hash-cracker.sh'; source '$REPO_ROOT/scripts/parameters.sh' --campaign-status plan.json"
assert_rc_eq 1
assert_contains "--campaign-status requires python3."

run_case campaign_interactive_job bash -lc "./hash-cracker.sh --plan 2 --output '$TMP_DIR/interactive-campaign.json'"
assert_rc_eq 1
assert_contains "requires interactive input or is unsupported"

run_case campaign_invalid_preset bash -lc "./hash-cracker.sh --plan nope --output '$TMP_DIR/invalid-campaign.json'"
assert_rc_eq 1
assert_contains "Invalid campaign preset: nope"

echo "[smoke] early informational and CLI validation modes are deterministic"
run_case module_info bash -lc "./hash-cracker.sh --module-info"
assert_rc_eq 0
assert_contains "Information about the modules"
assert_contains "14. Fingerprint attack"
assert_contains "22. Directory of word lists plain and then with buka_400k"

run_case search_hash_type bash -lc "./hash-cracker.sh --search ntlm"
assert_rc_eq 0
assert_contains "1000 | NTLM"

# The layout of Hashcat 8: it lists the hash types after -hh, but not after --help.
SEARCH_HASHCAT="$TMP_DIR/search-hashcat"
cat >"$SEARCH_HASHCAT" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' '- [ Options ] -' '' ' -m, --hash-type | Num | Hash-type, references below | -m 1000'
if [ "$1" = -hh ]; then
    printf '%s\n' '- [ Hash Modes ] -' '' \
        '      # | Name                         | Category' \
        '  ======+==============================+==============' \
        '     10 | NTLM twice, new type         | Raw Hash' \
        '  99997 | NTLM of tomorrow             | Raw Hash'
fi
printf '%s\n' '- [ Attack Modes ] -' '' '  0 | Straight NTLM'
EOF
chmod +x "$SEARCH_HASHCAT"
sed "s|^HASHCAT=.*|HASHCAT=($SEARCH_HASHCAT)|; s|^HASHTYPE=.*|HASHTYPE=99997|" "$CONFIG_PATH" >"$TMP_DIR/search.conf"
run_case search_configured_hashcat env HASH_CRACKER_CONFIG="$TMP_DIR/search.conf" ./hash-cracker.sh --search ntlm
assert_rc_eq 0
if [ "$(cat "$LAST_LOG")" != $'     10 | NTLM twice, new type\n  99997 | NTLM of tomorrow' ]; then
    fail_with_log "--search did not print the list of the configured Hashcat" "$LAST_LOG"
fi
run_case search_no_match env HASH_CRACKER_CONFIG="$TMP_DIR/search.conf" ./hash-cracker.sh --search 1000
assert_rc_eq 1
run_case hashtype_of_configured_hashcat env HASH_CRACKER_CONFIG="$TMP_DIR/search.conf" ./hash-cracker.sh --self-test
assert_contains "HASHTYPE is known: 99997 NTLM of tomorrow"
run_case hashtype_dry_run env HASH_CRACKER_CONFIG="$TMP_DIR/search.conf" ./hash-cracker.sh --self-test --dry-run
assert_contains "HASHTYPE 99997 is not in the list of hash types."

echo "[smoke] --search falls back to the bundled list without a usable Hashcat"
if grep -Evq '^ {0,6}[0-9]{1,7} \| [^ ].*[^ ]$' scripts/extensions/hashtypes \
    || [ -n "$(awk '{ print $1 }' scripts/extensions/hashtypes | sort | uniq -d)" ]; then
    echo "[FAIL] the bundled list of hash types has an invalid or repeated entry"
    exit 1
fi
run_case search_fallback ./hash-cracker.sh --search argon2
assert_rc_eq 0
assert_contains "$TMP_DIR/fake-hashcat gives no list of hash types. This is the bundled list."
assert_contains "34000 | Argon2"
mkdir -p "$TMP_DIR/path-hashcat"
cp "$SEARCH_HASHCAT" "$TMP_DIR/path-hashcat/hashcat"
run_case search_hashcat_in_path env HASH_CRACKER_CONFIG="$TMP_DIR/no-such.conf" PATH="$TMP_DIR/path-hashcat:/usr/bin:/bin" ./hash-cracker.sh --search ntlm
assert_rc_eq 0
assert_contains "99997 | NTLM of tomorrow"
assert_not_contains "bundled list"

run_case search_missing_value bash -lc "./hash-cracker.sh --search"
assert_rc_eq 1
assert_contains "Please provide a search value"

run_case unknown_parameter bash -lc "./hash-cracker.sh --not-a-real-flag"
assert_rc_eq 1
assert_contains "Unknown parameter passed: --not-a-real-flag"

run_case invalid_job_value bash -lc "./hash-cracker.sh --dry-run --job nope"
assert_rc_eq 1
assert_contains "Invalid value for --job. Expected a numeric job ID."

run_case missing_job_value bash -lc "./hash-cracker.sh --dry-run --job"
assert_rc_eq 1
assert_contains "Invalid value for --job. Expected a numeric job ID."

run_case invalid_job_equals_value bash -lc "./hash-cracker.sh --dry-run --job=oops"
assert_rc_eq 1
assert_contains "Invalid value for --job. Expected a numeric job ID."

run_case missing_preset_value bash -lc "./hash-cracker.sh --dry-run --preset"
assert_rc_eq 1
assert_contains "Missing value for --preset. Provide a preset name."

run_case missing_stats_scope_value bash -lc "./hash-cracker.sh --dry-run --stats-export-scope"
assert_rc_eq 1
assert_contains "Invalid value for --stats-export-scope. Use 'latest' or 'all'."

run_case invalid_stats_scope_equals_value bash -lc "./hash-cracker.sh --dry-run --stats-export-scope=broken"
assert_rc_eq 1
assert_contains "Invalid value for --stats-export-scope. Use 'latest' or 'all'."

run_case invalid_session_log_keep bash -lc "./hash-cracker.sh --dry-run --session-log-keep nope"
assert_rc_eq 1
assert_contains "Invalid value for --session-log-keep. Expected a non-negative integer."

run_case invalid_session_log_keep_equals bash -lc "./hash-cracker.sh --dry-run --session-log-keep=-1"
assert_rc_eq 1
assert_contains "Invalid value for --session-log-keep. Expected a non-negative integer."

run_case short_help bash -lc "./hash-cracker.sh -h"
assert_rc_eq 0
assert_contains "Usage: ./hash-cracker.sh [FLAG]"

run_case short_module_info bash -lc "./hash-cracker.sh -m"
assert_rc_eq 0
assert_contains "Information about the modules"

run_case short_search bash -lc "./hash-cracker.sh -s ntlm"
assert_rc_eq 0
assert_contains "1000 | NTLM"

run_case doctor_alias bash -lc "./hash-cracker.sh --doctor --dry-run"
if [ "$LAST_RC" -ne 0 ] && [ "$LAST_RC" -ne 1 ]; then
    echo "[FAIL] expected --doctor rc to be 0 or 1, got rc=$LAST_RC"
    cat "$LAST_LOG"
    exit 1
fi
assert_contains "Self-test: configuration and dependency checks"

STATS_EXPORT_EQUALS_PATH="$TMP_DIR/stats-export-equals.json"
run_case stats_export_equals bash -lc "printf '0\n' | ./hash-cracker.sh --dry-run --stats-export='$STATS_EXPORT_EQUALS_PATH'"
assert_rc_eq 0
if [ ! -s "$STATS_EXPORT_EQUALS_PATH" ]; then
    fail_with_log "equals-form stats export file was not created" "$LAST_LOG"
fi

STATS_EXPORT_SCOPE_EQUALS_PATH="$TMP_DIR/stats-export-scope-equals.json"
run_case stats_export_scope_equals bash -lc "printf '0\n' | ./hash-cracker.sh --dry-run --stats-export='$STATS_EXPORT_SCOPE_EQUALS_PATH' --stats-export-scope=all"
assert_rc_eq 0
if ! grep -Fq '"export_scope": "all"' "$STATS_EXPORT_SCOPE_EQUALS_PATH"; then
    fail_with_log "equals-form stats export scope was not applied" "$STATS_EXPORT_SCOPE_EQUALS_PATH"
fi

run_case stats_export_equals_missing_value bash -lc "./hash-cracker.sh --dry-run --stats-export="
assert_rc_eq 1
assert_contains "Missing value for --stats-export. Provide a file path."

run_case preset_equals bash -lc "./hash-cracker.sh --dry-run --preset=quick"
assert_rc_eq 0
assert_contains "Running preset 'quick' (jobs: 1,9)"

run_case job_equals bash -lc "./hash-cracker.sh --dry-run --job=1"
assert_rc_eq 0
assert_contains "Job 1 (Brute force) completed in"

run_case session_log_keep_equals bash -lc "printf '0\n' | SESSION_LOG_DIR='$TMP_DIR/equals-retention-logs' ./hash-cracker.sh --dry-run --session-log-keep=1"
assert_rc_eq 0
assert_contains "Session log retention: keeping last 1 file(s)"

run_case preset_equals_missing_value bash -lc "./hash-cracker.sh --dry-run --preset="
assert_rc_eq 1
assert_contains "Missing value for --preset. Provide a preset name."

echo "[smoke] stats export writes JSON file"
STATS_EXPORT_PATH="$TMP_DIR/stats-export.json"
run_case stats_export bash -lc "printf '0\n' | ./hash-cracker.sh --dry-run --stats-export \"$STATS_EXPORT_PATH\""
assert_rc_eq 0
if [ ! -s "$STATS_EXPORT_PATH" ]; then
    fail_with_log "stats export file was not created" "$LAST_LOG"
fi
if ! python3 - "$STATS_EXPORT_PATH" <<'PY'; then
import json
import os
import sys
from pathlib import Path

json.load(open(sys.argv[1], encoding="utf-8"))
assert (Path(sys.argv[1]).stat().st_mode & 0o777) == 0o600
logs = list(Path(os.environ["SESSION_LOG_DIR"]).glob("session-*.log"))
assert logs
assert all((path.stat().st_mode & 0o777) == 0o600 for path in logs)
PY
    fail_with_log "stats export was not created with private permissions" "$STATS_EXPORT_PATH"
fi
if ! grep -Fq '"generated_at"' "$STATS_EXPORT_PATH"; then
    fail_with_log "stats export missing generated_at key" "$STATS_EXPORT_PATH"
fi

echo "[smoke] stats export rejects aliases of protected files"
ln -s "$TMP_DIR/hash-cracker.pot" "$TMP_DIR/protected-pot-alias"
ln "$TMP_DIR/hash-cracker.pot" "$TMP_DIR/protected-pot-hardlink"
for protected_path in \
    "$TMP_DIR/hash-cracker.pot" \
    "$TMP_DIR/./hash-cracker.pot" \
    "$TMP_DIR/protected-pot-alias" \
    "$TMP_DIR/protected-pot-hardlink" \
    "$TMP_DIR/input" \
    "$TMP_DIR/wordlist.txt" \
    "$TMP_DIR/wordlist2.txt" \
    "$CONFIG_PATH" \
    "$TMP_DIR/fake-hashcat"; do
    protected_snapshot="$TMP_DIR/protected-snapshot"
    cp -L "$protected_path" "$protected_snapshot"
    run_case stats_export_collision bash -lc "./hash-cracker.sh --dry-run --job 99 --stats-export '$protected_path'"
    assert_rc_eq 1
    assert_contains "Stats export path conflicts with protected input or campaign state:"
    if ! cmp -s "$protected_snapshot" "$protected_path"; then
        fail_with_log "stats export changed a protected path: $protected_path" "$LAST_LOG"
    fi
done
if ! grep -Fq '"schema_version": "1"' "$STATS_EXPORT_PATH"; then
    fail_with_log "stats export missing schema_version" "$STATS_EXPORT_PATH"
fi
if ! grep -Fq '"session"' "$STATS_EXPORT_PATH"; then
    fail_with_log "stats export missing session object" "$STATS_EXPORT_PATH"
fi
if ! grep -Fq '"potfile_totals"' "$STATS_EXPORT_PATH"; then
    fail_with_log "stats export missing potfile_totals object" "$STATS_EXPORT_PATH"
fi
run_case helper_json_escape_controls bash -lc 'source ./hash-cracker.sh; value=$(printf "quote\\\" slash\\\\ newline\\n control\\001 cr\\r tab\\t"); escaped=$(json_escape "$value"); printf "\\\"%s\\\"" "$escaped" | python3 -c "import json,sys; json.load(sys.stdin)"'
assert_rc_eq 0

echo "[smoke] stats export scope all includes history entries"
STATS_EXPORT_ALL_PATH="$TMP_DIR/stats-export-all.json"
run_case stats_export_all bash -lc "printf '0\n' | PATH='$FIND_FAIL_BIN:$PATH' ./hash-cracker.sh --dry-run --stats-export \"$STATS_EXPORT_ALL_PATH\" --stats-export-scope all"
assert_rc_eq 0
if ! python3 - "$STATS_EXPORT_ALL_PATH" <<'PY'; then
import json
import sys

json.load(open(sys.argv[1], encoding="utf-8"))
PY
    fail_with_log "stats export scope all was not valid JSON" "$STATS_EXPORT_ALL_PATH"
fi
if ! grep -Fq '"export_scope": "all"' "$STATS_EXPORT_ALL_PATH"; then
    fail_with_log "stats export scope all missing export_scope marker" "$STATS_EXPORT_ALL_PATH"
fi
if ! grep -Fq '"history": [' "$STATS_EXPORT_ALL_PATH"; then
    fail_with_log "stats export scope all missing history array" "$STATS_EXPORT_ALL_PATH"
fi
if ! grep -Fq '"message": "Session stats:' "$STATS_EXPORT_ALL_PATH"; then
    fail_with_log "stats export scope all missing parsed session stats message entries" "$STATS_EXPORT_ALL_PATH"
fi

SESSION_PATHS_DIR="$TMP_DIR/session-paths"
mkdir -p "$SESSION_PATHS_DIR/session-20200104-directory.log"
printf '[2020-01-01] first\n' >"$SESSION_PATHS_DIR/session-20200101-first.log"
printf '[2020-01-02] second\n' >"$SESSION_PATHS_DIR/session-20200102-second.log"
ln -s "$SESSION_PATHS_DIR/session-20200101-first.log" "$SESSION_PATHS_DIR/session-20200100-symlink.log"
ln -s "$SESSION_PATHS_DIR/missing.log" "$SESSION_PATHS_DIR/session-20200103-broken.log"
run_case helper_session_log_paths bash -lc "source '$REPO_ROOT/hash-cracker.sh'; output=\$(session_log_paths '$SESSION_PATHS_DIR'); case \"\$output\" in *session-20200101-first.log*session-20200102-second.log*) ;; *) exit 1 ;; esac; case \"\$output\" in *symlink*|*broken*|*directory*) exit 1 ;; esac"
assert_rc_eq 0

echo "[smoke] session logging controls are isolated and observable"
NO_LOG_EXPORT="$TMP_DIR/no-log-stats.json"
run_case no_session_log bash -lc "printf '0\n' | SESSION_LOG_DIR='$TMP_DIR/no-logs' ./hash-cracker.sh --dry-run --no-session-log --stats-export '$NO_LOG_EXPORT'"
assert_rc_eq 0
assert_not_contains "Session log file: logs/"
if ! grep -Fq '"enabled": false' "$NO_LOG_EXPORT"; then
    fail_with_log "stats export did not record disabled session logging" "$NO_LOG_EXPORT"
fi

RETENTION_LOG_DIR="$TMP_DIR/retention-logs"
mkdir -p "$RETENTION_LOG_DIR"
touch "$RETENTION_LOG_DIR/session-20200101-000000-1.log" "$RETENTION_LOG_DIR/session-20200102-000000-2.log"
run_case session_log_retention bash -lc "printf '0\n' | PATH='$FIND_FAIL_BIN:$PATH' SESSION_LOG_DIR='$RETENTION_LOG_DIR' ./hash-cracker.sh --dry-run --session-log-keep 1"
assert_rc_eq 0
if [ -e "$RETENTION_LOG_DIR/session-20200101-000000-1.log" ] || [ -e "$RETENTION_LOG_DIR/session-20200102-000000-2.log" ]; then
    fail_with_log "session log retention did not keep one log" "$LAST_LOG"
fi
if [ ! -L "$RETENTION_LOG_DIR/latest.log" ]; then
    fail_with_log "auto-created session logs did not update latest.log" "$LAST_LOG"
fi
RETENTION_LATEST_TARGET="$(readlink "$RETENTION_LOG_DIR/latest.log")"
if [ ! -f "$RETENTION_LOG_DIR/$RETENTION_LATEST_TARGET" ]; then
    fail_with_log "latest.log does not point to the active session log" "$LAST_LOG"
fi

EXPLICIT_RETENTION_DIR="$TMP_DIR/explicit-retention-logs"
EXPLICIT_RETENTION_LOG="$TMP_DIR/explicit-retention.log"
mkdir -p "$EXPLICIT_RETENTION_DIR"
touch "$EXPLICIT_RETENTION_DIR/session-20200101-000000-1.log" "$EXPLICIT_RETENTION_DIR/session-20200102-000000-2.log"
run_case explicit_session_log_retention bash -lc "printf '0\n' | SESSION_LOG_DIR='$EXPLICIT_RETENTION_DIR' SESSION_STATS_LOGFILE='$EXPLICIT_RETENTION_LOG' ./hash-cracker.sh --dry-run --session-log-keep 1"
assert_rc_eq 0
if [ ! -f "$EXPLICIT_RETENTION_DIR/session-20200101-000000-1.log" ] || [ ! -f "$EXPLICIT_RETENTION_DIR/session-20200102-000000-2.log" ]; then
    fail_with_log "explicit session log path was unexpectedly pruned" "$LAST_LOG"
fi
if [ -L "$EXPLICIT_RETENTION_DIR/latest.log" ]; then
    fail_with_log "explicit session log path unexpectedly updated latest.log" "$LAST_LOG"
fi

run_case session_log_retention_zero bash -lc "printf '0\n' | ./hash-cracker.sh --dry-run --session-log-keep 0"
assert_rc_eq 0
assert_contains "Session log retention: keeping all files (pruning disabled)"

echo "[smoke] invalid stats export scope fails clearly"
run_case stats_export_scope_invalid bash -lc "./hash-cracker.sh --stats-export \"$TMP_DIR/invalid-scope.json\" --stats-export-scope nope"
assert_rc_eq 1
assert_contains "Invalid value for --stats-export-scope. Use 'latest' or 'all'."

echo "[smoke] missing runtime data files are handled without mutation in dry-run"
MISSING_POTFILE="$TMP_DIR/missing-potfile"
rm -f "$MISSING_POTFILE"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($TMP_DIR/fake-hashcat)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$MISSING_POTFILE
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case missing_potfile bash -lc "./hash-cracker.sh --dry-run --job 1"
assert_rc_eq 0
assert_contains "Potfile not present, dry-run will not create $MISSING_POTFILE"
if [ -e "$MISSING_POTFILE" ]; then
    fail_with_log "dry-run unexpectedly created the missing potfile" "$LAST_LOG"
fi

run_case create_missing_potfile bash -lc "printf '0\n' | ./hash-cracker.sh -n"
assert_rc_eq 0
assert_contains "Potfile was missing. Created an empty potfile: $MISSING_POTFILE"
assert_contains "Bye..."
if ! python3 -c 'from pathlib import Path; import sys; f = Path(sys.argv[1]); assert f.read_bytes() == b"" and f.stat().st_mode & 0o777 == 0o600' "$MISSING_POTFILE"; then
    fail_with_log "new potfile is not empty with owner-only permissions" "$LAST_LOG"
fi
printf 'hash:existing\n' >"$MISSING_POTFILE"
run_case preserve_existing_potfile bash -lc "printf '0\n' | ./hash-cracker.sh -n"
assert_rc_eq 0
assert_not_contains "Created an empty potfile"
if [ "$(cat "$MISSING_POTFILE")" != 'hash:existing' ]; then
    fail_with_log "existing potfile contents changed at startup" "$LAST_LOG"
fi

MISSING_HASHLIST="$TMP_DIR/missing-hashlist"
MISSING_WORDLIST="$TMP_DIR/missing-wordlist"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($TMP_DIR/fake-hashcat)
DEVICE=1
HASHTYPE=1000
HASHLIST=$MISSING_HASHLIST
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$MISSING_WORDLIST
WORDLIST2=$TMP_DIR/missing-wordlist2
EOF
run_case self_test_missing_paths bash -lc "./hash-cracker.sh --self-test --dry-run"
assert_rc_eq 1
assert_contains "HASHLIST missing: $MISSING_HASHLIST"
assert_contains "WORDLIST missing: $MISSING_WORDLIST"
assert_contains "WORDLIST2 missing: $TMP_DIR/missing-wordlist2"
assert_contains "Self-test failed"

cat >"$CONFIG_PATH" <<EOF
HASHCAT=($TMP_DIR/fake-hashcat)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
printf 'hash:password\n' >"$TMP_DIR/hash-cracker.pot"

MISSING_HASHCAT="$TMP_DIR/missing-hashcat"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($MISSING_HASHCAT)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case normal_missing_hashcat bash -lc "./hash-cracker.sh --job 1"
assert_rc_eq 1
assert_contains "Hashcat is not available/executable"
assert_contains "Not all mandatory requirements are met"

NORMAL_MISSING_POTFILE_PARENT="$TMP_DIR/normal-missing-parent"
NORMAL_MISSING_POTFILE="$NORMAL_MISSING_POTFILE_PARENT/potfile"
rm -rf -- "$NORMAL_MISSING_POTFILE_PARENT"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($TMP_DIR/fake-hashcat)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$NORMAL_MISSING_POTFILE
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case normal_missing_potfile bash -lc "./hash-cracker.sh --job 1"
assert_rc_eq 1
assert_contains "Unable to create potfile: $NORMAL_MISSING_POTFILE"
if [ -e "$NORMAL_MISSING_POTFILE_PARENT" ]; then
    fail_with_log "normal execution unexpectedly created the missing potfile parent" "$LAST_LOG"
fi

NORMAL_DIRECTORY_POTFILE="$TMP_DIR/normal-directory-potfile"
mkdir -p "$NORMAL_DIRECTORY_POTFILE"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($TMP_DIR/fake-hashcat)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$NORMAL_DIRECTORY_POTFILE
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case normal_directory_potfile bash -lc "./hash-cracker.sh --job 1"
assert_rc_eq 1
assert_contains "Potfile is not a regular file: $NORMAL_DIRECTORY_POTFILE"

cat >"$CONFIG_PATH" <<EOF
HASHCAT=($TMP_DIR/fake-hashcat)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case normal_unwritable_potfile bash -lc "source '$REPO_ROOT/hash-cracker.sh'; potfile_is_writable() { return 1; }; source '$REPO_ROOT/scripts/parameters.sh' --job 1"
assert_rc_eq 1
assert_contains "Potfile is not writable: $TMP_DIR/hash-cracker.pot"

cat >"$CONFIG_PATH" <<EOF
HASHCAT=($TMP_DIR/fake-hashcat)
DEVICE=1
HASHTYPE=999999
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case unknown_hashtype bash -lc "./hash-cracker.sh --dry-run --job 1"
assert_rc_eq 0
assert_contains "Hashtype: 999999"

cat >"$CONFIG_PATH" <<EOF
HASHCAT=($TMP_DIR/fake-hashcat)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($TMP_DIR/fake-hashcat)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF

echo "[smoke] dry-run menu exits cleanly"
run_case menu_exit bash -lc "printf '0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "0. Exit"
assert_contains "99. Session stats dashboard"
assert_contains "Bye..."

echo "[smoke] menu exits cleanly when stdin closes"
run_case menu_eof bash -lc "timeout 30 ./hash-cracker.sh --dry-run </dev/null"
assert_rc_eq 0
assert_contains "Input closed. Bye..."

echo "[smoke] list-jobs mode prints options and exits"
run_case list_jobs bash -lc "./hash-cracker.sh --dry-run --list-jobs"
assert_rc_eq 0
assert_contains "1. Brute force"
assert_contains "99. Session stats dashboard"

echo "[smoke] list-presets mode prints built-in presets and exits"
run_case list_presets bash -lc "./hash-cracker.sh --dry-run --list-presets"
assert_rc_eq 0
assert_contains "quick - Quick baseline and iteration coverage (jobs: 1,9)"
assert_contains "quick-plus - Quick coverage plus common substring pass (jobs: 1,9,11)"
assert_contains "deep - Baseline, iteration, prefix/suffix, substring, and digit-remover coverage (jobs: 1,9,10,11,19)"
assert_contains "deep-plus - Extended potfile-driven coverage with prefix/suffix and substring passes (jobs: 1,9,10,11,14,19,9)"
assert_not_contains "Mandatory modules:"
assert_not_contains "Preparing session stats"
assert_not_contains "Static parameters:"

run_case environment_job_list bash -lc "JOBLIST=' ' ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "1. Brute force"

run_case environment_preset_list bash -lc "PRESETLIST=' ' ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "quick - Quick baseline and iteration coverage (jobs: 1,9)"

echo "[smoke] jobs run each Hashcat command once"
for job in 1 9 10 11 13 14 16 19; do
    run_case "unique_commands_job_$job" bash -lc "./hash-cracker.sh --dry-run --job $job"
    assert_rc_eq 0
    assert_contains " -m1000 "
    if grep -F -- ' -m1000 ' "$LAST_LOG" | sort | uniq -d | grep -q .; then
        fail_with_log "job $job repeats a Hashcat command" "$LAST_LOG"
    fi
done

echo "[smoke] non-interactive --job mode runs a job and exits"
run_case single_job bash -lc "./hash-cracker.sh --dry-run --job 1"
assert_rc_eq 0
assert_contains "Brute force processing done"
assert_contains "Job 1 (Brute force) completed in"

echo "[smoke] preset quick runs and exits"
run_case preset_quick bash -lc "./hash-cracker.sh --dry-run --preset quick"
assert_rc_eq 0
assert_contains "Running preset 'quick' (jobs: 1,9)"
assert_contains "Preset 'quick': running job 1 (Brute force)"
assert_contains "Preset 'quick': running job 9 (Iterate results)"
assert_contains "Brute force processing done"
assert_contains "Iteration processing done"
assert_contains "Preset 'quick' summary"
assert_contains "| 1      | Brute force"
assert_contains "| 9      | Iterate results"
assert_contains "| ok      | 0"
assert_contains "Preset: quick | planned: 2 | completed: 2 | failed: 0 | duration:"
assert_contains "Preset 'quick' completed."

echo "[smoke] Hashcat arguments preserve paths containing spaces"
BOUNDARY_DIR="$TMP_DIR/path with spaces"
BOUNDARY_HASHLIST="$BOUNDARY_DIR/input hashes"
BOUNDARY_POTFILE="$BOUNDARY_DIR/hash cracker.pot"
BOUNDARY_WORDLIST="$BOUNDARY_DIR/word list one.txt"
BOUNDARY_WORDLIST2="$BOUNDARY_DIR/word list two.txt"
BOUNDARY_ARGS_FILE="$BOUNDARY_DIR/hashcat-args"
BOUNDARY_HASHCAT="$BOUNDARY_DIR/fake hashcat"
mkdir -p "$BOUNDARY_DIR"
printf 'hash:password\n' >"$BOUNDARY_HASHLIST"
: >"$BOUNDARY_POTFILE"
printf 'one\n' >"$BOUNDARY_WORDLIST"
printf 'two\n' >"$BOUNDARY_WORDLIST2"
cat >"$BOUNDARY_HASHCAT" <<EOF
#!/usr/bin/env bash
printf '%s\0' "\$@" >"$BOUNDARY_ARGS_FILE"
EOF
chmod +x "$BOUNDARY_HASHCAT"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=("$BOUNDARY_HASHCAT")
DEVICE=1
HASHTYPE=1000
HASHLIST="$BOUNDARY_HASHLIST"
POTFILE="$BOUNDARY_POTFILE"
WORDLIST="$BOUNDARY_WORDLIST"
WORDLIST2="$BOUNDARY_WORDLIST2"
EOF
run_case boundary_paths bash -lc "printf '8\n0\n' | ./hash-cracker.sh"
assert_rc_eq 0
if ! python3 - "$BOUNDARY_ARGS_FILE" "$BOUNDARY_HASHLIST" "--potfile-path=$BOUNDARY_POTFILE" "$BOUNDARY_WORDLIST" "$BOUNDARY_WORDLIST2" <<'PY'; then
import sys

arguments = open(sys.argv[1], 'rb').read().split(b'\0')[:-1]
arguments = [value.decode() for value in arguments]
for expected in sys.argv[2:]:
    assert expected in arguments, (expected, arguments)
PY
    fail_with_log "Hashcat arguments were split at a path boundary" "$LAST_LOG"
fi
restore_config

echo "[smoke] explicit stats export failures are visible"
STATS_EXPORT_BLOCKER="$TMP_DIR/stats-export-blocker"
printf 'not a directory\n' >"$STATS_EXPORT_BLOCKER"
STATS_EXPORT_DIRECTORY="$STATS_EXPORT_BLOCKER/export.json"
run_case stats_export_write_failure bash -lc "printf '0\n' | ./hash-cracker.sh --dry-run --stats-export '$STATS_EXPORT_DIRECTORY'"
assert_rc_eq 1
assert_contains "Unable to create output directory: $STATS_EXPORT_BLOCKER"

echo "[smoke] campaign planning captures reproducible command steps"
CAMPAIGN_PATH="$TMP_DIR/quick-campaign.json"
run_case campaign_plan bash -lc "umask 022; ./hash-cracker.sh --plan quick --output '$CAMPAIGN_PATH'"
assert_rc_eq 0
assert_contains "Campaign plan ready: $CAMPAIGN_PATH"
if ! python3 - "$CAMPAIGN_PATH" <<'PY'; then
import json
import sys
from pathlib import Path

manifest = json.load(open(sys.argv[1], encoding="utf-8"))
assert manifest["schema_version"] == "2"
assert manifest["status"] == "planned"
assert manifest["campaign"]["jobs"] == [1, 9]
assert manifest["campaign"]["session_prefix"].startswith("hc-")
workspace = Path(manifest["campaign"]["workspace"])
assert workspace.is_dir()
assert (workspace.stat().st_mode & 0o777) == 0o700
assert len(manifest["steps"]) == 2
assert all(step["commands"] for step in manifest["steps"])
assert all(
    command["state"] == "pending"
    and command["attempts"] == 0
    and command["session"] is None
    for step in manifest["steps"]
    for command in step["commands"]
)
assert manifest["inputs"]["potfile"]["mutable"] is True
assert manifest["artifacts"]
artifact_paths = {item["path"] for item in manifest["artifacts"]}
assert str((Path.cwd() / "scripts" / "plaintexts.py").resolve()) in artifact_paths
assert str((Path.cwd() / "scripts" / "plaintexts.awk").resolve()) not in artifact_paths
rule_paths = set()
for step in manifest["steps"]:
    for command in step["commands"]:
        argv = command.get("argv", [])
        for index, argument in enumerate(argv[:-1]):
            if argument == "-r":
                rule_paths.add(str(Path(argv[index + 1]).resolve()))
assert rule_paths
assert rule_paths <= artifact_paths
PY
    fail_with_log "campaign plan manifest was invalid" "$LAST_LOG"
fi

CAMPAIGN_STATS_COLLISION_SNAPSHOT="$TMP_DIR/campaign-stats-collision.snapshot"
cp "$CAMPAIGN_PATH" "$CAMPAIGN_STATS_COLLISION_SNAPSHOT"
run_case campaign_stats_export_collision bash -lc "./hash-cracker.sh --execute '$CAMPAIGN_PATH' --stats-export '$CAMPAIGN_PATH'"
assert_rc_eq 1
assert_contains "Stats export path conflicts with protected input or campaign state: $CAMPAIGN_PATH"
if ! cmp -s "$CAMPAIGN_STATS_COLLISION_SNAPSHOT" "$CAMPAIGN_PATH"; then
    fail_with_log "stats export changed the active campaign manifest" "$LAST_LOG"
fi

CAMPAIGN_LOCK_READY="$CAMPAIGN_PATH.state/smoke-lock-ready"
CAMPAIGN_LOCK_RELEASE="$CAMPAIGN_PATH.state/smoke-lock-release"
python3 scripts/campaign.py lock-hold \
    --manifest "$CAMPAIGN_PATH" \
    --ready "$CAMPAIGN_LOCK_READY" \
    --release "$CAMPAIGN_LOCK_RELEASE" \
    --owner "$$" >/dev/null 2>&1 &
CAMPAIGN_TEST_LOCK_PID=$!
for ((lock_attempt = 0; lock_attempt < 100; lock_attempt++)); do
    [ -f "$CAMPAIGN_LOCK_READY" ] && break
    sleep 0.01
done
if [ ! -f "$CAMPAIGN_LOCK_READY" ] || [ "$(cat "$CAMPAIGN_LOCK_READY")" != 'acquired' ]; then
    fail_with_log "test campaign lock was not acquired" "$LAST_LOG"
fi
CAMPAIGN_LOCK_SNAPSHOT="$TMP_DIR/campaign-lock.snapshot"
cp "$CAMPAIGN_PATH" "$CAMPAIGN_LOCK_SNAPSHOT"
run_case campaign_concurrent_lock bash -lc "./hash-cracker.sh --execute '$CAMPAIGN_PATH'"
assert_rc_eq 1
assert_contains "Campaign is already owned by another process: $CAMPAIGN_PATH"
: >"$CAMPAIGN_LOCK_RELEASE"
wait "$CAMPAIGN_TEST_LOCK_PID"
rm -f -- "$CAMPAIGN_LOCK_READY" "$CAMPAIGN_LOCK_RELEASE"
if ! cmp -s "$CAMPAIGN_LOCK_SNAPSHOT" "$CAMPAIGN_PATH"; then
    fail_with_log "competing campaign execution changed the manifest" "$LAST_LOG"
fi

# A lock helper that never reports is not another owner. Skip the real waiting time.
run_case campaign_lock_timeout bash -lc "source '$REPO_ROOT/hash-cracker.sh'; sleep() { :; }; python3() { if [ \"\$2\" = lock-hold ]; then exec sleep 60; fi; command python3 \"\$@\"; }; campaign_acquire_lock '$CAMPAIGN_PATH'"
assert_rc_eq 1
assert_contains "Timed out while waiting for the campaign ownership lock: $CAMPAIGN_PATH"
assert_not_contains "already owned by another process"

CAMPAIGN_DRYRUN_SNAPSHOT="$TMP_DIR/dryrun-campaign.snapshot"
cp "$CAMPAIGN_PATH" "$CAMPAIGN_DRYRUN_SNAPSHOT"
run_case campaign_dryrun_execute bash -lc "./hash-cracker.sh --dry-run --execute '$CAMPAIGN_PATH'"
assert_rc_eq 1
assert_contains "--dry-run cannot be combined with --execute or --resume"
if ! cmp -s "$CAMPAIGN_DRYRUN_SNAPSHOT" "$CAMPAIGN_PATH"; then
    fail_with_log "dry-run execute validation changed the campaign manifest" "$LAST_LOG"
fi
run_case campaign_dryrun_resume bash -lc "./hash-cracker.sh --dry-run --resume '$CAMPAIGN_PATH'"
assert_rc_eq 1
assert_contains "--dry-run cannot be combined with --execute or --resume"
if ! cmp -s "$CAMPAIGN_DRYRUN_SNAPSHOT" "$CAMPAIGN_PATH"; then
    fail_with_log "dry-run resume validation changed the campaign manifest" "$LAST_LOG"
fi

CAMPAIGN_WORKSPACE_SYMLINK_PATH="$TMP_DIR/symlink-campaign.json"
mkdir -p "$CAMPAIGN_WORKSPACE_SYMLINK_PATH.state"
ln -s "$TMP_DIR/input" "$CAMPAIGN_WORKSPACE_SYMLINK_PATH.state/workspace"
run_case campaign_workspace_symlink bash -lc "source '$REPO_ROOT/hash-cracker.sh'; if init_campaign_workspace '$CAMPAIGN_WORKSPACE_SYMLINK_PATH'; then exit 1; else exit 0; fi"
assert_rc_eq 0
assert_contains "Refusing to use a symlink as a private directory"

CAMPAIGN_ARTIFACT_HASHCAT="$TMP_DIR/campaign-artifact-hashcat"
cat >"$CAMPAIGN_ARTIFACT_HASHCAT" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$CAMPAIGN_ARTIFACT_HASHCAT"
CAMPAIGN_ARTIFACT_CONFIG="$TMP_DIR/campaign-artifact.conf"
cat >"$CAMPAIGN_ARTIFACT_CONFIG" <<EOF
HASHCAT=($CAMPAIGN_ARTIFACT_HASHCAT)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
CAMPAIGN_ARTIFACT_PATH="$TMP_DIR/artifact-campaign.json"
run_case campaign_artifact_plan bash -lc "HASH_CRACKER_CONFIG='$CAMPAIGN_ARTIFACT_CONFIG' ./hash-cracker.sh --plan=1 --output '$CAMPAIGN_ARTIFACT_PATH'"
assert_rc_eq 0
printf '# changed after planning\n' >>"$CAMPAIGN_ARTIFACT_HASHCAT"
run_case campaign_artifact_drift bash -lc "HASH_CRACKER_CONFIG='$CAMPAIGN_ARTIFACT_CONFIG' ./hash-cracker.sh --execute '$CAMPAIGN_ARTIFACT_PATH'"
assert_rc_eq 1
assert_contains "campaign artifact changed:"

CAMPAIGN_TUNING_PATH="$TMP_DIR/fingerprint-tuning-campaign.json"
run_case campaign_fingerprint_tuning_plan bash -lc "HASH_CRACKER_CONFIG='$CAMPAIGN_ARTIFACT_CONFIG' FINGERPRINT_SEGMENT_MAX=08 ./hash-cracker.sh --plan 14 --output '$CAMPAIGN_TUNING_PATH'"
assert_rc_eq 0
run_case campaign_fingerprint_tuning_drift bash -lc "HASH_CRACKER_CONFIG='$CAMPAIGN_ARTIFACT_CONFIG' FINGERPRINT_SEGMENT_MAX=1 ./hash-cracker.sh --execute '$CAMPAIGN_TUNING_PATH'"
assert_rc_eq 1
assert_contains "campaign runtime changed for fingerprint_segment_max"
run_case campaign_fingerprint_tuning_execute bash -lc "HASH_CRACKER_CONFIG='$CAMPAIGN_ARTIFACT_CONFIG' FINGERPRINT_SEGMENT_MAX=008 ./hash-cracker.sh --execute '$CAMPAIGN_TUNING_PATH'"
assert_rc_eq 0
if ! python3 - "$CAMPAIGN_TUNING_PATH" <<'PY'; then
import json
import sys

manifest = json.load(open(sys.argv[1], encoding="utf-8"))
assert manifest["runtime"]["fingerprint_segment_max"] == "8"
assert manifest["status"] == "completed"
PY
    fail_with_log "fingerprint tuning campaign state was invalid" "$LAST_LOG"
fi

CAMPAIGN_JOB_PATH="$TMP_DIR/job-campaign.json"
run_case campaign_plan_equals bash -lc "./hash-cracker.sh --plan=1 --output='$CAMPAIGN_JOB_PATH'"
assert_rc_eq 0
assert_contains "Campaign plan ready: $CAMPAIGN_JOB_PATH"

echo "[smoke] campaign execution records completed steps and supports resume"
run_case campaign_execute_equals bash -lc "SESSION_LOG_DIR='$TMP_DIR/campaign-logs' ./hash-cracker.sh --execute='$CAMPAIGN_PATH'"
assert_rc_eq 0
assert_contains "Campaign has no incomplete steps: $CAMPAIGN_PATH"
if ! python3 - "$CAMPAIGN_PATH" <<'PY'; then
import json
import sys
from pathlib import Path

manifest = json.load(open(sys.argv[1], encoding="utf-8"))
assert manifest["status"] == "completed"
assert all(step["state"] == "completed" for step in manifest["steps"])
assert all(step["executed_commands"] for step in manifest["steps"])
commands = [command for step in manifest["steps"] for command in step["commands"]]
assert all(command["state"] == "completed" for command in commands)
assert all(command["attempts"] == 1 for command in commands)
assert all(command["session"] for command in commands)
assert all(command["executed_preview"] for command in commands)
assert all(command["executed_argv"] for command in commands)
assert len({command["session"] for command in commands}) == len(commands)
assert all(not Path(command["restore_file"]).exists() for command in commands)
PY
    fail_with_log "completed campaign state was invalid" "$LAST_LOG"
fi

run_case campaign_resume_equals bash -lc "SESSION_LOG_DIR='$TMP_DIR/campaign-logs' ./hash-cracker.sh --resume='$CAMPAIGN_PATH'"
assert_rc_eq 0
assert_contains "Campaign has no incomplete steps: $CAMPAIGN_PATH"

CAMPAIGN_EXHAUST_HASHCAT="$TMP_DIR/campaign-exhaust-hashcat"
export CAMPAIGN_EXHAUST_COUNT="$TMP_DIR/campaign-exhaust-count"
rm -f "$CAMPAIGN_EXHAUST_COUNT"
cat >"$CAMPAIGN_EXHAUST_HASHCAT" <<'EOF'
#!/usr/bin/env bash
printf 'exhausted\n' >>"$CAMPAIGN_EXHAUST_COUNT"
exit 1
EOF
chmod +x "$CAMPAIGN_EXHAUST_HASHCAT"
CAMPAIGN_EXHAUST_CONFIG="$TMP_DIR/campaign-exhaust.conf"
cat >"$CAMPAIGN_EXHAUST_CONFIG" <<EOF
HASHCAT=($CAMPAIGN_EXHAUST_HASHCAT)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
CAMPAIGN_EXHAUST_PATH="$TMP_DIR/exhausted-campaign.json"
run_case campaign_exhaust_plan bash -lc "HASH_CRACKER_CONFIG='$CAMPAIGN_EXHAUST_CONFIG' ./hash-cracker.sh --plan 9 --output '$CAMPAIGN_EXHAUST_PATH'"
assert_rc_eq 0
run_case campaign_exhaust_execute bash -lc "HASH_CRACKER_CONFIG='$CAMPAIGN_EXHAUST_CONFIG' ./hash-cracker.sh --execute '$CAMPAIGN_EXHAUST_PATH'"
assert_rc_eq 0
assert_contains "Hashcat attack exhausted its candidates."
if ! python3 - "$CAMPAIGN_EXHAUST_PATH" "$CAMPAIGN_EXHAUST_COUNT" <<'PY'; then
import json
import sys

manifest = json.load(open(sys.argv[1], encoding="utf-8"))
commands = manifest["steps"][0]["commands"]
assert manifest["status"] == "completed"
assert manifest["steps"][0]["state"] == "completed"
assert commands
assert all(command["state"] == "completed" for command in commands)
assert all(command["exit_code"] == 1 for command in commands)
assert len(open(sys.argv[2], encoding="utf-8").read().splitlines()) == len(commands)
PY
    fail_with_log "Hashcat exhaustion was not recorded as successful campaign work" "$LAST_LOG"
fi
campaign_exhaust_calls=$(wc -l <"$CAMPAIGN_EXHAUST_COUNT" | tr -d '[:space:]')
run_case campaign_exhaust_resume bash -lc "HASH_CRACKER_CONFIG='$CAMPAIGN_EXHAUST_CONFIG' ./hash-cracker.sh --resume '$CAMPAIGN_EXHAUST_PATH'"
assert_rc_eq 0
campaign_exhaust_calls_after=$(wc -l <"$CAMPAIGN_EXHAUST_COUNT" | tr -d '[:space:]')
if [ "$campaign_exhaust_calls_after" -ne "$campaign_exhaust_calls" ]; then
    fail_with_log "completed exhausted campaign was rerun on resume" "$LAST_LOG"
fi
run_case preset_exhaustion bash -lc "HASH_CRACKER_CONFIG='$CAMPAIGN_EXHAUST_CONFIG' ./hash-cracker.sh --preset quick"
assert_rc_eq 0
assert_contains "Preset 'quick': running job 9 (Iterate results)"
assert_contains "Preset 'quick' completed."

CAMPAIGN_FAIL_HASHCAT="$TMP_DIR/campaign-failing-hashcat"
CAMPAIGN_FAIL_COUNT="$TMP_DIR/campaign-failing-count"
rm -f "$CAMPAIGN_FAIL_COUNT"
cat >"$CAMPAIGN_FAIL_HASHCAT" <<EOF
#!/usr/bin/env bash
count=0
if [ -f "$CAMPAIGN_FAIL_COUNT" ]; then
    count=\$(cat "$CAMPAIGN_FAIL_COUNT")
fi
count=\$((count + 1))
printf '%s\n' "\$count" >"$CAMPAIGN_FAIL_COUNT"
if [ "\$count" -eq 2 ]; then
    exit 7
fi
exit 0
EOF
chmod +x "$CAMPAIGN_FAIL_HASHCAT"
CAMPAIGN_FAIL_CONFIG="$TMP_DIR/campaign-failing.conf"
cat >"$CAMPAIGN_FAIL_CONFIG" <<EOF
HASHCAT=($CAMPAIGN_FAIL_HASHCAT)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
CAMPAIGN_FAIL_PATH="$TMP_DIR/failing-campaign.json"
run_case campaign_failure_plan bash -lc "HASH_CRACKER_CONFIG='$CAMPAIGN_FAIL_CONFIG' ./hash-cracker.sh --plan=quick --output '$CAMPAIGN_FAIL_PATH'"
assert_rc_eq 0
run_case campaign_execute_failure bash -lc "HASH_CRACKER_CONFIG='$CAMPAIGN_FAIL_CONFIG' SESSION_LOG_DIR='$TMP_DIR/failing-campaign-logs' ./hash-cracker.sh --execute '$CAMPAIGN_FAIL_PATH'"
assert_rc_eq 7
assert_contains "Campaign '$CAMPAIGN_FAIL_PATH' stopped at step-001-job-1 with rc=7."
if ! python3 - "$CAMPAIGN_FAIL_PATH" <<'PY'; then
import json
import sys

manifest = json.load(open(sys.argv[1], encoding="utf-8"))
assert manifest["status"] == "failed"
assert manifest["steps"][0]["state"] == "failed"
assert manifest["steps"][0]["exit_code"] == 7
commands = manifest["steps"][0]["commands"]
assert commands[0]["state"] == "completed"
assert commands[0]["attempts"] == 1
assert commands[1]["state"] == "failed"
assert commands[1]["attempts"] == 1
assert all(command["state"] == "completed" for command in commands[2:])
PY
    fail_with_log "failed campaign state was invalid" "$LAST_LOG"
fi

run_case campaign_resume_failure bash -lc "HASH_CRACKER_CONFIG='$CAMPAIGN_FAIL_CONFIG' SESSION_LOG_DIR='$TMP_DIR/failing-campaign-logs' ./hash-cracker.sh --resume '$CAMPAIGN_FAIL_PATH'"
assert_rc_eq 0
assert_contains "Campaign has no incomplete steps: $CAMPAIGN_FAIL_PATH"
if ! python3 - "$CAMPAIGN_FAIL_PATH" <<'PY'; then
import json
import sys

manifest = json.load(open(sys.argv[1], encoding="utf-8"))
assert manifest["status"] == "completed"
assert manifest["steps"][0]["state"] == "completed"
assert manifest["steps"][0]["attempts"] == 2
commands = manifest["steps"][0]["commands"]
assert all(command["state"] == "completed" for command in commands)
assert commands[0]["attempts"] == 1
assert commands[1]["attempts"] == 2
PY
    fail_with_log "resumed campaign state was invalid" "$LAST_LOG"
fi

printf 'changed\n' >"$TMP_DIR/wordlist2.txt"
run_case campaign_stale_input bash -lc "SESSION_LOG_DIR='$TMP_DIR/campaign-logs' ./hash-cracker.sh --resume '$CAMPAIGN_PATH'"
assert_rc_eq 1
assert_contains "campaign input changed for wordlist2"
printf 'test\n' >"$TMP_DIR/wordlist2.txt"

run_case campaign_runtime_drift bash -lc "SESSION_LOG_DIR='$TMP_DIR/campaign-logs' ./hash-cracker.sh --resume '$CAMPAIGN_PATH' --no-limit"
assert_rc_eq 1
assert_contains "campaign runtime changed for kernel"

CAMPAIGN_NEXT_FAILURE_BIN="$TMP_DIR/campaign-next-failure-bin"
mkdir -p "$CAMPAIGN_NEXT_FAILURE_BIN"
cat >"$CAMPAIGN_NEXT_FAILURE_BIN/python3" <<'EOF'
#!/usr/bin/env bash
if [ "${2:-}" = 'lock-hold' ] || [ "${2:-}" = 'state-path' ]; then
    exec "$REAL_PYTHON3" "$@"
fi
case "${2:-}" in
    validate) exit 0 ;;
    next) exit 1 ;;
    *) exit 0 ;;
esac
EOF
chmod +x "$CAMPAIGN_NEXT_FAILURE_BIN/python3"
: >"$TMP_DIR/campaign-next-failure.json"
run_case campaign_next_failure bash -lc "PATH='$CAMPAIGN_NEXT_FAILURE_BIN:$PATH' ./hash-cracker.sh --execute '$TMP_DIR/campaign-next-failure.json'"
assert_rc_eq 1
assert_contains "Unable to read the next campaign step."

CAMPAIGN_MARK_RUNNING_FAILURE_BIN="$TMP_DIR/campaign-mark-running-failure-bin"
mkdir -p "$CAMPAIGN_MARK_RUNNING_FAILURE_BIN"
cat >"$CAMPAIGN_MARK_RUNNING_FAILURE_BIN/python3" <<'EOF'
#!/usr/bin/env bash
if [ "${2:-}" = 'lock-hold' ] || [ "${2:-}" = 'state-path' ]; then
    exec "$REAL_PYTHON3" "$@"
fi
case "${2:-}" in
    validate) exit 0 ;;
    next) printf '0|step-001-job-1|1|Brute force\n' ;;
    mark-running) exit 1 ;;
    *) exit 0 ;;
esac
EOF
chmod +x "$CAMPAIGN_MARK_RUNNING_FAILURE_BIN/python3"
: >"$TMP_DIR/campaign-mark-running-failure.json"
run_case campaign_mark_running_failure bash -lc "PATH='$CAMPAIGN_MARK_RUNNING_FAILURE_BIN:$PATH' ./hash-cracker.sh --execute '$TMP_DIR/campaign-mark-running-failure.json'"
assert_rc_eq 1

CAMPAIGN_DEPENDENCY_FAILURE_BIN="$TMP_DIR/campaign-dependency-failure-bin"
mkdir -p "$CAMPAIGN_DEPENDENCY_FAILURE_BIN"
cat >"$CAMPAIGN_DEPENDENCY_FAILURE_BIN/python3" <<'EOF'
#!/usr/bin/env bash
if [ "${2:-}" = 'lock-hold' ] || [ "${2:-}" = 'state-path' ]; then
    exec "$REAL_PYTHON3" "$@"
fi
if [ "${1:-}" = '-c' ]; then
    exit 1
fi
case "${2:-}" in
    validate) exit 0 ;;
    next) printf '0|step-001-job-12|12|PACK rule\n' ;;
    *) exit 0 ;;
esac
EOF
chmod +x "$CAMPAIGN_DEPENDENCY_FAILURE_BIN/python3"
: >"$TMP_DIR/campaign-dependency-failure.json"
run_case campaign_dependency_failure bash -lc "PATH='$CAMPAIGN_DEPENDENCY_FAILURE_BIN:$PATH' ./hash-cracker.sh --execute '$TMP_DIR/campaign-dependency-failure.json'"
assert_rc_eq 1
assert_contains "Campaign '$TMP_DIR/campaign-dependency-failure.json' stopped at step-001-job-12 with rc=1."

CAMPAIGN_UPDATE_FAILURE_BIN="$TMP_DIR/campaign-update-failure-bin"
mkdir -p "$CAMPAIGN_UPDATE_FAILURE_BIN"
cat >"$CAMPAIGN_UPDATE_FAILURE_BIN/python3" <<'EOF'
#!/usr/bin/env bash
if [ "${2:-}" = 'lock-hold' ] || [ "${2:-}" = 'state-path' ]; then
    exec "$REAL_PYTHON3" "$@"
fi
case "${2:-}" in
    validate) exit 0 ;;
    next) printf '0|step-001-job-1|1|Brute force\n' ;;
    update) exit 1 ;;
    *) exit 0 ;;
esac
EOF
chmod +x "$CAMPAIGN_UPDATE_FAILURE_BIN/python3"
: >"$TMP_DIR/campaign-update-failure.json"
run_case campaign_update_failure bash -lc "PATH='$CAMPAIGN_UPDATE_FAILURE_BIN:$PATH' ./hash-cracker.sh --execute '$TMP_DIR/campaign-update-failure.json'"
assert_rc_eq 1

CAMPAIGN_INTERRUPT_HASHCAT="$TMP_DIR/campaign-interrupt-hashcat"
export CAMPAIGN_INTERRUPT_ARGS_FILE="$TMP_DIR/campaign-interrupt-args"
export CAMPAIGN_INTERRUPT_INPUTS_FILE="$TMP_DIR/campaign-interrupt-inputs"
export CAMPAIGN_INTERRUPT_RELEASE_FILE="$TMP_DIR/campaign-interrupt-release"
export CAMPAIGN_INTERRUPT_POTFILE="$TMP_DIR/hash-cracker.pot"
export CAMPAIGN_INTERRUPT_AT=2
export CAMPAIGN_INTERRUPT_PATH="$TMP_DIR/interrupted-campaign.json"
export CAMPAIGN_INTERRUPT_WORKSPACE="$CAMPAIGN_INTERRUPT_PATH.state/workspace"
rm -f "$CAMPAIGN_INTERRUPT_ARGS_FILE" "$CAMPAIGN_INTERRUPT_INPUTS_FILE" "$CAMPAIGN_INTERRUPT_RELEASE_FILE"
cat >"$CAMPAIGN_INTERRUPT_HASHCAT" <<'EOF'
#!/usr/bin/env bash
if [ "$*" = --help ]; then
    exit 0
fi
printf '%s\n' "$*" >>"$CAMPAIGN_INTERRUPT_ARGS_FILE"
call_index=$(wc -l <"$CAMPAIGN_INTERRUPT_ARGS_FILE" | tr -d '[:space:]')
candidate_paths=()
candidate_arguments=("$@")
if [[ " $* " == *" --restore "* ]]; then
    candidate_arguments=()
    while IFS= read -r -d '' argument; do
        candidate_arguments+=("$argument")
    done < <("$REAL_PYTHON3" - "$CAMPAIGN_INTERRUPT_PATH" "$@" <<'PYRESTORE'
import json
import sys
session = next(value.split("=", 1)[1] for value in sys.argv[2:] if value.startswith("--session="))
manifest = json.load(open(sys.argv[1], encoding="utf-8"))
command = next(command for step in manifest["steps"] for command in step["commands"] if command["session"] == session)
for value in command["executed_argv"][1:]:
    sys.stdout.buffer.write(value.encode() + b"\0")
PYRESTORE
    )
fi
for argument in "${candidate_arguments[@]}"; do
    case "$argument" in
        "$CAMPAIGN_INTERRUPT_WORKSPACE"/*)
            candidate_seen=0
            for candidate_path in "${candidate_paths[@]}"; do
                if [ "$candidate_path" = "$argument" ]; then
                    candidate_seen=1
                    break
                fi
            done
            if [ "$candidate_seen" -eq 0 ]; then
                candidate_paths+=("$argument")
                if [ -f "$argument" ]; then
                    candidate_state='present'
                    candidate_digest=$(cksum "$argument" | awk '{print $1 ":" $2}')
                else
                    candidate_state='missing'
                    candidate_digest=''
                fi
                printf '%s|%s|%s|%s\n' \
                    "$call_index" "$argument" "$candidate_state" "$candidate_digest" \
                    >>"$CAMPAIGN_INTERRUPT_INPUTS_FILE"
            fi
            ;;
    esac
    case "$argument" in
        --restore-file-path=*)
            : >"${argument#*=}"
            ;;
    esac
done
if [ -f "$CAMPAIGN_INTERRUPT_RELEASE_FILE" ]; then
    exit 0
fi
if [ "$call_index" -eq "$CAMPAIGN_INTERRUPT_AT" ]; then
    printf 'newhash:newpassword\n' >>"$CAMPAIGN_INTERRUPT_POTFILE"
    kill -INT "$PPID"
    sleep 0.1
fi
exit 0
EOF
chmod +x "$CAMPAIGN_INTERRUPT_HASHCAT"
CAMPAIGN_INTERRUPT_CONFIG="$TMP_DIR/campaign-interrupt.conf"
cat >"$CAMPAIGN_INTERRUPT_CONFIG" <<EOF
HASHCAT=($CAMPAIGN_INTERRUPT_HASHCAT)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case campaign_interrupt_plan bash -lc "HASH_CRACKER_CONFIG='$CAMPAIGN_INTERRUPT_CONFIG' ./hash-cracker.sh --plan 9 --output '$CAMPAIGN_INTERRUPT_PATH'"
assert_rc_eq 0
printf 'hash:password\n' >"$TMP_DIR/hash-cracker.pot"
run_case campaign_interrupt_execute bash -lc "HASH_CRACKER_CONFIG='$CAMPAIGN_INTERRUPT_CONFIG' SESSION_LOG_DIR='$TMP_DIR/interrupted-campaign-logs' ./hash-cracker.sh --execute '$CAMPAIGN_INTERRUPT_PATH'"
assert_rc_eq 130
assert_contains "Campaign '$CAMPAIGN_INTERRUPT_PATH' stopped at step-001-job-9 with rc=130."
if ! python3 - "$CAMPAIGN_INTERRUPT_PATH" <<'PY'; then
import json
import sys
from pathlib import Path

manifest = json.load(open(sys.argv[1], encoding="utf-8"))
assert manifest["status"] == "paused"
assert manifest["steps"][0]["state"] == "interrupted"
workspace = Path(manifest["campaign"]["workspace"])
assert (workspace.stat().st_mode & 0o777) == 0o700
commands = manifest["steps"][0]["commands"]
assert commands[0]["state"] == "completed"
assert commands[0]["attempts"] == 1
command = commands[1]
assert command["state"] == "running"
assert command["attempts"] == 1
assert command["session"]
assert Path(command["restore_file"]).is_file()
assert len(command["preserved_inputs"]) == 1
assert Path(command["preserved_inputs"][0]).is_file()
assert workspace in Path(command["preserved_inputs"][0]).parents
assert all((path.stat().st_mode & 0o777) == 0o600 for path in workspace.iterdir() if path.is_file())
PY
    fail_with_log "interrupted campaign state was invalid" "$LAST_LOG"
fi

CAMPAIGN_INTERRUPT_PRESERVED_PATH=$(
    python3 - "$CAMPAIGN_INTERRUPT_PATH" <<'PY'
import json
import sys

manifest = json.load(open(sys.argv[1], encoding="utf-8"))
print(manifest["steps"][0]["commands"][1]["preserved_inputs"][0])
PY
)
CAMPAIGN_INTERRUPT_PRESERVED_SNAPSHOT="$TMP_DIR/interrupted-candidate.snapshot"
cp "$CAMPAIGN_INTERRUPT_PRESERVED_PATH" "$CAMPAIGN_INTERRUPT_PRESERVED_SNAPSHOT"
if ! printf 'password\n' | cmp -s - "$CAMPAIGN_INTERRUPT_PRESERVED_PATH"; then
    fail_with_log "interrupted candidate did not contain the pre-interruption potfile state" "$LAST_LOG"
fi
rm -f -- "$CAMPAIGN_INTERRUPT_PRESERVED_PATH"
campaign_interrupt_calls=$(wc -l <"$CAMPAIGN_INTERRUPT_ARGS_FILE" | tr -d '[:space:]')
run_case campaign_interrupt_missing_input_resume bash -lc "HASH_CRACKER_CONFIG='$CAMPAIGN_INTERRUPT_CONFIG' SESSION_LOG_DIR='$TMP_DIR/interrupted-campaign-logs' ./hash-cracker.sh --resume '$CAMPAIGN_INTERRUPT_PATH'"
assert_rc_eq 1
assert_contains "Interrupted campaign input is missing and cannot be restored: $CAMPAIGN_INTERRUPT_PRESERVED_PATH"
campaign_interrupt_calls_after=$(wc -l <"$CAMPAIGN_INTERRUPT_ARGS_FILE" | tr -d '[:space:]')
if [ "$campaign_interrupt_calls_after" -ne "$campaign_interrupt_calls" ]; then
    fail_with_log "missing preserved campaign input was regenerated and executed" "$LAST_LOG"
fi
cp "$CAMPAIGN_INTERRUPT_PRESERVED_SNAPSHOT" "$CAMPAIGN_INTERRUPT_PRESERVED_PATH"
: >"$CAMPAIGN_INTERRUPT_RELEASE_FILE"
run_case campaign_interrupt_resume bash -lc "HASH_CRACKER_CONFIG='$CAMPAIGN_INTERRUPT_CONFIG' SESSION_LOG_DIR='$TMP_DIR/interrupted-campaign-logs' ./hash-cracker.sh --resume '$CAMPAIGN_INTERRUPT_PATH'"
assert_rc_eq 0
if ! python3 - "$CAMPAIGN_INTERRUPT_PATH" <<'PY'; then
import json
import os
import shlex
import sys
from pathlib import Path

manifest = json.load(open(sys.argv[1], encoding="utf-8"))
workspace = Path(manifest["campaign"]["workspace"])
assert manifest["status"] == "completed"
assert manifest["steps"][0]["state"] == "completed"
assert manifest["steps"][0]["attempts"] == 3
commands = manifest["steps"][0]["commands"]
assert all(command["state"] == "completed" for command in commands)
assert commands[0]["attempts"] == 1
assert commands[1]["attempts"] == 1
assert not Path(commands[1]["restore_file"]).exists()
assert all(command["preserved_inputs"] == [] for command in commands)
logged = [
    shlex.split(line)
    for line in Path(os.environ["CAMPAIGN_INTERRUPT_ARGS_FILE"]).read_text().splitlines()
]
input_records = [
    line.split("|", 3)
    for line in Path(os.environ["CAMPAIGN_INTERRUPT_INPUTS_FILE"]).read_text().splitlines()
]
assert len(logged) == len(commands) + 1
assert len(input_records) == len(logged)
assert [int(record[0]) for record in input_records] == list(range(1, len(logged) + 1))
assert all(record[2] == "present" for record in input_records)
assert len({record[1] for record in input_records}) == 1
assert all(record[3] == input_records[0][3] for record in input_records)
preserved_paths = {Path(record[1]) for record in input_records}
assert all(workspace in path.parents for path in preserved_paths)
assert all(not path.exists() for path in preserved_paths)
assert "--restore" not in logged[0]
assert "--restore" not in logged[1]
assert "--restore" in logged[2]
assert sum(f"--session={commands[0]['session']}" in call for call in logged) == 1
assert sum(f"--session={commands[1]['session']}" in call for call in logged) == 2
assert f"--session={commands[1]['session']}" in logged[1]
assert f"--session={commands[1]['session']}" in logged[2]
assert logged[2] == [
    f"--session={commands[1]['session']}",
    f"--restore-file-path={commands[1]['restore_file']}",
    "--restore",
]
assert commands[1]["executed_argv"][1:] == logged[1]
assert commands[1]["restore_argv"][1:] == logged[2]
PY
    fail_with_log "resumed interrupted campaign state was invalid" "$LAST_LOG"
fi

echo "[smoke] interrupted prefix/suffix, PACK, and fingerprint inputs are reused"
CAMPAIGN_INTERRUPT_COMMON_SUBSTR="$TMP_DIR/campaign-interrupt-common-substr"
cat >"$CAMPAIGN_INTERRUPT_COMMON_SUBSTR" <<'EOF'
#!/usr/bin/env bash
mode='candidate'
input=''
while [ "$#" -gt 0 ]; do
    case "$1" in
        -p) mode='prefix' ;;
        -s) mode='suffix' ;;
        -f)
            input="$2"
            shift
            ;;
    esac
    shift
done
while IFS= read -r candidate; do
    printf '%s:%s\n' "$mode" "$candidate"
done <"$input"
EOF
chmod +x "$CAMPAIGN_INTERRUPT_COMMON_SUBSTR"

CAMPAIGN_PACK_PYTHON_BIN="$TMP_DIR/campaign-pack-python-bin"
mkdir -p "$CAMPAIGN_PACK_PYTHON_BIN"
cat >"$CAMPAIGN_PACK_PYTHON_BIN/python3" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = '-c' ]; then
    exit 0
fi
case "${1:-}" in
    scripts/campaign.py)
        exec "$REAL_PYTHON3" "$@"
        ;;
    *rulegen.py)
        printf 'generated-from:' >analysis-sorted.rule
        tr '\n' ',' <"$2" >>analysis-sorted.rule
        printf '\n' >>analysis-sorted.rule
        ;;
    *)
        exec "$REAL_PYTHON3" "$@"
        ;;
esac
EOF
chmod +x "$CAMPAIGN_PACK_PYTHON_BIN/python3"

run_preserved_processor_case() {
    local case_name="$1"
    local job_id="$2"
    local inputs_per_call="$3"
    local campaign_path="$TMP_DIR/$case_name-campaign.json"
    local config_path="$TMP_DIR/$case_name.conf"
    local extra_env=""
    local env_prefix

    CAMPAIGN_INTERRUPT_PATH="$campaign_path"
    CAMPAIGN_INTERRUPT_WORKSPACE="$campaign_path.state/workspace"
    CAMPAIGN_INTERRUPT_ARGS_FILE="$TMP_DIR/$case_name-args"
    CAMPAIGN_INTERRUPT_INPUTS_FILE="$TMP_DIR/$case_name-inputs"
    CAMPAIGN_INTERRUPT_RELEASE_FILE="$TMP_DIR/$case_name-release"
    CAMPAIGN_INTERRUPT_AT=1
    export CAMPAIGN_INTERRUPT_PATH CAMPAIGN_INTERRUPT_WORKSPACE
    export CAMPAIGN_INTERRUPT_ARGS_FILE CAMPAIGN_INTERRUPT_INPUTS_FILE
    export CAMPAIGN_INTERRUPT_RELEASE_FILE CAMPAIGN_INTERRUPT_AT
    rm -f -- "$CAMPAIGN_INTERRUPT_ARGS_FILE" "$CAMPAIGN_INTERRUPT_INPUTS_FILE" "$CAMPAIGN_INTERRUPT_RELEASE_FILE"

    cat >"$config_path" <<EOF
HASHCAT=($CAMPAIGN_INTERRUPT_HASHCAT)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF

    case "$job_id" in
        10) extra_env="COMMON_SUBSTR_BIN='$CAMPAIGN_INTERRUPT_COMMON_SUBSTR'" ;;
        12) extra_env="PATH='$CAMPAIGN_PACK_PYTHON_BIN:$PATH'" ;;
        14) extra_env='FINGERPRINT_SEGMENT_MAX=8' ;;
    esac
    env_prefix="HASH_CRACKER_CONFIG='$config_path' $extra_env"
    run_case "${case_name}_plan" bash -lc "$env_prefix ./hash-cracker.sh --plan '$job_id' --output '$campaign_path'"
    assert_rc_eq 0
    printf 'hash:password\n' >"$TMP_DIR/hash-cracker.pot"
    CAMPAIGN_INTERRUPT_POTFILE="$TMP_DIR/hash-cracker.pot"
    export CAMPAIGN_INTERRUPT_POTFILE
    run_case "${case_name}_execute" bash -lc "$env_prefix ./hash-cracker.sh --execute '$campaign_path'"
    assert_rc_eq 130
    assert_contains "Campaign '$campaign_path' stopped at step-001-job-$job_id with rc=130."
    : >"$CAMPAIGN_INTERRUPT_RELEASE_FILE"
    run_case "${case_name}_resume" bash -lc "$env_prefix ./hash-cracker.sh --resume '$campaign_path'"
    assert_rc_eq 0
    if ! python3 - "$campaign_path" "$CAMPAIGN_INTERRUPT_ARGS_FILE" "$CAMPAIGN_INTERRUPT_INPUTS_FILE" "$inputs_per_call" <<'PY'; then
import json
import shlex
import sys
from collections import defaultdict
from pathlib import Path

manifest = json.load(open(sys.argv[1], encoding="utf-8"))
commands = manifest["steps"][0]["commands"]
workspace = Path(manifest["campaign"]["workspace"])
logged = [
    shlex.split(line)
    for line in Path(sys.argv[2]).read_text(encoding="utf-8").splitlines()
]
records = [
    line.split("|", 3)
    for line in Path(sys.argv[3]).read_text(encoding="utf-8").splitlines()
]
expected_inputs_per_call = int(sys.argv[4])
assert manifest["status"] == "completed"
assert manifest["steps"][0]["state"] == "completed"
assert all(command["state"] == "completed" for command in commands)
assert all(command["preserved_inputs"] == [] for command in commands)
assert len(logged) == len(commands) + 1
assert sum("--restore" in call for call in logged) == 1
assert all(record[2] == "present" for record in records)
by_path = defaultdict(set)
by_call = defaultdict(set)
for call_index, path, state, digest in records:
    by_path[path].add(digest)
    by_call[int(call_index)].add(path)
assert by_path and all(len(digests) == 1 for digests in by_path.values())
assert set(by_call) == set(range(1, len(logged) + 1))
assert all(len(paths) == expected_inputs_per_call for paths in by_call.values())
assert all(not Path(path).exists() for path in by_path)
assert not list(workspace.iterdir())
PY
        fail_with_log "$case_name did not reuse and clean up preserved inputs correctly" "$LAST_LOG"
    fi
    printf 'hash:password1\n' >"$TMP_DIR/hash-cracker.pot"
}

run_preserved_processor_case campaign_interrupt_prefixsuffix 10 2
run_preserved_processor_case campaign_interrupt_packrule 12 1
run_preserved_processor_case campaign_interrupt_fingerprint 14 1
printf 'hash:password1\n' >"$TMP_DIR/hash-cracker.pot"

echo "[smoke] preset deep-plus dry-run reaches extended jobs"
FAKE_COMMON_SUBSTR="$TMP_DIR/fake-common-substr.sh"
cat >"$FAKE_COMMON_SUBSTR" <<EOF
#!/usr/bin/env bash
cat >/dev/null
printf 'preview\n'
EOF
chmod +x "$FAKE_COMMON_SUBSTR"

echo "[smoke] preset quick-plus dry-run reaches common substring job"
run_case preset_quick_plus bash -lc "COMMON_SUBSTR_BIN=\"$FAKE_COMMON_SUBSTR\" ./hash-cracker.sh --dry-run --preset quick-plus"
assert_rc_eq 0
assert_contains "Running preset 'quick-plus' (jobs: 1,9,11)"
assert_contains "Preset 'quick-plus': running job 11 (Common substring (advise: first run steps above))"
assert_contains "Preset 'quick-plus' completed."

run_case preset_deep_plus bash -lc "COMMON_SUBSTR_BIN=\"$FAKE_COMMON_SUBSTR\" ./hash-cracker.sh --dry-run --preset deep-plus"
assert_rc_eq 0
assert_contains "Running preset 'deep-plus' (jobs: 1,9,10,11,14,19,9)"
assert_contains "Preset 'deep-plus': running job 10 (Prefix suffix (advise: first run steps above))"
assert_contains "Preset 'deep-plus': running job 11 (Common substring (advise: first run steps above))"
assert_contains "Preset 'deep-plus' completed."

echo "[smoke] invalid preset selection fails clearly"
run_case preset_invalid bash -lc "./hash-cracker.sh --dry-run --preset nope"
assert_rc_eq 1
assert_contains "Invalid preset: nope"
assert_contains "Use --list-presets to see available presets."

echo "[smoke] preset mode exports stats"
PRESET_STATS_EXPORT_PATH="$TMP_DIR/preset-stats-export.json"
run_case preset_stats_export bash -lc "./hash-cracker.sh --dry-run --preset quick --stats-export \"$PRESET_STATS_EXPORT_PATH\""
assert_rc_eq 0
assert_contains "Preset 'quick' completed."
if [ ! -s "$PRESET_STATS_EXPORT_PATH" ]; then
    fail_with_log "preset stats export file was not created" "$LAST_LOG"
fi

echo "[smoke] helper preprocessing failures propagate"
run_case common_substring_helper_failure bash -lc "COMMON_SUBSTR_FAIL=1 ./hash-cracker.sh --job 11"
assert_rc_eq 1
assert_contains "Common-substring helper preprocessing failed."
assert_not_contains "Substring processing done"
if ! grep -Fq '"release": "v6.19.0 \"Full Count\""' "$PRESET_STATS_EXPORT_PATH"; then
    fail_with_log "preset stats export missing v6.19.0 release marker" "$PRESET_STATS_EXPORT_PATH"
fi

echo "[smoke] invalid --job selection fails clearly"
run_case single_job_invalid bash -lc "./hash-cracker.sh --dry-run --job 999"
assert_rc_eq 1
assert_contains "Invalid job selection for --job: 999"

echo "[smoke] preset and job modes are mutually exclusive"
run_case preset_job_conflict bash -lc "./hash-cracker.sh --dry-run --preset quick --job 1"
assert_rc_eq 1
assert_contains "Use either --preset or --job, not both."

echo "[smoke] prompting --job in non-interactive mode fails clearly"
run_case single_job_prompting bash -lc "./hash-cracker.sh --dry-run --job 8"
assert_rc_eq 1
assert_contains "requires interactive input and cannot run in non-interactive --job mode"

for PROMPTING_JOB in 2 3 4 5 6 7 8 15 17 18 20 21 22 23; do
    run_case "single_job_prompting_${PROMPTING_JOB}" bash -lc "./hash-cracker.sh --dry-run --job '$PROMPTING_JOB'"
    assert_rc_eq 1
    assert_contains "Job $PROMPTING_JOB requires interactive input and cannot run in non-interactive --job mode"
done

echo "[smoke] direct job 8 dispatch uses both configured wordlists"
run_case single_job_combinator_tty script -qefc "./hash-cracker.sh --dry-run --job 8" /dev/null
assert_rc_eq 0
assert_contains "Wordlist 1: $TMP_DIR/wordlist.txt"
assert_contains "Wordlist 2: $TMP_DIR/wordlist2.txt"
assert_contains "Combinator processing done"

echo "[smoke] Token Mask dispatch, arguments, and compatibility"
TOKEN_HASHCAT="$TMP_DIR/fake token hashcat"
TOKEN_FILE="$TMP_DIR/"'-set [$] ó.txt '
TOKEN_FILE_8="$TMP_DIR/second token set"
TOKEN_FILE_RELATIVE="$(python3 -c 'import os, sys; print(os.path.relpath(sys.argv[1]))' "$TOKEN_FILE")"
export TOKEN_CALLS="$TMP_DIR/token-calls"
export TOKEN_ARGV="$TMP_DIR/token-argv"
printf 'é\n👩‍💻\n' >"$TOKEN_FILE"
printf 'ß\n' >"$TOKEN_FILE_8"
printf 'HASHCAT=(%q)\n' "$TOKEN_HASHCAT" >>"$CONFIG_PATH"

cat >"$TOKEN_HASHCAT" <<'EOF'
#!/usr/bin/env bash
if [ "$#" -eq 1 ] && [ "$1" = --help ]; then
    printf 'help\n' >>"$TOKEN_CALLS"
    if [ "$TOKEN_HELP_KIND" = malformed ]; then
        exit 0
    fi
    printf '%s\n' '- [ Attack Modes ] -' '  0 | Straight'
    if [ "$TOKEN_HELP_KIND" = old ]; then
        printf '%s\n' '  3 | Brute-force' '- [ Built-in Charsets ] -'
    fi
    printf ' 13 | Token Mask, each position draws a whole token from its charset\n'
    exit "${TOKEN_HELP_RC:-0}"
fi
printf 'attack\n' >>"$TOKEN_CALLS"
printf '%s\0' "$@" >"$TOKEN_ARGV"
exit "${TOKEN_ATTACK_RC:-0}"
EOF
chmod +x "$TOKEN_HASHCAT"

token_mask_tty() {
    printf '%s' "$1" | timeout 15 script -qefc "$2" /dev/null
}

: >"$TOKEN_CALLS"
TOKEN_MASK=' λ??2???8?1?1 '
printf -v TOKEN_INPUT '%s\n' "$TOKEN_MASK" "$TOKEN_FILE_RELATIVE" "$TOKEN_FILE_8" 'yes' 'y'
run_case token_mask_tty token_mask_tty "$TOKEN_INPUT" './hash-cracker.sh --job 23'
assert_rc_eq 0
assert_contains "Choose y or n for increment."
assert_contains "Job 23 (Token Mask) completed in"
if [ "$(cat "$TOKEN_CALLS")" != $'help\nattack' ] \
    || ! python3 - "$TOKEN_ARGV" "$PWD/$TOKEN_FILE_RELATIVE" "$TOKEN_FILE_8" "$TOKEN_MASK" "$TMP_DIR" <<'PY'; then
import os
from pathlib import Path
import sys

argv_file, slot1, slot8, mask, tmp = sys.argv[1:]
args = Path(argv_file).read_bytes().split(b'\0')[:-1]
expected = [
    '--bitmap-max=24', '--hwmon-disable', '-d', '1',
    f'--potfile-path={tmp}/hash-cracker.pot', '-m1000', f'{tmp}/input',
    '-a', '13', '-1', slot1, '-8', slot8, '--increment', '--', mask,
]
assert args == list(map(os.fsencode, expected)), args
PY
    fail_with_log "Token Mask arguments or command count differed" "$LAST_LOG"
fi

: >"$TOKEN_CALLS"
run_case token_mask_discovery ./hash-cracker.sh --list-jobs
assert_rc_eq 0
assert_contains '23. Token Mask'
run_case token_mask_module_info ./hash-cracker.sh --module-info
assert_rc_eq 0
assert_contains '23. Token Mask'
run_case token_mask_dry_doctor ./hash-cracker.sh --doctor --dry-run
assert_contains 'capability check skipped (dry-run mode)'
printf -v TOKEN_INPUT '%s\n' '23' '--?1' "$TOKEN_FILE" '' '0'
run_case token_mask_menu_dry_run token_mask_tty "$TOKEN_INPUT" './hash-cracker.sh --dry-run'
assert_rc_eq 0
assert_contains '0-23,99'
assert_contains ' -a 13 -1 '
assert_contains ' -- --\?1'
assert_not_contains ' --increment'
run_case token_mask_pipe bash -c "printf '23\n0\n' | ./hash-cracker.sh"
assert_rc_eq 0
assert_contains 'Job 23 (Token Mask) requires an interactive terminal.'
if [ -s "$TOKEN_CALLS" ]; then
    fail_with_log "Discovery, dry run or piped selection invoked Hashcat" "$TOKEN_CALLS"
fi

run_case token_mask_doctor ./hash-cracker.sh --doctor
TOKEN_DOCTOR_RC="$LAST_RC"
assert_contains 'Option 23 (Token Mask): available.'
TOKEN_HELP_KIND=old run_case token_mask_doctor_old ./hash-cracker.sh --self-test
assert_rc_eq "$TOKEN_DOCTOR_RC"
assert_contains 'Option 23 (Token Mask): optional capability unavailable.'
assert_not_contains 'Option 23 (Token Mask): missing dependency'

for TOKEN_HELP_SCENARIO in old malformed supported; do
    : >"$TOKEN_CALLS"
    TOKEN_SCENARIO_RC=0
    if [ "$TOKEN_HELP_SCENARIO" = supported ]; then TOKEN_SCENARIO_RC=17; fi
    TOKEN_HELP_KIND="$TOKEN_HELP_SCENARIO" TOKEN_HELP_RC="$TOKEN_SCENARIO_RC" \
        run_case "token_mask_help_$TOKEN_HELP_SCENARIO" token_mask_tty '' './hash-cracker.sh --job=23'
    assert_rc_eq 1
    if [ "$TOKEN_HELP_SCENARIO" = old ]; then
        assert_contains 'does not support Token Mask (-a 13)'
    else
        assert_contains 'Unable to inspect Hashcat help for Token Mask'
    fi
    assert_not_contains 'Token mask (use'
    if [ "$(cat "$TOKEN_CALLS")" != help ]; then
        fail_with_log "A missing or unreadable capability did not stop the job" "$TOKEN_CALLS"
    fi
done

: >"$TOKEN_CALLS"
run_case token_mask_demo token_mask_tty $'\n' './hash-cracker.sh --job=23'
assert_rc_eq 0
assert_contains 'Demo: one entry from the bundled token set followed by one digit.'
printf '%s\0' --stdout --quiet --restore-disable --logfile-disable -a 13 -1 \
    "$PWD/examples/token-mask.tokenset" -- '?1?d' | cmp - "$TOKEN_ARGV"
: >"$TOKEN_CALLS"
run_case token_mask_no_slot token_mask_tty $'??1?d\n' './hash-cracker.sh --job=23'
assert_rc_eq 1
assert_contains 'Include at least one custom slot'
run_case token_mask_no_file token_mask_tty $'?1\n\n' './hash-cracker.sh --job=23'
assert_rc_eq 1
assert_contains 'Select a token file for ?1'
run_case token_mask_eof token_mask_tty $'?1\n\004' './hash-cracker.sh --job=23'
assert_rc_eq 1
assert_contains 'Unable to read interactive input'
touch "$TMP_DIR/empty-token-file"
printf 'é\n' >"$TMP_DIR/unreadable-token-file"
chmod 000 "$TMP_DIR/unreadable-token-file"
TOKEN_BAD_FILES=("$TMP_DIR/missing-token-file" "$TMP_DIR/empty-token-file" "$TMP_DIR")
if [ ! -r "$TMP_DIR/unreadable-token-file" ]; then
    TOKEN_BAD_FILES+=("$TMP_DIR/unreadable-token-file")
fi
for TOKEN_BAD_PATH in "${TOKEN_BAD_FILES[@]}"; do
    printf -v TOKEN_INPUT '%s\n' '?1' "$TOKEN_BAD_PATH"
    run_case token_mask_bad_file token_mask_tty "$TOKEN_INPUT" './hash-cracker.sh --job=23'
    assert_rc_eq 1
    assert_contains 'must be a readable, nonempty regular file'
done

token_mask_interrupt() {
    local transcript="$TMP_DIR/token-interrupt"
    {
        printf '%s\n' '?1' "$TOKEN_FILE"
        for ((attempt = 0; attempt < 100; attempt++)); do
            if grep -Fq 'Enable increment by mask positions?' "$transcript" 2>/dev/null; then
                printf '\003'
                break
            fi
            sleep 0.05
        done
    } | timeout 10 script -qefc './hash-cracker.sh --job=23' "$transcript"
}
run_case token_mask_cancel token_mask_interrupt
assert_rc_eq 130
if [ ! -s "$TOKEN_FILE" ] || grep -Fxq attack "$TOKEN_CALLS"; then
    fail_with_log "Invalid or cancelled input launched Hashcat or removed the token file" "$LAST_LOG"
fi

printf -v TOKEN_INPUT '%s\n' '?1' "$TOKEN_FILE" 'n'
TOKEN_ATTACK_RC=1 run_case token_mask_exhausted token_mask_tty "$TOKEN_INPUT" './hash-cracker.sh --job=23'
assert_rc_eq 0
assert_contains 'Hashcat attack exhausted its candidates.'
TOKEN_ATTACK_RC=255 run_case token_mask_native_failure token_mask_tty "$TOKEN_INPUT" './hash-cracker.sh --job=23'
assert_rc_eq 255
assert_contains 'hashcat command failed with exit code 255'
restore_config

echo "[smoke] invalid option recovers back to menu"
run_case invalid_option bash -lc "printf '999\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Not valid, try again"
assert_contains "Bye..."

echo "[smoke] stats dashboard option renders"
run_case stats_dashboard bash -lc "printf '99\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Session Stats Dashboard"
assert_contains "Bye..."

run_case stats_dashboard_single_job bash -lc "./hash-cracker.sh --dry-run --job 99"
assert_rc_eq 0
assert_contains "Session Stats Dashboard"
assert_contains "Unique input lines"

run_case stats_dashboard_without_logging bash -lc "printf '99\n0\n' | ./hash-cracker.sh --dry-run --no-session-log"
assert_rc_eq 0
assert_contains "Session logging"
assert_contains "disabled"

run_case blank_menu_input bash -lc "printf '\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Bye..."

CUSTOM_SESSION_LOG="$TMP_DIR/custom-session/logs/session.log"
run_case custom_session_log bash -lc "printf '0\n' | SESSION_STATS_LOGFILE='$CUSTOM_SESSION_LOG' ./hash-cracker.sh --dry-run"
assert_rc_eq 0
if [ ! -s "$CUSTOM_SESSION_LOG" ]; then
    fail_with_log "custom session log was not created" "$LAST_LOG"
fi

rm -f -- "$TMP_DIR/relative-session.log"
run_case relative_session_log bash -lc "printf '0\n' | SESSION_STATS_LOGFILE='relative-session.log' ./hash-cracker.sh --dry-run"
assert_rc_eq 0
if [ ! -s "relative-session.log" ]; then
    fail_with_log "relative session log was not created" "$LAST_LOG"
fi
rm -f -- relative-session.log

FALLBACK_SCOPE_EXPORT="$TMP_DIR/fallback-scope.json"
run_case fallback_stats_scope bash -lc "printf '0\n' | STATSEXPORT_SCOPE=unexpected ./hash-cracker.sh --dry-run --stats-export '$FALLBACK_SCOPE_EXPORT'"
assert_rc_eq 0
if ! grep -Fq '"export_scope": "latest"' "$FALLBACK_SCOPE_EXPORT"; then
    fail_with_log "invalid environment stats scope did not fall back to latest" "$FALLBACK_SCOPE_EXPORT"
fi

EMPTY_HISTORY_EXPORT="$TMP_DIR/empty-history.json"
run_case missing_history_directory bash -lc "printf '0\n' | SESSION_LOG_DIR='$TMP_DIR/no-history-directory' ./hash-cracker.sh --dry-run --no-session-log --stats-export '$EMPTY_HISTORY_EXPORT' --stats-export-scope all"
assert_rc_eq 0
if ! grep -Fq '"history": []' "$EMPTY_HISTORY_EXPORT"; then
    fail_with_log "missing history directory did not export an empty history" "$EMPTY_HISTORY_EXPORT"
fi

echo "[smoke] dry-run combinator path prints command"
run_case combinator bash -lc "printf '8\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "[DRY-RUN]"
assert_contains "-a1"
assert_contains "Combinator processing done"

echo "[smoke] dry-run fingerprint path uses internal generator"
run_case fingerprint bash -lc "printf '14\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "would generate fingerprint fragments up to 8 chars"
assert_contains "producing combinator candidates up to 16 chars"
assert_contains "-a 1"
assert_contains "Fingerprint attack done"

run_case fingerprint_decimal_normalized bash -lc "printf '14\n0\n' | FINGERPRINT_SEGMENT_MAX=010 ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "would generate fingerprint fragments up to 10 chars"
assert_contains "producing combinator candidates up to 20 chars"

run_case fingerprint_decimal_empty bash -lc "printf '14\n0\n' | FINGERPRINT_SEGMENT_MAX='' ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Invalid FINGERPRINT_SEGMENT_MAX:"

run_case fingerprint_decimal_zero bash -lc "printf '14\n0\n' | FINGERPRINT_SEGMENT_MAX=00 ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Invalid FINGERPRINT_SEGMENT_MAX: 00"

run_case fingerprint_decimal_over_max bash -lc "printf '14\n0\n' | FINGERPRINT_SEGMENT_MAX=65 ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "FINGERPRINT_SEGMENT_MAX must be a decimal integer from 1 to 64"

echo "[smoke] fingerprint generator emits longer fragments"
FINGERPRINT_FAKE_HASHCAT="$TMP_DIR/fingerprint-fake-hashcat.sh"
FINGERPRINT_MAX_FILE="$TMP_DIR/fingerprint-max-len.txt"
FINGERPRINT_ARGS_FILE="$TMP_DIR/fingerprint-args.txt"
FINGERPRINT_POTFILE="$TMP_DIR/fingerprint.pot"
FINGERPRINT_HASHLIST="$TMP_DIR/fingerprint.hashes"

cat >"$FINGERPRINT_FAKE_HASHCAT" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" > "$FINGERPRINT_ARGS_FILE"
for candidate_file do :; done
awk '{ if (length(\$0) > max) max = length(\$0) } END { print max + 0 }' "\$candidate_file" > "$FINGERPRINT_MAX_FILE"
EOF
chmod +x "$FINGERPRINT_FAKE_HASHCAT"
printf 'hash:abcdefghijklmno\n' >"$FINGERPRINT_POTFILE"
printf 'hash\n' >"$FINGERPRINT_HASHLIST"

cat >"$CONFIG_PATH" <<EOF
HASHCAT=($FINGERPRINT_FAKE_HASHCAT)
DEVICE=1
HASHTYPE=1000
HASHLIST=$FINGERPRINT_HASHLIST
POTFILE=$FINGERPRINT_POTFILE
WORDLIST=wordlists/ignis-1M.txt
WORDLIST2=wordlists/ignis-1K.txt
FINGERPRINT_SEGMENT_MAX=010
EOF

run_case fingerprint_generator bash -lc "printf '14\n0\n' | ./hash-cracker.sh"
assert_rc_eq 0
assert_contains "Fingerprint attack done"
if [ "$(cat "$FINGERPRINT_MAX_FILE")" -ne 10 ]; then
    fail_with_log "fingerprint generator did not emit 10-character fragments" "$LAST_LOG"
fi
if ! grep -Fq -- "-a 1" "$FINGERPRINT_ARGS_FILE"; then
    fail_with_log "fingerprint hashcat command did not use combinator mode" "$FINGERPRINT_ARGS_FILE"
fi
restore_config

echo "[smoke] dry-run pack mask path uses python3"
run_case pack_mask_python3 bash -lc "printf '13\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "would run python3 statsgen/maskgen to produce"
assert_contains " -O "
assert_contains " -a 3 "
assert_contains "PACK mask processing done"

echo "[smoke] dry-run pack rule path uses python3"
run_case pack_rule_python3 bash -lc "printf '12\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
if grep -Fq "would run python3 scripts/extensions/pack/rulegen.py" "$LAST_LOG"; then
    if ! grep -Fq "PACK rule processing done" "$LAST_LOG"; then
        fail_with_log "pack rule dry-run command printed but completion marker missing" "$LAST_LOG"
    fi
elif grep -Fq "Option 12 requires Python package 'pyenchant'." "$LAST_LOG"; then
    :
else
    fail_with_log "unexpected pack rule output: expected dry-run command or pyenchant dependency message" "$LAST_LOG"
fi

echo "[smoke] all processors are reachable in dry-run mode"
run_case processor_2 bash -lc "printf '2\ns\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Default processing with light rules done"

run_case processor_3 bash -lc "printf '3\ns\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Default processing with heavy rules done"

run_case processor_4 bash -lc "printf '4\nAcme\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Word processing done"

run_case processor_5 bash -lc "printf '5\nAcme\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Word processing done"

run_case processor_6 bash -lc "printf '6\ns\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Hybrid processing done"

run_case processor_7 bash -lc "printf '7\ns\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Toggle processing done"

run_case processor_10 bash -lc "printf '10\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Prefix suffix processing done"

run_case processor_11 bash -lc "printf '11\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Substring processing done"

run_case processor_15 bash -lc "printf '15\n$TMP_DIR\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Multiple wordlists done"

run_case processor_16 bash -lc "./hash-cracker.sh --dry-run --job 16"
assert_rc_eq 0
assert_contains "Username as Password processing with rules done"

run_case processor_17 bash -lc "printf '17\nw\n1\n10\nn\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Markov-chain processing done"

run_case processor_18 bash -lc "printf '18\nhttps://example.test\n$TMP_DIR/cewl-list\n1\n4\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "CeWL created a wordlist named:"

run_case processor_20 bash -lc "printf '20\ns\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Stacking with light rules done"

run_case processor_21 bash -lc "printf '21\n2\nn\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Custom Brute Force Processing Done"
assert_contains " -O "
assert_contains " -a3 "

run_case processor_22 bash -lc "printf '22\n$TMP_DIR\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Multiple wordlists done"

echo "[smoke] multiple-wordlist mode reaches every mode-selecting processor"
run_case processor_2_multiple_mode bash -lc "printf '2\nm\n$TMP_DIR\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Default processing with light rules done"

run_case processor_3_multiple_mode bash -lc "printf '3\nm\n$TMP_DIR\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Default processing with heavy rules done"

run_case processor_6_multiple_mode bash -lc "printf '6\nm\n$TMP_DIR\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Hybrid processing done"

run_case processor_7_multiple_mode bash -lc "printf '7\nm\n$TMP_DIR\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Toggle processing done"

run_case processor_20_multiple_mode bash -lc "printf '20\nm\n$TMP_DIR\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Stacking with light rules done"

run_case processor_2_invalid_mode bash -lc "printf '2\nx\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Invalid wordlist mode 'x'. Choose S or M."
assert_not_contains "Default processing with light rules done"

run_case processor_3_invalid_mode bash -lc "printf '3\nx\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Invalid wordlist mode 'x'. Choose S or M."
assert_not_contains "Default processing with heavy rules done"

run_case processor_6_invalid_mode bash -lc "printf '6\nx\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Invalid wordlist mode 'x'. Choose S or M."
assert_not_contains "Hybrid processing done"

run_case processor_7_invalid_mode bash -lc "printf '7\nx\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Invalid wordlist mode 'x'. Choose S or M."
assert_not_contains "Toggle processing done"

run_case processor_20_invalid_mode bash -lc "printf '20\nx\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Invalid wordlist mode 'x'. Choose S or M."
assert_not_contains "Stacking with light rules done"

echo "[smoke] processor input validation and alternate paths are exercised"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($TMP_DIR/fake-hashcat)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
FINGERPRINT_SEGMENT_MAX=0
EOF
run_case processor_14_invalid_config bash -lc "printf '14\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Invalid FINGERPRINT_SEGMENT_MAX: 0"
assert_contains "Not valid, try again"

cat >"$CONFIG_PATH" <<EOF
HASHCAT=($TMP_DIR/fake-hashcat)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case processor_17_invalid_source bash -lc "printf '17\nx\np\n1\n10\nn\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Try again"
assert_contains "Markov-chain processing done"

run_case processor_17_rules bash -lc "printf '17\np\n1\n10\ny\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Markov-chain processing done"

run_case processor_17_invalid_rules_choice bash -lc "printf '17\np\n1\n1\nx\np\n1\n1\nn\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Try again"
assert_contains "Markov-chain processing done"

run_case processor_18_invalid_ranges bash -lc "printf '18\nhttps://example.test\n$TMP_DIR/cewl-invalid-list\nx\n1\n0\n4\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Please only use 0-99."
assert_contains "Please only use 1-99."

run_case processor_21_invalid_number bash -lc "printf '21\nx\n2\nn\nn\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "is not a number."
assert_contains "Custom Brute Force Processing Done"

run_case processor_21_invalid_increment bash -lc "printf '21\n2\nx\n2\nn\nn\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Custom Brute Force Processing Done"

run_case processor_21_zero_length bash -lc "printf '21\n0\n2\nn\nn\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "NO!"
assert_contains "Custom Brute Force Processing Done"

MASK_ARGS_FILE="$TMP_DIR/custom-mask-args.txt"
run_case processor_21_leading_zero_length bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CONFIGFILE='$CONFIG_PATH'; DRYRUN=''; hashcat_base() { printf '%s\\n' \"\$@\" >'$MASK_ARGS_FILE'; }; printf '08\\nn\\n' | source scripts/processors/21-custom-brute-force.sh"
assert_rc_eq 0
if ! python3 - "$MASK_ARGS_FILE" <<'PY'; then
import sys

args = open(sys.argv[1], encoding="utf-8").read().splitlines()
assert args == ["-a3", "?a" * 8, ""]
PY
    fail_with_log "leading-zero brute-force length did not produce exactly eight mask tokens" "$LAST_LOG"
fi

run_case processor_21_increment bash -lc "printf '21\n2\ny\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "--increment"

run_case processor_21_length_eof bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CONFIGFILE='$CONFIG_PATH'; DRYRUN=' '; printf '' | source scripts/processors/21-custom-brute-force.sh"
assert_rc_eq 1
assert_contains "Unable to read the brute-force length."

run_case processor_21_increment_eof bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CONFIGFILE='$CONFIG_PATH'; DRYRUN=' '; printf '2\n' | source scripts/processors/21-custom-brute-force.sh"
assert_rc_eq 1
assert_contains "Unable to read the increment choice."

run_case processor_17_rules_eof bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CONFIGFILE='$CONFIG_PATH'; DRYRUN=' '; printf 'p\n1\n1\n' | source scripts/processors/17-markov-generator.sh"
assert_rc_eq 1
assert_contains "Unable to read the Markov rules choice."

run_case processor_17_source_eof bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CONFIGFILE='$CONFIG_PATH'; DRYRUN=' '; printf '' | source scripts/processors/17-markov-generator.sh"
assert_rc_eq 1
assert_contains "Unable to read the Markov source choice."

echo "[smoke] the wordlist selector validates and accepts interactive input"
run_case selector_multiple_wordlist_directory bash -lc "printf '$TMP_DIR\n' | bash -c 'START=15; source scripts/selectors/multiple-wordlist.sh'"
assert_rc_eq 0
assert_contains "Directory $TMP_DIR selected."

run_case selector_multiple_wordlist_directory_eof bash -lc "printf '' | bash -c 'START=15; source scripts/selectors/multiple-wordlist.sh'"
assert_rc_eq 1
assert_contains "Unable to read a wordlist path."

run_case selector_multiple_wordlist_invalid_directory bash -lc "printf '$TMP_DIR/not-a-directory\n$TMP_DIR\n' | bash -c 'START=15; source scripts/selectors/multiple-wordlist.sh'"
assert_rc_eq 0
assert_contains "Input must be a non-empty directory or an existing file, try again."
assert_contains "Directory $TMP_DIR selected."

run_case selector_multiple_wordlist_file bash -lc "printf '$TMP_DIR/wordlist.txt\n' | bash -c 'START=15; source scripts/selectors/multiple-wordlist.sh'"
assert_rc_eq 0
assert_contains "Wordlist file $TMP_DIR/wordlist.txt selected."

MISSING_STATIC_WORDLIST="$TMP_DIR/missing-static-wordlist"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($TMP_DIR/fake-hashcat)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$MISSING_STATIC_WORDLIST
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case selector_static_wordlist_missing bash -lc "printf '2\ns\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Wordlist 1 does not exist, edit static configuration"

MISSING_STATIC_WORDLIST2="$TMP_DIR/missing-static-wordlist2"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($TMP_DIR/fake-hashcat)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$MISSING_STATIC_WORDLIST2
EOF
run_case selector_static_multiple_wordlist_missing bash -lc "printf '8\n0\n' | ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Wordlist 1 and/or 2 does not exist, edit static configuration"

cat >"$CONFIG_PATH" <<EOF
HASHCAT=($TMP_DIR/fake-hashcat)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF

echo "[smoke] CLI flag combinations reach resolved hashcat commands"
run_case flag_combinations bash -lc "printf '1\n0\n' | ./hash-cracker.sh --dry-run --no-limit --no-loopback --hwmon-enable --disable-cracked"
assert_rc_eq 0
assert_contains "Optimised kernels disabled"
assert_contains "Loopback disabled"
assert_contains "Hardware monitoring enabled"
assert_contains "STDOUT cracked hashes disabled"

echo "[smoke] filesystem selectors work without GNU find"
EMPTY_WORDLIST_DIR="$TMP_DIR/empty-wordlists"
MULTI_WORDLIST_DIR="$TMP_DIR/multiple-wordlists"
mkdir -p "$EMPTY_WORDLIST_DIR"
mkdir -p "$MULTI_WORDLIST_DIR"
printf 'hidden-wordlist\n' >"$MULTI_WORDLIST_DIR/.hidden-wordlist"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($TMP_DIR/fake-hashcat)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$MULTI_WORDLIST_DIR
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case processor_15_without_find bash -lc "printf '15\n$EMPTY_WORDLIST_DIR\n$MULTI_WORDLIST_DIR\n0\n' | PATH='$FIND_FAIL_BIN:$PATH' ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Input must be a non-empty directory or an existing file, try again."
assert_contains "Directory $MULTI_WORDLIST_DIR selected."
assert_contains "Multiple wordlists done"
restore_config

BROKEN_WORDLIST_DIR="$TMP_DIR/broken-wordlists"
mkdir -p "$BROKEN_WORDLIST_DIR"
ln -s "$BROKEN_WORDLIST_DIR/missing-wordlist" "$BROKEN_WORDLIST_DIR/.broken-wordlist"
run_case processor_15_broken_symlink_without_find bash -lc "printf '15\n$BROKEN_WORDLIST_DIR\n0\n' | PATH='$FIND_FAIL_BIN:$PATH' ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Directory $BROKEN_WORDLIST_DIR selected."
restore_config

echo "[smoke] Linux and macOS dependency selectors cover fallback paths"
PLATFORM_BIN="$TMP_DIR/platform-bin"
UNKNOWN_PLATFORM_BIN="$TMP_DIR/unknown-platform-bin"
mkdir -p "$PLATFORM_BIN" "$UNKNOWN_PLATFORM_BIN"

cat >"$PLATFORM_BIN/cewl" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$PLATFORM_BIN/cewl"

run_case linux_cewl_path env CEWL= PATH="$PLATFORM_BIN:/usr/bin:/bin" /bin/bash -c 'source scripts/linux.sh; printf "%s\n" "$CEWL"'
assert_rc_eq 0
assert_contains "$PLATFORM_BIN/cewl"

run_case linux_cewl_missing env CEWL= PATH="$TMP_DIR/no-command-path" /bin/bash -c 'source scripts/linux.sh; test -z "$CEWL"'
assert_rc_eq 0

run_case mac_cewl_path env CEWL= PATH="$PLATFORM_BIN:/usr/bin:/bin" /bin/bash -c 'source scripts/mac.sh; printf "%s\n" "$CEWL"'
assert_rc_eq 0
assert_contains "$PLATFORM_BIN/cewl"

run_case mac_cewl_missing env CEWL= PATH="$TMP_DIR/no-command-path" /bin/bash -c 'source scripts/mac.sh; test -z "$CEWL"'
assert_rc_eq 0

MAC_BUNDLED_ROOT="$TMP_DIR/mac-bundled-root"
mkdir -p "$MAC_BUNDLED_ROOT/scripts/extensions/cewl"
cat >"$MAC_BUNDLED_ROOT/scripts/extensions/cewl/cewl.rb" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$MAC_BUNDLED_ROOT/scripts/extensions/cewl/cewl.rb"
run_case mac_bundled_cewl env CEWL= PATH="$TMP_DIR/no-command-path" /bin/bash -c "cd '$MAC_BUNDLED_ROOT' && source '$REPO_ROOT/scripts/mac.sh' && printf '%s\n' \"\$CEWL\""
assert_rc_eq 0
assert_contains "scripts/extensions/cewl/cewl.rb"

cat >"$PLATFORM_BIN/uname" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = '-s' ]; then
    printf 'Darwin\n'
else
    /usr/bin/uname "$@"
fi
EOF
chmod +x "$PLATFORM_BIN/uname"

run_case mac_job_10 env -u COMMON_SUBSTR_BIN bash -lc "PATH='$PLATFORM_BIN:$PATH' ./hash-cracker.sh --dry-run --job 10"
assert_rc_eq 0
assert_contains "common-substr-mac prefix/suffix"

run_case mac_job_11 env -u COMMON_SUBSTR_BIN bash -lc "PATH='$PLATFORM_BIN:$PATH' ./hash-cracker.sh --dry-run --job 11"
assert_rc_eq 0
assert_contains "common-substr-mac generation"

run_case mac_job_10_normal bash -lc "PATH='$PLATFORM_BIN:$PATH' COMMON_SUBSTR_BIN='$COMMON_SUBSTR_BIN' ./hash-cracker.sh --job 10"
assert_rc_eq 0
assert_contains "Prefix suffix processing done"

run_case mac_job_11_normal bash -lc "PATH='$PLATFORM_BIN:$PATH' COMMON_SUBSTR_BIN='$COMMON_SUBSTR_BIN' ./hash-cracker.sh --job 11"
assert_rc_eq 0
assert_contains "Substring processing done"

run_case mac_job_12 bash -lc "PATH='$PLATFORM_BIN:$PATH' ./hash-cracker.sh --dry-run --job 12"
assert_rc_eq 0
assert_contains "would run python3 scripts/extensions/pack/rulegen.py"

run_case mac_job_13 bash -lc "PATH='$PLATFORM_BIN:$PATH' ./hash-cracker.sh --dry-run --job 13"
assert_rc_eq 0
assert_contains "statsgen/maskgen"

run_case mac_job_17 bash -lc "printf '17\nw\n1\n10\nn\n0\n' | PATH='$PLATFORM_BIN:$PATH' ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "mkpass-mac"

FAKE_MKPASS="$TMP_DIR/fake-mkpass"
cat >"$FAKE_MKPASS" <<'EOF'
#!/usr/bin/env bash
printf 'generated\n'
EOF
chmod +x "$FAKE_MKPASS"
run_case mac_job_17_normal bash -lc "printf '17\\np\\n1\\n1\\ny\\n0\\n' | PATH='$PLATFORM_BIN:$PATH' MKPASS_BIN='$FAKE_MKPASS' ./hash-cracker.sh"
assert_rc_eq 0
assert_contains "Markov-chain processing done"

cat >"$UNKNOWN_PLATFORM_BIN/uname" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = '-s' ]; then
    printf 'Plan9\n'
else
    /usr/bin/uname "$@"
fi
EOF
chmod +x "$UNKNOWN_PLATFORM_BIN/uname"
run_case unknown_machine bash -lc "PATH='$UNKNOWN_PLATFORM_BIN:$PATH' ./hash-cracker.sh --dry-run --job 1"
assert_rc_eq 0
assert_contains "PLEASE OPEN ISSUE with output of 'uname -s'. Fallback to Linux"

ARM_LINUX_BIN="$TMP_DIR/arm-linux-bin"
mkdir -p "$ARM_LINUX_BIN"
cat >"$ARM_LINUX_BIN/uname" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
    -s) printf 'Linux\n' ;;
    -m) printf 'aarch64\n' ;;
esac
EOF
chmod +x "$ARM_LINUX_BIN/uname"
run_case arm_linux_job_10 env -u COMMON_SUBSTR_BIN bash -lc "PATH='$ARM_LINUX_BIN:$PATH' ./hash-cracker.sh --dry-run --job 10"
assert_rc_eq 0
assert_contains "scripts/extensions/common-substr-linux-arm64 prefix/suffix"
run_case arm_linux_job_17 bash -lc "printf '17\nw\n1\n10\nn\n0\n' | PATH='$ARM_LINUX_BIN:$PATH' ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "scripts/extensions/mkpass-linux-arm64 with"

echo "[smoke] a helper program for another processor is refused before the job starts"
OTHER_PROCESSOR_HELPER="$TMP_DIR/other-processor-helper"
printf '\177ELF\0\0\0\0' >"$OTHER_PROCESSOR_HELPER"
chmod +x "$OTHER_PROCESSOR_HELPER"
run_case other_processor_job env COMMON_SUBSTR_BIN="$OTHER_PROCESSOR_HELPER" ./hash-cracker.sh --job 10
assert_rc_eq 1
assert_contains "Option 10 requires '$OTHER_PROCESSOR_HELPER', but it does not start on this computer ($(uname -s) $(uname -m))."
assert_not_contains "helper preprocessing failed"
run_case other_processor_self_test env MKPASS_BIN="$OTHER_PROCESSOR_HELPER" ./hash-cracker.sh --self-test
assert_contains "Option 17 requires '$OTHER_PROCESSOR_HELPER', but it does not start on this computer"
assert_not_contains "Option 10 requires"

MENU_MISSING_COMMON_SUBSTR="$TMP_DIR/menu-missing-common-substr"
run_case menu_dependency_failure bash -lc "printf '10\n0\n' | COMMON_SUBSTR_BIN='$MENU_MISSING_COMMON_SUBSTR' ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Option 10 requires"
assert_contains "Bye..."

echo "[smoke] normal execution uses the fake hashcat and optional helpers"
run_case processor_10_normal bash -lc "./hash-cracker.sh --job 10"
assert_rc_eq 0
assert_contains "Prefix suffix processing done"

run_case processor_11_normal bash -lc "./hash-cracker.sh --job 11"
assert_rc_eq 0
assert_contains "Substring processing done"

run_case processor_9_normal bash -lc "./hash-cracker.sh --job 9"
assert_rc_eq 0
assert_contains "Iteration processing done"

run_case processor_14_normal bash -lc "./hash-cracker.sh --job 14"
assert_rc_eq 0
assert_contains "Fingerprint attack done"

run_case processor_17_normal bash -lc "printf '17\np\n1\n1\nn\n0\n' | MKPASS_BIN='$FAKE_MKPASS' ./hash-cracker.sh"
assert_rc_eq 0
assert_contains "Markov-chain processing done"

run_case processor_4_normal bash -lc "printf '4\nAcme\n0\n' | ./hash-cracker.sh"
assert_rc_eq 0
assert_contains "Word processing done"

run_case processor_5_normal bash -lc "printf '5\nAcme\n0\n' | ./hash-cracker.sh"
assert_rc_eq 0
assert_contains "Word processing done"

NORMAL_BIN="$TMP_DIR/normal-bin"
mkdir -p "$NORMAL_BIN"
cat >"$NORMAL_BIN/python3" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = '-c' ]; then
    exit 0
fi
case "${1:-}" in
    scripts/plaintexts.py) exec "$REAL_PYTHON3" "$@" ;;
esac

previous=''
for argument do
    if [ "$previous" = '-o' ]; then
        printf '?l?l\n' >"$argument"
    fi
    previous="$argument"
done

case "${1:-}" in
    *rulegen.py) printf ':\n' >analysis-sorted.rule ;;
esac
EOF
chmod +x "$NORMAL_BIN/python3"

NO_ENCHANT_BIN="$TMP_DIR/no-enchant-bin"
mkdir -p "$NO_ENCHANT_BIN"
cat >"$NO_ENCHANT_BIN/python3" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = '-c' ]; then
    exit 1
fi
exit 0
EOF
chmod +x "$NO_ENCHANT_BIN/python3"
run_case pack_rule_missing_enchant bash -lc "PATH='$NO_ENCHANT_BIN:$PATH' ./hash-cracker.sh --job 12"
assert_rc_eq 1
assert_contains "Option 12 requires Python package 'pyenchant'."

run_case mac_job_12_normal bash -lc "PATH='$PLATFORM_BIN:$NORMAL_BIN:$PATH' ./hash-cracker.sh --job 12"
assert_rc_eq 0
assert_contains "PACK rule processing done"

run_case mac_job_13_normal bash -lc "PATH='$PLATFORM_BIN:$NORMAL_BIN:$PATH' ./hash-cracker.sh --job 13"
assert_rc_eq 0
assert_contains "PACK mask processing done"

run_case processor_12_normal bash -lc "printf '12\n0\n' | PATH='$NORMAL_BIN:$PATH' ./hash-cracker.sh"
assert_rc_eq 0
assert_contains "PACK rule processing done"

run_case processor_13_normal bash -lc "printf '13\n0\n' | PATH='$NORMAL_BIN:$PATH' ./hash-cracker.sh"
assert_rc_eq 0
assert_contains "PACK mask processing done"

NORMAL_CEWL="$TMP_DIR/normal-cewl"
cat >"$NORMAL_CEWL" <<EOF
#!/usr/bin/env bash
output=''
previous=''
for argument do
    if [ "\$previous" = '-w' ]; then
        output="\$argument"
    fi
    previous="\$argument"
done
[ -z "\$output" ] || printf 'generated\n' >"\$output"
EOF
chmod +x "$NORMAL_CEWL"
run_case processor_18_normal bash -lc "printf '18\nhttps://example.test\n$TMP_DIR/normal-cewl-list\n1\n4\n0\n' | CEWL='$NORMAL_CEWL' ./hash-cracker.sh"
assert_rc_eq 0
assert_contains "CeWL created a wordlist named:"
if [ ! -s "$TMP_DIR/normal-cewl-list" ]; then
    fail_with_log "normal CeWL helper did not create its output" "$LAST_LOG"
fi

FAILING_CEWL="$TMP_DIR/failing-cewl"
cat >"$FAILING_CEWL" <<'EOF'
#!/usr/bin/env bash
exit 23
EOF
chmod +x "$FAILING_CEWL"
run_case processor_18_helper_failure bash -lc "printf '18\nhttps://example.test\n$TMP_DIR/failing-cewl-list\n1\n4\n0\n' | CEWL='$FAILING_CEWL' ./hash-cracker.sh"
assert_rc_eq 0
assert_contains "CeWL failed to generate a wordlist."
assert_contains "Job 18 (CeWL wordlist generator) failed with rc=1"
assert_not_contains "CeWL created a wordlist named:"

FAILING_COMMON_SUBSTR="$TMP_DIR/failing-common-substr"
cat >"$FAILING_COMMON_SUBSTR" <<'EOF'
#!/usr/bin/env bash
exit 23
EOF
chmod +x "$FAILING_COMMON_SUBSTR"
run_case processor_10_helper_failure bash -lc "COMMON_SUBSTR_BIN='$FAILING_COMMON_SUBSTR' ./hash-cracker.sh --job 10"
assert_rc_eq 1
assert_contains "Prefix/suffix helper preprocessing failed."
run_case processor_11_helper_failure_again bash -lc "COMMON_SUBSTR_BIN='$FAILING_COMMON_SUBSTR' ./hash-cracker.sh --job 11"
assert_rc_eq 1
assert_contains "Common-substring helper preprocessing failed."

FAILING_PACK_BIN="$TMP_DIR/failing-pack-bin"
mkdir -p "$FAILING_PACK_BIN"
cat >"$FAILING_PACK_BIN/python3" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = '-c' ]; then
    exit 0
fi
case "${1:-}" in
    scripts/plaintexts.py) exec "$REAL_PYTHON3" "$@" ;;
esac
exit 23
EOF
chmod +x "$FAILING_PACK_BIN/python3"
run_case processor_12_helper_failure bash -lc "PATH='$FAILING_PACK_BIN:$PATH' ./hash-cracker.sh --job 12"
assert_rc_eq 1
assert_contains "PACK rule generation failed."
run_case processor_12_mac_helper_failure bash -lc "PATH='$PLATFORM_BIN:$FAILING_PACK_BIN:$PATH' ./hash-cracker.sh --job 12"
assert_rc_eq 1
assert_contains "PACK rule generation failed."
run_case processor_13_statsgen_failure bash -lc "PATH='$FAILING_PACK_BIN:$PATH' ./hash-cracker.sh --job 13"
assert_rc_eq 1
assert_contains "PACK statistics generation failed."
run_case processor_13_mac_statsgen_failure bash -lc "PATH='$PLATFORM_BIN:$FAILING_PACK_BIN:$PATH' ./hash-cracker.sh --job 13"
assert_rc_eq 1
assert_contains "PACK statistics generation failed."

MASKGEN_FAIL_BIN="$TMP_DIR/maskgen-fail-bin"
mkdir -p "$MASKGEN_FAIL_BIN"
cat >"$MASKGEN_FAIL_BIN/python3" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = '-c' ]; then
    exit 0
fi
case "${1:-}" in
    scripts/plaintexts.py)
        exec "$REAL_PYTHON3" "$@"
        ;;
    *statsgen.py)
        previous=''
        for argument do
            if [ "$previous" = '-o' ]; then : >"$argument"; fi
            previous="$argument"
        done
        exit 0
        ;;
    *) exit 23 ;;
esac
EOF
chmod +x "$MASKGEN_FAIL_BIN/python3"
run_case processor_13_maskgen_failure bash -lc "PATH='$MASKGEN_FAIL_BIN:$PATH' ./hash-cracker.sh --job 13"
assert_rc_eq 1
assert_contains "PACK mask generation failed."
run_case processor_13_mac_maskgen_failure bash -lc "PATH='$PLATFORM_BIN:$MASKGEN_FAIL_BIN:$PATH' ./hash-cracker.sh --job 13"
assert_rc_eq 1
assert_contains "PACK mask generation failed."

MARKOV_FAIL_BIN="$TMP_DIR/markov-fail-bin"
mkdir -p "$MARKOV_FAIL_BIN"
cat >"$MARKOV_FAIL_BIN/mkpass" <<'EOF'
#!/usr/bin/env bash
exit 23
EOF
chmod +x "$MARKOV_FAIL_BIN/mkpass"
run_case processor_17_helper_failure bash -lc "printf '17\np\n1\n1\nn\n0\n' | MKPASS_BIN='$MARKOV_FAIL_BIN/mkpass' ./hash-cracker.sh"
assert_rc_eq 0
assert_contains "Markov helper failed."
assert_contains "Job 17 (Markov-chain passwords generator) failed with rc=1"
run_case processor_17_mac_helper_failure bash -lc "printf '17\np\n1\n1\nn\n0\n' | PATH='$PLATFORM_BIN:$PATH' MKPASS_BIN='$MARKOV_FAIL_BIN/mkpass' ./hash-cracker.sh"
assert_rc_eq 0
assert_contains "Markov helper failed."

BROKEN_POTFILE="$TMP_DIR/broken-potfile"
# These direct processor tests bypass startup validation. Keep the input a
# regular file and force the shared extraction boundary to fail.
: >"$BROKEN_POTFILE"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($TMP_DIR/fake-hashcat)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$BROKEN_POTFILE
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case processor_14_extraction_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; processor_extract_plaintexts() { return 1; }; CONFIGFILE='$CONFIG_PATH'; DRYRUN=''; MACHINE=Linux; run_processor 14"
assert_rc_eq 1
assert_contains "Fingerprint plaintext extraction failed."

run_case processor_9_extraction_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; processor_extract_plaintexts() { return 1; }; CONFIGFILE='$CONFIG_PATH'; DRYRUN=''; MACHINE=Linux; run_processor 9"
assert_rc_eq 1
assert_contains "Iteration plaintext extraction failed."
run_case processor_10_extraction_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; processor_extract_plaintexts() { return 1; }; CONFIGFILE='$CONFIG_PATH'; DRYRUN=''; MACHINE=Linux; run_processor 10"
assert_rc_eq 1
assert_contains "Prefix/suffix plaintext extraction failed."
run_case processor_11_extraction_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; processor_extract_plaintexts() { return 1; }; CONFIGFILE='$CONFIG_PATH'; DRYRUN=''; MACHINE=Linux; run_processor 11"
assert_rc_eq 1
assert_contains "Common-substring plaintext extraction failed."
run_case processor_12_extraction_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; processor_extract_plaintexts() { return 1; }; CONFIGFILE='$CONFIG_PATH'; DRYRUN=''; MACHINE=Linux; run_processor 12"
assert_rc_eq 1
assert_contains "PACK rule plaintext extraction failed."
run_case processor_13_extraction_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; processor_extract_plaintexts() { return 1; }; CONFIGFILE='$CONFIG_PATH'; DRYRUN=''; MACHINE=Linux; run_processor 13"
assert_rc_eq 1
assert_contains "PACK mask plaintext extraction failed."
run_case processor_17_extraction_failure bash -lc "printf 'p\n1\n1\n0\n' | (source '$REPO_ROOT/hash-cracker.sh'; processor_extract_plaintexts() { return 1; }; CONFIGFILE='$CONFIG_PATH'; DRYRUN=''; MACHINE=Linux; run_processor 17)"
assert_rc_eq 1
assert_contains "Markov source extraction failed."
run_case processor_19_extraction_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; processor_extract_plaintexts() { return 1; }; CONFIGFILE='$CONFIG_PATH'; DRYRUN=''; MACHINE=Linux; run_processor 19"
assert_rc_eq 1
assert_contains "Unable to decode potfile candidates for digit removal."

BROKEN_HASHLIST="$TMP_DIR/broken-hashlist"
mkdir -p "$BROKEN_HASHLIST"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($TMP_DIR/fake-hashcat)
DEVICE=1
HASHTYPE=1000
HASHLIST=$BROKEN_HASHLIST
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case processor_16_extraction_failure bash -lc "./hash-cracker.sh --job 16"
assert_rc_eq 1
assert_contains "Username extraction failed."

MISSING_POTFILE="$TMP_DIR/digit-removal-directory-potfile"
mkdir -p "$MISSING_POTFILE"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($TMP_DIR/fake-hashcat)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$MISSING_POTFILE
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case processor_19_missing_potfile_failure bash -lc "./hash-cracker.sh --job 19"
assert_rc_eq 1
assert_contains "Potfile is not a regular file: $MISSING_POTFILE"
run_case processor_19_source_missing_potfile_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CONFIGFILE='$CONFIG_PATH'; DRYRUN=''; MACHINE=Linux; run_processor 19"
assert_rc_eq 1
assert_contains "Digit-removal source potfile is missing: $MISSING_POTFILE"

printf 'hash:$HEX[zz]\n' >"$TMP_DIR/hash-cracker.pot"
restore_config
run_case processor_19_malformed_hex bash -lc "./hash-cracker.sh --job 19"
assert_rc_eq 1
assert_contains 'plaintext reader: line 1: malformed $HEX record'
assert_contains "Unable to decode potfile candidates for digit removal."

restore_config
printf 'hash:password\n' >"$TMP_DIR/hash-cracker.pot"
PACK_WORKDIR_TMP="$TMP_DIR/pack-workdir"
run_case processor_12_workdir_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CONFIGFILE='$CONFIG_PATH'; DRYRUN=''; dryrun_tempfile() { printf '$PACK_WORKDIR_TMP'; }; mktemp() { return 1; }; source scripts/processors/12-pack-rule.sh"
assert_rc_eq 1
assert_contains "Unable to create the PACK rule work directory."
run_case processor_12_campaign_workdir_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CONFIGFILE='$CONFIG_PATH'; DRYRUN=''; CAMPAIGN_WORKSPACE='$TMP_DIR'; dryrun_tempfile() { printf '$PACK_WORKDIR_TMP'; }; mkdir() { return 1; }; source scripts/processors/12-pack-rule.sh"
assert_rc_eq 1
assert_contains "Unable to create the PACK rule work directory: $PACK_WORKDIR_TMP.work"

FINGERPRINT_GENERATION_BLOCKER="$TMP_DIR/fingerprint-generation-blocker"
printf 'not a directory\n' >"$FINGERPRINT_GENERATION_BLOCKER"
run_case processor_14_generation_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CONFIGFILE='$CONFIG_PATH'; DRYRUN=''; dryrun_tempfile() { case \"\$1\" in fingerprint-1) printf '$TMP_DIR/fingerprint-generation-input' ;; *) printf '$FINGERPRINT_GENERATION_BLOCKER/output' ;; esac; }; source scripts/processors/14-fingerprint.sh"
assert_rc_eq 1
assert_contains "Fingerprint generation failed."

DIGIT_OUTPUT_BLOCKER="$TMP_DIR/digit-output-blocker"
printf 'not a directory\n' >"$DIGIT_OUTPUT_BLOCKER"
run_case processor_19_generation_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CONFIGFILE='$CONFIG_PATH'; DRYRUN=''; dryrun_tempfile() { printf '$DIGIT_OUTPUT_BLOCKER/output'; }; source scripts/processors/19-digitremover.sh"
assert_rc_eq 1
assert_contains "Unable to decode potfile candidates for digit removal."

WRITE_FAILURE_DIR="$TMP_DIR/write-failure"
mkdir -p "$WRITE_FAILURE_DIR"
run_case processor_4_write_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CONFIGFILE='$CONFIG_PATH'; DRYRUN=''; dryrun_tempfile() { printf '$WRITE_FAILURE_DIR'; }; printf 'Acme\\n' | (source scripts/processors/4-word.sh)"
assert_rc_eq 1
assert_contains "Unable to write the custom word input."
run_case processor_5_write_failure bash -lc "source '$REPO_ROOT/hash-cracker.sh'; CONFIGFILE='$CONFIG_PATH'; DRYRUN=''; dryrun_tempfile() { printf '$WRITE_FAILURE_DIR'; }; printf 'Acme\\n' | (source scripts/processors/5-word-bruteforce.sh)"
assert_rc_eq 1
assert_contains "Unable to write the custom word input."

printf 'hash:pass123\nhash:\$HEX[616263313233]\n' >"$TMP_DIR/hash-cracker.pot"
run_case processor_19_normal bash -lc "./hash-cracker.sh --job 19"
assert_rc_eq 0
assert_contains "Digit removal / Hybrid processing done"

run_case processor_16_normal bash -lc "./hash-cracker.sh --job 16"
assert_rc_eq 0
assert_contains "Username as Password processing with rules done"

run_case processor_21_normal bash -lc "printf '21\n2\nn\n0\n' | ./hash-cracker.sh"
assert_rc_eq 0
assert_contains "Custom Brute Force Processing Done"

printf 'hash:password\n' >"$TMP_DIR/hash-cracker.pot"

echo "[smoke] session stats distinguish incremental updates from potfile rotation"
INCREMENTAL_HASHCAT="$TMP_DIR/incremental-hashcat"
cat >"$INCREMENTAL_HASHCAT" <<EOF
#!/usr/bin/env bash
printf 'hash:new-password\n' >>"$TMP_DIR/hash-cracker.pot"
EOF
chmod +x "$INCREMENTAL_HASHCAT"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($INCREMENTAL_HASHCAT)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case stats_incremental bash -lc "./hash-cracker.sh --stats-debug --job 1"
assert_rc_eq 0
assert_contains "Stats refresh mode: incremental"

DUPLICATE_HASHCAT="$TMP_DIR/duplicate-hashcat"
cat >"$DUPLICATE_HASHCAT" <<EOF
#!/usr/bin/env bash
printf 'hash:password\n' >>"$TMP_DIR/hash-cracker.pot"
EOF
chmod +x "$DUPLICATE_HASHCAT"
printf 'hash:password\n' >"$TMP_DIR/hash-cracker.pot"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($DUPLICATE_HASHCAT)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case stats_duplicate_plaintext bash -lc "./hash-cracker.sh --stats-debug --job 1"
assert_rc_eq 0
assert_contains "new unique plaintexts: 0"

EMPTY_DELTA_HASHCAT="$TMP_DIR/empty-delta-hashcat"
cat >"$EMPTY_DELTA_HASHCAT" <<EOF
#!/usr/bin/env bash
printf '\n' >>"$TMP_DIR/hash-cracker.pot"
EOF
chmod +x "$EMPTY_DELTA_HASHCAT"
printf 'hash:password\n' >"$TMP_DIR/hash-cracker.pot"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($EMPTY_DELTA_HASHCAT)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case stats_empty_delta bash -lc "./hash-cracker.sh --stats-debug --job 1"
assert_rc_eq 0
assert_contains "Stats refresh mode: full recount"

ZERO_LINE_DELTA_HASHCAT="$TMP_DIR/zero-line-delta-hashcat"
cat >"$ZERO_LINE_DELTA_HASHCAT" <<EOF
#!/usr/bin/env bash
printf 'suffix' >>"$TMP_DIR/hash-cracker.pot"
EOF
chmod +x "$ZERO_LINE_DELTA_HASHCAT"
printf 'hash:password\n' >"$TMP_DIR/hash-cracker.pot"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($ZERO_LINE_DELTA_HASHCAT)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case stats_zero_line_delta bash -lc "./hash-cracker.sh --stats-debug --job 1"
assert_rc_eq 0
assert_contains "Stats refresh mode: full recount"

NO_CACHE_HASHCAT="$TMP_DIR/no-cache-hashcat"
cat >"$NO_CACHE_HASHCAT" <<EOF
#!/usr/bin/env bash
rm -f -- "\${TMPDIR:-/tmp}/hash-cracker-unique."*
printf 'hash:cache-rebuild\n' >>"$TMP_DIR/hash-cracker.pot"
EOF
chmod +x "$NO_CACHE_HASHCAT"
printf 'hash:password\n' >"$TMP_DIR/hash-cracker.pot"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($NO_CACHE_HASHCAT)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case stats_missing_cache bash -lc "./hash-cracker.sh --stats-debug --job 1"
assert_rc_eq 0
assert_contains "Stats refresh mode: full recount (cache missing)"

ROTATING_HASHCAT="$TMP_DIR/rotating-hashcat"
cat >"$ROTATING_HASHCAT" <<EOF
#!/usr/bin/env bash
: >"$TMP_DIR/hash-cracker.pot"
EOF
chmod +x "$ROTATING_HASHCAT"
printf 'hash:before-rotation\n' >"$TMP_DIR/hash-cracker.pot"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($ROTATING_HASHCAT)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case stats_rotated_potfile bash -lc "./hash-cracker.sh --stats-debug --job 1"
assert_rc_eq 0
assert_contains "Refreshing session stats (recounting unique potfile plaintexts"
assert_contains "Stats refresh mode: full recount"

REPLACING_HASHCAT="$TMP_DIR/replacing-hashcat"
REPLACED_STATS_PATH="$TMP_DIR/replaced-stats.json"
cat >"$REPLACING_HASHCAT" <<EOF
#!/usr/bin/env bash
printf 'h1:ccc\nh2:ccc\n' >"$TMP_DIR/replacement.pot"
mv "$TMP_DIR/replacement.pot" "$TMP_DIR/hash-cracker.pot"
EOF
chmod +x "$REPLACING_HASHCAT"
printf 'h1:aaa\nh2:bbb\n' >"$TMP_DIR/hash-cracker.pot"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($REPLACING_HASHCAT)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case stats_same_size_replacement bash -lc "./hash-cracker.sh --stats-debug --stats-export '$REPLACED_STATS_PATH' --job 1"
assert_rc_eq 0
assert_contains "Stats refresh mode: full recount"
if ! grep -Fq '"unique_plaintexts": 1,' "$REPLACED_STATS_PATH"; then
    fail_with_log "stats export kept the unique count of the replaced potfile" "$REPLACED_STATS_PATH"
fi

cat >"$CONFIG_PATH" <<EOF
HASHCAT=($ROTATING_HASHCAT)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
printf 'hash:before-dashboard-rotation\n' >"$TMP_DIR/hash-cracker.pot"
run_case stats_rotation_dashboard bash -lc "printf '1\n99\n0\n' | ./hash-cracker.sh --stats-debug"
assert_rc_eq 0
assert_contains "Session Stats Dashboard"
assert_contains "Session delta"

cat >"$CONFIG_PATH" <<EOF
HASHCAT=($TMP_DIR/fake-hashcat)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
printf 'hash:password\n' >"$TMP_DIR/hash-cracker.pot"

MALFORMED_LOG_DIR="$TMP_DIR/malformed-logs"
mkdir -p "$MALFORMED_LOG_DIR"
printf 'unbracketed history line\n[2020-01-01 00:00:00+0000] ordinary history line\n' \
    >"$MALFORMED_LOG_DIR/session-20200101-000000-1.log"
printf 'control " slash \\ raw\001 tab\t cr\r\n' \
    >>"$MALFORMED_LOG_DIR/session-20200101-000000-1.log"
MALFORMED_EXPORT="$TMP_DIR/malformed-history.json"
run_case malformed_history_export bash -lc "printf '0\n' | SESSION_LOG_DIR='$MALFORMED_LOG_DIR' ./hash-cracker.sh --dry-run --no-session-log --stats-export '$MALFORMED_EXPORT' --stats-export-scope all"
assert_rc_eq 0
if ! python3 - "$MALFORMED_EXPORT" <<'PY'; then
import json
import sys

json.load(open(sys.argv[1], encoding="utf-8"))
PY
    fail_with_log "malformed history export was not valid JSON" "$MALFORMED_EXPORT"
fi
if ! grep -Fq 'unbracketed history line' "$MALFORMED_EXPORT"; then
    fail_with_log "stats export omitted malformed history entries" "$MALFORMED_EXPORT"
fi
if ! grep -Fq 'ordinary history line' "$MALFORMED_EXPORT"; then
    fail_with_log "stats export omitted rotated log entries" "$MALFORMED_EXPORT"
fi
if ! grep -Fq 'control \" slash \\ raw' "$MALFORMED_EXPORT"; then
    fail_with_log "stats export omitted control-character history entries" "$MALFORMED_EXPORT"
fi

restore_config
STATS_EXPORT_TARGET_DIR="$TMP_DIR/stats-export-target"
mkdir -p "$STATS_EXPORT_TARGET_DIR"
run_case stats_export_replace_failure bash -lc "./hash-cracker.sh --job 1 --stats-export '$STATS_EXPORT_TARGET_DIR'"
assert_rc_eq 1
assert_contains "Unable to replace stats export: $STATS_EXPORT_TARGET_DIR"

FINAL_STATS_EXPORT="$TMP_DIR/final-stats-export.json"
FINAL_EXPORT_HASHCAT="$TMP_DIR/final-export-hashcat"
cat >"$FINAL_EXPORT_HASHCAT" <<EOF
#!/usr/bin/env bash
rm -f -- "$FINAL_STATS_EXPORT"
mkdir -p "$FINAL_STATS_EXPORT"
EOF
chmod +x "$FINAL_EXPORT_HASHCAT"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($FINAL_EXPORT_HASHCAT)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case stats_export_final_replace_failure bash -lc "./hash-cracker.sh --job 1 --stats-export '$FINAL_STATS_EXPORT'"
assert_rc_eq 1
assert_contains "Unable to replace stats export: $FINAL_STATS_EXPORT"

rm -rf -- "$FINAL_STATS_EXPORT"
CAMPAIGN_STATS_EXPORT_PATH="$TMP_DIR/stats-export-campaign.json"
run_case campaign_stats_export_plan bash -lc "./hash-cracker.sh --plan 1 --output '$CAMPAIGN_STATS_EXPORT_PATH'"
assert_rc_eq 0
run_case campaign_stats_export_failure bash -lc "./hash-cracker.sh --execute '$CAMPAIGN_STATS_EXPORT_PATH' --stats-export '$FINAL_STATS_EXPORT'"
assert_rc_eq 1
assert_contains "Unable to replace stats export: $FINAL_STATS_EXPORT"

rm -rf -- "$FINAL_STATS_EXPORT"
run_case preset_stats_export_final_replace_failure bash -lc "./hash-cracker.sh --preset quick --stats-export '$FINAL_STATS_EXPORT'"
assert_rc_eq 1
assert_contains "Unable to replace stats export: $FINAL_STATS_EXPORT"

PRESET_INITIAL_EXPORT_DIRECTORY="$TMP_DIR/preset-initial-export-directory"
mkdir -p "$PRESET_INITIAL_EXPORT_DIRECTORY"
run_case preset_stats_export_initial_replace_failure bash -lc "./hash-cracker.sh --preset quick --stats-export '$PRESET_INITIAL_EXPORT_DIRECTORY'"
assert_rc_eq 1
assert_contains "Unable to replace stats export: $PRESET_INITIAL_EXPORT_DIRECTORY"

restore_config
LOG_DIR_BLOCKER="$TMP_DIR/log-dir-blocker"
printf 'not a directory\n' >"$LOG_DIR_BLOCKER"
run_case session_log_directory_failure bash -lc "SESSION_LOG_DIR='$LOG_DIR_BLOCKER' ./hash-cracker.sh --job 1"
assert_rc_eq 0
assert_contains "Unable to create session log directory: $LOG_DIR_BLOCKER"

CUSTOM_LOG_PARENT_BLOCKER="$TMP_DIR/custom-log-parent-blocker"
printf 'not a directory\n' >"$CUSTOM_LOG_PARENT_BLOCKER"
run_case custom_session_log_directory_failure bash -lc "SESSION_STATS_LOGFILE='$CUSTOM_LOG_PARENT_BLOCKER/session.log' ./hash-cracker.sh --job 1"
assert_rc_eq 0
assert_contains "Unable to create session log directory: $CUSTOM_LOG_PARENT_BLOCKER"

APPEND_LOG_DIRECTORY="$TMP_DIR/append-log-directory"
mkdir -p "$APPEND_LOG_DIRECTORY"
run_case session_log_append_failure bash -lc "printf '99\\n0\\n' | SESSION_STATS_LOGFILE='$APPEND_LOG_DIRECTORY' ./hash-cracker.sh --dry-run"
assert_rc_eq 0
assert_contains "Unable to append session stats log: $APPEND_LOG_DIRECTORY"
assert_contains "Session logging"
assert_contains "unavailable"

echo "[smoke] self-test separates optional tools from what a run needs"
MISSING_COMMON_SUBSTR="$TMP_DIR/missing-common-substr"
run_case self_test_optional_tools env COMMON_SUBSTR_BIN="$MISSING_COMMON_SUBSTR" CEWL="$TMP_DIR/missing-cewl" MKPASS_BIN="$TMP_DIR/missing-mkpass" \
    ./hash-cracker.sh --self-test --dry-run
assert_rc_eq 0
assert_contains "Option 10 requires '$MISSING_COMMON_SUBSTR'."
assert_contains "Option 10 (Prefix suffix"
assert_contains "Option 17 requires '$TMP_DIR/missing-mkpass'."
assert_contains "Option 18 requires CeWL executable"
assert_contains "not available. The other options work without it."
assert_contains "Self-test passed with 4 warning(s)."

for SELF_TEST_TARGET in '--preset quick-plus' '--job 11' '--job=18'; do
    # shellcheck disable=SC2086
    run_case self_test_required_tools env COMMON_SUBSTR_BIN="$MISSING_COMMON_SUBSTR" CEWL="$TMP_DIR/missing-cewl" \
        ./hash-cracker.sh --self-test --dry-run $SELF_TEST_TARGET
    assert_rc_eq 1
    assert_contains "): missing dependency"
    assert_contains "Self-test failed: 1 issue(s) found, 2 warning(s)."
done
run_case self_test_unknown_targets ./hash-cracker.sh --self-test --dry-run --preset nothing --job 42
assert_rc_eq 1
assert_contains "Unknown preset: nothing"
assert_contains "Unknown job: 42"

for SELF_TEST_HASHTYPE in ntlm 99998; do
    sed "s/^HASHTYPE=.*/HASHTYPE=$SELF_TEST_HASHTYPE/" "$CONFIG_PATH" >"$TMP_DIR/self-test.conf"
    run_case self_test_hashtype env HASH_CRACKER_CONFIG="$TMP_DIR/self-test.conf" CEWL="$CEWL" ./hash-cracker.sh --self-test --dry-run
    if [ "$SELF_TEST_HASHTYPE" = ntlm ]; then
        assert_rc_eq 1
        assert_contains "HASHTYPE is not a number: ntlm"
    else
        assert_rc_eq 0
        assert_contains "HASHTYPE 99998 is not in the list of hash types."
        assert_contains "Self-test passed with 1 warning(s)."
    fi
done

echo "[smoke] --results counts the hashes and accounts of the current hashlist only"
RESULTS_DIR="$TMP_DIR/results"
mkdir -p "$RESULTS_DIR"
LM_EMPTY=aad3b435b51404eeaad3b435b51404ee
HASH_A=1d863479e1ab3bd62a2bfafa1abaa2dd
HASH_B=167455b569310e09f2adb89607e1fc45
HASH_C=7970d4a67bf3fddee113bd5ecc11e790
printf '%s\n' "CORP\\alice:1100:$LM_EMPTY:$HASH_A:::" "CORP\\bob:1101:$LM_EMPTY:$HASH_A:::" \
    "erin:1102:$LM_EMPTY:$HASH_B:::" "frans:1103:$LM_EMPTY:$HASH_B:::" "WS01\$:1104:$LM_EMPTY:$HASH_C:::" >"$RESULTS_DIR/ntds"
printf '%s\n' "$HASH_A" "$HASH_B" "$HASH_C" >"$RESULTS_DIR/plain"
printf '%s\n' "alice;$HASH_A" "bob;$HASH_A" "erin;$HASH_B" >"$RESULTS_DIR/usernames"
printf '%s\n' "$HASH_A:Welcome:01" '149f739c087e18fdda24ab005a1086bf:other project' >"$RESULTS_DIR/pot"
# Does what Hashcat does: messages between the lines on screen, but not in the output file.
cat >"$RESULTS_DIR/hashcat" <<'EOF'
#!/usr/bin/env bash
username=0 separator=':'
while [ "$#" -gt 1 ]; do
    case "$1" in
        --show | --left) action="$1" ;;
        --username) username=1 ;;
        --separator=*) separator="${1#*=}" ;;
        -p?*) separator="${1#-p}" ;;
        -p | --separator) separator="$2" ;;
        --keep-guessing | -w)
            echo 'This option does not work with --show.'
            exit 255
            ;;
        --potfile-path) potfile="$2" ;;
        -o) output="$2" ;;
        -m) mode="$2" ;;
    esac
    shift
done
if [[ "$separator" == 0x* ]]; then
    printf -v separator '%b' "\\x${separator#0x}"
fi
echo "Failed to parse hashes using the 'pwdump' format."
case "$(head -n 1 "$1")" in
    *:*:*) hash_field=$((mode == 3000 ? 3 : 4)) split=':' ;;
    *) hash_field=$((username + 1)) split="$separator" ;;
esac
awk -F "$split" -v field="$hash_field" -v username="$username" -v action="$action" -v out="$separator" -v mode="$mode" '
    NR == FNR { hash = substr($0, 1, 32); plain[hash] = substr($0, 34); next }
    NF < field { failed = 1; exit }
    {
        hash = $field
        partial = mode == 3000 && length(plain[hash]) == 7
        if (plain[hash] == "" && hash !~ /^aad3b435/) delete plain[hash]
        if (action == "--show" ? !(hash in plain) : (hash in plain) && !partial) next
        # Hashcat does not merge equal LM hashes.
        if (!username && mode != 3000 && seen[hash]++) next
        print (username ? $1 out : "") hash (action == "--show" ? out plain[hash] (partial ? "[notfound]" : "") : "")
    }
    END { exit failed }
' FS=: "$potfile" FS="$split" "$1" >>"$output" || exit 255
EOF
chmod +x "$RESULTS_DIR/hashcat"
# run_results NAME HASHTYPE HASHLIST EXTRA_CONFIG [FLAG...]
run_results_case() {
    local name="$1"
    printf '%s\n' "HASHCAT=($RESULTS_DIR/hashcat)" DEVICE=1 "HASHTYPE=$2" "HASHLIST=$RESULTS_DIR/$3" "POTFILE=$RESULTS_DIR/pot" \
        "WORDLIST=$TMP_DIR/wordlist.txt" "WORDLIST2=$TMP_DIR/wordlist2.txt" "$4" >"$RESULTS_DIR/$name.conf"
    shift 4
    run_case "$name" env HASH_CRACKER_CONFIG="$RESULTS_DIR/$name.conf" ./hash-cracker.sh --results "$@"
}

run_results_case results_ntds 1000 ntds ''
assert_rc_eq 0
assert_contains "Results for $RESULTS_DIR/ntds (1000 NTLM)"
assert_contains "Hashes:    1 of 3 cracked (33.3%)"
assert_contains "Accounts:  2 of 5 cracked (40.0%)"
assert_not_contains "Welcome:01"
assert_not_contains "alice"

run_results_case results_output 1000 ntds '' --output "$RESULTS_DIR/cracked accounts"
assert_rc_eq 0
assert_not_contains "Welcome:01"
assert_contains "The cracked lines, with passwords, are in $RESULTS_DIR/cracked accounts"
if [ "$(cat "$RESULTS_DIR/cracked accounts")" != "CORP\\alice:$HASH_A:Welcome:01"$'\n'"CORP\\bob:$HASH_A:Welcome:01" ] \
    || [[ "$(ls -l "$RESULTS_DIR/cracked accounts")" != -rw-------* ]]; then
    fail_with_log "--results --output did not write a private file with the cracked accounts" "$LAST_LOG"
fi
run_results_case results_output_exists 1000 ntds '' --output "$RESULTS_DIR/cracked accounts"
assert_rc_eq 1
assert_contains "The output file already exists: $RESULTS_DIR/cracked accounts"
run_results_case results_output_unwritable 1000 ntds '' --output "$RESULTS_DIR/no such directory/out"
assert_rc_eq 1
assert_contains "Unable to write the results to $RESULTS_DIR/no such directory/out"

run_results_case results_plain 1000 plain ''
assert_rc_eq 0
assert_contains "Hashes:    1 of 3 cracked (33.3%)"
assert_contains "Accounts:  not counted, because the hashlist has no usernames"

for RESULTS_ARGS in "--separator=';' --username" "--username --separator ';' -w 3" "-p ';' --username" \
    "-p';' --username --keep-guessing" "-p 0x3b --username"; do
    run_results_case results_usernames 0 usernames "HASHCAT_ARGS=($RESULTS_ARGS)"
    assert_rc_eq 0
    assert_contains "Hashes:    1 of 2 cracked (50.0%)"
    assert_contains "Accounts:  2 of 3 cracked (66.7%)"
done

# Type 3000 reads the same dump: two accounts share a half cracked hash, and one has no LM hash.
printf '%s\n' "alice:1100:$HASH_B:$HASH_A:::" "bob:1101:$HASH_B:$HASH_A:::" "carol:1102:$HASH_C:$HASH_A:::" \
    "dave:1103:$LM_EMPTY:$HASH_A:::" >"$RESULTS_DIR/lm"
printf '%s\n' "$HASH_B:PASSWOR" "$HASH_C:SECRET" "$LM_EMPTY:" >"$RESULTS_DIR/lm-pot"
run_results_case results_lm 3000 lm "POTFILE='$RESULTS_DIR/lm-pot'" --output "$RESULTS_DIR/cracked lm"
assert_rc_eq 0
assert_contains "Hashes:    1 of 2 cracked (50.0%)"
assert_contains "Accounts:  1 of 3 cracked (33.3%)"
if [ "$(cat "$RESULTS_DIR/cracked lm")" != "carol:$HASH_C:SECRET" ]; then
    fail_with_log "--results --output wrote LM hashes that are not completely cracked" "$LAST_LOG"
fi

run_results_case results_unreadable 0 usernames 'HASHCAT_ARGS=(--username)'
assert_rc_eq 1
assert_contains "Failed to parse hashes using the 'pwdump' format."
assert_contains "Hashcat cannot compare the hashlist with the potfile."
run_results_case results_missing_hashlist 1000 no-such-list ''
assert_rc_eq 1
assert_contains "HASHLIST missing: $RESULTS_DIR/no-such-list"
run_results_case results_with_job 1000 ntds '' --job 1
assert_rc_eq 1
assert_contains "--results cannot be combined with"
if ls "${TMPDIR:-/tmp}"/hash-cracker-results.* >/dev/null 2>&1; then
    fail_with_log "--results left temporary files behind" "$LAST_LOG"
fi

echo "[smoke] a start from another directory stops, and the configuration is not searched in PATH"
mkdir -p "$TMP_DIR/elsewhere" "$TMP_DIR/path-config" "$TMP_DIR/own-config"
for ELSEWHERE_FLAG in --help --self-test ''; do
    run_case start_elsewhere bash -c "cd '$TMP_DIR/elsewhere' && '$REPO_ROOT/hash-cracker.sh' $ELSEWHERE_FLAG"
    assert_rc_eq 1
    assert_contains "Start hash-cracker from its own directory"
    assert_not_contains "No such file or directory"
done
if [ -n "$(ls -A "$TMP_DIR/elsewhere")" ]; then
    fail_with_log "A start from another directory left files there" "$LAST_LOG"
fi
ln -s "$REPO_ROOT/hash-cracker.sh" "$REPO_ROOT/scripts" "$TMP_DIR/own-config/"
cp "$CONFIG_PATH" "$TMP_DIR/own-config/hash-cracker.conf"
sed "s/^HASHLIST=.*/HASHLIST=from-path/" "$CONFIG_PATH" >"$TMP_DIR/path-config/hash-cracker.conf"
run_case config_not_from_path env -u HASH_CRACKER_CONFIG PATH="$TMP_DIR/path-config:$PATH" \
    bash -c "cd '$TMP_DIR/own-config' && ./hash-cracker.sh --self-test --dry-run"
assert_rc_eq 0
assert_contains "HASHLIST exists: $TMP_DIR/input"
assert_not_contains "from-path"

MISSING_PRESET_COMMON="$TMP_DIR/missing-preset-common"
run_case preset_dependency_failure bash -lc "COMMON_SUBSTR_BIN='$MISSING_PRESET_COMMON' ./hash-cracker.sh --dry-run --preset quick-plus"
assert_rc_eq 1
assert_contains "Preset 'quick-plus' failed before job 11"
assert_contains "Preset 'quick-plus' summary"

echo "[smoke] preset stops and reports processor failure"
FAILING_HASHCAT="$TMP_DIR/failing-hashcat"
cat >"$FAILING_HASHCAT" <<'EOF'
#!/usr/bin/env bash
exit 7
EOF
chmod +x "$FAILING_HASHCAT"
cat >"$CONFIG_PATH" <<EOF
HASHCAT=($FAILING_HASHCAT)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF
run_case preset_failure bash -lc "./hash-cracker.sh --preset quick"
assert_rc_eq 7
assert_contains "Preset 'quick' failed at job 1"
assert_not_contains "Preset 'quick': running job 9"

run_case menu_processor_failure bash -lc "printf '1\n0\n' | ./hash-cracker.sh"
assert_rc_eq 0
assert_contains "Job 1 (Brute force) failed with rc=7"
assert_contains "Not valid, try again"

cat >"$CONFIG_PATH" <<EOF
HASHCAT=($TMP_DIR/fake-hashcat)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF

echo "[smoke] self-test mode runs to completion"
run_case self_test env CEWL="$CEWL" ./hash-cracker.sh --self-test --dry-run
assert_rc_eq 0
assert_contains "Self-test: configuration and dependency checks"
assert_contains "HASHTYPE is known: 1000 NTLM"
assert_contains "Option 17 (Markov-chain passwords generator): OK"
assert_contains "Self-test passed: all checks succeeded."

echo "[smoke] ctrl+c during a running job does not trigger menu spin"
CTRL_LOG="$TMP_DIR/ctrlc.log"
CTRL_FIFO="$TMP_DIR/ctrlc.in"
FAKE_PID_FILE="$TMP_DIR/fake-hashcat.pid"
FAKE_HASHCAT="$TMP_DIR/fake-hashcat.sh"

cat >"$FAKE_HASHCAT" <<EOF
#!/usr/bin/env bash
trap 'exit 130' INT TERM
printf '%s' "\$\$" > "$FAKE_PID_FILE"
sleep 30
EOF
chmod +x "$FAKE_HASHCAT"

cat >"$CONFIG_PATH" <<EOF
HASHCAT=($FAKE_HASHCAT)
DEVICE=1
HASHTYPE=1000
HASHLIST=$TMP_DIR/input
POTFILE=$TMP_DIR/hash-cracker.pot
WORDLIST=$TMP_DIR/wordlist.txt
WORDLIST2=$TMP_DIR/wordlist2.txt
EOF

rm -f "$CTRL_FIFO" "$CTRL_LOG" "$FAKE_PID_FILE"
mkfifo "$CTRL_FIFO"

(
    ./hash-cracker.sh <"$CTRL_FIFO" >"$CTRL_LOG" 2>&1
) &
CTRL_MAIN_PID=$!

exec 3>"$CTRL_FIFO"
printf '4\nsmokectrlc\n' >&3

CTRL_STARTED=0
for _ in $(seq 1 80); do
    if [ -s "$FAKE_PID_FILE" ]; then
        CTRL_STARTED=1
        break
    fi
    sleep 0.05
done

if [ "$CTRL_STARTED" -ne 1 ]; then
    exec 3>&-
    kill -TERM "$CTRL_MAIN_PID" 2>/dev/null || true
    wait "$CTRL_MAIN_PID" 2>/dev/null || true
    fail_with_log "ctrl+c smoke setup failed (job did not start)" "$CTRL_LOG"
fi

CTRL_JOB_PID="$(cat "$FAKE_PID_FILE")"
kill -INT "$CTRL_JOB_PID" 2>/dev/null || true
kill -INT "$CTRL_MAIN_PID" 2>/dev/null || true
exec 3>&-

sleep 1
CTRL_MENU_COUNT="$(grep -c '^0\. Exit$' "$CTRL_LOG" || true)"
if [ "$CTRL_MENU_COUNT" -gt 3 ]; then
    kill -TERM "$CTRL_MAIN_PID" 2>/dev/null || true
    wait "$CTRL_MAIN_PID" 2>/dev/null || true
    fail_with_log "menu appears to spin after ctrl+c (0. Exit count: $CTRL_MENU_COUNT)" "$CTRL_LOG"
fi

kill -TERM "$CTRL_MAIN_PID" 2>/dev/null || true
wait "$CTRL_MAIN_PID" 2>/dev/null || true

restore_config

echo "[smoke] all smoke tests passed"
