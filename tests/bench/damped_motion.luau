local iterations = 88000 * (...)
local position, velocity = -17.5, 11.125
for sample = iterations, 1, -1 do
	velocity = (velocity - sample) / 1.375
	position -= velocity + sample
end
return position, velocity
