local function sum(first, limit, step, initial)
	local result = initial
	for i = first, limit, step do
		result += i
	end
	return result
end

local function weighted(first, limit, step)
	local squared, scaled, affine = 0, 0, 0
	for i = first, limit, step do
		squared += i * i
	end
	for i = first, limit, step do
		scaled += i * 3
	end
	for i = first, limit, step do
		affine += i * 3 - 7
	end
	return squared, scaled, affine
end

assert(sum(1, 3, 1, 0) == 6)
assert(sum(1, 0, 1, 42) == 42)
assert(sum(1, 2, 0, 42) == 42)
assert(sum(1, 1, math.huge, 0) == 1)
assert(sum(1, 0 / 0, 1, 42) == 42)
assert(sum(1, 0, -0.25, 0) == 2.5)

local squared, scaled, affine = weighted(3, 1, -1)
assert(squared == 14 and scaled == 18 and affine == -3)

local result, value = 0, 0.5
for i = 1, 3 do
	value = (value + i) * 0.5
	result += value - i
end
assert(result == -1.6875 and value == 2.1875)

local additions = 0
local argument = setmetatable({}, {
	__add = function(_, index)
		additions += 1
		assert(index == 1)
		return index * 2
	end,
})
assert(sum(1, 3, 1, argument) == 7 and additions == 1)

local marker = {}
local failing = setmetatable({}, {
	__add = function()
		error(marker, 0)
	end,
})
local successful, message = pcall(sum, 1, 3, 1, failing)
assert(not successful and message == marker)

local function sumArray(values, first, limit, step)
	local total = 0
	for i = first, limit, step do
		total += values[i]
	end
	return total
end

assert(sumArray({1, 2, 3, 4}, 4, 1, -1) == 10)

local values = {1, 2, false, 4}
values[3] = setmetatable({}, {
	__add = function(previous)
		assert(previous == 3)
		values[4] = 10
		return 4
	end,
})
assert(sumArray(values, 1, 4, 1) == 14)

local indexed = setmetatable({1, 2}, {
	__metatable = false,
	__index = function(_, key)
		assert(key == 3)
		return 4
	end,
})
assert(sumArray(indexed, 1, 3, 1) == 7)

local mixed = {1e16, 1, -1e16, 7, 4, 5, false, 9}
mixed[7] = setmetatable({}, {
	__add = function(previous)
		assert(previous == 16)
		mixed[8] = 3
		return previous + 2
	end,
})
assert(sumArray(mixed, 1, #mixed, 1) == 21)

return squared, scaled, affine, result, value, values[4]
