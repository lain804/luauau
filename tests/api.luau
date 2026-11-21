local VM = require("../Luauau")

-- Version 3, one prototype with COVERAGE and RETURN on lines 9 and 10.
local bytes = string.char(3, 0, 1, 1, 0, 0, 0, 2)
	.. string.pack("<I4I4", 69, 22 + 65536)
	.. string.char(0, 0, 0, 0, 1, 1, 0, 1)
	.. string.pack("<i4", 9)
	.. string.char(0, 0)
local module = VM.deserialize(buffer.fromstring(bytes), {bytecodeVersion = 3})
local steps, interrupts = 0, 0
local run, close = VM.load(module, {}, {
	callHooks = {
		stepHook = function(_, info)
			steps += 1
			assert(info.pc == if steps % 2 == 1 then 1 else 2)
			assert(info.name == if info.pc == 1 then "COVERAGE" else "RETURN")
		end,
		interruptHook = function()
			interrupts += 1
		end,
	},
})
run()
run()
close()
run()
assert(steps == 4 and interrupts == 2)
VM.getcoverage(module, nil, function(_, _, depth, counts, maxLine)
	assert(depth == 0 and counts[9] == 2 and maxLine == 10)
end)

local marker = {}
local panic = false
local fail = VM.load(module, {}, {
	errorHandling = true,
	callHooks = {
		stepHook = function() error(marker, 0) end,
		panicHook = function(message)
			assert(message == marker)
			panic = true
		end,
	},
})
local ok, message = pcall(fail)
assert(not ok and message == marker and panic)

-- Version 3 code for return finish(), with an open-result CALL and RETURN.
local tail = string.char(3, 1, 6) .. "finish"
	.. string.char(1, 1, 0, 0, 0, 4)
	.. string.pack("<I4I4I4I4", 7, 0, 21 + 65536, 22)
	.. string.char(1, 3, 1, 0, 0, 0, 0, 0, 0)
local stopTail
local runTail, closeTail = VM.load(tail, {finish = function()
	stopTail()
	return "discarded"
end})
stopTail = closeTail
assert(select("#", runTail()) == 0)

local opcodes = {}
local tracedTail = VM.load(tail, {finish = function() return nil, 5, nil end}, {
	callHooks = {stepHook = function(_, info)
		opcodes[#opcodes + 1] = info.name
	end},
})
local result = table.pack(tracedTail())
assert(result.n == 3 and result[2] == 5)
assert(table.concat(opcodes, ",") == "GETGLOBAL,CALL,RETURN")
print("Coverage, hooks, close, and tail-result checks passed")
