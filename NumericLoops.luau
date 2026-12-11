--!optimize 2

local kernels = require("./NumericKernels")

local function numericBounds(limit, step, first)
	return type(limit) == "number" and type(step) == "number" and type(first) == "number"
		and limit > -math.huge and limit < math.huge
		and first > -math.huge and first < math.huge
		and step > -math.huge and step < math.huge and step ~= 0
		and first + step ~= first and limit + step ~= limit
end

local function integralCoefficients(multiplier, offset)
	if multiplier == 0 or math.abs(multiplier) > 2^26 or math.abs(offset) > 2^26 then
		return nil
	end
	local denominator = 1
	for _ = 1, 17 do
		if multiplier % 1 == 0 and offset % 1 == 0 then
			return denominator, multiplier, offset
		end
		denominator *= 2
		multiplier *= 2
		offset *= 2
	end
	return nil
end

local function exactLinearSum(limit, step, first, sum, denominator, multiplier, offset, distance)
	-- Integer endpoints and a power-of-two scale make every guest operation exact
	-- when the absolute total is comfortably within the double mantissa.
	if math.abs(limit) > 2^26 or math.abs(first) > 2^26 or math.abs(step) > 2^26
		or limit % 1 ~= 0 or step % 1 ~= 0 or first % 1 ~= 0 then
		return nil
	end
	local count = math.floor(distance) + 1
	if (sum == 0 and 1 / sum < 0) or (first == 0 and 1 / first < 0) or not (math.abs(sum) < 2^52) then
		return nil
	end
	local scaledSum = sum * denominator
	local originalDenominator = denominator
	while scaledSum % 1 ~= 0 do
		if denominator == 65536 then
			return nil
		end
		scaledSum *= 2
		denominator *= 2
	end
	local factor = denominator / originalDenominator
	multiplier *= factor
	offset *= factor
	local last = first + (count - 1) * step
	local largest = math.max(math.abs(first), math.abs(last))
	if math.abs(scaledSum) + count * (largest * math.abs(multiplier) + math.abs(offset)) >= 2^52 then
		return nil
	end
	local indexSum = ((first + last) * 0.5) * count
	return (scaledSum + indexSum * multiplier + count * offset) / denominator, last
end

local function accumulator(base, dest)
	return function(registers)
		local limit, step, first = registers[base], registers[base + 1], registers[base + 2]
		local sum = registers[dest]
		if type(sum) ~= "number" or not numericBounds(limit, step, first) then
			return false
		end
		local distance = (limit - first) / step
		if distance >= 31 then
			local total, finalIndex = exactLinearSum(limit, step, first, sum, 1, 1, 0, distance)
			if finalIndex ~= nil then
				registers[dest] = total
				registers[base + 2] = finalIndex + step
				return true
			end
		end

		local last
		for index = first, limit, step do
			sum += index
			last = index
		end
		if last ~= nil then
			registers[dest] = sum
			registers[base + 2] = last + step
		end
		return true
	end
end

local function scaledAccumulator(base, dest, temp, scale)
	local denominator, multiplier, offset
	if scale ~= nil then
		denominator, multiplier, offset = integralCoefficients(scale, 0)
	end
	return function(registers)
		local limit, step, first = registers[base], registers[base + 1], registers[base + 2]
		local sum = registers[dest]
		if type(sum) ~= "number" or not numericBounds(limit, step, first) then
			return false
		end
		local distance = (limit - first) / step
		if denominator and distance >= 31 then
			local total, finalIndex = exactLinearSum(limit, step, first, sum, denominator, multiplier, offset, distance)
			if finalIndex ~= nil then
				registers[temp] = finalIndex * scale
				registers[dest] = total
				registers[base + 2] = finalIndex + step
				return true
			end
		end

		local last, term
		if scale ~= nil then
			for index = first, limit, step do
				term = index * scale
				sum += term
				last = index
			end
		else
			for index = first, limit, step do
				term = index * index
				sum += term
				last = index
			end
		end
		if last ~= nil then
			registers[temp] = term
			registers[dest] = sum
			registers[base + 2] = last + step
		end
		return true
	end
end

local function arrayAccumulator(base, dest, temp, source)
	local indexReg = base + 2
	return function(registers)
		local limit, step, first = registers[base], registers[base + 1], registers[indexReg]
		local sum, values = registers[dest], registers[source]
		if type(sum) ~= "number" or type(values) ~= "table" or getmetatable(values) ~= nil
			or not numericBounds(limit, step, first) then
			return false
		end

		local last, term
		local start = first
		if step == 1 and math.abs(first) < 2^52 and math.abs(limit) < 2^52 and first % 1 == 0 then
			for index = first, limit - 3, 4 do
				local a, b, c, d = values[index], values[index + 1], values[index + 2], values[index + 3]
				if type(a) ~= "number" or type(b) ~= "number" or type(c) ~= "number" or type(d) ~= "number" then
					break
				end
				sum = sum + a + b + c + d
				last = index
			end
			if last ~= nil then
				-- A complete numeric batch cannot call back into the guest.
				last += 3
				term = values[last]
				start = last + 1
			end
		end
		for index = start, limit, step do
			local value = values[index]
			if type(value) ~= "number" then
				-- Resume the ordinary loop at the first read that could require a callback or raise.
				if last ~= nil then
					registers[temp] = term
					registers[dest] = sum
					registers[indexReg] = index
				end
				return false
			end
			term = value
			sum += value
			last = index
		end
		if last ~= nil then
			registers[temp] = term
			registers[dest] = sum
			registers[indexReg] = last + step
		end
		return true
	end
end

local function affineAccumulator(base, dest, temp, termReg, scale, shift, subtract)
	local denominator, multiplier, offset = integralCoefficients(scale, if subtract then -shift else shift)
	return function(registers)
		local limit, step, first = registers[base], registers[base + 1], registers[base + 2]
		local sum = registers[dest]
		if type(sum) ~= "number" or not numericBounds(limit, step, first) then
			return false
		end
		local distance = (limit - first) / step
		if denominator and distance >= 31 then
			local total, finalIndex = exactLinearSum(limit, step, first, sum, denominator, multiplier, offset, distance)
			if finalIndex ~= nil then
				local product = finalIndex * scale
				registers[temp] = product
				registers[termReg] = if subtract then product - shift else product + shift
				registers[dest] = total
				registers[base + 2] = finalIndex + step
				return true
			end
		end

		local last, product, term
		if subtract then
			for index = first, limit, step do
				product = index * scale
				term = product - shift
				sum += term
				last = index
			end
		else
			for index = first, limit, step do
				product = index * scale
				term = product + shift
				sum += term
				last = index
			end
		end
		if last ~= nil then
			registers[temp] = product
			registers[termReg] = term
			registers[dest] = sum
			registers[base + 2] = last + step
		end
		return true
	end
end

local function outsideControl(register, base)
	return register < base or register > base + 2
end

local function analyzeAccumulator(code, pc, exit, base, arity)
	local add = code[exit - 2]
	local dest = add[2]
	if add[1] ~= 33 or add[3] ~= dest or not outsideControl(dest, base) then
		return nil
	end

	local index = base + 2
	if arity == 1 then
		return if add[4] == index then accumulator(base, dest) else nil
	end

	local producer = code[pc + 1]
	local op, temp, source = producer[1], producer[2], producer[3]
	if op ~= 13 and op ~= 35 and op ~= 41 then
		return nil
	end
	if not outsideControl(temp, base) or temp == dest then
		return nil
	end

	if arity == 2 and add[4] == temp then
		if op == 13 and producer[4] == index and source ~= temp and source ~= dest then
			return arrayAccumulator(base, dest, temp, source)
		elseif op == 41 and source == index and type(producer[5]) == "number" then
			return scaledAccumulator(base, dest, temp, producer[5])
		elseif op == 35 and source == index and producer[4] == index then
			return scaledAccumulator(base, dest, temp, nil)
		end
	elseif arity == 3 and op == 41 and source == index and type(producer[5]) == "number" then
		local shift = code[pc + 2]
		local termReg = shift[2]
		if (shift[1] == 39 or shift[1] == 40) and shift[3] == temp and add[4] == termReg
			and outsideControl(termReg, base) and termReg ~= dest and type(shift[5]) == "number" then
			return affineAccumulator(base, dest, temp, termReg, producer[5], shift[5], shift[1] == 40)
		end
	end
	return nil
end

-- Only the loop body writes the promoted values before they are materialized on exit.
local function analyzeRecurrence(code, pc, base)
	local combine, scale, term, reduce = code[pc + 1], code[pc + 2], code[pc + 3], code[pc + 4]
	local combineOp, scaleOp, termOp, reduceOp = combine[1], scale[1], term[1], reduce[1]
	if (combineOp ~= 33 and combineOp ~= 34) or (scaleOp ~= 41 and scaleOp ~= 42)
		or (termOp ~= 33 and termOp ~= 34) or (reduceOp ~= 33 and reduceOp ~= 34) then
		return nil
	end

	local index = base + 2
	local state, total, intermediate, contribution = scale[2], reduce[2], combine[2], term[2]
	if state == total or intermediate == state or intermediate == total
		or contribution == state or contribution == total or combine[3] ~= state
		or combine[4] ~= index or scale[3] ~= intermediate or term[3] ~= state
		or term[4] ~= index or reduce[3] ~= total or reduce[4] ~= contribution
		or not outsideControl(state, base) or not outsideControl(total, base)
		or not outsideControl(intermediate, base) or not outsideControl(contribution, base) then
		return nil
	end

	local key = (((combineOp - 33) * 2 + scaleOp - 41) * 2 + termOp - 33) * 2 + reduceOp - 32
	local run, factor = kernels.recurrences[key], scale[5]
	return function(registers)
		local limit, step, first = registers[base], registers[base + 1], registers[index]
		local current, sum = registers[state], registers[total]
		if type(current) ~= "number" or type(sum) ~= "number" or not numericBounds(limit, step, first) then
			return false
		end

		local nextState, nextSum, firstScratch, lastScratch, last = run(first, limit, step, current, sum, factor)
		if last ~= nil then
			registers[state], registers[total] = nextState, nextSum
			registers[intermediate] = firstScratch
			registers[contribution] = lastScratch
			registers[index] = last + step
		end
		return true
	end
end

local ADD_SUB, ADD_MULK, SUB_ADD = 91, 92, 93

local function numericRegion(base, body, inputs)
	local lastReg = base + 2
	return function(registers)
		local limit, step, first = registers[base], registers[base + 1], registers[lastReg]
		if not numericBounds(limit, step, first) then
			return false
		end
		for _, register in inputs do
			if type(registers[register]) ~= "number" then
				return false
			end
		end

		local last
		for index = first, limit, step do
			registers[lastReg] = index
			for _, instruction in body do
				local op, a, b, c = instruction[1], instruction[2], instruction[3], instruction[4]
				if op == ADD_SUB then
					registers[a] = registers[b] + registers[c]
					registers[instruction[5]] = registers[instruction[6]] - registers[instruction[7]]
				elseif op == ADD_MULK then
					registers[a] = registers[b] + registers[c]
					registers[instruction[5]] = registers[instruction[6]] * instruction[7]
				elseif op == SUB_ADD then
					registers[a] = registers[b] - registers[c]
					registers[instruction[5]] = registers[instruction[6]] + registers[instruction[7]]
				elseif op == 33 then
					registers[a] = registers[b] + registers[c]
				elseif op == 34 then
					registers[a] = registers[b] - registers[c]
				elseif op == 6 then
					registers[a] = registers[b]
				elseif op == 41 then
					registers[a] = registers[b] * c
				elseif op == 35 then
					registers[a] = registers[b] * registers[c]
				elseif op == 39 then
					registers[a] = registers[b] + c
				elseif op == 40 then
					registers[a] = registers[b] - c
				elseif op == 42 then
					registers[a] = registers[b] / c
				else
					registers[a] = registers[b] / registers[c]
				end
			end
			last = index
		end
		if last ~= nil then
			registers[lastReg] = last + step
		end
		return true
	end
end

local function fuseBody(body)
	local read, write = 1, 1
	local count = #body
	while read <= count do
		local left, right = body[read], body[read + 1]
		local first = left[1]
		local second = if right then right[1] else nil
		local pair
		if first == 33 and second == 34 then
			pair = ADD_SUB
		elseif first == 33 and second == 41 then
			pair = ADD_MULK
		elseif first == 34 and second == 33 then
			pair = SUB_ADD
		end
		if pair then
			left[1], left[5], left[6], left[7] = pair, right[2], right[3], right[4]
			read += 1
		end
		body[write] = left
		read += 1
		write += 1
	end
	for i = write, count do
		body[i] = nil
	end
end

local function bindNumericBlocks(body)
	local blocks = {}
	local i = 1
	while i <= #body do
		if i + 3 > #body then return nil end
		local a, b, c, d = body[i], body[i + 1], body[i + 2], body[i + 3]
		local input, key, written = a[4], 0, {}
		for cursor = i, i + 3 do
			local row = body[cursor]
			local op, target, source = row[1], row[2], row[3]
			if (op ~= 33 and op ~= 34) or row[4] ~= input or written[input]
				or written[source] or written[target] then
				return nil
			end
			written[target] = true
			key = key * 2 + op - 33
		end
		i += 4
		local nextRow = body[i]
		local copy
		if nextRow and nextRow[1] == 6 and nextRow[3] == a[2] then
			copy = nextRow[2]
			i += 1
		end
		blocks[#blocks + 1] = kernels.blocks[key + 1](a[2], b[2], c[2], d[2], a[3], b[3], c[3], d[3], input, copy)
	end
	return blocks
end

local function blockRegion(base, blocks, inputs)
	local indexReg = base + 2
	return function(registers)
		local limit, step, first = registers[base], registers[base + 1], registers[indexReg]
		if not numericBounds(limit, step, first) then return false end
		for _, register in inputs do
			if type(registers[register]) ~= "number" then return false end
		end

		local last
		for index = first, limit, step do
			registers[indexReg] = index
			for _, run in blocks do run(registers) end
			last = index
		end
		if last ~= nil then registers[indexReg] = last + step end
		return true
	end
end

local function rotationRegion(base, stages, inputs)
	local first, second, third, fourth = table.unpack(stages)
	local run1 = first[6]
	local run2, run3, run4 = second and second[6], third and third[6], fourth and fourth[6]
	local function read(r, stage)
		return r[stage[1]], r[stage[2]], r[stage[3]], r[stage[4]]
	end
	local function write(r, stage, a, b, c, d)
		r[stage[1]], r[stage[2]], r[stage[3]], r[stage[4]], r[stage[5]] = a, b, c, d, a
	end
	return function(r)
		local limit, step, start = r[base], r[base + 1], r[base + 2]
		if not numericBounds(limit, step, start) then return false end
		for _, register in inputs do
			if type(r[register]) ~= "number" then return false end
		end
		local a, b, c, d = read(r, first)
		local e, f, g, h, i, j, k, l, m, n, o, p
		if second then e, f, g, h = read(r, second) end
		if third then i, j, k, l = read(r, third) end
		if fourth then m, n, o, p = read(r, fourth) end
		local last
		for index = start, limit, step do
			a, b, c, d = run1(a, b, c, d, index)
			if run2 then e, f, g, h = run2(e, f, g, h, d) end
			if run3 then i, j, k, l = run3(i, j, k, l, h) end
			if run4 then m, n, o, p = run4(m, n, o, p, l) end
			last = index
		end
		if last ~= nil then
			write(r, first, a, b, c, d)
			if second then write(r, second, e, f, g, h) end
			if third then write(r, third, i, j, k, l) end
			if fourth then write(r, fourth, m, n, o, p) end
			r[base + 2] = last + step
		end
		return true
	end
end

local function bindRotations(base, body)
	-- shortcut: four stages fit the local tuple, revisit for longer hot chains.
	if #body % 5 ~= 0 or #body > 20 then return nil end
	local stages, lanes, scratch = {}, {}, {}
	local input = base + 2
	for i = 1, #body, 5 do
		local a, b, c, d, copy = body[i], body[i + 1], body[i + 2], body[i + 3], body[i + 4]
		local stage = {copy[2], b[2], c[2], d[2], a[2]}
		if copy[1] ~= 6 or copy[3] ~= a[2] then return nil end
		local mask = 0
		for lane = 1, 4 do
			local row = body[i + lane - 1]
			local op, register = row[1], stage[lane]
			local source = stage[lane % 4 + 1]
			if (op ~= 33 and op ~= 34) or row[3] ~= source or row[4] ~= input or lanes[register] then
				return nil
			end
			lanes[register] = true
			mask = mask * 2 + op - 33
		end
		-- A scratch may be shared across stages, but cannot overlap a carried value.
		scratch[stage[5]] = true
		stage[6] = kernels.rotations[mask + 1]
		stages[#stages + 1] = stage
		input = d[2]
	end
	for register in scratch do
		if lanes[register] then return nil end
	end
	return stages
end

local function independentSums(base, body)
	local indexReg = base + 2
	local lanes = {}
	for _, row in body do
		local op, dest = row[1], row[2]
		if (op ~= 33 and op ~= 34) or row[3] ~= dest or row[4] ~= indexReg or lanes[dest] then return nil end
		lanes[dest] = op
	end
	return function(r)
		local limit, step, first = r[base], r[base + 1], r[indexReg]
		if not numericBounds(limit, step, first) then return false end
		for dest in lanes do
			if type(r[dest]) ~= "number" then return false end
		end
		-- Each lane reads only its own previous value and the numeric iteration index.
		local distance = (limit - first) / step
		local last
		for dest, op in lanes do
			local sum = r[dest]
			local exact, finalIndex
			if distance >= 31 then
				exact, finalIndex = exactLinearSum(limit, step, first, sum, 1, if op == 33 then 1 else -1, 0, distance)
			end
			if finalIndex ~= nil then
				sum, last = exact, finalIndex
			elseif op == 33 then
				for index = first, limit, step do
					sum += index
					last = index
				end
			else
				for index = first, limit, step do
					sum -= index
					last = index
				end
			end
			r[dest] = sum
		end
		if last ~= nil then r[indexReg] = last + step end
		return true
	end
end

local function analyzeRegion(code, pc, exit, base)
	local written = {[base] = true, [base + 1] = true, [base + 2] = true}
	local body, inputs = {}, {}
	local function input(register)
		if not written[register] then
			written[register] = true
			inputs[#inputs + 1] = register
		end
	end

	for i = pc + 1, exit - 2 do
		local instruction = code[i]
		local op, a, b, c = instruction[1], instruction[2], instruction[3], instruction[4]
		if op >= 33 and op <= 36 then
			input(b)
			input(c)
		elseif op >= 39 and op <= 42 and type(instruction[5]) == "number" then
			input(b)
			c = instruction[5]
		elseif op == 6 then
			input(b)
		else
			return nil
		end
		if not outsideControl(a, base) then
			return nil
		end
		written[a] = true
		body[#body + 1] = {op, a, b, c}
	end
	if #body >= 2 and body[1][4] == base + 2 and body[1][2] == body[1][3] then
		local sums = independentSums(base, body)
		if sums then return sums end
	end
	if #body >= 4 and (body[1][1] == 33 or body[1][1] == 34) then
		local stages = bindRotations(base, body)
		if stages then return rotationRegion(base, stages, inputs) end
		local blocks = bindNumericBlocks(body)
		if blocks then return blockRegion(base, blocks, inputs) end
	end
	fuseBody(body)
	return numericRegion(base, body, inputs)
end

local LOAD_COMPARE_RIGHT, LOAD_COMPARE_LEFT, MUL_ADD_MOD = 95, 96, 97

local compare = {
	[27] = function(a, b) return a == b end,
	[28] = function(a, b) return a <= b end,
	[29] = function(a, b) return a < b end,
	[30] = function(a, b) return a ~= b end,
	[31] = function(a, b) return not (a <= b) end,
	[32] = function(a, b) return not (a < b) end,
}

local function bindModuloTest(instruction, test, entries, testPc)
	if not test then return nil end
	local _, a, b, c, d, e, f, g = unpack(instruction)
	local op, left, right, target, taken = unpack(test)
	if (op == LOAD_COMPARE_RIGHT or op == LOAD_COMPARE_LEFT) and right == f and left ~= f then
		local branch, fallthrough = entries[taken], entries[testPc + 2]
		local residueFirst = op == LOAD_COMPARE_RIGHT
		return function(r)
			local product = r[b] * c
			r[a] = product
			local shifted = product + e
			r[d] = shifted
			local residue = shifted % g
			r[f], r[left] = residue, target
			local matches = if residueFirst then residue < target else target < residue
			return if matches then fallthrough else branch
		end
	end
	local testValues = compare[op]
	if not testValues or (left ~= f and right ~= f) then return nil end
	local branch, fallthrough = entries[target], entries[testPc + 1]
	local residueFirst = left == f
	local other = if residueFirst then right else left
	return function(r)
		local product = r[b] * c
		r[a] = product
		local shifted = product + e
		r[d] = shifted
		local residue = shifted % g
		r[f] = residue
		local value = r[other]
		local matches = if residueFirst then testValues(residue, value) else testValues(value, residue)
		return if matches then branch else fallthrough
	end
end

local function bindReduction(body, pc, entries)
	local producer, consumer = body[pc], body[pc + 1]
	if not consumer then return nil end
	local op, result, left, right = unpack(producer)
	local reduction, destination, input, term = unpack(consumer)
	if (op ~= 33 and op ~= 34 and op ~= 43) or (reduction ~= 33 and reduction ~= 34) or term ~= result then
		return nil
	end
	local following = body[pc + 2]
	local moveDest, moveSource, nextPc
	if following and following[1] == 6 then
		moveDest, moveSource = following[2], following[3]
		nextPc = entries[pc + 3]
	else
		nextPc = entries[pc + 2]
	end
	return function(r)
		local value
		if op == 33 then
			value = r[left] + r[right]
		elseif op == 34 then
			value = r[left] - r[right]
		else
			value = r[left] % right
		end
		r[result] = value
		local prior = r[input]
		r[destination] = if reduction == 33 then prior + value else prior - value
		if moveDest then r[moveDest] = r[moveSource] end
		return nextPc
	end
end

local function bindBranchBody(body)
	local runners, entries = table.create(#body), table.create(#body + 1)
	entries[#body + 1] = #body + 1
	for pc = #body, 1, -1 do
		local instruction = body[pc]
		entries[pc] = if instruction[1] == 23 then entries[instruction[4]] else pc
	end
	for pc, instruction in body do
		local op, a, b, c, d, e, f, g = unpack(instruction)
		local nextPc = entries[pc + 1]
		if op == 23 or (op >= 27 and op <= 32) or op == 77 then c = entries[c] end
		local fragment = if op == MUL_ADD_MOD then bindModuloTest(instruction, body[pc + 3], entries, pc + 3)
			elseif op == 33 or op == 34 or op == 43 then bindReduction(body, pc, entries)
			else nil
		if fragment then
			runners[pc] = fragment
		elseif op == LOAD_COMPARE_RIGHT then
			local branch, fallthrough = entries[d], entries[pc + 2]
			runners[pc] = function(r)
				r[a] = c
				return if not (r[b] < c) then branch else fallthrough
			end
		elseif op == LOAD_COMPARE_LEFT then
			local branch, fallthrough = entries[d], entries[pc + 2]
			runners[pc] = function(r)
				r[a] = c
				return if not (c < r[b]) then branch else fallthrough
			end
		elseif op == MUL_ADD_MOD then
			local fallthrough = entries[pc + 3]
			runners[pc] = function(r)
				local product = r[b] * c
				r[a] = product
				local shifted = product + e
				r[d] = shifted
				r[f] = shifted % g
				return fallthrough
			end
		elseif op == 23 then
			runners[pc] = function() return c end
		elseif op == 27 then
			runners[pc] = function(r) return if r[a] == r[b] then c else nextPc end
		elseif op == 28 then
			runners[pc] = function(r) return if r[a] <= r[b] then c else nextPc end
		elseif op == 29 then
			runners[pc] = function(r) return if r[a] < r[b] then c else nextPc end
		elseif op == 30 then
			runners[pc] = function(r) return if r[a] ~= r[b] then c else nextPc end
		elseif op == 31 then
			runners[pc] = function(r) return if not (r[a] <= r[b]) then c else nextPc end
		elseif op == 32 then
			runners[pc] = function(r) return if not (r[a] < r[b]) then c else nextPc end
		elseif op == 77 then
			runners[pc] = function(r) return if (r[a] == b) ~= d then c else nextPc end
		elseif op == 5 then
			runners[pc] = function(r)
				r[a] = c
				return nextPc
			end
		elseif op == 6 then
			runners[pc] = function(r)
				r[a] = r[b]
				return nextPc
			end
		elseif op == 33 then
			runners[pc] = function(r)
				r[a] = r[b] + r[c]
				return nextPc
			end
		elseif op == 34 then
			runners[pc] = function(r)
				r[a] = r[b] - r[c]
				return nextPc
			end
		elseif op == 35 then
			runners[pc] = function(r)
				r[a] = r[b] * r[c]
				return nextPc
			end
		elseif op == 36 then
			runners[pc] = function(r)
				r[a] = r[b] / r[c]
				return nextPc
			end
		elseif op == 37 then
			runners[pc] = function(r)
				r[a] = r[b] % r[c]
				return nextPc
			end
		elseif op == 39 then
			runners[pc] = function(r)
				r[a] = r[b] + c
				return nextPc
			end
		elseif op == 40 then
			runners[pc] = function(r)
				r[a] = r[b] - c
				return nextPc
			end
		elseif op == 41 then
			runners[pc] = function(r)
				r[a] = r[b] * c
				return nextPc
			end
		elseif op == 42 then
			runners[pc] = function(r)
				r[a] = r[b] / c
				return nextPc
			end
		else
			runners[pc] = function(r)
				r[a] = r[b] % c
				return nextPc
			end
		end
	end
	return runners, entries[1]
end

local function branchedRegion(base, body, inputs)
	local indexReg = base + 2
	local runners, entry = bindBranchBody(body)
	local length = #body
	return function(registers)
		local limit, step, first = registers[base], registers[base + 1], registers[indexReg]
		if not numericBounds(limit, step, first) then
			return false
		end
		for register in inputs do
			if outsideControl(register, base) and type(registers[register]) ~= "number" then
				return false
			end
		end

		local last
		for index = first, limit, step do
			registers[indexReg] = index
			local pc = entry
			while pc <= length do
				pc = runners[pc](registers)
			end
			last = index
		end
		if last ~= nil then
			registers[indexReg] = last + step
		end
		return true
	end
end

local function fuseBranchBody(body)
	for i = 1, #body do
		local instruction, nextInstruction, third = body[i], body[i + 1], body[i + 2]
		-- Leave the following instructions available as direct branch targets.
		if instruction[1] == 5 and nextInstruction and nextInstruction[1] == 32 then
			if instruction[2] == nextInstruction[3] then
				instruction[1], instruction[3], instruction[5] = LOAD_COMPARE_RIGHT, nextInstruction[2], nextInstruction[4]
			elseif instruction[2] == nextInstruction[2] then
				instruction[1], instruction[3], instruction[5] = LOAD_COMPARE_LEFT, nextInstruction[3], nextInstruction[4]
			end
		elseif instruction[1] == 41 and nextInstruction and third and nextInstruction[1] == 39 and third[1] == 43
			and instruction[2] == nextInstruction[3] and nextInstruction[2] == third[3] then
			instruction[1], instruction[5], instruction[6] = MUL_ADD_MOD, nextInstruction[2], nextInstruction[4]
			instruction[7], instruction[8] = third[2], third[4]
		end
	end
end

local function analyzeBranchedRegion(code, head, exit, base)
	local length = exit - head - 2
	-- shortcut: cap per-instruction live-in analysis at 62 operations, revisit for larger hot branch regions.
	if length > 62 then
		return nil
	end

	local body, needs = table.create(length), table.create(length + 1)
	needs[length + 1] = {}
	local hasBranch
	for i = length, 1, -1 do
		local instruction = code[head + i]
		local op, a, b, c, k, target = instruction[1], instruction[2], instruction[3],
			instruction[4], instruction[5], instruction[6]
		if op == 23 or (op >= 27 and op <= 32) or (op == 77 and type(k) == "number") then
			target -= head
			if target <= i or target > length + 1 then
				return nil
			end
			hasBranch = true
			if op == 23 then
				needs[i] = needs[target]
			else
				local required = table.clone(needs[i + 1])
				for register in needs[target] do
					required[register] = true
				end
				required[a] = true
				if op ~= 77 then required[b] = true end
				needs[i] = required
			end
			body[i] = {op, a, if op == 77 then k else b, target, c}
		elseif op == 5 or op == 6 or (op >= 33 and op <= 37) or (op >= 39 and op <= 43) then
			if not outsideControl(a, base) then
				return nil
			end
			local required = table.clone(needs[i + 1])
			required[a] = nil
			if op == 5 or op >= 39 then
				if type(k) ~= "number" then
					return nil
				end
				c = k
			end
			if op ~= 5 then required[b] = true end
			if op >= 33 and op <= 37 then required[c] = true end
			needs[i] = required
			body[i] = {op, a, b, c}
		else
			return nil
		end
	end
	if not hasBranch then
		return nil
	end
	fuseBranchBody(body)
	return branchedRegion(base, body, needs[1])
end

local function analyzeLoop(code, pc, prep)
	local base, exit = prep[2], prep[6]
	local arity = exit - pc - 2
	if arity < 1 then
		return nil
	end
	local finish = code[exit - 1]
	if finish[1] ~= 57 or finish[2] ~= base or finish[6] ~= pc + 1 then
		return nil
	end

	if arity <= 3 then
		local reduction = analyzeAccumulator(code, pc, exit, base, arity)
		if reduction then
			return reduction
		end
	end
	if arity == 4 then
		local recurrence = analyzeRecurrence(code, pc, base)
		if recurrence then return recurrence end
	end
	return analyzeRegion(code, pc, exit, base) or analyzeBranchedRegion(code, pc, exit, base)
end

local function analyze(proto)
	local loops
	local code = proto.code
	for pc, instruction in ipairs(code) do
		if instruction[1] == 56 then
			local kernel = analyzeLoop(code, pc, instruction)
			if kernel then
				loops = loops or {}
				loops[pc + 1] = kernel
			end
		end
	end
	return loops
end

return table.freeze({analyze = analyze})
