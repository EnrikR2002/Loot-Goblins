-- The Luau spec runner. test.project.json maps tests/luau to ServerStorage.LootGoblinsTests (never into play builds),
-- and dev.ps1 serves that project. Run in Studio's EDIT mode (command bar or Studio MCP execute_luau):
--   print(require(game.ServerStorage.LootGoblinsTests.Runner).run().summary)   (the quick tier; { full = true } for all of it)
-- Specs only require pure modules (no remotes, DataStores or players), so they cannot disturb a running game.
-- Each Specs/<Name>.lua returns function(t), using t.test(name, fn), t.ok(condition, message), t.eq(actual, expected).
--
-- Two tiers. The quick tier (the default) is for every iteration; the full tier, run({ full = true }) or
-- ./scripts/spec.ps1 -Full, is the exhaustive one, run before merging. A spec chooses what thins in the quick tier:
--   t.full                       true in the full tier
--   t.range(first, last, step)   the values first, first + step, ..., last: every one in the full tier; in the quick tier
--                                every QUICK_STRIDE-th of them, and always the first and the last. For "this holds at every
--                                pitch" sweeps only: a test that COUNTS how many values reach something keeps a plain loop.
-- Every test is timed: results.timings lists { name, seconds } slowest first (scripts/spec.luau prints the top of it).
--
-- Choosing specs: run({ only = { "LipSpec", "SkyseaSpec" } }) runs just those (scripts/spec.luau's workers run one spec
-- per call this way); run({ studioOnly = true }) runs just the specs marked `-- spec: studio-only`, the part of a merge
-- check that needs the engine (the headless run, ./scripts/spec.ps1 -Full, covers the rest in parallel).
--
-- Loot Goblins: t.studioTest(name, fn) is a single test that needs Roblox part properties or model bounds. Studio runs it
-- like t.test; the headless run (run({ headless = true }), scripts/spec.luau) lists it as a Studio-only case instead, and
-- run({ studioOnly = true }) runs these cases too, without the rest of their spec.
local Runner = {}

Runner.QUICK_STRIDE = 4

function Runner.run(options)
	options = options or {}
	local full = options.full == true
	local results = { passed = 0, failed = 0, failures = {}, names = {}, timings = {}, full = full, studioCases = {} }
	local t = { full = full }
	function t.range(first, last, step)
		step = step or 1
		local list = {}
		local stride = full and step or step * Runner.QUICK_STRIDE
		local value = first
		while value <= last + 1e-9 do
			table.insert(list, value)
			value += stride
		end
		local far = first + math.floor((last - first) / step + 1e-9) * step -- the full sweep's last value
		if #list > 0 and list[#list] < far - 1e-9 then
			table.insert(list, far) -- the quick tier keeps the far end of the sweep
		end
		return list
	end
	function t.ok(condition, message)
		if not condition then
			error(message or "expected true", 2)
		end
	end
	function t.eq(actual, expected, message)
		if actual ~= expected then
			error(
				string.format(
					"%s: expected %s, got %s",
					message or "values differ",
					tostring(expected),
					tostring(actual)
				),
				2
			)
		end
	end
	local currentSpec = ""
	local studioCasesOnly = false -- run({ studioOnly = true }) in a spec that is not marked studio-only
	function t.test(name, fn)
		if studioCasesOnly then
			return
		end
		local started = os.clock()
		local ok, err = pcall(fn)
		table.insert(results.timings, { currentSpec .. ": " .. name, os.clock() - started })
		if ok then
			results.passed += 1
		else
			results.failed += 1
			table.insert(results.failures, name .. ": " .. tostring(err))
		end
		table.insert(results.names, (ok and "PASS " or "FAIL ") .. name)
	end
	function t.studioTest(name, fn)
		if options.headless then
			table.insert(results.studioCases, name)
		else
			local casesOnly = studioCasesOnly
			studioCasesOnly = false
			t.test(name, fn)
			studioCasesOnly = casesOnly
		end
	end
	local only
	if options.only then
		only = {}
		for _, name in ipairs(options.only) do
			only[name] = true
		end
	end
	local specs, casesOnly = {}, {}
	for _, spec in ipairs(script.Parent:WaitForChild("Specs"):GetChildren()) do
		local ok, source = pcall(function()
			return spec.Source
		end)
		local studio = ok and string.find("\n" .. source, "\n%-%- spec: studio%-only") ~= nil
		local studioCases = ok and string.find(source, "t%.studioTest") ~= nil
		if (only == nil or only[spec.Name]) and (not options.studioOnly or studio or studioCases) then
			table.insert(specs, spec)
			casesOnly[spec] = options.studioOnly == true and not studio
		end
	end
	table.sort(specs, function(a, b)
		return a.Name < b.Name
	end)
	for _, spec in ipairs(specs) do
		if spec:IsA("ModuleScript") then
			currentSpec = spec.Name
			studioCasesOnly = casesOnly[spec]
			local ok, err = pcall(function()
				require(spec)(t)
			end)
			if not ok then
				results.failed += 1
				table.insert(results.failures, spec.Name .. " (loading): " .. tostring(err))
			end
			studioCasesOnly = false
		end
	end
	table.sort(results.timings, function(a, b)
		return a[2] > b[2]
	end)
	results.summary =
		string.format("%d passed, %d failed, %s tier", results.passed, results.failed, full and "full" or "quick")
	if #results.studioCases > 0 then
		results.summary ..= string.format(
			"; %d Studio-only cases:\n%s",
			#results.studioCases,
			table.concat(results.studioCases, "\n")
		)
	end
	if #results.failures > 0 then
		results.summary ..= "\n" .. table.concat(results.failures, "\n")
	end
	return results
end

return Runner
