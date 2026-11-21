local scale = ...
local Account = {}
Account.__index = Account

function Account:post(amount, code)
	local balance = self.balance + amount
	self.balance = balance
	local position = self.cursor % 8 + 1
	self.cursor = position
	self.values[position] = balance
	self.byCode[code] = (self.byCode[code] or 0) + amount
	return balance, self.values[position % 8 + 1]
end

local accounts = table.create(23)
for i = 1, 23 do
	accounts[i] = setmetatable({
		balance = i * 3,
		cursor = 0,
		values = table.create(8, 0),
		byCode = {},
	}, Account)
end

local running, row = 0, 3
for tx = 1, 21_000 * scale do
	row = (row * 19 + tx) % #accounts + 1
	local cents = (tx * 43) % 89 - 44
	local balance, history = accounts[row]:post(cents, tx % 7)
	if balance + history >= 0 then
		running += balance - history
	else
		running += history
	end
end
return running, accounts[1].balance, accounts[3].byCode[1]
