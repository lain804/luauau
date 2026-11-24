local function integrate(first, limit, step, velocity, displacement)
	for time = first, limit, step do
		velocity = (velocity + time) * 0.625
		displacement += velocity - time
	end
	return velocity, displacement
end

local function attenuate(first, limit, step, accumulated, signal)
	for sample = first, limit, step do
		signal = (signal - sample) / 1.375
		accumulated -= signal + sample
	end
	return accumulated, signal
end

for _, interval in {{-20, 4, 0.5}, {9, -3, -0.25}, {3, -3, 1}, {-0.0, 0, 1}} do
	local first, limit, step = table.unpack(interval)
	local velocity, displacement, accumulated, signal = 0.125, -0.0, 61.5, -13.5
	for i = first, limit, step do
		velocity = (velocity + i) * 0.625
		displacement += velocity - i
		signal = (signal - i) / 1.375
		accumulated -= signal + i
	end
	local actualVelocity, actualDisplacement = integrate(first, limit, step, 0.125, -0.0)
	local actualAccumulated, actualSignal = attenuate(first, limit, step, 61.5, -13.5)
	assert(actualVelocity == velocity and actualDisplacement == displacement)
	assert(actualAccumulated == accumulated and actualSignal == signal)
	if displacement == 0 then assert(1 / actualDisplacement == 1 / displacement) end
end

local calls = 0
local initial = setmetatable({}, {
	__add = function(_, index)
		calls += 1
		return 19 + index
	end,
})
local velocity, displacement = integrate(1, 5, 1, initial, 0)
local expectedVelocity, expectedDisplacement = integrate(1, 5, 1, 19, 0)
assert(calls == 1 and velocity == expectedVelocity and displacement == expectedDisplacement)
return velocity, displacement
