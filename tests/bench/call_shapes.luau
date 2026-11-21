local scale = ...
local function metric(a, b, c)
	local sum = a + b
	return (sum * c) - b, sum / 2
end
local function spread(a, b, c)
	return (a - b) * c, a + c
end
local function ratio(a, b, c)
	return a / b + c, a * b
end
local operations = {metric, spread, ratio}
local function price(entry)
	return entry.price
end
local function position(entry)
	return entry.position
end
local extractors = {price, position}
local event = {price = 23, position = 17}
local total, subtotal = 0, 0
for i = 1, 22000 * scale do
	local field = extractors[i % #extractors + 1](event)
	local units, cost = operations[i % #operations + 1](i % 989, field, 3)
	total += units
	subtotal += cost
end
return total, subtotal
