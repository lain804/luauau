local pack = table.pack
local function check(expected, ...)
	local actual = pack(...)
	assert(actual.n == expected.n)
	for i = 1, actual.n do assert(rawequal(actual[i], expected[i])) end
end

local old = {}
local function original(value, ...)
	if value == 5 then coroutine.yield(old, value, ...) end
	return old, value, ...
end
local callback
local function route(key, value, other, ...)
	if key < 0 then
		return callback(-value, ...)
	end
	return other(value, ...)
end

local replacement = {}
local function replace(...)
	return replacement, ...
end
local calls = 0
local value = setmetatable({}, {
	__unm = function()
		calls += 1
		callback = replace
		return 5
	end,
})
callback = original
local thread = coroutine.create(route)
check(pack(true, old, 5, nil, 9, nil), coroutine.resume(thread, -1, value, replace, nil, 9, nil))
check(pack(true, old, 5, nil, 9, nil), coroutine.resume(thread))
assert(calls == 1 and callback == replace)
check(pack(replacement, -2, nil), route(-1, 2, original, nil))
check(pack(old, nil, nil, 13, nil), route(0 / 0, nil, original, nil, 13, nil))

local callable = setmetatable({}, {
	__call = function(self, ...)
		return self, ...
	end,
})
check(pack(callable, false, nil), route(math.huge, false, callable, nil))
local marker = {}
local broken = setmetatable({}, {__unm = function() error(marker, 0) end})
check(pack(false, marker), pcall(route, -1, broken, original))

local function unsupported(useFirst, first, second, ...)
	if useFirst then return first(...) end
	return second(1, ...)
end
check(pack(old, nil, 2, nil), unsupported(true, original, replace, nil, 2, nil))
check(pack(replacement, 1, nil), unsupported(false, original, replace, nil))
