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

local function median(samples)
	table.sort(samples)
	local mid = math.ceil(#samples / 2)
	if #samples % 2 == 0 then
		return (samples[mid] + samples[mid + 1]) / 2
	end
	return samples[mid]
end

local function measureRetained(decode, bytes, config, loadCount)
	local live = table.create(loadCount)
	-- Weak-key caches can release their values in a later full collection.
	collectgarbage("collect")
	collectgarbage("collect")
	local before = gcinfo()
	for i = 1, loadCount do
		live[i] = decode(bytes, config)
	end
	collectgarbage("collect")
	collectgarbage("collect")
	return (gcinfo() - before) / #live
end

local function firstExecution(fn, scale)
	local start = os.clock()
	local result = pack(fn(scale))
	return result, 1e3 * (os.clock() - start)
end

local function bench(engines, cases, sampleCount, loadCount, scale, sampleTimes, repeatCount, cold)
	local memoryJobs = {}
	local batch = if repeatCount > 1 then table.create(repeatCount) else nil
	print("workload\tengine\ttranslate_us\tbind_us\texecute_ms\tmin_ms\tmax_ms\tchecksum")
	if cold then print("phase\tworkload\tengine\tfirst_execute_ms") end
	for _, case in cases do
		local name, bytes, native = unpack(case, 1, 3)
		local expected, nativeFirst
		if cold then
			expected, nativeFirst = firstExecution(native, scale)
		else
			expected = pack(native(scale))
		end
		local states = {}
		for _, engine in engines do
			local engineName, exports = unpack(engine)
			local fn, translate, bind = native, "-", "-"
			local decode, load, env, config, module
			if exports then
				decode, load, env = exports.luau_deserialize, exports.luau_load, environment()
				config = settings(engine, env)
				module = decode(bytes, config)
				fn = load(module, env, config)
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
					decode(bytes, config)
				end
				translate = string.format("%.2f", 1e6 * (os.clock() - start) / loadCount)
				start = os.clock()
				for _ = 1, loadCount do
					load(module, env, config)
				end
				bind = string.format("%.2f", 1e6 * (os.clock() - start) / loadCount)
				memoryJobs[#memoryJobs + 1] = { name, engineName, decode, bytes, config }
			end
			assert(same(pack(fn(scale)), expected, {}, {}), name .. " warm-up checksum mismatch for " .. engineName)
			local counters = if engineName == "candidate" then exports.researchCounters else nil
			if counters then counters() end
			states[#states + 1] = { engineName, fn, translate, bind, {}, counters }
		end
		for sample = 1, sampleCount do
			for offset = 1, #states do
				local state = states[(sample + offset - 2) % #states + 1]
				local fn = state[2]
				if batch then
					local start = os.clock()
					for i = 1, repeatCount do batch[i] = pack(fn(scale)) end
					state[5][sample] = 1e3 * (os.clock() - start) / repeatCount
					for i = 1, repeatCount do
						assert(same(batch[i], expected, {}, {}), name .. " checksum mismatch for " .. state[1])
						batch[i] = nil
					end
				else
					local start = os.clock()
					local actual = pack(fn(scale))
					state[5][sample] = 1e3 * (os.clock() - start)
					assert(same(actual, expected, {}, {}), name .. " checksum mismatch for " .. state[1])
				end
			end
		end
		for _, state in states do
			local samples = state[5]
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
			print(string.format("%s\t%s\t%s\t%s\t%.3f\t%.3f\t%.3f\t%s",
				name, state[1], state[3], state[4], middle, samples[1], samples[#samples], table.concat(checksum, ",")))
			local counters = state[6]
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
	end
	if #memoryJobs > 0 and pcall(collectgarbage, "collect") then
		print("workload\tengine\tretained_translate_KiB")
		for _, job in memoryJobs do
			local name, engine, decode, bytes, config = unpack(job, 1, 5)
			local retained = measureRetained(decode, bytes, config, loadCount)
			print(string.format("%s\t%s\t%.2f", name, engine, retained))
		end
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
	local decode, load = exports.luau_deserialize, exports.luau_load
	local version = string.byte(bytes)
	assert(decode(bytes, { bytecodeVersion = version }).version == version)
	assert(decode(buffer.fromstring(bytes)).version == version)
	local function rejects(candidate, options)
		local ok, message = pcall(decode, candidate, options)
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
		local loaded = decode(fixture, { bytecodeVersion = oldVersion })
		assert(loaded.version == oldVersion and load(loaded, {})() == 42, "version " .. oldVersion)
	end
	local legacy = versionFixture(3)
	rejects(legacy:sub(1, 8) .. "\255" .. legacy:sub(10)) -- invalid opcode
	rejects(legacy:sub(1, 9) .. "\001" .. legacy:sub(11)) -- out-of-range register
	rejects(legacy:sub(1, 8) .. "\023\000\255\127" .. legacy:sub(13)) -- invalid jump
	rejects("\003\255\255\255\255\255\001") -- overflowing length
	local typed = versionFixture(4)
	rejects(typed:sub(1, 9) .. "\001\255" .. typed:sub(11)) -- invalid function signature metadata
end

local function test(engines, cases)
	local failures = 0
	for _, case in cases do
		local name, bytes, native, needsEnv = unpack(case, 1, 4)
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
					return pack(exports.luau_load(bytes, env, settings(engine))())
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
		if engine[1] == "luauau" or engine[1] == "bundle" or engine[1] == "candidate" then
			checkLoader(engine[2], cases[1][2])
		end
	end
	assert(failures == 0, tostring(failures) .. " differential failures")
	print(#cases .. " differential cases across " .. #engines .. " engines")
end

return { bench = bench, test = test }
