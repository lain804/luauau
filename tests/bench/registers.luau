local scale = ...
local a, b, c, d, e, f, g, h = 1, 2, 3, 4, 5, 6, 7, 8
local i, j, k, l, m, n, o, p = 11, 13, 17, 19, 23, 29, 31, 37
for t = 1, 47_000 * scale do
	a, b, c, d = b + t, c - t, d + t, a - t
	e, f, g, h = f + d, g - d, h + d, e - d
	i, j, k, l = j + h, k - h, l + h, i - h
	m, n, o, p = n + l, o - l, p + l, m - l
end
return a + b + c + d, e - f + g - h, i * j - k * l, m + n + o + p
