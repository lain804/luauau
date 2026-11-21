local function build(a, b, c, d)
	return { 1, nil, nil, 4, nil, [a] = 1, [b] = 2, [c] = 3, [d] = 4 }
end
local t = build(-3, -3, 1, 2)
return #t, t[-3], t[1], t[2], t[4], t[5]
