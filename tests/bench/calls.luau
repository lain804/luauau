local scale = ...
local function sum(x, y, z)
	return x + y - z, y * z
end
local function walk(depth, x)
	if depth == 0 then
		return x
	end
	return depth + walk(depth - 1, x * 2)
end
local total = 0
local call = select(1, ..., sum)
call = if type(call) == "function" then call else sum
for i = 1, 12_000 * scale do
	local a, b = call(i, total % 13, 3)
	total = total + a + b + walk(5, i)
end
return total
