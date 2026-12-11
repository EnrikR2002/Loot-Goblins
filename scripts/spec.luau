-- Runs tests/luau/Runner.lua outside Roblox Studio, against the place built from test.project.json.
--   lune run scripts/spec.luau build/<GameId>Tests.rbxlx [name filter]   (commas: any of several, "Lip,Sea")
-- Prints the Runner's summary (one line, then each failure, then warnings) and exits 1 when anything failed.
-- There is no Roblox engine here: Instances come from the built place, Random is a stand-in, nothing fires events.
-- A spec with a line "-- spec: studio-only" is left to Studio and named in the summary.
--
-- scripts/spec.ps1 is the way in; it passes these:
--   --full                 the full tier (tests/luau/Runner: every sweep at every value); without it, the quick tier
--   --only=A,B             exactly these specs (spec.ps1 -Changed picks them)
--   --jobs=N               N worker processes (each a Lune of this script) share the specs, dealt longest first; the
--                          summary is the same as one process's. --script= and --lune= say how to start them.
--   --record=<dir>         where each spec's time and the modules it loaded are kept between runs (spec.ps1 passes the
--                          repository's shared Git directory, so every worktree of the game shares them): the deal
--                          puts long specs first, and spec.ps1 -Changed runs only the specs a change can reach
-- Before any spec, every script in the place is compiled: a syntax error or a script past Luau's 200 locals fails the run
-- (Studio would refuse that script; a client script that will not compile breaks every screen it drives), and a script within 10 of the limit
-- is named in a warning.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local stdio = require("@lune/stdio")
local task = require("@lune/task")

local placePath, filter, full = process.args[1], nil, false
local jobs, workerPath, onlyList, lunePath, scriptPath, recordDir = 1, nil, nil, "lune", nil, nil
local passOn = {} -- the arguments a worker gets too: they change what the modules do
for index = 2, #process.args do
	local arg = process.args[index]
	if arg == "--full" then
		full = true
		table.insert(passOn, arg)
	elseif string.match(arg, "^%-%-jobs=%d+$") then
		jobs = math.max(1, tonumber(string.match(arg, "%d+")) :: number)
	elseif string.match(arg, "^%-%-worker=") then
		workerPath = string.match(arg, "^%-%-worker=(.+)$")
	elseif string.match(arg, "^%-%-only=") then
		onlyList = {}
		for name in string.gmatch(string.match(arg, "^%-%-only=(.*)$"), "[^,%s]+") do
			table.insert(onlyList, name)
		end
	elseif string.match(arg, "^%-%-lune=") then
		lunePath = string.match(arg, "^%-%-lune=(.+)$")
	elseif string.match(arg, "^%-%-script=") then
		scriptPath = string.match(arg, "^%-%-script=(.+)$")
	elseif string.match(arg, "^%-%-record=") then
		recordDir = string.match(arg, "^%-%-record=(.+)$")
	elseif not string.match(arg, "^%-%-") and not filter then
		filter = arg
	end
end
if not placePath then
	print("usage: lune run spec.luau <place.rbxlx> [name filter]")
	process.exit(2)
end

-- A filter may name several specs, comma-separated: a spec runs when its name contains any of them.
local function matches(name)
	for part in string.gmatch(filter, "[^,]+") do
		local word = string.match(part, "^%s*(.-)%s*$")
		if word ~= "" and string.find(string.lower(name), string.lower(word), 1, true) then
			return true
		end
	end
	return false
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

-- Which module requires which, and which modules each spec reaches: spec.ps1 -Changed runs a spec when a changed file is
-- one of them. A require is noted every time (cached or not), against the module being loaded or else the running spec.
-- (Wrapped here, not in the shim above, which trial.luau shares word for word.)
local edges = {} -- [requirer] = { [module full name] = true }; a spec is the requirer "spec:<Name>"
local loading, currentSpec = {}, nil
local requireOnce = shared.require
function shared.require(module)
	if typeof(module) ~= "Instance" then
		return requireOnce(module)
	end
	local key = module:GetFullName()
	local from = loading[#loading] or (currentSpec and "spec:" .. currentSpec)
	if from then
		edges[from] = edges[from] or {}
		edges[from][key] = true
	end
	table.insert(loading, key)
	local ok, result = pcall(requireOnce, module)
	table.remove(loading)
	if not ok then
		error(result, 0)
	end
	return result
end
-- A worker keeps what each spec prints (its last 200 lines) instead, and the run writes it to stderr under the spec's name.
local captured -- a worker's lines of the current spec, or nil to write them straight to stderr
local dropped = 0 -- lines of the current spec past the last 200
local printLine = shared.print
function shared.print(...)
	if not captured then
		return printLine(...)
	end
	local parts = table.pack(...)
	for i = 1, parts.n do
		parts[i] = tostring(parts[i])
	end
	table.insert(captured, table.concat(parts, "\t", 1, parts.n))
	if #captured > 200 then
		table.remove(captured, 1)
		dropped += 1
	end
end
local function encode(value)
	return serde.encode("json", value, false)
end
local function readJson(path)
	if not fs.isFile(path) then
		return nil
	end
	local ok, value = pcall(serde.decode, "json", fs.readFile(path))
	return if ok then value else nil
end
local tier = if full then "full" else "quick"

-- Runs specs one at a time until nextName runs out, each through Runner.run({ only = { name } }); afterEach gets the
-- record of each.
local function runSpecs(nextName, afterEach)
	local Runner = shared.require(tests.Runner)
	while true do
		local name = nextName()
		if not name then
			break
		end
		currentSpec = name
		local started = os.clock()
		local results = Runner.run({ full = full, only = { name }, headless = true })
		local record = {
			name = name,
			seconds = os.clock() - started,
			passed = results.passed,
			failed = results.failed,
			failures = results.failures,
			timings = results.timings,
			studioCases = results.studioCases,
			output = captured,
			dropped = dropped,
		}
		currentSpec = nil
		if captured then
			captured, dropped = {}, 0
		end
		afterEach(record)
	end
end

local function edgeList()
	local list = {}
	for from, set in edges do
		local to = {}
		for key in set do
			table.insert(to, key)
		end
		list[from] = to
	end
	return list
end

-- A worker: runs the specs its list names, one after another, and after each rewrites its record file for the process that
-- started it. (The lists are dealt out before any worker starts: two workers racing for a shared queue file both won it on
-- Windows, where a rename goes through an open handle.)
if workerPath then
	local names = {}
	for name in string.gmatch(fs.readFile(workerPath .. ".list"), "[^\n]+") do
		table.insert(names, name)
	end
	local done, index = {}, 0
	captured = {}
	runSpecs(function()
		index += 1
		return names[index]
	end, function(record)
		table.insert(done, record)
		fs.writeFile(workerPath .. ".json", encode({ specs = done, edges = edgeList() }))
	end)
	fs.writeFile(workerPath .. ".json", encode({ specs = done, edges = edgeList(), finished = true }))
	process.exit(0)
end

-- Which specs run.
local selected, studioOnly = {}, {}
local onlySet
if onlyList then
	onlySet = {}
	for _, name in onlyList do
		onlySet[name] = true
	end
end
for _, spec in tests.Specs:GetChildren() do
	if filter and not matches(spec.Name) then
		continue
	elseif onlySet and not onlySet[spec.Name] then
		continue
	elseif string.find("\n" .. spec.Source, "\n%-%- spec: studio%-only") then
		-- A spec that needs the live engine (events, client services, physics) opts out with this line; Studio still runs it.
		table.insert(studioOnly, spec.Name)
	else
		table.insert(selected, spec.Name)
	end
end
table.sort(selected)
if #selected + #studioOnly == 0 then
	if filter then
		print(string.format("no spec name contains %q", filter))
	elseif onlySet then
		-- (spec.ps1 -Changed chose them, and none of them is here any more)
		print("no spec to run here of those chosen: " .. table.concat(onlyList :: { string }, ", "))
		process.exit(0)
	else
		print("no spec to run")
	end
	process.exit(2)
end

-- Every script must compile, and the warning names a script whose top level is near Luau's 200 locals.
local LOCAL_LIMIT, WARN_WITHIN = 200, 10
local compileFailures, warnings = {}, {}
local function compileCheck()
	local started = os.clock()
	local function compiles(source, extra)
		if extra > 0 then
			local spare = table.create(extra)
			for i = 1, extra do
				spare[i] = "__spare" .. i
			end
			source = "local " .. table.concat(spare, ", ") .. " = __spare()\n" .. source
		end
		return (pcall(luau.compile, source))
	end
	for _, service in game:GetChildren() do
		for _, instance in service:GetDescendants() do
			if instance:IsA("LuaSourceContainer") then
				local source = instance.Source
				local ok, err = pcall(luau.compile, source)
				if not ok then
					local message = string.match(tostring(err), "^[^\n]*") or tostring(err)
					table.insert(compileFailures, string.format("%s (compiling): %s", instance:GetFullName(), message))
				elseif not compiles(source, WARN_WITHIN) then
					local low, high = 0, WARN_WITHIN -- compiles with `low` spare locals, not with `high`
					while high - low > 1 do
						local middle = (low + high) // 2
						if compiles(source, middle) then
							low = middle
						else
							high = middle
						end
					end
					table.insert(
						warnings,
						string.format(
							"warning: %s has room for %d more top-level local%s (Luau allows %d; past it the script does not compile)",
							instance:GetFullName(),
							low,
							if low == 1 then "" else "s",
							LOCAL_LIMIT
						)
					)
				end
			end
		end
	end
	table.sort(compileFailures)
	table.sort(warnings)
	stdio.ewrite(string.format("[spec] compiled every script in %.1fs\n", os.clock() - started))
end

local records = {} -- per spec: { name, seconds, passed, failed, failures, timings, output }
local deps = if recordDir then readJson(recordDir .. "/spec-deps.json") or {} else {}
local times = if recordDir then readJson(recordDir .. "/spec-times.json") or {} else {}
times.quick = times.quick or {}
times.full = times.full or {}
local wallStarted = os.clock()
local workers = math.min(jobs, #selected)
if workers <= 1 then
	compileCheck()
	local index = 0
	runSpecs(function()
		index += 1
		return selected[index]
	end, function(record)
		table.insert(records, record)
	end)
else
	-- Each worker's list: specs dealt longest first to the worker with the least expected time so far (this tier's last time,
	-- else the other tier's scaled, else the mean of the known ones).
	local runDir = (string.match(placePath, "^(.*)[/\\][^/\\]+$") or ".") .. "/spec-run"
	if fs.isDir(runDir) then
		fs.removeDir(runDir)
	end
	fs.writeDir(runDir)
	local knownTotal, knownCount = 0, 0
	for _, name in selected do
		if times[tier][name] then
			knownTotal += times[tier][name]
			knownCount += 1
		end
	end
	local guess = if knownCount > 0 then knownTotal / knownCount else 1
	local function expected(name)
		local other = times[if full then "quick" else "full"][name]
		return times[tier][name] or if other then other * (if full then 4 else 0.25) else guess
	end
	local order = table.clone(selected)
	table.sort(order, function(a, b)
		local ea, eb = expected(a), expected(b)
		if ea ~= eb then
			return ea > eb
		end
		return a < b
	end)
	local loads, lists = {}, {}
	for index = 1, workers do
		loads[index], lists[index] = 0, {}
	end
	for _, name in order do
		local least = 1
		for index = 2, workers do
			if loads[index] < loads[least] then
				least = index
			end
		end
		loads[least] += expected(name)
		table.insert(lists[least], name)
	end
	for index = 1, workers do
		fs.writeFile(string.format("%s/worker%d.list", runDir, index), table.concat(lists[index], "\n"))
	end
	if not scriptPath then
		error("--jobs needs --script=<path of this file> to start the workers")
	end
	local running, exits = workers, {}
	for index = 1, workers do
		local arguments = { "run", scriptPath, placePath, string.format("--worker=%s/worker%d", runDir, index) }
		for _, arg in passOn do
			table.insert(arguments, arg)
		end
		task.spawn(function()
			local result = process.exec(lunePath, arguments)
			exits[index] = result
			fs.writeFile(string.format("%s/worker%d.log", runDir, index), result.stdout .. result.stderr)
			running -= 1
		end)
	end
	stdio.ewrite(string.format("[spec] %d specs on %d workers (%s tier)\n", #selected, workers, tier))
	compileCheck() -- while the workers load the place
	local lastReport = os.clock()
	while running > 0 do
		task.wait(1)
		if os.clock() - lastReport >= 120 then
			lastReport = os.clock()
			local finished = 0
			for index = 1, workers do
				local report = readJson(string.format("%s/worker%d.json", runDir, index))
				finished += if report then #report.specs else 0
			end
			stdio.ewrite(
				string.format(
					"[spec] %dm: %d of %d specs done, %d workers running\n",
					(os.clock() - wallStarted) // 60,
					finished,
					#selected,
					running
				)
			)
		end
	end
	local reported = {}
	for index = 1, workers do
		local report = readJson(string.format("%s/worker%d.json", runDir, index))
		for _, record in (report and report.specs) or {} do
			table.insert(records, record)
			reported[record.name] = true
		end
		for from, to in (report and report.edges) or {} do
			edges[from] = edges[from] or {}
			for _, key in to do
				edges[from][key] = true
			end
		end
		if not (report and report.finished) then
			-- The worker stopped mid-spec: its last spec taken and not reported failed, with the worker's last words.
			local result = exits[index]
			local tail = result and string.match(result.stderr, "([^\n]*\n?[^\n]*\n?[^\n]*)%s*$") or ""
			table.insert(records, {
				name = string.format("(worker %d)", index),
				seconds = 0,
				passed = 0,
				failed = 1,
				failures = { string.format("worker %d stopped: %s", index, tail) },
				timings = {},
			})
		end
	end
	for _, name in selected do
		if not reported[name] then
			table.insert(records, {
				name = name,
				seconds = 0,
				passed = 0,
				failed = 1,
				failures = { name .. ": not run (its worker stopped; see " .. runDir .. "/worker*.log)" },
				timings = {},
			})
		end
	end
end
local wall = os.clock() - wallStarted

-- One summary, in the order one process would give it.
table.sort(records, function(a, b)
	return a.name < b.name
end)
local passed, failed, failures, timings, busy = 0, #compileFailures, table.clone(compileFailures), {}, 0
local studioCases = {} -- Loot Goblins' t.studioTest cases, which only Studio runs
for _, record in records do
	passed += record.passed
	failed += record.failed
	busy += record.seconds
	for _, failure in record.failures do
		table.insert(failures, failure)
	end
	for _, timing in record.timings do
		table.insert(timings, timing)
	end
	for _, case in record.studioCases or {} do
		table.insert(studioCases, case)
	end
	if record.output and #record.output > 0 then
		local cut = if record.dropped > 0 then string.format(" (its last %d lines)", #record.output) else ""
		stdio.ewrite(string.format("%s printed%s:\n", record.name, cut))
		for _, line in record.output do
			stdio.ewrite("  " .. line .. "\n")
		end
	end
end
table.sort(timings, function(a, b)
	return a[2] > b[2]
end)

-- Keep each spec's time and reach for the next run.
if recordDir then
	local closure = {}
	local function reach(from, seen)
		for key in edges[from] or {} do
			if not seen[key] then
				seen[key] = true
				reach(key, seen)
			end
		end
		return seen
	end
	for _, record in records do
		if edges["spec:" .. record.name] then
			local list = {}
			for key in reach("spec:" .. record.name, {}) do
				table.insert(list, key)
			end
			table.sort(list)
			closure[record.name] = list
		end
		if record.seconds > 0 then
			times[tier][record.name] = math.floor(record.seconds * 100 + 0.5) / 100
		end
	end
	for name, list in closure do
		deps[name] = list
	end
	if not fs.isDir(recordDir) then
		fs.writeDir(recordDir)
	end
	fs.writeFile(recordDir .. "/spec-deps.json", serde.encode("json", deps, true))
	fs.writeFile(recordDir .. "/spec-times.json", serde.encode("json", times, true))
end

-- The slowest tests and specs, on stderr with what specs print: the place to look when a run takes too long.
local shown = math.min(8, #timings)
if shown > 0 then
	stdio.ewrite("slowest tests:\n")
	for index = 1, shown do
		local entry = timings[index]
		stdio.ewrite(string.format("  %7.1fs  %s\n", entry[2], entry[1]))
	end
end
if workers > 1 then
	local bySpec = table.clone(records)
	table.sort(bySpec, function(a, b)
		return a.seconds > b.seconds
	end)
	stdio.ewrite("slowest specs:\n")
	for index = 1, math.min(5, #bySpec) do
		stdio.ewrite(string.format("  %7.1fs  %s\n", bySpec[index].seconds, bySpec[index].name))
	end
	stdio.ewrite(
		string.format(
			"[spec] %d workers: %dm %02ds for %dm %02ds of specs\n",
			workers,
			wall // 60,
			math.floor(wall % 60),
			busy // 60,
			math.floor(busy % 60)
		)
	)
end

local summary = string.format("%d passed, %d failed, %s tier", passed, failed, tier)
if #studioOnly > 0 then
	table.sort(studioOnly)
	summary ..= ", Studio-only (not run): " .. table.concat(studioOnly, " ")
end
if #studioCases > 0 then
	summary ..= string.format("; %d Studio-only cases:\n%s", #studioCases, table.concat(studioCases, "\n"))
end
if #failures > 0 then
	summary ..= "\n" .. table.concat(failures, "\n")
end
if #warnings > 0 then
	summary ..= "\n" .. table.concat(warnings, "\n")
end
print(summary)
process.exit(if failed > 0 or passed == 0 then 1 else 0)
