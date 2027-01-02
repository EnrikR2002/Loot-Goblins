--!native
--!nocheck
-- Where every label, button and frame ends up on the screen, worked out the way Roblox does it.
local W = require("./world")
local S = require("./services")
local R, P, getters, methods = W.R, W.P, W.getters, W.methods
local Enum, Vector2, CFrame, Vector3 = R.Enum, R.Vector2, R.CFrame, R.Vector3
local G = {}
S.gui = G

-- Letter widths as a share of the text size: close to the game's fonts, not exact.
local NARROW, WIDE = {}, {}
for c in string.gmatch("iljI.,:;'!|()[] tfr", ".") do
	NARROW[c] = true
end
for c in string.gmatch("mwMW@%&", ".") do
	WIDE[c] = true
end
local FAMILY = { Bangers = 0.43, LuckiestGuy = 0.6, FredokaOne = 0.55, Nunito = 0.54, Gotham = 0.57, Montserrat = 0.57, Arcade = 0.9, Code = 0.6 }
local function family(inst)
	local ok, name = pcall(function()
		return string.match(inst.FontFace.Family, "([^/]+)%.json$")
	end)
	return ok and name or "Gotham"
end
G.family = family
G.widths = {} -- family -> letter code -> width at text size 1, from the real fonts when the picture maker has them
local function lineWidth(text, size, name)
	local em = 0
	local real = G.widths[name]
	if real then
		for _, code in utf8.codes(text) do
			em += real[code] or 0.8
		end
		return em * size
	end
	for _, code in utf8.codes(text) do
		local c = utf8.char(code)
		em += if code > 0x2000 then 1.1 elseif NARROW[c] then 0.3 elseif WIDE[c] then 0.85 else 0.56
	end
	return em * size * (FAMILY[name] or 0.56) / 0.56
end
local function plain(text)
	text = string.gsub(text, "<br%s*/?>", "\n")
	text = string.gsub(text, "<[^<>]+>", "")
	text = string.gsub(string.gsub(string.gsub(text, "&lt;", "<"), "&gt;", ">"), "&amp;", "&")
	return text
end
G.plain = plain
function G.wrap(text, size, name, width)
	local lines, widest = {}, 0
	for _, raw in string.split(text, "\n") do
		local line = ""
		for _, word in string.split(raw, " ") do
			local try = if line == "" then word else line .. " " .. word
			if width and line ~= "" and lineWidth(try, size, name) > width then
				table.insert(lines, line)
				line = word
			else
				line = try
			end
		end
		table.insert(lines, line)
	end
	for _, line in lines do
		widest = math.max(widest, lineWidth(line, size, name))
	end
	return lines, widest
end
function G.measure(text, size, name, width)
	local lines, widest = G.wrap(text, size, name, width)
	return Vector2.new(math.ceil(widest), math.ceil(#lines * size)), lines
end
local function sizeOfText(inst, box, scale)
	local text = inst.Text
	if inst.RichText then
		text = plain(text)
	end
	local name = family(inst)
	if not inst.TextScaled then
		return inst.TextSize * scale, text, name
	end
	local low, high = 1, 100
	for _, c in inst[P].children do
		if c[P].class == "UITextSizeConstraint" then
			low, high = c.MinTextSize, c.MaxTextSize
		end
	end
	local best = low
	while low <= high do
		local mid = (low + high) // 2
		local bounds = G.measure(text, mid, name, if inst.TextWrapped or inst.TextScaled then box.X else nil)
		if bounds.X <= box.X and bounds.Y <= box.Y then
			best, low = mid, mid + 1
		else
			high = mid - 1
		end
	end
	return best, text, name
end
G.sizeOfText = sizeOfText

-- A label's own UIPadding moves its words too, not only what is inside it.
function G.inner(inst, b)
	local pad = inst:FindFirstChildOfClass("UIPadding")
	if not pad then
		return b[1], b[2], b[3], b[4]
	end
	local s = b[5]
	local left, right = pad.PaddingLeft.Scale * b[3] + pad.PaddingLeft.Offset * s, pad.PaddingRight.Scale * b[3] + pad.PaddingRight.Offset * s
	local top, bottom = pad.PaddingTop.Scale * b[4] + pad.PaddingTop.Offset * s, pad.PaddingBottom.Scale * b[4] + pad.PaddingBottom.Offset * s
	return b[1] + left, b[2] + top, math.max(0, b[3] - left - right), math.max(0, b[4] - top - bottom)
end

local place = {} -- instance -> { x, y, w, h, scale, turn }
local solvedAt = {}
local function pick(inst, class)
	for _, c in inst[P].children do
		if c[P].class == class then
			return c
		end
	end
	return nil
end
local isObject = setmetatable({}, { __index = function(t, class)
	local is = W.classes(class).GuiObject == true
	t[class] = is
	return is
end })

local settle
local function measure(inst, w, h, scale)
	local own = pick(inst, "UIScale")
	local by = scale * (own and own.Scale or 1)
	local size = inst.Size
	local constraint = inst.SizeConstraint
	local rw = if constraint == Enum.SizeConstraint.RelativeYY then h else w
	local rh = if constraint == Enum.SizeConstraint.RelativeXX then w else h
	local grow = own and own.Scale or 1
	local x, y = (size.X.Scale * rw) * grow + size.X.Offset * by, (size.Y.Scale * rh) * grow + size.Y.Offset * by
	local aspect = pick(inst, "UIAspectRatioConstraint")
	if aspect and aspect.AspectRatio > 0 then
		local ratio = aspect.AspectRatio
		if aspect.AspectType == Enum.AspectType.ScaleWithParentSize then
			x, y = w, h
		end
		if aspect.DominantAxis == Enum.DominantAxis.Width and aspect.AspectType == Enum.AspectType.ScaleWithParentSize then
			y = x / ratio
		elseif x / math.max(y, 1e-6) > ratio then
			x = y * ratio
		else
			y = x / ratio
		end
	end
	local limit = pick(inst, "UISizeConstraint")
	if limit then
		x = math.clamp(x, limit.MinSize.X * by, math.max(limit.MinSize.X, limit.MaxSize.X) * by)
		y = math.clamp(y, limit.MinSize.Y * by, math.max(limit.MinSize.Y, limit.MaxSize.Y) * by)
	end
	local auto = inst.AutomaticSize
	if auto ~= Enum.AutomaticSize.None then
		local ax = auto == Enum.AutomaticSize.X or auto == Enum.AutomaticSize.XY
		local ay = auto == Enum.AutomaticSize.Y or auto == Enum.AutomaticSize.XY
		local cw, ch = settle(inst, 0, 0, if ax then 0 else x, if ay then 0 else y, by, 0, true, ax, ay)
		if ax then
			x = math.max(x, cw)
		end
		if ay then
			y = math.max(y, ch)
		end
	end
	return x, y, by
end

-- Lays out the children of `inst` inside a box, and returns how much room they need.
function settle(inst, x, y, w, h, scale, turn, dry, ax, ay)
	local pad = pick(inst, "UIPadding")
	local left, top, right, bottom = 0, 0, 0, 0
	if pad then
		left, right = pad.PaddingLeft.Scale * w + pad.PaddingLeft.Offset * scale, pad.PaddingRight.Scale * w + pad.PaddingRight.Offset * scale
		top, bottom = pad.PaddingTop.Scale * h + pad.PaddingTop.Offset * scale, pad.PaddingBottom.Scale * h + pad.PaddingBottom.Offset * scale
	end
	local iw, ih = math.max(0, w - left - right), math.max(0, h - top - bottom)
	local ix, iy = x + left, y + top
	local needW, needH = 0, 0
	local kind = inst[P].class
	if dry and W.classes(kind).GuiObject and W.property(kind, "TextSize") then
		local size, text, name = sizeOfText(inst, Vector2.new(if ax then 1e5 else iw, if ay then 1e5 else ih), scale)
		local bounds = G.measure(text, size, name, if inst.TextWrapped and not ax then iw else nil)
		needW, needH = bounds.X, bounds.Y
	end
	if kind == "ScrollingFrame" and not dry then
		local canvas = inst.CanvasSize
		local cw, ch = canvas.X.Scale * w + canvas.X.Offset * scale, canvas.Y.Scale * h + canvas.Y.Offset * scale
		local auto = inst.AutomaticCanvasSize
		if auto ~= Enum.AutomaticSize.None then
			local nw, nh = settle(inst, 0, 0, w, h, scale, 0, true, true, true)
			if auto ~= Enum.AutomaticSize.Y then
				cw = math.max(cw, nw)
			end
			if auto ~= Enum.AutomaticSize.X then
				ch = math.max(ch, nh)
			end
		end
		cw, ch = math.max(cw, w), math.max(ch, h)
		inst[P].canvas = Vector2.new(cw, ch)
		local at = inst.CanvasPosition
		ix -= math.clamp(at.X, 0, cw - w)
		iy -= math.clamp(at.Y, 0, ch - h)
		iw, ih = math.max(0, cw - left - right), math.max(0, ch - top - bottom)
	end
	local kids = {}
	for i, c in inst[P].children do
		if isObject[c[P].class] and c.Visible then
			table.insert(kids, { inst = c, i = i })
		end
	end
	local list, grid = pick(inst, "UIListLayout"), pick(inst, "UIGridLayout")
	local layout = list or grid
	if not layout then
		for _, kid in kids do
			local c = kid.inst
			local cw, ch, by = measure(c, iw, ih, scale)
			local at, anchor = c.Position, c.AnchorPoint
			local cx = ix + at.X.Scale * iw + at.X.Offset * scale - anchor.X * cw
			local cy = iy + at.Y.Scale * ih + at.Y.Offset * scale - anchor.Y * ch
			needW, needH = math.max(needW, cx - ix + cw), math.max(needH, cy - iy + ch)
			if not dry then
				local t = turn + c.Rotation
				place[c] = { cx, cy, cw, ch, by, t }
				settle(c, cx, cy, cw, ch, by, t)
			end
		end
		return needW + left + right, needH + top + bottom
	end
	if layout.SortOrder == Enum.SortOrder.Name then
		table.sort(kids, function(a, b)
			return if a.inst.Name == b.inst.Name then a.i < b.i else a.inst.Name < b.inst.Name
		end)
	else
		table.sort(kids, function(a, b)
			return if a.inst.LayoutOrder == b.inst.LayoutOrder then a.i < b.i else a.inst.LayoutOrder < b.inst.LayoutOrder
		end)
	end
	local across = layout.FillDirection == Enum.FillDirection.Horizontal
	local ha = if layout.HorizontalAlignment == Enum.HorizontalAlignment.Center then 0.5 elseif layout.HorizontalAlignment == Enum.HorizontalAlignment.Right then 1 else 0
	local va = if layout.VerticalAlignment == Enum.VerticalAlignment.Center then 0.5 elseif layout.VerticalAlignment == Enum.VerticalAlignment.Bottom then 1 else 0
	local rows, row = {}, { long = 0, wide = 0 }
	local gapLong, gapWide
	local room = if across then iw else ih
	if ax and across or ay and not across then
		room = math.huge
	end
	if grid then
		local cell, gap = grid.CellSize, grid.CellPadding
		local cw, ch = cell.X.Scale * iw + cell.X.Offset * scale, cell.Y.Scale * ih + cell.Y.Offset * scale
		local gx, gy = gap.X.Scale * iw + gap.X.Offset * scale, gap.Y.Scale * ih + gap.Y.Offset * scale
		gapLong, gapWide = if across then gx else gy, if across then gy else gx
		for _, kid in kids do
			kid.w, kid.h, kid.by = cw, ch, scale * (pick(kid.inst, "UIScale") and pick(kid.inst, "UIScale").Scale or 1)
		end
	else
		local gap = list.Padding
		gapLong = gap.Scale * (if across then iw else ih) + gap.Offset * scale
		gapWide = gapLong
		for _, kid in kids do
			kid.w, kid.h, kid.by = measure(kid.inst, iw, ih, scale)
		end
	end
	local most = grid and grid.FillDirectionMaxCells > 0 and grid.FillDirectionMaxCells or math.huge
	local wraps = grid ~= nil or list.Wraps
	for _, kid in kids do
		local long, wide = if across then kid.w else kid.h, if across then kid.h else kid.w
		if #row > 0 and wraps and (row.long + gapLong + long > room + 0.5 or #row >= most) then
			table.insert(rows, row)
			row = { long = 0, wide = 0 }
		end
		row.long += long + (if #row > 0 then gapLong else 0)
		row.wide = math.max(row.wide, wide)
		table.insert(row, kid)
	end
	if #row > 0 then
		table.insert(rows, row)
	end
	local long, wide = 0, 0
	for i, r in rows do
		long, wide = math.max(long, r.long), wide + r.wide + (if i > 1 then gapWide else 0)
	end
	local totalW, totalH = if across then long else wide, if across then wide else long
	layout[P].content = Vector2.new(totalW, totalH)
	needW, needH = math.max(needW, totalW), math.max(needH, totalH)
	if not dry then
		local flexible = list and (if across then list.HorizontalFlex else list.VerticalFlex) == Enum.UIFlexAlignment.Fill
		local side = (if across then va else ha) * ((if across then ih else iw) - wide)
		for _, r in rows do
			local spare = (if across then iw else ih) - r.long
			local at = (if across then ha else va) * spare
			if flexible and spare > 0 then
				at = 0
			end
			for _, kid in ipairs(r) do
				if flexible and spare > 0 then
					if across then
						kid.w += spare / #r
					else
						kid.h += spare / #r
					end
				end
				local inner = (if across then va else ha) * (r.wide - (if across then kid.h else kid.w))
				local cx, cy = if across then ix + at else ix + side + inner, if across then iy + side + inner else iy + at
				local t = turn + kid.inst.Rotation
				place[kid.inst] = { cx, cy, kid.w, kid.h, kid.by, t }
				settle(kid.inst, cx, cy, kid.w, kid.h, kid.by, t)
				at += (if across then kid.w else kid.h) + gapLong
			end
			side += r.wide + gapWide
		end
	end
	return needW + left + right, needH + top + bottom
end

local function screenBox(gui)
	local inset = S.inset or 58
	local class = gui[P].class
	if class == "ScreenGui" then
		if gui.IgnoreGuiInset or gui.ScreenInsets == Enum.ScreenInsets.None or gui.ScreenInsets == Enum.ScreenInsets.DeviceSafeInsets then
			return 0, -inset, S.viewport.X, S.viewport.Y
		end
		return 0, 0, S.viewport.X, S.viewport.Y - inset
	elseif class == "SurfaceGui" then
		local on = gui.Adornee or gui[P].parent
		if gui.SizingMode == Enum.SurfaceGuiSizingMode.PixelsPerStud and on and W.classes(on[P].class).BasePart then
			local s, face = on.Size, gui.Face.Name
			local w, h = s.X, s.Y
			if face == "Left" or face == "Right" then
				w = s.Z
			elseif face == "Top" or face == "Bottom" then
				h = s.Z
			end
			return 0, 0, w * gui.PixelsPerStud, h * gui.PixelsPerStud
		end
		return 0, 0, gui.CanvasSize.X, gui.CanvasSize.Y
	end
	return 0, 0, gui[P].boardW or 0, gui[P].boardH or 0
end

-- A BillboardGui's place depends on the camera, so it is worked out each time a picture is drawn.
function G.board(gui, camera)
	local on = gui.Adornee or gui[P].parent
	if not on or not (W.classes(on[P].class).PVInstance or W.classes(on[P].class).Attachment) then
		return nil
	end
	local cf = if W.classes(on[P].class).Attachment then on.WorldCFrame else on:GetPivot()
	local at = cf.Position + gui.StudsOffsetWorldSpace + camera.CFrame:VectorToWorldSpace(gui.StudsOffset)
	if W.classes(on[P].class).BasePart then
		at += cf:VectorToWorldSpace(gui.ExtentsOffsetWorldSpace * on.Size / 2)
	end
	local spot = S.project(camera, at)
	local away = (camera.CFrame.Position - at).Magnitude
	if spot.Z <= 0 or gui.MaxDistance > 0 and away > gui.MaxDistance then
		return nil
	end
	local perStud = S.viewport.Y / 2 / math.tan(math.rad(camera.FieldOfView) / 2) / spot.Z
	local size = gui.Size
	local w, h = size.X.Scale * perStud + size.X.Offset, size.Y.Scale * perStud + size.Y.Offset
	gui[P].boardW, gui[P].boardH = w, h
	solvedAt[gui] = nil
	return spot.X - w / 2 - gui.SizeOffset.X * w, spot.Y - h / 2 + gui.SizeOffset.Y * h, w, h, spot.Z
end

local function rootOf(inst)
	local at = inst
	while at do
		if W.classes(at[P].class).LayerCollector then
			return at
		end
		at = at[P].parent
	end
	return nil
end
function G.solve(gui)
	if solvedAt[gui] == W.guiVersion then
		return
	end
	solvedAt[gui] = W.guiVersion
	local x, y, w, h = screenBox(gui)
	place[gui] = { x, y, w, h, 1, 0 }
	settle(gui, x, y, w, h, 1, 0)
	solvedAt[gui] = W.guiVersion
end
local ZERO = { 0, 0, 0, 0, 1, 0 }
function G.box(inst)
	local gui = rootOf(inst)
	if not gui then
		return ZERO
	end
	G.solve(gui)
	return place[inst] or ZERO
end
local boxed = {
	AbsolutePosition = function(self)
		local b = G.box(self)
		return Vector2.new(b[1], b[2])
	end,
	AbsoluteSize = function(self)
		local b = G.box(self)
		return Vector2.new(b[3], b[4])
	end,
	AbsoluteRotation = function(self)
		return G.box(self)[6]
	end,
}
getters.GuiBase2d = boxed
getters.ScrollingFrame = {
	AbsoluteCanvasSize = function(self, state)
		G.box(self)
		return state.canvas or Vector2.zero
	end,
	AbsoluteWindowSize = boxed.AbsoluteSize,
}
getters.UILayout = {}
getters.UIListLayout = {
	AbsoluteContentSize = function(self, state)
		if state.parent then
			G.box(state.parent)
		end
		return state.content or Vector2.zero
	end,
}
getters.UIGridLayout = getters.UIListLayout
local function bounds(self)
	local b = G.box(self)
	local _, _, w, h = G.inner(self, b)
	local box = Vector2.new(w, h)
	local size, text, name = sizeOfText(self, box, b[5])
	return (G.measure(text, size, name, if self.TextWrapped or self.TextScaled then box.X else nil))
end
for _, class in { "TextLabel", "TextButton", "TextBox" } do
	getters[class] = {
		TextBounds = bounds,
		TextFits = function(self)
			local b, t = G.box(self), bounds(self)
			return t.X <= b[3] + 1 and t.Y <= b[4] + 1
		end,
		ContentText = function(self)
			return if self.RichText then plain(self.Text) else self.Text
		end,
		Font = function(self, state)
			return state.font or Enum.Font.Gotham
		end,
	}
	W.setters[class] = {
		Font = function(self, state, font)
			if type(font) == "string" then
				font = Enum.Font[font]
			end
			state.font = font
			self.FontFace = R.Font.fromEnum(font)
		end,
	}
end
methods.TextBox = { CaptureFocus = function() end, ReleaseFocus = function() end, IsFocused = function()
	return false
end }
methods.TextService = {
	GetTextSize = function(_, text, size, font, frame)
		return (G.measure(text, size, tostring(font.Name), if frame.X > 0 then frame.X else nil))
	end,
	GetTextBoundsAsync = function(_, params)
		return (G.measure(params.Text, params.Size, "Gotham", if params.Width > 0 then params.Width else nil))
	end,
	FilterStringAsync = function(_, text)
		return { GetNonChatStringForBroadcastAsync = function()
			return text
		end, GetChatForUserAsync = function()
			return text
		end }
	end,
}

-- Every visible object of a gui, back to front, each with the box that clips it.
function G.order(gui)
	G.solve(gui)
	local out, sibling = {}, true
	pcall(function()
		sibling = gui.ZIndexBehavior ~= Enum.ZIndexBehavior.Global
	end)
	local function visit(inst, clip, fade)
		local kids = {}
		for i, c in inst[P].children do
			if isObject[c[P].class] and c.Visible then
				table.insert(kids, { c = c, i = i, z = c.ZIndex })
			elseif c[P].class == "Folder" then
				visit(c, clip, fade)
			end
		end
		table.sort(kids, function(a, b)
			return if a.z == b.z then a.i < b.i else a.z < b.z
		end)
		for _, kid in kids do
			local c, b = kid.c, place[kid.c]
			if b then
				local f = fade
				if c[P].class == "CanvasGroup" then
					f *= 1 - c.GroupTransparency
				end
				table.insert(out, { inst = c, box = b, clip = clip, fade = f, z = kid.z, n = #out })
				local inner = clip
				if c.ClipsDescendants or c[P].class == "ScrollingFrame" or c[P].class == "CanvasGroup" then
					local x0, y0, x1, y1 = b[1], b[2], b[1] + b[3], b[2] + b[4]
					if clip then
						x0, y0, x1, y1 = math.max(x0, clip[1]), math.max(y0, clip[2]), math.min(x1, clip[3]), math.min(y1, clip[4])
					end
					inner = { x0, y0, x1, y1 }
				end
				visit(c, inner, f)
			end
		end
	end
	visit(gui, nil, 1)
	if not sibling then
		table.sort(out, function(a, b)
			return if a.z == b.z then a.n < b.n else a.z < b.z
		end)
	end
	return out
end
function G.screens(player)
	local list = {}
	for _, gui in player:FindFirstChildOfClass("PlayerGui"):GetChildren() do
		if gui[P].class == "ScreenGui" and gui.Enabled then
			table.insert(list, gui)
		end
	end
	table.sort(list, function(a, b)
		return if a.DisplayOrder == b.DisplayOrder then a[P].id < b[P].id else a.DisplayOrder < b.DisplayOrder
	end)
	return list
end
-- What is under a point, front first (y as the game counts it: 0 is below the top bar).
function G.at(_, x, y)
	local found = {}
	local screens = G.screens(S.player)
	for i = #screens, 1, -1 do
		local order = G.order(screens[i])
		for j = #order, 1, -1 do
			local item = order[j]
			local b, c = item.box, item.clip
			if x >= b[1] and y >= b[2] and x < b[1] + b[3] and y < b[2] + b[4] and (not c or x >= c[1] and y >= c[2] and x < c[3] and y < c[4]) then
				table.insert(found, item.inst)
			end
		end
	end
	return found
end

return G
