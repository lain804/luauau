local rounds = tonumber((...)) or 7
local n = 350000

local function median(values)
	table.sort(values)
	local middle = (#values + 1) / 2
	return (values[math.floor(middle)] + values[math.ceil(middle)]) / 2
end

local function compare(workload, variants)
	local samples, expected = {}, variants[1][2]()
	for i, variant in variants do
		assert(variant[2]() == expected, workload .. " checksum mismatch")
		samples[i] = table.create(rounds)
	end
	for trial = 1, rounds do
		for offset = 1, #variants do
			local i = (trial + offset - 2) % #variants + 1
			local start = os.clock()
			local checksum = variants[i][2]()
			samples[i][trial] = (os.clock() - start) * 1000
			assert(checksum == expected, workload .. " checksum mismatch")
		end
	end
	for i, variant in variants do
		local times = samples[i]
		print(string.format("%s\t%s\t%.3f\t%.3f\t%.3f", workload, variant[1], median(times), times[1], times[#times]))
	end
end

local function reuseAndClear()
	local sum = 0
	local registers = table.create(12)
	for i = 1, n do
		registers[1], registers[2], registers[3] = i, i + 1, i + 2
		sum += registers[1] + registers[2] - registers[3]
		table.clear(registers)
	end
	return sum
end

local function fresh()
	local sum = 0
	for i = 1, n do
		local registers = table.create(12)
		registers[1], registers[2], registers[3] = i, i + 1, i + 2
		sum += registers[1] + registers[2] - registers[3]
	end
	return sum
end

local function named()
	local sum = 0
	for i = 1, n do
		sum += math.abs(-i)
	end
	return sum
end

local function indirect(fn)
	local sum = 0
	for i = 1, n do
		sum += fn(-i)
	end
	return sum
end

local function bitBand()
	local sum = 0
	for i = 1, n do
		sum += bit32.band(i, 255)
	end
	return sum
end

local function numberMod()
	local sum = 0
	for i = 1, n do
		sum += i % 256
	end
	return sum
end

local function numericFor()
	local sum = 0
	for i = 1, n do
		sum += i * 3 - 7
	end
	return sum
end

local function explicitWhile()
	local sum, i = 0, 1
	while i <= n do
		sum += i * 3 - 7
		i += 1
	end
	return sum
end

local array, hash, names = table.create(128), {}, table.create(128)
for i = 1, 128 do
	local name = "k" .. i
	array[i], hash[name], names[i] = i, i, name
end

local function dynamicArray()
	local sum = 0
	for _ = 1, n / 128 do
		for i = 1, 128 do sum += array[i] end
	end
	return sum
end

local function dynamicHash()
	local sum = 0
	for _ = 1, n / 128 do
		for i = 1, 128 do sum += hash[names[i]] end
	end
	return sum
end

local function dynamicRawget()
	local sum = 0
	for _ = 1, n / 128 do
		for i = 1, 128 do sum += rawget(array, i) end
	end
	return sum
end

local function identity(a, b, c)
	return a, b, c
end

local function fixedResults(fn)
	local sum = 0
	for i = 1, n do
		local a, b, c = fn(i, 2, 3)
		sum += a + b + c
	end
	return sum
end

local function packedResults(fn)
	local sum = 0
	for i = 1, n do
		local values = table.pack(fn(i, 2, 3))
		sum += values[1] + values[2] + values[3]
	end
	return sum
end

local function accumulatorLocal()
	local total = 0
	for i = 1, n do total += i end
	return total
end

local function makeAccumulatorUpvalue()
	local total = 0
	return function()
		total = 0
		for i = 1, n do total += i end
		return total
	end
end

local function accumulatorSlot()
	local registers = {0}
	for i = 1, n do registers[1] += i end
	return registers[1]
end

local function rereadOperand()
	local total = 0
	for _ = 1, n / 128 do
		for i = 1, 128 do total += array[i] * array[i] - array[i] end
	end
	return total
end

local function cacheOperand()
	local total = 0
	for _ = 1, n / 128 do
		for i = 1, 128 do
			local value = array[i]
			total += value * value - value
		end
	end
	return total
end

local bytes = buffer.create(6400)
for i = 0, 799 do buffer.writeu32(bytes, i * 8, i) end
local bufferEnvironment = setmetatable({}, {__index = {buffer = buffer}})
local canonicalReader = buffer.readu32
local bufferReaders = {canonicalReader}

local function namedBufferRead()
	local sum = 0
	for i = 0, n - 1 do sum += buffer.readu32(bytes, (i % 800) * 8) end
	return sum
end

local function indirectBufferRead(reader)
	local sum = 0
	for i = 0, n - 1 do sum += reader(bytes, (i % 800) * 8) end
	return sum
end

local function dynamicBufferRead()
	local sum = 0
	for i = 0, n - 1 do sum += bufferEnvironment.buffer.readu32(bytes, (i % 800) * 8) end
	return sum
end

local function guardedBufferRead()
	local sum = 0
	for i = 0, n - 1 do
		local reader = bufferEnvironment.buffer.readu32
		local offset = (i % 800) * 8
		sum += if reader == canonicalReader then buffer.readu32(bytes, offset) else reader(bytes, offset)
	end
	return sum
end

print("workload\tvariant\tmedian_ms\tmin_ms\tmax_ms")
compare("frame storage", {{"fresh", fresh}, {"reuse and clear", reuseAndClear}})
compare("builtin call", {{"named", named}, {"indirect", function() return indirect(math.abs) end}})
compare("modulo 256", {{"number mod", numberMod}, {"bit32.band", bitBand}})
compare("numeric loop", {{"numeric for", numericFor}, {"explicit while", explicitWhile}})
compare("table access", {{"array", dynamicArray}, {"hash with key lookup", dynamicHash}, {"rawget array", dynamicRawget}})
compare("return values", {
	{"direct", function() return fixedResults(identity) end},
	{"table.pack", function() return packedResults(identity) end},
})
compare("accumulator storage", {
	{"local", accumulatorLocal}, {"upvalue", makeAccumulatorUpvalue()}, {"table slot", accumulatorSlot},
})
compare("operand reuse", {{"repeated reads", rereadOperand}, {"cached local", cacheOperand}})
compare("buffer read", {
	{"named", namedBufferRead}, {"indirect", function() return indirectBufferRead(bufferReaders[1]) end},
	{"environment", dynamicBufferRead}, {"identity guard", guardedBufferRead},
})
