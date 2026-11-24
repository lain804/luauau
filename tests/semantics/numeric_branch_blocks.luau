local function update(first, limit, step, state, credit)
	for sample = first, limit, step do
		local nextState = (state * -5 + 2.25) % 41.5
		if state <= nextState then
			credit -= nextState % 7.5
			state = nextState
		elseif nextState < 22 then
			local delta = nextState - sample
			credit += delta
		else
			credit += state + sample
		end
	end
	return state, credit
end

local state, credit = update(-12.5, 31, 0.25, 2, -7.5)
local nanState, nanCredit = update(1, 4, 1, 0 / 0, 5)
assert(nanState ~= nanState and nanCredit ~= nanCredit)
local calls = 0
local start = setmetatable({}, {
	__mul = function()
		calls += 1
		return 10
	end,
})
local ok, message = pcall(update, 1, 4, 1, start, 2)
assert(calls == 1 and not ok and string.find(message, "attempt to compare", 1, true))
return state, credit
