local scale = ...
local prefix, spacer, footer = string.rep(" ", 96), string.rep("-", 110), string.rep(".", 88)
local title, body = string.rep("query", 38), string.rep("payload", 77)
local result = 0
for i = 1, 14000 * scale do
	local number = tostring(i)
	local rendered = prefix .. "BEGIN" .. title .. number .. spacer .. body .. number .. footer
	result += #rendered + string.byte(rendered, i % #rendered + 1)
end
return result
