local scale = ...
local values = table.create(48)
for i = 1, 48 do
	values[i] = (i * 31) % 79
end

local function read(self)
	return next, values, nil
end

local public = setmetatable({}, {__iter = read})
local private = setmetatable({}, {__iter = read, __metatable = false})
local total = 0
for pass = 1, 40 * scale do
	local iterable = if pass % 2 == 0 then public else private
	for key, value in iterable do
		if key % 7 == 0 then continue end
		total += key + value
	end
end
return total
