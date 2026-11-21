local scale = ...
local total = 0
local state = 17
for i = 1, 124_000 * scale do
	local nextState = (state * 13 + 1) % 83
	if state <= nextState then
		state = nextState + 0.5
		total += state + i
	else
		total += nextState - state
		state = nextState
	end
end
return total, state
