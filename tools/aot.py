"""Build a research adapter for a validated numeric bytecode subset."""

import argparse
import os
from pathlib import Path
import subprocess
import tempfile

from run import ROOT, compile_source, quote


ADAPTER = """\
--!optimize 2
local VM = require(%s)

local function numericBounds(limit, step, first)
    return math.abs(limit) < math.huge and math.abs(step) < math.huge
        and math.abs(first) < math.huge and step ~= 0
        and first + step ~= first and limit + step ~= limit
end

local compiled = {
    %s
}
local prepared = setmetatable({}, {__mode = "k"})
local wrappedRuns = setmetatable({}, {__mode = "k"})

local function find(bytes)
    return compiled[if typeof(bytes) == "buffer" then buffer.tostring(bytes) else bytes]
end

local function deserialize(bytes, settings)
    local module = VM.deserialize(bytes, settings)
    if settings == nil then prepared[module] = find(bytes) end
    return module
end

local function load(input, environment, settings)
    local fallback, close = VM.load(input, environment, settings)
    if settings ~= nil then return fallback, close end
    local run = if type(input) == "table" then prepared[input] else find(input)
    if not run then return fallback, close end
    local alive = true
    local function wrapped(...)
        if alive then return run(fallback, ...) end
    end
    wrappedRuns[wrapped] = fallback
    return wrapped, function()
        alive = false
        close()
    end
end

local function getcoverage(run, protoId, callback)
    return VM.getcoverage(wrappedRuns[run] or run, protoId, callback)
end

local exports = table.clone(VM)
exports.deserialize, exports.luau_deserialize, exports.lua_deserialize = deserialize, deserialize, deserialize
exports.load, exports.luau_load, exports.lua_load = load, load, load
exports.getcoverage, exports.luau_getcoverage = getcoverage, getcoverage
return table.freeze(exports)
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, nargs="+", help="numeric Luau source to compile at -O2 -g2")
    parser.add_argument("--compiler", default="luau-compile")
    parser.add_argument("--luau", default="luau")
    parser.add_argument("--output", type=Path, default=ROOT / ".luauau-aot" / "Candidate.luau")
    args = parser.parse_args()
    output = args.output.resolve()
    if not output.is_relative_to(ROOT):
        parser.error("output must be inside an ignored .luauau-* directory in the repository")
    relative = output.relative_to(ROOT)
    if len(relative.parts) < 2 or not relative.parts[0].startswith(".luauau-") or output.suffix != ".luau":
        parser.error("output must be a .luau file inside an ignored .luauau-* directory")
    bundle = ROOT / "dist" / "Luauau.luau"
    if not bundle.is_file():
        parser.error("missing dist/Luauau.luau, run python tools/build.py")

    args.debug = 2
    args.compiler_flag = []
    compiled = {}
    with tempfile.TemporaryDirectory(prefix=".luauau-aot-emit-", dir=ROOT) as directory:
        fixture = Path(directory) / "driver.luau"
        for path in args.source:
            bytecode = compile_source(path.resolve(), args, 2)
            fixture.write_text('local emit = require("../tools/aot_emit")\nprint(emit(' + quote(bytecode) + "))\n",
                               encoding="ascii")
            result = subprocess.run([args.luau, str(fixture)], capture_output=True, text=True, check=False, timeout=60)
            if result.returncode:
                parser.error(f"{path}: {result.stderr.strip()}")
            compiled[bytecode] = result.stdout.removeprefix("return ").strip()

        require_path = Path(os.path.relpath(bundle, output.parent)).with_suffix("").as_posix()
        entries = ",\n    ".join(f"[{quote(bytecode)}] = {function}" for bytecode, function in compiled.items())
        candidate = Path(directory) / "Candidate.luau"
        candidate.write_bytes((ADAPTER % (quote(require_path), entries)).encode("ascii"))
        checked = subprocess.run([args.compiler, "--null", str(candidate)], capture_output=True, text=True, timeout=60)
        if checked.returncode:
            parser.error(checked.stderr.strip() or checked.stdout.strip())
        output.parent.mkdir(parents=True, exist_ok=True)
        candidate.replace(output)
    print(f"compiled {len(compiled)} prototypes to {output} ({output.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
