local VM = require((...) or "../Luauau")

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

local forwarding = string.char(3, 1, 6) .. "finish"
	.. string.char(1, 2, 0, 0, 1, 6)
	.. string.pack("<I4I4I4I4I4I4", 65, 7, 0, 63 + 256, 21, 22)
	.. string.char(1, 3, 1, 0, 0, 0, 0, 0, 0)
local forward, stopForwarding = VM.load(forwarding, {finish = function(...)
	coroutine.yield(marker, ...)
	return "discarded"
end})
local forwardingThread = coroutine.create(forward)
local suspended = table.pack(coroutine.resume(forwardingThread, nil, 5, nil))
assert(suspended.n == 5 and suspended[1] and suspended[2] == marker and suspended[4] == 5)
assert(suspended[3] == nil and suspended[5] == nil)
stopForwarding()
local stopped = table.pack(coroutine.resume(forwardingThread))
assert(stopped.n == 1 and stopped[1])
print("Coverage, hooks, close, and tail-result checks passed")

-- FASTCALL2 with two preparatory moves, a two-part import, and a fixed CALL.
local function importFixture(returnCount)
	local path = 0x80000400
	local instructions = string.pack("<I4I4I4I4I4I4I4I4",
		74 + 72 * 256 + 5 * 2^24, 1,
		6 + 3 * 256, 6 + 4 * 256 + 2^16,
		12 + 2 * 256 + 2 * 2^16, path,
		21 + 2 * 256 + 3 * 2^16 + 2 * 2^24,
		22 + 2 * 256 + (returnCount + 1) * 2^16)
	return string.char(3, 2, 3) .. "lib" .. string.char(4) .. "read"
		.. string.char(1, 5, 2, 0, 0, 8) .. instructions
		.. string.char(3, 3, 1, 3, 2, 4) .. string.pack("<I4", path)
		.. string.rep("\0", 6)
end

local imported = importFixture(1)
local lookups = {}
local namespace = setmetatable({}, {
	__index = function(_, key)
		lookups[#lookups + 1] = key
		return function(x, y)
			coroutine.yield("calling")
			return x + y
		end
	end,
})
local lookupEnv = setmetatable({}, {
	__index = function(_, key)
		lookups[#lookups + 1] = key
		return namespace
	end,
})
local read = VM.load(imported, lookupEnv)
local readerThread = coroutine.create(read)
local ready, phase = coroutine.resume(readerThread, 8, 13)
assert(ready and phase == "calling")
local done, value = coroutine.resume(readerThread)
assert(done and value == 21 and table.concat(lookups, ",") == "lib,read")
namespace.read = function(x, y) return x * y end
assert(read(8, 13) == 104 and table.concat(lookups, ",") == "lib,read,lib")

local keepArgs = VM.load(importFixture(3), lookupEnv)
local product, left, right = keepArgs(4, 5)
assert(product == 20 and left == 4 and right == 5)

local called = false
local stopImport
local closeAfterLookup, closeImport = VM.load(imported, setmetatable({}, {
	__index = function()
		stopImport()
		return {read = function() called = true end}
	end,
}))
stopImport = closeImport
assert(select("#", closeAfterLookup(4, 5)) == 0 and not called)

local importError = VM.load(imported, {lib = setmetatable({}, {
	__index = function() error(marker, 0) end,
})})
local importedOk, importedError = pcall(importError, 4, 5)
assert(not importedOk and importedError == marker)
print("Import fusion, mutable lookups, yields, and alias checks passed")
