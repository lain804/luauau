local function affine(first, limit, step)
	local sum = 0
	for i = first, limit, step do
		sum += i * 1.25 - 0.5
	end
	return sum
end

local function addRange(sum, first, limit, step)
	for i = first, limit, step do
		sum += i
	end
	return sum
end

local events = {}
local value = setmetatable({}, {
	__add = function(_, i)
		events[#events + 1] = i
		return i * 2
	end,
})
assert(addRange(value, 3, 5, 1) == 15 and #events == 1 and events[1] == 3)
return affine(0.1, 13.2, 0.3), affine(19.5, -5, -0.375), affine(26, 31, -1), affine(1, 3, 0),
	addRange(-0, -0.5, -0.5, 1), addRange(0, "3", "9", "3"), addRange(0, 3, 1, 0/0)
