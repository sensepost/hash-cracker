#!/bin/bash
# Author: crypt0rr - https://github.com/crypt0rr/
if [ -f "$WORDLIST" ]; then
    echo "Wordlist" "$WORDLIST" "selected."
else
    echo "Wordlist 1 does not exist, edit static configuration in 'hash-cracker.conf'."
    exit 1
fi
