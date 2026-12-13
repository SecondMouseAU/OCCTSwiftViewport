#!/usr/bin/env python3
"""Turn PowerBench logs into markdown tables.

  summarize.py LOG [LOG ...] [--rounds [SCENE=]N,N] [--powermetrics FILE ...] [--json OUT]

LOG may be gzipped. A cell is the median over rounds, with the range in brackets when the rounds
differ. "vs base" is the median (and range) of the per-round ratios, so each round is compared with
its own default. `--rounds 0,1` keeps only those rounds; `--rounds cad=1,2` overrides one scene.
"""
import argparse
import collections
import datetime
import gzip
import json
import re
import statistics

LEVER_ORDER = [
    "blank", "base", "fps60", "fps30", "paused", "lpm-response", "lite-fps60", "lite-fps30", "msaa1",
    "no-shadows", "shadow-map-1024", "no-ssao", "no-silhouettes", "no-ssao-no-silhouettes",
    "taa-on", "no-picking", "lite", "scale-75", "cell-6px", "cell-8px", "enhanced",
    "enhanced-max8", "enhanced-uniform4", "enhanced-uniform16", "maximum", "maximum-live-off",
]


def read_logs(paths):
    environments = []
    results = []
    for path in paths:
        environment = None
        opener = gzip.open if path.endswith(".gz") else open
        for line in opener(path, "rt", encoding="utf-8", errors="replace"):
            if line.startswith("PB-ENV "):
                environment = json.loads(line[7:])
                environments.append(environment)
            elif line.startswith("PB-RESULT "):
                result = json.loads(line[10:])
                result["model"] = environment["model"] if environment else "?"
                result["file"] = path
                results.append(result)
    return environments, results


def keep_rounds(results, choices):
    """Applies `--rounds`: a bare list for every scene, `SCENE=list` for one."""
    every, by_scene = None, {}
    for choice in choices:
        scene, _, numbers = choice.rpartition("=")
        wanted = {int(n) for n in numbers.split(",")}
        if scene:
            by_scene[scene] = wanted
        else:
            every = wanted
    kept = []
    for result in results:
        wanted = by_scene.get(result["scene"], every)
        if wanted is None or result["round"] in wanted:
            kept.append(result)
    return kept


def read_powermetrics(paths):
    """(epoch seconds, GPU mW, CPU mW) per sample."""
    samples = []
    header = re.compile(r"Sampled system activity \((.+?)\) \(")
    for path in paths:
        when, gpu, cpu = None, None, None
        for line in open(path, encoding="utf-8", errors="replace"):
            match = header.search(line)
            if match:
                if when and (gpu is not None or cpu is not None):
                    samples.append((when, gpu, cpu))
                stamp = datetime.datetime.strptime(match.group(1), "%a %b %d %H:%M:%S %Y %z")
                when, gpu, cpu = stamp.timestamp(), None, None
            elif line.startswith("GPU Power:"):
                gpu = float(line.split()[2])
            elif line.startswith("CPU Power:"):
                cpu = float(line.split()[2])
        if when and (gpu is not None or cpu is not None):
            samples.append((when, gpu, cpu))
    return samples


def cell(values, digits=1):
    values = [v for v in values if v is not None]
    if not values:
        return "-"
    middle = statistics.median(values)
    low, high = min(values), max(values)
    text = f"{middle:.{digits}f}"
    if f"{low:.{digits}f}" != f"{high:.{digits}f}":
        text += f" ({low:.{digits}f} to {high:.{digits}f})"
    return text


def versus(rows, base, key):
    ratios = []
    for row in rows:
        reference = base.get((row["file"], row["round"]))
        if reference and reference.get(key) and row.get(key) is not None:
            ratios.append((row[key] / reference[key] - 1) * 100)
    if not ratios:
        return "-"
    text = f"{statistics.median(ratios):+.0f}%"
    if f"{min(ratios):+.0f}" != f"{max(ratios):+.0f}":
        text += f" ({min(ratios):+.0f} to {max(ratios):+.0f})"
    return text


def table(header, rows):
    print("| " + " | ".join(header) + " |")
    print("|" + "|".join("---" for _ in header) + "|")
    for row in rows:
        print("| " + " | ".join(row) + " |")
    print()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs", nargs="+")
    parser.add_argument("--powermetrics", nargs="*", default=[])
    parser.add_argument("--json", help="also write every result to this file")
    parser.add_argument("--rounds", action="append", default=[], metavar="[SCENE=]N,N")
    arguments = parser.parse_args()

    environments, results = read_logs(arguments.logs)
    results = keep_rounds(results, arguments.rounds)
    power = read_powermetrics(arguments.powermetrics)
    for result in results:
        if result["fps"]:
            result["busyPerFrame"] = result["gpuBusyMsPerSecond"] / result["fps"]
        start = result.get("startedAt", 0)
        inside = [s for s in power if start + 1 <= s[0] <= start + result["seconds"]]
        if inside:
            gpu = [s[1] for s in inside if s[1] is not None]
            cpu = [s[2] for s in inside if s[2] is not None]
            result["pmGPU"] = statistics.mean(gpu) if gpu else None
            result["pmCPU"] = statistics.mean(cpu) if cpu else None
    for environment in environments:
        print("<!-- " + json.dumps(environment, sort_keys=True) + " -->")
    print()

    groups = collections.defaultdict(list)
    for result in results:
        # Runs on battery and on mains are never put in one table.
        mains = "battery" if result["power"] == "battery" else "mains"
        key = (result["model"], mains, result["lowPowerMode"], result["mode"], result["scene"])
        groups[key].append(result)

    for (model, mains, low_power, mode, scene), rows in sorted(groups.items()):
        levers = collections.defaultdict(list)
        for row in rows:
            levers[row["lever"]].append(row)
        # A round is compared with the default of its own log, so two runs never mix.
        base = {(row["file"], row["round"]): row for row in levers.get("base", [])}
        names = sorted(levers, key=lambda n: LEVER_ORDER.index(n) if n in LEVER_ORDER else 99)
        first = next(iter(levers.get("base", [])), rows[0])
        thermal = "/".join(sorted({r["thermal"] for r in rows}))
        print(
            f"### {model}, {mode}, {scene}, {first['width']} x {first['height']}, "
            f"Low Power Mode {'on' if low_power else 'off'}, {mains}, thermal {thermal}"
        )
        print()
        has_energy = any(r.get("gpuMilliwatts") is not None for r in rows)
        has_power = any("pmGPU" in r for r in rows)
        if mode == "saturated":
            header = ["lever", "ms per frame", "vs base", "GPU busy ms per frame", "vs base",
                      "CPU encode ms"]
        else:
            header = ["lever", "fps", "GPU ms per frame", "GPU ms per s", "vs base", "CPU ms per s",
                      "CPU mW"]
        if has_energy:
            header.append("GPU mW (counter)")
        if has_power:
            header += ["GPU mW (powermetrics)", "CPU mW (powermetrics)"]
        header += ["quality", "pixels changed %", "over 16 %"]
        out = []
        for name in names:
            group = levers[name]
            if mode == "saturated":
                line = [
                    name,
                    cell([r.get("gpuIntervalMs") for r in group], 2),
                    versus(group, base, "gpuIntervalMs"),
                    cell([r.get("busyPerFrame") for r in group], 2),
                    versus(group, base, "busyPerFrame"),
                    cell([r.get("cpuEncodeMs") for r in group], 2),
                ]
            else:
                line = [
                    name,
                    cell([r["fps"] for r in group], 0),
                    cell([r["gpuMsMedian"] for r in group], 2) if group[0]["frames"] else "-",
                    cell([r["gpuBusyMsPerSecond"] for r in group], 0),
                    versus(group, base, "gpuBusyMsPerSecond"),
                    cell([r["cpuMsPerSecond"] for r in group], 0),
                    cell([r["cpuMilliwatts"] for r in group], 0),
                ]
            if has_energy:
                line.append(cell([r.get("gpuMilliwatts") for r in group], 0))
            if has_power:
                line.append(cell([r.get("pmGPU") for r in group], 0))
                line.append(cell([r.get("pmCPU") for r in group], 0))
            seen = [r for r in group if r.get("pixelsChangedPercent") is not None]
            line += [
                group[0].get("quality") or "-",
                cell([r["pixelsChangedPercent"] for r in seen], 2),
                cell([r["pixelsChanged16Percent"] for r in seen], 2),
            ]
            out.append(line)
        table(header, out)
        others = [r.get("otherGPUMsPerSecond") for r in rows if r.get("otherGPUMsPerSecond") is not None]
        if others:
            server = [r["windowServerGPUMsPerSecond"] for r in rows]
            print(f"Other processes' GPU time during these: {cell(others, 0)} ms per s; "
                  f"window server: {cell(server, 0)} ms per s.")
            print()
        errored = [r for r in rows if r.get("gpuErrors")]
        if errored:
            print(f"WARNING: {len(errored)} results had command buffers that ended in a GPU error; "
                  "those are in none of their figures, so they may read cheaper than they are.")
            print()
        inactive = [r for r in rows if not r["appActive"]]
        if inactive:
            print(f"WARNING: {len(inactive)} results were taken while the app was not frontmost.")
            print()

    if arguments.json:
        with open(arguments.json, "w", encoding="utf-8") as handle:
            json.dump(results, handle)


if __name__ == "__main__":
    main()
