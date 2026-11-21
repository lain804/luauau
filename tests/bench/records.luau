local scale = ...
local input = {
	"widgets,4,13", "widgets,2,7", "parts,15,4", "gadgets,8,19", "parts,6,2", "labels,20,3",
	"gadgets,2,8", "widgets,22,12", "labels,2,3", "parts,20,11", "gadgets,13,4", "labels,5,3",
}
local function less(left, right)
	return left.amount > right.amount or left.amount == right.amount and left.name < right.name
end
local function invoice(lines)
	local entries, totals = {}, {}
	for _, line in lines do
		local name, units, price = string.match(line, "(%a+),(%d+),(%d+)")
		local amount = tonumber(units) * tonumber(price)
		totals[name] = (totals[name] or 0) + amount
	end
	for name, amount in totals do
		entries[#entries + 1] = { name = name, amount = amount }
	end
	table.sort(entries, less)
	return entries
end
local total, first = 0, ""
for i = 1, 2_200 * scale do
	local items = invoice(input)
	total += items[i % #items + 1].amount
	first = items[1].name
end
return total, first
