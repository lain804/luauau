local scale = ...
local function collect(state, key, increment, ...)
	state[key] = (state[key] or 0) + increment
	return state[key], ...
end

local function makeListener(key, multiplier)
	return function(state, value, ...)
		return collect(state, key, value * multiplier, ...)
	end
end

local listeners = {makeListener("add", 1), makeListener("double", 2), makeListener("remove", -1)}
local state = {}
local function dispatch(listener, ...)
	return listener(state, ...)
end

local checksum = 0
for event = 1, 13_500 * scale do
	local listener = listeners[event % 3 + 1]
	local total, missing, sequence = dispatch(listener, event % 11, nil, event)
	if missing == nil and sequence % 2 == 0 then
		checksum += total + sequence
	end
end
return checksum, state.add, state.double, state.remove
