#!/bin/bash
# Build PowerBench for macOS (Release) and run it, keeping the display awake while it runs.
#
#   run-mac.sh --headless --plan full --modes saturated,paced   # no window
#   run-mac.sh --plan idle --modes live                          # a floating window, on screen
#   run-mac.sh --headless --plan baseline                        # the frame-cost baseline, no window
#
# The baseline takes about two minutes. Run it with the machine otherwise quiet: every record
# carries the load average, and `summarize.py` says when it was high. `--mesh FILE` adds a scene
# from a binary or ASCII STL (the file is read, never copied into the log or the repository).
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
# The commit the build is of goes in the log, with a flag when tracked files differ from it.
build_info=(--commit "$(git rev-parse --short HEAD)")
if ! git diff --quiet HEAD; then build_info+=(--dirty); fi
caffeinate -dims build/powerbench-mac/Build/Products/Release/PowerBench.app/Contents/MacOS/PowerBench \
    "${build_info[@]}" "$@" --out "$log" >/dev/null
echo "$log"
