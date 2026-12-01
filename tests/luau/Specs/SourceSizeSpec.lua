-- Every script in the game fits Roblox's limit on a script's source (200,000 characters). Past it, Studio refuses to set
-- the source at all, so Rojo sync and Studio MCP edits fail on that script. This fails from 195,000, while there is still
-- room to split the script into modules calmly. It reads every script under the three services the project maps
-- (installed Library items included). From Skip Yourself, whose plot code grew past the limit once (2026-11-03).
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local StarterPlayer = game:GetService("StarterPlayer")

local LIMIT = 200000
local ROOM = 195000

return function(t)
	t.test("every script fits Roblox's source limit, with room to spare", function()
		local checked = 0
		for _, root in ipairs({ ReplicatedStorage, ServerScriptService, StarterPlayer }) do
			for _, item in ipairs(root:GetDescendants()) do
				if item:IsA("LuaSourceContainer") then
					local ok, source = pcall(function()
						return item.Source
					end)
					if ok then
						checked += 1
						t.ok(
							#source < ROOM,
							string.format(
								"%s is %d characters: split it before %d (Roblox's limit is %d)",
								item:GetFullName(),
								#source,
								ROOM,
								LIMIT
							)
						)
					end
				end
			end
		end
		t.ok(checked > 0, "found no scripts to measure")
	end)
end
