"""Run differential tests or phase-separated benchmarks with the Luau CLI."""

import argparse
import os
import pathlib
import platform
import random
import subprocess
import tempfile


ROOT = pathlib.Path(__file__).resolve().parents[1]
ENGINES = ("native", "fiu", "fiu-fast", "luauau")


def quote(data):
    if isinstance(data, str):
        data = data.encode()
    return '"' + ''.join(f"\\{byte:03}" for byte in data) + '"'


def compile_source(path, args, optimization):
    command = [args.compiler, "--binary", f"-O{optimization}", f"-g{args.debug}",
               *args.compiler_flag, str(path)]
    result = subprocess.run(command, capture_output=True)
    if result.returncode or not result.stdout or result.stdout[0] == 0:
        detail = result.stderr or result.stdout
        raise RuntimeError(f"{args.compiler} could not compile {path}\n{detail.decode(errors='replace')}")
    return result.stdout


def cases(args):
    if args.mode == "bench":
        return sorted((ROOT / "tests" / "bench").glob("*.luau"))
    conformance = ROOT / "Fiu" / "tests" / "Conformance"
    staging = ROOT / "Fiu" / "tests" / "Staging"
    library = ("assert", "attrib", "bitwise", "buffers", "calls", "clear", "constructs",
               "datetime", "ifelseexpr", "literals", "math", "move", "pm", "sort", "strconv",
               "stringinterp", "strings", "tables", "tpack", "utf8", "vararg")
    return sorted((ROOT / "tests" / "semantics").glob("*.luau")) + sorted(
        path for path in [*staging.rglob("*.lua"), *(conformance / "Instructions").glob("*.lua"),
                          *(conformance / f"{name}.lua" for name in library)]
        if path.is_file() and b"--!ctx Luau" not in path.read_bytes()[:32]
    )


def run(args, paths, optimization):
    with tempfile.TemporaryDirectory(prefix=".luauau-", dir=ROOT) as directory:
        directory = pathlib.Path(directory)
        rows = []
        versions = set()
        for index, path in enumerate(paths):
            bytecode = compile_source(path, args, optimization)
            versions.add(bytecode[0])
            native = "nil"
            native_mutable = "nil"
            if "native" in args.engines and not args.stock_bytecode:
                module = "native" + str(index)
                source = b"return function(...)\n" + path.read_bytes() + b"\nend\n"
                (directory / f"{module}.luau").write_bytes(source)
                native = f'require("./{module}")'
                if "native-mutable" in args.engines:
                    (directory / f"{module}_mutable.luau").write_bytes(source)
                    native_mutable = f'require("./{module}_mutable")'
            needs_env = str(path.is_relative_to(ROOT / "Fiu")).lower()
            rows.append(f"{{{quote(path.relative_to(ROOT).as_posix())}, {quote(bytecode)}, "
                        f"{native}, {needs_env}, {native_mutable}}}")

        engines = []
        for name in args.engines:
            if name in ("native", "native-mutable"):
                exports = "nil"
            elif name.startswith("fiu"):
                exports = 'require("../Fiu/Source")'
            elif name in ("candidate", "baseline"):
                module = args.candidate if name == "candidate" else args.baseline
                relative = pathlib.Path(os.path.relpath(module.resolve(), directory)).with_suffix("").as_posix()
                if not relative.startswith("../"):
                    relative = "./" + relative
                exports = f"require({quote(relative)})"
            elif name == "bundle":
                exports = 'require("../dist/Luauau")'
            else:
                exports = 'require("../Luauau")'
            engines.append(f"{{{quote(name)}, {exports}}}")
        rendered_rows = ",\n".join(rows)
        arguments = f"{{{', '.join(engines)}}}, {{{rendered_rows}}}"
        if args.mode == "bench":
            sample_times = str(args.sample_times or args.processes > 1).lower()
            arguments += (f", {args.samples}, {args.loads}, {args.scale}, {sample_times}, "
                          f"{args.repeat}, {str(args.cold).lower()}, "
                          f"{str(args.stock_bytecode).lower()}, {str(args.phases).lower()}")
        elif args.opcode_coverage:
            arguments += ", true"
        setup = 'local runner = require("../tools/runner")\n' + f"runner.{args.mode}({arguments})\n"
        driver = directory / "driver.luau"
        driver.write_text(setup, encoding="ascii")
        print(f"{args.mode} -O{optimization} -g{args.debug}, bytecode {sorted(versions)}, "
              f"{len(paths)} workloads, {platform.system()} {platform.machine()}", flush=True)
        subprocess.run([args.luau, f"-O{optimization}", f"-g{args.debug}", *args.luau_flag, str(driver)],
                       cwd=ROOT, check=True, timeout=args.timeout)


def positive(text):
    value = int(text)
    if value < 1:
        raise argparse.ArgumentTypeError("expected a positive integer")
    return value


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("test", "bench"))
    parser.add_argument("--engines", nargs="+", choices=(*ENGINES, "candidate", "baseline", "bundle", "native-mutable"))
    parser.add_argument("--candidate", type=pathlib.Path, help="additional module exposing the Luauau API")
    parser.add_argument("--baseline", type=pathlib.Path, help="reference VM module to compare alongside a candidate")
    parser.add_argument("--compiler", default="luau-compile")
    parser.add_argument("--luau", default="luau")
    parser.add_argument("--luau-flag", action="append", default=[], help="extra runtime flag, e.g. --luau-flag=--profile")
    parser.add_argument("--compiler-flag", action="append", default=[], help="extra compiler flag, e.g. --compiler-flag=--fflags=...")
    parser.add_argument("-O", "--optimization", type=int, choices=(0, 1, 2), action="append")
    parser.add_argument("-g", "--debug", type=int, choices=(0, 1, 2), default=2)
    parser.add_argument("--filter", default="", help="substring of the case path")
    parser.add_argument("--samples", type=positive, default=7, help="steady-state execution samples per engine")
    parser.add_argument("--sample-times", action="store_true", help="emit paired execution samples in trial order")
    parser.add_argument("--opcode-coverage", action="store_true", help="trace differential tests and report covered opcodes")
    parser.add_argument("--loads", type=positive, default=40, help="load iterations per workload")
    parser.add_argument("--scale", type=positive, default=1, help="work per execution as a multiple of the default")
    parser.add_argument("--repeat", type=positive, default=1, help="benchmark invocations per timed sample at fixed scale")
    parser.add_argument("--cold", action="store_true", help="also measure first execution of each benchmark binding")
    parser.add_argument("--stock-bytecode", action="store_true", help="run identical bytecode in the stock benchmark CLI")
    parser.add_argument("--phases", action="store_true", help="measure preparation, rebinding, first run, total cost, and heap")
    parser.add_argument("--processes", type=positive, default=1, help="independent benchmark CLI processes per level")
    parser.add_argument("--shuffle-seed", type=int, help="seed for benchmark workload order (default 0 for multiple processes)")
    parser.add_argument("--timeout", type=positive, default=180, help="CLI timeout in seconds per process")
    args = parser.parse_args()
    args.stock_bytecode = args.stock_bytecode or args.phases
    if args.engines is None:
        args.engines = ("native", "luauau") if args.mode == "test" else ENGINES
        for name in ("candidate", "baseline"):
            if getattr(args, name):
                args.engines = (*args.engines, name)
    if args.mode == "test" and (args.cold or args.repeat != 1 or args.processes != 1
                                or args.shuffle_seed is not None or "native-mutable" in args.engines):
        parser.error("--cold, --repeat, --processes, --shuffle-seed and native-mutable require bench mode")
    for name in ("candidate", "baseline"):
        module = getattr(args, name)
        if name in args.engines and (not module or not module.is_file()):
            parser.error(f"{name} engine requires --{name} pointing to a Luau module")
    if "bundle" in args.engines and not (ROOT / "dist" / "Luauau.luau").is_file():
        parser.error("standalone bundle missing. Run python tools/build.py.")
    if any(engine.startswith("fiu") for engine in args.engines) and not (ROOT / "Fiu" / "Source.lua").is_file():
        parser.error("Fiu baseline checkout missing. Run git submodule update --init.")
    case_filter = args.filter.replace("\\", "/").lower()
    paths = [path for path in cases(args) if case_filter in path.relative_to(ROOT).as_posix().lower()]
    if not paths:
        parser.error("no cases matched")
    if args.mode == "bench" and "native" not in args.engines:
        parser.error("benchmarks require the native engine for checksum verification")
    if args.stock_bytecode and (args.mode != "bench" or "native-mutable" in args.engines):
        parser.error("--stock-bytecode and --phases require bench mode without native-mutable")
    if args.opcode_coverage and (args.mode != "test" or args.engines[0] != "native"
                                 or not {"luauau", "candidate", "baseline"}.intersection(args.engines)):
        parser.error("--opcode-coverage requires test mode with native first and a debug Luauau engine")
    for optimization in args.optimization or ([0, 1, 2] if args.mode == "test" else [2]):
        for index in range(args.processes):
            ordered = paths
            if args.shuffle_seed is not None or args.processes > 1:
                seed = (args.shuffle_seed or 0) + index
                ordered = paths.copy()
                random.Random(seed).shuffle(ordered)
                print(f"process\t{index + 1}\tseed={seed}", flush=True)
            run(args, ordered, optimization)


if __name__ == "__main__":
    main()
