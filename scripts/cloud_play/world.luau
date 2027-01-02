--!native
--!nocheck
-- Instances, events and time for cloud-play: just enough of Roblox to run a game's own scripts without Roblox.
-- An instance here is a table that behaves like one. Defaults and valid property names come from Lune's copy of Roblox's
-- class list, so a misspelt property fails here as it does in Roblox.
local R = require("@lune/roblox")
local db = R.getReflectionDatabase()
local Enum, CFrame, Vector3, Vector2, UDim2 = R.Enum, R.CFrame, R.Vector3, R.Vector2, R.UDim2

local W = { joints = 0, now = 0, frame = 0, problems = {}, gaps = {}, lines = {}, realm = "server", R = R }
local P = {} -- the key of an instance's private state
W.P = P
W.guiVersion = 0

-- What went wrong, once per message with a count: a script error, or a part of Roblox that is not here.
local function note(list, text)
	local at = list[text]
	if at then
		at.count += 1
	else
		at = { text = text, count = 1, at = W.now }
		list[text] = at
		table.insert(list, at)
	end
end
function W.problem(text)
	note(W.problems, tostring(text))
end
function W.gap(text)
	note(W.gaps, text)
end

-- Time ---------------------------------------------------------------------------------------------------------------
local waiting, deferred, serial = {}, {}, 0
local cancelled = setmetatable({}, { __mode = "k" })
local realmOf = setmetatable({}, { __mode = "k" })

local function resume(thread, ...)
	if cancelled[thread] or coroutine.status(thread) ~= "suspended" then
		return
	end
	local before = W.realm
	W.realm = realmOf[thread] or before
	local ok, why = coroutine.resume(thread, ...)
	W.realm = before
	if not ok then
		W.problem(`[{realmOf[thread] or before}] {why}\n{debug.traceback(thread)}`)
	end
end
W.resume = resume

local function thread(fn)
	if type(fn) == "thread" then
		return fn
	end
	local made = coroutine.create(fn)
	realmOf[made] = W.realm
	return made
end
local function at(when, item)
	serial += 1
	item.when, item.serial = when, serial
	local low, high = 1, #waiting + 1
	while low < high do
		local mid = (low + high) // 2
		if waiting[mid].when <= when then
			low = mid + 1
		else
			high = mid
		end
	end
	table.insert(waiting, low, item)
end
local task = {}
W.task = task
function task.spawn(fn, ...)
	local made = thread(fn)
	resume(made, ...)
	return made
end
function task.defer(fn, ...)
	local made = thread(fn)
	table.insert(deferred, { made, table.pack(...) })
	return made
end
function task.delay(seconds, fn, ...)
	local made = thread(fn)
	at(W.now + math.max(0, seconds or 0), { thread = made, args = table.pack(...) })
	return made
end
function task.wait(seconds)
	local me, from = coroutine.running(), W.now
	at(W.now + math.max(0, seconds or 0), { thread = me, args = nil, from = from })
	return coroutine.yield()
end
function task.cancel(made)
	cancelled[made] = true
end
function task.synchronize() end
function task.desynchronize() end

function W.flush()
	local rounds = 0
	while #deferred > 0 and rounds < 80 do
		rounds += 1
		local batch = deferred
		deferred = {}
		for _, item in batch do
			resume(item[1], table.unpack(item[2], 1, item[2].n))
		end
	end
end
function W.wake()
	local due = 0
	while waiting[due + 1] and waiting[due + 1].when <= W.now + 1e-6 do
		due += 1
	end
	if due == 0 then
		return
	end
	local ready = table.move(waiting, 1, due, 1, {})
	waiting = table.move(waiting, due + 1, #waiting, 1, {})
	for _, item in ready do
		if item.args then
			resume(item.thread, table.unpack(item.args, 1, item.args.n))
		else
			resume(item.thread, W.now - item.from)
		end
	end
end

-- Events -------------------------------------------------------------------------------------------------------------
local Signal, Connection = {}, {}
Signal.__index, Connection.__index = Signal, Connection
Signal.__tostring = function(self)
	return "Signal " .. self.name
end
W.Signal, W.Connection = Signal, Connection
function W.signal(name)
	return setmetatable({ name = name, list = {} }, Signal)
end
function Signal:Connect(fn)
	assert(type(fn) == "function", "Attempt to connect failed: Passed value is not a function")
	local link = setmetatable({ Connected = true, fn = fn, signal = self, realm = W.realm }, Connection)
	table.insert(self.list, link)
	if self.held then -- messages that came before anyone listened
		local held = self.held
		self.held = nil
		for _, args in held do
			task.defer(link.fn, table.unpack(args, 1, args.n))
		end
	end
	return link
end
function Signal:Send(...)
	if #self.list == 0 then
		self.held = self.held or {}
		table.insert(self.held, table.pack(...))
	else
		self:Fire(...)
	end
end
Signal.ConnectParallel = Signal.Connect
function Signal:Once(fn)
	local link
	link = self:Connect(function(...)
		link:Disconnect()
		fn(...)
	end)
	return link
end
function Signal:Wait()
	local me = coroutine.running()
	local link
	link = self:Connect(function(...)
		link:Disconnect()
		resume(me, ...)
	end)
	return coroutine.yield()
end
function Signal:Fire(...)
	if #self.list == 0 then
		return
	end
	for _, link in table.clone(self.list) do
		if link.Connected then
			local before = W.realm
			W.realm = link.realm
			local from = W.times and os.clock()
			task.spawn(link.fn, ...)
			if from then
				local where = debug.info(link.fn, "s") .. ":" .. debug.info(link.fn, "l")
				W.times[where] = (W.times[where] or 0) + os.clock() - from
			end
			W.realm = before
		end
	end
end
function Connection:Disconnect()
	if self.Connected then
		self.Connected = false
		local found = table.find(self.signal.list, self)
		if found then
			table.remove(self.signal.list, found)
		end
	end
end

-- Instances ----------------------------------------------------------------------------------------------------------
local SIGNALS = {}
for name in string.gmatch(
	[[Changed ChildAdded ChildRemoved DescendantAdded DescendantRemoving AncestryChanged AttributeChanged Destroying Touched
	TouchEnded Died HealthChanged StateChanged FreeFalling Jumping Running Seated MoveToFinished AnimationPlayed Activated
	Deactivated MouseButton1Click MouseButton1Down MouseButton1Up MouseButton2Click MouseButton2Down MouseButton2Up MouseEnter
	MouseLeave MouseMoved MouseWheelForward MouseWheelBackward InputBegan InputChanged InputEnded TouchTap TouchLongPress TouchPan
	TouchPinch TouchSwipe TouchStarted TouchMoved TouchEnded TouchTapInWorld SelectionGained SelectionLost SelectionChanged
	Focused FocusLost ReturnPressedFromOnScreenKeyboard OnServerEvent OnClientEvent Event Heartbeat Stepped RenderStepped PreRender
	PreAnimation PreSimulation PostSimulation PlayerAdded PlayerRemoving PlayerMembershipChanged CharacterAdded CharacterRemoving
	CharacterAppearanceLoaded Chatted Idled OnTeleport Triggered TriggerEnded PromptShown PromptHidden PromptTriggered
	PromptTriggerEnded PromptButtonHoldBegan PromptButtonHoldEnded MouseClick MouseHoverEnter MouseHoverLeave Ended Loaded Paused
	Played Resumed Stopped DidLoop Completed LastInputTypeChanged WindowFocused WindowFocusReleased JumpRequest TextBoxFocused
	TextBoxFocusReleased GamepadConnected GamepadDisconnected MenuOpened MenuClosed PromptProductPurchaseFinished
	PromptGamePassPurchaseFinished PromptPurchaseFinished PromptPremiumPurchaseFinished TeleportInitFailed
	LocalPlayerArrivedFromTeleport GameInviteConfirmed UserCaptureSaved CaptureBegan CaptureEnded PageEnter PageLeave Stopping
	KeyframeReached PerformanceStatsUpdated GraphicsQualityChangeRequest UpdateAvailable Close ServiceAdded ItemAdded LightingChanged
	LocalToolEquipped LocalToolUnequipped Equipped Unequipped FinishedReplicating ScreenOrientation MessageReceived
	PromptOpened PromptClosed InterpolationThrottlingChanged MicroProfilerEnabled]],
	"%S+"
) do
	SIGNALS[name] = true
end

local ancestry, chains, members, defaults = {}, {}, {}, {}
-- classes("Part").BasePart is true; chain("Part") lists Part first and Instance last.
local function classes(class)
	local list = ancestry[class]
	if not list then
		list = {}
		local order = {}
		local at = db:GetClass(class)
		if not at then
			error(`Unable to create an Instance of type "{class}"`, 0)
		end
		while at do
			table.insert(order, at.Name)
			list[at.Name] = true
			at = at.Superclass and db:GetClass(at.Superclass) or nil
		end
		ancestry[class], chains[class] = list, order
	end
	return list
end
local function chain(class)
	classes(class)
	return chains[class]
end
W.classes = classes

-- What Instance.new gives where the class list has nothing or something older.
W.fallback = {
	TextSize = 14, AbsoluteRotation = 0, Velocity = Vector3.zero, AssemblyLinearVelocity = Vector3.zero, AssemblyAngularVelocity = Vector3.zero,
	AssemblyMass = 1, Mass = 1, TimeLength = 1, IsLoaded = true, IsPlaying = false, TimePosition = 0, MoveDirection = Vector3.zero,
	FloorMaterial = Enum.Material.Air, TextFits = true, ContentText = "", CurrentPhysicalProperties = R.PhysicalProperties.new(Enum.Material.Plastic),
	AbsoluteCanvasSize = Vector2.zero, AbsoluteWindowSize = Vector2.zero, AccountAge = 400, FollowUserId = 0, LocaleId = "en-us", GuiState = Enum.GuiState.Idle,
	CameraMinZoomDistance = 0.5, CameraMaxZoomDistance = 128, RequestQueueSize = 0, WaterTransparency = 0.3, WaterReflectance = 1, WaterColor = R.Color3.fromRGB(12, 84, 92), ClockTime = 14, FogEnd = 100000, FogStart = 0, FogColor = R.Color3.fromRGB(192, 192, 192),
	OutdoorAmbient = R.Color3.fromRGB(128, 128, 128), Ambient = R.Color3.new(0, 0, 0), Brightness = 2, Gravity = 196.2, LocalTransparencyModifier = 0, PlaybackLoudness = 0, Transform = CFrame.identity, HasEverUsedVR = false, Rotation = 0, Active = false, Heat = 5, Size = 5,
	IsLoadedProperty = true, RespawnTime = 3, MaxPlayers = 12, PreferredPlayers = 12, Shape = Enum.PartType.Block, HoldDuration = 0,
}
local NOTHING = {}
local function property(class, key)
	local at = members[class]
	if not at then
		at = {}
		members[class] = at
	end
	if at[key] == nil then
		local found = false
		for _, name in chain(class) do
			if db:GetClass(name).Properties[key] then
				found = true
				break
			end
		end
		at[key] = found
	end
	return at[key]
end
W.property = property
local samples = {}
local function default(class, key)
	local at = defaults[class]
	if not at then
		at = {}
		defaults[class] = at
	end
	local value = at[key]
	if value == nil then
		if samples[class] == nil then
			local ok, made = pcall(R.Instance.new, class)
			samples[class] = ok and made or false
		end
		local ok, got = false, nil
		if key == "TextSize" then
			got = 14
		elseif samples[class] then
			ok, got = pcall(function()
				return samples[class][key]
			end)
		end
		if not ok and key ~= "TextSize" then
			got = nil
		end
		if got == nil then
			got = W.fallback[key]
		end
		if key == "Name" then
			got = class
		end
		value = if got == nil then NOTHING else got
		at[key] = value
	end
	if value == NOTHING then
		return nil
	end
	return value
end
W.default = default

local MT, methods, getters, setters = {}, {}, {}, {}
W.methods, W.getters, W.setters, W.MT = methods, getters, setters, MT
local lookups = { {}, {}, {} }
local function member(from, index, class, key)
	local at = lookups[index][class]
	if not at then
		at = {}
		lookups[index][class] = at
	end
	local got = at[key]
	if got == nil then
		got = false
		for _, name in chain(class) do
			if from[name] and from[name][key] then
				got = from[name][key]
				break
			end
		end
		at[key] = got
	end
	return got
end

function W.is(value)
	return type(value) == "table" and rawget(value, P) ~= nil
end
local ids = 0
local function make(class, name)
	ids += 1
	classes(class)
	local self = setmetatable({ [P] = { class = class, props = {}, children = {}, id = ids, name = name } }, MT)
	return self
end
W.make = make

local function signal(state, key)
	local list = state.signals
	if not list then
		list = {}
		state.signals = list
	end
	local found = list[key]
	if not found then
		found = W.signal(key)
		list[key] = found
	end
	return found
end
function W.fire(inst, key, ...)
	local list = inst[P].signals
	local found = list and list[key]
	if found then
		found:Fire(...)
	end
end
local function changed(self, state, key)
	local list = state.signals
	if list then
		if list["@" .. key] then
			list["@" .. key]:Fire()
		end
		if list.Changed then
			if key ~= "Value" and classes(state.class).ValueBase then
				return
			end
			list.Changed:Fire(if classes(state.class).ValueBase then state.props.Value else key)
		end
	end
end
W.changed = function(self, key)
	changed(self, self[P], key)
end

local function child(state, key)
	for _, c in state.children do
		if (c[P].name or c[P].class) == key then
			return c
		end
	end
	return nil
end

MT.__index = function(self, key)
	local state = rawget(self, P)
	local value = state.props[key]
	if value ~= nil then
		return value
	end
	if key == "Parent" then
		return state.parent
	elseif key == "Name" then
		return state.name or state.class
	elseif key == "ClassName" then
		return state.class
	end
	local class = state.class
	local found = member(getters, 1, class, key)
	if found then
		return found(self, state)
	end
	found = member(methods, 2, class, key)
	if found then
		return found
	end
	if property(class, key) or W.fallback[key] ~= nil and key ~= "Size" and key ~= "Rotation" then
		return default(class, key)
	end
	if SIGNALS[key] then
		return signal(state, key)
	end
	found = child(state, key)
	if found then
		return found
	end
	if type(key) == "string" and W.service and W.service(self, key) then
		return W.service(self, key)
	end
	found = W.missing and W.missing(self, class, key)
	if found then
		return found
	end
	error(`{key} is not a valid member of {class} "{self:GetFullName()}"`, 2)
end

local function inGame(inst)
	local at = inst
	while at do
		if at == W.game then
			return true
		end
		at = at[P].parent
	end
	return false
end
W.inGame = inGame
local function tell(inst, key, ...)
	local at = inst[P].parent
	while at do
		W.fire(at, key, ...)
		at = at[P].parent
	end
end
W.entered, W.left = {}, {} -- callbacks when an instance joins or leaves the game
local function walk(inst, fn)
	fn(inst)
	for _, c in table.clone(inst[P].children) do
		walk(c, fn)
	end
end
W.walk = walk
local function setParent(self, state, parent)
	local old = state.parent
	if old == parent then
		return
	end
	if state.gone and parent then
		error(`The Parent property of {self.Name} is locked, current parent: NULL, new parent {parent.Name}`, 3)
	end
	if parent and (parent == self or parent:IsDescendantOf(self)) then
		error(`Attempt to set parent of {self.Name} to {parent.Name} would result in circular reference`, 3)
	end
	W.guiVersion += 1
	local was = old and inGame(old)
	if old then
		walk(self, function(inst)
			tell(self, "DescendantRemoving", inst)
		end)
		local list = old[P].children
		table.remove(list, table.find(list, self))
	end
	state.parent = parent
	if parent then
		table.insert(parent[P].children, self)
	end
	local is = parent and inGame(parent)
	if was ~= is then
		walk(self, function(inst)
			for _, fn in is and W.entered or W.left do
				fn(inst, inst[P])
			end
		end)
	end
	if old then
		W.fire(old, "ChildRemoved", self)
	end
	if parent then
		W.fire(parent, "ChildAdded", self)
		walk(self, function(inst)
			tell(self, "DescendantAdded", inst)
		end)
	end
	walk(self, function(inst)
		W.fire(inst, "AncestryChanged", self, parent)
	end)
	changed(self, state, "Parent")
end

MT.__newindex = function(self, key, value)
	local state = rawget(self, P)
	if key == "Parent" then
		return setParent(self, state, value)
	elseif key == "Name" then
		if state.name ~= value then
			state.name = value
			changed(self, state, "Name")
		end
		return
	end
	local class = state.class
	local set = member(setters, 3, class, key)
	if set then
		return set(self, state, value)
	end
	if not property(class, key) and W.fallback[key] == nil then
		error(`{key} is not a valid member of {class} "{self:GetFullName()}"`, 2)
	end
	local before = state.props[key]
	if before == value and value ~= nil then
		return
	end
	local want = default(class, key)
	if want ~= nil and value ~= nil then
		local a, b = typeof(want), W.typeof(value)
		if a == "EnumItem" and b == "string" then
			local ok, item = pcall(function()
				return Enum[tostring(want.EnumType)][value]
			end)
			value = ok and item or value
		elseif a == "number" and b == "string" and tonumber(value) then
			value = tonumber(value)
		elseif a == "string" and b == "number" then
			value = tostring(value)
		elseif a ~= b and a ~= "EnumItem" and a ~= "Content" and a ~= "BrickColor" and b ~= "Instance" then
			error(`Unable to assign property {key}. {a} expected, got {b}`, 2)
		end
	end
	state.props[key] = value
	if key == "Part0" or key == "Part1" or key == "Attachment0" or key == "Attachment1" or key == "Anchored" or key == "Enabled" and W.joints then
		W.joints += 1
	end
	if classes(class).GuiBase or classes(class).UIBase then
		W.guiVersion += 1
	end
	changed(self, state, key)
end
MT.__tostring = function(self)
	return self.Name
end
MT.__iter = nil

-- Properties nobody sets: the layout works them out, and whoever listens hears of it once a frame.
local WORKED_OUT = { AbsoluteSize = true, AbsolutePosition = true, AbsoluteContentSize = true, AbsoluteCanvasSize = true, AbsoluteWindowSize = true, TextBounds = true, TextFits = true, AbsoluteRotation = true }
local watched = setmetatable({}, { __mode = "k" })
function W.watch(inst, name)
	watched[inst] = watched[inst] or {}
	if watched[inst][name] == nil then
		local ok, now = pcall(function()
			return inst[name]
		end)
		watched[inst][name] = ok and now or false
	end
end
local toldAt = -1
function W.tellLayout()
	local rounds = 0
	while toldAt ~= W.guiVersion and rounds < 4 do -- hearing of a size may change another
		toldAt = W.guiVersion
		rounds += 1
		for inst, names in table.clone(watched) do
			if inst[P].parent then
				for name, was in names do
					local now = inst[name]
					if now ~= was then
						names[name] = now
						changed(inst, inst[P], name)
					end
				end
			end
		end
		W.flush()
	end
end
methods.Instance = {
	GetFullName = function(self)
		local parts, at = {}, self
		while at and at ~= W.game do
			table.insert(parts, 1, at.Name)
			at = at[P].parent
		end
		return table.concat(parts, ".")
	end,
	IsA = function(self, class)
		return classes(self[P].class)[class] == true
	end,
	GetChildren = function(self)
		return table.clone(self[P].children)
	end,
	GetDescendants = function(self)
		local list = {}
		local function add(inst)
			for _, c in inst[P].children do
				table.insert(list, c)
				add(c)
			end
		end
		add(self)
		return list
	end,
	FindFirstChild = function(self, name, deep)
		local found = child(self[P], name)
		if found or not deep then
			return found
		end
		for _, c in self[P].children do
			found = c:FindFirstChild(name, true)
			if found then
				return found
			end
		end
		return nil
	end,
	WaitForChild = function(self, name, timeout)
		local from = W.now
		while true do
			local found = child(self[P], name) or W.service and W.service(self, name)
			if found then
				return found
			end
			if timeout and W.now - from >= timeout then
				return nil
			end
			if not timeout and W.now - from > 5 and W.now - from < 5.05 then
				W.gap(`Infinite yield possible on '{self:GetFullName()}:WaitForChild("{name}")'`)
			end
			task.wait(1 / 60)
		end
	end,
	FindFirstChildOfClass = function(self, class)
		for _, c in self[P].children do
			if c[P].class == class then
				return c
			end
		end
		return nil
	end,
	FindFirstChildWhichIsA = function(self, class, deep)
		for _, c in if deep then self:GetDescendants() else self[P].children do
			if classes(c[P].class)[class] then
				return c
			end
		end
		return nil
	end,
	FindFirstAncestor = function(self, name)
		local at = self[P].parent
		while at do
			if at.Name == name then
				return at
			end
			at = at[P].parent
		end
		return nil
	end,
	FindFirstAncestorOfClass = function(self, class)
		local at = self[P].parent
		while at do
			if at[P].class == class then
				return at
			end
			at = at[P].parent
		end
		return nil
	end,
	FindFirstAncestorWhichIsA = function(self, class)
		local at = self[P].parent
		while at do
			if classes(at[P].class)[class] then
				return at
			end
			at = at[P].parent
		end
		return nil
	end,
	IsDescendantOf = function(self, other)
		local at = self[P].parent
		while at do
			if at == other then
				return true
			end
			at = at[P].parent
		end
		return other == nil
	end,
	IsAncestorOf = function(self, other)
		return other:IsDescendantOf(self)
	end,
	GetAttribute = function(self, name)
		local list = self[P].attributes
		return list and list[name]
	end,
	GetAttributes = function(self)
		return table.clone(self[P].attributes or {})
	end,
	SetAttribute = function(self, name, value)
		local state = self[P]
		state.attributes = state.attributes or {}
		if state.attributes[name] ~= value then
			state.attributes[name] = value
			W.fire(self, "AttributeChanged", name)
			W.fire(self, "#" .. name)
		end
	end,
	GetAttributeChangedSignal = function(self, name)
		return signal(self[P], "#" .. name)
	end,
	GetPropertyChangedSignal = function(self, name)
		if WORKED_OUT[name] then
			W.watch(self, name)
		end
		return signal(self[P], "@" .. name)
	end,
	Destroy = function(self)
		if self[P].gone then
			return
		end
		walk(self, function(inst)
			W.fire(inst, "Destroying")
		end)
		setParent(self, self[P], nil)
		walk(self, function(inst)
			local state = inst[P]
			state.gone = true
			for _, found in state.signals or {} do
				for _, link in found.list do
					link.Connected = false
				end
				found.list = {}
			end
		end)
	end,
	ClearAllChildren = function(self)
		for _, c in self:GetChildren() do
			c:Destroy()
		end
	end,
	Clone = function(self)
		local copies = {}
		local function copy(inst)
			local from = inst[P]
			if from.props.Archivable == false then
				return nil
			end
			local made = make(from.class, from.name)
			local to = made[P]
			to.props = table.clone(from.props)
			to.attributes = from.attributes and table.clone(from.attributes)
			to.tags = from.tags and table.clone(from.tags)
			to.extra, to.source, to.pivot, to.scale, to.font = from.extra, from.source, from.pivot, from.scale, from.font
			copies[inst] = made
			for _, c in from.children do
				local got = copy(c)
				if got then
					got[P].parent = made
					table.insert(to.children, got)
				end
			end
			return made
		end
		local top = copy(self)
		for _, made in copies do
			for key, value in made[P].props do
				if copies[value] then
					made[P].props[key] = copies[value]
				end
			end
		end
		return top
	end,
	AddTag = function(self, tag)
		self[P].tags = self[P].tags or {}
		self[P].tags[tag] = true
		W.tagged(self, tag, true)
	end,
	RemoveTag = function(self, tag)
		if self[P].tags then
			self[P].tags[tag] = nil
		end
		W.tagged(self, tag, false)
	end,
	HasTag = function(self, tag)
		return self[P].tags ~= nil and self[P].tags[tag] == true
	end,
	GetTags = function(self)
		local list = {}
		for tag in self[P].tags or {} do
			table.insert(list, tag)
		end
		return list
	end,
	GetActor = function() end,
	GetDebugId = function(self)
		return "0_" .. self[P].id
	end,
	IsPropertyModified = function(self, key)
		return self[P].props[key] ~= nil
	end,
}
function W.tagged() end

W.Instance = {
	new = function(class, parent)
		local made = make(class)
		if parent then
			made.Parent = parent
		end
		return made
	end,
	fromExisting = function(inst)
		return inst:Clone()
	end,
}

local OWN = {}
W.OWN = OWN -- metatable -> the name typeof gives
OWN[MT], OWN[Signal], OWN[Connection] = "Instance", "RBXScriptSignal", "RBXScriptConnection"
function W.typeof(value)
	if type(value) == "table" then
		local meta = getmetatable(value)
		return meta and OWN[meta] or "table"
	end
	return typeof(value)
end
function W.type(value)
	if type(value) == "table" and OWN[getmetatable(value)] then
		return "userdata"
	end
	return type(value)
end

local function read(raw, key)
	return raw[key]
end
local SKIP = { Parent = true, Name = true, ClassName = true, Tags = true, Attributes = true, AttributesSerialize = true, UniqueId = true, HistoryId = true, SourceAssetId = true, Capabilities = true, PhysicsData = true, PhysicalConfigData = true, AeroMeshData = true }
-- The properties of a class that a file can hold: the rest always fail to read, which is slow a thousand times over.
local kept = {}
local function readable(class)
	local list = kept[class]
	if not list then
		list = {}
		local ok, sample = pcall(R.Instance.new, class)
		for _, name in chain(class) do
			for key, info in db:GetClass(name).Properties do
				if not SKIP[key] and (not ok or pcall(read, sample, key) or string.find(tostring(info.Datatype), "Ref")) then
					table.insert(list, key)
				end
			end
		end
		kept[class] = list
	end
	return list
end
-- Copies a built place (Lune's own instances) into the game.
function W.import(raw, parent)
	local made
	local class = raw.ClassName
	if parent == W.game and W.service(W.game, class) then
		made = W.service(W.game, class)
	else
		local ok, got = pcall(make, class, raw.Name)
		if not ok then
			return
		end
		made = got
	end
	local state = made[P]
	state.raw = raw
	for name, value in raw:GetAttributes() do
		state.attributes = state.attributes or {}
		state.attributes[name] = value
	end
	for _, tag in raw:GetTags() do
		state.tags = state.tags or {}
		state.tags[tag] = true
	end
	if classes(class).LuaSourceContainer then
		state.source = raw.Source
		if class ~= "ModuleScript" then
			pcall(function()
				state.props.Disabled = raw.Disabled
				state.props.RunContext = raw.RunContext
			end)
		end
	elseif class ~= "Folder" then
		for _, key in readable(class) do
			local ok, value = pcall(read, raw, key)
			if ok and value ~= nil then
				if typeof(value) == "Instance" then
					state.links = state.links or {}
					state.links[key] = value
				elseif value ~= default(class, key) then
					state.props[key] = value
				end
			end
		end
	end
	W.imported[raw] = made
	if not state.parent and made ~= W.game then
		state.parent = parent
		table.insert(parent[P].children, made)
	end
	for _, c in raw:GetChildren() do
		W.import(c, made)
	end
	return made
end
W.imported = {}
function W.linkImported()
	for _, made in W.imported do
		for key, raw in made[P].links or {} do
			made[P].props[key] = W.imported[raw]
		end
	end
end

return W
