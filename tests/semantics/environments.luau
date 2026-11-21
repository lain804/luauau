local original = getfenv()
local foreign = setmetatable({ label = "guest" }, { __index = original })

local function getCaller()
	return getfenv(2)
end

local function read()
	assert(getfenv() == foreign)
	assert(getCaller() == foreign)
	return label
end

assert(getfenv(read) == original)
assert(setfenv(read, foreign) == read)
assert(getfenv(read) == foreign)
assert(type(getfenv(0)) == "table")
return read()
