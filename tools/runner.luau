local globals = getfenv()
local pack = table.pack

local function environment(output)
	local env = setmetatable({}, { __index = globals })
	env._G = env
	if output then
		local references = {}
		local referenceCount = 0
		local function capture(tag, ...)
			local values = pack(tag, ...)
			for i = 2, values.n do
				local value = values[i]
				local kind = type(value)
				if kind == "function" or kind == "table" or kind == "thread" or kind == "userdata" then
					local index = references[value]
					if index == nil then
						referenceCount += 1
						index = referenceCount
						references[value] = index
					end
					values[i] = { kind, index }
				end
			end
			output[#output + 1] = values
		end
		env.print = function(...)
			capture("print", ...)
		end
		env.OK = function(...)
			capture("OK", ...)
		end
		env.loadstring = function(source, name)
			local fn, err = loadstring(source, name)
			if fn then
				return setfenv(fn, env)
			end
			return nil, err
		end
	end
	return env
end

local function same(a, b, leftToRight, rightToLeft)
	local kind = type(a)
	if kind ~= type(b) then return false end
	if kind ~= "table" then
		if not rawequal(a, b) then
			return kind == "number" and a ~= a and b ~= b
		end
		if kind == "number" and a == 0 then
			return 1 / a == 1 / b
		end
		return true
	end
	local matched = leftToRight[a]
	if matched or rightToLeft[b] then
		return rawequal(matched, b)
	end
	leftToRight[a], rightToLeft[b] = b, a
	for key, value in next, a do
		if not same(value, rawget(b, key), leftToRight, rightToLeft) then
			return false
		end
	end
	for key in next, b do
		if rawget(a, key) == nil then
			return false
		end
	end
	return true
end

local function settings(engine, staticEnvironment)
	if engine[1] == "fiu-fast" then
		local config = engine[2].luau_newsettings()
		config.errorHandling = false
		config.reuseClosures = true
		if staticEnvironment then
			config.useImportConstants = true
			config.staticEnvironment = staticEnvironment
		end
		return config
	end
	return nil
end

local function decode(exports, bytes, config)
	local deserialize = exports.luau_deserialize
	return if deserialize then deserialize(bytes, config) else bytes
end

local function median(samples)
	table.sort(samples)
	local mid = math.ceil(#samples / 2)
	if #samples % 2 == 0 then
		return (samples[mid] + samples[mid + 1]) / 2
	end
	return samples[mid]
end

local function firstExecution(fn, scale)
	local start = os.clock()
	local result = pack(fn(scale))
	return result, 1e3 * (os.clock() - start)
end

local function collectHeap()
	collectgarbage()
	collectgarbage()
end

local function retainedKiB(count, prepare, bind)
	local retained, closers = table.create(count), table.create(count)
	local module = if bind then prepare() else nil
	collectHeap()
	local before = benchheap()
	benchheap(true)
	if bind then
		for index = 1, count do retained[index], closers[index] = bind(module) end
	else
		for index = 1, count do retained[index] = prepare() end
	end
	benchheap(false)
	collectHeap()
	local after = benchheap()
	assert(#retained == count)
	for _, close in closers do close() end
	return (after - before) / (1024 * count)
end

local function measurePhases(name, bytes, states, expected, scale, sampleCount, loadCount)
	local heapCount = math.min(loadCount, 80)
	for _, state in states do
		local exports, env, config = state[6], state[7], state[8]
		if exports then
			assert(exports.luau_deserialize, "phase measurements require a split deserialize/load API")
			state.prepare = function() return exports.luau_deserialize(bytes, config) end
			state.bind = function(module) return exports.luau_load(module, env, config) end
		else
			state.prepare = function() return benchloadbytecode(bytes, name) end
		end
		state.phases = {prepare_us = {}, first_ms = {}, total_ms = {}}
		if state.bind then state.phases.rebind_us = {} end
		state.closers = table.create(loadCount)
	end
	for sample = 1, sampleCount do
		for offset = 1, #states do
			local state = states[(sample + offset - 2) % #states + 1]
			local prepare, bind, closers = state.prepare, state.bind, state.closers
			local prepared
			local start = os.clock()
			for _ = 1, loadCount do prepared = prepare() end
			state.phases.prepare_us[sample] = 1e6 * (os.clock() - start) / loadCount
			if bind then
				start = os.clock()
				for index = 1, loadCount do
					local _, close = bind(prepared)
					closers[index] = close
				end
				state.phases.rebind_us[sample] = 1e6 * (os.clock() - start) / loadCount
				for _, close in closers do close() end
				table.clear(closers)
			end
			local totalStart = os.clock()
			local fn, close = prepare(), nil
			if bind then fn, close = bind(fn) end
			local runStart = os.clock()
			local actual = pack(fn(scale))
			local finish = os.clock()
			state.phases.first_ms[sample] = 1e3 * (finish - runStart)
			state.phases.total_ms[sample] = 1e3 * (finish - totalStart)
			assert(same(actual, expected, {}, {}), name .. " first execution checksum mismatch for " .. state[1])
			if close then close() end
		end
	end
	for _, state in states do
		for _, phase in {"prepare_us", "rebind_us", "first_ms", "total_ms"} do
			local samples = state.phases[phase]
			if samples then
				for index, value in samples do samples[index] = string.format("%.9f", value) end
				print(string.format("phase-samples\t%s\t%s\t%s\t%s", name, state[1], phase, table.concat(samples, ",")))
			end
		end
		local preparedKiB = retainedKiB(heapCount, state.prepare)
		local bindKiB = "-"
		if state.bind then
			bindKiB = string.format("%.4f", retainedKiB(heapCount, state.prepare, state.bind))
		end
		collectHeap()
		benchallocations(true)
		state[2](scale)
		local allocationCount, allocatedBytes = benchallocations(false)
		print(string.format("memory\t%s\t%s\t%.4f\t%s\t%d\t%d",
			name, state[1], preparedKiB, bindKiB, allocationCount, allocatedBytes))
	end
end

local function bench(engines, cases, sampleCount, loadCount, scale, sampleTimes, repeatCount, cold, stockBytecode, phases)
	assert(not stockBytecode or benchloadbytecode, "stock bytecode benchmarks require a CLI built with tools/stock-cli.patch")
	assert(not phases or (benchallocations and benchheap), "phase measurements require allocation instrumentation")
	local batch = if repeatCount > 1 then table.create(repeatCount) else nil
	print("workload\tengine\tload_us\texecute_ms\tmin_ms\tmax_ms\tchecksum")
	if cold then print("phase\tworkload\tengine\tfirst_execute_ms") end
	for _, case in cases do
		local name, bytes, native = unpack(case, 1, 3)
		if stockBytecode then native = benchloadbytecode(bytes, name) end
		local expected, nativeFirst
		if cold then
			expected, nativeFirst = firstExecution(native, scale)
		else
			expected = pack(native(scale))
		end
		local states = {}
		for _, engine in engines do
			local engineName, exports = unpack(engine)
			local fn, loadTime = native, "-"
			local load, env, config
			if exports then
				load, env = exports.luau_load, environment()
				config = settings(engine, env)
				fn = load(decode(exports, bytes, config), env, config)
			elseif engineName == "native-mutable" then
				fn = setfenv(case[5], environment())
			end
			if cold then
				local elapsed = nativeFirst
				if engineName ~= "native" then
					local result
					result, elapsed = firstExecution(fn, scale)
					assert(same(result, expected, {}, {}), name .. " first execution checksum mismatch for " .. engineName)
				end
				print(string.format("cold\t%s\t%s\t%.6f", name, engineName, elapsed))
			end
			if exports then
				local start = os.clock()
				for _ = 1, loadCount do
					local _, close = load(decode(exports, bytes, config), env, config)
					close()
				end
				loadTime = string.format("%.2f", 1e6 * (os.clock() - start) / loadCount)
			end
			assert(same(pack(fn(scale)), expected, {}, {}), name .. " warm-up checksum mismatch for " .. engineName)
			local counters = if engineName == "candidate" then exports.researchCounters else nil
			if counters then counters() end
			states[#states + 1] = { engineName, fn, loadTime, {}, counters, exports, env, config }
		end
		for sample = 1, sampleCount do
			for offset = 1, #states do
				local state = states[(sample + offset - 2) % #states + 1]
				local fn = state[2]
				if batch then
					local start = os.clock()
					for i = 1, repeatCount do batch[i] = pack(fn(scale)) end
					state[4][sample] = 1e3 * (os.clock() - start) / repeatCount
					for i = 1, repeatCount do
						assert(same(batch[i], expected, {}, {}), name .. " checksum mismatch for " .. state[1])
						batch[i] = nil
					end
				else
					local start = os.clock()
					local actual = pack(fn(scale))
					state[4][sample] = 1e3 * (os.clock() - start)
					assert(same(actual, expected, {}, {}), name .. " checksum mismatch for " .. state[1])
				end
			end
		end
		for _, state in states do
			local samples = state[4]
			if sampleTimes then
				local raw = table.create(#samples)
				for i, elapsed in samples do raw[i] = string.format("%.9f", elapsed) end
				print("samples\t" .. name .. "\t" .. state[1] .. "\t" .. table.concat(raw, ","))
			end
			local middle = median(samples)
			local checksum = table.create(expected.n)
			for i = 1, expected.n do
				checksum[i] = tostring(expected[i])
			end
			print(string.format("%s\t%s\t%s\t%.3f\t%.3f\t%.3f\t%s",
				name, state[1], state[3], middle, samples[1], samples[#samples], table.concat(checksum, ",")))
			local counters = state[5]
			if counters then
				local counts = counters()
				local keys = {}
				for key in counts do keys[#keys + 1] = key end
				table.sort(keys)
				for _, key in keys do
					print(string.format("counter\t%s\t%s\t%s\t%d", name, state[1], key, counts[key]))
				end
			end
		end
		if phases then measurePhases(name, bytes, states, expected, scale, sampleCount, loadCount) end
	end
end

local function versionFixture(version)
	local typesVersion = if version < 6 then 1 else 3
	local header = if version == 3 then string.char(version) else string.char(version, typesVersion)
	header ..= if typesVersion == 3 then "\000\000" else "\000"
	local proto = "\001\000\000\000"
	if version >= 4 then
		proto ..= "\000\000" -- flags and type data length
	end
	-- LOADN R0, 42 and RETURN R0, 1 with empty constants, children, and debug data.
	proto ..= "\002\004\000\042\000\022\000\002\000\000\000\001\000\000\000"
	if version >= 11 then
		proto ..= "\000" -- feedback count
	end
	if version >= 12 then
		proto = string.char(#proto) .. proto
	end
	return header .. "\001" .. proto .. "\000"
end

local function checkLoader(exports, bytes)
	local load = exports.luau_load
	local version = string.byte(bytes)
	local function loadBytes(input, options)
		return load(decode(exports, input, options), {}, options)
	end
	assert(type(loadBytes(bytes, { bytecodeVersion = version })) == "function")
	assert(type(loadBytes(buffer.fromstring(bytes))) == "function")
	local function rejects(candidate, options)
		local ok, message = pcall(exports.luau_deserialize or loadBytes, candidate, options)
		assert(not ok and type(message) == "string", "invalid input accepted")
	end
	rejects(bytes, { bytecodeVersion = version == 14 and 13 or version + 1 })
	rejects(string.char(100) .. string.sub(bytes, 2))
	rejects(string.char(255) .. string.sub(bytes, 2))
	rejects(bytes .. "\000")
	for prefix = 0, #bytes - 1 do
		rejects(string.sub(bytes, 1, prefix))
	end
	for oldVersion = 3, 14 do
		local fixture = versionFixture(oldVersion)
		assert(loadBytes(fixture, { bytecodeVersion = oldVersion })() == 42, "version " .. oldVersion)
	end
	local legacy = versionFixture(3)
	rejects(legacy:sub(1, 8) .. "\255" .. legacy:sub(10)) -- invalid opcode
	rejects(legacy:sub(1, 9) .. "\001" .. legacy:sub(11)) -- out-of-range register
	rejects(legacy:sub(1, 8) .. "\023\000\255\127" .. legacy:sub(13)) -- invalid jump
	rejects("\003\255\255\255\255\255\001") -- overflowing length
	local typed = versionFixture(4)
	rejects(typed:sub(1, 9) .. "\001\255" .. typed:sub(11)) -- invalid function signature metadata
end

local function test(engines, cases, opcodeCoverage)
	local failures = 0
	local seen, transitions = {}, {}
	local previous = setmetatable({}, {__mode = "k"})
	local function step(_, record, proto)
		local name = record.name
		seen[name] = true
		local prior = previous[record]
		if prior then
			transitions[prior .. " -> " .. name] = true
		end
		previous[record] = name
		if name == "NEWCLOSURE" or name == "DUPCLOSURE" then
			local index = table.find(proto.wordpc, record.pc)
			if proto.code[index][7] then seen.CAPTURE = true end
		end
	end
	local traced = {callHooks = {stepHook = step}}
	for _, case in cases do
		local name, bytes, native, needsEnv = unpack(case, 1, 4)
		-- Protected iteration uses a forwarding coroutine with hooks enabled.
		local trace = opcodeCoverage and name ~= "tests/semantics/protected_iteration.luau"
		if opcodeCoverage and not trace then print("trace skipped\t" .. name) end
		local expectedReturn, expectedOutput
		for _, engine in engines do
			local engineName, exports = unpack(engine)
			local output = {}
			local env = environment(output)
			if name == "Fiu/tests/Conformance/sort.lua" then
				env.os = setmetatable({ clock = function() return 0 end }, { __index = os })
				math.randomseed(127_451)
			end
			local ok, result = pcall(function()
				if exports then
					local config = if trace and engineName ~= "bundle" and not engineName:match("^fiu")
						then traced else settings(engine)
					return pack(exports.luau_load(decode(exports, bytes, config), env, config)())
				end
				return pack((if needsEnv then setfenv(native, env) else native)())
			end)
			if ok then
				if not expectedReturn then
					expectedReturn, expectedOutput = result, output
			elseif not same(result, expectedReturn, {}, {}) or not same(output, expectedOutput, {}, {}) then
					ok, result = false, "returns or captured output differ"
				end
			end
			if not ok then
				failures += 1
				print(name .. " [" .. engineName .. "] " .. tostring(result))
			end
		end
	end
	for _, engine in engines do
		if engine[1] == "luauau" or engine[1] == "bundle" or engine[1] == "candidate" or engine[1] == "baseline" then
			checkLoader(engine[2], cases[1][2])
		end
	end
	assert(failures == 0, tostring(failures) .. " differential failures")
	print(#cases .. " differential cases across " .. #engines .. " engines")
	if opcodeCoverage then
		local names = {}
		for name in seen do names[#names + 1] = name end
		table.sort(names)
		local count = 0
		for _ in transitions do count += 1 end
		print(string.format("opcodes\t%d\t%s", #names, table.concat(names, ",")))
		print(string.format("opcode transitions\t%d", count))
	end
end

return { bench = bench, test = test }
