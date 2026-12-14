#!/bin/bash
# Which OCCTSwift symbols the demo refers to, so that a rewrite loses none without anyone seeing.
#
#   api-coverage.sh dump FILE   write the symbols the demo refers to now
#   api-coverage.sh diff FILE   list what FILE refers to and the demo no longer does
#
# Each run builds the demo into a new scratch directory, so no stale index is counted. That
# compiles every dependency and takes a few minutes. Needs the checkout directory to be named
# OCCTSwiftViewport (see ../README.md).
set -euo pipefail

command=${1:-}
file=${2:-}
if [[ $command != dump && $command != diff ]] || [[ -z $file ]]; then
    echo "usage: $0 dump|diff FILE" >&2
    exit 2
fi
if [[ $command == diff && ! -r $file ]]; then
    echo "$0: cannot read $file" >&2
    exit 2
fi

scripts=$(cd "$(dirname "$0")" && pwd)
package=$(dirname "$scripts")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

swift build --package-path "$package" --scratch-path "$work/build" --enable-index-store >&2
units=$(find "$work/build" -type d -path '*/v5/units' | head -1)
[[ -n $units ]] || { echo "the build wrote no index store" >&2; exit 1; }

developer=$(xcode-select -p)
cc -O2 -o "$work/api-coverage" "$scripts/api-coverage.c"
"$work/api-coverage" "$developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/libIndexStore.dylib" \
    "$(dirname "$(dirname "$units")")" OCCTSwiftMetalDemo > "$work/now"

if [[ $command == dump ]]; then
    cp "$work/now" "$file"
    echo "$(wc -l < "$file" | tr -d ' ') symbols written to $file" >&2
    exit 0
fi

# Demangle what is missing; accessors repeat their property, so leave them out.
export LC_ALL=C  # sort and comm must agree on the order
comm -23 <(sort "$file") <(sort "$work/now") \
    | sed -n 's/^s:/$s/p' \
    | xcrun swift-demangle \
    | sed 's/OCCTSwift\.//g' \
    | sed -E '/\.(getter|setter|modify|read)([^[:alnum:]_]|$)|\.(getter|setter|modify) :/d' \
    | sort
