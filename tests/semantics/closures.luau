local handlers = {}
local setEscaped
for i = 1, 5 do
	local value = i * 2
	handlers[i] = function(delta)
		value += delta
		return value
	end
	if i == 3 then
		setEscaped = function(nextValue)
			value = nextValue
		end
		continue
	end
	assert(handlers[i](0) == i * 2)
end
setEscaped(19)

local escaped
local marker = {}
local ok, failure = pcall(function()
	local value = 13
	escaped = function(delta)
		value += delta
		return value
	end
	value += 3
	error(marker, 0)
end)
assert(not ok and failure == marker)

local function factory()
	return function()
		return 36
	end
end
return handlers[1](10), handlers[3](-2), handlers[5](2), escaped(4), escaped(1), factory() == factory()
