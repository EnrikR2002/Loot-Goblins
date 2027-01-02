--!nocheck
-- Writes down everything a picture needs: the camera, every part, and the screen's boxes and words.
local serde = require("@lune/serde")
local fs = require("@lune/fs")
local W = require("./world")
local S = require("./services")
local G = require("./gui")
local R, P = W.R, W.P
local D = { sent = {} }

local round = math.round
local function n(v)
	return round(v * 1000) / 1000
end
local function rgb(c)
	return { round(c.R * 255), round(c.G * 255), round(c.B * 255) }
end
local function frame(cf)
	local x, y, z, a, b, c, d, e, f, g, h, i = cf:GetComponents()
	return { n(x), n(y), n(z), n(a), n(b), n(c), n(d), n(e), n(f), n(g), n(h), n(i) }
end
local function colors(sequence)
	local list = {}
	for _, key in sequence.Keypoints do
		table.insert(list, { n(key.Time), key.Value.R, key.Value.G, key.Value.B })
	end
	return list
end
local SHAPES = { Ball = "ball", Cylinder = "cylinder", Wedge = "wedge", CornerWedge = "wedge", Block = "box" }
local function shape(part, meshes)
	local class, extra = part[P].class, part[P].extra
	local size, scale, offset = part.Size, nil, nil
	if extra and extra.mesh then
		local mesh = extra.mesh
		local key = "m" .. mesh.id
		if not D.sent[key] then
			D.sent[key] = true
			local points, faces, shades = {}, {}, {}
			for _, at in mesh.points do
				table.insert(points, n(at.X))
				table.insert(points, n(at.Y))
				table.insert(points, n(at.Z))
			end
			for i, face in mesh.faces do
				table.insert(faces, face[1] - 1)
				table.insert(faces, face[2] - 1)
				table.insert(faces, face[3] - 1)
				local shade = mesh.shade[i]
				for c = 1, 3 do
					table.insert(shades, shade and n(mesh.colors[shade[c]].R) or 1)
				end
			end
			meshes[key] = { p = points, f = faces, s = shades }
		end
		return key, size
	end
	for _, c in part[P].children do
		if W.classes(c[P].class).DataModelMesh then
			local kind = if c[P].class == "SpecialMesh" then c.MeshType.Name else "Brick"
			scale, offset = c.Scale, c.Offset
			local form = if kind == "Sphere" then "ball" elseif kind == "Cylinder" or c[P].class == "CylinderMesh" then "cylinder" elseif kind == "Wedge" then "wedge" elseif kind == "Head" then "ball" else "box"
			return form, if kind == "FileMesh" then size else size * scale, offset
		end
	end
	if class == "WedgePart" or class == "CornerWedgePart" then
		return "wedge", size
	elseif class == "Part" or class == "SpawnLocation" or class == "Seat" then
		local form = SHAPES[part.Shape.Name] or "box"
		if form == "ball" then
			local least = math.min(size.X, size.Y, size.Z)
			size = R.Vector3.one * least
		elseif form == "cylinder" then
			local least = math.min(size.Y, size.Z)
			size = R.Vector3.new(size.X, least, least)
		end
		return form, size
	elseif class == "MeshPart" and part.Name == "Head" then
		return "ball", size
	end
	return "box", size, nil, class == "MeshPart" and not part[P].parent:FindFirstChildOfClass("Humanoid")
end

local C = R.Color3.fromRGB
local GROUND = { Grass = C(106, 127, 63), Sand = C(177, 167, 136), Rock = C(102, 108, 111), Snow = C(195, 199, 218), Mud = C(58, 46, 36), Ground = C(102, 92, 59), Sandstone = C(137, 90, 71), Ice = C(129, 194, 224), Slate = C(63, 127, 107), Concrete = C(127, 102, 63), LeafyGrass = C(115, 132, 74), Basalt = C(30, 30, 37), CrackedLava = C(232, 156, 74), Other = C(130, 125, 115) }
local function gui(root, meshes)
	local out = {}
	for _, item in G.order(root) do
		local inst, b, class = item.inst, item.box, item.inst[P].class
		local one = { b = { n(b[1]), n(b[2]), n(b[3]), n(b[4]) }, r = b[6] ~= 0 and n(b[6]) or nil, clip = item.clip, name = inst.Name }
		local show = false
		local alpha = (1 - inst.BackgroundTransparency) * item.fade
		if alpha > 0.01 then
			one.bg, one.ba, show = rgb(inst.BackgroundColor3), n(alpha), true
		end
		for _, c in inst[P].children do
			local kind = c[P].class
			if kind == "UICorner" then
				one.corner = n(c.CornerRadius.Scale * math.min(b[3], b[4]) + c.CornerRadius.Offset * b[5])
			elseif kind == "UIStroke" and c.Enabled and c.Transparency < 0.98 then
				local words = c.ApplyStrokeMode == R.Enum.ApplyStrokeMode.Contextual and W.property(class, "TextSize")
				one[if words then "ts" else "stroke"] = { rgb(c.Color), n(c.Thickness * b[5]), n((1 - c.Transparency) * item.fade) }
				show = show or not words
			elseif kind == "UIGradient" and c.Enabled then
				local fade = {}
				for _, key in c.Transparency.Keypoints do
					table.insert(fade, { n(key.Time), n(key.Value) })
				end
				one.grad = { c = colors(c.Color), t = fade, r = c.Rotation, o = { c.Offset.X, c.Offset.Y } }
			end
		end
		if W.property(class, "TextSize") and inst.TextTransparency < 0.98 and inst.Text ~= "" then
			local x, y, w, h = G.inner(inst, b)
			local size, text, family = G.sizeOfText(inst, R.Vector2.new(w, h), b[5])
			local _, lines = G.measure(text, size, family, if inst.TextWrapped or inst.TextScaled then w + 1 else nil)
			if inst.TextTruncate ~= R.Enum.TextTruncate.None then
				local room = math.max(1, math.floor(h / math.max(1, size) + 0.05))
				local short = #lines > room
				lines = table.move(lines, 1, math.min(room, #lines), 1, {})
				for i, line in lines do
					if G.measure(line, size, family).X > w + 1 or short and i == #lines then
						while #line > 0 and G.measure(line .. "...", size, family).X > w do
							line = string.sub(line, 1, (utf8.offset(line, -1) or 1) - 1)
						end
						lines[i] = line .. "..."
					end
				end
			end
			one.text = {
				b = { n(x), n(y), n(w), n(h) },
				l = lines, s = n(size), f = family, w = inst.FontFace.Weight.Value, c = rgb(inst.TextColor3), a = n((1 - inst.TextTransparency) * item.fade),
				x = inst.TextXAlignment.Name, y = inst.TextYAlignment.Name,
			}
			if inst.TextStrokeTransparency < 0.98 then
				one.ts = one.ts or { rgb(inst.TextStrokeColor3), 1, n((1 - inst.TextStrokeTransparency) * item.fade) }
			end
			show = true
		end
		if (class == "ImageLabel" or class == "ImageButton") and inst.ImageTransparency < 0.98 and tostring(inst.Image) ~= "" then
			one.image, show = { id = tostring(inst.Image), c = rgb(inst.ImageColor3), a = n((1 - inst.ImageTransparency) * item.fade) }, true
		end
		if class == "ViewportFrame" and inst.CurrentCamera then
			one.view, show = D.scene(inst, inst.CurrentCamera, meshes), true
		end
		if show then
			table.insert(out, one)
		end
	end
	return out
end

function D.scene(root, camera, meshes)
	local list, unknown = {}, 0
	local eye = camera.CFrame
	local whole = root[P].class == "Workspace"
	local function add(part)
		local class = part[P].class
		local alpha = (1 - part.Transparency) * (1 - (whole and part.LocalTransparencyModifier or 0))
		if class == "Terrain" or alpha < 0.03 then
			return
		end
		local cf = part.CFrame
		local reach = part.Size.Magnitude / 2
		local at = eye:PointToObjectSpace(cf.Position)
		if at.Z > reach or whole and at.Magnitude - reach > 4000 then
			return
		end
		if whole and reach / math.max(1, at.Magnitude) < 0.0006 then
			return
		end
		local form, size, offset, guess = shape(part, meshes)
		if offset then
			cf *= R.CFrame.new(offset)
		end
		unknown += if guess then 1 else 0
		local glow = part.Material == R.Enum.Material.Neon
		table.insert(list, { m = form, cf = frame(cf), s = { n(size.X), n(size.Y), n(size.Z) }, c = rgb(part.Color), a = alpha < 0.99 and n(alpha) or nil, g = glow or nil })
	end
	if whole then
		local ground = root:FindFirstChildOfClass("Terrain")
		for _, block in S.fills do
			local name = block.material.Name
			local alpha = if name == "Air" then 0 elseif name == "Water" then 1 - ground.WaterTransparency * 0.9 else 1
			if name == "Water" and ground.WaterTransparency >= 1 then
				alpha = 0
			end
			if alpha > 0.03 then
				local color = if name == "Water" then ground.WaterColor else GROUND[name] or GROUND.Other
				table.insert(list, { m = "box", cf = frame(block.cf), s = { n(block.size.X), n(block.size.Y), n(block.size.Z) }, c = rgb(color), a = alpha < 0.99 and n(alpha) or nil })
			end
		end
		for part in S.solid do
			if part:IsDescendantOf(root) then
				add(part)
			end
		end
	else
		W.walk(root, function(inst)
			if W.classes(inst[P].class).BasePart then
				add(inst)
			end
		end)
	end
	return { cam = frame(eye), fov = camera.FieldOfView, parts = list, unknown = unknown }
end

local FACES = { Front = { 0, 0, -1 }, Back = { 0, 0, 1 }, Left = { -1, 0, 0 }, Right = { 1, 0, 0 }, Top = { 0, 1, 0 }, Bottom = { 0, -1, 0 } }
function D.write(path)
	local meshes = {}
	local world = W.service(W.game, "Workspace")
	local camera, light = world.CurrentCamera, W.service(W.game, "Lighting")
	local out = D.scene(world, camera, meshes)
	out.view = { S.viewport.X, S.viewport.Y }
	out.inset = S.inset or 58
	local sky = light:FindFirstChildOfClass("Atmosphere")
	out.sky = { top = rgb(light.OutdoorAmbient), haze = sky and rgb(sky.Color), clock = light.ClockTime, fog = { rgb(light.FogColor), light.FogEnd } }
	local sun = light:GetSunDirection()
	out.sun = { sun.X, sun.Y, sun.Z }
	out.screens, out.boards, out.panels = {}, {}, {}
	for _, screen in G.screens(S.player) do
		table.insert(out.screens, gui(screen, meshes))
	end
	local eye = camera.CFrame.Position
	local function hang(inst)
		local class = inst[P].class
		if class == "BillboardGui" and inst.Enabled then
			local x, y, w, h, depth = G.board(inst, camera)
			if x and w > 2 and x < S.viewport.X and y < S.viewport.Y and x + w > 0 and y + h > 0 then
				table.insert(out.boards, { x = n(x), y = n(y), w = n(w), h = n(h), depth = n(depth), top = inst.AlwaysOnTop, items = gui(inst, meshes) })
			end
		elseif class == "SurfaceGui" and inst.Enabled then
			local on = inst.Adornee or inst[P].parent
			if on and W.classes(on[P].class).BasePart then
				local cf, face = on.CFrame, FACES[inst.Face.Name]
				local out3 = R.Vector3.new(face[1], face[2], face[3])
				local mid = cf:PointToWorldSpace(out3 * on.Size / 2)
				if on.Size.Magnitude / math.max(1, (mid - eye).Magnitude) > 0.02 and cf:VectorToWorldSpace(out3):Dot(eye - mid) > 0 then
					G.solve(inst)
					local b = G.box(inst)
					local _, _, w, h = 0, 0, inst.AbsoluteSize.X, inst.AbsoluteSize.Y
					table.insert(out.panels, { cf = frame(cf), s = { on.Size.X, on.Size.Y, on.Size.Z }, face = inst.Face.Name, w = w, h = h, items = gui(inst, meshes) })
				end
			end
		end
	end
	W.walk(world, hang)
	W.walk(S.player:FindFirstChildOfClass("PlayerGui"), hang)
	out.meshes = meshes
	fs.writeFile(path, serde.encode("json", out))
	return #out.parts
end

return D
