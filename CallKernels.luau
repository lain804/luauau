--!optimize 2

-- Match the guarded, single-self-call form where both arguments are numeric
-- and the recursive result is added to the first argument.
local function analyzeRecurrence(proto)
	local code = proto.code
	if proto.numparams ~= 2 or proto.usesVarargs or #code ~= 8 then
		return nil
	end
	local split, baseReturn, callee, step, scale, call, add, finish = table.unpack(code)
	local limit = split[5]
	if split[1] ~= 77 or split[2] ~= 1 or split[4] ~= true or split[6] ~= 3
		or type(limit) ~= "number" or limit % 1 ~= 0 or math.abs(limit) > 1048576
		or baseReturn[1] ~= 22 or baseReturn[2] ~= 2 or baseReturn[3] ~= 2
		or callee[1] ~= 9 or callee[2] < 3
		or (step[1] ~= 39 and step[1] ~= 40) or step[2] ~= callee[2] + 1 or step[3] ~= 1
		or scale[1] ~= 41 or scale[2] ~= callee[2] + 2 or scale[3] ~= 2
		or call[1] ~= 21 or call[2] ~= callee[2] or call[3] ~= 3 or call[4] ~= 2
		or add[1] ~= 33 or add[3] ~= 1 or add[4] ~= call[2]
		or finish[1] ~= 22 or finish[2] ~= add[2] or finish[3] ~= 2 then
		return nil
	end
	local increment = if step[1] == 39 then step[5] else -step[5]
	if increment == 0 or increment % 1 ~= 0 or math.abs(increment) > 1048576 then
		return nil
	end
	return {"recurrence", callee[3], limit, increment, scale[5]}
end

local arguments = {
	function(a) return a end,
	function(_, b) return b end,
	function(_, _, c) return c end,
	function(_, _, _, d) return d end,
}

local arithmetic = {
	[33] = function(a, b) return a + b end,
	[34] = function(a, b) return a - b end,
	[35] = function(a, b) return a * b end,
	[36] = function(a, b) return a / b end,
	[37] = function(a, b) return a % b end,
	[38] = function(a, b) return a ^ b end,
	[81] = function(a, b) return a // b end,
}

local function binary(getLeft, getRight, apply)
	if getLeft == arguments[1] and getRight == arguments[2] then
		return apply
	elseif getLeft == arguments[2] and getRight == arguments[3] then
		return function(_, b, c) return apply(b, c) end
	end
	return function(a, b, c, d)
		return apply(getLeft(a, b, c, d), getRight(a, b, c, d))
	end
end

local function literal(value)
	return function() return value end
end

local function analyzeExpressions(proto)
	local code = proto.code
	local count = #code
	local n = proto.numparams
	if n < 1 or n > 4 or count < 2 or count > 6 or proto.usesVarargs then return nil end
	local last = code[count]
	if last[1] ~= 22 or (last[3] < 2 or last[3] > 4) then return nil end
	local registers = {}
	for i = 1, n do registers[i] = arguments[i] end
	for i = 1, count - 1 do
		local row = code[i]
		local op, a, b, c, k = table.unpack(row, 1, 5)
		if (op >= 39 and op <= 44) or op == 82 then
			local left = registers[b]
			if left == nil or type(k) ~= "number" then return nil end
			local apply = arithmetic[if op == 82 then 81 else op - 6]
			registers[a] = function(x, y, z, w)
				return apply(left(x, y, z, w), k)
			end
		elseif arithmetic[op] then
			local left, right = registers[b], registers[c]
			if left == nil or right == nil then return nil end
			registers[a] = binary(left, right, arithmetic[op])
		elseif op == 5 and type(k) == "number" then
			registers[a] = literal(k)
		elseif op == 6 and registers[b] then
			registers[a] = registers[b]
		else
			return nil
		end
	end
	local start, results = last[2], last[3] - 1
	for i = start, start + results - 1 do
		if registers[i] == nil then return nil end
	end
	return {"expressions", n, results, registers[start], registers[start + 1], registers[start + 2]}
end

local function analyzeSingleton(proto)
	local n = proto.numparams
	if #proto.code ~= 2 or n < 1 or n > 4 or proto.usesVarargs then return nil end
	local operation, finish = proto.code[1], proto.code[2]
	local op, a, b, c, k = table.unpack(operation, 1, 5)
	if finish[1] ~= 22 or finish[2] ~= a or finish[3] ~= 2 then return nil end
	if arithmetic[op] then
		if b > n or c > n then return nil end
		return {"single", binary(arguments[b], arguments[c], arithmetic[op])}
	elseif (op >= 39 and op <= 44) or op == 82 then
		if b > n then return nil end
		local apply, get = arithmetic[if op == 82 then 81 else op - 6], arguments[b]
		return {"single", function(...) return apply(get(...), k) end}
	elseif op == 15 or op == 17 then
		if b > n then return nil end
		local key = if op == 15 then k else c
		if b == 1 then
			return {"single", function(a) return a[key] end}
		end
		local get = arguments[b]
		return {"single", function(a, b, c, d) return get(a, b, c, d)[key] end}
	elseif op == 13 then
		if b > n or c > n then return nil end
		local function index(t, k) return t[k] end
		return {"single", binary(arguments[b], arguments[c], index)}
	elseif op == 52 or op == 50 or op == 51 then
		if b > n then return nil end
		local get = arguments[b]
		if op == 50 then return {"single", function(a, b, c, d) return not get(a, b, c, d) end} end
		if op == 51 then return {"single", function(a, b, c, d) return -get(a, b, c, d) end} end
		return {"single", function(a, b, c, d) return #get(a, b, c, d) end}
	end
	return nil
end

local function analyze(proto)
	return analyzeRecurrence(proto) or analyzeSingleton(proto) or analyzeExpressions(proto)
end

return table.freeze({analyze = analyze})
