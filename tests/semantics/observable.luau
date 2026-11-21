local log = {}
local meta = {}
function meta.__index(self, key)
	log[#log + 1] = "get:" .. key
	if key == "method" then
		return function(object, value)
			assert(object == self)
			return value / 2, nil, false
		end
	end
	return nil
end
function meta.__newindex(self, key, value)
	log[#log + 1] = "set:" .. key
	rawset(self, key, value)
end
function meta.__eq(a, b)
	log[#log + 1] = "eq"
	return a.id == b.id
end
function meta.__concat(a, b)
	local left = if type(a) == "table" then a.id else a
	local right = if type(b) == "table" then b.id else b
	log[#log + 1] = left .. ":" .. right
	return left .. right
end
local a = setmetatable({}, meta)
local b = setmetatable({}, meta)
a.id, b.id = "a", "b"
assert(a ~= b)
local val, empty, flag = a:method(14)
assert(val == 7 and empty == nil and flag == false)
local joined = "z" .. a .. b .. "y"
assert(joined == "zaby")

local ok, result = xpcall(function()
	error({ value = 42 }, 0)
end, function(marker)
	return marker.value + 1
end)
assert(not ok and result == 43)
return val, empty, flag, joined, table.concat(log, ",")
