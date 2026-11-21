local scale = ...
local bytes = buffer.create(768 * 8)
for record = 0, 767 do
	local offset = record * 8
	buffer.writeu16(bytes, offset, record % 23 + 1)
	buffer.writei16(bytes, offset + 2, (record * 19) % 121 - 60)
	buffer.writeu32(bytes, offset + 4, record * 37)
end

local function decode(input, offset)
	local kind = buffer.readu16(input, offset)
	local quantity = buffer.readi16(input, offset + 2)
	local key = buffer.readu32(input, offset + 4)
	return kind, quantity, key
end

local totals = table.create(23, 0)
local checksum = 0
for _ = 1, 46 * scale do
	for offset = 0, buffer.len(bytes) - 1, 8 do
		local kind, quantity, key = decode(bytes, offset)
		totals[kind] += quantity
		if quantity > 0 then
			checksum += bit32.bxor(key, quantity)
		end
	end
end
return checksum, totals[1], totals[23]
