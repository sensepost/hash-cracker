#!/bin/bash

# Optional dependencies are validated per selected menu option in hash-cracker.sh.
case "$(uname -m)" in
    aarch64 | arm64) helper_platform=linux-arm64 ;;
    *) helper_platform=linux ;;
esac
# shellcheck disable=SC2034
COMMON_SUBSTR_BIN="${COMMON_SUBSTR_BIN:-scripts/extensions/common-substr-$helper_platform}"
# shellcheck disable=SC2034
MKPASS_BIN="${MKPASS_BIN:-scripts/extensions/mkpass-$helper_platform}"

if [ -n "${CEWL:-}" ] && [ -x "$CEWL" ]; then
    :
elif command -v cewl >/dev/null 2>&1; then
    # shellcheck disable=SC2034
    CEWL=$(command -v cewl)
else
    # shellcheck disable=SC2034
    CEWL=''
fi
