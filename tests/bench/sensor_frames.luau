local scale = ...
local count = 500
local stride = 11
local data = buffer.create(count * stride)
for i = 0, count - 1 do
	local at = i * stride
	buffer.writeu8(data, at, (i * 7) % 16)
	buffer.writei16(data, at + 1, (i * 19) % 601 - 300)
	buffer.writef32(data, at + 3, (i * 13 % 89 - 44) / 8)
	buffer.writeu32(data, at + 7, i * 314159)
end

local totals = table.create(16, 0)
local checksum, selected = 0, 0
for sweep = 1, 30 * scale do
	local offset = (sweep % 2) * stride
	while offset < buffer.len(data) do
		local flags = buffer.readu8(data, offset)
		local reading = buffer.readi16(data, offset + 1)
		if bit32.btest(flags, 3) then
			local factor = buffer.readf32(data, offset + 3)
			totals[flags + 1] += reading * factor
			selected += 1
		else
			checksum += bit32.bxor(buffer.readu32(data, offset + 7), reading + 300)
		end
		offset += stride
	end
end
return checksum, selected, totals[8]
