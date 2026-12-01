-- Runs one measurement module of tests/luau outside Roblox Studio (the same headless shim as scripts/spec.luau).
--   lune run scripts/trial.luau build/<GameId>Tests.rbxlx <Module> [argument]
-- Calls <Module>.run(argument) and prints the text it returns. Measurements only: nothing here passes or fails.
-- There is no Roblox engine here: Instances come from the built place, Random is a stand-in, nothing fires events.
-- shortcut: the shim below is a copy of spec.luau's (a Factory test keeps them equal); move it to a shared module if a
-- third runner needs it.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local stdio = require("@lune/stdio")
local task = require("@lune/task")

local placePath, moduleName, argument = process.args[1], process.args[2], process.args[3]
if not placePath or not moduleName then
	print("usage: lune run trial.luau <place.rbxlx> <Module> [argument]")
	process.exit(2)
end
local game = roblox.deserializePlace(fs.readFile(placePath))

-- Nothing streams in headless, so WaitForChild is FindFirstChild that fails loudly instead of waiting forever.
roblox.implementMethod("Instance", "WaitForChild", function(self, name)
	local child = self:FindFirstChild(name)
	if not child then
		error(string.format("%s has no child %q (headless WaitForChild does not wait)", self:GetFullName(), name), 2)
	end
	return child
end)

-- shortcut: Lune has no Random, and this xorshift128 is not Roblox's generator, so seed-exact sequences differ;
-- specs should assert what holds for every seed. Upgrade if a spec ever needs Roblox's exact numbers.
local Random = {}
Random.__index = Random
function Random.new(seed)
	local s = math.floor(seed or (os.clock() * 1e6)) % 4294967296
	local state = {}
	for i = 1, 4 do
		s = (s * 69069 + 1) % 4294967296 -- LCG spread of the seed; stays exact in doubles
		state[i] = s
	end
	if state[1] + state[2] + state[3] + state[4] == 0 then
		state[1] = 1
	end
	return setmetatable({ s = state }, Random)
end
function Random:_next() -- uniform in [0, 2^32)
	local s = self.s
	local t = bit32.bxor(s[1], bit32.lshift(s[1], 11))
	s[1], s[2], s[3] = s[2], s[3], s[4]
	s[4] = bit32.bxor(s[4], bit32.rshift(s[4], 19), t, bit32.rshift(t, 8))
	return s[4]
end
function Random:NextNumber(min, max)
	local u = self:_next() / 4294967296
	if min == nil then
		return u
	end
	return min + (max - min) * u
end
function Random:NextInteger(min, max)
	return min + math.floor(self:NextNumber() * (max - min + 1))
end
function Random:Clone()
	return setmetatable({ s = table.clone(self.s) }, Random)
end

local shared = {}
for name, value in roblox do
	shared[name] = value
end
shared.game = game
shared.workspace = game:GetService("Workspace")
shared.Random = Random
-- What specs print goes to stderr, so stdout is only the summary that agents and CI read.
function shared.print(...)
	local parts = table.pack(...)
	for i = 1, parts.n do
		parts[i] = tostring(parts[i])
	end
	stdio.ewrite(table.concat(parts, "\t", 1, parts.n) .. "\n")
end
-- Specs only yield so Studio's script timeout stays off; nothing else is scheduled here.
shared.task = setmetatable({
	wait = function()
		return 0
	end,
}, { __index = task })

local loaded = {}
local prelude, names, values = nil, {}, {}
function shared.require(module)
	if typeof(module) ~= "Instance" then
		return require(module)
	end
	local key = module:GetFullName()
	if loaded[key] == nil then
		-- The Roblox globals arrive as locals of each chunk, not through a custom environment: a custom environment turns
		-- off Luau's fast builtins and native code, and the flight and career simulations run about a quarter slower.
		-- On the first line, so error line numbers stay the module's own.
		if not prelude then
			for name in shared do
				table.insert(names, name)
			end
			table.sort(names)
			for i, name in names do
				values[i] = shared[name]
			end
			prelude = "local script, " .. table.concat(names, ", ") .. " = ...; "
		end
		local chunk = luau.load(prelude .. module.Source, { debugName = key, codegenEnabled = true })
		loaded[key] = chunk(module, table.unpack(values, 1, #names))
	end
	return loaded[key]
end

local tests
for _, folder in game:GetService("ServerStorage"):GetChildren() do
	if folder:FindFirstChild("Runner") and folder:FindFirstChild("Specs") then
		tests = folder
	end
end
if not tests then
	print("no ServerStorage folder with Runner and Specs in " .. placePath)
	process.exit(2)
end
local module = tests:FindFirstChild(moduleName)
if not module then
	print("no module " .. moduleName .. " in " .. tests:GetFullName())
	process.exit(2)
end
print(shared.require(module).run(argument))
