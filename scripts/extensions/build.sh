#!/bin/bash
# Build the helper programs of options 10, 11, and 17 from their sources, which are pinned to a commit.
# The same Go version writes the same bytes on every computer, so CI can compare them with SHA256SUMS.
# This is a maintainer tool. It needs Go and a network connection. Usage: build.sh [DIRECTORY]
set -euo pipefail

output="${1:-$(dirname "${BASH_SOURCE[0]}")}"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
build="$(mktemp -d)"
# Go writes the Go version that it downloads as read-only files.
trap 'chmod -R u+w "$build"; rm -rf -- "$build"' EXIT
cd "$build"

# Settings of the user must not change the result.
export GOENV=off GOFLAGS='-trimpath -modcacherw' GOTOOLCHAIN=go1.27.4 CGO_ENABLED=0
export GOMODCACHE="$build/modules" GOCACHE="$build/cache" GOWORK=off
export GOAMD64=v1 GOARM64=v8.0 GOEXPERIMENT='' LC_ALL=C

# build_helper NAME PACKAGE@COMMIT
function build_helper() {
    local target program

    for target in linux/amd64/linux linux/arm64/linux-arm64 darwin/arm64/mac; do
        IFS=/ read -r GOOS GOARCH target <<<"$target"
        export GOOS GOARCH
        # "go install" cannot write programs for other systems to a chosen directory, so find the result.
        GOPATH="$build/$1-$target" go install -ldflags='-s -w' "$2"
        program="$(find "$build/$1-$target/bin" -type f)"
        install -m 0755 "$program" "$output/$1-$target"
    done
}

build_helper common-substr github.com/sensepost/common-substr@a43aedc2e423228f66f8ed186a40cf0a9d02ee40
build_helper mkpass github.com/bujimuji/markov-passwords/cmd/markov-passwords@93fb3a700c93fcb41161b991cadbb55c3b7b0bb5

cd "$output"
if command -v sha256sum >/dev/null 2>&1; then
    sha256sum common-substr-* mkpass-*
else
    shasum -a 256 common-substr-* mkpass-*
fi >SHA256SUMS
cat SHA256SUMS
