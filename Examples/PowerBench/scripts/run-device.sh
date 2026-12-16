#!/bin/bash
# Build PowerBench for iOS (Release), install it on a device and run a plan.
#
#   run-device.sh <device name or identifier> [full|idle|baseline] [rounds] [extra PowerBench args]
#
# `xcrun devicectl list devices` names the devices. Unlock the device first and leave the app in
# front; it keeps the screen awake itself. The full plan takes about 30 minutes, idle about 5.
# The baseline plan (frame cost, per-pass GPU time, load times, memory; docs/reference/Power.md)
# takes about 4 minutes on an iPhone 15 Pro (an iPad is not timed yet; a burst that ran slow is
# repeated up to 10 times in all, which adds under a minute), in short bursts with rests between
# them. Start it with the device cool and on its charger or off it as you mean to compare, and
# compare only runs taken the same way.
# For a Low Power Mode pass switch it on in Control Centre, then run again; every result line
# records whether it was on, and the thermal state.
#
# HEAT: the flat-out part of the full plan ("saturated" mode, frames queued back to back) heats a
# device; it drove an iPhone to "critical". This script stops the app as soon as a line reports
# "serious" or "critical" and exits 3. Let the device cool, then take what is left in pieces, for
# example `run-device.sh <device> full 3 --modes saturated --scenes cad`.
set -euo pipefail
if [ $# -lt 1 ]; then
    awk 'NR > 1 && !/^#/ { exit } NR > 1' "$0"
    exit 2
fi
device="$1"
plan="${2:-full}"
rounds="${3:-3}"
shift $(($# < 3 ? $# : 3))
root="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$root"
out="${POWERBENCH_OUT:-$root/build/powerbench-results}"
mkdir -p "$out"
xcodegen --quiet --spec project-powerbench.yml
xcodebuild -project PowerBench.xcodeproj -scheme PowerBench_iOS -configuration Release \
    -destination "generic/platform=iOS" -derivedDataPath build/powerbench-ios \
    -allowProvisioningUpdates ENABLE_TESTABILITY=YES build -quiet
build_info=(--commit "$(git rev-parse --short HEAD)")
if ! git diff --quiet HEAD; then build_info+=(--dirty); fi
xcrun devicectl device install app --device "$device" \
    build/powerbench-ios/Build/Products/Release-iphoneos/PowerBench.app >/dev/null
log="$out/device-$plan-$(date +%Y%m%d-%H%M%S).log"
# Everything devicectl prints goes to $raw. It can hold a line from a shell start-up file with a
# home directory path, so it is not for sharing: $log, written at the end, keeps only the app's own
# PB- lines and lines that look like a real error, without a path.
raw="${log%.log}.console"
: >"$raw"
clean() {
    {
        grep -E '^PB-' "$raw" || true
        grep -iE 'error|exception|crash|fatal|terminated with the exit code [1-9]' "$raw" \
            | grep -vE '^PB-|/Users/|/home/' || true
    } >"$log"
}
echo "running the $plan plan; follow it with: tail -f $raw" >&2
xcrun devicectl device process launch --device "$device" --console --terminate-existing \
    com.occtswift.powerbench -- --plan "$plan" --rounds "$rounds" "${build_info[@]}" "$@" \
    >"$raw" 2>&1 &
launch=$!
# devicectl forwards a catchable signal to the app, so killing it ends the run on the device.
# A background job does not get Ctrl-C by itself, hence the traps.
trap 'kill "$launch" 2>/dev/null || true' EXIT
trap 'exit 130' INT TERM
hot='^PB-(ENV|RESULT|BASE) .*"thermal":"(serious|critical)"'
while kill -0 "$launch" 2>/dev/null && ! grep -qE "$hot" "$raw"; do
    sleep 2
done
if grep -qE "$hot" "$raw" && ! grep -q "^PB-DONE" "$raw"; then
    kill "$launch" 2>/dev/null || true
    wait "$launch" 2>/dev/null || true
    clean
    results=$(grep -cE "^PB-(RESULT|BASE)" "$log" || true)
    echo "stopped for heat after $results results; let the device cool; see $log" >&2
    exit 3
fi
wait "$launch" 2>/dev/null || true
clean
if ! grep -q "^PB-DONE" "$log"; then
    echo "the run did not finish (locked device, app left the foreground?); see $raw" >&2
    exit 1
fi
echo "$log"
