local function metric(a, b, c)
	local sum = a + b
	return (sum * c) - b, sum / 2
end
local function spread(a, b, c)
	return (a - b) * c, a + c
end
local operations = {metric, spread}
assert(operations[1](5, 2, 7) == 47)
assert(select(2, operations[1](5, 2, 7)) == 3.5)
assert(operations[2](5, 2, 7) == 21 and select(2, operations[2](5, 2, 7)) == 12)

local function multiply(a, b)
	return a * b
end
local args = {multiply}
assert(1 / args[1](-0, 1) == -math.huge)
local nan = args[1](math.huge, 0)
assert(nan ~= nan)
local marker = {}
local override = setmetatable({}, {
	__add = function()
		error(marker, 0)
	end,
})
local ok, reason = pcall(operations[1], override, 2, 7)
assert(not ok and reason == marker)

local reads = 0
local function lookup(a, b)
	return a[b]
end
local accessors = {lookup}
local object = setmetatable({}, {
	__index = function(_, key)
		reads += 1
		assert(key == 7)
		return 9
	end,
})
assert(accessors[1](object, 7) == 9 and reads == 1)

local nextCall
local function recur(depth, x)
	if depth == -2 then return x end
	return depth + nextCall(depth - 2, x * 3)
end
nextCall = recur
assert(nextCall(8, 4) == 992)
assert(nextCall(4, math.huge) == math.huge)
local reference = -2
for _ = 1, 70 do reference *= 3 end
for depth = 0, 138, 2 do reference = depth + reference end
assert(recur(138, -2) == reference)
nextCall = function(depth, x)
	return depth * x
end
assert(recur(4, 7) == 46)

local upward
local function ascend(depth, x)
	if depth == 5 then return x end
	return depth + upward(depth + 1, x * -2)
end
upward = ascend
assert(upward(3, 7) == 35)
assert(1 / upward(5, -0) == -math.huge)
return reads, recur(4, 7), upward(3, 7)
