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
return #expected
