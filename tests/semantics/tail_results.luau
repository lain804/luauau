local function call(callback, ...)
	return callback(...)
end

local function yieldResults(value)
	local a, b = coroutine.yield(value)
	return a, nil, b, nil
end

local thread = coroutine.create(function()
	return call(yieldResults, 17)
end)
local ok, yielded = coroutine.resume(thread)
assert(ok and yielded == 17)
local results = table.pack(coroutine.resume(thread, false, 42))
assert(results.n == 5 and results[1] and results[2] == false and results[3] == nil and results[4] == 42)

local marker = {}
local succeeded, err = pcall(call, function() error(marker, 0) end)
assert(not succeeded and err == marker)
assert(select("#", call(function() end)) == 0)

local function capture(callback)
	local value = 2
	local function bump()
		value += 1
		return value
	end
	return callback(bump)
end

local read = capture(function(bump)
	assert(bump() == 3)
	return bump
end)
assert(read() == 4)
return results[2], results[3], results[4], read()
