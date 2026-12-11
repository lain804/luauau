"""Build, verify, and benchmark the standalone release against the pinned VM."""

import argparse
import io
import math
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile
import zipfile


ROOT = Path(__file__).resolve().parents[1]
BASELINE = "b5dff5475732629e5c867a9298d358d98a0fa9ff"
BASELINE_FILES = ("Luauau.luau", "Loader.luau", "NumericLoops.luau", "CallKernels.luau")
HISTORICAL = {
    3: (590, ""), 4: (600, ""), 5: (610, ""), 6: (640, ""),
    7: (720, "LuauCompileUdataDirect=false,LuauIntegerType=false,LuauCompileDuptableConstantPack2=true"),
    8: (720, "LuauCompileUdataDirect=false,LuauIntegerType=true"),
    9: (720, "LuauCompileUdataDirect=true"),
    10: (730, "LuauBytecodeCostModel=false,LuauEmitCallFeedback=false,DebugLuauUserDefinedClasses=true"),
    11: (736, "LuauCompileFastpcall=false,LuauCompileEmitVectorDouble=false,LuauBytecodeCostModel=false,LuauEmitCallFeedback=true"),
    12: (730, ""), 13: (736, "LuauCompileFastpcall=false,LuauCompileEmitVectorDouble=true"),
    14: (745, ""),
}


def run(command, capture=False):
    result = subprocess.run(command, cwd=ROOT, text=True, stdout=subprocess.PIPE if capture else None)
    if capture:
        print(result.stdout, end="", flush=True)
    result.check_returncode()
    return result.stdout


def sign_probability(wins, trials):
    return sum(math.comb(trials, k) for k in range(wins, trials + 1)) / 2**trials


def report(output):
    samples = {}
    for line in output.splitlines():
        if line.startswith("samples\t"):
            _, workload, engine, raw = line.split("\t")
            samples.setdefault(workload, {})[engine] = [float(value) for value in raw.split(",")]
    if not samples:
        raise RuntimeError("benchmark produced no paired samples")

    compare(samples, "candidate")
    compare(samples, "luauau")


def compare(samples, reference):
    penalty = 1.03
    alpha = 0.05 / (2 * len(samples))
    counts = {"improved": 0, "regressed": 0, "inconclusive": 0}
    speeds = {}
    print(f"workload\t{reference}_vs_bundle_speedup\tdecision")
    for workload, engines in samples.items():
        ratios = [prior / max(current, 1e-9)
                  for prior, current in zip(engines[reference], engines["bundle"], strict=True)]
        speeds[workload] = statistics.median(ratios)
        faster = sign_probability(sum(r > penalty for r in ratios), len(ratios))
        slower = sign_probability(sum(r < 1 / penalty for r in ratios), len(ratios))
        decision = "improved" if faster <= alpha else "regressed" if slower <= alpha else "inconclusive"
        counts[decision] += 1
        print(f"{workload}\t{speeds[workload]:.4f}\t{decision}")

    regular = [speed for workload, speed in speeds.items()
               if Path(workload).stem not in ("affine", "progressions")]
    print(f"paired: geomean {statistics.geometric_mean(speeds.values()):.4f}x, "
          f"median {statistics.median(speeds.values()):.4f}x, worst {min(speeds.values()):.4f}x")
    if regular:
        print(f"paired without exact progressions: geomean {statistics.geometric_mean(regular):.4f}x")
    print(", ".join(f"{count} {label}" for label, count in counts.items()))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--darklua", default="darklua")
    parser.add_argument("--luau", default="luau")
    parser.add_argument("--compiler", default="luau-compile")
    parser.add_argument("--samples", type=int, default=17)
    parser.add_argument("--loads", type=int, default=80)
    parser.add_argument("--historical-compilers", type=Path, help="release directories named 590, 600, etc.")
    parser.add_argument("--verify-only", action="store_true", help="run verification without the baseline benchmark")
    args = parser.parse_args()
    runner = [sys.executable, "tools/run.py"]
    test = [*runner, "test", "--luau", args.luau]
    run([args.luau, "tests/api.luau"])
    run([args.luau, "tests/opcodes.luau"])
    build = [sys.executable, "tools/build.py", "--darklua", args.darklua,
             "--luau", args.luau, "--compiler", args.compiler]
    run(build)
    run([*build, "--debug"])
    suites = [*test, "--engines", "native", "luauau", "bundle", "candidate",
              "--candidate", ".luauau-debug/Luauau.luau"]
    run([*suites, "--compiler", args.compiler, "-g", "2", "--opcode-coverage"])
    run([*suites, "--compiler", args.compiler, "-g", "0"])
    for mode, module in (("release", "../dist/Luauau"), ("debug", "../.luauau-debug/Luauau")):
        run([args.luau, "tests/api.luau", "-a", module, mode])
        run([args.luau, "tests/opcodes.luau", "-a", module, mode])

    if args.historical_compilers:
        for version, (release, flags) in HISTORICAL.items():
            directory = args.historical_compilers.resolve() / str(release)
            compiler = directory / "luau-compile"
            if not compiler.is_file():
                compiler = compiler.with_suffix(".exe")
            command = [*suites, "--compiler", str(compiler), "-O", "2"]
            if flags:
                command += [f"--compiler-flag=--fflags={flags}"]
            for case_filter in ("tests/semantics", "Fiu/tests/Staging") if version == 3 else (None,):
                output = run([*command, "--filter", case_filter] if case_filter else command, capture=True)
                if f"bytecode [{version}]" not in output:
                    raise RuntimeError(f"historical compiler failed to emit bytecode version {version}")

    if args.verify_only:
        return

    archive = subprocess.check_output(
        ["git", "archive", "--format=zip", BASELINE, "--", *BASELINE_FILES], cwd=ROOT
    )
    with tempfile.TemporaryDirectory(prefix=".luauau-prior-", dir=ROOT) as directory:
        with zipfile.ZipFile(io.BytesIO(archive)) as source:
            source.extractall(directory)
        output = run([*runner, "bench", "--luau", args.luau, "--compiler", args.compiler,
                      "--engines", "native", "fiu", "fiu-fast", "candidate", "luauau", "bundle",
                      "--candidate", str(Path(directory) / "Luauau.luau"),
                      "--samples", str(args.samples), "--loads", str(args.loads), "--sample-times"], capture=True)
    report(output)


if __name__ == "__main__":
    main()
