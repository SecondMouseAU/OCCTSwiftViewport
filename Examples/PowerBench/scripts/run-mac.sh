#!/bin/bash
# Build PowerBench for macOS (Release) and run it, keeping the display awake while it runs.
#
#   run-mac.sh --headless --plan full --modes saturated,paced   # no window
#   run-mac.sh --plan idle --modes live                          # a floating window, on screen
#
# The log goes to build/powerbench-results/ (or $POWERBENCH_OUT). It waits for any running test
# suite to finish first, and refuses nothing else: close other GPU users yourself.
set -euo pipefail
root="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$root"
out="${POWERBENCH_OUT:-$root/build/powerbench-results}"
mkdir -p "$out"
xcodegen --quiet --spec project-powerbench.yml
xcodebuild -project PowerBench.xcodeproj -scheme PowerBench_macOS -configuration Release \
    -derivedDataPath build/powerbench-mac ENABLE_TESTABILITY=YES build -quiet
while pgrep -f "swiftpm-testing-helper|xctest|swift-test" >/dev/null; do
    echo "waiting for a test run to finish" >&2
    sleep 30
done
log="$out/mac-$(date +%Y%m%d-%H%M%S).log"
caffeinate -dims build/powerbench-mac/Build/Products/Release/PowerBench.app/Contents/MacOS/PowerBench \
    "$@" --out "$log" >/dev/null
echo "$log"
