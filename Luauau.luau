--!optimize 2
local Loader = require("./Loader")
local NumericLoops = require("./NumericLoops")
local CallKernels = require("./CallKernels")
local FunctionPlans = require("./FunctionPlans")
local create, move, pack, unpack, clone = table.create, table.move, table.pack, table.unpack, table.clone
local resume, yield = coroutine.resume, coroutine.yield
local concat = table.concat

local function joinStrings(registers, first, last)
	local length = 0
	for index = first, last do
		local value = registers[index]
		if type(value) ~= "string" then return nil end
		length += #value
	end
	if length <= 2^24 then
		if last - first == 7 then
			return registers[first] .. registers[first + 1] .. registers[first + 2] .. registers[first + 3]
				.. registers[first + 4] .. registers[first + 5] .. registers[first + 6] .. registers[last]
		end
		return concat(registers, "", first, last)
	end
	return nil
end

local function newsettings()
	return {
		errorHandling = false,
		generalizedIteration = true,
		reuseClosures = true,
		callHooks = {},
		extensions = {},
	}
end

local function checkSettings(options)
	if type(options) ~= "table" then return false, "expected a settings table" end
	for _, key in { "extensions", "callHooks", "staticEnvironment" } do
		local value = options[key]
		if value ~= nil and type(value) ~= "table" then return false, "invalid setting " .. key end
	end
	for _, key in { "vectorCtor", "decodeOp", "namecallHandler" } do
		local value = options[key]
		if value ~= nil and type(value) ~= "function" then return false, "invalid setting " .. key end
	end
	for _, key in { "errorHandling", "generalizedIteration", "reuseClosures", "useNativeNamecall", "useImportConstants" } do
		local value = options[key]
		if value ~= nil and type(value) ~= "boolean" then return false, "invalid setting " .. key end
	end
	local version = options.bytecodeVersion
	if version ~= nil and type(version) ~= "number" then
		return false, "invalid setting bytecodeVersion"
	end
	local vectorSize = options.vectorSize
	if vectorSize ~= nil and vectorSize ~= 3 and vectorSize ~= 4 then
		return false, "vectorSize must be 3 or 4"
	end
	local hooks = options.callHooks
	if hooks ~= nil then
		for _, key in { "stepHook", "interruptHook", "panicHook" } do
			local hook = hooks[key]
			if hook ~= nil and type(hook) ~= "function" then return false, "invalid hook " .. key end
		end
	end
	if options.useNativeNamecall and options.namecallHandler == nil then
		return false, "namecallHandler is required"
	end
	return true
end

local function validatesettings(options)
	local ok, message = checkSettings(options)
	if not ok then error(message) end
end

local EMPTY = table.freeze({})
local preparedModules = setmetatable({}, {__mode = "k"})
local loadedRuns = setmetatable({}, {__mode = "k"})
local frames = setmetatable({}, {__mode = "kv"})
local hostGetfenv, hostSetfenv = getfenv, setfenv

local function resolveFrame(target: number)
	local remaining = target
	local level = 3
	while true do
		local fn = debug.info(level, "f")
		if fn == nil then return nil end
		local frame = frames[fn]
		if frame then
			remaining -= 1
			if remaining == 0 then return frame, fn end
		end
		level += 1
	end
end

local function guestGetfenv(target: any)
	if type(target) == "function" then
		local frame = frames[target]
		return if frame then frame.env else hostGetfenv(target)
	end
	target = if target == nil then 1 else target
	if type(target) ~= "number" or target < 0 or target % 1 ~= 0 then error("invalid stack level") end
	local frame = resolveFrame(if target == 0 then 1 else target)
	if not frame then error("invalid stack level") end
	return if target == 0 then frame.threadEnvironment() else frame.env
end

local function guestSetfenv(target, env)
	if type(env) ~= "table" then error("environment must be a table") end
	local frame, fn
	if type(target) == "function" then
		frame, fn = frames[target], target
		if not frame then return hostSetfenv(target, env) end
	else
		if type(target) ~= "number" or target < 0 or target % 1 ~= 0 then error("invalid stack level") end
		frame, fn = resolveFrame(if target == 0 then 1 else target)
		if not frame then error("invalid stack level") end
		if target == 0 then
			frame.threadEnvironment(env)
			return
		end
	end
	frame.env = env
	return fn
end

local function usesEnvironments(proto)
	for _, ins in proto.code do
		local op, key = ins[1], ins[5]
		if (op == 7 or op == 12) and ins[7] == nil and (key == "getfenv" or key == "setfenv") then
			return true
		end
	end
	return false
end
-- Follow a straight-line suffix until the old value is first read or definitely overwritten.
local function discardedBeforeRead(code, pc, register)
	for i = pc, math.min(#code, pc + 12) do
		local ins = code[i]
		local op, a, b, c = ins[1], ins[2], ins[3], ins[4]
		if op == 0 then
			continue
		elseif op == 5 or op == 7 or op == 9 or op == 12 then
			if a == register then return true end
		elseif op == 6 or op == 15 or op == 17 or (op >= 39 and op <= 44) then
			if b == register then return false end
			if a == register then return true end
		elseif op == 13 or (op >= 33 and op <= 38) then
			if b == register or c == register then return false end
			if a == register then return true end
		elseif op == 21 and b > 0 and c > 0 then
			if register >= a and register < a + b then return false end
			if register >= a and register < a + c - 1 then return true end
		elseif op == 22 and b > 0 then
			return register < a or register >= a + b - 1
		else
			return false
		end
	end
	return false
end

local function fuseInstructions(proto)
	local code = proto.code
	local fused
	for pc, ins in code do
		local cursor = pc
		local op = ins[1]
		if op == 6 then
			local second, third = code[pc + 1], code[pc + 2]
			if second and third and second[1] == 6 and third[1] == 6
				and second[2] == ins[2] + 1 and third[2] == ins[2] + 2
				and second[3] == ins[3] + 1 and third[3] == ins[3] + 2
				-- Multiple assignment snapshots all sources. Forward overlap needs sequential MOVEs.
				and (ins[2] <= ins[3] or ins[2] >= ins[3] + 3) then
				if not fused then fused = clone(code) end
				fused[pc] = table.freeze({-6, ins[2], ins[3]})
			end
			continue
		end
		if op == 13 then
			local sum, store = code[pc + 1], code[pc + 2]
			if sum and store and sum[1] == 33 and sum[3] == ins[2]
				and store[1] == 14 and store[2] == sum[2] and store[3] == ins[3] and store[4] == ins[4] then
				if not fused then fused = clone(code) end
				fused[pc] = table.freeze({-3, ins[2], ins[3], ins[4], sum[2], sum[4]})
			end
			continue
		elseif op == 43 then
			local test = code[pc + 1]
			if test and test[1] == 77 and test[2] == ins[2] then
				if not fused then fused = clone(code) end
				fused[pc] = table.freeze({-4, ins[2], ins[3], test[4], ins[5], test[6], test[5]})
			end
			continue
		elseif op == 12 then
			local move, call = code[pc + 1], code[pc + 2]
			if move and move[1] == 6 and move[2] == ins[2] + 1
				and call and call[1] == 21 and call[2] == ins[2] and call[3] == 2 and call[4] == 2 then
				if not fused then fused = clone(code) end
				fused[pc] = table.freeze({-5, ins[2], move[3], nil, ins[5], nil, ins[7], ins[8]})
				continue
			end
		elseif op == 0 then
			local original = proto.opcodes[pc]
			if original ~= 60 and original ~= 73 and original ~= 74 and original ~= 75 then continue end
			cursor += 1
			while cursor <= pc + 3 and code[cursor][1] == 6 do
				cursor += 1
			end
		else
			continue
		end
		-- Keep the original rows at alternate entries to fused sequences.
		local import, call = code[cursor], code[cursor + 1]
		if import and import[1] == 12 and call and call[1] == 21 and call[2] == import[2]
			and call[3] >= 1 and call[3] <= 4 and (call[4] == 1 or call[4] == 2) then
			if fused == nil then fused = clone(code) end
			local plan = {-2, call[2], call[3], call[4], import[5], cursor + 2, import[7], import[8]}
			for j = pc + 1, cursor - 1 do
				local assignment = code[j]
				local field = 9 + (j - pc - 1) * 2
				plan[field], plan[field + 1] = assignment[2], assignment[3]
			end
			if call[3] == 3 and cursor > pc + 1 then
				local callee = call[2]
				local x, y = callee + 1, callee + 2
				local sourceX, sourceY = x, y
				local deadMoves = true
				for j = pc + 1, cursor - 1 do
					local assignment = code[j]
					local destination, source = assignment[2], assignment[3]
					if (destination ~= x and destination ~= y) or not discardedBeforeRead(code, cursor + 2, destination) then
						deadMoves = false
						break
					end
					if source == x then source = sourceX elseif source == y then source = sourceY end
					if destination == x then sourceX = source else sourceY = source end
				end
				if deadMoves then
					plan[15], plan[16] = sourceX, sourceY
				end
			end
			fused[pc] = table.freeze(plan)
		end
	end
	return if fused then table.freeze(fused) else nil
end

local function prepare(module)
	local virtualEnvironments = false
	for _, proto in module.protos do
		if usesEnvironments(proto) then
			virtualEnvironments = true
			break
		end
	end
	local loops = {}
	local calls = if virtualEnvironments then EMPTY else {}
	local instructions = if virtualEnvironments then EMPTY else {}
	for _, proto in module.protos do
		loops[proto] = NumericLoops.analyze(proto)
		if not virtualEnvironments then
			calls[proto] = CallKernels.analyze(proto) or FunctionPlans.analyze(proto)
			instructions[proto] = fuseInstructions(proto)
		end
	end
	return loops, calls, instructions, virtualEnvironments
end

local function deserialize(bytecode, options)
	if options == nil then
		options = EMPTY
	elseif _G.LUAUAU_DEBUG ~= false then
		assert(checkSettings(options))
	end
	local module = Loader.load(bytecode, options)
	preparedModules[module] = {prepare(module)}
	return module
end

local function fromArguments(f, registers, a, b, top)
	if b == 2 then
		return f(registers[a + 1])
	elseif b == 3 then
		return f(registers[a + 1], registers[a + 2])
	elseif b == 1 then
		return f()
	elseif b == 4 then
		return f(registers[a + 1], registers[a + 2], registers[a + 3])
	end
	return f(unpack(registers, a + 1, if b == 0 then top else a + b - 1))
end

-- A closed cell stores its value in its own third slot.
local function closeCells(open, first)
	for register, cell in open do
		if register >= first then
			cell[3], cell[1], cell[2] = cell[1][register], cell, 3
			open[register] = nil
		end
	end
end

local function forNumber(value, part)
	local number = tonumber(value)
	if number == nil then
		error("invalid 'for' " .. part .. " (number expected)", 0)
	end
	return number
end

local ITERATION_RESULT = table.freeze({})
local ITERATION_BOUNDARY = table.freeze({-1})

-- A protected host loop runs one guest body at a time up to this boundary.
local function iterationCode(code, first, finish)
	return setmetatable({}, {
		__index = function(rows, pc)
			local row = if pc >= first and pc < finish then code[pc] else ITERATION_BOUNDARY
			rows[pc] = row
			return row
		end,
	})
end
local function generalizedNext(thread, count)
	local args = EMPTY
	while true do
		local results = pack(resume(thread, unpack(args, 1, args.n or 0)))
		if not results[1] then
			error(results[2], 0)
		end
		if results[2] == ITERATION_RESULT then
			return unpack(results[3], 1, count)
		elseif coroutine.status(thread) == "dead" then
			return nil
		end
		args = pack(yield(unpack(results, 2, results.n)))
	end
end

-- The host loop handles __iter, __call, and protected metatables.
local function generalizedIterator(iterator, state, control, visit)
	for v1, v2, v3, v4, v5, v6, v7, v8, v9, v10, v11, v12, v13, v14, v15, v16, v17, v18, v19, v20, v21, v22, v23, v24, v25, v26, v27, v28, v29, v30, v31, v32, v33, v34, v35, v36, v37, v38, v39, v40, v41, v42, v43, v44, v45, v46, v47, v48, v49, v50, v51, v52, v53, v54, v55, v56, v57, v58, v59, v60, v61, v62, v63, v64, v65, v66, v67, v68, v69, v70, v71, v72, v73, v74, v75, v76, v77, v78, v79, v80, v81, v82, v83, v84, v85, v86, v87, v88, v89, v90, v91, v92, v93, v94, v95, v96, v97, v98, v99, v100, v101, v102, v103, v104, v105, v106, v107, v108, v109, v110, v111, v112, v113, v114, v115, v116, v117, v118, v119, v120, v121, v122, v123, v124, v125, v126, v127, v128, v129, v130, v131, v132, v133, v134, v135, v136, v137, v138, v139, v140, v141, v142, v143, v144, v145, v146, v147, v148, v149, v150, v151, v152, v153, v154, v155, v156, v157, v158, v159, v160, v161, v162, v163, v164, v165, v166, v167, v168, v169, v170, v171, v172, v173, v174, v175, v176, v177, v178, v179, v180, v181, v182, v183, v184, v185, v186, v187, v188, v189, v190, v191, v192, v193, v194, v195 in iterator, state, control do
		if visit({v1, v2, v3, v4, v5, v6, v7, v8, v9, v10, v11, v12, v13, v14, v15, v16, v17, v18, v19, v20, v21, v22, v23, v24, v25, v26, v27, v28, v29, v30, v31, v32, v33, v34, v35, v36, v37, v38, v39, v40, v41, v42, v43, v44, v45, v46, v47, v48, v49, v50, v51, v52, v53, v54, v55, v56, v57, v58, v59, v60, v61, v62, v63, v64, v65, v66, v67, v68, v69, v70, v71, v72, v73, v74, v75, v76, v77, v78, v79, v80, v81, v82, v83, v84, v85, v86, v87, v88, v89, v90, v91, v92, v93, v94, v95, v96, v97, v98, v99, v100, v101, v102, v103, v104, v105, v106, v107, v108, v109, v110, v111, v112, v113, v114, v115, v116, v117, v118, v119, v120, v121, v122, v123, v124, v125, v126, v127, v128, v129, v130, v131, v132, v133, v134, v135, v136, v137, v138, v139, v140, v141, v142, v143, v144, v145, v146, v147, v148, v149, v150, v151, v152, v153, v154, v155, v156, v157, v158, v159, v160, v161, v162, v163, v164, v165, v166, v167, v168, v169, v170, v171, v172, v173, v174, v175, v176, v177, v178, v179, v180, v181, v182, v183, v184, v185, v186, v187, v188, v189, v190, v191, v192, v193, v194, v195}) then return end
	end
end

local function iterateFew(iterator, state, control, visit)
	for a, b, c, d in iterator, state, control do
		if visit(nil, a, b, c, d) then return end
	end
end

local function prepareGeneric(registers, a, iterator, count, sameThread)
	local kind = type(iterator)
	local meta = getmetatable(iterator)
	if kind == "table" and meta == nil then
		registers[a], registers[a + 1], registers[a + 2] = next, iterator, nil
		return false
	end
	if kind == "table" and type(meta) == "table" and pcall(setmetatable, iterator, meta) then
		local iter = rawget(meta, "__iter")
		if iter ~= nil then
			local nextValue, state, control = iter(iterator)
			if nextValue == nil then error("attempt to call a nil value", 0) end
			registers[a], registers[a + 1], registers[a + 2] = nextValue, state, control
		elseif rawget(meta, "__call") == nil then
			registers[a], registers[a + 1], registers[a + 2] = next, iterator, nil
		end
		return false
	end
	if kind ~= "table" and kind ~= "userdata" then
		error("attempt to iterate over a " .. typeof(iterator) .. " value", 0)
	end
	if sameThread then return true end
	local state, control = registers[a + 1], registers[a + 2]
	local thread = coroutine.create(function()
		generalizedIterator(iterator, state, control, function(values)
			yield(ITERATION_RESULT, values)
		end)
	end)
	registers[a], registers[a + 1], registers[a + 2] = function()
		return generalizedNext(thread, count)
	end, nil, nil
	return false
end

local function emptyTableShape(arraySize, capacity)
	local shape = create(arraySize)
	-- Luau retains the hash allocation when clearing a table.
	for i = 1, math.floor(capacity * 0.5) + 1 do
		shape[tostring(i)] = true
	end
	table.clear(shape)
	return shape
end

local function updateHookRecord(record, proto, pc, top)
	record.pc = proto.wordpc[pc]
	record.top = top - 1
	record.name = Loader.opNames[proto.opcodes[pc] + 1]
end

local function load(module, environment, options)
	local prepared = preparedModules[module]
	if not prepared then error("expected a module returned by deserialize") end
	if options == nil then
		options = EMPTY
	elseif _G.LUAUAU_DEBUG ~= false then
		assert(checkSettings(options))
	elseif type(options) ~= "table" then
		error("expected a settings table")
	end
	local version = options.bytecodeVersion
	if version ~= nil and version ~= module.version then
		error("bytecode version does not match settings")
	end
	local env = environment
	if env == nil then
		env = setmetatable({}, {__index = hostGetfenv(0)})
		env._G = env
	elseif type(env) ~= "table" then
		error("expected an environment table")
	end
	local extensions = options.extensions or EMPTY
	local hooks = options.callHooks or EMPTY
	local interruptHook = hooks.interruptHook
	local stepHook, panicHook
	local trace = interruptHook
	if _G.LUAUAU_DEBUG ~= false then
		stepHook, panicHook = hooks.stepHook, hooks.panicHook
		trace = options.errorHandling or stepHook or interruptHook or panicHook
	elseif options.errorHandling or hooks.stepHook or hooks.panicHook then
		error("stepHook, panicHook, and errorHandling require a debug build")
	end
	local staticImports = if options.useImportConstants then options.staticEnvironment or EMPTY else nil
	local loopPlans = if trace then EMPTY else prepared[1]
	local callPlans = if trace then EMPTY else prepared[2]
	local instructionPlans = if trace or staticImports then EMPTY else prepared[3]
	local virtualEnvironments = prepared[4]
	local threadEnvironments = if virtualEnvironments then setmetatable({}, {__mode = "k"}) else nil
	local function threadEnvironment(replacement)
		local thread = coroutine.running()
		if replacement ~= nil then
			threadEnvironments[thread] = replacement
		end
		return threadEnvironments[thread] or env
	end
	local nativeNamecall
	if options.useNativeNamecall then
		nativeNamecall = options.namecallHandler
		if type(nativeNamecall) ~= "function" then error("namecallHandler is required") end
	end
	local generalized = options.generalizedIteration ~= false
	local reuseClosures = options.reuseClosures ~= false
	local importCache = if staticImports then {} else nil
	local tableShapes, closureCache = {}, {}
	local alive = true
	local lineState
	local registerPool
	local wrap

	local function returnIfAlive(...)
		if alive then return ... end
		return
	end

	local function interrupt(registers, record, proto, upvalues, pc, top)
		if _G.LUAUAU_DEBUG == false then updateHookRecord(record, proto, pc, top) end
		interruptHook(registers, record, proto, module, upvalues)
	end

	local function execute(proto, upvalues, registers, passed, debugging, frame, iteration, ...)
		local code, loops = instructionPlans[proto] or proto.code, loopPlans[proto]
		local pc, top = if not debugging and proto.isvararg then 2 else 1, proto.maxstacksize
		local open
		if iteration then
			code, pc, top, open = iteration[1], iteration[2], iteration[3], iteration[4]
		end
		while alive do
			local ins = code[pc]
			local op, a = ins[1], ins[2]
			if _G.LUAUAU_DEBUG ~= false and debugging then
				updateHookRecord(debugging, proto, pc, top)
				if stepHook then
					stepHook(registers, debugging, proto, module, upvalues)
					if not alive then break end
				end
			end
			pc += 1

			if op < 33 then
				if op < 16 then
					if op < 10 then
						if op == 9 then -- GETUPVAL
							local cell = upvalues[ins[3]]
							registers[a] = cell[1][cell[2]]
						elseif op == 6 then -- MOVE
							registers[a] = registers[ins[3]]
						elseif op == 5 then -- LOADK
							registers[a] = ins[5]
						elseif op == 0 then -- NOP
						elseif op == 3 then -- LOADB with skip
							registers[a] = ins[5]
							pc = ins[6]
						elseif op == 7 then -- GETGLOBAL
							local key = ins[5]
							local value = extensions[key]
							if value == nil then value = (if frame then frame.env else env)[key] end
							if frame and key == "getfenv" and value == hostGetfenv then
								value = guestGetfenv
							elseif frame and key == "setfenv" and value == hostSetfenv then
								value = guestSetfenv
							end
							registers[a] = value
						elseif op == -2 then -- Import and fixed call
							local direct = if not open then ins[15] else nil
							if not direct then
								local d1, d2, d3 = ins[9], ins[11], ins[13]
								if d1 then registers[d1] = registers[ins[10]] end
								if d2 then registers[d2] = registers[ins[12]] end
								if d3 then registers[d3] = registers[ins[14]] end
							end
							local key, member, field = ins[5], ins[7], ins[8]
							local f = extensions[key]
							if f == nil then f = env[key] end
							if member ~= nil then f = f[member] end
							if field ~= nil then f = f[field] end
							if direct then
								if not alive then break end
								local arg1, arg2 = registers[direct], registers[ins[16]]
								if ins[4] == 2 then
									registers[a] = f(arg1, arg2)
								else
									registers[a] = f
									f(arg1, arg2)
								end
								pc = ins[6]
								continue
							end
							registers[a] = f
							if not alive then break end
							local b, c = ins[3], ins[4]
							if c == 2 then
								if b == 3 then
									registers[a] = f(registers[a + 1], registers[a + 2])
								elseif b == 2 then
									registers[a] = f(registers[a + 1])
								elseif b == 4 then
									registers[a] = f(registers[a + 1], registers[a + 2], registers[a + 3])
								else
									registers[a] = f()
								end
							else
								if b == 3 then
									f(registers[a + 1], registers[a + 2])
								elseif b == 2 then
									f(registers[a + 1])
								elseif b == 4 then
									f(registers[a + 1], registers[a + 2], registers[a + 3])
								else
									f()
								end
							end
							pc = ins[6]
						elseif op == -3 then -- GETTABLE; ADD; SETTABLE
							local object, key, result, right = ins[3], ins[4], ins[5], ins[6]
							registers[a] = registers[object][registers[key]]
							if not alive then break end
							registers[result] = registers[a] + registers[right]
							if not alive then break end
							registers[object][registers[key]] = registers[result]
							pc += 2
						elseif op == -4 then -- MODK; JUMPXEQK
							local value = registers[ins[3]] % ins[5]
							registers[a] = value
							if not alive then break end
							if (value == ins[7]) ~= ins[4] then pc = ins[6] else pc += 1 end
						elseif op == -5 then -- GETIMPORT; MOVE; CALL
							local key, member, field = ins[5], ins[7], ins[8]
							local f = extensions[key]
							if f == nil then f = env[key] end
							if member ~= nil then f = f[member] end
							if field ~= nil then f = f[field] end
							registers[a] = f
							if not alive then break end
							local argument = registers[ins[3]]
							registers[a + 1] = argument
							registers[a] = f(argument)
							pc += 2
						elseif op == -6 then -- Three adjacent moves
							local b = ins[3]
							registers[a], registers[a + 1], registers[a + 2] = registers[b], registers[b + 1], registers[b + 2]
							pc += 2
						elseif op == -1 then -- Protected iterator continuation
							iteration[3], iteration[4], iteration[5] = top, open, pc - 1
							return ITERATION_BOUNDARY
						else -- SETGLOBAL
							(if frame then frame.env else env)[ins[5]] = registers[a]
						end
					else
						if op == 15 then -- GETTABLEKS
							registers[a] = registers[ins[3]][ins[5]]
						elseif op == 13 then -- GETTABLE
							registers[a] = registers[ins[3]][registers[ins[4]]]
						elseif op == 10 then -- SETUPVAL
							local cell = upvalues[ins[3]]
							cell[1][cell[2]] = registers[a]
						elseif op == 12 then -- GETIMPORT
							local key, key1, key2 = ins[5], ins[7], ins[8]
							local cached = if importCache then importCache[ins] else nil
							local value
							if cached then
								value = cached[1]
							elseif staticImports then
								value = staticImports[key]
								if key1 ~= nil and value ~= nil then value = value[key1] end
								if key2 ~= nil and value ~= nil then value = value[key2] end
								importCache[ins] = {value}
							else
								value = extensions[key]
								if value == nil then value = (if frame then frame.env else env)[key] end
								if key1 ~= nil then value = value[key1] end
								if key2 ~= nil then value = value[key2] end
							end
							if frame and key1 == nil then
								if key == "getfenv" and value == hostGetfenv then
									value = guestGetfenv
								elseif key == "setfenv" and value == hostSetfenv then
									value = guestSetfenv
								end
							end
							registers[a] = value
						elseif op == 14 then -- SETTABLE
							registers[ins[3]][registers[ins[4]]] = registers[a]
						else -- CLOSEUPVALS
							if open then closeCells(open, a) end
						end
					end
				else
					if op < 23 then
						if op == 22 then -- RETURN
							if interruptHook then interrupt(registers, debugging, proto, upvalues, pc - 1, top) end
							if open then closeCells(open, 1) end
							if not alive then return end
							local b = ins[3]
							if b == 2 then
								return registers[a]
							elseif b == 1 then
								return
							elseif b == 3 then
								return registers[a], registers[a + 1]
							elseif b == 4 then
								return registers[a], registers[a + 1], registers[a + 2]
							end
							return unpack(registers, a, if b == 0 then top else a + b - 2)
						elseif op == 21 then -- CALL
							if interruptHook then
								interrupt(registers, debugging, proto, upvalues, pc - 1, top)
								if not alive then break end
							end
							local f, b, c = registers[a], ins[3], ins[4]
							if c == 2 then
								if b == 2 then
									registers[a] = f(registers[a + 1])
								elseif b == 3 then
									registers[a] = f(registers[a + 1], registers[a + 2])
								elseif b == 1 then
									registers[a] = f()
								elseif b == 4 then
									registers[a] = f(registers[a + 1], registers[a + 2], registers[a + 3])
								else
									registers[a] = f(unpack(registers, a + 1, if b == 0 then top else a + b - 1))
								end
							elseif c == 1 then
								if b == 2 then
									f(registers[a + 1])
								elseif b == 3 then
									f(registers[a + 1], registers[a + 2])
								elseif b == 1 then
									f()
								elseif b == 4 then
									f(registers[a + 1], registers[a + 2], registers[a + 3])
								else
									f(unpack(registers, a + 1, if b == 0 then top else a + b - 1))
								end
							elseif c == 3 then
								registers[a], registers[a + 1] = fromArguments(f, registers, a, b, top)
							elseif c == 4 then
								registers[a], registers[a + 1], registers[a + 2] = fromArguments(f, registers, a, b, top)
							else
								-- Open captures can observe writes to the result registers.
								if c == 0 and not debugging and open == nil then
									local finish = code[pc]
									if finish[1] == 22 and finish[2] == a and finish[3] == 0 then
										return returnIfAlive(fromArguments(f, registers, a, b, top))
									end
								end
								local values = pack(fromArguments(f, registers, a, b, top))
								if c == 0 then
									top = a + values.n - 1
									move(values, 1, values.n, a, registers)
								else
									move(values, 1, c - 1, a, registers)
								end
							end
						elseif op == 16 then -- SETTABLEKS
							registers[ins[3]][ins[5]] = registers[a]
						elseif op == 17 then -- GETTABLEN
							registers[a] = registers[ins[3]][ins[4]]
						elseif op == 20 then -- NAMECALL
							local receiver, key = registers[ins[3]], ins[5]
							registers[a + 1] = receiver
							if nativeNamecall then
								local call = code[pc]
								local b, c = call[3], call[4]
								local result = pack(nativeNamecall(key, unpack(registers, a + 1, if b == 0 then top else a + b - 1)))
								if result[1] == true then
									if c == 0 then
										top = a + result.n - 2
										move(result, 2, result.n, a, registers)
									else
										move(result, 2, c, a, registers)
									end
									pc += 1
									continue
								end
							end
							local method = receiver[key]
							if method == nil then error(string.format("attempt to call missing method '%s' of %s", tostring(key), typeof(receiver)), 0) end
							registers[a] = method
						elseif op == 19 then -- NEWCLOSURE / DUPCLOSURE
							local child, captures = ins[5], ins[7]
							local key = ins[8]
							local closureEnvironment = if frame then frame.env else env
							local canReuse = key ~= nil and reuseClosures and closureEnvironment == env
							local cached = if canReuse then closureCache[key] else nil
							if cached and frame and frames[cached[1]].env ~= env then
								canReuse, cached = false, nil
							end
							local match = cached ~= nil
							if match then
								registers[a] = cached[1]
								local captured = cached[2]
								for i = 1, child.nups do
									local capture, cell = captures[i], captured[i]
									if capture[1] == 0 then
										if not rawequal(cell[1][cell[2]], registers[capture[2]]) then
											match = false
											break
										end
									elseif not rawequal(cell, upvalues[capture[2]]) then
										match = false
										break
									end
								end
							end
							if not match then
								local captured = if child.nups == 0 then EMPTY else create(child.nups)
								local fn = wrap(child, captured, closureEnvironment)
								registers[a] = fn
								for i = 1, child.nups do
									local capture = captures[i]
									local kind, source = capture[1], capture[2]
									local cell
									if kind == 0 then
										cell = {nil, 3, registers[source]}
										cell[1] = cell
									elseif kind == 1 then
										if not open then open = {} end
										cell = open[source]
										if not cell then
											cell = {registers, source}
											open[source] = cell
										end
									else
										cell = upvalues[source]
									end
									captured[i] = cell
								end
								if canReuse and cached == nil then
									closureCache[key] = {fn, captured}
								end
							end
						else -- SETTABLEN
							registers[ins[3]][ins[4]] = registers[a]
						end
					else
						if op < 29 then
							if op == 28 then -- JUMPIFLE
								if registers[a] <= registers[ins[3]] then pc = ins[6] end
							elseif op == 24 then -- JUMPBACK / JUMPX
								if interruptHook then interrupt(registers, debugging, proto, upvalues, pc - 1, top) end
								pc = ins[6]
							elseif op == 23 then -- JUMP
								pc = ins[6]
							elseif op == 25 then -- JUMPIF
								if registers[a] then pc = ins[6] end
							elseif op == 26 then -- JUMPIFNOT
								if not registers[a] then pc = ins[6] end
							else -- JUMPIFEQ
								if registers[a] == registers[ins[3]] then pc = ins[6] end
							end
						else
							if op == 29 then -- JUMPIFLT
								if registers[a] < registers[ins[3]] then pc = ins[6] end
							elseif op == 32 then -- JUMPIFNOTLT
								if not (registers[a] < registers[ins[3]]) then pc = ins[6] end
							elseif op == 30 then -- JUMPIFNOTEQ
								if registers[a] ~= registers[ins[3]] then pc = ins[6] end
							else -- JUMPIFNOTLE
								if not (registers[a] <= registers[ins[3]]) then pc = ins[6] end
							end
						end
					end
				end
			else
				if op < 44 then
					if op == 33 then -- ADD
						registers[a] = registers[ins[3]] + registers[ins[4]]
					elseif op == 39 then -- ADDK
						registers[a] = registers[ins[3]] + ins[5]
					elseif op == 43 then -- MODK
						registers[a] = registers[ins[3]] % ins[5]
					elseif op == 41 then -- MULK
						registers[a] = registers[ins[3]] * ins[5]
					elseif op == 40 then -- SUBK
						registers[a] = registers[ins[3]] - ins[5]
					elseif op == 34 then -- SUB
						registers[a] = registers[ins[3]] - registers[ins[4]]
					elseif op == 35 then -- MUL
						registers[a] = registers[ins[3]] * registers[ins[4]]
					elseif op == 37 then -- MOD
						registers[a] = registers[ins[3]] % registers[ins[4]]
					elseif op == 36 then -- DIV
						registers[a] = registers[ins[3]] / registers[ins[4]]
					elseif op == 38 then -- POW
						registers[a] = registers[ins[3]] ^ registers[ins[4]]
					else -- DIVK
						registers[a] = registers[ins[3]] / ins[5]
					end
				else
					if op < 57 then
						if op < 49 then
							if op == 48 then -- ORK
								registers[a] = registers[ins[3]] or ins[5]
							elseif op == 44 then -- POWK
								registers[a] = registers[ins[3]] ^ ins[5]
							elseif op == 45 then -- AND
								registers[a] = registers[ins[3]] and registers[ins[4]]
							elseif op == 46 then -- OR
								registers[a] = registers[ins[3]] or registers[ins[4]]
							else -- ANDK
								registers[a] = registers[ins[3]] and ins[5]
							end
						else
							if op < 53 then
								if op == 52 then -- LENGTH
									registers[a] = #registers[ins[3]]
								elseif op == 49 then -- CONCAT
									local b, c = ins[3], ins[4]
									local result = registers[c]
									-- shortcut: batch longer strings, revisit with short-string measurements.
									if not debugging and c - b >= 4 and type(result) == "string" and #result >= 64 then
										local joined = joinStrings(registers, b, c)
										if joined then
											registers[a] = joined
											continue
										end
									end
									for i = c - 1, b, -1 do result = registers[i] .. result end
									registers[a] = result
								elseif op == 50 then -- NOT
									registers[a] = not registers[ins[3]]
								else -- MINUS
									registers[a] = -registers[ins[3]]
								end
							else
								if op == 54 then -- DUPTABLE
									registers[a] = clone(ins[5])
								elseif op == 53 then -- NEWTABLE
									local capacity = ins[5]
									if capacity == nil then
										registers[a] = create(ins[3])
									else
										local shape = tableShapes[ins]
										if shape == nil then
											shape = emptyTableShape(ins[3], capacity)
											tableShapes[ins] = shape
										end
										registers[a] = clone(shape)
									end
								elseif op == 56 then -- FORNPREP
									local kernel = if loops then loops[pc] else nil
									if kernel and kernel(registers) then
										pc = ins[6]
										continue
									end
									local limit, step, index = registers[a], registers[a + 1], registers[a + 2]
									if type(limit) ~= "number" then
										limit = forNumber(limit, "limit")
										registers[a] = limit
									end
									if type(step) ~= "number" then
										step = forNumber(step, "step")
										registers[a + 1] = step
									end
									if type(index) ~= "number" then
										index = forNumber(index, "index")
										registers[a + 2] = index
									end
									if not (if step > 0 then index <= limit else limit <= index) then pc = ins[6] end
								else -- SETLIST
									local b, c = ins[3], ins[4]
									move(registers, b, if c == 0 then top else b + c - 2, ins[5], registers[a])
								end
							end
						end
					else
						if op < 72 then
							if op == 57 then -- FORNLOOP
								if interruptHook then
									interrupt(registers, debugging, proto, upvalues, pc - 1, top)
									if not alive then break end
								end
								local step, limit = registers[a + 1], registers[a]
								local index = registers[a + 2] + step
								registers[a + 2] = index
								if (if step > 0 then index <= limit else limit <= index) then pc = ins[6] end
							elseif op == 58 then -- FORGLOOP
								if interruptHook then
									interrupt(registers, debugging, proto, upvalues, pc - 1, top)
									if not alive then break end
								end
								local it, state, control = registers[a], registers[a + 1], registers[a + 2]
								local count, first = ins[3], a + 3
								if count == 2 then
									registers[first], registers[first + 1] = it(state, control)
								elseif count == 1 then
									registers[first] = it(state, control)
								else
									local values = pack(it(state, control))
									move(values, 1, count, first, registers)
								end
								local key = registers[first]
								registers[a + 2] = key
								if key ~= nil then pc = ins[6] end
							elseif op == 63 then -- GETVARARGS
								local b = ins[3]
								-- A missing table means the trailing arguments are still in host `...`.
								if b == 0 then
									if not debugging and open == nil then
										local consumer = code[pc]
										local base = consumer[2]
										if consumer[1] == 21 and consumer[3] == 0 and consumer[4] == 0 then
											local finish = code[pc + 1]
											if finish[1] == 22 and finish[2] == base and finish[3] == 0 then
												local f = registers[base]
												local prefix = a - base - 1
												if not passed then
													if prefix == 0 then
														return returnIfAlive(f(...))
													elseif prefix == 1 then
														return returnIfAlive(f(registers[a - 1], ...))
													elseif prefix == 2 then
														return returnIfAlive(f(registers[a - 2], registers[a - 1], ...))
													elseif prefix == 3 then
														return returnIfAlive(f(registers[a - 3], registers[a - 2], registers[a - 1], ...))
													end
												end
												if passed and prefix <= 3 then
													local first = passed.first or proto.numparams + 1
													if prefix == 0 then
														return returnIfAlive(f(unpack(passed, first, passed.n)))
													elseif prefix == 1 then
														return returnIfAlive(f(registers[a - 1], unpack(passed, first, passed.n)))
													elseif prefix == 2 then
														return returnIfAlive(f(registers[a - 2], registers[a - 1], unpack(passed, first, passed.n)))
													else
														return returnIfAlive(f(registers[a - 3], registers[a - 2], registers[a - 1], unpack(passed, first, passed.n)))
													end
												end
											end
										elseif consumer[1] == 22 and consumer[3] == 0 then
											local prefix = a - base
											if prefix <= 1 then
												if not passed then
													if prefix == 0 then return ... end
													return registers[a - 1], ...
												end
												local first = passed.first or proto.numparams + 1
												if prefix == 0 then return unpack(passed, first, passed.n) end
												return registers[a - 1], unpack(passed, first, passed.n)
											end
										end
									end
									if not passed then
										passed = pack(...)
										passed.first = 1
									end
									local first = passed.first or proto.numparams + 1
									local count = math.max(0, passed.n - first + 1)
									top = a + count - 1
									move(passed, first, first + count - 1, a, registers)
								else
									if not passed then
										if b == 2 then
											registers[a] = ...
											continue
										elseif b == 3 then
											registers[a], registers[a + 1] = ...
											continue
										elseif b == 4 then
											registers[a], registers[a + 1], registers[a + 2] = ...
											continue
										end
										passed = pack(...)
										passed.first = 1
									end
									local first = passed.first or proto.numparams + 1
									move(passed, first, first + b - 2, a, registers)
								end
							elseif op == 59 then -- FORGPREP_INEXT / FORGPREP_NEXT
								if type(registers[a]) ~= "function" then
									error("attempt to iterate over a " .. typeof(registers[a]) .. " value", 0)
								end
								pc = ins[6]
							elseif op == 69 then -- COVERAGE
								local coverage = proto.coverage
								local hits = coverage[pc - 1] or ins[5]
								coverage[pc - 1] = math.min(8388607, hits + 1)
							else -- SUBRK
								registers[a] = ins[5] - registers[ins[4]]
							end
						else
							if op == 77 then -- JUMPXEQK
								if (registers[a] == ins[5]) ~= ins[4] then pc = ins[6] end
							elseif op == 76 then -- FORGPREP
								local it, loopPc = registers[a], ins[6]
								pc = loopPc
								if generalized and type(it) ~= "function" then
									local loop = proto.code[loopPc]
									local count, first = loop[3], loop[6]
									local protected = prepareGeneric(registers, a, it, count, not debugging and first <= loopPc)
									if protected then
										local iterator, control = registers[a + 1], registers[a + 2]
										if not passed and proto.usesVarargs then
											passed = pack(...)
											passed.first = 1
										end
										local state = {iterationCode(code, first, loopPc), first, top, open}
										local result, abandoned
										pc = loopPc + 1
										local function finish(...)
											if (...) ~= ITERATION_BOUNDARY then
												result = pack(...)
												return true
											end
											top, open = state[3], state[4]
											if state[5] ~= loopPc then
												pc, abandoned = state[5], true
												return true
											end
											return false
										end
										local function visit(values, x, y, z, w)
											if values then
												registers[a + 2] = values[1]
												move(values, 1, count, a + 3, registers)
											else
												registers[a + 2], registers[a + 3] = x, x
												if count >= 2 then registers[a + 4] = y end
												if count >= 3 then registers[a + 5] = z end
												if count >= 4 then registers[a + 6] = w end
											end
											return finish(execute(proto, upvalues, registers, passed, nil, frame, state))
										end
										local driver = if count <= 4 then iterateFew else generalizedIterator
										driver(it, iterator, control, visit)
										if result then return unpack(result, 1, result.n) end
										if not abandoned then
											for i = a + 2, a + 2 + count do registers[i] = nil end
										end
									end
								end
							elseif op == 72 then -- DIVRK
								registers[a] = ins[5] / registers[ins[4]]
							elseif op == 81 then -- IDIV
								registers[a] = registers[ins[3]] // registers[ins[4]]
							else -- IDIVK
								registers[a] = registers[ins[3]] // ins[5]
							end
						end
					end
				end
			end
		end
		if open then closeCells(open, 1) end
		return
	end

	function wrap(proto, upvalues, closureEnvironment)
		local params, stackSize = proto.numparams, proto.maxstacksize
		local frame = if virtualEnvironments then {env = closureEnvironment, threadEnvironment = threadEnvironment} else nil
		local plan = callPlans[proto]
		if plan and plan[1] == "forward" then
			if not lineState then lineState = {alive} end
			return CallKernels.bindForward(plan, params, upvalues, lineState, returnIfAlive)
		elseif plan and plan[1] == "recurrence" then
			local source, limit, increment, multiplier = plan[2], plan[3], plan[4], plan[5]
			local function wrapped(...)
				local depth, x = ...
				if not alive then return end
				local cell = upvalues[source]
				if type(depth) == "number" and type(x) == "number" and cell[1][cell[2]] == wrapped then
					if depth == limit then return x end
					if math.abs(depth) <= 1048576 and depth % 1 == 0 and (depth ~= 0 or 1 / depth > 0) then
						local count = (limit - depth) / increment
						-- shortcut: bound elided recursion, revisit with guest stack accounting.
						if count > 0 and count <= 64 and count % 1 == 0 then
							for _ = 1, count do x *= multiplier end
							for i = limit - increment, depth, -increment do x = i + x end
							return x
						end
					end
				end
				local registers = create(stackSize)
				registers[1], registers[2] = depth, x
				return execute(proto, upvalues, registers)
			end
			return wrapped
		elseif plan and plan[1] == "expressions" then
			local n, count, first, second, third = plan[2], plan[3], plan[4], plan[5], plan[6]
			local function wrapped(...)
				local a, b, c, d = ...
				if not alive then return end
				if type(a) == "number" and (n < 2 or type(b) == "number")
					and (n < 3 or type(c) == "number") and (n < 4 or type(d) == "number") then
					if count == 1 then return first(a, b, c, d) end
					if count == 2 then return first(a, b, c, d), second(a, b, c, d) end
					return first(a, b, c, d), second(a, b, c, d), third(a, b, c, d)
				end
				local registers = create(stackSize)
				registers[1] = a
				if n >= 2 then registers[2] = b end
				if n >= 3 then registers[3] = c end
				if n == 4 then registers[4] = d end
				return execute(proto, upvalues, registers)
			end
			return wrapped
		elseif plan and (plan[1] == "line" or plan[1] == "dag") then
			local steps, a, arity, finish = plan[2], plan[3], plan[4], plan[5]
			if not lineState then lineState = {alive} end
			local function wrapped(...)
				if not alive then return end
				local registers = create(stackSize)
				if params == 1 then
					registers[1] = ...
				elseif params == 2 then
					registers[1], registers[2] = ...
				elseif params == 3 then
					registers[1], registers[2], registers[3] = ...
				elseif params == 4 then
					registers[1], registers[2], registers[3], registers[4] = ...
				end
				if finish then
					local pc = 1
					while pc < finish do
						pc = steps[pc](registers, upvalues, lineState)
						if not alive then return end
					end
				else
					for _, run in steps do
						run(registers, upvalues, lineState)
						if not alive then return end
					end
				end
				if arity == 2 then return registers[a] end
				if arity == 3 then return registers[a], registers[a+1] end
				if arity == 4 then return registers[a], registers[a+1], registers[a+2] end
				return
			end
			return wrapped
		elseif plan and plan[1] == "bounded-vararg-frame" then
			if not registerPool then registerPool = {} end
			local pool = registerPool
			-- A suspended or failing call owns its frame until it returns successfully.
			local function recycle(registers, ...)
				if alive and not pool[stackSize] then
					table.clear(registers)
					pool[stackSize] = registers
				end
				return ...
			end
			if params == 1 then
				return function(a, ...)
					local registers = pool[stackSize] or create(stackSize)
					pool[stackSize] = nil
					registers[1] = a
					return recycle(registers, execute(proto, upvalues, registers, nil, nil, nil, nil, ...))
				end
			elseif params == 2 then
				return function(a, b, ...)
					local registers = pool[stackSize] or create(stackSize)
					pool[stackSize] = nil
					registers[1], registers[2] = a, b
					return recycle(registers, execute(proto, upvalues, registers, nil, nil, nil, nil, ...))
				end
			elseif params == 3 then
				return function(a, b, c, ...)
					local registers = pool[stackSize] or create(stackSize)
					pool[stackSize] = nil
					registers[1], registers[2], registers[3] = a, b, c
					return recycle(registers, execute(proto, upvalues, registers, nil, nil, nil, nil, ...))
				end
			else
				return function(a, b, c, d, ...)
					local registers = pool[stackSize] or create(stackSize)
					pool[stackSize] = nil
					registers[1], registers[2], registers[3], registers[4] = a, b, c, d
					return recycle(registers, execute(proto, upvalues, registers, nil, nil, nil, nil, ...))
				end
			end
		elseif plan then
			local operation = plan[2]
			local function wrapped(...)
				local a, b, c, d = ...
				if not alive then return end
				local value = operation(a, b, c, d)
				if alive then return value end
				return
			end
			return wrapped
		end
		if proto.usesVarargs and not trace and frame == nil then
			if params == 0 then
				return function(...)
					return execute(proto, upvalues, create(stackSize), nil, nil, nil, nil, ...)
				end
			elseif params == 1 then
				return function(a, ...)
					local registers = create(stackSize)
					registers[1] = a
					return execute(proto, upvalues, registers, nil, nil, nil, nil, ...)
				end
			elseif params == 2 then
				return function(a, b, ...)
					local registers = create(stackSize)
					registers[1], registers[2] = a, b
					return execute(proto, upvalues, registers, nil, nil, nil, nil, ...)
				end
			elseif params == 3 then
				return function(a, b, c, ...)
					local registers = create(stackSize)
					registers[1], registers[2], registers[3] = a, b, c
					return execute(proto, upvalues, registers, nil, nil, nil, nil, ...)
				end
			elseif params == 4 then
				return function(a, b, c, d, ...)
					local registers = create(stackSize)
					registers[1], registers[2], registers[3], registers[4] = a, b, c, d
					return execute(proto, upvalues, registers, nil, nil, nil, nil, ...)
				end
			end
		end
		local function wrapped(...)
			local registers = create(stackSize)
			local passed
			if proto.usesVarargs then
				passed = pack(...)
				move(passed, 1, params, 1, registers)
			elseif params == 1 then
				registers[1] = ...
			elseif params == 2 then
				registers[1], registers[2] = ...
			elseif params == 3 then
				registers[1], registers[2], registers[3] = ...
			elseif params == 4 then
				registers[1], registers[2], registers[3], registers[4] = ...
			elseif params > 4 then
				move(pack(...), 1, params, 1, registers)
			end

			local debugging = if trace then {pc = 0, top = 0, name = ""} else nil
			if _G.LUAUAU_DEBUG ~= false and trace and (options.errorHandling or panicHook) then
				local results = pack(pcall(execute, proto, upvalues, registers, passed, debugging, frame))
				if results[1] then return unpack(results, 2, results.n) end
				local message = results[2]
				if panicHook then panicHook(message, registers, debugging, proto, module, upvalues) end
				if options.errorHandling and type(message) == "string" then
					local line = if proto.lines then proto.lines[debugging.pc] else nil
					message = string.format("%s:%s (PC %d, %s): %s", proto.debugname or "<chunk>", line or "?", debugging.pc, debugging.name or "?", message)
				end
				error(message, 0)
			end
			return execute(proto, upvalues, registers, passed, debugging, frame)
		end
		if frame then frames[wrapped] = frame end
		return wrapped
	end

	local run = wrap(module.main, EMPTY, env)
	loadedRuns[run] = module
	return run, function()
		alive = false
		if lineState then lineState[1] = false end
		if registerPool then table.clear(registerPool) end
	end
end

local function getcoverage(input, protoid, callback)
	local module = if preparedModules[input] then input else loadedRuns[input]
	if not module then error("expected a module returned by deserialize or a chunk returned by load") end
	if type(callback) ~= "function" then error("expected a coverage callback") end
	local root = if protoid == nil then module.main else module.protos[protoid]
	if root == nil then error("invalid prototype") end
	local maxLine = -1
	local function maxCoverageLine(proto)
		if not proto.lines then error("prototype has no line information") end
		for _, line in proto.lines do maxLine = math.max(maxLine, line) end
		for _, child in proto.children do maxCoverageLine(child) end
	end
	local function report(proto, depth)
		local hits = {}
		local coverage = proto.coverage
		if coverage then
			for pc, ins in proto.code do
				if ins[1] == 69 then
					local line = proto.lines[proto.wordpc[pc]]
					hits[line] = math.max(hits[line] or 0, coverage[pc] or ins[5])
				end
			end
		end
		callback(proto.debugname, proto.linedefined, depth, hits, maxLine)
		for _, child in proto.children do report(child, depth + 1) end
	end
	maxCoverageLine(root)
	report(root, 0)
end

return table.freeze({
	latestVersion = Loader.latestVersion,
	load = load,
	deserialize = deserialize,
	newsettings = newsettings,
	validatesettings = validatesettings,
	getcoverage = getcoverage,
	luau_load = load,
	luau_deserialize = deserialize,
	luau_newsettings = newsettings,
	luau_validatesettings = validatesettings,
	luau_getcoverage = getcoverage,
	lua_load = load,
	lua_deserialize = deserialize,
})
