local function join(a, b, c, d, e, f)
	return a .. b .. c .. d .. e .. f
end

local suffix = string.rep(string.char(255, 0, 2), 36)
local expected = "first\0middle" .. suffix
assert(join("first", "", "\0", "mid", "dle", suffix) == expected)
assert(join("first", "", "\0", "mid", 4, suffix) == "first\0mid4" .. suffix)

local trace = {}
local function piece(name)
	return setmetatable({}, {
		__concat = function(_, right)
			trace[#trace + 1] = name
			return name .. right
		end,
	})
end
assert(join(piece("a"), piece("b"), "c", "", piece("d"), suffix) == "abcd" .. suffix)
assert(table.concat(trace) == "dba")

local function eight(a, b, c, d, e, f, g, h)
	return a .. b .. c .. d .. e .. f .. g .. h
end
for width = 60, 68 do
	local tail = string.rep("\0", width)
	local parts = {"", "x", "\255", "ab", "", "cd", "z", tail}
	for i = 1, 8 do
		local original = parts[i]
		assert(eight(table.unpack(parts)) == table.concat(parts))
		local marker = {}
		parts[i] = setmetatable(marker, {__concat = function(left, right)
			return if left == marker then original .. right else left .. original
		end})
		assert(eight(table.unpack(parts)) == "x\255abcdz" .. tail)
		parts[i] = original
	end
end
return #expected
