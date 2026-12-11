local modulePath, buildMode = ...
local VM = require(modulePath or "../Luauau")
local debugBuild = buildMode ~= "release"

-- Version 3, one prototype with COVERAGE and RETURN on lines 9 and 10.
local bytes = string.char(3, 0, 1, 1, 0, 0, 0, 2)
	.. string.pack("<I4I4", 69, 22 + 65536)
	.. string.char(0, 0, 0, 0, 1, 1, 0, 1)
	.. string.pack("<i4", 9)
	.. string.char(0, 0)
local badSettings = {reuseClosures = 1}
local valid, settingsError = pcall(VM.validatesettings, badSettings)
assert(not valid and string.find(settingsError, "invalid setting reuseClosures", 1, true))
if buildMode then
	assert(pcall(VM.deserialize, bytes, badSettings) == not debugBuild)
	assert(pcall(VM.load, VM.deserialize(bytes), {}, badSettings) == not debugBuild)
end
for _, input in {bytes, buffer.fromstring(bytes)} do
	for _, load in {VM.load, VM.luau_load, VM.lua_load} do
		local ok, message = pcall(load, input)
		assert(not ok and string.find(message, "module returned by deserialize", 1, true))
	end
end
local steps, interrupts = 0, 0
local run, close = VM.load(VM.deserialize(buffer.fromstring(bytes)), {}, {
	bytecodeVersion = 3,
	callHooks = {
		stepHook = if debugBuild then function(_, info)
			steps += 1
			assert(info.pc == if steps % 2 == 1 then 1 else 2)
			assert(info.name == if info.pc == 1 then "COVERAGE" else "RETURN")
		end else nil,
		interruptHook = function(_, info)
			interrupts += 1
			assert(info.name == "RETURN" and info.pc == 2 and info.top == 0)
		end,
	},
})
run()
run()
close()
run()
assert(steps == (if debugBuild then 4 else 0) and interrupts == 2)
VM.getcoverage(run, nil, function(_, _, depth, counts, maxLine)
	assert(depth == 0 and counts[9] == 2 and maxLine == 10)
end)
local independent, stopIndependent = VM.luau_load(VM.deserialize(bytes))
VM.luau_getcoverage(independent, nil, function(_, _, _, counts)
	assert(counts[9] == 0)
end)
independent()
stopIndependent()
stopIndependent()
independent()
VM.getcoverage(independent, nil, function(_, _, _, counts)
	assert(counts[9] == 1)
end)
assert(not pcall(VM.getcoverage, function() end, nil, function() end))
assert(VM.deserialize == VM.luau_deserialize and VM.deserialize == VM.lua_deserialize)
local coverageModule = VM.deserialize(bytes)
local uninstrumented = VM.deserialize(bytes:sub(1, 8) .. string.pack("<I4", 0) .. bytes:sub(13))
assert(uninstrumented.main.coverage == nil)
local runUninstrumented = VM.load(uninstrumented)
runUninstrumented()
VM.getcoverage(runUninstrumented, nil, function(_, _, depth, counts, maxLine)
	assert(depth == 0 and next(counts) == nil and maxLine == 10)
end)
local countFirst, stopFirst = VM.load(coverageModule)
local countSecond = VM.luau_load(coverageModule)
countFirst()
stopFirst()
countFirst()
countSecond()
for _, target in {coverageModule, countSecond} do
	VM.getcoverage(target, nil, function(_, _, _, counts)
		assert(counts[9] == 2)
	end)
end

local marker = {}
if debugBuild then
	local panic = false
	local fail = VM.load(coverageModule, {}, {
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
else
	for _, options in {
		{errorHandling = true},
		{callHooks = {stepHook = function() end}},
		{callHooks = {panicHook = function() end}},
	} do
		local ok, message = pcall(VM.load, coverageModule, {}, options)
		assert(not ok and string.find(message, "require a debug build", 1, true))
	end
end

-- Version 3 code for return finish(), with an open-result CALL and RETURN.
local tail = string.char(3, 1, 6) .. "finish"
	.. string.char(1, 1, 0, 0, 0, 4)
	.. string.pack("<I4I4I4I4", 7, 0, 21 + 65536, 22)
	.. string.char(1, 3, 1, 0, 0, 0, 0, 0, 0)
local tailModule = VM.deserialize(tail)
local withLocals = tail:sub(1, -3) .. string.char(1, 1, 1, 0, 4, 0, 0, 0)
local debugProto = VM.deserialize(withLocals).main
if debugBuild then
	assert(debugProto.locals[1][1] == "finish" and #debugProto.upvalueNames == 0)
else
	assert(debugProto.locals == nil and debugProto.upvalueNames == nil)
end
local badLocal = tail:sub(1, -3) .. string.char(1, 1, 1, 0, 5, 0, 0, 0)
local validLocal, localError = pcall(VM.deserialize, badLocal)
assert(not validLocal and string.find(localError, "invalid debug local", 1, true))
local rawError, rawMessage = pcall(VM.load(tailModule, {finish = function() error(marker, 0) end}))
assert(not rawError and rawMessage == marker)

-- The decoder receives the instruction word, including operands, and skips AUX.
local encoded = string.gsub(tail, "\007\000\000\000", "\248\000\000\000", 1)
encoded = string.gsub(encoded, "\021\000\001\000", "\234\000\001\000", 1)
encoded = string.gsub(encoded, "\022\000\000\000", "\233\000\000\000", 1)
local settings = VM.newsettings()
settings.bytecodeVersion = 3
local decoded = {}
settings.decodeOp = function(word)
	decoded[#decoded + 1] = word
	return bit32.bxor(word, 255)
end
local environment = {finish = function() return "first" end}
local encodedBuffer = buffer.fromstring(encoded)
local module = VM.luau_deserialize(encodedBuffer, settings)
buffer.fill(encodedBuffer, 0, 0)
assert(not pcall(VM.load, table.clone(module), {}))
assert(not pcall(VM.load, module, {}, {bytecodeVersion = 4}))
assert(not pcall(VM.deserialize, encoded, {bytecodeVersion = 4}))
local firstBinding, closeBinding = VM.lua_load(module, environment, {bytecodeVersion = 3})
local secondBinding = VM.load(module, {finish = function() return "separate" end})
assert(firstBinding() == "first")
environment.finish = function() return "changed" end
assert(firstBinding() == "changed" and secondBinding() == "separate")
assert(table.concat(decoded, ",") == "248,65770,233")
closeBinding()
assert(select("#", firstBinding()) == 0 and secondBinding() == "separate")

local stopTail
local runTail, closeTail = VM.load(tailModule, {finish = function()
	stopTail()
	return "discarded"
end})
stopTail = closeTail
assert(select("#", runTail()) == 0)

local stopFromHook
local stoppedFromHook, closeFromHook = VM.load(tailModule, {
	finish = function() error("called after close") end,
}, {
	callHooks = {interruptHook = function(_, info)
		assert(info.name == "CALL" and info.pc == 3 and info.top == 0)
		stopFromHook()
	end},
})
stopFromHook = closeFromHook
assert(select("#", stoppedFromHook()) == 0)

local opcodes = {}
local traceHook = if debugBuild then "stepHook" else "interruptHook"
local tracedTail = VM.load(tailModule, {finish = function() return nil, 5, nil end}, {
	callHooks = {[traceHook] = function(_, info)
		opcodes[#opcodes + 1] = info.name
	end},
})
local result = table.pack(tracedTail())
assert(result.n == 3 and result[2] == 5)
assert(table.concat(opcodes, ",") == (if debugBuild then "GETGLOBAL,CALL,RETURN" else "CALL,RETURN"))

local forwarding = string.char(3, 1, 6) .. "finish"
	.. string.char(1, 2, 0, 0, 1, 6)
	.. string.pack("<I4I4I4I4I4I4", 65, 7, 0, 63 + 256, 21, 22)
	.. string.char(1, 3, 1, 0, 0, 0, 0, 0, 0)
local forward, stopForwarding = VM.load(VM.deserialize(forwarding), {finish = function(...)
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

-- Version 3 for function(callee, value, ...) return callee(-value, ...) end.
local forwardInstructions = string.pack("<I4I4I4I4I4I4", 65 + 2 * 256, 6 + 2 * 256, 51 + 3 * 256 + 65536,
	63 + 4 * 256, 21 + 2 * 256, 22 + 2 * 256)
local forwardPlan = VM.deserialize(string.char(3, 0, 1, 5, 2, 0, 1, 6)
	.. forwardInstructions .. string.rep("\0", 7))
local stopPlan
local apply, closePlan = VM.load(forwardPlan, {})
stopPlan = closePlan
local closedDuringTransform = setmetatable({}, {
	__unm = function()
		stopPlan()
		return 4
	end,
})
assert(select("#", apply(function() error("closed before call") end, closedDuringTransform)) == 0)

local trace = {}
local tracedForward = VM.load(forwardPlan, {}, {
	callHooks = {[traceHook] = function(_, info) trace[#trace + 1] = info.name end},
})
local forwarded = table.pack(tracedForward(function(...) return ... end, 4, nil, "value", nil))
assert(forwarded.n == 4 and forwarded[1] == -4 and forwarded[3] == "value")
assert(table.concat(trace, ",") == (if debugBuild then "PREPVARARGS,MOVE,MINUS,GETVARARGS,CALL,RETURN" else "CALL,RETURN"))

local coveredBytecode = string.char(3, 0, 1, 5, 2, 0, 1, 7)
	.. forwardInstructions:sub(1, 4) .. string.pack("<I4", 69) .. forwardInstructions:sub(5)
	.. string.char(0, 0, 0, 0, 1, 3) .. string.rep("\0", 7) .. string.pack("<i4", 7) .. "\0\0"
local covered = VM.load(VM.deserialize(coveredBytecode), {})
assert(covered(function(x) return x end, 5) == -5)
VM.getcoverage(covered, nil, function(_, _, _, counts) assert(counts[7] == 1) end)
print("Coverage, hooks, close, and tail-result checks passed")

-- Check the loop control and scratch registers after a rotation, including aliased scratch.
local function rotationFixture(scratch)
	local instructions = string.pack("<I4I4I4I4I4I4I4I4",
		56 + 6 * 65536,
		33 + scratch * 256 + 4 * 65536 + 2 * 2^24,
		34 + 4 * 256 + 5 * 65536 + 2 * 2^24,
		33 + 5 * 256 + 6 * 65536 + 2 * 2^24,
		34 + 6 * 256 + 3 * 65536 + 2 * 2^24,
		6 + 3 * 256 + scratch * 65536,
		57 + (65536 - 6) * 65536,
		22 + 2 * 256 + 7 * 65536)
	return string.char(3, 0, 1, 8, 7, 0, 0, 8) .. instructions .. string.rep("\0", 7)
end
local rotation = VM.deserialize(rotationFixture(7))
local rotate = VM.load(rotation, {})
local index, a, b, c, d, scratch = rotate(3, 1, 1, 10, 20, 30, 40)
assert(index == 4 and a == 42 and b == 8 and c == 22 and d == 28 and scratch == 42)
index, a, b, c, d, scratch = rotate(0, 1, 1, 10, 20, 30, 40)
assert(index == 1 and a == 10 and b == 20 and c == 30 and d == 40 and scratch == nil)
local aliasedRotate = VM.load(VM.deserialize(rotationFixture(6)), {})
index, a, b, c, d, scratch = aliasedRotate(1, 1, 1, 10, 20, 30, 40)
assert(index == 2 and a == 9 and b == 29 and c == 22 and d == 9 and scratch == nil)

local loopSteps = 0
local tracedRotate = VM.load(rotation, {}, {
	callHooks = {[traceHook] = function(_, info)
		if info.name == "FORNLOOP" then loopSteps += 1 end
	end},
})
assert(tracedRotate(3, 1, 1, 10, 20, 30, 40) == 4 and loopSteps == 3)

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

local importedModule = VM.deserialize(importFixture(1))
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
local read = VM.load(importedModule, lookupEnv)
local readerThread = coroutine.create(read)
local ready, phase = coroutine.resume(readerThread, 8, 13)
assert(ready and phase == "calling")
local done, value = coroutine.resume(readerThread)
assert(done and value == 21 and table.concat(lookups, ",") == "lib,read")
namespace.read = function(x, y) return x * y end
assert(read(8, 13) == 104 and table.concat(lookups, ",") == "lib,read,lib")

local staticEnv = {lib = {read = function() return "fixed" end}}
local staticOptions = {useImportConstants = true, staticEnvironment = staticEnv, bytecodeVersion = 3}
local fixed = VM.load(importedModule, lookupEnv, staticOptions)
assert(fixed(0, 0) == "fixed")
staticEnv.lib.read = function() return "replacement" end
assert(fixed(0, 0) == "fixed" and VM.load(importedModule, {}, staticOptions)(0, 0) == "replacement")
local withExtensions = VM.load(importedModule, {}, {extensions = {lib = staticEnv.lib}})
assert(withExtensions(0, 0) == "replacement" and table.concat(lookups, ",") == "lib,read,lib")

local keepArgs = VM.load(VM.deserialize(importFixture(3)), lookupEnv)
local product, left, right = keepArgs(4, 5)
assert(product == 20 and left == 4 and right == 5)

local called = false
local stopImport
local closeAfterLookup, closeImport = VM.load(importedModule, setmetatable({}, {
	__index = function()
		stopImport()
		return {read = function() called = true end}
	end,
}))
stopImport = closeImport
assert(select("#", closeAfterLookup(4, 5)) == 0 and not called)

local importError = VM.load(importedModule, {lib = setmetatable({}, {
	__index = function() error(marker, 0) end,
})})
local importedOk, importedError = pcall(importError, 4, 5)
assert(not importedOk and importedError == marker)
print("Import fusion, mutable lookups, yields, and alias checks passed")

local seed = 0x1751ac83
local function randomValue(modulus)
	seed = (seed * 1664525 + 1013904223) % 4294967296
	return math.floor(seed / 65536) % modulus
end

-- A jump can enter the middle of the update, and the read can replace its own table operand.
local aliasedUpdate = string.char(3, 0, 1, 6, 6, 0, 0, 5)
	.. string.pack("<I4I4I4I4I4", 25 + 5 * 256 + 65536, 13 + 2 * 2^24,
		33 + 4 * 256 + 2^24, 14 + 4 * 256 + 2 * 2^24, 22 + 4 * 256 + 2 * 65536)
	.. string.rep("\0", 7)
local update = VM.load(VM.deserialize(aliasedUpdate))
for _ = 1, 90 do
	local key, amount, skip = randomValue(11) + 1, randomValue(101) - 50, randomValue(2) == 1
	local outer = setmetatable({}, {__add = function(_, x) return x + 7 end})
	local inner = setmetatable({}, {__add = function(_, x) return x * 2 end})
	outer[key] = inner
	local expected = if skip then amount + 7 else amount * 2
	assert(update(outer, amount, key, nil, nil, skip) == expected)
	assert(if skip then outer[key] == expected and inner[key] == nil else outer[key] == inner and inner[key] == expected)
end

local function closeDuringUpdate(useIndex)
	local writes, close = 0, nil
	local value = setmetatable({}, {__add = function()
		close()
		return 17
	end, __newindex = function() writes += 1 end})
	local outer = setmetatable({}, {__index = function()
		if useIndex then close() end
		return value
	end})
	local run
	run, close = VM.load(VM.deserialize(aliasedUpdate))
	assert(select("#", run(outer, 9, 1)) == 0 and writes == 0)
end
closeDuringUpdate(true)
closeDuringUpdate(false)

local unaryImport = string.char(3, 2, 3) .. "lib" .. string.char(4) .. "read"
	.. string.char(1, 3, 1, 0, 0, 5)
	.. string.pack("<I4I4I4I4I4", 12 + 256 + 2 * 65536, 0x80000400, 6 + 2 * 256,
		21 + 256 + 2 * 65536 + 2 * 2^24, 22 + 256 + 2 * 65536)
	.. string.char(3, 3, 1, 3, 2, 4) .. string.pack("<I4", 0x80000400)
	.. string.rep("\0", 6)
local unaryModule = VM.deserialize(unaryImport)
local unaryEnv = {lib = {}}
local invoke = VM.load(unaryModule, unaryEnv)
for _ = 1, 90 do
	local value, offset = randomValue(1023), randomValue(63)
	unaryEnv.lib = {read = function(x) return x + offset end}
	assert(invoke(value) == value + offset)
end
local unaryCalls, closeUnary = 0, nil
local stopUnary
stopUnary, closeUnary = VM.load(unaryModule, setmetatable({}, {__index = function()
	closeUnary()
	return {read = function() unaryCalls += 1 end}
end}))
assert(select("#", stopUnary(7)) == 0 and unaryCalls == 0)
print("Randomized fused updates, alternate entries, and mutable imports passed")
