local scale = ...
local function reduce(first, limit, step, sum)
	for i = first, limit, step do
		sum += i * 0.75 + 0.125
	end
	return sum
end
local total = 0
for i = 1, 45_000 * scale do
	local first = i % 5 - 2
	total += reduce(first, first + i % 12, 1, 0)
end
return total
