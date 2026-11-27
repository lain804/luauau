"""Measure the current standalone bundle against the pinned campaign baseline."""

import argparse
from collections import defaultdict
import hashlib
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile

from run import ROOT, positive


BASELINE = "e0ff17010f06424e87a6e85268d855b470274473"
BASELINE_SHA256 = "1400cb4ce26a7d5a81c3ee34f9d44a1339321fb727401ffae2fa47e945af81f3"
EXACT_CASES = {"tests/bench/affine.luau", "tests/bench/progressions.luau"}


def report(output, workloads, processes, count):
    trials = defaultdict(dict)
    process = None
    for line in output.splitlines():
        columns = line.split("\t")
        if columns[0] == "process":
            process = int(columns[1])
        elif columns[0] == "samples" and columns[2] in ("candidate", "bundle"):
            _, workload, engine, raw = columns
            if process is None or engine in trials[process, workload]:
                raise ValueError(f"duplicate or unpaired samples for {workload}")
            values = [float(value) for value in raw.split(",")]
            if len(values) != count or not all(value > 0 for value in values):
                raise ValueError(f"invalid samples for {workload}")
            trials[process, workload][engine] = values

    regular = workloads - EXACT_CASES
    by_process = defaultdict(list)
    combined = []
    print("workload\tpaired_speedup\tprocess_medians")
    for workload in sorted(workloads):
        pairs = []
        medians = []
        for process in range(1, processes + 1):
            trial = trials[process, workload]
            ratios = [a / b for a, b in zip(trial["candidate"], trial["bundle"], strict=True)]
            medians.append(statistics.median(ratios))
            pairs.extend(ratios)
        speedup = statistics.median(pairs)
        print(f"{workload}\t{speedup:.4f}\t" + ",".join(f"{value:.4f}" for value in medians))
        if workload in regular:
            combined.append(speedup)
            for process, median in enumerate(medians, 1):
                by_process[process].append(median)
    for process, medians in by_process.items():
        print(f"process {process} regular geomean {statistics.geometric_mean(medians):.4f}x")
    print(f"{len(regular)} pinned regular workloads, pooled paired geomean {statistics.geometric_mean(combined):.4f}x")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--luau", default="luau")
    parser.add_argument("--compiler", default="luau-compile")
    parser.add_argument("--processes", type=positive, default=3)
    parser.add_argument("--samples", type=positive, default=17)
    parser.add_argument("--loads", type=positive, default=80)
    parser.add_argument("--seed", type=int, default=761)
    parser.add_argument("--output", type=Path, required=True, help="new file for raw paired samples")
    args = parser.parse_args()
    if args.output.exists():
        parser.error("output already exists")
    baseline = subprocess.check_output(["git", "show", f"{BASELINE}:dist/Luauau.luau"], cwd=ROOT)
    if hashlib.sha256(baseline).hexdigest() != BASELINE_SHA256:
        raise RuntimeError("pinned bundle hash mismatch")
    workloads = set(subprocess.check_output(
        ["git", "ls-tree", "-r", "--name-only", BASELINE, "tests/bench"], cwd=ROOT, text=True
    ).splitlines())

    with tempfile.TemporaryDirectory(prefix=".luauau-campaign-", dir=ROOT) as directory:
        pinned = Path(directory) / "Pinned.luau"
        pinned.write_bytes(baseline)
        output = subprocess.check_output([
            sys.executable, str(ROOT / "tools" / "run.py"), "bench", "--engines", "native", "candidate", "bundle",
            "--candidate", str(pinned), "--luau", args.luau, "--compiler", args.compiler,
            "--processes", str(args.processes), "--samples", str(args.samples), "--loads", str(args.loads),
            "--shuffle-seed", str(args.seed), "--sample-times", "--cold",
        ], cwd=ROOT, text=True)
    with args.output.open("x", encoding="utf-8") as file:
        file.write(f"baseline\t{BASELINE}\n")
        file.write(f"bundle-sha256\t{hashlib.sha256((ROOT / 'dist' / 'Luauau.luau').read_bytes()).hexdigest()}\n")
        file.write(output)
    report(output, workloads, args.processes, args.samples)


if __name__ == "__main__":
    main()
