#!/bin/bash
# Author: crypt0rr - https://github.com/crypt0rr/

# Requirements
processor_bootstrap
mkpass_bin="$(markov_helper_path)"

# Rules
source scripts/rules/rules.config
RULELIST=("$rule3" "$rockyou30000" "$ORTRTS" "$fbfull" "$pantag" "$OUTD" "$techtrip2" "$TOXICSP" "$passwordpro" "$d3ad0ne" "$d3adhob0" "$generated2" "$toprules2020" "$hob064" "$leetspeak")

# Temporary Files
tmp=$(dryrun_tempfile markov-1)
tmp2=$(dryrun_tempfile markov-2)
trap 'processor_interrupt "$tmp" "$tmp2"' INT TERM
trap 'processor_cleanup "$tmp" "$tmp2"' EXIT

# Logic
while true; do
    if ! read -r -p "Use potfile (p) or wordlist (w): " LIST; then
        status_error "Unable to read the Markov source choice."
        exit 1
    fi
    if [ "$LIST" = 'p' ]; then
        plaintext_source=potfile
        LIST=$POTFILE
        break
    elif [ "$LIST" = 'w' ]; then
        source scripts/selectors/wordlist.sh
        plaintext_source=wordlist
        LIST=$WORDLIST
        break
    fi
    echo -e "Try again...\n"
done

read_prompt "Minimum password (length) character limit: " NGRAM "Unable to read the Markov minimum length." || exit 1
read_prompt "Amount of passwords to create: " AMOUNT "Unable to read the Markov password amount." || exit 1

if dry_run_enabled; then
    dryrun_note "would extract unique source words from $LIST into $tmp"
    if [ "$MACHINE" == "Mac" ]; then
        dryrun_note "would run mkpass-mac with ngram=$NGRAM amount=$AMOUNT and save unique passwords into $tmp2"
    else
        dryrun_note "would run mkpass-linux with ngram=$NGRAM amount=$AMOUNT and save unique passwords into $tmp2"
    fi
else
    if ! processor_extract_plaintexts "$LIST" "$plaintext_source" | LC_ALL=C sort -u | tee "$tmp" &>/dev/null; then
        status_error "Markov source extraction failed."
        exit 1
    fi
    if ! "$mkpass_bin" -infile "$tmp" -ngram "$NGRAM" -m "$AMOUNT" | LC_ALL=C sort -u >"$tmp2"; then
        status_error "Markov helper failed."
        exit 1
    fi
    processor_require_file "$tmp2" "Markov output" || exit 1
    status_heading "Markov passwords: $(wc -l <"$tmp2" | tr -d '[:space:]') unique of $AMOUNT requested."
    rm -f -- "$tmp"
fi

while true; do
    if ! read -r -p "Use rules? (y/n): " USERULES; then
        status_error "Unable to read the Markov rules choice."
        exit 1
    fi
    if [[ $USERULES =~ ^[Yy]$ ]]; then
        for RULE in "${RULELIST[@]}"; do
            hashcat_base "$tmp2" -r "$RULE" "$LOOPBACK"
        done
        if ! dry_run_enabled; then
            rm -f -- "$tmp2"
        fi
        break
    elif [[ $USERULES =~ ^[Nn]$ ]]; then
        hashcat_base "$tmp2"
        if ! dry_run_enabled; then
            rm -f -- "$tmp2"
        fi
        break
    fi
    echo -e "Try again...\n"
done

echo -e "\nMarkov-chain processing done\n"
