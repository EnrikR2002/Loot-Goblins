--!nocheck
-- Plays a built place by a list of steps. Started by cloud-play.py, which turns what this writes into pictures.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local W = require("./world")
local S = require("./services")
local B = require("./boot")
local G = require("./gui")
local H = require("./hands")
local D = require("./dump")
local R, P = W.R, W.P
local job = serde.decode("json", fs.readFile(process.args[1]))
S.device, S.viewport, S.inset = job.device, R.Vector2.new(job.view[1], job.view[2]), job.inset
for name, list in job.widths or {} do
	local at = {}
	for code, width in list do
		at[tonumber(code)] = width
	end
	G.widths[name] = at
end
W.times = if job.times then {} else nil
if job.run then
	S.run, S.epoch = job.run, job.run -- a kept save sees real time pass between plays
end
local started, dt = os.clock(), 1 / job.fps
local report = { steps = {}, track = {} }
local limit = job.limit
local real = require("@lune/task")
local function settle() -- a save on its way holds the game's clock, so a slow machine plays the same game
	while S.pending > 0 do
		real.wait(0.005)
	end
end
local function line(text)
	table.insert(report.steps, { at = math.round(W.now * 100) / 100, text = text })
	print(string.format("%7.2fs  %s", W.now, text))
end
local function state()
	local model = S.player.Character
	local root = model and model:FindFirstChild("HumanoidRootPart")
	if root then
		local at, v = root.Position, root.AssemblyLinearVelocity
		table.insert(report.track, { math.round(W.now * 100) / 100, math.round(at.X * 10) / 10, math.round(at.Y * 10) / 10, math.round(at.Z * 10) / 10, math.round(v.Magnitude * 10) / 10 })
	end
end
local shots = 0
local every, nextShot
local function shot(name)
	shots += 1
	local file = string.format("%s/%03d-%s.json", job.out, shots, string.gsub(name or "frame", "[^%w%-_]+", "-"))
	D.write(file)
end
local function run(seconds)
	for _ = 1, math.max(1, math.round(seconds / dt)) do
		if os.clock() - started > limit then
			error(`stopped: the play took over {limit} seconds of real time`, 0)
		end
		S.step(dt)
		settle()
		if W.frame % 6 == 0 then
			state()
		end
		if every and W.now >= nextShot then
			nextShot = W.now + every
			shot("t" .. string.format("%.1f", W.now))
		end
	end
end
local function words()
	local list, seen = {}, {}
	for _, item in H.screen() do
		local text = if item.text ~= "" then item.text else `({item.inst.Name})`
		local key = text .. math.round(item.y)
		if not seen[key] then
			seen[key] = true
			table.insert(list, { text = text, press = item.press, x = math.round(item.x), y = math.round(item.y + S.inset), w = math.round(item.w), h = math.round(item.h), size = item.size and math.round(item.size) })
		end
	end
	return list
end
local does = {}
function does.wait(rest)
	run(tonumber(rest) or 1)
end
function does.key(rest)
	H.press(rest)
	run(0.1)
	H.release(rest)
	run(dt)
end
function does.hold(rest)
	local name, seconds = string.match(rest, "^(%S+)%s+([%d%.]+)$")
	H.press(name)
	run(tonumber(seconds))
	H.release(name)
end
does.down, does.up = H.press, H.release
function does.tap(rest)
	local x, y = string.match(rest, "^(%d+)[ ,]+(%d+)$")
	local ok, why = H.tap(if x then R.Vector2.new(tonumber(x), tonumber(y)) else rest)
	if not ok then
		line("  could not tap: " .. why)
		return
	end
	run(0.08)
	H.up()
	run(dt)
end
function does.drag(rest)
	local a, b, c, d, seconds = string.match(rest, "^(%d+)[ ,]+(%d+)%s+(%d+)[ ,]+(%d+)%s*([%d%.]*)$")
	a, b, c, d, seconds = tonumber(a), tonumber(b) - S.inset, tonumber(c), tonumber(d) - S.inset, tonumber(seconds) or 0.4
	H.down(a, b)
	local count = math.max(1, math.round(seconds / dt))
	for i = 1, count do
		H.move(a + (c - a) * i / count, b + (d - b) * i / count)
		run(dt)
	end
	H.up()
end
function does.shot(rest)
	shot(rest ~= "" and rest or nil)
end
function does.film(rest)
	every = tonumber(rest)
	nextShot = W.now
end
function does.screen()
	for _, item in words() do
		print(string.format("          %s %-46s at %d,%d  size %dx%d%s", item.press and "[press]" or "       ", string.gsub(item.text, "\n", " / "), item.x, item.y, item.w, item.h, item.size and "  letters " .. item.size or ""))
	end
end
does["until"] = function(rest)
	local text, seconds = string.match(rest, "^(.-)%s+([%d%.]+)$")
	local want, stop = string.lower(text or rest), W.now + (tonumber(seconds) or 10)
	while W.now < stop do
		for _, item in H.screen() do
			if string.find(string.lower(item.text), want, 1, true) then
				line(`  "{text or rest}" is on screen`)
				return
			end
		end
		run(0.1)
	end
	line(`  "{text or rest}" never came on screen`)
	report.failed = true
end
function does.probe(rest)
	local realm = "client"
	W.realm = realm
	local ok, why = pcall(B.probe, fs.readFile(rest), realm, { hands = H, run = run, line = line, shot = shot, screen = words })
	W.realm = "server"
	if not ok then
		W.problem("probe: " .. tostring(why))
	end
end

local ok, why = pcall(function()
	B.load(job.place, job.options)
	for _, item in job.set do
		local at = W.game
		for name in string.gmatch(item.path, "[^%.]+") do
			at = if at == W.game then W.service(W.game, name) else at:FindFirstChild(name)
			if not at then
				error(`--set: there is no {item.path} in this game`, 0)
			end
		end
		at:SetAttribute(item.name, item.value)
	end
	B.join(1, "Tester")
	settle()
	line(string.format("joined (the game took %.1f s to start here)", os.clock() - started))
	for _, step in job.steps do
		local verb, rest = string.match(step, "^(%S+)%s*(.-)%s*$")
		line(step)
		local fn = does[verb]
		if not fn then
			error(`There is no step called "{verb}"`, 0)
		end
		fn(rest)
	end
end)
if not ok then
	report.stopped = tostring(why)
	line("STOPPED: " .. tostring(why))
	report.failed = true
end
report.words = words()
report.played = W.now
report.heard = table.clone(S.heard)
if job.run then
	local done, began, from = B.leave(), os.clock(), W.now
	while not done() and W.now - from < 30 and os.clock() - began < 30 do -- Roblox gives a closing server 30 seconds
		S.step(dt)
		settle()
	end
	if done() then
		line("left the game, which finished its saving")
	else
		line("left the game, but it was still not done saving after 30 seconds")
		report.failed = true
	end
end
report.console, report.problems, report.gaps = B.printed, {}, {}
for _, item in ipairs(W.problems) do
	table.insert(report.problems, item)
end
for _, item in ipairs(W.gaps) do
	table.insert(report.gaps, item)
end
report.cost, report.times = S.cost, W.times
report.seconds = os.clock() - started
fs.writeFile(job.out .. "/play.json", serde.encode("json", report, true))
