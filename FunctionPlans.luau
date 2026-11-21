--!optimize 2
local function bind(row, nextPc)
	local op, a, b, c, k = table.unpack(row, 1, 5)
	if op == 5 then
		return function(r) r[a] = k; return nextPc end
	elseif op == 6 then
		return function(r) r[a] = r[b]; return nextPc end
	elseif op == 9 then
		return function(r, u)
			local cell = u[b]
			r[a] = cell[1][cell[2]]
			return nextPc
		end
	elseif op == 10 then
		return function(r, u)
			local cell = u[b]
			cell[1][cell[2]] = r[a]
			return nextPc
		end
	elseif op == 13 then
		return function(r) r[a] = r[b][r[c]]; return nextPc end
	elseif op == 14 then
		return function(r) r[b][r[c]] = r[a]; return nextPc end
	elseif op == 15 then
		return function(r) r[a] = r[b][k]; return nextPc end
	elseif op == 16 then
		return function(r) r[b][k] = r[a]; return nextPc end
	elseif op == 17 then
		return function(r) r[a] = r[b][c]; return nextPc end
	elseif op == 18 then
		return function(r) r[b][c] = r[a]; return nextPc end
	elseif op == 33 then
		return function(r) r[a] = r[b] + r[c]; return nextPc end
	elseif op == 34 then
		return function(r) r[a] = r[b] - r[c]; return nextPc end
	elseif op == 35 then
		return function(r) r[a] = r[b] * r[c]; return nextPc end
	elseif op == 36 then
		return function(r) r[a] = r[b] / r[c]; return nextPc end
	elseif op == 37 then
		return function(r) r[a] = r[b] % r[c]; return nextPc end
	elseif op == 38 then
		return function(r) r[a] = r[b] ^ r[c]; return nextPc end
	elseif op == 39 then
		return function(r) r[a] = r[b] + k; return nextPc end
	elseif op == 40 then
		return function(r) r[a] = r[b] - k; return nextPc end
	elseif op == 41 then
		return function(r) r[a] = r[b] * k; return nextPc end
	elseif op == 42 then
		return function(r) r[a] = r[b] / k; return nextPc end
	elseif op == 43 then
		return function(r) r[a] = r[b] % k; return nextPc end
	elseif op == 44 then
		return function(r) r[a] = r[b] ^ k; return nextPc end
	elseif op == 50 then
		return function(r) r[a] = not r[b]; return nextPc end
	elseif op == 51 then
		return function(r) r[a] = -r[b]; return nextPc end
	elseif op == 52 then
		return function(r) r[a] = #r[b]; return nextPc end
	end
	return nil
end

local function fuseUpdate(first, arithmetic, last)
	local read, target, base, index, key = table.unpack(first, 1, 5)
	local op, result, left, right, constant = table.unpack(arithmetic, 1, 5)
	local write = last[1]
	if (op ~= 33 and op ~= 39) or left ~= target or last[2] ~= result then
		return nil
	end
	local argument = if op == 33 then right else nil
	if read == 9 and write == 10 and last[3] == base then
		return function(r, u, live)
			local cell = u[base]
			local old = cell[1][cell[2]]
			r[target] = old
			local updated = old + (if argument then r[argument] else constant)
			r[result] = updated
			if live[1] then cell[1][cell[2]] = updated end
		end
	end
	if (read ~= 13 and read ~= 15 and read ~= 17) or write ~= read + 1
		or last[3] ~= base or last[4] ~= index or last[5] ~= key then
		return nil
	end
	local keyRegister = if read == 13 then index else nil
	local keyConstant = if read == 15 then key else index
	-- Writing the read or arithmetic destination can change a later access.
	if target == base or result == base or (read == 13 and (target == index or result == index)) then
		return nil
	end
	return function(r, _, live)
		local t, field = r[base], if keyRegister then r[keyRegister] else keyConstant
		local old = t[field]
		r[target] = old
		if not live[1] then return end
		local updated = old + (if argument then r[argument] else constant)
		r[result] = updated
		if live[1] then t[field] = updated end
	end
end


local branch = {
	[27] = function(a, b) return a == b end,
	[28] = function(a, b) return a <= b end,
	[29] = function(a, b) return a < b end,
	[30] = function(a, b) return a ~= b end,
	[31] = function(a, b) return not (a <= b) end,
	[32] = function(a, b) return not (a < b) end,
}

local function bindBranch(row, nextPc)
	local op, a, b, invert, k, target = table.unpack(row, 1, 6)
	local cmp = branch[op]
	if cmp then
		return function(r) return if cmp(r[a], r[b]) then target else nextPc end
	elseif op == 23 then
		return function() return target end
	elseif op == 25 then
		return function(r) return if r[a] then target else nextPc end
	elseif op == 26 then
		return function(r) return if not r[a] then target else nextPc end
	elseif op == 77 then
		return function(r) return if (r[a] == k) ~= invert then target else nextPc end
	elseif op == 3 then
		return function(r) r[a] = k; return target end
	end
	return nil
end

local function bindCompare(first, second, test, nextPc)
	local cmp = branch[test[1]]
	if first[1] ~= 15 or second[1] ~= 15 or not cmp then
		return nil
	end
	local a, b, k = first[2], first[3], first[5]
	local aa, bb, kk = second[2], second[3], second[5]
	local lhs, rhs, target = test[2], test[3], test[6]
	return function(r, _, live)
		r[a] = r[b][k]
		if not live[1] then return nextPc end
		r[aa] = r[bb][kk]
		if not live[1] then return nextPc end
		return if cmp(r[lhs], r[rhs]) then target else nextPc
	end
end

local function analyzeDag(rows, last)
	local finish = #rows
	local hasBranch = false
	local steps = table.create(finish - 1)
	for i = 1, finish - 1 do
		local row = rows[i]
		local dest = row[6]
		if dest then
			if dest <= i or dest > finish then return nil end
			hasBranch = true
			steps[i] = bindBranch(row, i + 1)
		else
			steps[i] = bind(row, i + 1)
		end
		if steps[i] == nil then return nil end
	end
	if not hasBranch then return nil end
	for i = 1, finish - 3 do
		local folded = bindCompare(rows[i], rows[i + 1], rows[i + 2], i + 3)
		if folded then steps[i] = folded end
	end
	return {"dag", steps, last[2], last[3], finish}
end

local function analyze(proto)
	local rows = proto.code
	if #rows < 4 or #rows > 32 or proto.usesVarargs or proto.numparams > 4 then return nil end
	local last = rows[#rows]
	if last[1] ~= 22 or last[3] < 1 or last[3] > 4 then return nil end
	for i = 1, #rows - 1 do
		if rows[i][6] then return analyzeDag(rows, last) end
	end
	local steps = table.create(#rows - 1)
	local i = 1
	while i < #rows do
		local step = if i + 2 < #rows then fuseUpdate(rows[i], rows[i + 1], rows[i + 2]) else nil
		if step then
			i += 3
		else
			step = bind(rows[i])
			if not step then return nil end
			i += 1
		end
		steps[#steps + 1] = step
	end
	return {"line", steps, last[2], last[3]}
end
return {analyze = analyze}
