local function reduce(first, limit, step, initial)
	local integers, scaled, affine = initial, initial, initial
	for i = first, limit, step do
		integers += i
	end
	for i = first, limit, step do
		scaled += i * -1.25
	end
	for i = first, limit, step do
		affine += i * 1.5 - 2.75
	end
	return integers, scaled, affine
end

local function reference(first, limit, step, initial)
	local integers, scaled, affine = initial, initial, initial
	local i = first
	while (step > 0 and i <= limit) or (step <= 0 and i >= limit) do
		integers += i
		scaled += i * -1.25
		affine += i * 1.5 - 2.75
		i += step
	end
	return integers, scaled, affine
end

local function same(a, b)
	if a == 0 and b == 0 then
		return 1 / a == 1 / b
	end
	return a == b or (a ~= a and b ~= b)
end

local function check(first, limit, step, initial)
	local a, b, c = reduce(first, limit, step, initial)
	local x, y, z = reference(first, limit, step, initial)
	assert(same(a, x) and same(b, y) and same(c, z))
end

local state = 79
local function random()
	state = (state * 109 + 89) % 65521
	return state
end

for _ = 1, 400 do
	local first = random() % 2000 - 1000
	local limit = random() % 2000 - 1000
	local step = random() % 51 - 25
	local initial = (random() % 501 - 250) / 4
	check(first, limit, if step == 0 then 1 else step, initial)
end

check(1, 193, 2, 2^53)
check(60000000, 60002400, 1, 2^52 - 1)
check(-100, 100, 1, -0.0)
check(-0.0, 123, 1, 0)
check(100, -100, -1, 0)
check(100, 400, 0.125, 0.3)
check(100, 201, 1, math.huge)
check(-123, 81, 2, 0 / 0)
check(1, 10000, 11, 7)

local initial = setmetatable({}, {
	__add = function(_, term)
		assert(term == 1)
		return 10
	end,
})
local reduced = reduce(1, 200, 1, 0)
local function identity(first, limit, seed)
	for i = first, limit do
		seed += i
	end
	return seed
end
assert(identity(1, 200, initial) == reduced + 9)

local function lanes(first, limit, step, a, b, c)
	for i = first, limit, step do
		a += i
		b -= i
		c += i
	end
	return a, b, c
end

local starts = {-0.0, 0.125, 3 / 7, 2^53, math.huge, 0 / 0}
for _ = 1, 180 do
	local step = (random() % 5 + 1) * (if random() % 2 == 0 then -1 else 1)
	local first = random() % 110 - 55
	local limit = first + (random() % 90 - 3) * step
	if random() % 3 == 0 then step /= 4 end
	local a, b, c = starts[random() % #starts + 1], starts[random() % #starts + 1], starts[random() % #starts + 1]
	local x, y, z = lanes(first, limit, step, a, b, c)
	local i = first
	while (step > 0 and i <= limit) or (step < 0 and i >= limit) do
		a, b, c = a + i, b - i, c + i
		i += step
	end
	assert(same(a, x) and same(b, y) and same(c, z))
end

local order = {}
local function observed(tag)
	local function observe(self, i)
		order[#order + 1] = tag .. i
		return self
	end
	return setmetatable({}, {__add = observe, __sub = observe})
end
lanes(1, 2, 1, observed("a"), observed("b"), observed("c"))
assert(table.concat(order, ",") == "a1,b1,c1,a2,b2,c2")

local function dependent(limit, a, b)
	for i = 1, limit do
		a += i
		b = a - i
		a -= i
	end
	return a, b
end
local left, right = dependent(97, 0.125, -17)
assert(left == 0.125 and right == 0.125)

return reduce(37, -1127, -7, -6.75)
