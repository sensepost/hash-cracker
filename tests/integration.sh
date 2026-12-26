#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

if [ -n "${HASHCAT_INTEGRATION_HASHCAT:-}" ]; then
    HASHCAT_BIN="$(command -v "$HASHCAT_INTEGRATION_HASHCAT" 2>/dev/null || true)"
else
    HASHCAT_BIN="$(command -v hashcat 2>/dev/null || true)"
fi

if [ -z "$HASHCAT_BIN" ] || [ ! -x "$HASHCAT_BIN" ]; then
    echo "[integration] executable Hashcat is required; set HASHCAT_INTEGRATION_HASHCAT to its path." >&2
    exit 1
fi

INTEGRATION_DEVICE="${HASHCAT_INTEGRATION_DEVICE:-1}"
REQUIRE_GPU="${HASHCAT_INTEGRATION_REQUIRE_GPU:-0}"
TEST_TOKEN_MASK="${HASHCAT_INTEGRATION_TOKEN_MASK:-0}"
case "$REQUIRE_GPU" in
    0 | 1) ;;
    *)
        echo "[integration] HASHCAT_INTEGRATION_REQUIRE_GPU must be 0 or 1." >&2
        exit 1
        ;;
esac
case "$TEST_TOKEN_MASK" in
    0 | 1) ;;
    *)
        echo "[integration] HASHCAT_INTEGRATION_TOKEN_MASK must be 0 or 1." >&2
        exit 1
        ;;
esac

HASHCAT_VERSION="$("$HASHCAT_BIN" --version 2>&1 | head -n 1)"
echo "[integration] $HASHCAT_VERSION"

HASHCAT_INFO="$("$HASHCAT_BIN" -I 2>&1)" || {
    echo "[integration] Hashcat backend discovery failed." >&2
    printf '%s\n' "$HASHCAT_INFO" >&2
    exit 1
}

if ! command -v script >/dev/null 2>&1; then
    echo "[integration] the Linux 'script' utility is required to provide a terminal for Hashcat." >&2
    exit 1
fi

if [ "$REQUIRE_GPU" = '1' ] && [ "$TEST_TOKEN_MASK" = '0' ] && ! grep -Eq 'Type[. ]*:[[:space:]]+GPU' <<<"$HASHCAT_INFO"; then
    echo "[integration] a GPU backend is required for this run, but Hashcat reported none." >&2
    printf '%s\n' "$HASHCAT_INFO" >&2
    exit 1
fi
if [ "$REQUIRE_GPU" = '1' ] && [ "$TEST_TOKEN_MASK" = '1' ] && ! awk -v devices="$INTEGRATION_DEVICE" '
    /^[[:space:]]*[[:alpha:]].* Info:/ { gpu_backend = ($1 == "CUDA" || $1 == "HIP") }
    /^[[:space:]]*Backend Device ID #[0-9]+/ {
        id = substr($4, 2) + 0
        if (gpu_backend) gpus[id] = 1
    }
    /^[[:space:]]*Type[. ]*:[[:space:]]+GPU/ { gpus[id] = 1 }
    END {
        count = split(devices, selected, ",")
        if (!count) exit 1
        for (i = 1; i <= count; i++) {
            if (!gpus[selected[i] + 0]) exit 1
        }
    }
' <<<"$HASHCAT_INFO"; then
    echo "[integration] select only GPU device IDs for the Token Mask GPU check." >&2
    printf '%s\n' "$HASHCAT_INFO" >&2
    exit 1
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/hash-cracker-integration.XXXXXX")"
cleanup() {
    rm -rf -- "$TMP_DIR"
}
trap cleanup EXIT

INPUT_DIR="$TMP_DIR/inputs with spaces"
LOG_DIR="$TMP_DIR/logs"
HASHLIST="$INPUT_DIR/hashes.txt"
POTFILE="$INPUT_DIR/potfile.txt"
WORDLIST="$INPUT_DIR/first wordlist.txt"
WORDLIST2="$INPUT_DIR/second wordlist.txt"
CONFIG_PATH="$TMP_DIR/hash-cracker.conf"
HASHCAT_WRAPPER="$TMP_DIR/hashcat-wrapper"
SESSION_COUNTER="$TMP_DIR/hashcat-session-counter"
HASH='5f4dcc3b5aa765d61d8327deb882cf99'
COMBINATOR_HASH='4594e41c9841aef79e064bcd75c9b7ee'
MASK_HASH='0cc175b9c0f1b6a831c399e269772661'
HYBRID_HASH='69b651400e51e98c6f3c510a3a9881bf'

mkdir -p "$INPUT_DIR" "$LOG_DIR" "$TMP_DIR/home"
printf 'password\n' >"$WORDLIST"
printf 'word\n' >"$WORDLIST2"

{
    printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail'
    printf 'if [ "$#" -eq 1 ] && { [ "$1" = --help ] || [ "$1" = -hh ]; }; then exec %q "$@"; fi\n' "$HASHCAT_BIN"
    printf 'COUNTER_FILE=%q\n' "$SESSION_COUNTER"
    printf '%s\n' 'counter=0' 'if [ -s "$COUNTER_FILE" ]; then read -r counter <"$COUNTER_FILE"; fi'
    printf '%s\n' 'counter=$((counter + 1))' 'printf "%s\\n" "$counter" >"$COUNTER_FILE"'
    printf 'exec %q "--session=hash-cracker-integration-$counter" "$@"\n' "$HASHCAT_BIN"
} >"$HASHCAT_WRAPPER"
chmod 700 "$HASHCAT_WRAPPER"

{
    printf 'HASHCAT=(%q)\n' "$HASHCAT_WRAPPER"
    printf 'DEVICE=%q\n' "$INTEGRATION_DEVICE"
    printf 'HASHTYPE=0\n'
    printf 'HASHLIST=%q\n' "$HASHLIST"
    printf 'POTFILE=%q\n' "$POTFILE"
    printf 'WORDLIST=%q\n' "$WORDLIST"
    printf 'WORDLIST2=%q\n' "$WORDLIST2"
} >"$CONFIG_PATH"

echo "[integration] searching the hash types of the real Hashcat"
FOUND_TYPES="$(HOME="$TMP_DIR/home" HASH_CRACKER_CONFIG="$CONFIG_PATH" ./hash-cracker.sh --search md5 2>&1)" || true
if ! grep -Eq '^ *0 \| MD5$' <<<"$FOUND_TYPES" || grep -Fq 'bundled list' <<<"$FOUND_TYPES"; then
    echo "[integration] --search did not read the hash types from Hashcat." >&2
    printf '%s\n' "$FOUND_TYPES" >&2
    exit 1
fi

echo "[integration] counting the results for a plain and an NTDS hashlist with the real Hashcat"
RESULTS_DIR="$TMP_DIR/results"
mkdir "$RESULTS_DIR"
LM_EMPTY=aad3b435b51404eeaad3b435b51404ee
CRACKED_NT=1d863479e1ab3bd62a2bfafa1abaa2dd
OTHER_NT='167455b569310e09f2adb89607e1fc45 7970d4a67bf3fddee113bd5ecc11e790'
printf '%s\n' "$CRACKED_NT" ${OTHER_NT} "$CRACKED_NT" >"$RESULTS_DIR/plain"
# The first line is not a hash. Hashcat then prints a message between its results.
{
    printf '%s\n' '[*] Dumping Domain Credentials (domain\uid:rid:lmhash:nthash)' \
        "CORP\\alice:1100:$LM_EMPTY:$CRACKED_NT:::" "CORP\\bob:1101:$LM_EMPTY:$CRACKED_NT:::"
    printf "CORP\\\\%s:1102:$LM_EMPTY:%s:::\\n" erin "${OTHER_NT% *}" frans "${OTHER_NT% *}" 'WS01$' "${OTHER_NT#* }"
} >"$RESULTS_DIR/ntds"
printf '%s\n' "$CRACKED_NT:Welcome01" '149f739c087e18fdda24ab005a1086bf:other project' >"$RESULTS_DIR/pot"
for RESULTS_LIST in plain ntds; do
    sed -e 's/^HASHTYPE=.*/HASHTYPE=1000/' -e '/^HASHLIST=/d' -e '/^POTFILE=/d' "$CONFIG_PATH" >"$RESULTS_DIR/$RESULTS_LIST.conf"
    printf 'HASHLIST=%q\nPOTFILE=%q\n' "$RESULTS_DIR/$RESULTS_LIST" "$RESULTS_DIR/pot" >>"$RESULTS_DIR/$RESULTS_LIST.conf"
    env HOME="$TMP_DIR/home" HASH_CRACKER_CONFIG="$RESULTS_DIR/$RESULTS_LIST.conf" NO_COLOR=1 ./hash-cracker.sh --no-session-log \
        --results --output "$RESULTS_DIR/$RESULTS_LIST.cracked" >"$RESULTS_DIR/$RESULTS_LIST.log" 2>&1 || true
done
if ! grep -Fq 'Hashes:    1 of 3 cracked (33.3%)' "$RESULTS_DIR/plain.log" \
    || [ "$(cat "$RESULTS_DIR/plain.cracked")" != "$CRACKED_NT:Welcome01" ] \
    || ! grep -Fq 'Hashes:    1 of 3 cracked (33.3%)' "$RESULTS_DIR/ntds.log" \
    || ! grep -Fq 'Accounts:  2 of 5 cracked (40.0%)' "$RESULTS_DIR/ntds.log" \
    || [ "$(cat "$RESULTS_DIR/ntds.cracked")" != "CORP\\alice:$CRACKED_NT:Welcome01"$'\n'"CORP\\bob:$CRACKED_NT:Welcome01" ]; then
    echo "[integration] --results gave wrong numbers or wrong cracked lines." >&2
    tail -n 5 "$RESULTS_DIR"/*.log "$RESULTS_DIR"/*.cracked >&2
    exit 1
fi

run_hash_cracker() {
    local name="$1"
    local input="$2"
    local command="$3"
    local run_log="$TMP_DIR/$name.log"

    echo "[integration] running the real Hashcat $name path"
    if [ -n "$input" ]; then
        if ! printf '%s' "$input" | script -qefc "$command" "$run_log" >/dev/null 2>&1; then
            echo "[integration] $name execution failed." >&2
            cat "$run_log" >&2
            exit 1
        fi
    elif ! script -qefc "$command" "$run_log" >/dev/null 2>&1; then
        echo "[integration] $name execution failed." >&2
        cat "$run_log" >&2
        exit 1
    fi
}

assert_cracked() {
    local name="$1"
    local hash="$2"
    local plaintext="$3"
    local run_log="$TMP_DIR/$name.log"

    if ! grep -Fxq "${hash}:${plaintext}" "$POTFILE"; then
        echo "[integration] $name did not write the expected result to the potfile." >&2
        cat "$run_log" >&2
        echo "[integration] potfile contents:" >&2
        cat "$POTFILE" >&2
        exit 1
    fi
}

set_hash_case() {
    local hash="$1"

    printf '%s\n' "$hash" >"$HASHLIST"
    : >"$POTFILE"
}

printf -v WORDLIST_COMMAND 'env HOME=%q HASH_CRACKER_CONFIG=%q SESSION_LOG_DIR=%q NO_COLOR=1 ./hash-cracker.sh --job 2' \
    "$TMP_DIR/home" "$CONFIG_PATH" "$LOG_DIR"
set_hash_case "$HASH"
run_hash_cracker wordlist-rules $'S\n' "$WORDLIST_COMMAND"
assert_cracked wordlist-rules "$HASH" password

NO_MATCH_HASH='15f5435928a7b9d8cdec668bb8e26851'
set_hash_case "$NO_MATCH_HASH"
run_hash_cracker wordlist-rules-exhausted $'S\n' "$WORDLIST_COMMAND"
if ! grep -Fq 'Hashcat attack exhausted its candidates.' "$TMP_DIR/wordlist-rules-exhausted.log"; then
    echo "[integration] no-match Hashcat exhaustion was not reported as a completed search." >&2
    cat "$TMP_DIR/wordlist-rules-exhausted.log" >&2
    exit 1
fi
if ! grep -Fq 'Job 2 (Light rules) completed in ' "$TMP_DIR/wordlist-rules-exhausted.log"; then
    echo "[integration] no-match wordlist job did not complete normally." >&2
    cat "$TMP_DIR/wordlist-rules-exhausted.log" >&2
    exit 1
fi
if grep -Fxq "${NO_MATCH_HASH}:password" "$POTFILE"; then
    echo "[integration] no-match fixture unexpectedly appeared in the potfile." >&2
    exit 1
fi

printf -v MASK_COMMAND 'env HOME=%q HASH_CRACKER_CONFIG=%q SESSION_LOG_DIR=%q NO_COLOR=1 ./hash-cracker.sh --job 21' \
    "$TMP_DIR/home" "$CONFIG_PATH" "$LOG_DIR"
set_hash_case "$MASK_HASH"
run_hash_cracker mask $'1\ny\n' "$MASK_COMMAND"
assert_cracked mask "$MASK_HASH" a

printf -v HYBRID_COMMAND 'env HOME=%q HASH_CRACKER_CONFIG=%q SESSION_LOG_DIR=%q NO_COLOR=1 ./hash-cracker.sh --job 6' \
    "$TMP_DIR/home" "$CONFIG_PATH" "$LOG_DIR"
set_hash_case "$HYBRID_HASH"
run_hash_cracker hybrid $'S\n' "$HYBRID_COMMAND"
assert_cracked hybrid "$HYBRID_HASH" 'Password 0000'

printf -v COMBINATOR_COMMAND 'env HOME=%q HASH_CRACKER_CONFIG=%q SESSION_LOG_DIR=%q NO_COLOR=1 START=8 ./hash-cracker.sh --job 8' \
    "$TMP_DIR/home" "$CONFIG_PATH" "$LOG_DIR"
set_hash_case "$COMBINATOR_HASH"
run_hash_cracker combinator '' "$COMBINATOR_COMMAND"
assert_cracked combinator "$COMBINATOR_HASH" passwordword

echo "[integration] real Hashcat mask, wordlist/rules, hybrid, and combinator executions passed"

if [ "$TEST_TOKEN_MASK" = '1' ]; then
    assert_token_recovered() {
        local name="$1" hash="$2" plaintext="$3" recovered
        if ! recovered=$(grep -F -- "$hash:" "$POTFILE" | python3 scripts/plaintexts.py) \
            || [ "$recovered" != "$plaintext" ]; then
            echo "[integration] $name did not recover the expected plaintext bytes." >&2
            cat "$TMP_DIR/$name.log" "$POTFILE" >&2
            exit 1
        fi
    }

    TOKEN_FILE="$INPUT_DIR/-custom tokens.txt"
    printf '%s\n' 'é' 'é:' '👩‍💻' >"$TOKEN_FILE"
    printf -v TOKEN_COMMAND 'env HOME=%q HASH_CRACKER_CONFIG=%q SESSION_LOG_DIR=%q NO_COLOR=1 ./hash-cracker.sh --job=23' \
        "$TMP_DIR/home" "$CONFIG_PATH" "$LOG_DIR"

    TOKEN_HASH='c087a2f7d435c47495cf528032cd99c4'
    printf -v TOKEN_INPUT '%s\n' '--?1?1' "$TOKEN_FILE" ''
    set_hash_case "$TOKEN_HASH"
    run_hash_cracker token-mask-fixed "$TOKEN_INPUT" "$TOKEN_COMMAND"
    assert_token_recovered token-mask-fixed "$TOKEN_HASH" '--é:👩‍💻'
    if [ "$REQUIRE_GPU" = '1' ] && ! grep -Fq 'tokenmask: device engine, 1 mask(s), about ' "$TMP_DIR/token-mask-fixed.log"; then
        echo "[integration] Token Mask did not use the device engine to expand tokens." >&2
        cat "$TMP_DIR/token-mask-fixed.log" >&2
        exit 1
    fi

    TOKENSETS_DIR="${HASHCAT_INTEGRATION_TOKENSETS:-$(dirname "$HASHCAT_BIN")/tokensets}"
    EMOJI_FILE="$TOKENSETS_DIR/emoji.tokenset"
    if [ ! -r "$EMOJI_FILE" ]; then
        echo "[integration] upstream emoji.tokenset is required; set HASHCAT_INTEGRATION_TOKENSETS to its directory." >&2
        exit 1
    fi
    EMOJI_HASH='84ac9c9c7585b83c022aeeb19bfe017a'
    set_hash_case "$EMOJI_HASH"
    printf -v TOKEN_INPUT '%s\n' '?1?d' "$EMOJI_FILE" 'n'
    run_hash_cracker token-mask-exhausted "$TOKEN_INPUT" "$TOKEN_COMMAND"
    if [ -s "$POTFILE" ] || ! grep -Fq 'Hashcat attack exhausted its candidates.' "$TMP_DIR/token-mask-exhausted.log"; then
        echo "[integration] fixed-length Token Mask did not exhaust without a match." >&2
        cat "$TMP_DIR/token-mask-exhausted.log" "$POTFILE" >&2
        exit 1
    fi

    set_hash_case "$EMOJI_HASH"
    printf -v TOKEN_INPUT '%s\n' '?1?d' "$EMOJI_FILE" 'y'
    run_hash_cracker token-mask-increment "$TOKEN_INPUT" "$TOKEN_COMMAND"
    assert_token_recovered token-mask-increment "$EMOJI_HASH" '👩‍💻'

    printf 'HASHTYPE=500\n' >>"$CONFIG_PATH"
    HOST_HASH='$1$tokentes$jBrfcZvvqyGJa8ILuoy9e0'
    set_hash_case "$HOST_HASH"
    printf -v TOKEN_INPUT '%s\n' '?1' "$TOKEN_FILE" 'n'
    run_hash_cracker token-mask-host "$TOKEN_INPUT" "$TOKEN_COMMAND"
    assert_token_recovered token-mask-host "$HOST_HASH" 'é'
    if ! grep -Fq 'tokenmask: host engine' "$TMP_DIR/token-mask-host.log"; then
        echo "[integration] Token Mask did not report the host engine for the slow mode." >&2
        cat "$TMP_DIR/token-mask-host.log" >&2
        exit 1
    fi
    echo "[integration] real Hashcat Token Mask fixed-length, exhaustion, increment and host-engine checks passed"
else
    python3 tests/integration_campaign.py "$HASHCAT_BIN"
fi
