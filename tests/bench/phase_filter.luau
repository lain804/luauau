local iterations = 105000 * (...)
local phase, charge, chargePeriod = -7.125, 18, 42
for sample = iterations, 1, -1 do
	local nextPhase = (phase * -7 + 2.25) % 63.5
	if nextPhase >= phase then
		charge -= nextPhase % 9.25
		phase = nextPhase
	elseif sample < chargePeriod then
		charge += phase - nextPhase
	else
		charge += nextPhase + sample
	end
end
return phase, charge
