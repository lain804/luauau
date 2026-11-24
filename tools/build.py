"""Build and verify the standalone Luauau distribution with Darklua."""

import argparse
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile


ROOT = pathlib.Path(__file__).resolve().parents[1]
DIST = ROOT / "dist" / "Luauau.luau"
DARKLUA_VERSION = "darklua 0.19.0"
OPTIMIZE = "--!optimize 2\n"


def executable(command):
    path = shutil.which(command)
    if path is None:
        raise SystemExit(f"Cannot find {command} on PATH")
    return str(pathlib.Path(path).resolve())


def build(darklua, compiler, luau, check):
    generator = ROOT / "tools" / "generate_numeric_kernels.py"
    subprocess.run([sys.executable, str(generator), "--check"], check=True)
    darklua, compiler, luau = map(executable, (darklua, compiler, luau))
    version = subprocess.check_output([darklua, "--version"], text=True).strip()
    if version != DARKLUA_VERSION:
        raise SystemExit(f"Expected {DARKLUA_VERSION}, found {version}")

    with tempfile.TemporaryDirectory(prefix="luauau-standalone-") as directory:
        isolated = pathlib.Path(directory)
        module = isolated / DIST.name
        subprocess.run(
            [darklua, "process", "--config", ".darklua.json", "Luauau.luau", str(module)],
            cwd=ROOT,
            check=True,
        )
        bundled = module.read_text(encoding="utf-8")
        if not bundled.startswith(OPTIMIZE):
            raise SystemExit("The standalone artifact must start with --!optimize 2")
        if re.search(r"\brequire\s*(?:[(\"'{]|\[\[)", bundled):
            raise SystemExit("Darklua left a require call in the standalone artifact")
        output = (bundled.rstrip() + "\n").encode("utf-8")
        module.write_bytes(output)
        subprocess.run([compiler, "--null", str(module)], cwd=isolated, check=True)

        # Use the full API smoke test where relative imports cannot reach the checkout.
        consumer = isolated / "consumer.luau"
        shutil.copyfile(ROOT / "tests" / "api.luau", consumer)
        subprocess.run([luau, str(consumer), "-a", "./Luauau"], cwd=isolated, check=True)

        if check:
            if not DIST.is_file() or DIST.read_bytes() != output:
                raise SystemExit("dist/Luauau.luau is stale. Run python tools/build.py to regenerate it")
        else:
            DIST.parent.mkdir(exist_ok=True)
            with tempfile.TemporaryDirectory(prefix=".luauau-", dir=DIST.parent) as staging:
                staged_module = pathlib.Path(staging) / DIST.name
                staged_module.write_bytes(output)
                staged_module.replace(DIST)

    print("Verified dist/Luauau.luau as a standalone module")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--darklua", default="darklua")
    parser.add_argument("--compiler", default="luau-compile")
    parser.add_argument("--luau", default="luau")
    parser.add_argument("--check", action="store_true", help="verify the checked-in bundle is reproducible")
    args = parser.parse_args()
    build(args.darklua, args.compiler, args.luau, args.check)


if __name__ == "__main__":
    main()
