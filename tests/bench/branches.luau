local scale = ...
local sum, bits = 0, 19
for i = 1, 95_000 * scale do
	bits = (bits * 23 + 17) % 167
	if bits < 43 then
		sum += i
	elseif bits > 114 then
		sum -= i
	elseif bits == 87 then
		continue
	else
		sum += bits % 11
	end
end
return sum, bits
