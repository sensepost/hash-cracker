#!/bin/bash
# Author: crypt0rr - https://github.com/crypt0rr/

CAMPAIGN_EPHEMERAL_FILES=()
CAMPAIGN_WORKSPACE=''

function init_colors() {
    if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-}" != "dumb" ]; then
        COLOR_RED=$'\033[31m'
        COLOR_GREEN=$'\033[1;32m'
        COLOR_CYAN=$'\033[36m'
        COLOR_RESET=$'\033[0m'
    else
        COLOR_RED=''
        COLOR_GREEN=''
        COLOR_CYAN=''
        COLOR_RESET=''
    fi
}

function status_ok() {
    printf '%b[+] %s%b\n' "$COLOR_GREEN" "$1" "$COLOR_RESET"
}

function status_bad() {
    printf '%b[-] %s%b\n' "$COLOR_RED" "$1" "$COLOR_RESET"
}

function status_error() {
    printf '%b[!] %s%b\n' "$COLOR_RED" "$1" "$COLOR_RESET"
}

function status_heading() {
    printf '%b%s%b\n' "$COLOR_CYAN" "$1" "$COLOR_RESET"
}

function read_prompt() {
    local prompt="$1"
    local variable="$2"
    local failure_message="${3:-Unable to read interactive input.}"
    local response

    if ! read -r -p "$prompt" response; then
        status_error "$failure_message"
        return 1
    fi
    printf -v "$variable" '%s' "$response"
    return 0
}

function banner_center_line() {
    local text="$1"
    local inner_width=91
    local clipped
    local text_len
    local total_pad
    local pad_left
    local pad_right

    clipped="${text:0:$inner_width}"
    text_len=${#clipped}
    total_pad=$((inner_width - text_len))
    pad_left=$((total_pad / 2))
    pad_right=$((total_pad - pad_left))

    printf '│ %*s%s%*s │\n' "$pad_left" '' "$clipped" "$pad_right" ''
}

function release_version_text() {
    printf '%s' 'v6.19.0 "Full Count"'
}

function release_label_text() {
    printf 'hash-cracker %s' "$(release_version_text)"
}

function hash-cracker() {
    local status_text
    local version_text
    local progress_text

    status_text="status: ${BANNER_STATUS:-cracking salted secrets}"
    version_text="$(release_version_text)"
    progress_text="[██████████████████░░░░] 82%"

    cat <<'EOF'

┌─────────────────────────────────────────────────────────────────────────────────────────────┐
│ ██╗  ██╗ █████╗ ███████╗██╗  ██╗     ██████╗██████╗  █████╗  ██████╗██╗  ██╗███████╗██████╗ │
│ ██║  ██║██╔══██╗██╔════╝██║  ██║    ██╔════╝██╔══██╗██╔══██╗██╔════╝██║ ██╔╝██╔════╝██╔══██╗│
│ ███████║███████║███████╗███████║    ██║     ██████╔╝███████║██║     █████╔╝ █████╗  ██████╔╝│
│ ██╔══██║██╔══██║╚════██║██╔══██║    ██║     ██╔══██╗██╔══██║██║     ██╔═██╗ ██╔══╝  ██╔══██╗│
│ ██║  ██║██║  ██║███████║██║  ██║    ╚██████╗██║  ██║██║  ██║╚██████╗██║  ██╗███████╗██║  ██║│
│ ╚═╝  ╚═╝╚═╝  ╚═╝╚══════╝╚═╝  ╚═╝     ╚═════╝╚═╝  ╚═╝╚═╝  ╚═╝ ╚═════╝╚═╝  ╚═╝╚══════╝╚═╝  ╚═╝│
│                                                                                             │
EOF
    banner_center_line "$version_text"
    banner_center_line "$progress_text"
    banner_center_line "$status_text"
    cat <<'EOF'
└─────────────────────────────────────────────────────────────────────────────────────────────┘

EOF
}

function menu_entries() {
    cat <<'EOF'
1|Brute force|scripts/processors/1-bruteforce.sh
2|Light rules|scripts/processors/2-light.sh
3|Heavy rules|scripts/processors/3-heavy.sh
4|Enter specific word/name/company|scripts/processors/4-word.sh
5|Enter specific word/name/company (brute force)|scripts/processors/5-word-bruteforce.sh
6|Hybrid|scripts/processors/6-hybrid.sh
7|Toggle-case|scripts/processors/7-toggle.sh
8|Combinator|scripts/processors/8-combinator.sh
9|Iterate results|scripts/processors/9-iterate.sh
10|Prefix suffix (advise: first run steps above)|scripts/processors/10-prefixsuffix.sh
11|Common substring (advise: first run steps above)|scripts/processors/11-commonsubstring.sh
12|PACK rulegen|scripts/processors/12-pack-rule.sh
13|PACK mask|scripts/processors/13-pack-mask.sh
14|Fingerprint attack|scripts/processors/14-fingerprint.sh
15|Directory of word lists plain and then with OneRuleToRuleThemStill|scripts/processors/15-multiple-wordlists.sh
16|Username iteration (only complete NTDS)|scripts/processors/16-usernameaspassword.sh
17|Markov-chain passwords generator|scripts/processors/17-markov-generator.sh
18|CeWL wordlist generator|scripts/processors/18-cewl.sh
19|Digit remover|scripts/processors/19-digitremover.sh
20|Stacker|scripts/processors/20-stacker.sh
21|Custom brute force|scripts/processors/21-custom-brute-force.sh
22|Directory of word lists plain and then with buka_400k|scripts/processors/22-multiple-wordlists-buka.sh
23|Token Mask|scripts/processors/23-token-mask.sh
EOF
}

function print_job_list() {
    local option_id option_text processor

    while IFS='|' read -r option_id option_text processor; do
        echo "$option_id. $option_text"
    done < <(menu_entries)
    echo "99. Session stats dashboard"
}

function preset_entries() {
    cat <<'EOF'
quick|Quick baseline and iteration coverage|1,9
quick-plus|Quick coverage plus common substring pass|1,9,11
deep|Baseline, iteration, prefix/suffix, substring, and digit-remover coverage|1,9,10,11,19
deep-plus|Extended potfile-driven coverage with prefix/suffix and substring passes|1,9,10,11,14,19,9
EOF
}

function print_preset_list() {
    local preset_name preset_text preset_jobs

    while IFS='|' read -r preset_name preset_text preset_jobs; do
        printf '%s - %s (jobs: %s)\n' "$preset_name" "$preset_text" "$preset_jobs"
    done < <(preset_entries)
}

function run_early_list_mode() {
    local arg

    for arg in "$@"; do
        case "$arg" in
            --list-jobs)
                print_job_list
                exit 0
                ;;
            --list-presets)
                print_preset_list
                exit 0
                ;;
        esac
    done
}

function get_preset_jobs() {
    local selected="$1"
    local preset_name preset_text preset_jobs

    while IFS='|' read -r preset_name preset_text preset_jobs; do
        if [[ "$selected" == "$preset_name" ]]; then
            printf '%s' "$preset_jobs"
            return 0
        fi
    done < <(preset_entries)

    return 1
}

function job_text_by_id() {
    local selected="$1"
    local option_id option_text processor

    while IFS='|' read -r option_id option_text processor; do
        if [[ "$selected" == "$option_id" ]]; then
            printf '%s' "$option_text"
            return 0
        fi
    done < <(menu_entries)

    return 1
}

function processor_path_by_id() {
    local selected="$1"
    local option_id option_text processor

    while IFS='|' read -r option_id option_text processor; do
        if [[ "$selected" == "$option_id" ]]; then
            printf '%s' "$processor"
            return 0
        fi
    done < <(menu_entries)

    return 1
}

function current_epoch_seconds() {
    date '+%s'
}

function temporary_path() {
    local name="$1"
    local tmp_dir="${TMPDIR:-/tmp}"

    tmp_dir="${tmp_dir%/}"
    if [ -z "$tmp_dir" ]; then
        tmp_dir='/'
    fi

    if [ "$tmp_dir" = '/' ]; then
        printf '/%s' "$name"
    else
        printf '%s/%s' "$tmp_dir" "$name"
    fi
}

function temporary_file_template() {
    local tag="${1:-tmp}"

    temporary_path "hash-cracker-${tag}.XXXXXX"
}

function format_duration() {
    local seconds="$1"
    local hours
    local minutes
    local remainder

    if [ -z "$seconds" ] || [ "$seconds" -lt 0 ]; then
        seconds=0
    fi

    hours=$((seconds / 3600))
    remainder=$((seconds % 3600))
    minutes=$((remainder / 60))
    seconds=$((remainder % 60))

    printf '%02d:%02d:%02d' "$hours" "$minutes" "$seconds"
}

function print_job_timing_result() {
    local job_id="$1"
    local job_text="$2"
    local rc="$3"
    local duration="$4"

    if [ "$rc" -eq 0 ]; then
        status_ok "Job $job_id ($job_text) completed in $duration"
    else
        status_error "Job $job_id ($job_text) failed with rc=$rc after $duration"
    fi
}

function print_preset_summary() {
    local preset_name="$1"
    local planned="$2"
    local completed="$3"
    local failed="$4"
    local total_duration="$5"
    local rows="$6"
    local job_id
    local job_text
    local result
    local rc
    local duration

    echo
    status_heading "Preset '$preset_name' summary"
    printf '+--------+------------------------------------------------+---------+------+----------+\n'
    printf '| %-6s | %-46s | %-7s | %-4s | %-8s |\n' "Job" "Name" "Result" "RC" "Duration"
    printf '+--------+------------------------------------------------+---------+------+----------+\n'
    while IFS='|' read -r job_id job_text result rc duration; do
        [ -z "$job_id" ] && continue
        printf '| %-6s | %-46.46s | %-7s | %-4s | %-8s |\n' "$job_id" "$job_text" "$result" "$rc" "$duration"
    done <<<"$rows"
    printf '+--------+------------------------------------------------+---------+------+----------+\n'
    printf 'Preset: %s | planned: %s | completed: %s | failed: %s | duration: %s\n' \
        "$preset_name" "$planned" "$completed" "$failed" "$total_duration"
    echo
}

function preset_job_supported() {
    case "$1" in
        1 | 9 | 10 | 11 | 12 | 13 | 14 | 16 | 19) return 0 ;;
        *) return 1 ;;
    esac
}

function dependency_fail() {
    status_error "$1"
    printf '%b    Fix: %s%b\n' "$COLOR_RED" "$2" "$COLOR_RESET"
    return 1
}

function processor_select_wordlist_mode() {
    local mode="${1:-}"

    case "$mode" in
        [Ss]) source scripts/selectors/wordlist.sh ;;
        [Mm]) source scripts/selectors/multiple-wordlist.sh ;;
        *)
            status_error "Invalid wordlist mode '$mode'. Choose S or M."
            return 1
            ;;
    esac
}

# Fail when a helper program is missing, or when this computer cannot run it.
function check_helper_program() {
    local option="$1" helper="$2" variable="$3"
    local fix="restore the bundled file, or set $variable to an executable for this computer."
    local status=0

    if [ ! -x "$helper" ]; then
        dependency_fail "Option $option requires '$helper'." "$fix"
        return 1
    fi
    if dry_run_enabled; then
        return 0
    fi
    # From 126 the program did not run: it is for another processor, or the system stopped it.
    "$helper" -h </dev/null >/dev/null 2>&1 || status=$?
    if [ "$status" -ge 126 ]; then
        dependency_fail \
            "Option $option requires '$helper', but it does not start on this computer ($(uname -s) $(uname -m))." \
            "$fix"
        return 1
    fi
}

# Print the hash types that a Hashcat knows as "MODE | NAME". Fail when it does not list any.
function hashcat_hash_types() {
    # Hashcat 7 and newer list the hash types after -hh only, older versions also after -h.
    LC_ALL=C "$1" -hh </dev/null 2>/dev/null | awk -F ' [|] ' '
        /^- \[/ { in_types = (tolower($0) ~ /hash modes/); next }
        in_types && $1 ~ /^ *[0-9]+ *$/ && NF > 1 {
            sub(/ +$/, "", $2)
            printf "%7d | %s\n", $1, $2
            found = 1
        }
        END { exit !found }
    '
}

# Print the mode and name of one hash type, or nothing. Reads the list from standard input.
function hash_type_display() {
    awk -F ' [|] ' -v mode="$1" '$1 + 0 == mode { print mode " " $2; exit }'
}

function check_token_mask_dependency() {
    local optional="${1:-false}"
    local hashcat_help unavailable
    local fix='set HASHCAT in the selected config to an executable that lists Token Mask (-a 13).'

    if dry_run_enabled; then
        if [ "$optional" = true ]; then
            status_heading 'Option 23 (Token Mask): capability check skipped (dry-run mode).'
        fi
        return 0
    fi

    unavailable="Unable to inspect Hashcat help for Token Mask: $HASHCAT_BIN"
    if hashcat_help=$(LC_ALL=C "$HASHCAT_BIN" --help 2>&1); then
        if awk '
            /^[[:space:]]*- \[ Attack Modes \] -/ { in_modes = 1; next }
            /^[[:space:]]*- \[/ { in_modes = 0 }
            in_modes && /^[[:space:]]*[0-9]+[[:space:]]*\|/ { has_modes = 1 }
            in_modes && /^[[:space:]]*13[[:space:]]*\|[[:space:]]*Token Mask([[:space:],]|$)/ { found = 1 }
            END { exit (found ? 0 : (has_modes ? 1 : 2)) }
        ' <<<"$hashcat_help"; then
            if [ "$optional" = true ]; then
                status_ok 'Option 23 (Token Mask): available.'
            fi
            return 0
        elif [ "$?" -eq 1 ]; then
            unavailable="The configured Hashcat does not support Token Mask (-a 13): $HASHCAT_BIN"
        fi
    fi

    if [ "$optional" = true ]; then
        status_heading "Option 23 (Token Mask): optional capability unavailable. $unavailable"
        status_heading "    To enable: $fix"
        return 0
    fi
    dependency_fail "$unavailable" "$fix"
}

function check_job_dependencies() {
    local selected="$1"
    local statsgen
    local maskgen
    local rulegen

    case "$selected" in
        9 | 10 | 11 | 12 | 13 | 14 | 17 | 19)
            if [ "$DRYRUN" != ' ' ] && ! command -v python3 >/dev/null 2>&1; then
                dependency_fail \
                    "Option $selected requires 'python3'." \
                    "install python3 and ensure 'python3' is in PATH."
                return 1
            fi
            ;;
    esac

    case "$selected" in
        10 | 11)
            check_helper_program "$selected" "$COMMON_SUBSTR_BIN" COMMON_SUBSTR_BIN || return 1
            ;;
        12)
            rulegen='scripts/extensions/pack/rulegen.py'
            if [ ! -f "$rulegen" ]; then
                dependency_fail \
                    "Option 12 requires '$rulegen'." \
                    "restore the bundled PACK files under scripts/extensions/."
                return 1
            fi
            if [ "$DRYRUN" != ' ' ] && ! python3 -c 'import enchant' >/dev/null 2>&1; then
                dependency_fail \
                    "Option 12 requires Python package 'pyenchant'." \
                    "install with 'python3 -m pip install pyenchant==3.3.0' and ensure enchant dictionaries are available."
                return 1
            fi
            ;;
        13)
            statsgen='scripts/extensions/pack/statsgen.py'
            maskgen='scripts/extensions/pack/maskgen.py'
            if [ ! -f "$statsgen" ] || [ ! -f "$maskgen" ]; then
                dependency_fail \
                    "Option 13 requires PACK files '$statsgen' and '$maskgen'." \
                    "restore the bundled PACK files under scripts/extensions/."
                return 1
            fi
            ;;
        17)
            check_helper_program 17 "$MKPASS_BIN" MKPASS_BIN || return 1
            ;;
        18)
            if [ -z "$CEWL" ] || [ ! -x "$CEWL" ]; then
                dependency_fail \
                    "Option 18 requires CeWL executable." \
                    "install CeWL (e.g. 'brew install cewl' or 'sudo apt install cewl') or provide executable at scripts/extensions/cewl/cewl.rb."
                return 1
            fi
            ;;
        23)
            check_token_mask_dependency || return 1
            ;;
    esac

    return 0
}

function run_processor() {
    local selected="$1"
    local option_id option_text processor
    local selected_processor=""
    local rc

    while IFS='|' read -r option_id option_text processor; do
        if [[ "$selected" == "$option_id" ]]; then
            selected_processor="$processor"
            break
        fi
    done < <(menu_entries)

    if [[ -z "$selected_processor" ]]; then
        return 1
    fi

    (
        HASHCAT_FAILURE=0
        PROCESSOR_FAILURE=0
        START="$selected"
        set -o pipefail
        # shellcheck source=/dev/null
        source "$selected_processor"
        rc=$?
        if [ "$rc" -ne 0 ]; then
            exit "$rc"
        fi
        if [ "$PROCESSOR_FAILURE" -ne 0 ]; then
            exit "$PROCESSOR_FAILURE"
        fi
        if [ "$HASHCAT_FAILURE" -ne 0 ]; then
            exit "$HASHCAT_FAILURE"
        fi
    )
    rc=$?
    if [ -n "${CAMPAIGN_INTERRUPT_MARKER:-}" ] && [ -f "$CAMPAIGN_INTERRUPT_MARKER" ]; then
        if [ "$rc" -ne 0 ] && [ "$rc" -ne 130 ]; then
            return "$rc"
        fi
        return 130
    fi
    return "$rc"
}

function campaign_record_command() {
    local command_line="$1"
    shift
    if ! python3 - "$CAMPAIGN_CURRENT_STEP" "$command_line" "$@" >>"$CAMPAIGN_COMMAND_FILE" <<'PY'; then
import json
import sys

print(json.dumps({"step_id": sys.argv[1], "preview": sys.argv[2], "argv": sys.argv[3:]}))
PY
        status_error "Unable to record campaign command arguments."
        return 1
    fi
    return 0
}

function campaign_register_ephemeral() {
    local path

    for path in "$@"; do
        if [ -n "$path" ]; then
            CAMPAIGN_EPHEMERAL_FILES+=("$path")
        fi
    done
}

function campaign_command_start() {
    local result

    if [ "${CAMPAIGN_MODE:-}" != 'execute' ]; then
        return 0
    fi
    if [ -z "${CAMPAIGN_MANIFEST:-}" ]; then
        status_error "Campaign command checkpoint is missing its manifest path."
        return 1
    fi

    if ! result="$(python3 scripts/campaign.py command-start \
        --manifest "$CAMPAIGN_MANIFEST" \
        --index "$CAMPAIGN_STEP_INDEX" \
        --step-id "$CAMPAIGN_STEP_ID" \
        --command-index "$CAMPAIGN_COMMAND_INDEX")"; then
        status_error "Unable to checkpoint campaign command $CAMPAIGN_COMMAND_INDEX."
        return 1
    fi

    IFS=$'\t' read -r CAMPAIGN_COMMAND_STATE CAMPAIGN_SESSION_NAME \
        CAMPAIGN_RESTORE_FILE CAMPAIGN_RESTORE CAMPAIGN_COMMAND_ARGS_FILE <<<"$result"
    CAMPAIGN_COMMAND_INDEX=$((CAMPAIGN_COMMAND_INDEX + 1))
    return 0
}

function campaign_command_record() {
    local command_index="$1"
    local preview="$2"
    shift 2
    local argv_file

    if [ "${CAMPAIGN_MODE:-}" != 'execute' ]; then
        return 0
    fi
    if ! argv_file=$(mktemp "$(temporary_file_template campaign-argv)"); then
        status_error "Unable to allocate campaign command argument storage."
        return 1
    fi
    campaign_register_ephemeral "$argv_file"
    if ! printf '%s\0' "$@" >"$argv_file"; then
        rm -f -- "$argv_file"
        status_error "Unable to stage campaign command arguments."
        return 1
    fi
    if ! python3 scripts/campaign.py command-record \
        --manifest "$CAMPAIGN_MANIFEST" \
        --index "$CAMPAIGN_STEP_INDEX" \
        --step-id "$CAMPAIGN_STEP_ID" \
        --command-index "$command_index" \
        --preview "$preview" \
        --argv-file "$argv_file"; then
        rm -f -- "$argv_file"
        status_error "Unable to persist campaign command $command_index arguments."
        return 1
    fi
    rm -f -- "$argv_file"
    return 0
}

function campaign_command_preserve_inputs() {
    local path
    local -a preserve_args=()

    if [ "${CAMPAIGN_MODE:-}" != 'execute' ]; then
        return 0
    fi
    for path in "$@"; do
        if [ -n "$path" ]; then
            CAMPAIGN_PRESERVED_PATHS+=("$path")
            preserve_args+=(--path "$path")
        fi
    done
    if [ "${#preserve_args[@]}" -eq 0 ]; then
        return 0
    fi
    if ! python3 scripts/campaign.py command-preserve \
        --manifest "$CAMPAIGN_MANIFEST" \
        --index "$CAMPAIGN_STEP_INDEX" \
        --step-id "$CAMPAIGN_STEP_ID" \
        --command-index "$CAMPAIGN_ACTIVE_COMMAND_INDEX" \
        "${preserve_args[@]}"; then
        status_error "Unable to preserve campaign command inputs."
        return 1
    fi
    return 0
}

function campaign_command_finish() {
    local command_index="$1"
    local rc="$2"
    local duration="$3"
    local state='failed'

    CAMPAIGN_NATIVE_PAUSED=0
    if [ "${CAMPAIGN_MODE:-}" != 'execute' ]; then
        return 0
    fi
    if [ "$rc" -eq 0 ] || [ "$rc" -eq 1 ]; then
        state='completed'
    elif [[ "$rc" == [2-5] ]] && [ -f "${CAMPAIGN_RESTORE_FILE:-}" ]; then
        # Hashcat stopped early: quit (2), checkpoint (3), runtime limit (4), or finish (5).
        state='interrupted'
        CAMPAIGN_NATIVE_PAUSED=1
    fi
    if ! python3 scripts/campaign.py command-finish \
        --manifest "$CAMPAIGN_MANIFEST" \
        --index "$CAMPAIGN_STEP_INDEX" \
        --step-id "$CAMPAIGN_STEP_ID" \
        --command-index "$command_index" \
        --state "$state" \
        --exit-code "$rc" \
        --duration "$duration"; then
        status_error "Unable to persist campaign command $command_index state."
        return 1
    fi
    return 0
}

function campaign_jobs_for_source() {
    local source="$1"

    if [[ "$source" =~ ^[0-9]+$ ]]; then
        if ! preset_job_supported "$source"; then
            status_error "Campaign job '$source' requires interactive input or is unsupported." >&2
            status_heading "Campaigns support non-interactive jobs 1, 9, 10, 11, 12, 13, 14, 16, and 19." >&2
            return 1
        fi
        printf '%s' "$source"
        return 0
    fi

    if ! get_preset_jobs "$source"; then
        status_error "Invalid campaign preset: $source" >&2
        status_heading "Use --list-presets to see available campaign sources." >&2
        return 1
    fi
}

function campaign_artifact_paths() {
    printf '%s\n' \
        "$HASHCAT_BIN" \
        hash-cracker.sh \
        scripts/parameters.sh \
        scripts/campaign.py \
        scripts/plaintexts.py \
        scripts/linux.sh \
        scripts/mac.sh \
        scripts/runtime-overrides.sh \
        scripts/extensions/hashtypes
    find scripts/processors scripts/selectors scripts/rules \
        scripts/extensions/pack \
        -type f \( -name '*.sh' -o -name '*.config' -o -name '*.py' -o -name '*.rule' \) -print 2>/dev/null | LC_ALL=C sort
    # Only helpers of jobs that campaigns support. Jobs 17 and 18 have their own.
    if [ -f "${COMMON_SUBSTR_BIN:-}" ]; then
        printf '%s\n' "$COMMON_SUBSTR_BIN"
    fi
}

function campaign_artifact_args() {
    local artifact

    CAMPAIGN_ARTIFACT_ARGS=()
    while IFS= read -r artifact; do
        if [ -n "$artifact" ]; then
            CAMPAIGN_ARTIFACT_ARGS+=(--artifact "$artifact")
        fi
    done < <(campaign_artifact_paths)
}

# The settings that a plan records, and that must be the same to run it.
function campaign_settings_args() {
    local arg

    CAMPAIGN_SETTINGS_ARGS=(
        --release "$(release_version_text)"
        --config "$CONFIGFILE"
        --hashlist "$HASHLIST"
        --potfile "$POTFILE"
        --wordlist "$WORDLIST"
        --wordlist2 "$WORDLIST2"
        --hashcat "$HASHCAT_BIN"
        --hashtype "$HASHTYPE"
        --machine "$MACHINE"
        --kernel="$KERNEL"
        --loopback="$LOOPBACK"
        --hwmon="$HWMON"
        --showcracked="$SHOWCRACKED"
        --fingerprint-segment-max "${FINGERPRINT_SEGMENT_MAX-8}"
        --mask-speed "$MASK_SPEED"
        --mask-seconds "$MASK_SECONDS"
    )
    for arg in "${HASHCAT_ARGS[@]}"; do
        CAMPAIGN_SETTINGS_ARGS+=("--hashcat-arg=$arg")
    done
}

function run_campaign_plan() {
    local source="$1"
    local output="$2"
    local jobs
    local step_file
    local command_file
    local job_id
    local job_text
    local processor
    local step_id
    local index=1
    local rc
    local kind='preset'
    local -a job_ids
    local -a campaign_args

    if ! campaign_acquire_lock "$output"; then
        return 1
    fi
    # Check before planning: processors clean up their workspace paths on exit,
    # which would delete the saved inputs of a campaign already stored here.
    if ! python3 scripts/campaign.py require-new-output --output "$output"; then
        return 1
    fi

    if [[ "$source" =~ ^[0-9]+$ ]]; then
        kind='job'
    fi
    if ! jobs="$(campaign_jobs_for_source "$source")"; then
        return 1
    fi

    if ! step_file=$(mktemp "$(temporary_file_template campaign-steps)"); then
        status_error "Unable to allocate campaign planning state."
        return 1
    fi
    if ! command_file=$(mktemp "$(temporary_file_template campaign-commands)"); then
        rm -f -- "$step_file"
        status_error "Unable to allocate campaign command state."
        return 1
    fi
    campaign_register_ephemeral "$step_file" "$command_file"
    : >"$command_file"
    CAMPAIGN_MODE='plan'
    CAMPAIGN_COMMAND_FILE="$command_file"
    if ! init_campaign_workspace "$output"; then
        rm -f -- "$step_file" "$command_file"
        return 1
    fi
    status_heading "Planning campaign '$source' (jobs: $jobs)"

    IFS=',' read -ra job_ids <<<"$jobs"
    for job_id in "${job_ids[@]}"; do
        if ! job_text="$(job_text_by_id "$job_id")" || ! processor="$(processor_path_by_id "$job_id")"; then
            status_error "Campaign source '$source' contains unknown job: $job_id"
            rm -f -- "$step_file" "$command_file"
            return 1
        fi

        step_id=$(printf 'step-%03d-job-%s' "$index" "$job_id")
        printf '%s\t%s\t%s\t%s\n' "$step_id" "$job_id" "$job_text" "$processor" >>"$step_file"
        CAMPAIGN_CURRENT_STEP="$step_id"
        if ! check_job_dependencies "$job_id"; then
            status_error "Campaign '$source' cannot plan job $job_id ($job_text)."
            rm -f -- "$step_file" "$command_file"
            return 1
        fi
        CAMPAIGN_TEMP_INDEX=0
        run_processor "$job_id"
        rc=$?
        if [ "$rc" -ne 0 ]; then
            status_error "Campaign '$source' failed to plan job $job_id ($job_text)."
            rm -f -- "$step_file" "$command_file"
            return "$rc"
        fi
        index=$((index + 1))
    done

    campaign_artifact_args
    campaign_settings_args
    campaign_args=(
        python3 scripts/campaign.py create
        --output "$output"
        --workspace "$CAMPAIGN_WORKSPACE"
        --name "$source"
        --kind "$kind"
        --steps-file "$step_file"
        --commands-file "$command_file"
        "${CAMPAIGN_SETTINGS_ARGS[@]}"
        "${CAMPAIGN_ARTIFACT_ARGS[@]}"
    )
    "${campaign_args[@]}"
    rc=$?
    rm -f -- "$step_file" "$command_file"
    if [ "$rc" -eq 0 ]; then
        status_ok "Campaign plan ready: $output"
    fi
    return "$rc"
}

function run_campaign_execute() {
    local manifest="$1"
    local action="$2"
    local next_line
    local next_rc
    local index
    local step_id
    local job_id
    local job_text
    local command_file
    local interrupt_marker
    local start_time
    local duration
    local rc
    local state
    local update_rc
    local session_stats_line
    local campaign_workspace
    local -a campaign_args

    if [ ! -f "$manifest" ]; then
        status_error "Campaign manifest not found: $manifest"
        return 1
    fi
    if ! campaign_acquire_lock "$manifest"; then
        return 1
    fi
    if ! validate_stats_export_path; then
        return 1
    fi
    # Before validation, so an update or a changed input cannot keep plaintext
    # files of completed steps on disk.
    if ! python3 scripts/campaign.py cleanup --manifest "$manifest"; then
        return 1
    fi
    campaign_artifact_args
    campaign_settings_args
    campaign_args=(
        python3 scripts/campaign.py validate
        --manifest "$manifest"
        "${CAMPAIGN_SETTINGS_ARGS[@]}"
        "${CAMPAIGN_ARTIFACT_ARGS[@]}"
    )
    if ! "${campaign_args[@]}"; then
        return 1
    fi

    CAMPAIGN_WORKSPACE=''
    if ! campaign_workspace="$(python3 scripts/campaign.py workspace --manifest "$manifest")"; then
        status_error "Unable to resolve the campaign artifact workspace."
        return 1
    fi
    if [ -n "$campaign_workspace" ]; then
        if ! ensure_private_directory "$campaign_workspace"; then
            status_error "Unable to secure the campaign artifact workspace: $campaign_workspace"
            return 1
        fi
        CAMPAIGN_WORKSPACE="$campaign_workspace"
    fi

    status_heading "$action campaign: $manifest"
    while true; do
        next_line="$(python3 scripts/campaign.py next --manifest "$manifest")"
        next_rc=$?
        if [ "$next_rc" -eq 2 ]; then
            status_ok "Campaign has no incomplete steps: $manifest"
            return 0
        fi
        if [ "$next_rc" -ne 0 ]; then
            status_error "Unable to read the next campaign step."
            return "$next_rc"
        fi

        IFS='|' read -r index step_id job_id job_text <<<"$next_line"
        status_heading "Campaign step $step_id: job $job_id ($job_text)"
        if ! python3 scripts/campaign.py mark-running \
            --manifest "$manifest" \
            --index "$index" \
            --step-id "$step_id"; then
            return 1
        fi

        if ! command_file=$(mktemp "$(temporary_file_template campaign-executed)"); then
            status_error "Unable to allocate campaign execution state."
            return 1
        fi
        interrupt_marker="${command_file}.interrupt"
        campaign_register_ephemeral "$command_file" "$interrupt_marker"
        : >"$command_file"
        rm -f -- "$interrupt_marker"
        # shellcheck disable=SC2034
        CAMPAIGN_MODE='execute'
        CAMPAIGN_CURRENT_STEP="$step_id"
        CAMPAIGN_MANIFEST="$manifest"
        CAMPAIGN_STEP_INDEX="$index"
        CAMPAIGN_STEP_ID="$step_id"
        CAMPAIGN_COMMAND_INDEX=0
        CAMPAIGN_TEMP_INDEX=0
        CAMPAIGN_ACTIVE_COMMAND_INDEX=-1
        CAMPAIGN_PRESERVED_PATHS=()
        CAMPAIGN_COMMAND_FILE="$command_file"
        CAMPAIGN_INTERRUPT_MARKER="$interrupt_marker"
        start_time=$(current_epoch_seconds)

        if ! check_job_dependencies "$job_id"; then
            rc=1
        else
            run_processor "$job_id"
            rc=$?
        fi
        duration=$(($(current_epoch_seconds) - start_time))
        if [ "$rc" -eq 0 ]; then
            state='completed'
        elif [ "$rc" -eq 130 ]; then
            state='interrupted'
        else
            state='failed'
        fi

        python3 scripts/campaign.py update \
            --manifest "$manifest" \
            --index "$index" \
            --step-id "$step_id" \
            --state "$state" \
            --exit-code "$rc" \
            --duration "$duration" \
            --commands-file "$command_file"
        update_rc=$?
        rm -f -- "$command_file" "$interrupt_marker"
        if [ "$update_rc" -ne 0 ]; then
            return "$update_rc"
        fi

        refresh_session_stats
        session_stats_line=$(build_session_stats_line)
        log_session_stats_line "$session_stats_line"
        if ! export_session_stats_json; then
            return 1
        fi

        if [ "$rc" -ne 0 ]; then
            status_error "Campaign '$manifest' stopped at $step_id with rc=$rc."
            return "$rc"
        fi
    done
}

# Refuse options that hash-cracker sets itself, and modes in which Hashcat ends
# successfully without cracking.
function validate_hashcat_args() {
    local arg
    local name
    local option

    for arg in "$@"; do
        if [ -z "$arg" ]; then
            status_error "HASHCAT_ARGS contains an empty element."
            return 1
        fi
        name="${arg%%=*}"
        if [[ "$name" == -*[[:space:]]* ]]; then
            status_error "HASHCAT_ARGS contains '$arg' as one option. Write options and values separately, for example HASHCAT_ARGS=(--username -w 3)."
            return 1
        fi
        # Hashcat also accepts the start of a long option.
        for option in --session --restore --restore-file-path --restore-disable \
            --restore-position --potfile-path --potfile-disable --hash-type --attack-mode --backend-devices \
            --benchmark --speed-only --progress-only --keyspace --total-candidates \
            --left --show --stdout --identify --hash-info --example-hashes \
            --backend-info --help --version; do
            if [[ "$name" == -[abdhmHIV]* ]] || [[ "$name" == --* && "$option" == "$name"* ]]; then
                status_error "HASHCAT_ARGS cannot contain '$arg': it conflicts with the options that hash-cracker uses."
                return 1
            fi
        done
    done
}

# Use this after every read of the configuration.
function check_optional_settings() {
    if [ -z "${HASHCAT_ARGS[*]}" ]; then
        HASHCAT_ARGS=()
    fi
    validate_hashcat_args "${HASHCAT_ARGS[@]}" || return 1
    MASK_SPEED=$(normalize_bounded_positive_decimal "${MASK_SPEED-14000000000}" 1000000000000000 MASK_SPEED) || return 1
    MASK_SECONDS=$(normalize_bounded_positive_decimal "${MASK_SECONDS-1000}" 31536000 MASK_SECONDS) || return 1
}

function hashcat_base() {
    local -a hashcat_args=()
    local -a processor_args=()
    local arg

    if [ -n "$KERNEL" ] && [ "$KERNEL" != ' ' ]; then
        hashcat_args+=("$KERNEL")
    fi
    hashcat_args+=(--bitmap-max=24)
    if [ -n "$HWMON" ] && [ "$HWMON" != ' ' ]; then
        hashcat_args+=("$HWMON")
    fi
    case "$SHOWCRACKED" in
        '' | ' ') ;;
        '-o /dev/null') hashcat_args+=(-o /dev/null) ;;
        *) hashcat_args+=("$SHOWCRACKED") ;;
    esac
    if [ "${#HASHCAT_ARGS[@]}" -gt 0 ]; then
        hashcat_args+=("${HASHCAT_ARGS[@]}")
    fi
    # An extra option without its value takes the next argument. With -d that is
    # an error, but with the potfile path Hashcat would silently use another potfile.
    hashcat_args+=(-d "$DEVICE" "--potfile-path=$POTFILE" "-m$HASHTYPE" "$HASHLIST")

    for arg in "$@"; do
        if [ -n "$arg" ] && [ "$arg" != ' ' ]; then
            processor_args+=("$arg")
        fi
    done

    "$HASHCAT" "${hashcat_args[@]}" "${processor_args[@]}"
}

function processor_run() {
    local rc

    "$@"
    rc=$?
    if [ "$rc" -ne 0 ]; then
        # shellcheck disable=SC2034
        PROCESSOR_FAILURE="$rc"
    fi
    return "$rc"
}

function processor_require_file() {
    local path="$1"
    local label="${2:-Processor output}"

    if [ ! -f "$path" ]; then
        status_error "$label was not created: $path"
        # shellcheck disable=SC2034
        PROCESSOR_FAILURE=1
        return 1
    fi
    return 0
}

# Hashcat rejects empty combinator, rule, and mask files. Call this before
# registering campaign inputs, because a resume reuses registered files as they are.
function processor_require_candidates() {
    local path="$1"
    local label="$2"

    processor_require_file "$path" "$label" || return 1
    if ! LC_ALL=C grep -q . -- "$path"; then
        status_error "$label is empty: there are not enough cracked plaintexts for this job yet. Crack more hashes, then run it again."
        # shellcheck disable=SC2034
        PROCESSOR_FAILURE=1
        return 1
    fi
    return 0
}

function campaign_reuse_preserved_inputs() {
    local path
    local state
    local -a input_args=()

    CAMPAIGN_INPUT_REUSE_ERROR=0
    if [ "${CAMPAIGN_MODE:-}" != 'execute' ]; then
        return 1
    fi
    for path in "$@"; do
        input_args+=(--path "$path")
    done
    if ! state=$(python3 scripts/campaign.py inputs-state \
        --manifest "$CAMPAIGN_MANIFEST" --index "$CAMPAIGN_STEP_INDEX" \
        --step-id "$CAMPAIGN_STEP_ID" "${input_args[@]}"); then
        status_error "Unable to verify preserved campaign inputs."
        # shellcheck disable=SC2034
        CAMPAIGN_INPUT_REUSE_ERROR=1
        return 2
    fi
    if [ "$state" = 'fresh' ]; then
        return 1
    fi
    if [ "$state" != 'reuse' ]; then
        status_error "Invalid campaign input state."
        # shellcheck disable=SC2034
        CAMPAIGN_INPUT_REUSE_ERROR=1
        return 2
    fi
    status_heading "Reusing preserved campaign input(s) for the interrupted command."
    return 0
}

function campaign_register_generated_inputs() {
    local path
    local -a input_args=()
    if [ "${CAMPAIGN_MODE:-}" != 'execute' ] || dry_run_enabled; then
        return 0
    fi
    for path in "$@"; do
        input_args+=(--path "$path")
    done
    if ! python3 scripts/campaign.py inputs-register \
        --manifest "$CAMPAIGN_MANIFEST" --index "$CAMPAIGN_STEP_INDEX" \
        --step-id "$CAMPAIGN_STEP_ID" "${input_args[@]}"; then
        status_error "Unable to register generated campaign inputs."
        return 1
    fi
}

function processor_extract_plaintexts() {
    local path="$1"
    local kind="${2:-potfile}"

    # Callers pipe stdout, so messages must go to stderr.
    if [ -f "$path" ] && [ ! -s "$path" ]; then
        if [ "$kind" = 'potfile' ]; then
            status_error "No cracked plaintexts available yet; run a wordlist or brute-force job first. The potfile is empty: $path" >&2
        else
            status_error "The $kind is empty: $path" >&2
        fi
        return 1
    fi
    python3 scripts/plaintexts.py --skip-unrepresentable-hex \
        --input-kind "$kind" "$path"
}

function processor_bootstrap() {
    HASHCAT_ARGS=()
    # shellcheck source=/dev/null
    source "$CONFIGFILE"
    check_optional_settings || exit 1
    source scripts/runtime-overrides.sh
}

function processor_cleanup() {
    local path
    for path in "$@"; do
        if [ -n "$path" ]; then
            if campaign_path_preserved "$path"; then
                continue
            fi
            rm -f -- "$path" 2>/dev/null || true
        fi
    done
}

function campaign_path_preserved() {
    local path="$1"
    local preserved
    local rc

    if [ "${CAMPAIGN_MODE:-}" != 'execute' ]; then
        return 1
    fi
    for preserved in "${CAMPAIGN_PRESERVED_PATHS[@]:-}"; do
        if [ "$path" = "$preserved" ]; then
            return 0
        fi
    done
    python3 scripts/campaign.py path-preserved \
        --manifest "$CAMPAIGN_MANIFEST" \
        --index "$CAMPAIGN_STEP_INDEX" \
        --step-id "$CAMPAIGN_STEP_ID" \
        --path "$path" >/dev/null 2>&1
    rc=$?
    # Only 3 means that nothing needs the file. After any other failure it may be needed.
    if [ "$rc" -eq 3 ]; then
        return 1
    fi
    if [ "$rc" -ne 0 ]; then
        status_error "Unable to check whether the campaign needs $path (exit code $rc). Keeping it." >&2
    fi
    return 0
}

function processor_interrupt() {
    local interrupt_rc=130
    local preserve_rc=0

    if [ "${CAMPAIGN_MODE:-}" = 'execute' ] && [ "${CAMPAIGN_ACTIVE_COMMAND_INDEX:--1}" -ge 0 ]; then
        if ! campaign_command_preserve_inputs "$@"; then
            preserve_rc=1
        fi
    fi
    if [ -n "${CAMPAIGN_INTERRUPT_MARKER:-}" ]; then
        if ! : >"$CAMPAIGN_INTERRUPT_MARKER"; then
            preserve_rc=1
        fi
    fi
    if [ "$preserve_rc" -eq 0 ]; then
        processor_cleanup "$@"
        exit "$interrupt_rc"
    fi
    status_error "Unable to preserve interrupted campaign inputs; cleanup was skipped."
    exit 1
}

function dry_run_enabled() {
    [ "$DRYRUN" = ' ' ]
}

function dryrun_note() {
    printf '[DRY-RUN] %s\n' "$*"
}

function dryrun_tempfile() {
    local tag="${1:-tmp}"
    local campaign_key
    local campaign_id
    local temp_index

    if [ "${CAMPAIGN_MODE:-}" = 'plan' ] || [ "${CAMPAIGN_MODE:-}" = 'execute' ]; then
        campaign_key="${CAMPAIGN_MANIFEST:-${CAMPAIGN_OUTPUT:-}}"
        if [ -n "$campaign_key" ] && [ -n "${CAMPAIGN_CURRENT_STEP:-}" ]; then
            temp_index="${CAMPAIGN_TEMP_INDEX:-0}"
            CAMPAIGN_TEMP_INDEX=$((temp_index + 1))
            if [ -n "${CAMPAIGN_WORKSPACE:-}" ]; then
                printf '%s/%s-%s-%s' \
                    "$CAMPAIGN_WORKSPACE" "$CAMPAIGN_CURRENT_STEP" "$tag" "$temp_index"
            else
                campaign_id=$(printf '%s' "$campaign_key" | cksum | awk '{print $1}')
                mktemp "$(temporary_path "hash-cracker-campaign-${campaign_id}-${CAMPAIGN_CURRENT_STEP}-${tag}-${temp_index}.XXXXXX")"
            fi
            return 0
        fi
    fi
    if dry_run_enabled; then
        temporary_path "hash-cracker-dryrun-${tag}-${BASHPID:-$$}-${RANDOM}"
    else
        mktemp "$(temporary_file_template tmp)"
    fi
}

function count_file_lines() {
    local path="$1"
    if [ -f "$path" ]; then
        wc -l <"$path" | tr -d '[:space:]'
    else
        echo 0
    fi
}

function count_file_bytes() {
    local path="$1"
    if [ -f "$path" ]; then
        wc -c <"$path" | tr -d '[:space:]'
    else
        echo 0
    fi
}

function count_hashlist_unique_entries() {
    if [ -f "$HASHLIST" ]; then
        LC_ALL=C awk 'NF {print}' "$HASHLIST" | LC_ALL=C sort -u | wc -l | tr -d '[:space:]'
    else
        echo 0
    fi
}

function cleanup_session_state() {
    local path

    if [ -n "${SESSION_POT_UNIQUE_CACHE:-}" ]; then
        rm -f -- "$SESSION_POT_UNIQUE_CACHE" 2>/dev/null || true
    fi
    for path in "${CAMPAIGN_EPHEMERAL_FILES[@]:-}"; do
        if [ -n "$path" ]; then
            rm -f -- "$path" 2>/dev/null || true
        fi
    done
    campaign_release_lock
}

# Print the first bytes of the potfile. BSD head rejects a zero byte count.
function potfile_head_bytes() {
    local bytes="$1"

    if [ "$bytes" -gt 0 ] && [ -f "$POTFILE" ]; then
        head -c "$bytes" "$POTFILE"
    fi
}

# Identify the counted bytes by content. An inode check would miss edits in
# place, and filesystems often reuse the inode of a deleted potfile.
function potfile_checksum() {
    potfile_head_bytes "$1" | cksum
}

function potfile_line_ends_at() {
    local bytes="$1"

    if [ "$bytes" -eq 0 ]; then
        return 0
    fi
    [ "$(potfile_head_bytes "$bytes" | tail -c 1 | wc -l | tr -d '[:space:]')" -eq 1 ]
}

function rebuild_unique_plaintext_cache() {
    potfile_head_bytes "$SESSION_POT_BYTES_CUR" \
        | LC_ALL=C awk -F: 'NF {print $NF}' \
        | LC_ALL=C sort -u >"$SESSION_POT_UNIQUE_CACHE"
    SESSION_POT_UNIQUE_CUR=$(wc -l <"$SESSION_POT_UNIQUE_CACHE" | tr -d '[:space:]')
    stats_debug_note "Stats refresh mode: full recount (unique plaintext cache rebuilt: $SESSION_POT_UNIQUE_CUR)"
}

function update_unique_plaintexts_incremental() {
    local delta_lines="$1"
    local counted_bytes="$2"
    local tmp_delta
    local tmp_merge
    local new_unique_lines

    if [ "$delta_lines" -le 0 ]; then
        return 0
    fi

    if [ ! -f "$SESSION_POT_UNIQUE_CACHE" ]; then
        stats_debug_note "Stats refresh mode: full recount (cache missing)"
        rebuild_unique_plaintext_cache
        return 0
    fi

    tmp_delta="$(mktemp "$(temporary_file_template unique-delta)")"
    tmp_merge="$(mktemp "$(temporary_file_template unique-merge)")"

    tail -c "+$((counted_bytes + 1))" "$POTFILE" \
        | head -c "$((SESSION_POT_BYTES_CUR - counted_bytes))" \
        | LC_ALL=C awk -F: 'NF {print $NF}' \
        | LC_ALL=C sort -u >"$tmp_delta"
    if [ ! -s "$tmp_delta" ]; then
        rm -f -- "$tmp_delta" "$tmp_merge"
        return 0
    fi

    new_unique_lines=$(LC_ALL=C comm -13 "$SESSION_POT_UNIQUE_CACHE" "$tmp_delta" | wc -l | tr -d '[:space:]')
    if [ "$new_unique_lines" -gt 0 ]; then
        cat "$SESSION_POT_UNIQUE_CACHE" "$tmp_delta" | LC_ALL=C sort -u >"$tmp_merge"
        mv "$tmp_merge" "$SESSION_POT_UNIQUE_CACHE"
        SESSION_POT_UNIQUE_CUR=$((SESSION_POT_UNIQUE_CUR + new_unique_lines))
    fi
    stats_debug_note "Stats refresh mode: incremental (delta lines: $delta_lines, new unique plaintexts: $new_unique_lines)"

    rm -f -- "$tmp_delta" "$tmp_merge"
}

function signed_num() {
    local value="$1"
    if [ "$value" -ge 0 ]; then
        printf '+%s' "$value"
    else
        printf '%s' "$value"
    fi
}

function timestamp_now() {
    date '+%Y-%m-%d %H:%M:%S%z'
}

function stats_debug_enabled() {
    [ "$STATSDEBUG" = ' ' ]
}

function stats_debug_note() {
    if stats_debug_enabled; then
        status_heading "$1"
    fi
}

function json_escape() {
    local s="$1"
    local escaped=''
    local i
    local char
    local code
    local hex
    local LC_ALL=C

    for ((i = 0; i < ${#s}; i++)); do
        char=${s:i:1}
        case "$char" in
            \\) escaped+='\\' ;;
            '"') escaped+='\"' ;;
            $'\n') escaped+='\n' ;;
            $'\r') escaped+='\r' ;;
            $'\t') escaped+='\t' ;;
            *)
                # Bash 3.2 gives bytes above 127 a negative code.
                printf -v code '%d' "'$char"
                if [ "$code" -ge 0 ] && [ "$code" -lt 32 ]; then
                    printf -v hex '%02x' "$code"
                    escaped+="\\u00$hex"
                else
                    escaped+="$char"
                fi
                ;;
        esac
    done

    printf '%s' "$escaped"
}

function ensure_parent_dir() {
    local path="$1"
    local parent

    parent=$(dirname "$path")
    if [ -n "$parent" ] && [ "$parent" != "." ]; then
        if ! mkdir -p "$parent"; then
            status_error "Unable to create output directory: $parent"
            return 1
        fi
    fi
    return 0
}

function potfile_is_readable() {
    [ -r "$1" ]
}

function potfile_is_writable() {
    [ -w "$1" ]
}

function initialize_potfile() {
    local path="$1"

    if [ -e "$path" ] || [ -L "$path" ]; then
        return 0
    fi
    if (
        umask 077
        set -o noclobber
        : >"$path"
    ) 2>/dev/null; then
        status_bad "Potfile was missing. Created an empty potfile: $path"
    elif [ ! -e "$path" ] && [ ! -L "$path" ]; then
        status_error "Unable to create potfile: $path. Check that the parent directory exists and is writable."
        return 1
    fi
}

function validate_potfile() {
    local path="${1:-${POTFILE:-}}"

    if [ -z "$path" ]; then
        status_error "Potfile path is empty."
        return 1
    fi
    if [ ! -e "$path" ] && [ ! -L "$path" ]; then
        status_error "Potfile is missing: $path"
        return 1
    fi
    if [ ! -f "$path" ]; then
        status_error "Potfile is not a regular file: $path"
        return 1
    fi
    if ! potfile_is_readable "$path"; then
        status_error "Potfile is not readable: $path"
        return 1
    fi
    if ! potfile_is_writable "$path"; then
        status_error "Potfile is not writable: $path"
        return 1
    fi
    return 0
}

function private_directory_owned() {
    [ -O "$1" ]
}

function ensure_private_directory() {
    local path="$1"

    if [ -z "$path" ]; then
        status_error "Unable to secure an empty directory path."
        return 1
    fi
    if [ -L "$path" ]; then
        status_error "Refusing to use a symlink as a private directory: $path"
        return 1
    fi
    if [ -e "$path" ] && [ ! -d "$path" ]; then
        status_error "Private directory path is not a directory: $path"
        return 1
    fi
    if ! mkdir -p "$path"; then
        status_error "Unable to create private directory: $path"
        return 1
    fi
    if [ -L "$path" ] || ! private_directory_owned "$path"; then
        status_error "Private directory is not owned by the current user: $path"
        return 1
    fi
    if ! chmod 700 "$path"; then
        status_error "Unable to restrict private directory permissions: $path"
        return 1
    fi
    return 0
}

function campaign_workspace_for_manifest() {
    local state_dir
    state_dir=$(campaign_state_path "$1") || return 1
    printf '%s/workspace' "$state_dir"
}

function campaign_state_path() {
    python3 scripts/campaign.py state-path --manifest "$1"
}

function campaign_acquire_lock() {
    local manifest="$1"
    local state_dir
    local lock_status=''
    local attempt

    if [ -n "${CAMPAIGN_LOCK_PID:-}" ]; then
        return 0
    fi
    if ! state_dir=$(campaign_state_path "$manifest"); then
        status_error "Unable to resolve campaign lock directory for: $manifest"
        return 1
    fi
    if ! ensure_private_directory "$state_dir"; then
        return 1
    fi
    CAMPAIGN_LOCK_READY="$state_dir/lock-ready-${BASHPID:-$$}-$RANDOM"
    CAMPAIGN_LOCK_RELEASE="$state_dir/lock-release-${BASHPID:-$$}-$RANDOM"
    python3 scripts/campaign.py lock-hold \
        --manifest "$manifest" \
        --ready "$CAMPAIGN_LOCK_READY" \
        --release "$CAMPAIGN_LOCK_RELEASE" \
        --owner "$$" >/dev/null 2>&1 &
    CAMPAIGN_LOCK_PID=$!

    for ((attempt = 0; attempt < 200; attempt++)); do
        if [ -f "$CAMPAIGN_LOCK_READY" ]; then
            lock_status=$(cat "$CAMPAIGN_LOCK_READY")
            break
        fi
        if ! kill -0 "$CAMPAIGN_LOCK_PID" 2>/dev/null; then
            wait "$CAMPAIGN_LOCK_PID" 2>/dev/null || true
            CAMPAIGN_LOCK_PID=''
            rm -f -- "$CAMPAIGN_LOCK_READY" "$CAMPAIGN_LOCK_RELEASE"
            status_error "Unable to acquire campaign ownership lock: $manifest"
            return 1
        fi
        sleep 0.05
    done

    if [ "$lock_status" != 'acquired' ]; then
        if [ -z "$lock_status" ]; then
            kill "$CAMPAIGN_LOCK_PID" 2>/dev/null || true
            status_error "Timed out while waiting for the campaign ownership lock: $manifest"
        else
            status_error "Campaign is already owned by another process: $manifest"
        fi
        wait "$CAMPAIGN_LOCK_PID" 2>/dev/null || true
        rm -f -- "$CAMPAIGN_LOCK_READY" "$CAMPAIGN_LOCK_RELEASE"
        CAMPAIGN_LOCK_PID=''
        CAMPAIGN_LOCK_READY=''
        CAMPAIGN_LOCK_RELEASE=''
        return 1
    fi
    return 0
}

function campaign_release_lock() {
    if [ -n "${CAMPAIGN_LOCK_PID:-}" ]; then
        : >"$CAMPAIGN_LOCK_RELEASE" 2>/dev/null || true
        wait "$CAMPAIGN_LOCK_PID" 2>/dev/null || true
        rm -f -- "$CAMPAIGN_LOCK_READY" "$CAMPAIGN_LOCK_RELEASE"
    fi
    CAMPAIGN_LOCK_PID=''
    CAMPAIGN_LOCK_READY=''
    CAMPAIGN_LOCK_RELEASE=''
}

function init_campaign_workspace() {
    local manifest="$1"
    local workspace

    if ! workspace=$(campaign_workspace_for_manifest "$manifest") || [ -z "$workspace" ]; then
        status_error "Unable to resolve the campaign artifact workspace: $manifest"
        return 1
    fi
    if ! ensure_private_directory "$workspace"; then
        status_error "Unable to secure the campaign artifact workspace: $workspace"
        return 1
    fi
    CAMPAIGN_WORKSPACE="$workspace"
    return 0
}

function stats_export_scope() {
    local scope="${STATSEXPORT_SCOPE:-latest}"
    case "$scope" in
        latest | all) printf '%s' "$scope" ;;
        *) printf 'latest' ;;
    esac
}

function stats_paths_alias() {
    local output="$1"
    local protected="$2"
    local output_parent
    local protected_parent
    local output_name
    local protected_name
    local output_canonical
    local protected_canonical

    if [ -e "$output" ] && [ -e "$protected" ] && [ "$output" -ef "$protected" ]; then
        return 0
    fi
    output_parent="${output%/*}"
    protected_parent="${protected%/*}"
    output_name="${output##*/}"
    protected_name="${protected##*/}"
    [ "$output_parent" != "$output" ] || output_parent='.'
    [ "$protected_parent" != "$protected" ] || protected_parent='.'
    [ -n "$output_parent" ] || output_parent='/'
    [ -n "$protected_parent" ] || protected_parent='/'
    output_parent=$(cd -P -- "$output_parent" 2>/dev/null && pwd -P) || return 1
    protected_parent=$(cd -P -- "$protected_parent" 2>/dev/null && pwd -P) || return 1
    output_canonical="$output_parent/$output_name"
    protected_canonical="$protected_parent/$protected_name"
    [ "$output_canonical" = "$protected_canonical" ]
}

function validate_stats_export_path() {
    local path
    local resolved_hashcat="${HASHCAT_BIN:-}"
    local -a protected_paths

    [ -n "${STATSEXPORT:-}" ] || return 0
    if [ -n "$resolved_hashcat" ]; then
        resolved_hashcat=$(command -v "$HASHCAT_BIN" 2>/dev/null || printf '%s' "$HASHCAT_BIN")
    fi
    protected_paths=(
        "${CONFIGFILE:-}"
        "${HASHLIST:-}"
        "${POTFILE:-}"
        "${WORDLIST:-}"
        "${WORDLIST2:-}"
        "${HASHCAT_BIN:-}"
        "$resolved_hashcat"
        "${SESSION_STATS_LOGFILE:-}"
        "${CAMPAIGN_OUTPUT:-}"
        "${CAMPAIGN_EXECUTE:-}"
        "${CAMPAIGN_RESUME:-}"
        "${CAMPAIGN_MANIFEST:-}"
    )
    for path in "${protected_paths[@]}"; do
        if [ -n "$path" ] && stats_paths_alias "$STATSEXPORT" "$path"; then
            status_error "Stats export path conflicts with protected input or campaign state: $path"
            return 1
        fi
    done
    for path in "${CAMPAIGN_OUTPUT:-}" "${CAMPAIGN_EXECUTE:-}" "${CAMPAIGN_RESUME:-}" "${CAMPAIGN_MANIFEST:-}"; do
        if [ -n "$path" ] && ! python3 scripts/campaign.py validate-export --manifest "$path" --output "$STATSEXPORT"; then
            status_error "Stats export path conflicts with protected campaign state."
            return 1
        fi
    done
    return 0
}

# One awk process handles the whole history. Bash needs minutes for a long one.
function export_session_stats_history_json() {
    session_log_paths "${SESSION_LOG_DIR:-logs}" | LC_ALL=C awk '
        function json(text,    result, char, i) {
            if (text !~ /["\\[:cntrl:]]/) {
                return text
            }
            for (i = 1; i <= length(text); i++) {
                char = substr(text, i, 1)
                result = result (char in escaped ? escaped[char] : char)
            }
            return result
        }

        function number(text) {
            sub(/^[+]/, "", text)
            return text
        }

        function add_line(line,    timestamp, message, word) {
            message = line
            if (line ~ /^\[[^]]+\][[:space:]]/) {
                timestamp = substr(line, 2, index(line, "]") - 2)
                message = substr(line, index(line, "]") + 2)
            }
            printf "%s\n    { \"timestamp\": \"%s\", \"source\": \"%s\", \"message\": \"%s\"", \
                (lines++ ? "," : ""), json(timestamp), source, json(message)
            if (message ~ /^Session stats: new [+-]?[0-9]+ lines, [+-]?[0-9]+ unique, [+-]?[0-9]+ bytes [|] total cracked passwords in potfile: [0-9]+ lines [|] input hashes: [0-9]+ unique$/) {
                split(message, word, " ")
                printf ", \"session\": { \"new_cracks_lines\": %s, \"new_unique\": %s, \"growth_bytes\": %s }", \
                    number(word[4]), number(word[6]), number(word[8])
                printf ", \"potfile\": { \"total_cracked_lines\": %s }, \"input_hashes\": { \"unique\": %s }", \
                    word[16], word[21]
            }
            printf " }"
        }

        BEGIN {
            for (i = 1; i < 32; i++) {
                escaped[sprintf("%c", i)] = sprintf("\\u%04x", i)
            }
            escaped["\r"] = "\\r"
            escaped["\t"] = "\\t"
            escaped["\""] = "\\\""
            escaped["\\"] = "\\\\"
            printf "["
        }

        {
            source = json($0)
            while ((status = (getline line <$0)) > 0) {
                add_line(line)
            }
            close($0)
            if (status < 0) {
                print "Unable to read session log: " $0 >"/dev/stderr"
            }
        }

        END {
            printf "%s]", (lines ? "\n  " : "")
        }
    '
}

function session_log_paths() {
    local logs_dir="$1"
    local path

    [ -d "$logs_dir" ] || return 0

    for path in "$logs_dir"/session-*.log; do
        if [ -f "$path" ] && [ ! -L "$path" ]; then
            printf '%s\n' "$path"
        fi
    done | LC_ALL=C sort
}

function export_session_stats_json() {
    local out_path="${STATSEXPORT:-}"
    local tmp_path
    local log_enabled
    local release_label
    local generated_at
    local export_scope
    local history_json

    if [ -z "$out_path" ]; then
        return 0
    fi

    if ! validate_stats_export_path; then
        return 1
    fi

    if ! ensure_parent_dir "$out_path"; then
        return 1
    fi

    if [ "${SESSION_LOG_DISABLED:-0}" = '1' ] || [ "${SESSION_LOG_AVAILABLE:-0}" -ne 1 ]; then
        log_enabled="false"
    else
        log_enabled="true"
    fi

    release_label="$(release_version_text)"
    generated_at="$(timestamp_now)"
    export_scope="$(stats_export_scope)"
    history_json='[]'
    if [ "$export_scope" = 'all' ]; then
        history_json="$(export_session_stats_history_json)"
    fi

    if [ -d "$out_path" ]; then
        status_error "Unable to replace stats export: $out_path"
        return 1
    fi

    if ! tmp_path=$(mktemp "${out_path}.XXXXXX"); then
        status_error "Unable to allocate stats export staging file: $out_path"
        return 1
    fi

    if ! cat >"$tmp_path" <<EOF; then
{
  "schema_version": "1",
  "generated_at": "$(json_escape "$generated_at")",
  "export_scope": "$(json_escape "$export_scope")",
  "release": "$(json_escape "$release_label")",
  "hashtype": "$(json_escape "${HASHTYPE_DISPLAY:-$HASHTYPE}")",
  "hashlist": "$(json_escape "$HASHLIST")",
  "potfile": "$(json_escape "$POTFILE")",
  "session": {
    "new_cracks_lines": $SESSION_NEW_CRACKS,
    "new_unique": $SESSION_NEW_UNIQUE,
    "growth_bytes": $SESSION_GROWTH_BYTES
  },
  "potfile_totals": {
    "lines": $SESSION_POT_LINES_CUR,
    "unique_plaintexts": $SESSION_POT_UNIQUE_CUR,
    "bytes": $SESSION_POT_BYTES_CUR
  },
  "input_hashes": {
    "unique": $SESSION_HASHLIST_INPUT_UNIQUE
  },
  "logging": {
    "enabled": $log_enabled,
    "keep": $(session_log_keep_count),
    "path": "$(json_escape "${SESSION_STATS_LOGFILE:-}")"
  },
  "history": $history_json
}
EOF
        rm -f -- "$tmp_path"
        status_error "Unable to write stats export: $out_path"
        return 1
    fi

    if ! mv -- "$tmp_path" "$out_path"; then
        rm -f -- "$tmp_path"
        status_error "Unable to replace stats export: $out_path"
        return 1
    fi
    return 0
}

function normalize_session_log_keep() {
    local value="${1-0}"
    local LC_ALL=C
    case "$value" in
        '' | *[!0-9]*)
            status_error "Session log retention must be a decimal integer from 0 to 2147483647." >&2
            return 1
            ;;
    esac
    while [ "${#value}" -gt 1 ] && [ "${value:0:1}" = 0 ]; do
        value="${value:1}"
    done
    # Compare equal-length decimal strings before any shell arithmetic.
    # shellcheck disable=SC2071
    if [ "${#value}" -gt 10 ] || { [ "${#value}" -eq 10 ] && [[ "$value" > '2147483647' ]]; }; then
        status_error "Session log retention exceeds 2147483647." >&2
        return 1
    fi
    printf '%s\n' "$value"
}

function normalize_bounded_positive_decimal() {
    local value="${1-}"
    local maximum="${2-}"
    local label="${3:-Value}"
    local LC_ALL=C

    case "$value" in
        '' | *[!0123456789]*)
            status_error "$label must be a decimal integer from 1 to $maximum." >&2
            return 1
            ;;
    esac
    while [ "${#value}" -gt 1 ] && [ "${value:0:1}" = 0 ]; do
        value="${value:1}"
    done
    # Compare decimal strings before any arithmetic, so leading zeros and large input are safe.
    # shellcheck disable=SC2071
    if [ "$value" = 0 ] || [ "${#value}" -gt "${#maximum}" ] || {
        [ "${#value}" -eq "${#maximum}" ] && [[ "$value" > "$maximum" ]]
    }; then
        status_error "$label must be a decimal integer from 1 to $maximum." >&2
        return 1
    fi
    printf '%s\n' "$value"
}

function session_log_keep_count() {
    normalize_session_log_keep "${SESSION_LOG_KEEP:-0}"
}

function prune_session_logs() {
    local logs_dir="$1"
    local keep_count="$2"
    local files
    local total
    local prune_count

    keep_count=$(normalize_session_log_keep "$keep_count") || return 1

    if [ "$keep_count" -eq 0 ]; then
        return 0
    fi

    files=$(session_log_paths "$logs_dir")
    if [ -z "$files" ]; then
        return 0
    fi

    total=$(printf '%s\n' "$files" | wc -l | tr -d '[:space:]')
    prune_count=$((total - keep_count + 1))
    if [ "$prune_count" -le 0 ]; then
        return 0
    fi

    printf '%s\n' "$files" | head -n "$prune_count" | while IFS= read -r file; do
        rm -f -- "$file"
    done
}

function init_session_stats_logfile() {
    local logs_dir="${SESSION_LOG_DIR:-logs}"
    local log_dir
    local session_stamp
    local keep_count
    local default_logs=0

    if [ -z "${SESSION_LOG_DIR:-}" ]; then
        logs_dir='logs'
        default_logs=1
    fi

    SESSION_LOG_AVAILABLE=0

    if [ "${SESSION_LOG_DISABLED:-0}" = '1' ]; then
        SESSION_STATS_LOGFILE=''
        return 0
    fi

    keep_count=$(session_log_keep_count)

    if [ -n "${SESSION_STATS_LOGFILE:-}" ]; then
        log_dir=$(dirname "$SESSION_STATS_LOGFILE")
        if [ -n "$log_dir" ] && [ "$log_dir" != "." ]; then
            if ! mkdir -p "$log_dir"; then
                status_bad "Unable to create session log directory: $log_dir"
                SESSION_STATS_LOGFILE=''
                return 1
            fi
        fi
        SESSION_LOG_AVAILABLE=1
        return 0
    fi

    session_stamp=$(date '+%Y%m%d-%H%M%S')
    SESSION_STATS_LOGFILE="$logs_dir/session-${session_stamp}-${BASHPID:-$$}.log"

    if [ "$default_logs" -eq 1 ]; then
        if ! ensure_private_directory "$logs_dir"; then
            status_bad "Unable to secure session log directory: $logs_dir"
            SESSION_STATS_LOGFILE=''
            return 1
        fi
    elif ! mkdir -p "$logs_dir"; then
        status_bad "Unable to create session log directory: $logs_dir"
        SESSION_STATS_LOGFILE=''
        return 1
    fi
    SESSION_LOG_AVAILABLE=1
    prune_session_logs "$logs_dir" "$keep_count"
    if ! ln -sfn "$(basename "$SESSION_STATS_LOGFILE")" "$logs_dir/latest.log"; then
        status_bad "Unable to update latest session log link: $logs_dir/latest.log"
    fi
    return 0
}

function log_session_stats_line() {
    local line="$1"
    if [ -z "${SESSION_STATS_LOGFILE:-}" ]; then
        return 0
    fi

    if ! printf '[%s] %s\n' "$(timestamp_now)" "$line" >>"$SESSION_STATS_LOGFILE"; then
        status_bad "Unable to append session stats log: $SESSION_STATS_LOGFILE"
        SESSION_LOG_AVAILABLE=0
        return 1
    fi
    return 0
}

function dashboard_line() {
    local label="$1"
    local value="$2"
    printf '| %-36s | %-54s |\n' "$label" "$value"
}

function show_session_stats_dashboard() {
    local session_stats_line
    local log_state
    local keep_count
    local log_path
    local release_text

    if [ "${SESSION_LOG_DISABLED:-0}" = '1' ]; then
        log_state="disabled"
    elif [ "${SESSION_LOG_AVAILABLE:-0}" -ne 1 ]; then
        log_state="unavailable"
    else
        log_state="enabled"
    fi

    keep_count=$(session_log_keep_count)
    log_path="${SESSION_STATS_LOGFILE:-n/a}"
    release_text="$(release_version_text)"
    session_stats_line="new $(signed_num "$SESSION_NEW_CRACKS") lines, $(signed_num "$SESSION_NEW_UNIQUE") unique, $(signed_num "$SESSION_GROWTH_BYTES") bytes"

    echo
    echo "+--------------------------------------+--------------------------------------------------------+"
    dashboard_line "Session Stats Dashboard" "$(release_label_text)"
    echo "+--------------------------------------+--------------------------------------------------------+"
    dashboard_line "Generated at" "$(timestamp_now)"
    dashboard_line "Release" "$release_text"
    dashboard_line "Hashtype" "${HASHTYPE_DISPLAY:-$HASHTYPE}"
    dashboard_line "Hashlist" "$HASHLIST"
    dashboard_line "Potfile" "$POTFILE"
    dashboard_line "Session delta" "$session_stats_line"
    dashboard_line "Total cracked lines in potfile" "$SESSION_POT_LINES_CUR"
    dashboard_line "Total unique plaintexts in potfile" "$SESSION_POT_UNIQUE_CUR"
    dashboard_line "Unique input lines" "$SESSION_HASHLIST_INPUT_UNIQUE"
    dashboard_line "Session logging" "$log_state"
    dashboard_line "Session log keep" "$keep_count"
    dashboard_line "Session log file" "$log_path"
    dashboard_line "Stats export file" "${STATSEXPORT:-n/a}"
    echo "+--------------------------------------+--------------------------------------------------------+"
    echo
}

function build_session_stats_line() {
    printf 'Session stats: new %s lines, %s unique, %s bytes | total cracked passwords in potfile: %s lines | input hashes: %s unique' \
        "$(signed_num "$SESSION_NEW_CRACKS")" \
        "$(signed_num "$SESSION_NEW_UNIQUE")" \
        "$(signed_num "$SESSION_GROWTH_BYTES")" \
        "$SESSION_POT_LINES_CUR" \
        "$SESSION_HASHLIST_INPUT_UNIQUE"
}

function init_session_stats() {
    SESSION_POT_LINES_BASE=$(count_file_lines "$POTFILE")
    SESSION_POT_BYTES_BASE=$(count_file_bytes "$POTFILE")
    SESSION_POT_UNIQUE_BASE=0

    SESSION_POT_LINES_CUR="$SESSION_POT_LINES_BASE"
    SESSION_POT_BYTES_CUR="$SESSION_POT_BYTES_BASE"
    SESSION_POT_UNIQUE_CUR=0

    SESSION_POT_LINES_LAST="$SESSION_POT_LINES_CUR"
    SESSION_POT_BYTES_LAST="$SESSION_POT_BYTES_CUR"

    SESSION_NEW_CRACKS=0
    SESSION_NEW_UNIQUE=0
    SESSION_GROWTH_BYTES=0

    SESSION_HASHLIST_PATH_LAST="$HASHLIST"
    SESSION_HASHLIST_INPUT_UNIQUE=$(count_hashlist_unique_entries)
    if ! SESSION_POT_UNIQUE_CACHE=$(mktemp "$(temporary_file_template unique)"); then
        status_error "Unable to allocate private session statistics cache."
        return 1
    fi
    SESSION_POT_CHECKSUM_LAST=$(potfile_checksum "$SESSION_POT_BYTES_CUR")
    rebuild_unique_plaintext_cache
    SESSION_POT_UNIQUE_BASE="$SESSION_POT_UNIQUE_CUR"
    init_session_stats_logfile || true
    return 0
}

function refresh_session_stats() {
    local delta_lines
    local refresh_mode='unchanged'

    SESSION_POT_LINES_CUR=$(count_file_lines "$POTFILE")
    SESSION_POT_BYTES_CUR=$(count_file_bytes "$POTFILE")

    if [ "$SESSION_POT_BYTES_CUR" -lt "$SESSION_POT_BYTES_LAST" ]; then
        refresh_mode='recount'
    elif [ "$SESSION_POT_BYTES_LAST" -gt 0 ] \
        && [ "$(potfile_checksum "$SESSION_POT_BYTES_LAST")" != "$SESSION_POT_CHECKSUM_LAST" ]; then
        refresh_mode='recount'
    elif [ "$SESSION_POT_BYTES_CUR" -gt "$SESSION_POT_BYTES_LAST" ]; then
        refresh_mode='append'
    fi

    if [ "$refresh_mode" != 'unchanged' ]; then
        # Taken before counting, so a change made meanwhile shows up next time.
        SESSION_POT_CHECKSUM_LAST=$(potfile_checksum "$SESSION_POT_BYTES_CUR")
        delta_lines=$((SESSION_POT_LINES_CUR - SESSION_POT_LINES_LAST))
        if [ "$refresh_mode" = 'recount' ]; then
            status_heading "Refreshing session stats (recounting unique potfile plaintexts, this may take a moment)..."
            rebuild_unique_plaintext_cache
        elif [ "$delta_lines" -gt 0 ] && potfile_line_ends_at "$SESSION_POT_BYTES_LAST"; then
            update_unique_plaintexts_incremental "$delta_lines" "$SESSION_POT_BYTES_LAST"
        else
            stats_debug_note "Stats refresh mode: full recount (incomplete last potfile line)"
            rebuild_unique_plaintext_cache
        fi
        SESSION_POT_LINES_LAST="$SESSION_POT_LINES_CUR"
        SESSION_POT_BYTES_LAST="$SESSION_POT_BYTES_CUR"
    fi

    SESSION_NEW_CRACKS=$((SESSION_POT_LINES_CUR - SESSION_POT_LINES_BASE))
    SESSION_NEW_UNIQUE=$((SESSION_POT_UNIQUE_CUR - SESSION_POT_UNIQUE_BASE))
    SESSION_GROWTH_BYTES=$((SESSION_POT_BYTES_CUR - SESSION_POT_BYTES_BASE))

    if [ "$SESSION_NEW_CRACKS" -lt 0 ]; then
        SESSION_NEW_CRACKS=0
    fi
    if [ "$SESSION_NEW_UNIQUE" -lt 0 ]; then
        SESSION_NEW_UNIQUE=0
    fi

    if [ "$HASHLIST" != "$SESSION_HASHLIST_PATH_LAST" ]; then
        SESSION_HASHLIST_PATH_LAST="$HASHLIST"
        SESSION_HASHLIST_INPUT_UNIQUE=$(count_hashlist_unique_entries)
    fi
}

# Let Hashcat write the cracked (--show) or other (--left) lines of the hashlist to a file. Hashcat
# prints messages about the hashlist between the lines on screen, so those go to another file.
function query_results() {
    local lines="$1"
    local messages="$2"
    shift 2

    : >"$lines"
    "$HASHCAT_BIN" -m "$HASHTYPE" --potfile-path "$POTFILE" --session "hash-cracker-results-$$" \
        --logfile-disable "$@" -o "$lines" "$HASHLIST" </dev/null >"$messages" 2>&1 || return 1
    if [ "$HASHTYPE" = 3000 ]; then
        # Half of an LM hash is not enough, and this hash means that no LM hash is stored.
        LC_ALL=C grep -av -e '\[notfound\]' -e aad3b435b51404eeaad3b435b51404ee "$lines" >"$messages"
        cat "$messages" >"$lines"
    fi
}

# Count the different hashes of a result. A separator means that every line starts with a username.
function count_result_hashes() {
    if [ -n "${2:-}" ]; then
        LC_ALL=C cut -d "$2" -f 2- "$1"
    else
        cat "$1"
    fi | LC_ALL=C sort -u | wc -l | tr -d '[:space:]'
}

function results_line() {
    awk -v label="$1" -v cracked="$2" -v left="$3" 'BEGIN {
        total = cracked + left
        printf "  %-10s %d of %d cracked (%.1f%%)\n", label, cracked, total, total ? 100 * cracked / total : 0
    }'
}

# Print how many hashes and accounts of the hashlist are cracked. Write the cracked lines, which
# contain the passwords, only when an output path is given.
function run_results() {
    local output="$1"
    local arg previous='' path tag
    local separator=':' usernames=false
    local cracked left messages account_cracked account_left
    local hashes_cracked hashes_left
    local -a list_args=()

    if [ ! -f "$HASHLIST" ]; then
        status_error "HASHLIST missing: $HASHLIST"
        return 1
    fi
    if [ -n "$output" ] && { [ -e "$output" ] || [ -L "$output" ]; }; then
        status_error "The output file already exists: $output"
        return 1
    fi
    for tag in cracked left messages account_cracked account_left; do
        if ! path=$(mktemp "$(temporary_file_template results)"); then
            status_error "Unable to create a private temporary file for the results."
            return 1
        fi
        CAMPAIGN_EPHEMERAL_FILES+=("$path")
        printf -v "$tag" '%s' "$path"
    done

    # Use only the options that describe the hashlist. Hashcat refuses many others together with
    # --show, or counts wrong. It also accepts the start of a long option.
    for arg in "${HASHCAT_ARGS[@]}"; do
        case "$previous" in
            -p | --sep*)
                separator="$arg"
                list_args+=(--separator "$arg")
                previous=''
                continue
                ;;
        esac
        previous="$arg"
        case "$arg" in
            --us*) usernames=true ;;
            --hex-s* | --dynamic-x) list_args+=("$arg") ;;
            --sep*=*)
                separator="${arg#*=}"
                list_args+=("$arg")
                previous=''
                ;;
            -p?*)
                separator="${arg#-p}"
                list_args+=("$arg")
                ;;
        esac
    done
    if [[ "$separator" == 0x?? ]]; then
        printf -v separator '%b' "\\x${separator#0x}"
    fi
    if [ "$usernames" = true ]; then
        list_args+=(--username)
    fi

    if ! query_results "$cracked" "$messages" --show --outfile-format 1,2 "${list_args[@]}" \
        || ! query_results "$left" "$messages" --left --outfile-format 1 "${list_args[@]}"; then
        cat "$messages" >&2
        status_error "Hashcat cannot compare the hashlist with the potfile. See its message above."
        return 1
    fi
    if [ "$usernames" = true ]; then
        account_cracked="$cracked"
        account_left="$left"
        hashes_cracked=$(count_result_hashes "$cracked" "$separator")
        hashes_left=$(count_result_hashes "$left" "$separator")
    else
        hashes_cracked=$(count_result_hashes "$cracked")
        hashes_left=$(count_result_hashes "$left")
        # Hashcat recognizes an NTDS dump by itself, but shows its accounts only with --username.
        # For another hashlist this fails, or gives other hashes.
        if [[ "$HASHTYPE" == 1000 || "$HASHTYPE" == 3000 ]] \
            && query_results "$account_cracked" "$messages" --show --outfile-format 1,2 "${list_args[@]}" --username \
            && query_results "$account_left" "$messages" --left --outfile-format 1 "${list_args[@]}" --username \
            && [ "$(count_result_hashes "$account_cracked" "$separator")" -eq "$hashes_cracked" ] \
            && [ "$(count_result_hashes "$account_left" "$separator")" -eq "$hashes_left" ]; then
            usernames=true
            cracked="$account_cracked"
        fi
    fi

    if [ -n "$output" ] && ! (set -C && LC_ALL=C sort "$cracked" >"$output"); then
        status_error "Unable to write the results to $output"
        return 1
    fi
    printf '\nResults for %s (%s)\n' "$HASHLIST" "${HASHTYPE_DISPLAY:-$HASHTYPE}"
    results_line 'Hashes:' "$hashes_cracked" "$hashes_left"
    if [ "$usernames" = true ]; then
        results_line 'Accounts:' "$(count_file_lines "$account_cracked")" "$(count_file_lines "$account_left")"
    else
        echo '  Accounts:  not counted, because the hashlist has no usernames'
    fi
    if [ -n "$output" ]; then
        status_ok "The cracked lines, with passwords, are in $output"
    fi
}

function run_self_test() {
    local failures=0
    local warnings=0
    local required_jobs=",${JOBMODE:-},"
    local preset_jobs
    local option_id option_text processor

    echo
    status_heading "Self-test: configuration and dependency checks"

    if [ -n "${JOBMODE:-}" ] && ! job_text_by_id "$JOBMODE" >/dev/null; then
        status_bad "Unknown job: $JOBMODE"
        ((failures = failures + 1))
    fi
    if [ -n "${PRESETMODE:-}" ]; then
        if preset_jobs=$(get_preset_jobs "$PRESETMODE"); then
            required_jobs="$required_jobs$preset_jobs,"
        else
            status_bad "Unknown preset: $PRESETMODE"
            ((failures = failures + 1))
        fi
    fi

    echo -e "\nConfiguration paths:"
    if [ -f "$HASHLIST" ]; then
        status_ok "HASHLIST exists: $HASHLIST"
    else
        status_bad "HASHLIST missing: $HASHLIST"
        printf '%b    Fix: set HASHLIST to an existing file in hash-cracker.conf%b\n' "$COLOR_RED" "$COLOR_RESET"
        ((failures = failures + 1))
    fi

    if [ -f "$WORDLIST" ]; then
        status_ok "WORDLIST exists: $WORDLIST"
    else
        status_bad "WORDLIST missing: $WORDLIST"
        printf '%b    Fix: set WORDLIST to an existing file in hash-cracker.conf%b\n' "$COLOR_RED" "$COLOR_RESET"
        ((failures = failures + 1))
    fi

    if [ -f "$WORDLIST2" ]; then
        status_ok "WORDLIST2 exists: $WORDLIST2"
    else
        status_bad "WORDLIST2 missing: $WORDLIST2"
        printf '%b    Fix: set WORDLIST2 to an existing file in hash-cracker.conf%b\n' "$COLOR_RED" "$COLOR_RESET"
        ((failures = failures + 1))
    fi

    if [[ ! "$HASHTYPE" =~ ^[0-9]+$ ]]; then
        status_bad "HASHTYPE is not a number: $HASHTYPE"
        printf '%b    Fix: use the mode number, for example 1000 for NTLM. Find it with --search%b\n' "$COLOR_RED" "$COLOR_RESET"
        ((failures = failures + 1))
    elif [ -n "${HASHTYPE_DISPLAY:-}" ]; then
        status_ok "HASHTYPE is known: $HASHTYPE_DISPLAY"
    else
        status_heading "HASHTYPE $HASHTYPE is not in the list of hash types. Check that Hashcat knows it."
        ((warnings = warnings + 1))
    fi

    if [ "$DRYRUN" = ' ' ]; then
        status_ok "HASHCAT executable check skipped (dry-run mode)"
    elif [ -x "$HASHCAT_BIN" ] || command -v "$HASHCAT_BIN" >/dev/null 2>&1; then
        status_ok "HASHCAT executable available: $HASHCAT_BIN"
    else
        status_bad "HASHCAT executable missing/unusable: $HASHCAT_BIN"
        printf '%b    Fix: set HASHCAT to a valid executable path in hash-cracker.conf%b\n' "$COLOR_RED" "$COLOR_RESET"
        ((failures = failures + 1))
    fi

    echo -e "\nJob-specific checks:"
    while IFS='|' read -r option_id option_text processor; do
        if [ "$option_id" = 23 ] && [[ "$required_jobs" != *",23,"* ]]; then
            check_token_mask_dependency true
            continue
        fi
        if check_job_dependencies "$option_id"; then
            status_ok "Option $option_id ($option_text): OK"
        elif [[ "$required_jobs" == *",$option_id,"* ]]; then
            status_bad "Option $option_id ($option_text): missing dependency"
            ((failures = failures + 1))
        else
            status_heading "Option $option_id ($option_text): not available. The other options work without it."
            ((warnings = warnings + 1))
        fi
    done < <(menu_entries)

    echo
    if [ "$failures" -gt 0 ]; then
        status_error "Self-test failed: $failures issue(s) found, $warnings warning(s)."
        return 1
    fi
    if [ "$warnings" -gt 0 ]; then
        status_ok "Self-test passed with $warnings warning(s)."
        return 0
    fi

    status_ok "Self-test passed: all checks succeeded."
    return 0
}

function run_single_job_mode() {
    local selected="$1"
    local rc
    local session_stats_line
    local job_text
    local start_time
    local end_time
    local duration

    refresh_session_stats
    session_stats_line=$(build_session_stats_line)
    log_session_stats_line "$session_stats_line"
    if ! export_session_stats_json; then
        return 1
    fi

    if [ "$selected" = "99" ]; then
        show_session_stats_dashboard
        return 0
    fi

    case "$selected" in
        2 | 3 | 4 | 5 | 6 | 7 | 8 | 15 | 17 | 18 | 20 | 21 | 22 | 23)
            if [ ! -t 0 ]; then
                status_error "Job $selected requires interactive input and cannot run in non-interactive --job mode."
                status_heading "Use --list-jobs and choose a non-prompting job, or run interactively."
                return 1
            fi
            ;;
    esac

    if ! check_job_dependencies "$selected"; then
        return 1
    fi

    if ! job_text="$(job_text_by_id "$selected")"; then
        status_error "Invalid job selection for --job: $selected"
        status_heading "Use --list-jobs to see available options."
        return 1
    fi

    start_time=$(current_epoch_seconds)
    run_processor "$selected"
    rc=$?
    end_time=$(current_epoch_seconds)
    duration=$(format_duration "$((end_time - start_time))")
    print_job_timing_result "$selected" "$job_text" "$rc" "$duration"

    refresh_session_stats
    session_stats_line=$(build_session_stats_line)
    log_session_stats_line "$session_stats_line"
    if ! export_session_stats_json; then
        if [ "$rc" -eq 0 ]; then
            rc=1
        fi
    fi

    return $rc
}

function run_preset_mode() {
    local preset_name="$1"
    local preset_jobs
    local job_id
    local job_text
    local rc
    local session_stats_line
    local preset_start_time
    local preset_end_time
    local job_start_time
    local job_end_time
    local duration
    local rows=""
    local completed=0
    local failed=0
    local -a preset_job_ids

    if ! preset_jobs="$(get_preset_jobs "$preset_name")"; then
        status_error "Invalid preset: $preset_name"
        status_heading "Use --list-presets to see available presets."
        return 1
    fi

    IFS=',' read -ra preset_job_ids <<<"$preset_jobs"
    for job_id in "${preset_job_ids[@]}"; do
        if ! preset_job_supported "$job_id"; then
            status_error "Preset '$preset_name' contains unsupported non-interactive job: $job_id"
            status_heading "Presets currently support jobs 1, 9, 10, 11, 12, 13, 14, 16, and 19."
            return 1
        fi
        if ! job_text="$(job_text_by_id "$job_id")"; then
            status_error "Preset '$preset_name' contains unknown job: $job_id"
            status_heading "Use --list-jobs to see available jobs."
            return 1
        fi
    done

    refresh_session_stats
    session_stats_line=$(build_session_stats_line)
    log_session_stats_line "$session_stats_line"
    if ! export_session_stats_json; then
        return 1
    fi

    status_heading "Running preset '$preset_name' (jobs: $preset_jobs)"
    preset_start_time=$(current_epoch_seconds)
    for job_id in "${preset_job_ids[@]}"; do
        job_text="$(job_text_by_id "$job_id")"
        status_heading "Preset '$preset_name': running job $job_id ($job_text)"

        if ! check_job_dependencies "$job_id"; then
            status_error "Preset '$preset_name' failed before job $job_id ($job_text): missing dependency."
            failed=$((failed + 1))
            rows="${rows}${job_id}|${job_text}|failed|1|00:00:00"$'\n'
            preset_end_time=$(current_epoch_seconds)
            duration=$(format_duration "$((preset_end_time - preset_start_time))")
            print_preset_summary "$preset_name" "${#preset_job_ids[@]}" "$completed" "$failed" "$duration" "$rows"
            return 1
        fi

        job_start_time=$(current_epoch_seconds)
        run_processor "$job_id"
        rc=$?
        job_end_time=$(current_epoch_seconds)
        duration=$(format_duration "$((job_end_time - job_start_time))")
        if [ "$rc" -ne 0 ]; then
            status_error "Preset '$preset_name' failed at job $job_id ($job_text)."
            failed=$((failed + 1))
            rows="${rows}${job_id}|${job_text}|failed|${rc}|${duration}"$'\n'
            preset_end_time=$(current_epoch_seconds)
            duration=$(format_duration "$((preset_end_time - preset_start_time))")
            print_preset_summary "$preset_name" "${#preset_job_ids[@]}" "$completed" "$failed" "$duration" "$rows"
            return "$rc"
        fi
        completed=$((completed + 1))
        rows="${rows}${job_id}|${job_text}|ok|${rc}|${duration}"$'\n'

        refresh_session_stats
        session_stats_line=$(build_session_stats_line)
        log_session_stats_line "$session_stats_line"
        if ! export_session_stats_json; then
            return 1
        fi
    done

    preset_end_time=$(current_epoch_seconds)
    duration=$(format_duration "$((preset_end_time - preset_start_time))")
    print_preset_summary "$preset_name" "${#preset_job_ids[@]}" "$completed" "$failed" "$duration" "$rows"
    status_ok "Preset '$preset_name' completed."
    return 0
}

function menu() {
    local option_id option_text processor
    local session_stats_line
    local job_text
    local start_time
    local end_time
    local duration
    local rc
    local menu_prompt

    while true; do
        refresh_session_stats
        echo -e "\n0. Exit"
        print_job_list
        echo
        session_stats_line=$(build_session_stats_line)
        log_session_stats_line "$session_stats_line"
        if ! export_session_stats_json; then
            return 1
        fi

        if [ "$DRYRUN" = ' ' ]; then
            menu_prompt="Select job [0-23,99] or type exit [DRY-RUN MODE]: "
        else
            menu_prompt="Select job [0-23,99] or type exit: "
        fi

        if ! read -r -p "$menu_prompt" START; then
            echo "Input closed. Bye..."
            return 0
        fi
        START="${START#"${START%%[![:space:]]*}"}"
        START="${START%"${START##*[![:space:]]}"}"

        if [[ -z "$START" ]]; then
            continue
        fi

        case "$START" in
            0 | exit | quit | q)
                echo "Bye..."
                exit 0
                ;;
            99)
                show_session_stats_dashboard
                continue
                ;;
        esac

        if ! job_text="$(job_text_by_id "$START")"; then
            echo -e "Not valid, try again\n"
            continue
        fi

        if [ "$START" = 23 ] && [ ! -t 0 ]; then
            status_error 'Job 23 (Token Mask) requires an interactive terminal.'
            continue
        fi

        if ! check_job_dependencies "$START"; then
            echo
            continue
        fi

        start_time=$(current_epoch_seconds)
        run_processor "$START"
        rc=$?
        end_time=$(current_epoch_seconds)
        duration=$(format_duration "$((end_time - start_time))")
        print_job_timing_result "$START" "$job_text" "$rc" "$duration"

        if [ "$rc" -ne 0 ]; then
            echo -e "Not valid, try again\n"
            continue
        fi

        source scripts/parameters.sh "$@"
    done
}

if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
    return 0
fi

run_early_list_mode "$@"
init_colors
if [ ! -r scripts/parameters.sh ]; then
    status_error "scripts/parameters.sh is not readable here. Start hash-cracker from its own directory: cd /path/to/hash-cracker && ./hash-cracker.sh"
    exit 1
fi
umask 077
trap cleanup_session_state EXIT
source scripts/parameters.sh "$@"

if [ -n "$CAMPAIGN_PLAN" ]; then
    run_campaign_plan "$CAMPAIGN_PLAN" "$CAMPAIGN_OUTPUT"
    exit $?
fi

if [ "$RESULTS" = ' ' ]; then
    run_results "$CAMPAIGN_OUTPUT"
    exit $?
fi

status_heading "Preparing session stats (counting potfile and input hashes)..."
if ! init_session_stats; then
    exit 1
fi

if [ -n "$CAMPAIGN_EXECUTE" ] || [ -n "$CAMPAIGN_RESUME" ]; then
    if [ -n "$CAMPAIGN_RESUME" ]; then
        run_campaign_execute "$CAMPAIGN_RESUME" 'Resuming'
    else
        run_campaign_execute "$CAMPAIGN_EXECUTE" 'Executing'
    fi
    exit $?
fi

if [ "$JOBLIST" = ' ' ]; then
    print_job_list
    exit 0
fi

if [ "$PRESETLIST" = ' ' ]; then
    print_preset_list
    exit 0
fi

if [ "$SELFTEST" = ' ' ]; then
    run_self_test
    exit $?
fi

if [ -n "${PRESETMODE:-}" ] && [ -n "${JOBMODE:-}" ]; then
    status_error "Use either --preset or --job, not both."
    exit 1
fi

if [ -n "${PRESETMODE:-}" ]; then
    run_preset_mode "$PRESETMODE"
    exit $?
fi

if [ -n "${JOBMODE:-}" ]; then
    run_single_job_mode "$JOBMODE"
    exit $?
fi

menu "$@"
