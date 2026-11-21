local scale = ...
local count = 127
local graph = table.create(count)
for node = 1, count do
	graph[node] = {node % count + 1, (node * 31 + 7) % count + 1, (node * 13 + 17) % count + 1}
end

local function costs(origin)
	local distance = table.create(count)
	local queue = table.create(count)
	distance[origin], queue[1] = 0, origin
	local read, write, checksum = 1, 1, 0
	while read <= write do
		local node = queue[read]
		read += 1
		local nextDistance = distance[node] + 1
		checksum += node * nextDistance
		local neighbors = graph[node]
		for index = 1, #neighbors do
			local neighbor = neighbors[index]
			if distance[neighbor] == nil then
				distance[neighbor] = nextDistance
				write += 1
				queue[write] = neighbor
			end
		end
	end
	return checksum
end

local total = 0
for pass = 1, 120 * scale do
	total += costs((pass * 19) % count + 1)
end
return total
