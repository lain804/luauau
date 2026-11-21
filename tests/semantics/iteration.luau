local running = coroutine.running()
local data = { 10, 20, 30 }
local target = setmetatable({}, {
	__iter = function(self)
		assert(coroutine.running() == running)
		assert(type(self) == "table")
		return next, data, nil
	end,
})
local sum, count = 0, 0
for i, value, extra in target do
	assert(extra == nil)
	sum += i * value
	count += 1
end
local callable = setmetatable({}, {
	__call = function(_, limit, key)
		assert(coroutine.running() == running)
		if key < limit then
			return key + 1, key * 2, nil, false
		end
	end,
})
for key, value, empty, flag in callable, 4, 0 do
	assert(empty == nil and flag == false)
	sum += key + value
end
for key, value in { [1] = 7, [3] = 13, label = 19 } do
	assert(key == 1 or key == 3 or key == "label")
	sum += value
end
local decrement = 0
for i = "10", "4", "-2" do
	decrement += i
end
return sum, count, decrement
