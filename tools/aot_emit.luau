local Loader = require("../Loader")

local binary = {
	[33] = "+", [34] = "-", [35] = "*", [36] = "/", [37] = "%", [38] = "^", [81] = "//",
}

local function literal(value)
	assert(type(value) == "number" and math.abs(value) < math.huge, "literal is outside the numeric subset")
	local text = string.format("%.17g", value)
	local parsed = tonumber(text)
	assert(parsed == value and (value ~= 0 or 1 / value == 1 / parsed), "numeric literal failed to round-trip")
	return "(" .. text .. ")"
end

local function register(index)
	return "r" .. index
end

return function(bytes)
	local module = Loader.load(bytes)
	local proto = module.main
	-- shortcut: bound the guest register count, revisit with host local and stack-slot analysis.
	assert(#module.protos == 1 and proto.numparams == 0 and proto.maxstacksize <= 64, "unsupported prototype shape")
	local rows = proto.code
	local lines = {"return function(fallback, ...)"}
	local indent = "\t"
	local active = {}
	local induction = {}
	local registers = {}
	for i = 1, proto.maxstacksize do registers[i] = register(i) end
	if #registers > 0 then lines[#lines + 1] = indent .. "local " .. table.concat(registers, ", ") end

	local function emit(line)
		lines[#lines + 1] = indent .. line
	end

	local function lower(first, last, numbers)
		local function read(index)
			assert(numbers[index], "numeric register read before proven definition")
			return induction[index] or register(index)
		end
		local function destination(index)
			assert(not active[index], "unsupported write to a numeric loop control register")
			numbers[index] = true
			return register(index)
		end

		local pc = first
		while pc <= last do
			local row = rows[pc]
			local op, a, b, c, k, target = table.unpack(row, 1, 6)
			if op == 0 then
				-- The loader normalizes PREPVARARGS to NOP.
			elseif op == 5 then
				emit(destination(a) .. " = " .. literal(k))
			elseif op == 6 or op == 51 then
				local input = read(b)
				emit(destination(a) .. (if op == 51 then " = -" else " = ") .. input)
			elseif binary[op] then
				local left, right = read(b), read(c)
				emit(destination(a) .. " = " .. left .. " " .. binary[op] .. " " .. right)
			elseif (op >= 39 and op <= 44) or op == 82 then
				local left, right = read(b), literal(k)
				local operator = if op == 82 then "//" else binary[op - 6]
				emit(destination(a) .. " = " .. left .. " " .. operator .. " " .. right)
			elseif op == 63 and b ~= 0 then
				local names = {}
				for index = a, a + b - 2 do names[#names + 1] = destination(index) end
				if #names > 0 then
					emit(table.concat(names, ", ") .. " = ...")
					for _, name in names do
						emit('if type(' .. name .. ') ~= "number" then return fallback(...) end')
					end
				end
			elseif op == 56 then
				assert(target >= pc + 2 and target <= last + 1, "unsupported loop exit")
				local finish = rows[target - 1]
				assert(finish[1] == 57 and finish[2] == a and finish[6] == pc + 1, "unsupported loop shape")
				for index = a, a + 2 do assert(not active[index], "overlapping loop control registers") end
				local index, limit, step = read(a + 2), read(a), read(a + 1)
				local variable = "i" .. pc
				emit("if not numericBounds(" .. limit .. ", " .. step .. ", " .. index .. ") then return fallback(...) end")
				emit("for " .. variable .. " = " .. index .. ", " .. limit .. ", " .. step .. " do")
				indent ..= "\t"
				for slot = a, a + 2 do active[slot] = true end
				induction[a + 2] = variable
				lower(pc + 1, target - 2, table.clone(numbers))
				induction[a + 2] = nil
				for slot = a, a + 2 do active[slot] = nil end
				emit(index .. " = " .. variable .. " + " .. step)
				indent = string.sub(indent, 1, -2)
				emit("end")
				pc = target - 1
			elseif op == 22 and pc == #rows and b ~= 0 then
				local values = {}
				for index = a, a + b - 2 do values[#values + 1] = read(index) end
				emit(if #values > 0 then "return " .. table.concat(values, ", ") else "return")
			else
				error("unsupported opcode " .. Loader.opNames[proto.opcodes[pc] + 1] .. " at word " .. proto.wordpc[pc], 0)
			end
			pc += 1
		end
	end

	assert(rows[#rows][1] == 22, "unsupported function exit")
	lower(1, #rows, {})
	lines[#lines + 1] = "end"
	return table.concat(lines, "\n")
end
