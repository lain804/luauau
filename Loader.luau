--!optimize 2

local MIN_VERSION = 3
local LATEST_VERSION = 14

local opNames = table.freeze({
	"NOP", "BREAK", "LOADNIL", "LOADB", "LOADN", "LOADK", "MOVE", "GETGLOBAL", "SETGLOBAL",
	"GETUPVAL", "SETUPVAL", "CLOSEUPVALS", "GETIMPORT", "GETTABLE", "SETTABLE", "GETTABLEKS",
	"SETTABLEKS", "GETTABLEN", "SETTABLEN", "NEWCLOSURE", "NAMECALL", "CALL", "RETURN", "JUMP",
	"JUMPBACK", "JUMPIF", "JUMPIFNOT", "JUMPIFEQ", "JUMPIFLE", "JUMPIFLT", "JUMPIFNOTEQ",
	"JUMPIFNOTLE", "JUMPIFNOTLT", "ADD", "SUB", "MUL", "DIV", "MOD", "POW", "ADDK", "SUBK",
	"MULK", "DIVK", "MODK", "POWK", "AND", "OR", "ANDK", "ORK", "CONCAT", "NOT", "MINUS",
	"LENGTH", "NEWTABLE", "DUPTABLE", "SETLIST", "FORNPREP", "FORNLOOP", "FORGLOOP", "FORGPREP_INEXT",
	"FASTCALL3", "FORGPREP_NEXT", "NATIVECALL", "GETVARARGS", "DUPCLOSURE", "PREPVARARGS", "LOADKX",
	"JUMPX", "FASTCALL", "COVERAGE", "CAPTURE", "SUBRK", "DIVRK", "FASTCALL1", "FASTCALL2",
	"FASTCALL2K", "FORGPREP", "JUMPXEQKNIL", "JUMPXEQKB", "JUMPXEQKN", "JUMPXEQKS", "IDIV", "IDIVK",
	"GETUDATAKS", "SETUDATAKS", "NAMECALLUDATA", "NEWCLASSMEMBER", "CALLFB", "CMPPROTO", "FASTPCALL",
})

local readu8 = buffer.readu8
local readu32 = buffer.readu32
local readi32 = buffer.readi32
local extract = bit32.extract

local auxOps = {
	[7] = true, [8] = true, [12] = true, [15] = true, [16] = true, [20] = true,
	[27] = true, [28] = true, [29] = true, [30] = true, [31] = true, [32] = true,
	[53] = true, [55] = true, [58] = true, [60] = true, [66] = true, [74] = true,
	[75] = true, [77] = true, [78] = true, [79] = true, [80] = true, [83] = true,
	[84] = true, [85] = true, [87] = true, [88] = true,
}

local minimumVersion = {
	[81] = 4, [82] = 4, [71] = 5, [72] = 5, [60] = 6,
	[83] = 9, [84] = 9, [85] = 9, [87] = 11, [88] = 11, [89] = 14,
}

local function invalid(reason): never
	error("malformed Luau bytecode (" .. reason .. ")", 0)
end

local function verify(condition, reason)
	if not condition then
		invalid(reason)
	end
end

local function makeImport(constants, kinds, index, path)
	local length = bit32.rshift(path, 30)
	local key0 = extract(path, 20, 10) + 1
	local key1 = extract(path, 10, 10) + 1
	local key2 = extract(path, 0, 10) + 1
	verify(length ~= 0 and key0 < index and kinds[key0] == 3, "invalid import path")
	verify(length < 2 or (key1 < index and kinds[key1] == 3), "invalid import path")
	verify(length < 3 or (key2 < index and kinds[key2] == 3), "invalid import path")
	return {constants[key0], if length >= 2 then constants[key1] else nil, if length == 3 then constants[key2] else nil}
end

local function hashTemplate(size)
	local template = {}
	if size > 0 then
		for i = 1, size do
			template[tostring(i)] = 0
		end
		table.clear(template)
	end
	return template
end

local function translate(proto, wordAt: (number) -> number, wordCount: number, rawLines, kinds, importPaths, feedback, version, decodeOp)
	local wordsToInstructions = table.create(wordCount)
	local code, wordpc, opcodes = table.create(wordCount), table.create(wordCount), table.create(wordCount)
	local closureTokens = {}
	local fastcallTargets = {}
	local maxstacksize, constants = proto.maxstacksize, proto.constants
	local openResult

	local decoded
	if decodeOp then
		decoded = table.create(wordCount)
		local pc = 1
		while pc <= wordCount do
			local opcode = extract(decodeOp(wordAt(pc)), 0, 8)
			decoded[pc] = opcode
			pc += if auxOps[opcode] then 2 else 1
		end
	end

	local function opcodeAt(pc, word)
		if decoded then
			return decoded[pc]
		end
		return extract(word or wordAt(pc), 0, 8)
	end

	local function register(index)
		verify(index < maxstacksize, "register outside prototype stack")
		return index + 1
	end

	local function range(index, count)
		verify(index + math.max(count, 0) <= maxstacksize, "register range outside prototype stack")
		return index + 1
	end

	local function upvalue(index)
		verify(index < proto.nups, "invalid upvalue index")
		return index + 1
	end

	local function constant(index, expectedKind)
		local kind = kinds[index + 1]
		verify(kind ~= nil and (expectedKind == nil or expectedKind == kind), "invalid constant reference")
		return constants[index + 1], kind
	end

	local function literal(index)
		local value, kind = constant(index, nil)
		verify(kind ~= 4 and kind ~= 5 and kind ~= 6 and kind ~= 8, "invalid literal constant")
		return value
	end

	local function callAt(pc)
		verify(pc <= wordCount, "missing call fallback")
		local opcode = opcodeAt(pc, nil)
		verify(opcode == 21 or opcode == 87, "invalid call fallback")
		return wordAt(pc), opcode
	end

	local function variadic(active, startRegister)
		verify(active == (openResult ~= nil), "unpaired variadic instruction")
		if active then
			verify(startRegister <= openResult, "invalid variadic register range")
		end
	end

	local pc = 1
	while pc <= wordCount do
		local source = pc
		local word = wordAt(pc)
		local original = if decoded then decoded[pc] else extract(word, 0, 8)
		local op = original
		if op > 89 or op == 1 or op == 62 or op == 70 or op == 86 or version < (minimumVersion[op] or MIN_VERSION) then
			invalid("unsupported opcode " .. op)
		end
		local a, b, c = extract(word, 8, 8), extract(word, 16, 8), extract(word, 24, 8)
		local d = if c >= 128 then c * 256 + b - 65536 else c * 256 + b
		local aux = 0
		pc += 1
		if auxOps[op] then
			verify(pc <= wordCount, "missing auxiliary word")
			aux = wordAt(pc)
			pc += 1
		end

		local k, target, extra, extra2
		local neutral = op == 0 or op == 6 or op == 7 or op == 9 or op == 11 or op == 12 or op == 15 or op == 20
			or op == 69 or op == 83 or op == 85
		local blockedTarget = openResult ~= nil
		if op == 21 or op == 87 then -- CALL, CALLFB
			variadic(b == 0, a + 1)
			openResult = if c == 0 then a else nil
			range(a + 1, b - 1)
			range(a, c - 1)
			a = register(a)
			if op == 87 then
				verify(aux == 0xFFFFFFFF or (feedback and feedback[aux + 1] == source), "invalid call feedback reference")
			end
			op = 21
		elseif op == 22 then -- RETURN
			variadic(b == 0, a)
			openResult = nil
			a = range(a, b - 1)
		elseif op == 55 then -- SETLIST
			variadic(c == 0, b)
			openResult = nil
			a, b, k = register(a), range(b, c - 1), aux
			verify(k > 0 and k <= 0x4000000, "invalid table list index")
		elseif op == 63 then -- GETVARARGS
			verify(proto.isvararg and openResult == nil, "invalid vararg access")
			proto.usesVarargs = true
			openResult = if b == 0 then a else nil
			a = range(a, b - 1)
		elseif op == 68 or op == 73 or op == 74 or op == 75 or op == 60 or op == 89 then
			local callPc = source + 1 + c
			verify(callPc >= pc, "invalid fastcall target")
			local call, callOp = callAt(callPc)
			verify(callOp == 21, "invalid fastcall fallback")
			fastcallTargets[#fastcallTargets + 1] = callPc
			if op == 68 or op == 89 then
				variadic(extract(call, 16, 8) == 0, extract(call, 8, 8) + 1)
				verify(op ~= 89 or a <= 1, "invalid protected call kind")
			else
				verify(openResult == nil, "fastcall inside variadic sequence")
				register(b)
				if op == 74 then
					register(aux)
				elseif op == 75 then
					literal(aux)
				elseif op == 60 then
					register(extract(aux, 0, 8))
					register(extract(aux, 8, 8))
				end
			end
			-- Ordinary CALL already has all the semantics of its fastcall fallback.
			op, a, b, c = 0, nil, nil, nil
		else
			verify(neutral or openResult == nil, "invalid instruction inside variadic sequence")
			if op == 0 then
				a, b, c = nil, nil, nil
			elseif op == 2 then -- LOADNIL
				op, a = 5, register(a)
			elseif op == 3 then -- LOADB
				a = register(a)
				verify(b <= 1, "invalid LOADB boolean")
				k = b == 1
				if c == 0 then
					op = 5
				else
					target = source + 1 + c
				end
			elseif op == 4 then -- LOADN
				op, a, k = 5, register(a), d
			elseif op == 5 or op == 66 then -- LOADK, LOADKX
				op, a, k = 5, register(a), literal(if op == 5 then d else aux)
			elseif op == 6 or op == 50 or op == 51 or op == 52 then -- MOVE, NOT, MINUS, LENGTH
				a, b = register(a), register(b)
			elseif op == 7 or op == 8 then -- GETGLOBAL, SETGLOBAL
				a, k = register(a), constant(aux, 3)
			elseif op == 9 or op == 10 then -- GETUPVAL, SETUPVAL
				a, b = register(a), upvalue(b)
			elseif op == 11 then -- CLOSEUPVALS
				a = register(a)
			elseif op == 12 then -- GETIMPORT
				a = register(a)
				local keys = constant(d, 4)
				verify(importPaths[d + 1] == aux, "inconsistent import path")
				k, extra, extra2 = keys[1], keys[2], keys[3]
			elseif op == 13 or op == 14 or (op >= 33 and op <= 38) or op == 45 or op == 46 or op == 49 or op == 81 then
				verify(op ~= 49 or b <= c, "invalid concatenation range")
				a, b, c = register(a), register(b), register(c)
			elseif op == 15 or op == 16 or op == 20 or (op >= 83 and op <= 85) then
				if op >= 83 then
					aux = extract(aux, 0, 16)
					op = if op == 83 then 15 elseif op == 84 then 16 else 20
				end
				if op == 20 then
					register(a + 1)
					local call = callAt(pc)
					verify(extract(call, 8, 8) == a, "method call uses wrong register")
				end
				a, b, k = register(a), register(b), constant(aux, 3)
			elseif op == 17 or op == 18 then -- GETTABLEN, SETTABLEN
				a, b, c = register(a), register(b), c + 1
			elseif op == 19 or op == 64 then -- NEWCLOSURE, DUPCLOSURE
				a = register(a)
				k = if op == 19 then proto.children[d + 1] else constant(d, 6)
				verify(k ~= nil, "invalid closure child")
				if op == 64 then
					extra2 = closureTokens[d]
					if extra2 == nil then
						extra2 = table.freeze({})
						closureTokens[d] = extra2
					end
				end
				if k.nups > 0 then
					extra = table.create(k.nups)
					for index = 1, k.nups do
						verify(pc <= wordCount, "missing closure capture")
						local capture = wordAt(pc)
						verify(opcodeAt(pc, capture) == 70, "missing closure capture")
						local mode, indexOrRegister = extract(capture, 8, 8), extract(capture, 16, 8)
						verify(mode <= 2 and (op == 19 or mode ~= 1), "invalid capture mode")
						extra[index] = table.freeze({mode, if mode == 2 then upvalue(indexOrRegister) else register(indexOrRegister)})
						pc += 1
					end
					table.freeze(extra)
				end
			elseif op == 23 or op == 24 or op == 67 then -- JUMP, JUMPBACK, JUMPX
				target = source + 1 + (if op == 67 then d * 256 + a else d)
			elseif op >= 25 and op <= 32 then
				a, target = register(a), source + 1 + d
				if op >= 27 then
					b = register(aux)
				end
			elseif (op >= 39 and op <= 44) or op == 82 then -- arithmetic K
				a, b, k = register(a), register(b), constant(c, 2)
			elseif op == 47 or op == 48 then -- ANDK, ORK
				a, b, k = register(a), register(b), literal(c)
			elseif op == 53 then -- NEWTABLE
				verify(aux <= 0x4000000 and b <= 27, "invalid table capacity")
				a, b, k = register(a), aux, if b == 0 then nil else 2 ^ (b - 1)
			elseif op == 54 then -- DUPTABLE
				local kind
				a = register(a)
				k, kind = constant(d, nil)
				verify(kind == 5 or kind == 8, "invalid table template")
			elseif op == 56 or op == 57 then -- FORNPREP, FORNLOOP
				register(a + 2)
				a, target = a + 1, source + 1 + d
			elseif op == 58 then -- FORGLOOP
				b, c = extract(aux, 0, 8), aux >= 0x80000000
				verify(b ~= 0 and extract(aux, 8, 23) == 0, "invalid generic loop options")
				register(a + 2 + b)
				a, target = a + 1, source + 1 + d
			elseif op == 59 or op == 61 or op == 76 then -- FORGPREP variants
				register(a + (if op == 76 then 3 else 4))
				a, target = a + 1, source + 1 + d
			elseif op == 65 then -- PREPVARARGS
				verify(source == 1 and proto.isvararg and a == proto.numparams, "invalid vararg preparation")
			elseif op == 69 then -- COVERAGE
				k = extract(word, 8, 24)
				verify(k <= 0x7FFFFF, "invalid coverage counter")
				proto.coverage = proto.coverage or {}
			elseif op == 71 or op == 72 then -- SUBRK, DIVRK
				a, c, k = register(a), register(c), constant(b, 2)
			elseif op >= 77 and op <= 80 then -- JUMPXEQK
				a, c, target = register(a), aux >= 0x80000000, source + 1 + d
				if op == 78 then
					k = extract(aux, 0, 1) == 1
				elseif op >= 79 then
					k = constant(extract(aux, 0, 24), if op == 79 then 2 else 3)
				end
			elseif op == 88 then -- CMPPROTO
				a, k, target = register(a), aux, source + 1 + d
			end
		end

		if op == 65 then
			op = 0
		elseif op == 64 then
			op = 19
		elseif op == 67 then
			op = 24
		elseif op == 88 then
			op = 23
		elseif op == 61 then
			op = 59
		elseif op >= 77 and op <= 80 then
			op = 77
		end
		local index = #code + 1
		code[index] = {op, a, b, c, k, target, extra, extra2}
		wordpc[index] = source
		opcodes[index] = original
		wordsToInstructions[source] = if blockedTarget then -index else index
	end
	verify(openResult == nil, "unterminated variadic sequence")
	verify(not proto.isvararg or opcodes[1] == 65, "missing vararg preparation")
	local instructionCount = #code
	for index, instruction in code do
		local op, target = instruction[1], instruction[6]
		if target then
			local translated = wordsToInstructions[target]
			verify(translated and translated > 0, "invalid jump target")
			if op == 59 or op == 76 then
				local loop = code[translated]
				verify(loop[1] == 58 and loop[2] == instruction[2], "invalid generic loop target")
			end
			verify(opcodes[translated] ~= 65, "jump enters vararg preparation")
			instruction[6] = translated
		end
		if index == instructionCount then
			verify(op == 22 or op == 23 or op == 24 or op == 3, "instruction stream falls through")
		end
		table.freeze(instruction)
	end
	for _, callPc in fastcallTargets do
		verify(wordsToInstructions[callPc] ~= nil, "invalid fastcall target")
	end
	if feedback then
		for _, slotPc in feedback do
			verify(wordsToInstructions[slotPc] and opcodeAt(slotPc, nil) == 87, "invalid feedback target")
		end
	end
	proto.code = table.freeze(code)
	proto.wordpc = table.freeze(wordpc)
	proto.lines = if rawLines then table.freeze(rawLines) else nil
	proto.opcodes = table.freeze(opcodes)
end

local function parse(input, options)
	local stream
	if type(input) == "string" then
		stream = buffer.fromstring(input)
	elseif typeof(input) == "buffer" then
		stream = input
	else
		error("bytecode must be a string or buffer", 0)
	end
	local size = buffer.len(stream)
	local cursor = 0
	local limit = size

	local function take(count)
		local offset = cursor
		cursor += count
		verify(cursor <= limit, "truncated input")
		return offset
	end

	local function byte()
		return readu8(stream, take(1))
	end

	local function boolean()
		local value = byte()
		verify(value <= 1, "invalid boolean field")
		return value == 1
	end

	local function unsigned(): number
		local first = byte()
		if first < 128 then
			return first
		end
		local result, scale = first - 128, 128
		for i = 2, 5 do
			local value = byte()
			if value < 128 then
				verify(i < 5 or value <= 15, "varint overflow")
				return result + value * scale
			end
			result += (value - 128) * scale
			scale *= 128
		end
		return invalid("unterminated varint")
	end

	local function count(minBytes)
		local value = unsigned()
		verify(value <= (limit - cursor) // minBytes, "truncated section")
		return value
	end

	local version = byte()
	if version == 0 then
		error("Luau compiler error: " .. buffer.readstring(stream, 1, size - 1), 0)
	end
	if version < MIN_VERSION or version > LATEST_VERSION then
		error("unsupported Luau bytecode version " .. version, 0)
	end
	local expected = options.bytecodeVersion
	if expected ~= nil and version ~= expected then
		error("Luau bytecode version mismatch (expected " .. expected .. ", got " .. version .. ")", 0)
	end

	local typesVersion = if version >= 4 then byte() else 0
	verify(version < 4 or (typesVersion >= 1 and typesVersion <= 3), "unsupported type metadata version")

	local stringCount = count(1)
	local strings = table.create(stringCount)
	for i = 1, stringCount do
		local length = unsigned()
		strings[i] = buffer.readstring(stream, take(length), length)
	end

	local function stringRef(optional)
		local index = unsigned()
		verify((optional or index ~= 0) and index <= stringCount, "invalid string reference")
		return strings[index]
	end

	if typesVersion == 3 then
		local mapped = {}
		local index = byte()
		while index ~= 0 do
			verify(index <= 32 and not mapped[index], "invalid userdata type mapping")
			mapped[index] = true
			stringRef(false)
			index = byte()
		end
	end

	local protoCount = count(15)
	verify(protoCount > 0, "missing main prototype")
	local protos = table.create(protoCount)
	local vectorCtor = options.vectorCtor or (vector and vector.create)
	local vectorSize = options.vectorSize

	local function makeVector(x, y, z, w)
		if vectorSize == 3 then
			return vectorCtor(x, y, z)
		end
		return vectorCtor(x, y, z, w)
	end

	for protoId = 1, protoCount do
		if version >= 12 then
			local protoSize = unsigned()
			verify(protoSize <= size - cursor, "truncated prototype")
			limit = cursor + protoSize
		end

		local maxstacksize = byte()
		local numparams = byte()
		local nups = byte()
		local isvararg = boolean()
		verify(maxstacksize >= numparams, "invalid prototype stack size")

		local flags = 0
		if version >= 4 then
			flags = byte()
			local typeSize = unsigned()
			if typeSize ~= 0 then
				local protoLimit = limit
				verify(typeSize <= protoLimit - cursor, "truncated type metadata")
				limit = cursor + typeSize
				local signatureSize, typedUpvalues, typedLocals = typeSize, 0, 0
				if typesVersion >= 2 then
					signatureSize, typedUpvalues, typedLocals = unsigned(), unsigned(), unsigned()
					verify(typedUpvalues <= nups, "invalid typed upvalue count")
				end
				if signatureSize ~= 0 then
					verify(signatureSize == numparams + 2 and byte() == 5 and byte() == numparams, "invalid function signature metadata")
					take(numparams)
				end
				take(typedUpvalues)
				verify(typedLocals <= (limit - cursor) // 4, "truncated typed local metadata")
				for _ = 1, typedLocals do
					byte()
					verify(byte() < maxstacksize, "invalid typed local register")
					unsigned()
					unsigned()
				end
				verify(cursor == limit, "invalid type metadata size")
				limit = protoLimit
			end
		end

		local wordCount = count(4)
		verify(wordCount > 0, "empty instruction stream")
		local wordStart = take(wordCount * 4)
		local function wordAt(pc: number): number
			return readu32(stream, wordStart + 4 * (pc - 1))
		end

		local sizek = count(1)
		local kinds = table.create(sizek)
		local constants = table.create(sizek)
		local importPaths = {}
		for i = 1, sizek do
			local kind = byte()
			kinds[i] = kind
			if kind == 0 then
				-- nil occupies a constant slot even though the value table is sparse.
			elseif kind == 1 then
				constants[i] = boolean()
			elseif kind == 2 then
				constants[i] = buffer.readf64(stream, take(8))
			elseif kind == 3 then
				constants[i] = stringRef(false)
			elseif kind == 4 then
				local path = readu32(stream, take(4))
				importPaths[i] = path
				constants[i] = table.freeze(makeImport(constants, kinds, i, path))
			elseif kind == 5 or (kind == 8 and version >= 7) then
				local keys = count(if kind == 5 then 1 else 5)
				local template, nilKeys = hashTemplate(keys), nil
				for _ = 1, keys do
					local keyIndex = unsigned() + 1
					local key = constants[keyIndex]
					verify(keyIndex < i and key ~= nil and key == key and kinds[keyIndex] ~= 4 and kinds[keyIndex] ~= 5
						and kinds[keyIndex] ~= 6 and kinds[keyIndex] ~= 8, "invalid table template key")
					local valueIndex = if kind == 8 then readi32(stream, take(4)) + 1 else 0
					verify(valueIndex >= 0 and valueIndex < i, "invalid table template value")
					local valueKind = kinds[valueIndex]
					verify(valueKind ~= 4 and valueKind ~= 5 and valueKind ~= 6 and valueKind ~= 8, "invalid table template value")
					if valueKind == 0 then
						nilKeys = nilKeys or {}
						nilKeys[#nilKeys + 1] = key
						template[key] = 0
					else
						template[key] = if valueIndex == 0 then 0 else constants[valueIndex]
					end
				end
				if nilKeys then
					for _, key in nilKeys do
						template[key] = nil
					end
				end
				constants[i] = table.freeze(template)
			elseif kind == 6 then
				local id = unsigned() + 1
				verify(id < protoId, "invalid closure prototype")
				constants[i] = protos[id]
			elseif (kind == 7 and version >= 5) or (kind == 11 and version >= 13) then
				verify(type(vectorCtor) == "function", "vector constants require a vector constructor")
				if kind == 7 then
					local offset = take(16)
					constants[i] = makeVector(buffer.readf32(stream, offset), buffer.readf32(stream, offset + 4),
						buffer.readf32(stream, offset + 8), buffer.readf32(stream, offset + 12))
				else
					local offset = take(32)
					constants[i] = makeVector(buffer.readf64(stream, offset), buffer.readf64(stream, offset + 8),
						buffer.readf64(stream, offset + 16), buffer.readf64(stream, offset + 24))
				end
			else
				invalid("unsupported constant tag " .. kind)
			end
		end

		local sizep = count(1)
		local children = table.create(sizep)
		for i = 1, sizep do
			local id = unsigned() + 1
			verify(id < protoId, "invalid child prototype")
			children[i] = protos[id]
		end

		local linedefined = unsigned()
		local debugname = stringRef(true) or ""
		local rawLines
		if boolean() then
			local gap = byte()
			verify(gap < 32, "invalid line table interval")
			local intervals = bit32.rshift(wordCount - 1, gap) + 1
			local offset = take(wordCount + intervals * 4)
			rawLines = table.create(wordCount)
			local delta, absLine = 0, 0
			local nextAbsolute, stride = 1, 2 ^ gap
			local absOffset = offset + wordCount
			for i = 1, wordCount do
				if i == nextAbsolute then
					absLine = (absLine + readi32(stream, absOffset)) % 0x100000000
					absOffset += 4
					nextAbsolute += stride
				end
				delta = (delta + readu8(stream, offset + i - 1)) % 256
				rawLines[i] = absLine + delta
			end
		end

		local locals, upvalueNames
		if boolean() then
			local localCount = count(4)
			if _G.LUAUAU_DEBUG ~= false then locals = table.create(localCount) end
			for i = 1, localCount do
				local name, first, last, register = stringRef(false), unsigned(), unsigned(), byte()
				verify(first <= last and last <= wordCount and register < maxstacksize, "invalid debug local")
				if _G.LUAUAU_DEBUG ~= false then
					locals[i] = table.freeze({name, first + 1, last + 1, register + 1})
				end
			end
			local upvalueCount = count(1)
			verify(upvalueCount == nups, "invalid debug upvalue count")
			if _G.LUAUAU_DEBUG ~= false then upvalueNames = table.create(upvalueCount) end
			for i = 1, upvalueCount do
				local name = stringRef(false)
				if _G.LUAUAU_DEBUG ~= false then upvalueNames[i] = name end
			end
			if _G.LUAUAU_DEBUG ~= false then
				table.freeze(locals)
				table.freeze(upvalueNames)
			end
		end

		local feedback
		-- Early version-12 writers omitted the empty feedback vector in prototypes without inlining cost.
		local hasInliningCost = bit32.btest(flags, 8)
		if version >= 11 and not (version == 12 and cursor == limit and not hasInliningCost) then
			local slots = count(2)
			feedback = table.create(slots)
			for i = 1, slots do
				local kind, offset = byte(), unsigned()
				verify(kind == 0 and offset < wordCount, "invalid feedback slot")
				feedback[i] = offset + 1
			end
		end

		if version >= 12 then
			if hasInliningCost then
				for i = 1, 10 do
					local value = byte()
					if value < 128 then
						verify(i < 10 or value <= 1, "inlining cost overflow")
						break
					end
					verify(i < 10, "unterminated inlining cost")
				end
			end
			verify(cursor == limit, "invalid prototype size")
			limit = size
		end

		local proto = {
			id = protoId,
			bytecodeid = protoId - 1,
			maxstacksize = maxstacksize,
			numparams = numparams,
			nups = nups,
			isvararg = isvararg,
			usesVarargs = false,
			linedefined = linedefined,
			debugname = if protoId == protoCount and debugname == "" then "(main)" else debugname,
			children = table.freeze(children),
			constants = table.freeze(constants),
		}
		if _G.LUAUAU_DEBUG ~= false then
			proto.locals, proto.upvalueNames = locals, upvalueNames
		end
		translate(proto, wordAt, wordCount, rawLines, kinds, importPaths, feedback, version, options.decodeOp)
		protos[protoId] = table.freeze(proto)
	end

	local mainId = unsigned() + 1
	local main = protos[mainId]
	verify(main and main.nups == 0, "invalid main prototype")
	verify(cursor == size, "trailing data")
	return table.freeze({version = version, typesVersion = typesVersion, main = main, protos = table.freeze(protos)})
end

local function load(input, options)
	if options == nil then
		options = {}
	end
	if type(options) ~= "table" then
		error("load options must be a table", 0)
	end
	local version = options.bytecodeVersion
	if version ~= nil and (type(version) ~= "number" or version % 1 ~= 0 or version < MIN_VERSION or version > LATEST_VERSION) then
		error("unsupported expected Luau bytecode version", 0)
	end
	if options.vectorCtor ~= nil and type(options.vectorCtor) ~= "function" then
		error("vectorCtor must be a function", 0)
	end
	if options.vectorSize ~= nil and options.vectorSize ~= 3 and options.vectorSize ~= 4 then
		error("vectorSize must be 3 or 4", 0)
	end
	if options.decodeOp ~= nil and type(options.decodeOp) ~= "function" then
		error("decodeOp must be a function", 0)
	end
	return parse(input, options)
end

return table.freeze({load = load, opNames = opNames, latestVersion = LATEST_VERSION, minVersion = MIN_VERSION})
