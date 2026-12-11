"""Run an untimed VM census or compare against the general execution path."""

import argparse
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
MODULES = ("Loader.luau", "NumericLoops.luau", "NumericKernels.luau", "CallKernels.luau", "FunctionPlans.luau")


def replace_once(source, before, after):
    if source.count(before) != 1:
        raise RuntimeError(f"research variant needs updating for {before!r}")
    return source.replace(before, after, 1)


def canonical(source):
    source = replace_once(source, "\n\tlocal loops = {}\n\tlocal calls = if virtualEnvironments",
                          "\n\tif true then return EMPTY, EMPTY, EMPTY, virtualEnvironments end"
                          "\n\tlocal loops = {}\n\tlocal calls = if virtualEnvironments")
    for forwarding in (
        "if c == 0 and not debugging and open == nil then",
        "if not debugging and open == nil then",
        "if proto.usesVarargs and not trace and frame == nil then",
        'if not debugging and c - b >= 4 and type(result) == "string" and #result >= 64 then',
    ):
        source = replace_once(source, forwarding, "if false then")
    return source


def counters(source):
    source = replace_once(source, "local function newsettings()", """local research = {}
local function recordResearch(key)
	research[key] = (research[key] or 0) + 1
end

local function newsettings()""")
    source = replace_once(source, "		while alive do", """		local previousOp
		while alive do""")
    source = replace_once(source, "			local op, a = ins[1], ins[2]", """			local op, a = ins[1], ins[2]
			local original = proto.opcodes[pc]
			local name = if op >= 0 and original then Loader.opNames[original + 1] else tostring(op)
			recordResearch("opcode " .. name)
			if previousOp then recordResearch("transition " .. previousOp .. " -> " .. name) end
			previousOp = name""")
    source = replace_once(source, "local f, b, c = registers[a], ins[3], ins[4]", """local f, b, c = registers[a], ins[3], ins[4]
							recordResearch("call " .. (b == 0 and "open" or tostring(b - 1))
								.. " -> " .. (c == 0 and "open" or tostring(c - 1)))
							recordResearch("callee " .. typeof(f))""")
    source = replace_once(source, "elseif op == -2 then -- Import and fixed call", """elseif op == -2 then -- Import and fixed call
							recordResearch("plan import/call")""")
    source = replace_once(source, "if kernel and kernel(registers) then", """local completed = kernel and kernel(registers)
									if kernel then recordResearch(if completed then "plan loop hit" else "plan loop exit") end
									if completed then""")
    source = replace_once(source, "local values = pack(fromArguments(f, registers, a, b, top))", """recordResearch("pack call results")
								local values = pack(fromArguments(f, registers, a, b, top))""")
    source = replace_once(source, "return returnIfAlive(fromArguments(f, registers, a, b, top))", """recordResearch("plan call/return")
										return returnIfAlive(fromArguments(f, registers, a, b, top))""")
    source = source.replace("local registers = create(stackSize)", 'recordResearch("allocate register frame")\n\t\t\tlocal registers = create(stackSize)')
    source = source.replace("local registers = pool[stackSize] or create(stackSize)",
                            'recordResearch(if pool[stackSize] then "reuse register frame" else "allocate register frame")'
                            '\n\t\t\t\t\tlocal registers = pool[stackSize] or create(stackSize)')
    source = replace_once(source, "passed = pack(...)\n				move(passed, 1, params, 1, registers)",
                          'recordResearch("pack entry arguments")\n				passed = pack(...)'
                          '\n				move(passed, 1, params, 1, registers)')
    source = source.replace("passed.first = 1", 'passed.first = 1; recordResearch("pack trailing arguments")')
    source = replace_once(source, "local prefix = a - base - 1",
                          'local prefix = a - base - 1; if prefix <= 3 then recordResearch("plan varargs/call/return") end')
    source = replace_once(source, "if joined then", 'if joined then recordResearch("plan string concatenation")')
    source = replace_once(source, "latestVersion = Loader.latestVersion,", """latestVersion = Loader.latestVersion,
	researchCounters = function()
		local current = research
		research = {}
		return current
	end,""")
    return source


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("variant", choices=("canonical", "counters"))
    parser.add_argument("runner_args", nargs=argparse.REMAINDER,
                        help="optional mode (bench or test) followed by tools/run.py options")
    args = parser.parse_args()
    mode = "bench"
    if args.runner_args and args.runner_args[0] in ("bench", "test"):
        mode = args.runner_args.pop(0)
    if mode == "test" and args.variant == "counters":
        parser.error("the counter census requires bench mode")
    with tempfile.TemporaryDirectory(prefix=".luauau-research-", dir=ROOT) as temporary:
        directory = Path(temporary)
        for name in MODULES:
            shutil.copyfile(ROOT / name, directory / name)
        source = (ROOT / "Luauau.luau").read_text(encoding="utf-8")
        candidate = directory / "Luauau.luau"
        transform = canonical if args.variant == "canonical" else counters
        candidate.write_text(transform(source), encoding="utf-8")
        command = [sys.executable, str(ROOT / "tools" / "run.py"), mode,
                   "--engines", "native", "bundle", "candidate", "--candidate", str(candidate)]
        if args.variant == "counters":
            command += ["--samples", "1", "--loads", "1"]
        return subprocess.call([*command, *args.runner_args], cwd=ROOT)


if __name__ == "__main__":
    sys.exit(main())
