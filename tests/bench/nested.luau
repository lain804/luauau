local scale = ...
local total = 0
for i = 1, 500 * scale do
	for j = 52, 1, -1 do
		local k = i + j
		repeat
			k += 1
			if k % 3 == 0 then
				continue
			end
			total += k
		until k >= i + j + 3
		if total % 57 == 0 then
			break
		end
	end
end
return total
