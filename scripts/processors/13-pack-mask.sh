#!/bin/bash
# Author: crypt0rr - https://github.com/crypt0rr/

# Requirements
processor_bootstrap

# Temporary Files
tmp=$(dryrun_tempfile packmask-1)
tmp2=$(dryrun_tempfile packmask-2)
tmp3=$(dryrun_tempfile packmask-3)
trap 'processor_interrupt "$tmp" "$tmp2" "$tmp3"' INT TERM
trap 'processor_cleanup "$tmp" "$tmp2" "$tmp3"' EXIT

# Logic
if dry_run_enabled; then
    dryrun_note "would extract unique plaintexts from $POTFILE to $tmp"
    dryrun_note "would run python3 statsgen/maskgen to produce $tmp3 with masks of at most $MASK_SECONDS seconds at $MASK_SPEED guesses per second"
elif campaign_reuse_preserved_inputs "$tmp3"; then
    :
elif [ "${CAMPAIGN_INPUT_REUSE_ERROR:-0}" -ne 0 ]; then
    exit 1
else
    if ! processor_extract_plaintexts "$POTFILE" | LC_ALL=C sort -u | tee "$tmp" &>/dev/null; then
        status_error "PACK mask plaintext extraction failed."
        exit 1
    fi
    processor_require_candidates "$tmp" "PACK mask input" || exit 1
    if ! processor_run python3 scripts/extensions/pack/statsgen.py "$tmp" -o "$tmp2"; then
        status_error "PACK statistics generation failed."
        exit 1
    fi
    # maskgen stops after the mask that passes the target time. Without a limit
    # per mask, that one can run for years.
    status_heading "Selecting masks of at most $MASK_SECONDS seconds each, at $MASK_SPEED guesses per second (MASK_SECONDS, MASK_SPEED)."
    if ! processor_run python3 scripts/extensions/pack/maskgen.py "$tmp2" --targettime "$MASK_SECONDS" --maxtime "$MASK_SECONDS" --optindex -q --pps "$MASK_SPEED" --minlength=2 -o "$tmp3"; then
        status_error "PACK mask generation failed."
        exit 1
    fi
    if [ ! -s "$tmp3" ]; then
        status_error "No mask of the cracked passwords fits in $MASK_SECONDS seconds. Set MASK_SECONDS higher, or crack more hashes first."
        exit 1
    fi
fi

campaign_register_generated_inputs "$tmp3" || exit 1

hashcat_base -a 3 "$tmp3"
echo -e "\nPACK mask processing done\n"
