#!/usr/bin/env python3
"""Turn PowerBench logs into markdown tables.

  summarize.py LOG [LOG ...] [--rounds [SCENE=]N,N] [--powermetrics FILE ...] [--json OUT]
  summarize.py BASELINE_LOG                # the baseline plan: what a frame costs, and the noise
  summarize.py BEFORE_LOG AFTER_LOG        # two baselines side by side: change, and whether it is real

LOG may be gzipped. A cell is the median over rounds, with the range in brackets when the rounds
differ. "vs base" is the median (and range) of the per-round ratios, so each round is compared with
its own default. `--rounds 0,1` keeps only those rounds; `--rounds cad=1,2` overrides one scene.

Logs of the baseline plan (lines starting PB-BASE) are read by `baseline_report`: with one log it
prints the cost tables and the noise of that run, with two it prints both runs and the change
between them. See the Baseline section of docs/reference/Power.md for how to read them.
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
    base = []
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
            elif line.startswith("PB-BASE "):
                record = json.loads(line[8:])
                record["file"] = path
                record["environment"] = environment or {}
                base.append(record)
    return environments, results, base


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


# ---------------------------------------------------------------------------------------------
# The baseline plan (#334)

# The figure called "GPU ms per frame": the time at least one command buffer was running, divided
# by the frames in the burst. `gpuChunkMs` (the median over runs of 12 frames) is kept as a check.
GPU_KEY = "gpuMs"
SCENE_ORDER = ["cad", "many", "cad-close", "dense", "terrain", "mesh"]
SAME_AS_BASE = ("base", "base-again")
# A change smaller than this many times the noise of either log is not called a change.
NOISE_FACTOR = 2.0
LOAD_WARNING = 6.0
# A burst counts as taken at full GPU speed when the speed checks before and after it are both
# within this fraction of the best check seen (the run itself repeats a burst that misses).
SPEED_TOLERANCE = 0.03
# Bursts needed at full speed before the median of their raw times is reported; with fewer, the
# time scaled by the speed check is.
MIN_KEPT = 3
BEST_KEY = "gpuBestMs"


def scene_key(name):
    return SCENE_ORDER.index(name) if name in SCENE_ORDER else len(SCENE_ORDER)


def med(values):
    values = [v for v in values if v is not None]
    return statistics.median(values) if values else None


def ratio_percent(after, before):
    if after is None or before in (None, 0):
        return None
    return (after / before - 1) * 100


def percent_text(value, digits=1):
    return "-" if value is None else f"{value:+.{digits}f}%"


def number(value, digits=2):
    return "-" if value is None else f"{value:.{digits}f}"


def metric(record, key, reference):
    """A record's metric. `gpuScaledMs` is its GPU time scaled to the speed check's best time."""
    if key == "gpuScaledMs":
        speed = record["metrics"].get("speedMs")
        gpu = record["metrics"].get(GPU_KEY)
        if not speed or gpu is None or not reference:
            return None
        return gpu * reference / speed
    return record["metrics"].get(key)


class Run:
    """The records of one baseline log."""

    def __init__(self, path, environment, records):
        self.path = path
        self.environment = environment
        self.records = records
        # The fastest the speed check ran in this log, which scaled GPU times are scaled to.
        self.reference = self.fastest_speed()
        # The fastest single check, which a burst is judged against (the same in both logs when
        # two are compared).
        self.best_check = self.fastest_check()

    def fastest_speed(self):
        speeds = [r["metrics"]["speedMs"] for r in self.records if "speedMs" in r["metrics"]]
        return min(speeds) if speeds else None

    def fastest_check(self):
        checks = [
            r["metrics"][key]
            for r in self.records
            for key in ("speedBeforeMs", "speedAfterMs")
            if r["metrics"].get(key)
        ]
        return min(checks) if checks else None

    def at_full_speed(self, record):
        """Whether both speed checks around a burst were within the tolerance of the best."""
        m = record["metrics"]
        checks = [m.get("speedBeforeMs"), m.get("speedAfterMs")]
        if not self.best_check or any(c is None for c in checks):
            return False
        return max(checks) <= self.best_check * (1 + SPEED_TOLERANCE)

    def estimate(self, scene, motion):
        """(GPU ms, basis, kept, total): the median raw time of the bursts at full speed when
        there are enough of them, otherwise the median time scaled by the speed check."""
        records = self.of("frames", scene, motion, SAME_AS_BASE)
        kept = [r for r in records if self.at_full_speed(r) and r["metrics"].get(GPU_KEY)]
        if len(kept) >= MIN_KEPT:
            return (med([r["metrics"][GPU_KEY] for r in kept]), "full speed", len(kept), len(records))
        scaled = self.value("frames", scene, "gpuScaledMs", motion)
        if scaled is not None:
            return (scaled, "scaled", len(kept), len(records))
        return (self.value("frames", scene, GPU_KEY, motion), "raw", len(kept), len(records))

    def basis(self, scene, motion):
        _, basis, kept, total = self.estimate(scene, motion)
        return f"full speed, {kept} of {total} bursts" if basis == "full speed" else basis

    def of(self, kind, scene=None, motion=None, variants=None):
        found = []
        for record in self.records:
            if record["kind"] != kind:
                continue
            if scene is not None and record["scene"] != scene:
                continue
            if motion is not None and record["motion"] != motion:
                continue
            if variants is not None and record["variant"] not in variants:
                continue
            found.append(record)
        return found

    def scenes(self):
        names = {r["scene"] for r in self.records if r["kind"] == "frames"}
        return sorted(names, key=scene_key)

    def value(self, kind, scene, key, motion=None, variants=SAME_AS_BASE):
        """The median over rounds of a metric, taking both identical rigs together."""
        if key == BEST_KEY:
            return self.estimate(scene, motion)[0]
        return med([metric(r, key, self.reference) for r in self.of(kind, scene, motion, variants)])

    def noise(self, scene, motion, key, kind="frames"):
        """(median, largest) of |base-again / base - 1| in percent, round by round."""
        if key == BEST_KEY:
            return self.estimate_noise(scene, motion)
        by_round = {}
        # A burst that was repeated has several records: the one taken closest to full speed.
        for record in sorted(
            self.of(kind, scene, motion, SAME_AS_BASE), key=lambda r: -self.worst_check(r)
        ):
            by_round.setdefault(record["round"], {})[record["variant"]] = metric(
                record, key, self.reference
            )
        gaps = []
        for pair in by_round.values():
            gap = ratio_percent(pair.get("base-again"), pair.get("base"))
            if gap is not None:
                gaps.append(abs(gap))
        return (statistics.median(gaps), max(gaps)) if gaps else (None, None)


def _estimate_noise(self, scene, motion):
    """(half the range of the bursts at full speed, as a percent of their median, the same
    again) for a time taken from them, else the noise of the scaled time."""
    _, basis, _, _ = self.estimate(scene, motion)
    if basis != "full speed":
        return self.noise(scene, motion, "gpuScaledMs")
    kept = [
        r["metrics"][GPU_KEY]
        for r in self.of("frames", scene, motion, SAME_AS_BASE)
        if self.at_full_speed(r) and r["metrics"].get(GPU_KEY)
    ]
    middle = statistics.median(kept)
    half = (max(kept) - min(kept)) / 2 / middle * 100
    return (half, half)


def _worst_check(self, record):
    m = record["metrics"]
    checks = [c for c in (m.get("speedBeforeMs"), m.get("speedAfterMs")) if c]
    return max(checks) if checks else 0.0


Run.estimate_noise = _estimate_noise
Run.worst_check = _worst_check


def baseline_runs(paths, base):
    runs = []
    for path in paths:
        records = [r for r in base if r["file"] == path]
        if records:
            runs.append(Run(path, records[0]["environment"], records))
    return runs


def run_loads(run):
    """The load averages a log recorded. A phone's is not its load (it read 18.5 on an idle one),
    so only a Mac's counts, whatever an older log holds."""
    if not str(run.environment.get("model", "")).startswith("Mac"):
        return []
    return [r["load"] for r in run.records if r.get("load") is not None]


def describe(run):
    env = run.environment
    commit = env.get("commit") or "unknown commit"
    if env.get("dirty"):
        commit += " plus local changes"
    frames = run.of("frames") or run.records
    load = run_loads(run)
    return (
        f"{env.get('model', '?')}, {env.get('gpu', '?')}, {env.get('os', '?')}, {commit}, "
        f"{env.get('build', '?')} build, Low Power Mode "
        f"{'on' if env.get('lowPowerMode') else 'off'}, {env.get('power', '?')}, "
        f"thermal {'/'.join(sorted({r['thermal'] for r in frames}))}, "
        f"load average {min(load):.1f} to {max(load):.1f}"
        if load
        else f"{env.get('model', '?')}, {commit}"
    )


def warnings_for(run, label):
    env, out = run.environment, []
    if env.get("build") == "debug":
        out.append(f"{label}: a debug build; these figures say nothing about release.")
    if run.of("stopped"):
        out.append(f"{label}: the run stopped early ({run.of('stopped')[0].get('note')}).")
    hot = {r["thermal"] for r in run.records} & {"serious", "critical"}
    if hot:
        out.append(f"{label}: the device reported {'/'.join(sorted(hot))} during the run.")
    load = run_loads(run)
    if load and max(load) > LOAD_WARNING:
        out.append(
            f"{label}: the machine's load average reached {max(load):.1f}; other work may be "
            "inside the GPU and CPU time figures. Instructions are not affected by it."
        )
    if env.get("passTiming") not in (None, "supported"):
        out.append(f"{label}: per-pass times {env.get('passTiming')}.")
    if env.get("instructionCounters") is False:
        out.append(f"{label}: no instruction counts on this system.")
    for note in run.of("note"):
        out.append(f"{label}: {note.get('note')}")
    return out


def frame_rows(run, motion):
    """One row per scene: size, GPU, CPU, instructions, interval, passes, draws, Metal memory."""
    rows = []
    for scene in run.scenes():
        frames = run.of("frames", scene, motion, SAME_AS_BASE)
        if not frames:
            continue
        census = run.of("census", scene)
        passes = census[0]["metrics"] if census else {}
        rows.append(
            {
                "scene": scene,
                "size": f"{frames[0]['width']} x {frames[0]['height']}",
                "gpu": run.value("frames", scene, GPU_KEY, motion),
                "gpuScaled": run.value("frames", scene, "gpuScaledMs", motion),
                "gpuBest": run.estimate(scene, motion)[0],
                "basis": run.basis(scene, motion),
                "interval": run.value("frames", scene, "gpuIntervalMs", motion),
                "cpu": run.value("frames", scene, "cpuEncodeMs", motion),
                "instructions": run.value("frames", scene, "instructionsM", motion),
                "passes": passes.get("passes"),
                "draws": passes.get("draws"),
                "sceneMB": run.value("frames", scene, "sceneMB", "still"),
                "frames": sum(r["metrics"]["frames"] for r in frames),
            }
        )
    return rows


def print_single(run):
    print(f"## Baseline: {describe(run)}")
    print()
    for line in warnings_for(run, "WARNING"):
        print(line)
    if warnings_for(run, "WARNING"):
        print()
    for motion in ("still", "orbit"):
        rows = frame_rows(run, motion)
        if not rows:
            continue
        print(f"### Camera {motion}")
        print()
        table(
            ["scene", "drawable", "GPU ms per frame, raw", "GPU ms, best estimate", "basis",
             "frame interval ms", "CPU encode ms", "instructions M", "passes", "draws",
             "Metal MB"],
            [[r["scene"], r["size"], number(r["gpu"]), number(r["gpuBest"]), r["basis"],
              number(r["interval"]), number(r["cpu"]), number(r["instructions"], 1),
              number(r["passes"], 0), number(r["draws"], 0), number(r["sceneMB"], 1)]
             for r in rows],
        )
    print(
        "GPU ms per frame is the time at least one command buffer ran, divided by frames, so it "
        "does not include time waiting for the CPU. The best estimate is the median of the raw "
        "times of the bursts taken at full speed (the speed check, a fixed workload in "
        "GPUSpeedCheck.swift, read within 3% of the best both before and after the burst), the "
        "number of them in the basis column, when at least three were; with fewer it is the "
        "median of the raw times scaled by the speed check taken beside each, to the fastest the "
        "check ran in this log, which is an estimate and can over-correct a little when the "
        "clock has fallen a long way. When the frame interval is larger, the CPU "
        "or the pacing set the frame time, not the GPU. CPU encode ms is the main thread's CPU "
        "time in `encodeFrame` and moves with clock speed; instructions M is retired "
        "instructions in the same window, which does not. Each cell is the median over rounds of "
        "both identical rigs."
    )
    print()
    print_passes(run)
    print_rounds(run)
    print_noise(run)
    print_one_offs(run)


def print_passes(run):
    records = [r for r in run.of("passes", variants=SAME_AS_BASE)]
    if not records:
        return
    print("### GPU time per render pass, camera orbiting")
    print()
    rows = []
    for scene in run.scenes():
        mine = [r for r in records if r["scene"] == scene]
        if not mine:
            continue
        names = [p["name"] for p in mine[0]["passes"]]
        # A round that drew a different set of passes is left out, not mixed in by position.
        mine = [r for r in mine if [p["name"] for p in r["passes"]] == names]
        covered = med([r["metrics"]["coveredMs"] for r in mine])
        for index, name in enumerate(names):
            def pick(field):
                return med([r["passes"][index][field] for r in mine])
            exclusive = pick("exclusiveMs")
            rows.append(
                [scene, name, number(exclusive, 3),
                 f"{exclusive / covered * 100:.0f}%" if covered else "-",
                 number(pick("vertexMs"), 3), number(pick("fragmentMs"), 3)]
            )
        gpu = run.value("passes", scene, "gpuMs", "orbit")
        rows.append(
            [scene, "sum of exclusive", number(covered, 3), "100%", "", ""]
        )
        rows.append(
            [scene, "GPU busy (command buffers)", number(gpu, 3),
             f"coverage {covered / gpu:.2f}" if gpu else "", "", ""]
        )
    table(["scene", "pass", "exclusive ms", "share", "vertex stage ms", "fragment stage ms"], rows)
    print(
        "Passes overlap on the GPU: the vertex work of a pass runs while the fragment work of the "
        "one before it is still going. So the vertex and fragment columns are each stage's own "
        "length and do not add up to anything. Exclusive ms is the part of a pass that no earlier "
        "pass covers, and the exclusive times of a frame add up to the time the GPU ran at least "
        "one pass. Coverage is that sum over the command buffers' own busy time: near 1 means the "
        "passes account for the frame, and also that the timestamps are in the unit assumed."
    )
    print()


def print_rounds(run):
    rounds = sorted({r["round"] for r in run.of("frames")})
    if len(rounds) < 2:
        return
    rows = []
    for scene in run.scenes():
        for motion in ("still", "orbit"):
            cells = []
            for key, digits in (
                (GPU_KEY, 2),
                ("gpuScaledMs", 2),
                ("speedMs", 1),
                ("cpuEncodeMs", 2),
                ("instructionsM", 1),
            ):
                for number_of_round in rounds:
                    found = [
                        metric(r, key, run.reference)
                        for r in run.of("frames", scene, motion, SAME_AS_BASE)
                        if r["round"] == number_of_round
                    ]
                    cells.append(number(med(found), digits))
            rows.append([scene, motion] + cells)
    header = ["scene", "camera"]
    for title in ("GPU ms", "GPU ms at best speed", "speed check ms", "CPU encode ms",
                  "instructions M"):
        header += [f"{title}, round {n}" for n in rounds]
    print("### Round by round")
    print()
    table(header, rows)
    print(
        "Round 0 runs first, with the machine coolest. A fanless machine's clocks fall as it "
        "heats, so a later round can read slower for the same code: compare rounds in the same "
        "position, and let the machine rest before a run. Instructions do not move with heat."
    )
    print()


def print_noise(run):
    rows = []
    for scene in run.scenes():
        for motion in ("still", "orbit"):
            cells = []
            for key in (GPU_KEY, "gpuScaledMs", BEST_KEY, "cpuEncodeMs", "instructionsM"):
                middle, largest = run.noise(scene, motion, key)
                cells.append("-" if middle is None else f"{middle:.1f}% ({largest:.1f}%)")
            rows.append([scene, motion] + cells)
    if not rows:
        return
    print("### Noise of this run: the identical pair, base-again against base")
    print()
    table(["scene", "camera", "GPU ms", "GPU ms at best speed", "GPU ms, best estimate",
           "CPU encode ms", "instructions"], rows)
    print(
        "Each cell is the median over rounds of |base-again / base - 1|, with the largest round in "
        "brackets. The two rigs are the same code on the same scene, so any gap is the "
        "measurement. For a best estimate taken from bursts at full speed the cell is instead "
        "half the range of those bursts as a percent of their median. A change between two "
        "builds smaller than a few times this figure is not known to be a change."
    )
    print()


def one_off_rows(run):
    """(label, unit, value) for every one-off figure of a run."""
    rows = []
    for record in run.of("load"):
        scene, m = record["scene"], record["metrics"]
        size = f"{m['triangles']:.0f} triangles in {m['bodies']:.0f} bodies"
        if "smoothNormalsMs" in m:
            rows.append((f"{scene}: smooth normals alone ({size})", "ms", m["smoothNormalsMs"]))
            if "smoothNormalsInstructionsM" in m:
                rows.append((f"{scene}: smooth normals alone, instructions", "M",
                             m["smoothNormalsInstructionsM"]))
        rows.append((f"{scene}: first frame, stall without smoothing ({size})", "ms",
                     m.get("stall-unsmoothed-Ms")))
        rows.append((f"{scene}: first frame, stall with smoothing ({size})", "ms",
                     m.get("stall-smoothed-Ms")))
    for scene in run.scenes():
        rows.append((f"{scene}: Metal memory of the scene", "MB",
                     run.value("frames", scene, "sceneMB", "still")))
    blank = run.of("memory")
    if blank:
        rows.append(("blank scene: Metal memory of a renderer, the harness's off-screen targets "
                     "and its view (not the cost of a live view)", "MB",
                     blank[0]["metrics"].get("metalMB")))
        if blank[0]["metrics"].get("targetsMB") is not None:
            rows.append(("blank scene: of which the harness's off-screen targets", "MB",
                         blank[0]["metrics"].get("targetsMB")))
    for record in run.of("idle"):
        m, scene = record["metrics"], record["scene"]
        label = "no view" if scene == "none" else f"{scene}, {m.get('bodies', 0):.0f} bodies"
        rows.append((f"still live view, {label}: CPU, whole process", "ms per s",
                     m.get("cpuMsPerSecond")))
        rows.append((f"still live view, {label}: CPU, main thread", "ms per s",
                     m.get("mainThreadMsPerSecond")))
        if "instructionsMPerSecond" in m:
            rows.append((f"still live view, {label}: instructions", "M per s",
                         m["instructionsMPerSecond"]))
        if "drawCallsPerSecond" in m:
            rows.append((f"still live view, {label}: draw calls", "per s", m["drawCallsPerSecond"]))
    for record in run.of("replace"):
        m = record["metrics"]
        rows.append(("Heightfield.replace, 200 regions of 130 x 120 in 2048 x 2048, with attributes",
                     "ms", m.get("replace200Ms")))
        if "replace200InstructionsM" in m:
            rows.append(("Heightfield.replace, 200 regions of 130 x 120, instructions", "M",
                         m["replace200InstructionsM"]))
        rows.append(("Heightfield.replace, the same, heights only", "ms",
                     m.get("replace200HeightsOnlyMs")))
        rows.append(("Heightfield.replace, one region of 16 x 16, with attributes", "us",
                     m.get("replaceSmallUs")))
    return rows


def print_one_offs(run):
    rows = one_off_rows(run)
    if not rows:
        return
    print("### One-off costs")
    print()
    table(["what", "unit", "value"], [[w, u, number(v, 1)] for w, u, v in rows])


def print_compare(first, second):
    print(f"## Baseline: two logs")
    print()
    print(f"- run 1: {describe(first)}")
    print(f"- run 2: {describe(second)}")
    print()
    lines = warnings_for(first, "run 1") + warnings_for(second, "run 2")
    differences = [
        label
        for label, key in (("machine", "model"), ("Low Power Mode", "lowPowerMode"),
                           ("power source", "power"))
        if first.environment.get(key) != second.environment.get(key)
    ]
    if differences:
        lines.append(
            "The two runs differ in " + " and ".join(differences) + "; the comparison below is "
            "not like for like."
        )
    for line in lines:
        print("WARNING: " + line)
    if lines:
        print()
    # Both runs are scaled to the same speed, the fastest the check ran in either.
    speeds = [r for r in (first.reference, second.reference) if r]
    same_check = first.environment.get("speedCheck") == second.environment.get("speedCheck")
    if not same_check and len(speeds) == 2:
        print(
            "WARNING: the two logs ran different speed checks, so their GPU times are not "
            "scaled to each other."
        )
        print()
    usable = same_check and len(speeds) == 2
    first.reference = second.reference = min(speeds) if usable else None
    checks = [r.best_check for r in (first, second) if r.best_check]
    if usable and len(checks) == 2:
        first.best_check = second.best_check = min(checks)
    one_speed, two_speed = (
        med([r["metrics"].get("speedMs") for r in run.of("frames")]) for run in (first, second)
    )
    scaled = first.reference is not None
    if scaled:
        slower = ratio_percent(two_speed, one_speed)
        print(
            f"GPU speed check, median: run 1 {number(one_speed)} ms, run 2 {number(two_speed)} ms "
            f"({percent_text(slower)})."
        )
        if abs(slower) > 3:
            print(
                f"WARNING: the GPU ran {abs(slower):.0f}% {'slower' if slower > 0 else 'faster'} "
                "in run 2 than in run 1, as its clock changed with heat or load. The raw GPU "
                "times are not like for like; read the times scaled to the same speed."
            )
        print()
    metrics = [("GPU ms per frame, raw", GPU_KEY, 2)]
    if scaled:
        metrics.append(
            ("GPU ms per frame, best estimate (bursts at full speed, else scaled)", BEST_KEY, 2)
        )
    metrics += [
        ("CPU encode ms (clock speed moves this)", "cpuEncodeMs", 2),
        ("Instructions per frame, millions (the CPU figure to trust)", "instructionsM", 1),
    ]
    over_five = {}
    for motion in ("still", "orbit"):
        print(f"### Camera {motion}")
        print()
        for title, key, digits in metrics:
            rows = []
            for scene in sorted(set(first.scenes()) | set(second.scenes()), key=scene_key):
                one = first.value("frames", scene, key, motion)
                two = second.value("frames", scene, key, motion)
                change = ratio_percent(two, one)
                noise = [first.noise(scene, motion, key)[0], second.noise(scene, motion, key)[0]]
                noise = max([n for n in noise if n is not None], default=None)
                if change is None:
                    verdict = "-"
                elif noise is not None and abs(change) <= max(NOISE_FACTOR * noise, 0.5):
                    verdict = "within noise"
                else:
                    verdict = "changed"
                if key in (GPU_KEY, BEST_KEY) and change is not None and abs(change) > 5:
                    over_five[key] = over_five.get(key, 0) + 1
                row = [scene, number(one, digits), number(two, digits), percent_text(change),
                       "-" if noise is None else f"{noise:.1f}%", verdict]
                if key == BEST_KEY:
                    row.append(f"{first.basis(scene, motion)} | {second.basis(scene, motion)}")
                rows.append(row)
            print(f"**{title}**")
            print()
            header = ["scene", "run 1", "run 2", "change", "noise (larger of the two)", "verdict"]
            if key == BEST_KEY:
                header.append("basis (run 1 | run 2)")
            table(header, rows)
    if second.of("frames") and first.of("frames"):
        rows_total = 2 * len(set(first.scenes()) | set(second.scenes()))
        for key, name in ((GPU_KEY, "raw"), (BEST_KEY, "best estimate")):
            if key == BEST_KEY and not scaled:
                continue
            print(
                f"GPU ms per frame ({name}) differs by more than 5% between the two logs in "
                f"{over_five.get(key, 0)} of {rows_total} scene and camera rows above."
            )
        print()
    compare_passes(first, second)
    compare_one_offs(first, second)


def compare_passes(first, second):
    rows = []
    for scene in sorted(set(first.scenes()) | set(second.scenes()), key=scene_key):
        one = [r for r in first.of("passes", scene, "orbit", SAME_AS_BASE)]
        two = [r for r in second.of("passes", scene, "orbit", SAME_AS_BASE)]
        if not one or not two:
            continue
        names = [p["name"] for p in one[0]["passes"]]
        for index, name in enumerate(names):
            def pick(records):
                return med([r["passes"][index]["exclusiveMs"] for r in records
                            if len(r["passes"]) > index and r["passes"][index]["name"] == name])
            a, b = pick(one), pick(two)
            rows.append([scene, name, number(a, 3), number(b, 3), percent_text(ratio_percent(b, a))])
    if rows:
        print("### Exclusive GPU ms per pass, camera orbiting")
        print()
        table(["scene", "pass", "run 1", "run 2", "change"], rows)


def compare_one_offs(first, second):
    one = {(w, u): v for w, u, v in one_off_rows(first)}
    two = {(w, u): v for w, u, v in one_off_rows(second)}
    rows = []
    for (what, unit), a in one.items():
        b = two.get((what, unit))
        rows.append([what, unit, number(a, 1), number(b, 1), percent_text(ratio_percent(b, a))])
    if rows:
        print("### One-off costs")
        print()
        table(["what", "unit", "run 1", "run 2", "change"], rows)


def baseline_report(paths, environments, base):
    runs = baseline_runs(paths, base)
    if len(runs) == 1:
        print_single(runs[0])
    elif len(runs) == 2:
        print_compare(runs[0], runs[1])
        print("<!-- run 1: " + json.dumps(runs[0].environment, sort_keys=True) + " -->")
        print("<!-- run 2: " + json.dumps(runs[1].environment, sort_keys=True) + " -->")
        print()
    else:
        print("Give one baseline log, or two to compare.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs", nargs="+")
    parser.add_argument("--powermetrics", nargs="*", default=[])
    parser.add_argument("--json", help="also write every result to this file")
    parser.add_argument("--rounds", action="append", default=[], metavar="[SCENE=]N,N")
    arguments = parser.parse_args()

    environments, results, base = read_logs(arguments.logs)
    if base:
        # `--rounds` applies to the timed bursts; the one-off costs are taken once, in round 0.
        timed = [r for r in base if r["kind"] in ("frames", "passes")]
        other = [r for r in base if r["kind"] not in ("frames", "passes")]
        base = keep_rounds(timed, arguments.rounds) + other
        baseline_report(arguments.logs, environments, base)
        if not results:
            return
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
