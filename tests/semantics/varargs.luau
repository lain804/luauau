local function values(...)
	return ...
end
local function trim(a, b, ...)
	return b, a, select("#", ...), ...
end
local function flatten(fn, ...)
	return { "begin", fn(...) }, fn(...)
end
local t, first, second, n, fourth, fifth, sixth = flatten(trim, 7, nil, false, nil, 9)
assert(t[1] == "begin" and t[2] == nil and t[3] == 7 and t[4] == 3)
assert(t[5] == false and t[6] == nil and t[7] == 9 and t[8] == nil)
local all = table.pack(values(values(nil, false, nil)))
assert(all.n == 3 and all[1] == nil and all[2] == false and all[3] == nil)
local worker = coroutine.create(function(...)
	return pcall(function(...)
		local a, b, c = coroutine.yield(...)
		return a, b, c
	end, ...)
end)
local yielded = table.pack(coroutine.resume(worker, nil, "yielded", nil))
assert(yielded.n == 4 and yielded[1] == true and yielded[2] == nil and yielded[3] == "yielded" and yielded[4] == nil)
local resumed = table.pack(coroutine.resume(worker, nil, "resumed", nil))
assert(resumed.n == 5 and resumed[1] == true and resumed[2] == true and resumed[3] == nil and resumed[4] == "resumed" and resumed[5] == nil)
return first, second, n, fourth, fifth, sixth, nil
