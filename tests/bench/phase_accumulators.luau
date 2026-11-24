local iterations = 115_000 * (...)
local low, high, rising, falling = 0.125, -0.75, 6.5, 13.5
for offset = iterations, 1, -2 do
	low += offset
	high -= offset
	rising += offset
	falling += offset
end
return low, high, rising, falling
