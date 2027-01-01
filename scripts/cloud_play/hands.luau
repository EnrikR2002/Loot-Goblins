--!nocheck
-- What a player can do: keys, taps and drags, sent through the same doors Roblox uses.
local W = require("./world")
local S = require("./services")
local G = require("./gui")
local R, P = W.R, W.P
local Enum, Vector2, Vector3 = R.Enum, R.Vector2, R.Vector3
local H = {}

local function uis()
	return W.service(W.game, "UserInputService")
end
local function code(name)
	local ok, key = pcall(function()
		return Enum.KeyCode[name]
	end)
	return ok and key or error(`There is no key called {name}`, 0)
end
local function act(input, state)
	local list = {}
	for _, item in S.actions do
		for _, want in item.inputs do
			if want == input.KeyCode or want == input.UserInputType then
				table.insert(list, item)
				break
			end
		end
	end
	table.sort(list, function(a, b)
		return if a.priority == b.priority then a.order > b.order else a.priority > b.priority
	end)
	for _, item in list do
		local before = W.realm
		W.realm = item.realm
		local ok, answer = pcall(item.fn, item.name, state, input)
		W.realm = before
		if not ok then
			W.problem(`[client] {answer}`)
		end
		if answer ~= Enum.ContextActionResult.Pass then
			return true
		end
	end
	return false
end
local down = {}
function H.press(name)
	local pad = string.find(name, "^Button") or string.find(name, "^DPad")
	local input = S.input(if pad then Enum.UserInputType.Gamepad1 else Enum.UserInputType.Keyboard, code(name))
	down[name], S.keys[name], S.last = input, true, input.UserInputType
	local used = act(input, Enum.UserInputState.Begin)
	W.fire(uis(), "InputBegan", input, used)
	if name == "Space" and not used then
		W.fire(uis(), "JumpRequest")
	end
	W.flush()
end
function H.release(name)
	local input = down[name]
	if input then
		down[name], S.keys[name] = nil, nil
		input.UserInputState = Enum.UserInputState.End
		local used = act(input, Enum.UserInputState.End)
		W.fire(uis(), "InputEnded", input, used)
		W.flush()
	end
end

local function button(inst)
	local at = inst
	while at do
		if W.classes(at[P].class).GuiButton then
			return at
		end
		at = at[P].parent
	end
	return nil
end
local finger
function H.down(x, y)
	S.mouse = Vector2.new(x, y)
	local touch = S.device == "touch"
	local input = S.input(if touch then Enum.UserInputType.Touch else Enum.UserInputType.MouseButton1, nil, Vector3.new(x, y, 0))
	S.last = input.UserInputType
	S.keys.MouseButton1 = not touch
	local front = G.at(nil, x, y)
	local hit, used
	for _, inst in front do
		if W.classes(inst[P].class).GuiButton or inst.Active then
			hit, used = inst, true
			break
		end
	end
	finger = { input = input, front = front, hit = hit, used = used == true }
	for _, inst in front do
		W.fire(inst, "InputBegan", input)
	end
	if hit and W.classes(hit[P].class).GuiButton then
		W.fire(hit, "MouseButton1Down", x, y)
	end
	if not used then
		used = act(input, Enum.UserInputState.Begin)
	end
	W.fire(uis(), "InputBegan", input, used == true)
	if touch then
		W.fire(uis(), "TouchStarted", input, used == true)
	end
	W.flush()
	return hit
end
function H.move(x, y)
	local was = S.mouse
	S.mouse = Vector2.new(x, y)
	if finger then
		local input = finger.input
		input.Position, input.Delta = Vector3.new(x, y, 0), Vector3.new(x - was.X, y - was.Y, 0)
		input.UserInputState = Enum.UserInputState.Change
		input.Changed:Fire("Position")
		for _, inst in finger.front do
			W.fire(inst, "InputChanged", input)
		end
		W.fire(uis(), "InputChanged", input, finger.used)
		W.fire(uis(), "TouchMoved", input, finger.used)
		if S.device ~= "touch" then
			local mouse = S.input(Enum.UserInputType.MouseMovement, nil, input.Position)
			mouse.Delta = input.Delta
			W.fire(uis(), "InputChanged", mouse, finger.used)
		end
	end
	W.flush()
end
function H.up()
	if not finger then
		return
	end
	local input, hit = finger.input, finger.hit
	local x, y = S.mouse.X, S.mouse.Y
	S.keys.MouseButton1 = nil
	input.UserInputState = Enum.UserInputState.End
	input.Changed:Fire("UserInputState")
	for _, inst in finger.front do
		W.fire(inst, "InputEnded", input)
	end
	if hit and W.classes(hit[P].class).GuiButton then
		W.fire(hit, "MouseButton1Up", x, y)
		if table.find(G.at(nil, x, y), hit) then
			W.fire(hit, "MouseButton1Click")
			W.fire(hit, "Activated", input, 1)
		end
	else
		act(input, Enum.UserInputState.End)
	end
	W.fire(uis(), "InputEnded", input, finger.used)
	W.fire(uis(), "TouchEnded", input, finger.used)
	if S.device == "touch" and not finger.used then
		W.fire(uis(), "TouchTap", { Vector2.new(x, y) }, false)
	end
	finger = nil
	W.flush()
end

-- Everything the player can read or press right now, front first.
function H.screen()
	local list = {}
	local inset = S.inset or 58
	local screens = G.screens(S.player)
	for i = #screens, 1, -1 do
		local order = G.order(screens[i])
		for j = #order, 1, -1 do
			local item = order[j]
			local inst, b, c = item.inst, item.box, item.clip
			local class = inst[P].class
			local text = W.property(class, "TextSize") and G.plain(inst.Text) or ""
			local press = W.classes(class).GuiButton == true
			if item.fade > 0.05 and (press or text ~= "" and inst.TextTransparency < 0.9) and b[3] > 1 and b[4] > 1 then
				local cx, cy = b[1] + b[3] / 2, b[2] + b[4] / 2
				local inside = cx >= 0 and cy >= -inset and cx <= S.viewport.X and cy <= S.viewport.Y - inset and (not c or cx >= c[1] and cy >= c[2] and cx <= c[3] and cy <= c[4])
				if inside then
					table.insert(list, { inst = inst, text = text, press = press, x = cx, y = cy, w = b[3], h = b[4], size = text ~= "" and (G.sizeOfText(inst, Vector2.new(select(3, G.inner(inst, b))), b[5])) or nil })
				end
			end
		end
	end
	return list
end
-- Finds a button by the words on it, or by its name, and presses its middle.
function H.find(words)
	local want, loose = string.lower(words), nil
	for _, item in H.screen() do
		local target = button(item.inst)
		if target then
			local text, name = string.lower(item.text), string.lower(item.inst.Name)
			if text == want or name == want or string.lower(target.Name) == want then
				return target
			elseif text ~= "" and string.find(text, want, 1, true) then
				loose = loose or target
			end
		end
	end
	return loose
end
function H.tap(target)
	local x, y
	if type(target) == "string" then
		local found = H.find(target)
		if not found then
			return nil, `nothing on screen to press says "{target}"`
		end
		local b = G.box(found)
		x, y = b[1] + b[3] / 2, b[2] + b[4] / 2
		local hit = H.down(x, y)
		if hit ~= found then
			H.up()
			return nil, `"{target}" is covered by {hit and hit:GetFullName() or "nothing that takes a press"}`
		end
	else
		x, y = target.X, target.Y - (S.inset or 58)
		H.down(x, y)
	end
	return true
end

return H
