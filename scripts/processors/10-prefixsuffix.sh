#!/bin/bash
# Author: crypt0rr - https://github.com/crypt0rr/

# Requirements
processor_bootstrap
common_substr_bin="${COMMON_SUBSTR_BIN:-scripts/extensions/common-substr-linux}"

# Temporary Files
tmp=$(dryrun_tempfile prefixsuffix-1)
tmp2=$(dryrun_tempfile prefixsuffix-2)
tmp3=$(dryrun_tempfile prefixsuffix-3)
tmp4=$(dryrun_tempfile prefixsuffix-4)
trap 'processor_interrupt "$tmp" "$tmp2" "$tmp3" "$tmp4"' INT TERM
trap 'processor_cleanup "$tmp" "$tmp2" "$tmp3" "$tmp4"' EXIT

# Logic
if dry_run_enabled; then
    dryrun_note "would extract plaintexts from $POTFILE to $tmp"
    if [ "$MACHINE" == "Mac" ]; then
        dryrun_note "would run common-substr-mac prefix/suffix generation into $tmp3 and $tmp4"
    else
        dryrun_note "would run common-substr-linux prefix/suffix generation into $tmp3 and $tmp4"
    fi
elif campaign_reuse_preserved_inputs "$tmp3" "$tmp4"; then
    :
elif [ "${CAMPAIGN_INPUT_REUSE_ERROR:-0}" -ne 0 ]; then
    exit 1
else
    if ! processor_extract_plaintexts "$POTFILE" | tee "$tmp" &>/dev/null; then
        status_error "Prefix/suffix plaintext extraction failed."
        exit 1
    fi
    if ! {
        LC_ALL=C sort "$tmp" | tee "$tmp2" &>/dev/null \
            && "$common_substr_bin" -n -p -f "$tmp2" >"$tmp3" \
            && "$common_substr_bin" -n -s -f "$tmp2" >"$tmp4" \
            && rm -f -- "$tmp2" "$tmp"
    }; then
        status_error "Prefix/suffix helper preprocessing failed."
        exit 1
    fi
    processor_require_candidates "$tmp3" "Prefix output" || exit 1
    processor_require_candidates "$tmp4" "Suffix output" || exit 1
fi

campaign_register_generated_inputs "$tmp3" "$tmp4" || exit 1

hashcat_base -a1 "$tmp3" "$tmp4"
hashcat_base -a1 "$tmp4" "$tmp3"
echo -e "\nPrefix suffix processing done\n"
