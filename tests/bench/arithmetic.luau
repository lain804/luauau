local scale = ...
local sum, value = 0, 0.5
for i = 1, 180_000 * scale do
	value = (value + i) * 0.5
	sum += value - i
end
return sum, value
