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
    dryrun_note "would run python3 statsgen/maskgen to produce $tmp3"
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
    if [ "$MACHINE" == "Mac" ]; then
        if ! processor_run python3 scripts/extensions/pack-mac/statsgen.py "$tmp" -o "$tmp2"; then
            status_error "PACK statistics generation failed."
            exit 1
        fi
        if ! processor_run python3 scripts/extensions/pack-mac/maskgen.py "$tmp2" --targettime 1000 --optindex -q --pps 14000000000 --minlength=2 -o "$tmp3"; then
            status_error "PACK mask generation failed."
            exit 1
        fi
    else
        if ! processor_run python3 scripts/extensions/pack-linux/statsgen.py "$tmp" -o "$tmp2"; then
            status_error "PACK statistics generation failed."
            exit 1
        fi
        if ! processor_run python3 scripts/extensions/pack-linux/maskgen.py "$tmp2" --targettime 1000 --optindex -q --pps 14000000000 --minlength=2 -o "$tmp3"; then
            status_error "PACK mask generation failed."
            exit 1
        fi
    fi
    processor_require_candidates "$tmp3" "PACK mask output" || exit 1
fi

campaign_register_generated_inputs "$tmp3" || exit 1

hashcat_base -a 3 "$tmp3"
echo -e "\nPACK mask processing done\n"
