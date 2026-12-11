local modulePath, buildMode = ...
local VM = require(modulePath or "../Luauau")
local debugBuild = buildMode ~= "release"

local function fixture(version, stack, params, words, strings, constants)
	local header = if version == 3 then "\003" else string.char(version, 3)
	strings = strings or {}
	header ..= string.char(#strings)
	for _, value in strings do
		header ..= string.char(#value) .. value
	end
	if version >= 4 then header ..= "\000" end -- userdata type mappings
	local proto = string.char(stack, params, 0, 0)
	if version >= 4 then proto ..= "\000\000" end -- flags and type metadata
	proto ..= string.char(#words)
	for _, word in words do
		proto ..= string.pack("<I4", word)
	end
	proto ..= (constants or "\000") .. string.rep("\000", if version >= 11 then 6 else 5)
	if version >= 12 then proto = string.char(#proto) .. proto end
	return header .. "\001" .. proto .. "\000"
end

local function check(bytes, expectedTrace, expectedResult, ...)
	local module = VM.deserialize(bytes, {bytecodeVersion = string.byte(bytes)})
	assert(VM.load(module)(...) == expectedResult)
	if not debugBuild then return end
	local steps = {}
	local run = VM.load(module, nil, {
		callHooks = {stepHook = function(_, info)
			steps[#steps + 1] = info.name
		end},
	})
	assert(run(...) == expectedResult)
	assert(table.concat(steps, ",") == expectedTrace, table.concat(steps, ","))
end

-- Jump over the first return, load a constant through AUX, then jump backward to the return.
check(fixture(3, 1, 0, {
	67 + 256, 22 + 2 * 65536, 0, 69, 66, 0, 67 + (2^24 - 6) * 256,
}, nil, "\001\002" .. string.pack("<d", 41)), "JUMPX,NOP,COVERAGE,LOADKX,JUMPX,RETURN", 41)

-- Serialized prototype guards use the conservative mismatch path.
check(fixture(11, 1, 1, {
	88 + 2 * 65536, 55, 22 + 2 * 65536, 4 + 42 * 65536, 22 + 2 * 65536,
}), "CMPPROTO,LOADN,RETURN", 42, function() end)

-- Direct userdata opcodes use the low 16 AUX bits as the string constant index.
local userdataAccess = fixture(9, 4, 2, {
	84 + 256, 0xCAFE0000,
	83 + 3 * 256, 0xABCD0000,
	85 + 256, 0xBEEF0001,
	21 + 256 + 3 * 65536 + 2 * 2^24,
	22 + 256 + 2 * 65536,
}, {"value", "double"}, "\002\003\001\003\002")
local receiver = newproxy(true)
local mt = getmetatable(receiver)
local value
local access = {}
mt.__newindex = function(self, key, assigned)
	assert(self == receiver and key == "value")
	access[#access + 1] = "set"
	value = assigned
end
mt.__index = function(self, key)
	assert(self == receiver)
	access[#access + 1] = key
	if key == "value" then return value end
	assert(key == "double")
	return function(object, input)
		assert(object == receiver and input == value)
		return input * 2
	end
end
check(userdataAccess, "SETUDATAKS,GETUDATAKS,NAMECALLUDATA,CALL,RETURN", 42, receiver, 21)
assert(table.concat(access, ",") == (if debugBuild then "set,value,double,set,value,double" else "set,value,double"))

local nativeNamecall = VM.load(VM.deserialize(userdataAccess), {}, {
	useNativeNamecall = true,
	namecallHandler = function(method, self, input)
		assert(method == "double" and self == receiver and input == value)
		return true, 3 * input
	end,
})
table.clear(access)
assert(nativeNamecall(receiver, 14) == 42)
assert(table.concat(access, ",") == "set,value")

for _, version in {5, 13} do
	local constant = if version == 5 then "\001\007" .. string.pack("<ffff", 2, -3, 0.5, 4.25)
		else "\001\011" .. string.pack("<dddd", 2, -3, 0.5, 4.25)
	local bytes = fixture(version, 1, 0, {5, 22 + 2 * 65536}, nil, constant)
	check(bytes, "LOADK,RETURN", vector.create(2, -3, 0.5, 4.25))
	local module = VM.deserialize(bytes, {vectorSize = 3, vectorCtor = function(...)
		assert(select("#", ...) == 3)
		local x, y, z = ...
		return x + y + z
	end})
	local run = VM.load(module)
	assert(run() == -0.5)
end

for _, opcode in {1, 62, 86} do
	local ok, message = pcall(VM.deserialize, fixture(10, 1, 0, {opcode, 22 + 65536}))
	assert(not ok and string.find(message, "unsupported opcode " .. opcode, 1, true))
end

-- Exercise both directions of overlap and branches into either interior MOVE.
local inputs = {11, false, {}, nil, 37, "six", nil, {}}
for source = 0, 5 do
	for dest = 0, 5 do
		for skip = 0, 2 do
			local words = {23 + skip * 65536}
			local expected = table.clone(inputs)
			for i = 0, 2 do
				table.insert(words, 6 + (dest + i) * 256 + (source + i) * 65536)
				if i >= skip then expected[dest + i + 1] = expected[source + i + 1] end
			end
			table.insert(words, 22 + 9 * 65536)
			local run = VM.load(VM.deserialize(fixture(3, 8, 8, words)))
			local results = table.pack(run(table.unpack(inputs, 1, 8)))
			assert(results.n == 8)
			for i = 1, 8 do assert(rawequal(results[i], expected[i])) end
		end
	end
end

print("Opcode fixtures passed for MOVE spans, NOP, LOADKX, JUMPX, COVERAGE, CMPPROTO and the three userdata variants")
