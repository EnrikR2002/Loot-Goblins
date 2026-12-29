-- Roblox draws a part whose Shape is Ball as a round ball as wide as its smallest side, whatever its Size says. A
-- flat dome asked for that way shows up as a small ball (issue #44: the Kraken's swell drew 12 studs wide, not 30).
-- This reads every script under the three services the project maps and names each Ball built with an uneven Size.
-- An ellipsoid is a plain part with a Sphere SpecialMesh (client/Twisters.lua's puff); a flat disc is a Cylinder.
-- It reads sizes written as numbers beside the shape; `p.Shape = Enum.PartType.Ball` on its own line is not checked.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local StarterPlayer = game:GetService("StarterPlayer")

local BALL = "Enum.PartType.Ball"
local NUMBERS = "^%(%s*([%d%.]+)%s*,%s*([%d%.]+)%s*,%s*([%d%.]+)%s*%)"
-- Old Clacker's shell asks for 11 x 6 x 11 and draws 6 wide. Drawing it as asked changes how the crab looks, so that
-- is the team's call. Take it out of this list when it is settled.
local KNOWN = { ["Shell 11 x 6 x 11"] = true }

-- The inside of the table or call that `at` stands in, and the bracket that opens it.
local function group(source, at)
	local first, bracket
	local depth = 0
	for i = at - 1, 1, -1 do
		local c = string.sub(source, i, i)
		if c == ")" or c == "}" then
			depth += 1
		elseif c == "(" or c == "{" then
			if depth == 0 then
				first, bracket = i + 1, c
				break
			end
			depth -= 1
		end
	end
	if not first then
		return nil
	end
	depth = 0
	for i = at, #source do
		local c = string.sub(source, i, i)
		if c == "(" or c == "{" then
			depth += 1
		elseif c == ")" or c == "}" then
			if depth == 0 then
				return string.sub(source, first, i - 1), bracket
			end
			depth -= 1
		end
	end
	return nil
end

-- The numbers in the first Vector3.new(...) of `text` (Bestiary writes v3). Nothing when it holds names.
local function firstVector(text)
	local _, long = string.find(text, "Vector3%.new%f[%(]")
	local _, short = string.find(text, "%f[%w]v3%f[%(]")
	local last = math.min(long or math.huge, short or math.huge)
	if last == math.huge then
		return nil
	end
	local x, y, z = string.match(text, NUMBERS, last + 1)
	return tonumber(x or ""), tonumber(y or ""), tonumber(z or "")
end

-- Every uneven Ball in one script's source, as "Name X x Y x Z".
local function unevenBalls(source)
	local found = {}
	local at = string.find(source, BALL, 1, true)
	while at do
		local before = string.sub(source, math.max(1, at - 40), at - 1)
		local assigned = string.match(before, "=%s*$") and not string.match(before, "%f[%w%.]Shape%s*=%s*$")
		local inside, bracket = nil, nil
		if not assigned then
			inside, bracket = group(source, at)
		end
		if inside then
			local sized = bracket == "{" and string.find(inside, "%f[%w]Size%s*=")
			local x, y, z = firstVector(string.sub(inside, sized or 1))
			if x and y and z and (x ~= y or y ~= z) then
				local name = string.match(inside, '"([^"]*)"') or "?"
				table.insert(found, string.format("%s %g x %g x %g", name, x, y, z))
			end
		end
		at = string.find(source, BALL, at + 1, true)
	end
	return found
end

return function(t)
	t.test("the reader finds a squashed Ball in a table and in a call, and passes a round one", function()
		local squashed = 'part({ Name = "Swell", Shape = Enum.PartType.Ball, Size = Vector3.new(4, 2, 4) })'
		t.eq(table.concat(unevenBalls(squashed), ", "), "Swell 4 x 2 x 4", "a table of properties")
		local call = 'block("Skull", Vector3.new(0.4, 1.8, 1.8), CFrame.new(0, 5, 1), BONE, Enum.PartType.Ball)'
		t.eq(table.concat(unevenBalls(call), ", "), "Skull 0.4 x 1.8 x 1.8", "a call")
		local short = '{ "Shell", v3(3, 2, 3), nil, SHELL, M.Slate, Enum.PartType.Ball }'
		t.eq(table.concat(unevenBalls(short), ", "), "Shell 3 x 2 x 3", "the short name")
		t.eq(#unevenBalls('block("Lamp", Vector3.new(1.8, 1.8, 1.8), at, Enum.PartType.Ball)'), 0, "a round one")
		t.eq(#unevenBalls('block("Lamp", Vector3.new(size, size, size), at, Enum.PartType.Ball)'), 0, "names")
	end)

	t.test("no Ball part asks for an uneven size it will not be drawn at", function()
		local scripts, uneven = 0, {}
		for _, root in ipairs({ ReplicatedStorage, ServerScriptService, StarterPlayer }) do
			for _, item in ipairs(root:GetDescendants()) do
				if item:IsA("LuaSourceContainer") then
					local ok, source = pcall(function()
						return item.Source
					end)
					if ok and string.find(source, BALL, 1, true) then
						scripts += 1
						for _, name in ipairs(unevenBalls(source)) do
							if not KNOWN[name] then
								table.insert(uneven, item.Name .. ": " .. name)
							end
						end
					end
				end
			end
		end
		t.ok(scripts > 0, "found no script that builds a Ball")
		t.ok(#uneven == 0, "drawn as a small round ball: " .. table.concat(uneven, "; "))
	end)
end
