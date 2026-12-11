local seed = 0x791d20cb
local function nextValue(modulus)
	seed = (1664525 * seed + 1013904223) % 4294967296
	return math.floor(seed / 65536) % modulus
end

local function leaf(callback, ...)
	local x, y, z = ...
	local a, b = callback(x, y, z)
	return a, nil, b, x, y, z
end

local function pause(x, y, z)
	coroutine.yield(x, y, z)
	return z, x
end

local function direct(x, y, z)
	return z, x
end

local function reenter(x, y, z)
	local a, _, b = leaf(direct, z, y, x)
	return a, b
end

local function capturing(base, ...)
	local value = ...
	local function read()
		return value
	end
	value += base
	return read
end

local function openResults(callback, ...)
	local width = ...
	local values = {callback(width)}
	return #values, values[width]
end

local function many(width)
	local values = table.create(width, width)
	return table.unpack(values, 1, width)
end

local function branch(value, width)
	local sum = 0
	for _ = 1, width do
		if value % 3 == 0 then
			sum += 2
		else
			sum -= 1
		end
	end
	return sum
end

local modCount = 0
local function boxed(value)
	return setmetatable({value = value}, {__mod = function(self, divisor)
		modCount += 1
		return self.value % divisor
	end})
end

local total = 0
for _ = 1, 120 do
	local x, z = nextValue(101) - 50, nextValue(101) - 50
	local y = if nextValue(2) == 1 then false else nil
	local first, second = coroutine.create(leaf), coroutine.create(leaf)
	local ok, a, b, c = coroutine.resume(first, pause, x, y, z)
	assert(ok and a == x and b == y and c == z)
	assert(coroutine.resume(second, pause, z, nil, x))
	local finished = table.pack(coroutine.resume(second))
	assert(finished.n == 7 and finished[1] and finished[2] == x and finished[4] == z)
	finished = table.pack(coroutine.resume(first))
	assert(finished.n == 7 and finished[1] and finished[2] == z and finished[3] == nil
		and finished[4] == x and finished[5] == x and finished[6] == y and finished[7] == z)
	local reentered, hole, other = leaf(reenter, x, y, z)
	assert(reentered == x and hole == nil and other == z)

	local marker = {}
	local success, failure = pcall(leaf, function() error(marker, 0) end, x, y, z)
	assert(not success and failure == marker)
	assert(leaf(direct, nil, false, nil) == nil)
	local left, right = capturing(x, z), capturing(z, x + 1)
	assert(left() == x + z and right() == x + z + 1)
	local width = 32 + nextValue(233)
	local count, last = openResults(many, width)
	assert(count == width and last == width)
	local expected = if x % 3 == 0 then 4 else -2
	assert(branch(x, 2) == expected and branch(boxed(x), 2) == expected)
	total += expected + x - z
end
assert(modCount == 240)
return total, modCount
