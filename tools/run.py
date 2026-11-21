"""Run differential tests or phase-separated benchmarks with the Luau CLI."""

import argparse
import os
import pathlib
import platform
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
            source = path.read_bytes()
            native = "nil"
            if "native" in args.engines:
                module = "native" + str(index)
                (directory / f"{module}.luau").write_bytes(b"return function(...)\n" + source + b"\nend\n")
                native = f'require("./{module}")'
            needs_env = str(path.is_relative_to(ROOT / "Fiu")).lower()
            rows.append(f"{{{quote(path.relative_to(ROOT).as_posix())}, {quote(bytecode)}, {native}, {needs_env}}}")

        engines = []
        for name in args.engines:
            if name == "native":
                exports = "nil"
            elif name.startswith("fiu"):
                exports = 'require("../Fiu/Source")'
            elif name == "candidate":
                relative = pathlib.Path(os.path.relpath(args.candidate, directory)).with_suffix("").as_posix()
                if not relative.startswith("../"):
                    relative = "./" + relative
                exports = f"require({quote(relative)})"
            elif name == "bundle":
                exports = 'require("../dist/Luauau")'
            else:
                exports = 'require("../Luauau")'
            engines.append(f"{{{quote(name)}, {exports}}}")
        rendered_rows = ",\n".join(rows)
        setup = (
            'local runner = require("../tools/runner")\n'
            f"runner.{args.mode}({{{', '.join(engines)}}}, {{{rendered_rows}}}, "
            f"{args.samples}, {args.loads}, {args.scale}, {str(args.sample_times).lower()})\n"
        )
        driver = directory / "driver.luau"
        driver.write_text(setup, encoding="ascii")
        print(f"{args.mode} -O{optimization} -g{args.debug}, bytecode {sorted(versions)}, "
              f"{len(paths)} workloads, {platform.system()} {platform.machine()}", flush=True)
        subprocess.run([args.luau, f"-O{optimization}", *args.luau_flag, str(driver)],
                       cwd=ROOT, check=True, timeout=args.timeout)


def positive(text):
    value = int(text)
    if value < 1:
        raise argparse.ArgumentTypeError("expected a positive integer")
    return value


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("test", "bench"))
    parser.add_argument("--engines", nargs="+", choices=(*ENGINES, "candidate", "bundle"))
    parser.add_argument("--candidate", type=pathlib.Path, help="additional module exposing the Luauau API")
    parser.add_argument("--compiler", default="luau-compile")
    parser.add_argument("--luau", default="luau")
    parser.add_argument("--luau-flag", action="append", default=[], help="extra runtime flag, e.g. --luau-flag=--profile")
    parser.add_argument("--compiler-flag", action="append", default=[], help="extra compiler flag, e.g. --compiler-flag=--fflags=...")
    parser.add_argument("-O", "--optimization", type=int, choices=(0, 1, 2), action="append")
    parser.add_argument("-g", "--debug", type=int, choices=(0, 1, 2), default=2)
    parser.add_argument("--filter", default="", help="substring of the case path")
    parser.add_argument("--samples", type=positive, default=7, help="steady-state execution samples per engine")
    parser.add_argument("--sample-times", action="store_true", help="emit paired execution samples in trial order")
    parser.add_argument("--loads", type=positive, default=40, help="iterations for each loading phase")
    parser.add_argument("--scale", type=positive, default=1, help="work per execution as a multiple of the default")
    parser.add_argument("--timeout", type=positive, default=180, help="CLI timeout in seconds per optimization level")
    args = parser.parse_args()
    if args.engines is None:
        args.engines = ("native", "luauau") if args.mode == "test" else ENGINES
        if args.candidate:
            args.engines = (*args.engines, "candidate")
    if "candidate" in args.engines:
        if not args.candidate or not args.candidate.is_file():
            parser.error("candidate engine requires --candidate pointing to a Luau module")
        args.candidate = args.candidate.resolve()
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
    for optimization in args.optimization or ([0, 1, 2] if args.mode == "test" else [2]):
        run(args, paths, optimization)


if __name__ == "__main__":
    main()
