#!/bin/bash
# Author: crypt0rr - https://github.com/crypt0rr/

# Requirements
processor_bootstrap

# Rules
source scripts/rules/rules.config
RULELIST=("$big" "$fbfull" "$d3ad0ne" "$d3adhob0" "$digits1" "$digits2" "$digits3" "$dive" "$fordyv1" "$generated2" "$generated3" "$hob064" "$huge" "$leetspeak" "$NSAKEYv2" "$ORTRTS" "$OUTD" "$pantag" "$passwordpro" "$rockyou30000" "$techtrip2" "$tenKrules" "$toggles1" "$toggles2" "$toprules2020" "$TOXIC10k" "$TOXICSP" "$williamsuper")

# Temporary Files
tmp=$(dryrun_tempfile usernames)
trap 'processor_interrupt "$tmp"' INT TERM
trap 'processor_cleanup "$tmp"' EXIT

# Logic
if dry_run_enabled; then
    dryrun_note "would extract unique usernames from $HASHLIST into $tmp"
elif campaign_reuse_preserved_inputs "$tmp"; then
    :
elif [ "${CAMPAIGN_INPUT_REUSE_ERROR:-0}" -ne 0 ]; then
    exit 1
else
    if ! LC_ALL=C cut -d '\' -f2 "$HASHLIST" | LC_ALL=C awk -F: '{print $1}' | LC_ALL=C sort -u >"$tmp"; then
        status_error "Username extraction failed."
        exit 1
    fi
    processor_require_file "$tmp" "Username output" || exit 1
fi

campaign_register_generated_inputs "$tmp" || exit 1
hashcat_base "$tmp"
for RULE in "${RULELIST[@]}"; do
    hashcat_base "$tmp" -r "$RULE" "$LOOPBACK"
done
echo -e "\nUsername as Password processing with rules done\n"
