local scale = ...
local function listener(factor)
	local calls, last = 0, 0
	return function(value, mode, ...)
		calls += 1
		local offset, revision = ...
		last = value * factor + offset
		if mode then
			return last, nil, calls + revision
		end
		return -last, false, calls
	end
end

local function forward(depth, handler, ...)
	if depth > 0 then
		return forward(depth - 1, handler, ...)
	end
	return handler(...)
end

local listeners = {listener(2), listener(-3), listener(5)}
local sum = 0
for i = 1, 9_000 * scale do
	local value, withheld, revision = forward(i % 4, listeners[i % 3 + 1], i, i % 2 == 0, i % 19, i % 7)
	sum += value - revision
	if withheld == false then sum += 1 end
end
return sum
