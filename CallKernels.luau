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

local forwardComparison = {
	[28] = function(a, b) return a <= b end,
	[29] = function(a, b) return a < b end,
	[31] = function(a, b) return not (a <= b) end,
	[32] = function(a, b) return not (a < b) end,
}

local function forwardTail(code, first, last, params)
	local args, call, finish = code[last - 2], code[last - 1], code[last]
	local callee = code[first]
	local base = callee[2]
	local prefix = last - first - 3
	if prefix < 0 or prefix > 2 or not base or base <= params
		or args[1] ~= 63 or args[2] ~= base + prefix + 1 or args[3] ~= 0
		or call[1] ~= 21 or call[2] ~= base or call[3] ~= 0 or call[4] ~= 0
		or finish[1] ~= 22 or finish[2] ~= base or finish[3] ~= 0 then
		return nil
	end
	local fromUpvalue, source = callee[1] == 9, callee[3]
	if not fromUpvalue and (callee[1] ~= 6 or source > params) then return nil end
	local input, transform, second
	if prefix >= 1 then
		local row = code[first + 1]
		local op = row[1]
		input = row[3]
		if row[2] ~= base + 1 or not input or input > params then return nil end
		if op == 51 then
			transform = function(x) return -x end
		elseif op == 39 or op == 40 then
			local k = row[5]
			transform = if op == 39 then function(x) return x + k end else function(x) return x - k end
		elseif op ~= 6 then
			return nil
		end
	end
	if prefix == 2 then
		local row = code[first + 2]
		if row[1] ~= 6 or row[2] ~= base + 2 or row[3] > params then return nil end
		second = row[3]
	end
	return {source, fromUpvalue, input, transform, second}
end

local function analyzeForward(proto)
	local code, params = proto.code, proto.numparams
	if not proto.usesVarargs or params < 1 or params > 3 or #code < 5 or #code > 15 then return nil end
	-- All temporaries are private and both paths end in an unmodified open return.
	local literal, branch = code[2], code[3]
	local compare = forwardComparison[branch[1]]
	if literal[1] == 5 and literal[2] > params and compare then
		local temp, left, right, dest = literal[2], branch[2], branch[3], branch[6]
		local literalFirst = left == temp and right <= params
		if (literalFirst or (right == temp and left <= params)) and dest >= 8 and dest <= #code - 3 then
			local fall = forwardTail(code, 4, dest - 1, params)
			local taken = forwardTail(code, dest, #code, params)
			if fall and taken then
				return {"forward", fall, taken, compare, if literalFirst then right else left, literal[5], literalFirst}
			end
		end
	end
	local tail = forwardTail(code, 2, #code, params)
	if tail then return {"forward", tail} end
	return nil
end

local function bindForward(plan, params, upvalues, live, returnIfAlive)
	local fall, taken, compare, test, literal, literalFirst = table.unpack(plan, 2, 7)
	local function run(a, b, c, ...)
		if not live[1] then return end
		local tail = fall
		if compare then
			local value = if test == 1 then a elseif test == 2 then b else c
			local jump
			if literalFirst then jump = compare(literal, value) else jump = compare(value, literal) end
			if not live[1] then return end
			if jump then tail = taken end
		end
		local source, input, transform, second = tail[1], tail[3], tail[4], tail[5]
		local callee
		if tail[2] then
			local cell = upvalues[source]
			callee = cell[1][cell[2]]
		else
			callee = if source == 1 then a elseif source == 2 then b else c
		end
		if not input then return returnIfAlive(callee(...)) end
		local x = if input == 1 then a elseif input == 2 then b else c
		if transform then
			x = transform(x)
			if not live[1] then return end
		end
		if second then
			local y = if second == 1 then a elseif second == 2 then b else c
			return returnIfAlive(callee(x, y, ...))
		end
		return returnIfAlive(callee(x, ...))
	end
	if params == 1 then
		return function(a, ...) return run(a, nil, nil, ...) end
	elseif params == 2 then
		return function(a, b, ...) return run(a, b, nil, ...) end
	end
	return run
end

local boundedVarargFrame = table.freeze({"bounded-vararg-frame"})

local function analyze(proto)
	if proto.usesVarargs then
		local forwarding = analyzeForward(proto)
		if forwarding then return forwarding end
		-- Small leaf frames can be recycled only when their register range is fixed.
		if proto.numparams < 1 or proto.numparams > 4 or #proto.children ~= 0 or proto.maxstacksize > 32 then
			return nil
		end
		for _, row in proto.code do
			local op = row[1]
			if (op == 21 and row[4] == 0) or (op == 63 and row[3] == 0) then return nil end
		end
		return boundedVarargFrame
	end
	return analyzeRecurrence(proto) or analyzeSingleton(proto) or analyzeExpressions(proto)
end

return table.freeze({analyze = analyze, bindForward = bindForward})
