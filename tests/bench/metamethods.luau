local scale = ...
local backing = { count = 0 }
local meta = {
	__index = backing,
	__newindex = backing,
	__add = function(self, right)
		return self.count + right
	end,
	__lt = function(self, right)
		return self.count < right.count
	end,
}
local proxy = setmetatable({}, meta)
local other = setmetatable({ count = 12 }, meta)
local sum = 0
for i = 1, 34_000 * scale do
	proxy.count = i % 23
	if proxy < other then
		sum += proxy + 3
	else
		sum -= proxy.count
	end
end
return sum, backing.count
