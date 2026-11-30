#!/bin/bash

trap 'processor_interrupt' INT TERM
processor_bootstrap

if ! IFS= read_prompt 'Token mask (use ?1 through ?8 for token files, or press Enter for the demo): ' TOKEN_MASK; then
    exit 1
fi
if [ -z "$TOKEN_MASK" ]; then
    TOKEN_MASK_FILE="$PWD/examples/token-mask.tokenset"
    if [ ! -f "$TOKEN_MASK_FILE" ] || [ ! -r "$TOKEN_MASK_FILE" ] || [ ! -s "$TOKEN_MASK_FILE" ]; then
        status_error "Unable to read the bundled token set: $TOKEN_MASK_FILE"
        exit 1
    fi
    status_heading 'Demo: one entry from the bundled token set followed by one digit.'
    "$HASHCAT" --stdout --quiet --restore-disable --logfile-disable -a 13 -1 "$TOKEN_MASK_FILE" -- '?1?d'
    exit $?
fi

# Consume ?? as one literal so it cannot be mistaken for a custom slot.
TOKEN_MASK_REST="$TOKEN_MASK"
TOKEN_MASK_SLOTS=()
while [[ "$TOKEN_MASK_REST" == *\?* ]]; do
    TOKEN_MASK_REST="${TOKEN_MASK_REST#*\?}"
    case "${TOKEN_MASK_REST:0:1}" in
        [1-8]) TOKEN_MASK_SLOTS[${TOKEN_MASK_REST:0:1}]=1 ;;
    esac
    TOKEN_MASK_REST="${TOKEN_MASK_REST:1}"
done

TOKEN_MASK_ARGS=(-a 13)
for TOKEN_MASK_SLOT in {1..8}; do
    if [ -z "${TOKEN_MASK_SLOTS[TOKEN_MASK_SLOT]:-}" ]; then
        continue
    fi
    if ! IFS= read_prompt "Token file for ?$TOKEN_MASK_SLOT: " TOKEN_MASK_FILE; then
        exit 1
    fi
    if [ -z "$TOKEN_MASK_FILE" ]; then
        status_error "Select a token file for ?$TOKEN_MASK_SLOT."
        exit 1
    fi
    if [[ "$TOKEN_MASK_FILE" != /* ]]; then
        TOKEN_MASK_FILE="$PWD/$TOKEN_MASK_FILE"
    fi
    if [ ! -f "$TOKEN_MASK_FILE" ] || [ ! -r "$TOKEN_MASK_FILE" ] || [ ! -s "$TOKEN_MASK_FILE" ]; then
        status_error "Token file for ?$TOKEN_MASK_SLOT must be a readable, nonempty regular file: $TOKEN_MASK_FILE"
        exit 1
    fi
    TOKEN_MASK_ARGS+=("-$TOKEN_MASK_SLOT" "$TOKEN_MASK_FILE")
done
if [ "${#TOKEN_MASK_ARGS[@]}" -eq 2 ]; then
    status_error 'Include at least one custom slot (?1 through ?8) in the Token Mask.'
    exit 1
fi

while true; do
    if ! read_prompt 'Enable increment by mask positions? [y/N] ' TOKEN_MASK_INCREMENT; then
        exit 1
    fi
    case "$TOKEN_MASK_INCREMENT" in
        [Yy])
            TOKEN_MASK_ARGS+=(--increment)
            break
            ;;
        '' | [Nn]) break ;;
        *) status_error 'Choose y or n for increment.' ;;
    esac
done

# The Token Mask device engine requires the pure kernel for some hash modes.
KERNEL='' hashcat_base "${TOKEN_MASK_ARGS[@]}" -- "$TOKEN_MASK"
