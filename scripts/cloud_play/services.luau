--!native
--!nocheck
-- Parts, models, characters, the services a game asks for, input and simple physics for cloud-play.
local serde = require("@lune/serde")
local net = require("@lune/net")
local W = require("./world")
local R, P, methods, getters, setters, task = W.R, W.P, W.methods, W.getters, W.setters, W.task
local Enum, CFrame, Vector3, Vector2, Color3 = R.Enum, R.CFrame, R.Vector3, R.Vector2, R.Color3
local S = { cost = {}, services = {}, options = {}, keys = {}, mouse = Vector2.new(640, 360), device = "keyboard", viewport = Vector2.new(1280, 720) }

local function class(name, base)
	local T = base or {}
	T.__index = T
	W.OWN[T] = name
	return T
end

-- Values Lune does not have --------------------------------------------------------------------------------------------
local TweenInfo = class("TweenInfo")
function TweenInfo.new(t, style, direction, count, reverses, delay)
	return setmetatable({
		Time = t or 1, EasingStyle = style or Enum.EasingStyle.Quad, EasingDirection = direction or Enum.EasingDirection.Out,
		RepeatCount = count or 0, Reverses = reverses or false, DelayTime = delay or 0,
	}, TweenInfo)
end
local RaycastParams = class("RaycastParams")
function RaycastParams.new()
	return setmetatable({
		FilterDescendantsInstances = {}, FilterType = Enum.RaycastFilterType.Exclude, IgnoreWater = false, CollisionGroup = "Default",
		RespectCanCollide = false, BruteForceAllSlow = false,
	}, RaycastParams)
end
function RaycastParams:AddToFilter(more)
	for _, inst in if W.is(more) then { more } else more do
		table.insert(self.FilterDescendantsInstances, inst)
	end
end
local OverlapParams = class("OverlapParams")
function OverlapParams.new()
	return setmetatable({ FilterDescendantsInstances = {}, FilterType = Enum.RaycastFilterType.Exclude, MaxParts = 0, CollisionGroup = "Default" }, OverlapParams)
end
local Random = class("Random")
function Random.new(seed)
	local s, state = math.floor(seed or 7) % 4294967296, {}
	for i = 1, 4 do
		s = (s * 69069 + 1) % 4294967296
		state[i] = s
	end
	return setmetatable({ s = state }, Random)
end
function Random:NextNumber(min, max)
	local s = self.s
	local t = bit32.bxor(s[1], bit32.lshift(s[1], 11))
	s[1], s[2], s[3] = s[2], s[3], s[4]
	s[4] = bit32.bxor(s[4], bit32.rshift(s[4], 19), t, bit32.rshift(t, 8))
	local u = s[4] / 4294967296
	return if min == nil then u else min + (max - min) * u
end
function Random:NextInteger(min, max)
	return min + math.floor(self:NextNumber() * (max - min + 1))
end
function Random:NextUnitVector()
	local z, a = self:NextNumber(-1, 1), self:NextNumber(0, 2 * math.pi)
	local r = math.sqrt(1 - z * z)
	return Vector3.new(r * math.cos(a), r * math.sin(a), z)
end
function Random:Shuffle(list)
	for i = #list, 2, -1 do
		local j = self:NextInteger(1, i)
		list[i], list[j] = list[j], list[i]
	end
end
function Random:Clone()
	return setmetatable({ s = table.clone(self.s) }, Random)
end
local DateTime = class("DateTime")
function DateTime.fromUnixTimestamp(t)
	return setmetatable({ UnixTimestamp = math.floor(t), UnixTimestampMillis = math.floor(t * 1000) }, DateTime)
end
function DateTime.fromUnixTimestampMillis(t)
	return DateTime.fromUnixTimestamp(t / 1000)
end
S.epoch = 1798200000
S.run = 0 -- tells one play on a kept save from the next; 0 without a save
function DateTime.now()
	return DateTime.fromUnixTimestamp(S.epoch + W.now)
end
function DateTime:ToUniversalTime()
	local d = os.date("!*t", self.UnixTimestamp)
	return { Year = d.year, Month = d.month, Day = d.day, Hour = d.hour, Minute = d.min, Second = d.sec, Millisecond = 0 }
end
DateTime.ToLocalTime = DateTime.ToUniversalTime
function DateTime:FormatUniversalTime(format)
	return os.date("!%Y-%m-%d", self.UnixTimestamp)
end
S.values = { TweenInfo = TweenInfo, RaycastParams = RaycastParams, OverlapParams = OverlapParams, Random = Random, DateTime = DateTime }

-- Parts and models -----------------------------------------------------------------------------------------------------
local function frame(part)
	return part[P].props.CFrame or CFrame.identity
end
local solid, stale = {}, {} -- parts in the game, and those that moved since the last ray
local function move(part, cf)
	local state = part[P]
	if state.props.CFrame ~= cf then
		state.props.CFrame = cf
		if solid[part] then
			stale[part] = true
		end
		W.changed(part, "CFrame")
		W.changed(part, "Position")
	end
end
S.move = move
local function degrees(cf)
	local x, y, z = cf:ToOrientation()
	return Vector3.new(math.deg(x), math.deg(y), math.deg(z))
end
local spin = { Position = 1, Orientation = 1, Rotation = 1 }
getters.BasePart = {
	CFrame = frame,
	Position = function(self)
		return frame(self).Position
	end,
	Orientation = function(self)
		return degrees(frame(self))
	end,
	Rotation = function(self)
		return degrees(frame(self))
	end,
	AssemblyRootPart = function(self)
		return S.rootOf(self)
	end,
	AssemblyLinearVelocity = function(self)
		return S.rootOf(self)[P].velocity or Vector3.zero
	end,
	AssemblyCenterOfMass = function(self)
		return frame(self).Position
	end,
	Mass = function(self)
		local s = self.Size
		return s.X * s.Y * s.Z * 0.7
	end,
	AssemblyMass = function()
		return 12
	end,
	PivotOffset = function(self, state)
		return state.props.PivotOffset or CFrame.identity
	end,
	ExtentsSize = function(self)
		return self.Size
	end,
	BrickColor = function(self)
		return R.BrickColor.new(self.Color)
	end,
}
getters.BasePart.Velocity = getters.BasePart.AssemblyLinearVelocity
setters.BasePart = {
	Anchored = function(self, state, on)
		if self.Anchored ~= on then
			state.props.Anchored = on
			W.joints += 1
			if solid[self] and not on then
				S.loosen(self)
			end
			W.changed(self, "Anchored")
		end
	end,
	Size = function(self, state, size)
		state.props.Size = Vector3.new(math.max(0.001, size.X), math.max(0.001, size.Y), math.max(0.001, size.Z))
		if solid[self] then
			stale[self] = true
		end
		W.changed(self, "Size")
	end,
	CFrame = function(self, state, cf)
		assert(typeof(cf) == "CFrame", "Unable to assign property CFrame. CoordinateFrame expected")
		local root = if state.joined then S.rootOf(self) else self
		if root ~= self then
			move(root, cf * frame(self):Inverse() * frame(root))
		end
		move(self, cf)
	end,
	Position = function(self, state, at)
		self.CFrame = CFrame.new(at) * frame(self).Rotation
	end,
	Orientation = function(self, state, o)
		self.CFrame = CFrame.new(frame(self).Position) * CFrame.fromOrientation(math.rad(o.X), math.rad(o.Y), math.rad(o.Z))
	end,
	AssemblyLinearVelocity = function(self, state, v)
		S.rootOf(self)[P].velocity = v
	end,
	AssemblyAngularVelocity = function() end,
	BrickColor = function(self, state, value)
		self.Color = value.Color
	end,
	PivotOffset = function(self, state, value)
		state.props.PivotOffset = value
	end,
}
setters.BasePart.Rotation = setters.BasePart.Orientation
setters.BasePart.Velocity = setters.BasePart.AssemblyLinearVelocity
methods.BasePart = {
	GetPivot = function(self)
		return frame(self) * self.PivotOffset
	end,
	PivotTo = function(self, cf)
		self.CFrame = cf * self.PivotOffset:Inverse()
	end,
	GetMass = function(self)
		return self.Mass
	end,
	ApplyImpulse = function(self, impulse)
		self.AssemblyLinearVelocity += impulse / self.AssemblyMass
	end,
	ApplyAngularImpulse = function() end,
	SetNetworkOwner = function() end,
	SetNetworkOwnershipAuto = function() end,
	GetNetworkOwner = function() end,
	CanSetNetworkOwnership = function()
		return true
	end,
	GetTouchingParts = function()
		return {}
	end,
	GetConnectedParts = function(self)
		return { self }
	end,
	GetJoints = function()
		return {}
	end,
	Resize = function() end,
}
local function parts(root)
	local list = {}
	W.walk(root, function(inst)
		if W.classes(inst[P].class).BasePart then
			table.insert(list, inst)
		end
	end)
	return list
end
local function box(list, turn)
	if #list == 0 then
		return CFrame.identity, Vector3.zero
	end
	local low, high = Vector3.one * 1e9, Vector3.one * -1e9
	for _, part in list do
		local at, half = turn:ToObjectSpace(frame(part)), part.Size / 2
		local r, u, l = at.RightVector, at.UpVector, at.LookVector
		local reach = Vector3.new(
			math.abs(r.X) * half.X + math.abs(u.X) * half.Y + math.abs(l.X) * half.Z,
			math.abs(r.Y) * half.X + math.abs(u.Y) * half.Y + math.abs(l.Y) * half.Z,
			math.abs(r.Z) * half.X + math.abs(u.Z) * half.Y + math.abs(l.Z) * half.Z
		)
		low, high = low:Min(at.Position - reach), high:Max(at.Position + reach)
	end
	return turn * CFrame.new((low + high) / 2), high - low
end
local function pivot(model)
	local primary = model[P].props.PrimaryPart
	if primary and primary[P].parent then
		return primary:GetPivot()
	end
	if model[P].pivot then
		return model[P].pivot
	end
	return (box(parts(model), CFrame.identity))
end
getters.Model = { WorldPivot = pivot }
setters.Model = {
	WorldPivot = function(self, state, cf)
		state.pivot = cf
	end,
}
methods.Model = {
	GetPivot = pivot,
	PivotTo = function(self, cf)
		local by = cf * pivot(self):Inverse()
		W.walk(self, function(inst)
			if W.classes(inst[P].class).BasePart then
				move(inst, by * frame(inst))
			elseif inst[P].pivot then
				inst[P].pivot = by * inst[P].pivot
			end
		end)
		self[P].pivot = cf
	end,
	GetBoundingBox = function(self)
		local primary = self[P].props.PrimaryPart
		return box(parts(self), if primary then frame(primary).Rotation else pivot(self).Rotation)
	end,
	GetExtentsSize = function(self)
		local _, size = self:GetBoundingBox()
		return size
	end,
	GetScale = function(self)
		return self[P].scale or 1
	end,
	ScaleTo = function(self, to)
		local by, about = to / (self[P].scale or 1), pivot(self)
		self[P].scale = to
		W.walk(self, function(inst)
			local state = inst[P]
			local kind = W.classes(state.class)
			if kind.BasePart then
				local at = about:ToObjectSpace(frame(inst))
				inst.Size *= by
				move(inst, about * (at.Rotation + at.Position * by))
			elseif kind.JointInstance then
				inst.C0 = inst.C0.Rotation + inst.C0.Position * by
				inst.C1 = inst.C1.Rotation + inst.C1.Position * by
			elseif kind.Attachment then
				inst.CFrame = inst.CFrame.Rotation + inst.CFrame.Position * by
			elseif kind.SpecialMesh then
				inst.Scale *= by
				inst.Offset *= by
			end
		end)
	end,
	MoveTo = function(self, at)
		self:PivotTo(CFrame.new(at) * pivot(self).Rotation)
	end,
	TranslateBy = function(self, by)
		self:PivotTo(pivot(self) + by)
	end,
	SetPrimaryPartCFrame = function(self, cf)
		self:PivotTo(cf)
	end,
	AddPersistentPlayer = function() end,
}
local function holder(self)
	local at = self[P].parent
	return if at and W.classes(at[P].class).Attachment then at.WorldCFrame elseif at and W.classes(at[P].class).BasePart then frame(at) else CFrame.identity
end
getters.Attachment = {
	WorldCFrame = function(self)
		return holder(self) * (self[P].props.CFrame or CFrame.identity)
	end,
	WorldPosition = function(self)
		return (holder(self) * (self[P].props.CFrame or CFrame.identity)).Position
	end,
	Position = function(self)
		return (self[P].props.CFrame or CFrame.identity).Position
	end,
	Orientation = function(self)
		return degrees(self[P].props.CFrame or CFrame.identity)
	end,
}
setters.Attachment = {
	WorldCFrame = function(self, state, cf)
		state.props.CFrame = holder(self):Inverse() * cf
	end,
	WorldPosition = function(self, state, at)
		state.props.CFrame = CFrame.new(holder(self):PointToObjectSpace(at)) * self.CFrame.Rotation
	end,
	Position = function(self, state, at)
		state.props.CFrame = CFrame.new(at) * self.CFrame.Rotation
	end,
	Orientation = function(self, state, o)
		state.props.CFrame = CFrame.new(self.Position) * CFrame.fromOrientation(math.rad(o.X), math.rad(o.Y), math.rad(o.Z))
	end,
}

-- Joints: every part joined to others follows one root, as in a Roblox assembly.
local joints, weldOffset = {}, setmetatable({}, { __mode = "k" })
W.joints = 0 -- goes up when a joint, or what it joins, changes
table.insert(W.entered, function(inst, state)
	if W.classes(state.class).JointInstance or state.class == "WeldConstraint" or state.class == "BallSocketConstraint" or state.class == "HingeConstraint" then
		joints[inst] = true
		W.joints += 1
	end
end)
table.insert(W.left, function(inst, state)
	if joints[inst] then
		joints[inst] = nil
		W.joints += 1
	end
end)
local hangs, order, builtAt = {}, {}, -1 -- part -> { joint, to, back }; order: parents before what hangs on them
local function assemble()
	builtAt = W.joints
	for part in hangs do
		part[P].joined = nil
	end
	hangs, order = {}, {}
	local edges, roots = {}, {}
	for joint in joints do
		local x, y
		if W.classes(joint[P].class).Constraint then
			local a, b = joint.Attachment0, joint.Attachment1
			x, y = a and a[P].parent, b and b[P].parent
		else
			x, y = joint.Part0, joint.Part1
		end
		if x and y and x ~= y and joint.Enabled ~= false then
			for _, e in { { x, y, false }, { y, x, true } } do
				if not edges[e[1]] then
					edges[e[1]] = {}
					table.insert(roots, e[1])
				end
				table.insert(edges[e[1]], { joint = joint, part = e[2], back = e[3] })
			end
		end
	end
	local function rank(part)
		return if part.Anchored then 3 elseif part.Name == "HumanoidRootPart" then 2 elseif part.Massless then 0 else 1
	end
	table.sort(roots, function(x, y)
		local i, j = rank(x), rank(y)
		if i ~= j then
			return i > j
		end
		return x[P].id < y[P].id
	end)
	local seen = {}
	for _, root in roots do
		if not seen[root] then
			seen[root] = true
			local queue, i = { root }, 1
			while queue[i] do
				for _, e in edges[queue[i]] do
					if not seen[e.part] and not e.part.Anchored then
						seen[e.part] = true
						hangs[e.part] = { joint = e.joint, to = queue[i], back = e.back }
						e.part[P].joined = true
						table.insert(order, e.part)
						table.insert(queue, e.part)
					end
				end
				i += 1
			end
		end
	end
end
function S.solveJoints()
	if builtAt ~= W.joints then
		assemble()
	end
	for _, part in order do
		local by = hangs[part]
		local joint, base = by.joint, frame(by.to)
		if joint[P].class == "WeldConstraint" then
			local held = weldOffset[joint]
			if not held or held.of ~= part then
				held = { of = part, at = base:ToObjectSpace(frame(part)) }
				weldOffset[joint] = held
			end
			move(part, base * held.at)
		elseif W.classes(joint[P].class).Constraint then
			-- A loose limb: it hangs from its socket and streams out behind the movement, without swinging on its own.
			local a, b = joint.Attachment0, joint.Attachment1
			if by.back then
				a, b = b, a
			end
			local socket = (base * a.CFrame).Position
			local v = S.rootOf(part)[P].velocity or Vector3.zero
			local trail = Vector3.new(0, -40, 0) - v
			local rest = base * a.CFrame * b.CFrame:Inverse()
			local down = -rest.UpVector:Lerp(-trail.Unit, 0.55)
			local up = -(if down.Magnitude > 0.05 then down.Unit else -rest.UpVector)
			local side = rest.RightVector - up * rest.RightVector:Dot(up)
			side = if side.Magnitude > 0.05 then side.Unit else up:Cross(rest.LookVector).Unit
			local turn = CFrame.fromMatrix(Vector3.zero, side, up)
			move(part, CFrame.new(socket) * turn * CFrame.new(-b.CFrame.Position))
		else
			local props = joint[P].props
			local reach = (props.C0 or CFrame.identity) * (props.Transform or CFrame.identity) * (props.C1 or CFrame.identity):Inverse()
			move(part, if by.back then base * reach:Inverse() else base * reach)
		end
	end
end
function S.rootOf(part)
	local count = 0
	while hangs[part] and count < 40 do
		part = hangs[part].to
		count += 1
	end
	return part
end

-- Rays against the boxes of parts --------------------------------------------------------------------------------------
-- Parts are filed by the 64-stud squares they stand over, so a ray only looks at those it can reach.
local CELL = 64
function S.around(cf, size)
	local r, u, l, h = cf.RightVector, cf.UpVector, cf.LookVector, size / 2
	local x = math.abs(r.X) * h.X + math.abs(u.X) * h.Y + math.abs(l.X) * h.Z
	local y = math.abs(r.Y) * h.X + math.abs(u.Y) * h.Y + math.abs(l.Y) * h.Z
	local z = math.abs(r.Z) * h.X + math.abs(u.Z) * h.Y + math.abs(l.Z) * h.Z
	return { cf.X - x, cf.X + x, cf.Y - y, cf.Y + y, cf.Z - z, cf.Z + z }
end
local cells, big, filed = {}, {}, {}
local loose = {} -- parts nothing holds up
local bounds = {} -- part -> the upright box around it (x, x, y, y, z, z), as plain numbers: thousands are looked at per ray
local function unfile(part)
	for _, key in filed[part] or {} do
		if cells[key] then
			cells[key][part] = nil
		end
	end
	filed[part], big[part] = nil, nil
end
local function file(part)
	unfile(part)
	local cf, size = frame(part), part.Size
	local at, reach = cf.Position, size.Magnitude / 2
	bounds[part] = S.around(cf, size)
	if reach > CELL * 4 then
		big[part] = true
		return
	end
	local keys = {}
	for x = math.floor((at.X - reach) / CELL), math.floor((at.X + reach) / CELL) do
		for z = math.floor((at.Z - reach) / CELL), math.floor((at.Z + reach) / CELL) do
			local key = x * 65536 + z
			cells[key] = cells[key] or {}
			cells[key][part] = true
			table.insert(keys, key)
		end
	end
	filed[part] = keys
end
table.insert(W.entered, function(inst, state)
	if W.classes(state.class).BasePart and state.class ~= "Terrain" then
		solid[inst] = true
		stale[inst] = true
		loose[inst] = if inst.Anchored then nil else true
	end
end)
table.insert(W.left, function(inst)
	if solid[inst] then
		solid[inst], stale[inst], bounds[inst], loose[inst] = nil, nil, nil, nil
		unfile(inst)
	end
end)
S.solid = solid
function S.loosen(part)
	loose[part] = true
end
local function refile()
	if next(stale) then
		for part in stale do
			file(part)
		end
		table.clear(stale)
	end
end
-- Calls fn for every part near the segment, once each.
local function along(origin, direction, fn)
	refile()
	for part in big do
		fn(part)
	end
	local to = origin + direction
	local x0, x1 = math.floor(math.min(origin.X, to.X) / CELL), math.floor(math.max(origin.X, to.X) / CELL)
	local z0, z1 = math.floor(math.min(origin.Z, to.Z) / CELL), math.floor(math.max(origin.Z, to.Z) / CELL)
	if x0 == x1 and z0 == z1 then
		for part in cells[x0 * 65536 + z0] or {} do
			fn(part)
		end
		return
	end
	local flat = Vector2.new(direction.X, direction.Z)
	local long = flat.Magnitude
	local seen = {}
	for x = x0, x1 do
		for z = z0, z1 do
			local cell = cells[x * 65536 + z]
			if cell then
				-- how far the square's middle is from the ray, seen from above
				local mx, mz = (x + 0.5) * CELL - origin.X, (z + 0.5) * CELL - origin.Z
				if math.abs(mx * flat.Y - mz * flat.X) / long <= CELL * 0.71 then
					for part in cell do
						if not seen[part] then
							seen[part] = true
							fn(part)
						end
					end
				end
			end
		end
	end
end
local function allowed(part, params)
	if not params then
		return true
	end
	local listed = false
	local list = params.FilterDescendantsInstances
	if #list > 0 then
		local at = part
		while at and not listed do
			listed = table.find(list, at) ~= nil
			at = at[P].parent
		end
	end
	return listed == (params.FilterType == Enum.RaycastFilterType.Include)
end
local function hitBox(cf, size, origin, direction)
	local half = size / 2
	local o, d = cf:PointToObjectSpace(origin), cf:VectorToObjectSpace(direction)
	local near, far, normal = -1e9, 1e9, nil
	for _, axis in { "X", "Y", "Z" } do
		local at, along, reach = o[axis], d[axis], half[axis]
		if math.abs(along) < 1e-9 then
			if math.abs(at) > reach then
				return nil
			end
		else
			local a, b = (-reach - at) / along, (reach - at) / along
			local sign = -math.sign(along)
			if a > b then
				a, b = b, a
			end
			if a > near then
				near = a
				normal = Vector3.new(axis == "X" and sign or 0, axis == "Y" and sign or 0, axis == "Z" and sign or 0)
			end
			far = math.min(far, b)
			if near > far then
				return nil
			end
		end
	end
	if near < 0 or near > 1 then
		return nil
	end
	return near, cf:VectorToWorldSpace(normal)
end
S.hitBox = hitBox
local terrain
local function raycast(_, origin, direction, params)
	local best, found, up
	local length = direction.Magnitude
	if length < 1e-6 then
		return nil
	end
	local ox, oy, oz = origin.X, origin.Y, origin.Z
	local ground
	if #S.fills > 0 and not (terrain and terrain[P].parent) then
		terrain = W.service(W.game, "Workspace"):FindFirstChildOfClass("Terrain")
	end
	if #S.fills > 0 and terrain and allowed(terrain, params) then
		best, ground, up = S.rayTerrain(origin, direction, params)
		found = ground and terrain
	end
	-- 1 / 0 is infinite, which the comparisons below take as they should.
	local dx, dy, dz = 1 / direction.X, 1 / direction.Y, 1 / direction.Z
	along(origin, direction, function(part)
		local b = bounds[part]
		local a1, a2, b1, b2, c1, c2 = (b[1] - ox) * dx, (b[2] - ox) * dx, (b[3] - oy) * dy, (b[4] - oy) * dy, (b[5] - oz) * dz, (b[6] - oz) * dz
		local enter = math.max(math.min(a1, a2), math.min(b1, b2), math.min(c1, c2))
		local leave = math.min(math.max(a1, a2), math.max(b1, b2), math.max(c1, c2))
		if enter > leave or leave < 0 or enter > (best or 1) then
			return
		end
		if part[P].props.CanQuery ~= false then
			local t, normal = hitBox(frame(part), part.Size, origin, direction)
			if t and (not best or t < best) and allowed(part, params) and not (params and params.RespectCanCollide and not part.CanCollide) then
				best, found, up, ground = t, part, normal, nil
			end
		end
	end)
	if not found then
		return nil
	end
	return { Instance = found, Position = origin + direction * best, Normal = up, Distance = length * best, Material = if ground then ground.material else found.Material }
end
local function near(at, reach, params)
	local list = {}
	refile()
	for part in solid do
		if part[P].props.CanQuery ~= false and (frame(part).Position - at).Magnitude <= reach + part.Size.Magnitude / 2 and allowed(part, params) then
			table.insert(list, part)
		end
	end
	return list
end
methods.WorldRoot = {
	Raycast = raycast,
	Blockcast = function(self, cf, size, direction, params)
		return raycast(self, cf.Position, direction, params)
	end,
	Spherecast = function(self, at, radius, direction, params)
		return raycast(self, at, direction, params)
	end,
	GetPartBoundsInRadius = function(_, at, radius, params)
		return near(at, radius, params)
	end,
	GetPartBoundsInBox = function(_, cf, size, params)
		return near(cf.Position, size.Magnitude / 2, params)
	end,
	GetPartsInPart = function(_, part, params)
		return near(part.Position, part.Size.Magnitude / 2, params)
	end,
	BulkMoveTo = function(_, list, frames)
		for i, part in list do
			move(part, frames[i])
		end
	end,
}
methods.Workspace = {
	GetServerTimeNow = function()
		return S.epoch + W.now
	end,
	GetRealPhysicsFPS = function()
		return 60
	end,
}
getters.Workspace = {
	DistributedGameTime = function()
		return W.now
	end,
	Terrain = function(self)
		return self:FindFirstChildOfClass("Terrain")
	end,
}
setmetatable(methods.Workspace, nil)
local nothing = function() end
-- Terrain is kept as the blocks a game fills in. Where two overlap the later one counts, as when Roblox writes voxels.
local fills = {}
S.fills = fills
local function fill(cf, size, material)
	-- A sea is hundreds of blocks and a flight looks down thousands of times, so each keeps its bounds as plain numbers.
	local block = S.around(cf, size)
	block.cf, block.size, block.material = cf, size, material
	table.insert(fills, block)
end
local function inside(block, at)
	local p, half = block.cf:PointToObjectSpace(at), block.size / 2
	return math.abs(p.X) <= half.X and math.abs(p.Y) <= half.Y and math.abs(p.Z) <= half.Z
end
function S.rayTerrain(origin, direction, params)
	local best, found, up
	local to = origin + direction
	local x0, x1 = math.min(origin.X, to.X), math.max(origin.X, to.X)
	local y0, y1 = math.min(origin.Y, to.Y), math.max(origin.Y, to.Y)
	local z0, z1 = math.min(origin.Z, to.Z), math.max(origin.Z, to.Z)
	for i, block in ipairs(fills) do
		if block[5] > z1 or block[6] < z0 or block[1] > x1 or block[2] < x0 or block[3] > y1 or block[4] < y0 then
			continue
		end
		if block.material ~= Enum.Material.Air and not (block.material == Enum.Material.Water and params and params.IgnoreWater) then
			local t, normal = S.hitBox(block.cf, block.size, origin, direction)
			if t and (not best or t < best) then
				local at, covered = origin + direction * t - normal * 0.05, false
				for j = i + 1, #fills do
					if fills[j].material ~= block.material and inside(fills[j], at) then
						covered = true
						break
					end
				end
				if not covered then
					best, found, up = t, block, normal
				end
			end
		end
	end
	return best, found, up
end
methods.Terrain = {
	Clear = function()
		table.clear(fills)
	end,
	FillBlock = function(_, cf, size, material)
		fill(cf, size, material)
	end,
	FillRegion = function(_, region, _, material)
		fill(region.CFrame, region.Size, material)
	end,
	FillCylinder = function(_, cf, height, radius, material)
		fill(cf, Vector3.new(radius * 1.77, height, radius * 1.77), material) -- a square of the same area
	end,
	FillBall = function(_, at, radius, material)
		fill(CFrame.new(at), Vector3.one * radius * 1.61, material) -- a cube of the same volume
	end,
	FillWedge = nothing, SetMaterialColor = nothing, WriteVoxels = nothing, ReplaceMaterial = nothing,
}

-- Camera ---------------------------------------------------------------------------------------------------------------
local function project(camera, at)
	local eye, view = camera.CFrame, S.viewport
	local p = eye:PointToObjectSpace(at)
	local scale = view.Y / 2 / math.tan(math.rad(camera.FieldOfView) / 2)
	local depth = -p.Z
	local d = if math.abs(depth) < 1e-3 then 1e-3 else depth
	local x, y = view.X / 2 + p.X / d * scale, view.Y / 2 - p.Y / d * scale
	return Vector3.new(x, y, depth), depth > 0 and x >= 0 and y >= 0 and x <= view.X and y <= view.Y
end
S.project = project
local function ray(camera, x, y, depth)
	local view = S.viewport
	local scale = view.Y / 2 / math.tan(math.rad(camera.FieldOfView) / 2)
	local d = Vector3.new((x - view.X / 2) / scale, -(y - view.Y / 2) / scale, -1).Unit
	local cf = camera.CFrame
	return R.Ray.new(cf.Position + cf:VectorToWorldSpace(d) * (depth or 0), cf:VectorToWorldSpace(d))
end
getters.Camera = {
	ViewportSize = function()
		return S.viewport
	end,
	CoordinateFrame = function(self)
		return self.CFrame
	end,
}
methods.Camera = {
	WorldToViewportPoint = project, WorldToScreenPoint = project, ViewportPointToRay = ray, ScreenPointToRay = ray,
	GetRenderCFrame = function(self)
		return self.CFrame
	end,
}

-- Characters -----------------------------------------------------------------------------------------------------------
local BODY = { -- name, size, hangs on, joint, offset on the parent, offset on the part
	{ "LowerTorso", 2, 0.4, 1, "HumanoidRootPart", "Root", 0, -1, 0, 0, -0.2, 0 },
	{ "UpperTorso", 2, 1.6, 1, "LowerTorso", "Waist", 0, 0.2, 0, 0, -0.8, 0 },
	{ "Head", 1.2, 1.2, 1.2, "UpperTorso", "Neck", 0, 0.8, 0, 0, -0.6, 0 },
	{ "LeftUpperArm", 1, 1.2, 1, "UpperTorso", "LeftShoulder", -1, 0.55, 0, 0.5, 0.4, 0 },
	{ "LeftLowerArm", 1, 1.1, 1, "LeftUpperArm", "LeftElbow", 0, -0.35, 0, 0, 0.3, 0 },
	{ "LeftHand", 1, 0.3, 1, "LeftLowerArm", "LeftWrist", 0, -0.55, 0, 0, 0.1, 0 },
	{ "RightUpperArm", 1, 1.2, 1, "UpperTorso", "RightShoulder", 1, 0.55, 0, -0.5, 0.4, 0 },
	{ "RightLowerArm", 1, 1.1, 1, "RightUpperArm", "RightElbow", 0, -0.35, 0, 0, 0.3, 0 },
	{ "RightHand", 1, 0.3, 1, "RightLowerArm", "RightWrist", 0, -0.55, 0, 0, 0.1, 0 },
	{ "LeftUpperLeg", 1, 1.2, 1, "LowerTorso", "LeftHip", -0.5, -0.2, 0, 0, 0.4, 0 },
	{ "LeftLowerLeg", 1, 1.2, 1, "LeftUpperLeg", "LeftKnee", 0, -0.4, 0, 0, 0.4, 0 },
	{ "LeftFoot", 1, 0.3, 1, "LeftLowerLeg", "LeftAnkle", 0, -0.6, 0, 0, 0.1, 0 },
	{ "RightUpperLeg", 1, 1.2, 1, "LowerTorso", "RightHip", 0.5, -0.2, 0, 0, 0.4, 0 },
	{ "RightLowerLeg", 1, 1.2, 1, "RightUpperLeg", "RightKnee", 0, -0.4, 0, 0, 0.4, 0 },
	{ "RightFoot", 1, 0.3, 1, "RightLowerLeg", "RightAnkle", 0, -0.6, 0, 0, 0.1, 0 },
}
local POINTS = {
	UpperTorso = { BodyFrontAttachment = { 0, 0, -0.5 }, BodyBackAttachment = { 0, 0, 0.5 }, NeckAttachment = { 0, 0.8, 0 }, LeftCollarAttachment = { -1, 0.8, 0 }, RightCollarAttachment = { 1, 0.8, 0 } },
	LowerTorso = { WaistFrontAttachment = { 0, 0, -0.5 }, WaistBackAttachment = { 0, 0, 0.5 }, WaistCenterAttachment = { 0, 0, 0 } },
	Head = { HatAttachment = { 0, 0.6, 0 }, HairAttachment = { 0, 0.6, 0 }, FaceFrontAttachment = { 0, 0, -0.6 }, FaceCenterAttachment = { 0, 0, 0 } },
	RightHand = { RightGripAttachment = { 0, -0.15, 0 } }, LeftHand = { LeftGripAttachment = { 0, -0.15, 0 } },
	HumanoidRootPart = { RootAttachment = { 0, 0, 0 }, RootRigAttachment = { 0, -1, 0 } },
}
local SKIN, SHIRT, LEGS = Color3.fromRGB(245, 205, 48), Color3.fromRGB(13, 105, 172), Color3.fromRGB(75, 151, 75)
function S.rig(name)
	local model = W.make("Model", name)
	local root = W.make("Part", "HumanoidRootPart")
	root.Size, root.Transparency, root.CanCollide, root.Parent = Vector3.new(2, 2, 1), 1, false, model
	local made = { HumanoidRootPart = root }
	for _, b in BODY do
		local part = W.make("MeshPart", b[1])
		part[P].props.Size = Vector3.new(b[2], b[3], b[4])
		part.CanCollide = false
		part.Color = if string.find(b[1], "Torso") then SHIRT elseif string.find(b[1], "Leg") or string.find(b[1], "Foot") then LEGS else SKIN
		local joint = W.make("Motor6D", b[6])
		joint.Part0, joint.Part1 = made[b[5]], part
		joint.C0, joint.C1 = CFrame.new(b[7], b[8], b[9]), CFrame.new(b[10], b[11], b[12])
		joint.Parent = part
		part[P].props.CFrame = frame(made[b[5]]) * joint.C0 * joint.C1:Inverse()
		part.Parent = model
		made[b[1]] = part
	end
	for part, list in POINTS do
		for point, at in list do
			local a = W.make("Attachment", point)
			a.Position = Vector3.new(at[1], at[2], at[3])
			a.Parent = made[part]
		end
	end
	local humanoid = W.make("Humanoid")
	humanoid.RigType, humanoid.HipHeight = Enum.HumanoidRigType.R15, 2
	W.make("Animator").Parent = humanoid
	humanoid.Parent = model
	model.PrimaryPart = root
	return model
end
getters.Humanoid = {
	RootPart = function(self)
		return self[P].parent and self[P].parent:FindFirstChild("HumanoidRootPart")
	end,
	Health = function(self, state)
		return state.props.Health or 100
	end,
	WalkSpeed = function(self, state)
		return state.props.WalkSpeed or 16
	end,
}
setters.Humanoid = {
	Health = function(self, state, value)
		local was = state.props.Health or 100
		state.props.Health = value
		W.fire(self, "HealthChanged", value)
		if value <= 0 and was > 0 then
			W.fire(self, "Died")
		end
	end,
}
local track = class("AnimationTrack")
local function animation()
	local made = setmetatable({ IsPlaying = false, Length = 1, Speed = 1, TimePosition = 0, Looped = false, Priority = Enum.AnimationPriority.Core, Stopped = W.signal("Stopped"), Ended = W.signal("Ended"), KeyframeReached = W.signal("KeyframeReached") }, track)
	return made
end
function track:Play()
	self.IsPlaying = true
end
function track:Stop()
	self.IsPlaying = false
	self.Stopped:Fire()
end
function track:GetMarkerReachedSignal(name)
	return W.signal(name)
end
track.AdjustSpeed, track.AdjustWeight, track.Destroy = nothing, nothing, nothing
methods.Humanoid = {
	ChangeState = function(self, state)
		self[P].state = state
	end,
	GetState = function(self)
		return self[P].state or Enum.HumanoidStateType.Running
	end,
	SetStateEnabled = nothing,
	GetStateEnabled = function()
		return true
	end,
	Move = function(self, direction)
		self[P].move = direction
	end,
	MoveTo = function(self, at)
		self[P].goal = at
	end,
	LoadAnimation = animation,
	GetPlayingAnimationTracks = function()
		return {}
	end,
	GetAccessories = function()
		return {}
	end,
	AddAccessory = nothing, RemoveAccessories = nothing, UnequipTools = nothing, EquipTool = nothing, ApplyDescription = nothing, BuildRigFromAttachments = nothing,
	GetAppliedDescription = function()
		return W.make("HumanoidDescription")
	end,
	TakeDamage = function(self, by)
		self.Health -= by
	end,
	GetLimb = function() end,
}
methods.Animator = { LoadAnimation = animation, GetPlayingAnimationTracks = methods.Humanoid.GetPlayingAnimationTracks }

-- The people in the server ---------------------------------------------------------------------------------------------
methods.Player = {
	LoadCharacter = function(self)
		S.spawn(self)
	end,
	LoadCharacterAsync = function(self)
		S.spawn(self)
	end,
	Kick = function(self, why)
		W.problem("The player was kicked: " .. tostring(why))
	end,
	GetMouse = function()
		return { X = S.mouse.X, Y = S.mouse.Y, Hit = CFrame.identity, Button1Down = W.signal("Button1Down"), Button1Up = W.signal("Button1Up"), Move = W.signal("Move") }
	end,
	GetRankInGroup = function()
		return 0
	end,
	GetRoleInGroup = function()
		return "Guest"
	end,
	IsInGroup = function()
		return false
	end,
	IsFriendsWith = function()
		return false
	end,
	GetNetworkPing = function()
		return 0.03
	end,
	GetJoinData = function()
		return {}
	end,
	DistanceFromCharacter = function()
		return 0
	end,
	RequestStreamAroundAsync = nothing, Move = nothing, ClearCharacterAppearance = nothing, HasAppearanceLoaded = function()
		return true
	end,
}
for _, name in { "IsInGroupAsync", "IsFriendsWithAsync" } do
	methods.Player[name] = methods.Player.IsInGroup
end
methods.Player.GetRankInGroupAsync = methods.Player.GetRankInGroup
function S.spawn(player)
	local old = player.Character
	if old then
		W.fire(player, "CharacterRemoving", old)
		old:Destroy()
	end
	local model = S.rig(player.Name)
	local place = W.service(W.game, "Workspace"):FindFirstChildWhichIsA("SpawnLocation", true)
	local at = player.RespawnLocation or place
	model:PivotTo((at and at.CFrame or CFrame.new(0, 20, 0)) + Vector3.new(0, 4, 0))
	player.Character = model
	model.Parent = W.service(W.game, "Workspace")
	local gui = player:FindFirstChildOfClass("PlayerGui")
	for _, item in W.service(W.game, "StarterGui"):GetChildren() do
		if gui and not gui:FindFirstChild(item.Name) then
			item:Clone().Parent = gui
		end
	end
	S.solveJoints()
	W.fire(player, "CharacterAdded", model)
	W.fire(player, "CharacterAppearanceLoaded", model)
end

-- Tweens ---------------------------------------------------------------------------------------------------------------
local ease = {}
local pi, sin, cos = math.pi, math.sin, math.cos
ease.Linear = function(t)
	return t
end
ease.Sine = function(t)
	return 1 - cos(t * pi / 2)
end
for name, power in { Quad = 2, Cubic = 3, Quart = 4, Quint = 5 } do
	ease[name] = function(t)
		return t ^ power
	end
end
ease.Exponential = function(t)
	return if t <= 0 then 0 else 2 ^ (10 * t - 10)
end
ease.Circular = function(t)
	return 1 - math.sqrt(math.max(0, 1 - t * t))
end
ease.Back = function(t)
	return t * t * (2.70158 * t - 1.70158)
end
ease.Elastic = function(t)
	return if t <= 0 or t >= 1 then t else -(2 ^ (10 * t - 10)) * sin((t * 10 - 10.75) * 2 * pi / 3)
end
ease.Bounce = function(t)
	t = 1 - t
	local n, d = 7.5625, 2.75
	if t < 1 / d then
		return 1 - n * t * t
	elseif t < 2 / d then
		t -= 1.5 / d
		return 1 - (n * t * t + 0.75)
	elseif t < 2.5 / d then
		t -= 2.25 / d
		return 1 - (n * t * t + 0.9375)
	end
	t -= 2.625 / d
	return 1 - (n * t * t + 0.984375)
end
local function eased(t, style, direction)
	local f = ease[style.Name] or ease.Linear
	if direction == Enum.EasingDirection.In then
		return f(t)
	elseif direction == Enum.EasingDirection.Out then
		return 1 - f(1 - t)
	end
	return if t < 0.5 then f(2 * t) / 2 else 1 - f(2 - 2 * t) / 2
end
local function mix(a, b, t)
	local kind = typeof(a)
	if kind == "number" then
		return a + (b - a) * t
	elseif kind == "boolean" or kind == "string" or kind == "EnumItem" then
		return if t >= 1 then b else a
	elseif kind == "UDim" then
		return R.UDim.new(a.Scale + (b.Scale - a.Scale) * t, math.round(a.Offset + (b.Offset - a.Offset) * t))
	elseif kind == "NumberRange" then
		return R.NumberRange.new(mix(a.Min, b.Min, t), mix(a.Max, b.Max, t))
	end
	return a:Lerp(b, t)
end
local running, Tween = {}, class("Instance")
function Tween:Play()
	if self.PlaybackState ~= Enum.PlaybackState.Paused then
		self.from, self.at = {}, -self.TweenInfo.DelayTime
		for key in self.goals do
			self.from[key] = self.Instance[key]
		end
	end
	for other in running do
		if other ~= self and other.Instance == self.Instance then
			for key in self.goals do
				if other.goals[key] ~= nil then
					other:Cancel()
					break
				end
			end
		end
	end
	self.PlaybackState = Enum.PlaybackState.Playing
	running[self] = true
end
function Tween:Pause()
	running[self] = nil
	self.PlaybackState = Enum.PlaybackState.Paused
end
function Tween:Cancel()
	if running[self] then
		running[self] = nil
		self.PlaybackState = Enum.PlaybackState.Cancelled
		self.Completed:Fire(Enum.PlaybackState.Cancelled)
	end
end
function Tween:Destroy()
	running[self] = nil
end
function Tween:IsA(name)
	return name == "Tween" or name == "TweenBase" or name == "Instance"
end
function S.tweens(dt)
	for tween in table.clone(running) do
		local info = tween.TweenInfo
		tween.at += dt
		if tween.Instance[P].gone then
			running[tween] = nil
		elseif tween.at >= 0 then
			local round = info.Time * (if info.Reverses then 2 else 1)
			local rounds = if info.RepeatCount < 0 then math.huge else info.RepeatCount + 1
			local over = round <= 0 or tween.at >= round * rounds
			local t = if over then (if info.Reverses then 0 else 1) else (tween.at % round) / math.max(1e-6, info.Time)
			if t > 1 then
				t = 2 - t
			end
			local k = eased(math.clamp(t, 0, 1), info.EasingStyle, info.EasingDirection)
			for key, goal in tween.goals do
				tween.Instance[key] = mix(tween.from[key], goal, k)
			end
			if over then
				running[tween] = nil
				tween.PlaybackState = Enum.PlaybackState.Completed
				tween.Completed:Fire(Enum.PlaybackState.Completed)
			end
		end
	end
end

-- Services -------------------------------------------------------------------------------------------------------------
local store, version = {}, 0
local function copy(value)
	if type(value) ~= "table" or W.OWN[getmetatable(value)] then
		return value
	end
	local out = {}
	for k, v in value do
		out[k] = copy(v)
	end
	return out
end
S.copy = copy
local info = {
	GetUserIds = function()
		return {}
	end,
	GetMetadata = function()
		return {}
	end,
	Version = "1",
}
local function dataStore(name)
	store[name] = store[name] or {}
	local at = store[name]
	local made = {
		GetAsync = function(_, key)
			return copy(at[key]), info
		end,
		SetAsync = function(_, key, value)
			at[key] = copy(value)
			return "1"
		end,
		UpdateAsync = function(_, key, fn)
			local value = fn(copy(at[key]), info)
			if value ~= nil then
				at[key] = copy(value)
			end
			return copy(at[key]), info
		end,
		IncrementAsync = function(_, key, by)
			at[key] = (at[key] or 0) + (by or 1)
			return at[key]
		end,
		RemoveAsync = function(_, key)
			local was = at[key]
			at[key] = nil
			return was
		end,
		GetSortedAsync = function(_, ascending, size)
			local list = {}
			for key, value in at do
				table.insert(list, { key = key, value = value })
			end
			table.sort(list, function(a, b)
				return if ascending then a.value < b.value else a.value > b.value
			end)
			return {
				IsFinished = true,
				GetCurrentPage = function()
					return table.move(list, 1, math.min(size, #list), 1, {})
				end,
				AdvanceToNextPageAsync = nothing,
			}
		end,
	}
	return made
end
local tagSignals = {}
local function tagSignal(kind, tag)
	local key = kind .. tag
	tagSignals[key] = tagSignals[key] or W.signal(key)
	return tagSignals[key]
end
function W.tagged(inst, tag, on)
	if W.inGame(inst) then
		tagSignal(if on then "+" else "-", tag):Fire(inst)
	end
end
table.insert(W.entered, function(inst, state)
	for tag in state.tags or {} do
		tagSignal("+", tag):Fire(inst)
	end
end)
table.insert(W.left, function(inst, state)
	for tag in state.tags or {} do
		tagSignal("-", tag):Fire(inst)
	end
end)
local binds, actions, preferred = {}, {}, {}
S.binds, S.actions = binds, actions
local function yes()
	return true
end
local function no()
	return false
end
local function json(value)
	if type(value) == "table" and not W.OWN[getmetatable(value)] then
		local out = {}
		for k, v in value do
			out[k] = json(v)
		end
		return out
	end
	return if type(value) == "number" and value ~= value then 0 else value
end
S.closers = {} -- what the game does before its server ends
methods.DataModel = {
	GetService = function(_, name)
		return W.service(W.game, name) or error(`'{name}' is not a valid Service name`, 2)
	end,
	FindService = function(_, name)
		return W.service(W.game, name)
	end,
	IsLoaded = yes, GetPlayers = nothing,
	BindToClose = function(_, fn)
		table.insert(S.closers, fn)
	end,
}
getters.DataModel = {
	JobId = function()
		return "cloud-play"
	end,
	PlaceId = function()
		return S.options.place or 0
	end,
	GameId = function()
		return S.options.universe or 0
	end,
	PlaceVersion = function()
		return 1
	end,
	PrivateServerId = function()
		return ""
	end,
	PrivateServerOwnerId = function()
		return 0
	end,
	CreatorId = function()
		return S.options.creator or 0
	end,
}
methods.Players = {
	GetPlayers = function(self)
		local list = {}
		for _, c in self[P].children do
			if c[P].class == "Player" then
				table.insert(list, c)
			end
		end
		return list
	end,
	GetPlayerByUserId = function(self, id)
		for _, player in self:GetPlayers() do
			if player.UserId == id then
				return player
			end
		end
		return nil
	end,
	GetPlayerFromCharacter = function(self, model)
		for _, player in self:GetPlayers() do
			if player.Character == model then
				return player
			end
		end
		return nil
	end,
	GetNameFromUserIdAsync = function(_, id)
		return "Player" .. id
	end,
	GetUserIdFromNameAsync = function()
		return 1
	end,
	GetUserThumbnailAsync = function()
		return "", true
	end,
	GetHumanoidDescriptionFromUserId = function()
		return W.make("HumanoidDescription")
	end,
	CreateHumanoidModelFromDescription = function()
		return S.rig("Model")
	end,
	CreateHumanoidModelFromUserId = function()
		return S.rig("Model")
	end,
	GetFriendsAsync = function()
		return { IsFinished = true, GetCurrentPage = function()
			return {}
		end, AdvanceToNextPageAsync = nothing }
	end,
}
methods.Players.CreateHumanoidModelFromDescriptionAsync = methods.Players.CreateHumanoidModelFromDescription
methods.Players.CreateHumanoidModelFromUserIdAsync = methods.Players.CreateHumanoidModelFromUserId
methods.Players.GetHumanoidDescriptionFromUserIdAsync = methods.Players.GetHumanoidDescriptionFromUserId
getters.Players = {
	LocalPlayer = function()
		return if W.realm == "client" then S.player else nil
	end,
}
methods.RunService = {
	IsServer = function()
		return W.realm == "server"
	end,
	IsClient = function()
		return W.realm == "client"
	end,
	IsStudio = yes, IsRunning = yes, IsRunMode = no, IsEdit = no,
	BindToRenderStep = function(_, name, priority, fn)
		binds[name] = { priority = priority, fn = fn, realm = W.realm, name = name }
	end,
	UnbindFromRenderStep = function(_, name)
		binds[name] = nil
	end,
}
methods.TweenService = {
	Create = function(_, inst, tweenInfo, goals)
		for key, goal in goals do
			local was = inst[key]
			if W.typeof(was) ~= W.typeof(goal) then
				error(`TweenService:Create property named '{key}' cannot be tweened due to type mismatch (property is a '{W.typeof(was)}', but given type is '{W.typeof(goal)}')`, 2)
			end
		end
		return setmetatable({ Instance = inst, TweenInfo = tweenInfo, goals = goals, PlaybackState = Enum.PlaybackState.Begin, Completed = W.signal("Completed"), at = 0 }, Tween)
	end,
	GetValue = function(_, t, style, direction)
		return eased(t, style, direction)
	end,
}
methods.Debris = {
	AddItem = function(_, inst, seconds)
		task.delay(seconds or 10, function()
			inst:Destroy()
		end)
	end,
}
S.pending = 0
methods.HttpService = {
	-- Only this machine: a game's playtest saves. Nothing here may talk to the internet as the game.
	RequestAsync = function(_, options)
		if not string.match(options.Url, "^http://localhost:%d+/") and not string.match(options.Url, "^http://127%.0%.0%.1:%d+/") then
			error("Http requests to other machines are off in cloud play", 2)
		end
		S.pending += 1
		local ok, got = pcall(net.request, { url = options.Url, method = options.Method or "GET", headers = options.Headers, body = options.Body })
		S.pending -= 1
		if not ok then
			error("HttpError: ConnectFail", 2)
		end
		return { Success = got.ok, StatusCode = got.statusCode, StatusMessage = got.statusMessage, Headers = got.headers, Body = got.body }
	end,
	JSONEncode = function(_, value)
		return serde.encode("json", json(value))
	end,
	JSONDecode = function(_, text)
		return serde.decode("json", text)
	end,
	GenerateGUID = function(_, curly)
		version += 1
		local id = string.format("%08x-0000-4000-8000-%012d", S.run, version)
		return if curly == false then id else "{" .. id .. "}"
	end,
	UrlEncode = function(_, text)
		return (string.gsub(text, "[^%w%-_%.~]", function(c)
			return string.format("%%%02X", string.byte(c))
		end))
	end,
}
methods.CollectionService = {
	GetTagged = function(_, tag)
		local list = {}
		W.walk(W.game, function(inst)
			if inst[P].tags and inst[P].tags[tag] then
				table.insert(list, inst)
			end
		end)
		return list
	end,
	GetInstanceAddedSignal = function(_, tag)
		return tagSignal("+", tag)
	end,
	GetInstanceRemovedSignal = function(_, tag)
		return tagSignal("-", tag)
	end,
	AddTag = function(_, inst, tag)
		inst:AddTag(tag)
	end,
	RemoveTag = function(_, inst, tag)
		inst:RemoveTag(tag)
	end,
	HasTag = function(_, inst, tag)
		return inst:HasTag(tag)
	end,
	GetTags = function(_, inst)
		return inst:GetTags()
	end,
}
methods.DataStoreService = {
	GetDataStore = function(_, name, scope)
		return dataStore(name .. "/" .. tostring(scope))
	end,
	GetOrderedDataStore = function(_, name, scope)
		return dataStore("ordered/" .. name .. "/" .. tostring(scope))
	end,
	GetGlobalDataStore = function()
		return dataStore("global")
	end,
	GetRequestBudgetForRequestType = function()
		return 100
	end,
}
local Input = class("InputObject")
W.OWN[Input] = "Instance"
function Input:IsA(name)
	return name == "InputObject"
end
local UNKNOWN = { Name = "Unknown", Value = 0, EnumType = Enum.KeyCode } -- Lune's list of keys leaves this one out
local function input(kind, key, at)
	return setmetatable({
		UserInputType = kind, KeyCode = key or UNKNOWN, Position = at or Vector3.new(S.mouse.X, S.mouse.Y, 0), Delta = Vector3.zero,
		UserInputState = Enum.UserInputState.Begin, Changed = W.signal("Changed"), Name = "InputObject", ClassName = "InputObject",
		GetPropertyChangedSignal = function(self)
			return self.Changed
		end,
	}, Input)
end
S.input = input
getters.UserInputService = {
	KeyboardEnabled = function()
		return S.device == "keyboard"
	end,
	MouseEnabled = function()
		return S.device == "keyboard"
	end,
	TouchEnabled = function()
		return S.device == "touch"
	end,
	GamepadEnabled = function()
		return S.device == "gamepad"
	end,
	VREnabled = no,
	PreferredInput = function()
		return Enum.PreferredInput[if S.device == "touch" then "Touch" elseif S.device == "gamepad" then "Gamepad" else "KeyboardAndMouse"]
	end,
}
methods.UserInputService = {
	IsKeyDown = function(_, key)
		return S.keys[key.Name] == true
	end,
	IsMouseButtonPressed = function(_, button)
		return S.keys[button.Name] == true
	end,
	GetMouseLocation = function()
		return S.mouse
	end,
	GetMouseDelta = function()
		return Vector2.zero
	end,
	GetLastInputType = function()
		return S.last or Enum.UserInputType[if S.device == "touch" then "Touch" elseif S.device == "gamepad" then "Gamepad1" else "Keyboard"]
	end,
	GetKeysPressed = function()
		return {}
	end,
	GetConnectedGamepads = function()
		return if S.device == "gamepad" then { Enum.UserInputType.Gamepad1 } else {}
	end,
	GetNavigationGamepads = function()
		return {}
	end,
	GetGamepadState = function()
		return S.sticks or {}
	end,
	GetFocusedTextBox = nothing, GetStringForKeyCode = function(_, key)
		return key.Name
	end,
	GetImageForKeyCode = function()
		return ""
	end,
	IsGamepadButtonDown = function(_, _, key)
		return S.keys[key.Name] == true
	end,
	GetGamepadConnected = function()
		return S.device == "gamepad"
	end,
	RecenterUserHeadCFrame = nothing,
}
local function bind(name, fn, touch, priority, ...)
	actions[name] = { name = name, fn = fn, priority = priority, inputs = { ... }, realm = W.realm, order = W.now }
end
methods.ContextActionService = {
	BindAction = function(_, name, fn, touch, ...)
		bind(name, fn, touch, 2000, ...)
	end,
	BindActionAtPriority = function(_, name, fn, touch, priority, ...)
		bind(name, fn, touch, priority, ...)
	end,
	UnbindAction = function(_, name)
		actions[name] = nil
	end,
	GetButton = nothing, SetTitle = nothing, SetPosition = nothing, SetImage = nothing,
	GetBoundActionInfo = function(_, name)
		return actions[name] or {}
	end,
}
getters.GuiService = {
	ReducedMotionEnabled = function()
		return S.options.reducedMotion == true
	end,
	MenuIsOpen = no,
	PreferredTransparency = function()
		return 1
	end,
	PreferredTextSize = function()
		return Enum.PreferredTextSize.Medium
	end,
	TopbarInset = function()
		return R.Rect.new(0, 0, S.viewport.X, S.inset or 58)
	end,
}
methods.GuiService = {
	GetGuiInset = function()
		return Vector2.new(0, S.inset or 58), Vector2.zero
	end,
	IsTenFootInterface = no,
	GetSafeZoneOffsets = function()
		return { left = 0, right = 0, top = 0, bottom = 0 }
	end,
	Select = nothing, AddSelectionParent = nothing, RemoveSelectionGroup = nothing, SetGameplayPausedNotificationEnabled = nothing,
}
getters.Sound = {
	TimeLength = function()
		return 2
	end,
	IsLoaded = yes,
	IsPlaying = function(self, state)
		return state.playing == true
	end,
	Playing = function(self, state)
		return state.playing == true
	end,
}
setters.Sound = {
	Playing = function(self, state, on)
		if on then
			self:Play()
		else
			self:Stop()
		end
	end,
}
S.heard = {}
methods.Sound = {
	Play = function(self)
		local state = self[P]
		state.playing, state.play = true, (state.play or 0) + 1
		local play = state.play
		table.insert(S.heard, { at = W.now, name = self.Name, id = tostring(self.SoundId), volume = self.Volume })
		W.fire(self, "Played", "")
		if not self.Looped then
			task.delay(2 / math.max(0.1, self.PlaybackSpeed), function()
				if state.play == play and state.playing then
					state.playing = false
					W.fire(self, "Ended", "")
				end
			end)
		end
	end,
	Stop = function(self)
		self[P].playing = false
		W.fire(self, "Stopped", "")
	end,
	Pause = function(self)
		self[P].playing = false
	end,
	Resume = function(self)
		self[P].playing = true
	end,
}
methods.SoundService = {
	PlayLocalSound = function(_, sound)
		sound:Play()
	end,
	SetListener = nothing, GetListener = nothing,
}
S.particles = {}
methods.ParticleEmitter = {
	Emit = function(self, count)
		table.insert(S.particles, { from = self, count = count or self.Rate, at = W.now })
	end,
	Clear = nothing,
}
methods.Trail, methods.Beam, methods.PlayerGui = { Clear = nothing }, { SetTextureOffset = nothing }, {
	GetGuiObjectsAtPosition = function(self, x, y)
		return S.gui.at(self, x, y)
	end,
	SetTopbarTransparency = nothing,
}
methods.StarterGui = { SetCore = nothing, SetCoreGuiEnabled = nothing, GetCoreGuiEnabled = no, GetCore = nothing }
methods.ContentProvider = {
	PreloadAsync = function(_, list, fn)
		for _, item in fn and list or {} do
			fn(tostring(item), Enum.AssetFetchStatus.Success)
		end
	end,
	GetAssetFetchStatus = function()
		return Enum.AssetFetchStatus.Success
	end,
}
methods.Lighting = {
	GetSunDirection = function(self)
		local a = (self.ClockTime - 6) / 12 * pi
		return Vector3.new(cos(a), sin(a), 0.35).Unit
	end,
	SetMinutesAfterMidnight = function(self, m)
		self.ClockTime = m / 60
	end,
	GetMinutesAfterMidnight = function(self)
		return self.ClockTime * 60
	end,
}
methods.MarketplaceService = {
	UserOwnsGamePassAsync = no, PlayerOwnsAsset = no, PlayerOwnsAssetAsync = no,
	GetProductInfo = function(_, id)
		return { Name = "Product " .. id, PriceInRobux = 49, Description = "", IconImageAssetId = 0, IsForSale = true }
	end,
	PromptProductPurchase = nothing, PromptGamePassPurchase = nothing, PromptPurchase = nothing, PromptPremiumPurchase = nothing,
}
setters.MarketplaceService = {
	ProcessReceipt = function(_, state, fn)
		state.receipt = { fn = fn, realm = W.realm }
	end,
}
methods.TeleportService = {
	GetArrivingTeleportGui = nothing, GetLocalPlayerTeleportData = nothing, SetTeleportGui = nothing,
}
methods.PhysicsService = { RegisterCollisionGroup = nothing, CollisionGroupSetCollidable = nothing, CollisionGroupsAreCollidable = yes, IsCollisionGroupRegistered = yes }
methods.ReplicatedFirst = { RemoveDefaultLoadingScreen = nothing }
methods.MarketplaceService.GetProductInfoAsync = methods.MarketplaceService.GetProductInfo
local EditableMesh = class("EditableMesh")
W.OWN[EditableMesh] = "Instance"
S.meshes = {}
function EditableMesh:AddVertex(at)
	table.insert(self.points, at)
	return #self.points
end
function EditableMesh:AddTriangle(a, b, c)
	table.insert(self.faces, { a, b, c })
	return #self.faces
end
function EditableMesh:AddColor(color, alpha)
	table.insert(self.colors, color)
	return #self.colors
end
function EditableMesh:SetFaceColors(face, list)
	self.shade[face] = list
end
EditableMesh.Destroy, EditableMesh.SetFaceNormals, EditableMesh.SetFaceUVs = nothing, nothing, nothing
local function editable()
	local made = setmetatable({ points = {}, faces = {}, colors = {}, shade = {}, id = #S.meshes + 1 }, EditableMesh)
	table.insert(S.meshes, made)
	return made
end
methods.AssetService = {
	CreateEditableMesh = editable,
	CreateDataModelContentAsync = function(_, content)
		return Enum.CreateContentResult.Success, content
	end,
	CreateEditableMeshAsync = function(_, content)
		return content.Object or editable()
	end,
	CreateMeshPartAsync = function(_, content)
		local part = W.make("MeshPart")
		part[P].extra = { mesh = content.Object }
		return part
	end,
	CreateEditableImage = function()
		return setmetatable({ DrawCircle = nothing, DrawRectangle = nothing, WritePixelsBuffer = nothing }, class("EditableImage"))
	end,
}
methods.MeshPart = { ApplyMesh = function(self, other)
	self[P].extra = other[P].extra
end }
S.values.Content = {
	fromObject = function(object)
		return { Object = object, SourceType = Enum.ContentSourceType.Object }
	end,
	fromUri = function(uri)
		return R.Content.fromUri(uri)
	end,
	none = R.Content.none,
}

-- Messages between the server and the player
methods.RemoteEvent = {
	FireServer = function(self, ...)
		local args = table.pack(...)
		task.defer(function()
			W.realm = "server"
			self.OnServerEvent:Send(S.player, table.unpack(copy(args), 1, args.n))
		end)
	end,
	FireClient = function(self, player, ...)
		local args = table.pack(...)
		task.defer(function()
			W.realm = "client"
			self.OnClientEvent:Send(table.unpack(copy(args), 1, args.n))
		end)
	end,
	FireAllClients = function(self, ...)
		self:FireClient(S.player, ...)
	end,
}
methods.UnreliableRemoteEvent = methods.RemoteEvent
methods.BindableEvent = {
	Fire = function(self, ...)
		self.Event:Fire(...)
	end,
}
for _, name in { "RemoteFunction", "BindableFunction" } do
	setters[name] = {}
	for _, key in { "OnServerInvoke", "OnClientInvoke", "OnInvoke" } do
		setters[name][key] = function(_, state, fn)
			state[key] = { fn = fn, realm = W.realm }
		end
	end
end
local function invoke(key)
	return function(self, ...)
		local args = table.pack(...)
		while not self[P][key] do
			task.wait(0.05)
		end
		if key == "OnServerInvoke" then
			table.insert(args, 1, S.player)
			args.n += 1
		end
		local answer = self[P][key]
		local before = W.realm
		W.realm = answer.realm
		local got = table.pack(answer.fn(table.unpack(copy(args), 1, args.n)))
		W.realm = before
		return table.unpack(got, 1, got.n)
	end
end
methods.RemoteFunction = { InvokeServer = invoke("OnServerInvoke") }
methods.BindableFunction = { Invoke = invoke("OnInvoke") }

-- Any service by name. One this tool does not know answers every call with nothing, and says so in the report.
local plain = {}
function W.service(self, name)
	if self ~= W.game then
		return nil
	end
	local found = S.services[name]
	if found then
		return found
	end
	if type(name) ~= "string" or not W.R.getReflectionDatabase():GetClass(name) then
		return nil
	end
	local kind = W.classes(name)
	if not (string.find(name, "Service") or kind.ServiceProvider or plain[name] or table.find({
		"Workspace", "Players", "Lighting", "ReplicatedStorage", "ReplicatedFirst", "ServerStorage", "ServerScriptService", "StarterGui", "StarterPack",
		"StarterPlayer", "Teams", "Chat", "Debris", "ContentProvider", "Stats", "UserGameSettings", "CoreGui", "NetworkClient",
	}, name)) then
		return nil
	end
	found = W.make(name, name)
	S.services[name] = found
	found[P].parent = W.game
	table.insert(W.game[P].children, found)
	return found
end
function S.missing(self, class, key)
	if S.services[class] == self and type(key) == "string" and string.match(key, "^%u%a+$") then
		local label = `{class}:{key}`
		return function()
			W.gap("Not here, answered with nothing: " .. label)
			return nil
		end
	end
	return nil
end

-- One frame ------------------------------------------------------------------------------------------------------------
local gravity = 196.2
local function physics(dt)
	local player = S.player
	local model = player and player.Character
	local root = model and model:FindFirstChild("HumanoidRootPart")
	local humanoid = model and model:FindFirstChildOfClass("Humanoid")
	if root and humanoid and not root.Anchored then
		local state = root[P]
		local v = state.velocity or Vector3.zero
		local pull = W.service(W.game, "Workspace").Gravity
		for _, item in root:GetChildren() do
			if item[P].class == "VectorForce" and item.Enabled then
				pull -= item.Force.Y / root.AssemblyMass
			end
		end
		v -= Vector3.new(0, pull * dt, 0)
		local free = humanoid.PlatformStand or humanoid.Sit
		if not free then
			local want = S.walk or humanoid[P].move or Vector3.zero
			local goal = humanoid[P].goal
			if goal then
				local to = (goal - root.Position) * Vector3.new(1, 0, 1)
				if to.Magnitude < 1 then
					humanoid[P].goal = nil
					W.fire(humanoid, "MoveToFinished", true)
				else
					want = to.Unit
				end
			end
			humanoid[P].props.MoveDirection = want
			v = Vector3.new(want.X * humanoid.WalkSpeed, v.Y, want.Z * humanoid.WalkSpeed)
			if want.Magnitude > 0.1 then
				move(root, CFrame.lookAlong(frame(root).Position, want))
			end
			local params = RaycastParams.new()
			params.FilterDescendantsInstances, params.RespectCanCollide, params.IgnoreWater = { model }, true, true
			local reach = root.Size.Y / 2 + humanoid.HipHeight
			local floor = raycast(nil, frame(root).Position, Vector3.new(0, -reach - 0.6, 0), params)
			if floor and v.Y <= 1 then
				v = Vector3.new(v.X, 0, v.Z)
				move(root, frame(root) + Vector3.new(0, floor.Position.Y + reach - frame(root).Position.Y, 0))
				humanoid[P].props.FloorMaterial = floor.Material
			else
				humanoid[P].props.FloorMaterial = Enum.Material.Air
			end
		end
		state.velocity = v
		move(root, frame(root) + v * dt)
	end
	S.solveJoints()
	for part in table.clone(loose) do
		local state = part[P]
		if state.props.Anchored == true then
			loose[part] = nil
		elseif not state.joined and part ~= root then
			local v = (state.velocity or Vector3.zero) - Vector3.new(0, gravity * dt, 0)
			state.velocity = v
			move(part, frame(part) + v * dt)
			if frame(part).Position.Y < -500 then
				part:Destroy()
			end
		end
	end
end
-- Roblox's own camera and walking controls, as far as a picture needs them.
S.look = { yaw = nil, pitch = -0.3, zoom = 12.5 }
local function follow()
	local world, player = W.service(W.game, "Workspace"), S.player
	local camera, model = world.CurrentCamera, player and player.Character
	local root = model and model:FindFirstChild("HumanoidRootPart")
	local humanoid = model and model:FindFirstChildOfClass("Humanoid")
	if not root or not humanoid then
		return
	end
	local x, z = 0, 0
	if S.keys.W or S.keys.Up then
		z -= 1
	end
	if S.keys.S or S.keys.Down then
		z += 1
	end
	if S.keys.A or S.keys.Left then
		x -= 1
	end
	if S.keys.D or S.keys.Right then
		x += 1
	end
	if S.stick then
		x, z = S.stick.X, -S.stick.Y
	end
	local flat = camera.CFrame.LookVector * Vector3.new(1, 0, 1)
	flat = if flat.Magnitude > 0.01 then flat.Unit else Vector3.new(0, 0, -1)
	local side = flat:Cross(Vector3.yAxis)
	local want = side * x - flat * z
	S.pushed = Vector3.new(x, 0, z)
	S.walk = if S.controls ~= false and want.Magnitude > 0.05 then want.Unit * math.min(1, want.Magnitude) else nil
	if camera.CameraType ~= Enum.CameraType.Custom then
		S.look.yaw = nil
		return
	end
	local look = S.look
	if not look.yaw then
		local forward = camera.CFrame.LookVector
		look.yaw, look.pitch = math.atan2(-forward.X, -forward.Z), math.clamp(math.asin(math.clamp(forward.Y, -1, 1)), -1.3, 1.3)
	end
	look.zoom = math.clamp(look.zoom, player.CameraMinZoomDistance, player.CameraMaxZoomDistance)
	local focus = root.Position + Vector3.new(0, 1.5, 0) + humanoid.CameraOffset
	local turn = CFrame.fromEulerAnglesYXZ(look.pitch, look.yaw, 0)
	camera.CFrame = CFrame.new(focus) * turn * CFrame.new(0, 0, look.zoom)
	camera.Focus = CFrame.new(focus)
end
local function run(name, ...)
	local service = W.service(W.game, "RunService")
	W.fire(service, name, ...)
	W.flush()
end
local function spent(name, from)
	S.cost[name] = (S.cost[name] or 0) + os.clock() - from
	return os.clock()
end
function S.step(dt)
	local from = os.clock()
	W.now += dt
	W.frame += 1
	local order = {}
	for _, item in binds do
		table.insert(order, item)
	end
	table.sort(order, function(a, b)
		return if a.priority == b.priority then a.name < b.name else a.priority < b.priority
	end)
	S.tweens(dt)
	follow()
	from = spent("tweens and camera", from)
	for _, item in order do
		W.realm = item.realm
		task.spawn(item.fn, dt)
		W.realm = "server"
	end
	from = spent("render binds", from)
	run("PreRender", dt)
	run("RenderStepped", dt)
	from = spent("RenderStepped", from)
	run("PreAnimation", dt)
	run("Stepped", W.now, dt)
	run("PreSimulation", dt)
	from = spent("PreSimulation", from)
	physics(dt)
	from = spent("physics", from)
	run("PostSimulation", dt)
	W.tellLayout()
	run("Heartbeat", dt)
	from = spent("Heartbeat", from)
	W.wake()
	W.flush()
	spent("task.wait and defer", from)
end

return S
