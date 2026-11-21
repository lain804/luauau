local function protected(values, origin)
	return setmetatable({}, {
		__metatable = {"hidden"},
		__iter = function()
			assert(coroutine.running() == origin)
			return function(_, previous)
				assert(coroutine.running() == origin)
				local key = previous + 1
				local value = values[key]
				if value ~= nil then return key, value, nil, false end
			end, nil, 0
		end,
	})
end

local function collect()
	local origin = coroutine.running()
	local source = protected({3, 5, 7, 11}, origin)
	local captures = {}
	local total = 0
	for key, value, missing, flag in source do
		assert(missing == nil and flag == false)
		if key == 2 then continue end
		captures[#captures + 1] = function() return value end
		for _, inner in protected({1, 2, 999}, origin) do
			if inner == 999 then break end
			total += value * inner
		end
		if key == 3 then break end
	end
	return total, captures[1](), captures[2]()
end

local function yielding()
	local origin = coroutine.running()
	local callable = setmetatable({}, {
		__metatable = false,
		__call = function(_, _, index)
			assert(coroutine.running() == origin)
			return index + 1, coroutine.yield(index + 11)
		end,
	})
	for index, value in callable, nil, 0 do
		if index == 2 then return 45, nil, value end
	end
end

local total, first, second = collect()
assert(total == 30 and first == 3 and second == 7)
local thread = coroutine.create(yielding)
local ok, value = coroutine.resume(thread)
assert(ok and value == 11)
ok, value = coroutine.resume(thread, 100)
assert(ok and value == 12)
local resumed, answer, absent, final = coroutine.resume(thread, 200)
assert(resumed and answer == 45 and absent == nil and final == 200)
return total, first, second, answer, final
