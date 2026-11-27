local scale = ...
local a, b, c, d = -0.125, 3.25, -6.5, 9.75
local e, f, g, h = 4.5, -8.25, 0.0625, 11
for offset = 30000 * scale, -7.25, -0.75 do
	a, b, c, d = b - offset, c + offset, d + offset, a - offset
	e, f, g, h = f + d, g - d, h - d, e + d
end
return a - b, c + d, e - f, g + h, a * g - c * h
