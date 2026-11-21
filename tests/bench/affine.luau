local scale = ...
local sum = 0
for i = 1, 440_000 * scale do
	sum += i * 1.25 - 0.5
end
return sum
