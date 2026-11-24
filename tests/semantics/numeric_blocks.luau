local function update(first, limit, step, turns, correction, debt, gain)
	for shift = first, limit, step do
		turns, correction, debt, gain = correction - shift, debt + shift, gain - shift, turns + shift
	end
	return turns, correction, debt, gain
end

for _, interval in {{1, 8, 0.5}, {6, -2, -1}, {3, 1, 1}, {-1, -1, 1}} do
	local first, limit, step = table.unpack(interval)
	local turns, correction, debt, gain = -1.125, 7.5, 13.125, -2.25
	for shift = first, limit, step do
		local old = turns
		turns = correction - shift
		correction = debt + shift
		debt = gain - shift
		gain = old + shift
	end
	local a, b, c, d = update(first, limit, step, -1.125, 7.5, 13.125, -2.25)
	assert(a == turns and b == correction and c == debt and d == gain)
end

local calls = 0
local initial = setmetatable({}, {
	__sub = function(_, shift)
		calls += 1
		return 14 - shift
	end,
})
local a, b, c, d = update(1, 5, 1, 7, initial, 5, 4)
local x, y, z, w = update(1, 5, 1, 7, 14, 5, 4)
assert(calls == 1 and a == x and b == y and c == z and d == w)
return a, b, c, d
