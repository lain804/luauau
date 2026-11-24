local function identity(...)
	return ...
end

local function returnPrefix(prefix, ...)
	return prefix, ...
end

local function forward(callee, ...)
	return callee(...)
end

local function forwardOne(callee, first, ...)
	return callee(first, ...)
end

local function forwardTwo(callee, first, second, ...)
	return callee(first, second, ...)
end

local function forwardThree(callee, first, second, third, ...)
	return callee(first, second, third, ...)
end

local function forwardWide(callee, a, b, c, d, ...)
	return callee(a, b, c, d, ...)
end

local function check(expected, ...)
	assert(select("#", ...) == expected.n)
	for i = 1, expected.n do
		assert(rawequal(expected[i], (select(i, ...))))
	end
end

check(table.pack(), forward(identity))
check(table.pack(nil, 7, nil), forward(identity, nil, 7, nil))
check(table.pack(nil), forwardOne(identity, nil))
check(table.pack(1, nil, nil), forwardTwo(identity, 1, nil, nil))
check(table.pack(1, nil, 3, 4, 5, 6, nil), forwardThree(identity, 1, nil, 3, 4, 5, 6, nil))
check(table.pack(1, 2, 3, 4, nil), forwardWide(identity, 1, 2, 3, 4, nil))
check(table.pack(nil, false, nil), returnPrefix(nil, false, nil))
check(table.pack(nil), returnPrefix())

local marker = {}
local callable = setmetatable({}, {
	__call = function(self, ...)
		coroutine.yield(self, ...)
		return forward(identity, ..., marker, nil)
	end,
})
local thread = coroutine.create(forwardTwo)
check(table.pack(true, callable, 1, nil, false, nil), coroutine.resume(thread, callable, 1, nil, false, nil))
check(table.pack(true, 1, marker, nil), coroutine.resume(thread))

local ok, err = pcall(forwardOne, function()
	error(marker, 0)
end, false, nil)
assert(not ok and err == marker)

local protected = setmetatable({}, {
	__metatable = "protected",
	__iter = function()
		return next, {iterated = true}
	end,
})

local function throughIterator(iterator, ...)
	for key in iterator do
		return key, ...
	end
end

check(table.pack("iterated", 4, nil), throughIterator(protected, 4, nil))
