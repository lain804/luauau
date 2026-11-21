local function adjust(stock, item, amount)
	stock[item] += amount
	stock.revision += 1
	return stock[item], stock.revision
end

local stock = {revision = 0, goods = 6}
assert(adjust(stock, "goods", 5) == 11)
assert(stock.revision == 1)

local observed = {}
local state = {}
local term = setmetatable({}, {
	__add = function(_, value)
		observed[#observed + 1] = "add"
		return value + 4
	end,
})
local proxy = setmetatable({}, {
	__index = function(_, key)
		observed[#observed + 1] = "get:" .. key
		return if state[key] ~= nil then state[key] elseif key == "goods" then term else 0
	end,
	__newindex = function(_, key, value)
		observed[#observed + 1] = "set:" .. key
		state[key] = value
	end,
})
local goods, revision = adjust(proxy, "goods", 8)
assert(goods == 12 and revision == 1)
assert(table.concat(observed, ",") == "get:goods,add,set:goods,get:revision,set:revision,get:goods,get:revision")

local score = 4
local function award(delta)
	score += delta
	return score
end
assert(award(6) == 10)
assert(award(-2.5) == 7.5)
local marker = {}
local function fail() error(marker, 0) end
local broken = setmetatable({}, {__index = fail})
local ok, message = pcall(adjust, broken, "goods", 2)
assert(not ok and message == marker)
local function choose(left, right)
	return left.rank < right.rank or left.key == right.key and left.count > right.count
end

local accessed = {}
local function track(name, values)
	return setmetatable({}, {__index = function(_, key)
		accessed[#accessed + 1] = name .. ":" .. key
		return values[key]
	end})
end
local left = track("left", {rank = 1, key = "same", count = 3})
local right = track("right", {rank = 0, key = "same", count = 2})
assert(choose(left, right))
assert(table.concat(accessed, ",") == "left:rank,right:rank,left:key,right:key,left:count,right:count")
table.clear(accessed)
right = track("right", {rank = 2, key = "different", count = 4})
assert(choose(left, right))
assert(table.concat(accessed, ",") == "left:rank,right:rank")
return state.goods, score
