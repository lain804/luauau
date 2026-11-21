local scale = ...
local function totals(first, limit, step, seed)
	local sum, weighted = seed, seed
	for i = first, limit, step do
		sum += i
	end
	for i = first, limit, step do
		weighted += i * -1.75 + 1.125
	end
	return sum, weighted
end

local left, right = 0, 0
for iteration = 1, 72 * scale do
	local sum, weighted
	if iteration % 2 == 0 then
		sum, weighted = totals(-iteration, 13_000 + iteration, 3, iteration * 0.125)
	else
		sum, weighted = totals(9000 + iteration, -iteration, -2, -iteration * 0.25)
	end
	left += sum
	right += weighted
end
return left, right
