local scale = ...
local function raised(value, salt, ...)
	local n, adjustment = ...
	return value * salt + n, adjustment, nil
end

local function lowered(value, salt, ...)
	local n, adjustment = ...
	return value - salt * n, adjustment, nil
end

local function selectHandler(key, salt, handler, ...)
	if key < 7 then
		return raised(key, salt, ...)
	end
	return handler(key - 3, salt, ...)
end

local sum, missing = 0, 0
for i = 1, 31000 * scale do
	local value, adjustment, unused = selectHandler(i % 19, i % 11 + 1, lowered, i % 31, nil)
	sum += value + (adjustment or 0)
	if unused == nil then missing += 1 end
end
return sum, missing
