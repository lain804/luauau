local state = 0x18f53a91
local function nextValue(modulus)
	state = (state * 1664525 + 1013904223) % 4294967296
	return state % modulus
end

local function fixedCall(fn, left, right)
	local a, _, c = fn(left, right)
	return c, a
end

local total = 0
local bytes = buffer.create(53)
for round = 1, 120 do
	local at = nextValue(52)
	local left, right = nextValue(32768), nextValue(32768)
	buffer.writei16(bytes, at, left - right)
	local fetch = function(source, offset)
		return buffer.readi16(source, offset), nil, right
	end
	local captured, value = fixedCall(fetch, bytes, at)
	assert(value == left - right and captured == right)
	total += value * (round % 9)

	local ok, message = pcall(function()
		return buffer.readu32(bytes, 50 + nextValue(3))
	end)
	assert(not ok and type(message) == "string")
end

local seen = {}
local function make(value)
	return setmetatable({value = value}, {
		__add = function(a, change)
			seen[#seen + 1] = a.value
			return make(a.value + change)
		end,
	})
end
local value = make(0)
for _ = 1, 30 do
	local old, change = value.value, nextValue(31) - 15
	value = value + change
	assert(value.value == old + change and seen[#seen] == old)
end

local negativeZero = -1 / math.huge
local nan = math.huge - math.huge
local function tuple(a, b) return a, nil, b end
local result = table.pack(tuple(negativeZero, nan))
assert(result.n == 3 and 1 / result[1] == -math.huge and result[3] ~= result[3])
return total, value.value, #seen, result[1], result[3]
