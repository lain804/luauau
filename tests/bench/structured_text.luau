local scale = ...
local columns = {}
for i = 1, 128 do
	columns[i] = string.rep(string.char(96 + i % 26), 72 + i)
end
local checksum = 0
for i = 1, 18000 * scale do
	local key = (i * 17) % 119 + 1
	local line = columns[key] .. columns[key+1] .. columns[key+2] .. columns[key+3]
		.. columns[key+4] .. columns[key+5] .. columns[key+6] .. columns[key+7]
	checksum += #line + string.byte(line, (i % #line) + 1)
end
return checksum
