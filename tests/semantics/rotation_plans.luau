local function rotate(first, limit, step, a)
	local b, c, d = -0.0, 3, -7
	local e, f, g, h = 1, 2, 3, 4
	for offset = first, limit, step do
		a, b, c, d = b - offset, c + offset, d - offset, a + offset
		e, f, g, h = f + d, g + d, h - d, e - d
	end
	return a, b, c, d, e, f, g, h
end

local count = 0
local input = setmetatable({}, {
	__add = function(_, offset)
		assert(offset == 3)
		count += 1
		return -4
	end,
})
local result = table.pack(rotate(3, -2, -0.5, input))
assert(result.n == 8 and count == 1)
local expected = table.pack(rotate(3, -2, -0.5, -7))
for i = 1, expected.n do assert(rawequal(result[i], expected[i])) end
assert(rawequal(rotate(3, 4, -1, input), input) and count == 1)

local alias = {}
local poisoned = setmetatable({}, {__add = function() error(alias, 0) end})
local completed, message = pcall(rotate, 0, 2, 1, poisoned)
assert(not completed and message == alias)

-- Includes ordinary rotations, overflow, and signed zero in the differential checksum.
return table.pack(rotate(6, -1, -0.75, 0 / 0)),
	table.pack(rotate(-0.0, 0, 0.5, -0.0)),
	table.pack(rotate(1.7e308, 1.7e308, 1e308, 1.7e308))
