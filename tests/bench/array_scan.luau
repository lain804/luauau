local scale = ...
local values = table.create(400_000 * scale, 3)
values[1024] = 4
local sum = 0
for i = 1, #values do
	sum += values[i]
end
return sum
