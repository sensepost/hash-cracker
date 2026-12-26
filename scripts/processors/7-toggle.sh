#!/bin/bash
# Author: crypt0rr - https://github.com/crypt0rr/

# Interrupt handling
trap 'processor_interrupt' INT TERM

# Requirements
processor_bootstrap

# Single or multiple wordlist
read_prompt "Single or Multiple wordlist mode? S/M: " MODE "Unable to read the wordlist mode." || exit 1

if ! processor_select_wordlist_mode "$MODE"; then
    exit 1
fi

# Rules
source scripts/rules/rules.config
source scripts/rules/unique/jobs.config
RULELIST=("${JOB_7_RULES[@]}")

# Logic (toggles2 contains all rules of toggles1)
for RULE in "${RULELIST[@]}"; do
    hashcat_base "$WORDLIST" -r "$toggles2" -r "$RULE" "$LOOPBACK"
done
echo -e "\nToggle processing done\n"
