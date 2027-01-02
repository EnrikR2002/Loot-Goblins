--!nocheck
-- Starts a built place: the server's scripts, then a player with their own scripts, in one Lune process.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local W = require("./world")
local S = require("./services")
require("./gui")
local R, P, task = W.R, W.P, W.task
local B = { printed = {} }

local function say(level, ...)
	local out = table.pack(...)
	for i = 1, out.n do
		out[i] = tostring(out[i])
	end
	table.insert(B.printed, { at = W.now, realm = W.realm, level = level, text = table.concat(out, " ", 1, out.n) })
end
local shared_, G_ = { server = {}, client = {} }, { server = {}, client = {} }
local base = {
	game = false, workspace = false, Instance = W.Instance, typeof = W.typeof, type = W.type, task = W.task, tick = false, time = false,
	wait = W.task.wait, delay = W.task.delay, spawn = W.task.spawn, elapsedTime = false,
	Enum = R.Enum, Axes = R.Axes, BrickColor = R.BrickColor, CFrame = R.CFrame, Color3 = R.Color3, ColorSequence = R.ColorSequence,
	ColorSequenceKeypoint = R.ColorSequenceKeypoint, Faces = R.Faces, Font = R.Font, NumberRange = R.NumberRange, NumberSequence = R.NumberSequence,
	NumberSequenceKeypoint = R.NumberSequenceKeypoint, PhysicalProperties = R.PhysicalProperties, Ray = R.Ray, Rect = R.Rect, Region3 = R.Region3,
	UDim = R.UDim, UDim2 = R.UDim2, Vector2 = R.Vector2, Vector3 = R.Vector3, Vector2int16 = R.Vector2int16, Vector3int16 = R.Vector3int16,
	settings = function()
		return {}
	end,
	UserSettings = function()
		return { GameSettings = W.service(W.game, "UserGameSettings"), GetService = function(_, name)
			return W.service(W.game, name)
		end }
	end,
}
for name, value in S.values do
	base[name] = value
end
function base.tick()
	return S.epoch + W.now
end
function base.time()
	return W.now
end
base.elapsedTime = base.time
base.print = function(...)
	say("print", ...)
end
base.warn = function(...)
	say("warn", ...)
end
local clock = table.clone(os)
clock.clock = function()
	return W.now
end
clock.time = function(t)
	return if t then os.time(t) else math.floor(S.epoch + W.now)
end
base.os = clock
local seeded = S.values.Random.new(11)
local maths = table.clone(math)
maths.random = function(a, b)
	if not a then
		return seeded:NextNumber()
	elseif not b then
		return seeded:NextInteger(1, a)
	end
	return seeded:NextInteger(a, b)
end
maths.randomseed = function() end
base.math = maths

local loaded = { server = {}, client = {} }
local names, prelude
local function compile(inst, realm, source, extra)
	if not names then
		names = {}
		for name in base do
			table.insert(names, name)
		end
		for _, name in { "require", "shared", "_G" } do
			table.insert(names, name)
		end
		table.sort(names)
		prelude = "local script, " .. table.concat(names, ", ") .. " = ...; "
	end
	local values = {}
	for i, name in names do
		values[i] = if name == "require"
			then function(target)
				return B.require(target, realm)
			end
			elseif name == "shared" then shared_[realm]
			elseif name == "_G" then G_[realm]
			else base[name]
	end
	source = source or inst[P].source
	local data = string.match(source, "^%s*%-%-[^\n]*\n%s*return {%s*{") ~= nil -- a table of numbers: native code only slows it
	local chunk = luau.load(prelude .. source, { debugName = if inst then inst:GetFullName() else "probe", codegenEnabled = not data })
	return function()
		return chunk(extra or inst, table.unpack(values, 1, #names))
	end
end
function B.require(target, realm)
	if not W.is(target) then
		error("Attempted to call require with invalid argument(s).", 2)
	end
	local cache = loaded[realm]
	local at = cache[target]
	if not at then
		at = { done = false }
		cache[target] = at
		local ok, value = pcall(compile(target, realm))
		at.done, at.ok, at.value = true, ok, value
		if not ok then
			W.problem(`[{realm}] {target:GetFullName()}: {value}`)
		end
	end
	while not at.done do
		task.wait()
	end
	if not at.ok then
		error("Requested module experienced an error while loading: " .. tostring(at.value), 2)
	end
	return at.value
end
local function start(inst, realm)
	W.realm = realm
	local ok, fn = pcall(compile, inst, realm)
	if ok then
		task.spawn(fn)
	else
		W.problem(`[{realm}] {inst:GetFullName()} does not compile: {fn}`)
	end
	W.realm = "server"
end
local function scripts(root, class, realm)
	for _, inst in root:GetDescendants() do
		if inst[P].class == class and not inst[P].props.Disabled then
			start(inst, realm)
		end
	end
end

-- A probe is a script of your own, run as the player's (or the server's): `script` is the table of tools given to it.
function B.probe(source, realm, tools)
	return compile(nil, realm, source, tools)()
end
function B.load(path, options)
	S.options = options or {}
	W.missing = S.missing
	W.game = W.make("DataModel", "Game")
	base.game = W.game
	local raw = R.deserializePlace(fs.readFile(path))
	W.imported[raw] = W.game
	for _, service in raw:GetChildren() do
		W.import(service, W.game)
	end
	W.linkImported()
	local world = W.service(W.game, "Workspace")
	base.workspace = world
	if not world:FindFirstChildOfClass("Terrain") then
		W.make("Terrain").Parent = world
	end
	local camera = world:FindFirstChildOfClass("Camera") or W.make("Camera")
	camera.Parent = world
	camera.CFrame = R.CFrame.new(0, 20, 40)
	world.CurrentCamera = camera
	W.walk(W.game, function(inst)
		for _, fn in W.entered do
			fn(inst, inst[P])
		end
	end)
end
function B.join(id, name)
	local players = W.service(W.game, "Players")
	scripts(W.service(W.game, "ServerScriptService"), "Script", "server")
	scripts(W.service(W.game, "Workspace"), "Script", "server")
	W.flush()
	local player = W.make("Player", name or "Tester")
	player.UserId, player.DisplayName = id or 1, name or "Tester"
	for _, holder in { "PlayerGui", "PlayerScripts", "Backpack" } do
		W.make(holder).Parent = player
	end
	S.player = player
	-- Roblox's own controls module, as far as games ask for it.
	local module = W.make("ModuleScript", "PlayerModule")
	module[P].source = "return script.stand"
	loaded.client[module] = { done = true, ok = true, value = {
		GetControls = function()
			return {
				Enable = function(_, on)
					S.controls = on ~= false
				end,
				Disable = function()
					S.controls = false
				end,
				GetMoveVector = function()
					return S.pushed or R.Vector3.zero
				end,
				GetActiveController = function() end,
			}
		end,
		GetCameras = function()
			return {}
		end,
	} }
	module.Parent = player.PlayerScripts
	-- The player's own files are there before the server hears of them, as in Studio's Play.
	player.Parent = players
	W.realm = "client"
	scripts(W.service(W.game, "ReplicatedFirst"), "LocalScript", "client")
	W.realm = "server"
	W.fire(players, "PlayerAdded", player)
	if players.CharacterAutoLoads then
		S.spawn(player)
	end
	for _, item in W.service(W.game, "StarterPlayer"):FindFirstChild("StarterPlayerScripts"):GetChildren() do
		item:Clone().Parent = player.PlayerScripts
	end
	scripts(player.PlayerScripts, "LocalScript", "client")
	W.flush()
	return player
end

-- The player leaves and the server closes, which is when a game saves. Says whether the game has finished with that.
function B.leave()
	local players = W.service(W.game, "Players")
	local left = #S.closers
	W.realm = "server"
	W.fire(players, "PlayerRemoving", S.player)
	for _, fn in S.closers do
		task.spawn(function()
			local ok, why = pcall(fn)
			left -= 1
			if not ok then
				error(why, 0)
			end
		end)
	end
	W.flush()
	return function()
		return left == 0
	end
end

return B
