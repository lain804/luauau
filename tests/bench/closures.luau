local scale = ...
local function counter(value)
	local changes = 0
	return function(delta)
		changes += 1
		value += delta
		return value + changes
	end
end
local total = 0
for i = 1, 14_000 * scale do
	local add = counter(i)
	total += add(1) + add(2) + add(-1)
end
return total
