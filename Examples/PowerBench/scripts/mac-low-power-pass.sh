#!/bin/bash
# The two passes that need a password: Low Power Mode off and on, with `powermetrics` beside each.
#
#   mac-low-power-pass.sh
#
# Runs the idle plan (a floating window, then off screen) twice, about 20 minutes in all. Changes
# only the Low Power Mode setting of the power source in use, and puts it back when it ends or is
# interrupted. Leave the Mac alone while it runs, on one power source.
set -euo pipefail
root="$(cd "$(dirname "$0")/../../.." && pwd)"
out="${POWERBENCH_OUT:-$root/build/powerbench-results}/low-power-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$out"
export POWERBENCH_OUT="$out"

if pmset -g batt | grep -q "Battery Power"; then
    source_flag="-b"
    section="Battery Power"
else
    source_flag="-c"
    section="AC Power"
fi
previous=$(pmset -g custom | awk -v section="$section:" '
    $0 == section { inside = 1; next }
    /^[A-Z]/ { inside = 0 }
    inside && $1 == "lowpowermode" { print $2 }')
if [ -z "$previous" ]; then
    echo "cannot read the current Low Power Mode setting, so it will not be changed" >&2
    exit 1
fi
echo "$section: Low Power Mode is $previous now; it will be restored."
sudo -v
# sudo forgets the password after a few minutes and a pass is longer than that.
while sleep 60; do sudo -n -v 2>/dev/null || break; done &
keepalive=$!
sampler=""
restore() {
    [ -n "$sampler" ] && sudo kill "$sampler" 2>/dev/null || true
    sudo pmset "$source_flag" lowpowermode "$previous"
    kill "$keepalive" 2>/dev/null || true
}
trap restore EXIT

for mode in 0 1; do
    sudo pmset "$source_flag" lowpowermode "$mode"
    sleep 30
    sudo powermetrics --samplers cpu_power,gpu_power -i 1000 \
        --output-file "$out/powermetrics-lpm$mode.txt" &
    sampler=$!
    "$root/Examples/PowerBench/scripts/run-mac.sh" --plan idle --modes live --rounds 2 --seconds 5
    "$root/Examples/PowerBench/scripts/run-mac.sh" --headless --plan idle --modes paced \
        --rounds 2 --seconds 5
    sudo kill "$sampler"
    sampler=""
done
"$root/Examples/PowerBench/scripts/summarize.py" "$out"/mac-*.log \
    --powermetrics "$out"/powermetrics-*.txt
