local scale = ...
local methods = {}
function methods:add(key, amount)
	local values = self.values
	values[key] += amount
	self.writes += 1
	return values[key]
end
local values = table.create(128, 1)
local object = { values = values, writes = 0, add = methods.add }
local sum = 0
for i = 1, 52_000 * scale do
	local key = i % 128 + 1
	sum += object:add(key, i % 3) + values[1]
end
return sum, object.writes
