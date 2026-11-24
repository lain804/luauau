local scale = ...

local function debit(key, ...)
	local units, fee, timestamp = ...
	return key + units - (fee or 0), nil, timestamp
end

local function credit(key, ...)
	local units, fee, timestamp = ...
	return units + (fee or 0) - key, fee, timestamp
end

local function route(primary, secondary, key, ...)
	if key >= 0 then
		return primary(key, ...)
	end
	return secondary(-key, ...)
end

local balance, notices = 0, 0
for i = 1, 17000 * scale do
	local value, detail, timestamp = route(debit, credit, i % 17 - 8, i % 31, nil, i % 101)
	balance += value * timestamp
	if detail == nil then notices += 1 end
end
return balance, notices
