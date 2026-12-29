-- Minimal WoW UI mock for Flightpath Touhou's offline tests, adapted from the
-- Flightpath Doom test harness (GPL-2.0-or-later). It models frames, textures,
-- font strings, events, slash commands, timers and a tiny cost model for draw
-- calls so CPU-time metrics can be tested deterministically.
local M = {}
local allFrames = {}
local creation = 0
local nowSec = 0
local profileMs = 0
M.messages = {}
M.echo = false
M.addonPaths = {} -- load-on-demand addon name -> directory (set by the harness)
M.taxi = false
function UnitOnTaxi(unit) return M.taxi and true or false end
M.music = { playing = nil, plays = {}, stops = 0, attempts = 0, fail = false, sounds = {} }
function PlayMusic(path)
	M.music.attempts = M.music.attempts + 1
	if M.music.fail then return false end
	M.music.playing = path
	M.music.plays[#M.music.plays + 1] = path
	return true
end
function StopMusic()
	M.music.stops = M.music.stops + 1
	M.music.playing = nil
end
function PlaySoundFile(path, channel)
	M.music.lastSound = path
	M.music.sounds[#M.music.sounds + 1] = { path = path, channel = channel }
	return true, 1
end
M.screenW, M.screenH = 1920, 1080
M.framerate = 60
M.apiCostMs = 0.001 -- simulated cost of one texture API call
M.textureCalls = 0
M.texcoordCalls = 0
M.pointCalls = 0
M.textCalls = 0
M.blendCalls = 0
M.rotationCalls = 0
M.blendSupported = true
M.fixedTime = 1790000000

local function work(ms)
	profileMs = profileMs + (ms or M.apiCostMs)
end

local function addMessage(message)
	M.messages[#M.messages + 1] = message
	if M.echo then print(message) end
end

local Region = {}
Region.__index = Region
function Region:SetPoint(point, rel, relPoint, x, y)
	self.points = self.points or {}
	local rec = { point = point, rel = rel, relPoint = relPoint, x = x or 0, y = y or 0 }
	-- Like WoW, SetPoint replaces an existing anchor with the same point name
	-- instead of appending a new anchor every frame (the old append model
	-- leaked an unbounded point-history table for every moved pooled texture).
	local replaced = false
	for i = 1, #self.points do
		if self.points[i].point == point then
			self.points[i] = rec
			replaced = true
			break
		end
	end
	if not replaced then self.points[#self.points + 1] = rec end
	self.px, self.py = x or 0, y or 0
	M.pointCalls = M.pointCalls + 1
	work()
end
function Region:ClearAllPoints() self.points = {} end
function Region:GetParent() return self.parent end
function Region:SetAllPoints(rel) self.allPoints = rel or true end
function Region:SetSize(w, h) self.w, self.h = w, h end
function Region:SetWidth(w) self.w = w end
function Region:SetHeight(h) self.h = h end
function Region:GetWidth() return self.w or 0 end
function Region:GetHeight() return self.h or 0 end
function Region:GetSize() return self.w or 0, self.h or 0 end
function Region:GetPoint(i)
	local p = self.points and self.points[i or 1]
	if not p then return nil end
	return p.point, p.rel, p.relPoint, p.x, p.y
end
function Region:GetNumPoints() return self.points and #self.points or 0 end
function Region:Show() self.visible = true end
function Region:Hide() self.visible = false end
function Region:SetShown(v) self.visible = v and true or false end
function Region:IsShown() return self.visible == true end
function Region:SetAlpha(a) self.alpha = a end
function Region:GetAlpha() return self.alpha or 1 end
local function removeFromList(list, item)
	if type(list) ~= "table" then return end
	for i = #list, 1, -1 do
		if list[i] == item then table.remove(list, i) end
	end
end
local function appendUnique(list, item)
	for i = 1, #list do
		if list[i] == item then return end
	end
	list[#list + 1] = item
end
function Region:SetParent(parent)
	local old = self.parent
	if old and old ~= parent then
		if old.textures then removeFromList(old.textures, self) end
		if old.fontStrings then removeFromList(old.fontStrings, self) end
		if old.children then removeFromList(old.children, self) end
	end
	self.parent = parent
	if parent then
		if self.isTexture then
			parent.textures = parent.textures or {}
			appendUnique(parent.textures, self)
		elseif self.isFontString then
			parent.fontStrings = parent.fontStrings or {}
			appendUnique(parent.fontStrings, self)
		else
			parent.children = parent.children or {}
			appendUnique(parent.children, self)
		end
	end
end

local Texture = setmetatable({}, { __index = Region })
Texture.__index = Texture
function Texture:SetTexture(path, wrapH, wrapV, filter)
	self.path = path
	self.wrapH, self.wrapV, self.filter = wrapH, wrapV, filter
	self.color = nil
	M.textureCalls = M.textureCalls + 1
	work()
end
function Texture:SetColorTexture(r, g, b, a)
	self.color = { r, g, b, a or 1 }
	self.path = nil
	M.textureCalls = M.textureCalls + 1
	work()
end
function Texture:SetTexCoord(...)
	local n = select("#", ...)
	if n == 4 then
		local l, r, t, b = ...
		self.tc = { l, t, l, b, r, t, r, b }
	else
		self.tc = { ... }
	end
	M.texcoordCalls = M.texcoordCalls + 1
	work()
end
function Texture:SetVertexColor(r, g, b, a)
	self.vc = { r, g, b, a or 1 }
	work()
end
function Texture:SetRotation(angle)
	self.rotation = angle
	M.rotationCalls = M.rotationCalls + 1
	work()
end
function Texture:SetBlendMode(mode)
	if not M.blendSupported then error("blend mode not supported") end
	if mode ~= "ADD" and mode ~= "BLEND" and mode ~= "MOD" then
		error("unsupported blend mode: " .. tostring(mode))
	end
	self.blend = mode
	M.blendCalls = M.blendCalls + 1
	work()
end
function Texture:GetBlendMode() return self.blend or "BLEND" end
function Texture:SetSnapToPixelGrid() end
function Texture:SetTexelSnappingBias() end

local FontString = {}
for name, fn in pairs(Region) do
	if name ~= "__index" then FontString[name] = fn end
end
FontString.__index = FontString
function FontString:SetText(text)
	self.text = tostring(text or "")
	M.textCalls = M.textCalls + 1
	work()
end
function FontString:GetText() return self.text or "" end
function FontString:SetTextColor(r, g, b, a) self.textColor = { r, g, b, a or 1 } end
function FontString:SetJustifyH(v) self.justifyH = v end
function FontString:SetJustifyV(v) self.justifyV = v end
-- Deterministic rough string metrics (in the font string's local coordinate
-- units, before scale) so offline tests can verify HUD label bounds.
local MOCK_FONT_CHAR_W = {
	GameFontNormalSmall = 5.5,
	GameFontNormal = 6.5,
	GameFontNormalLarge = 8.5,
	GameFontHighlightLarge = 10,
}
local MOCK_FONT_H = {
	GameFontNormalSmall = 11,
	GameFontNormal = 13,
	GameFontNormalLarge = 17,
	GameFontHighlightLarge = 20,
}
function FontString:GetStringWidth()
	local n = #(self.text or "")
	return n * (MOCK_FONT_CHAR_W[self.template] or 6)
end
function FontString:GetStringHeight()
	return MOCK_FONT_H[self.template] or 13
end

local Frame = setmetatable({}, { __index = Region })
Frame.__index = Frame
function Frame:CreateTexture(name, layer)
	creation = creation + 1
	local t = setmetatable({
		parent = self, name = name, layer = layer, order = creation, visible = true,
		vc = { 1, 1, 1, 1 }, alpha = 1, isTexture = true,
	}, Texture)
	self.textures[#self.textures + 1] = t
	return t
end
function Frame:CreateFontString(name, layer, template)
	creation = creation + 1
	local fs = setmetatable({
		parent = self, name = name, layer = layer, template = template, order = creation,
		visible = true, text = "", alpha = 1, isFontString = true,
	}, FontString)
	self.fontStrings[#self.fontStrings + 1] = fs
	return fs
end
function Frame:GetChildren() return self.children or {} end
function Frame:GetRegions()
	local out = {}
	local tex = self.textures or {}
	for i = 1, #tex do out[#out + 1] = tex[i] end
	local fs = self.fontStrings or {}
	for i = 1, #fs do out[#out + 1] = fs[i] end
	return out
end
function Frame:SetFrameLevel(level) self.level = level end
function Frame:GetFrameLevel() return self.level or 0 end
function Frame:SetFrameStrata(strata) self.strata = strata end
function Frame:SetToplevel(v) self.toplevel = v and true or false end
function Frame:SetClampedToScreen(v) self.clamped = v and true or false end
function Frame:SetClipsChildren(v) self.clips = v and true or false end
function Frame:EnableMouse(v) self.mouseEnabled = v and true or false end
function Frame:SetMovable(v) self.movable = v and true or false end
function Frame:EnableKeyboard(v) self.keyboardEnabled = v and true or false end
function Frame:SetPropagateKeyboardInput(v) self.propagate = v and true or false end
function Frame:IsKeyboardEnabled() return self.keyboardEnabled == true end
function Frame:SetScript(event, fn) self.scripts[event] = fn end
function Frame:GetScript(event) return self.scripts[event] end
function Frame:RegisterEvent(event) self.events[event] = true end
function Frame:UnregisterEvent(event) self.events[event] = nil end
function Frame:Show()
	local was = self.visible
	self.visible = true
	if not was and self.scripts and self.scripts.OnShow then self.scripts.OnShow(self) end
end
function Frame:Hide()
	local was = self.visible
	self.visible = false
	if was and self.scripts and self.scripts.OnHide then self.scripts.OnHide(self) end
end
function Frame:GetScale() return self.scale or 1 end
function Frame:GetEffectiveScale() return self.scale or 1 end
function Frame:SetScale(scale) self.scale = scale end
function Frame:Click(button)
	local fn = self.scripts.OnClick
	if fn then fn(self, button or "LeftButton") end
end
function Frame:MouseDown(button)
	local fn = self.scripts.OnMouseDown
	if fn then return fn(self, button or "LeftButton") end
end
function Frame:MouseUp(button)
	local fn = self.scripts.OnMouseUp
	if fn then return fn(self, button or "LeftButton") end
end
function Frame:MouseLeave()
	local fn = self.scripts.OnLeave
	if fn then return fn(self) end
end
function Frame:IsMouseOver() return true end
-- Minimal EditBox surface used by the replay rename field (real WoW frames
-- also expose these; non-EditBox frames simply ignore them in the mock).
function Frame:SetFont(font) self.font = font end
function Frame:SetAutoFocus(v) self.autoFocus = v and true or false end
function Frame:SetMaxLetters(n) self.maxLetters = n end
function Frame:SetText(t) self.text = tostring(t or "") end
function Frame:GetText() return self.text or "" end
function Frame:SetTextInsets(l, r, t, b)
	self.textInsets = { l, r, t, b }
end
function Frame:SetCursorPosition(pos) self.cursorPos = pos end
function Frame:HighlightText(start, stop)
	if start == 0 and stop == 0 then
		self.highlighted = false
	else
		self.highlighted = true
	end
end
function Frame:ClearFocus() self.focused = false end
function Frame:SetFocus() self.focused = true end
function Frame:SetMultiLine(v) self.multiLine = v and true or false end
function Frame:SetDrawsBackground(v) self.drawsBackground = v and true or false end
function Frame:EnableMouseWheel(v) self.mouseWheelEnabled = v and true or false end
function Frame:SetScrollChild(child) self.scrollChild = child end
function Frame:GetScrollChild() return self.scrollChild end
function Frame:SetVerticalScroll(v) self.verticalScroll = tonumber(v) or 0 end
function Frame:GetVerticalScroll() return self.verticalScroll or 0 end
function Frame:GetVerticalScrollRange()
	local child = self.scrollChild
	if not child then return 0 end
	local range = (child:GetHeight() or 0) - (self:GetHeight() or 0)
	if range < 0 then range = 0 end
	return range
end
function Frame:MouseWheel(delta)
	local fn = self.scripts and self.scripts.OnMouseWheel
	if fn then return fn(self, delta) end
end

function CreateFrame(kind, name, parent)
	creation = creation + 1
	local level = parent and ((parent.level or 0) + 1) or 0
	local f = setmetatable({
		kind = kind, name = name, parent = parent, order = creation, visible = true,
		textures = {}, fontStrings = {}, children = {}, scripts = {}, events = {},
		level = level, scale = 1,
	}, Frame)
	allFrames[#allFrames + 1] = f
	if parent then
		parent.children = parent.children or {}
		parent.children[#parent.children + 1] = f
	end
	if name then _G[name] = f end
	return f
end

UIParent = CreateFrame("Frame", "UIParent", nil)
UIParent:SetSize(1600, 900)
UIParent.level = 0
UIParent:Show()

-- Resolve a frame/region's effective screen rectangle (UIParent units,
-- bottom-left origin) the way the real client lays out anchors: a frame's
-- effective scale is the product of its own scale and all parent scales, and
-- SetPoint x/y offsets are multiplied by that effective scale. This is the
-- semantics that matters for scaled fullscreen containers (a scaled frame
-- anchored to an unscaled parent must divide its offsets by its scale).
local function relPointXY(rect, point)
	if point == "TOPLEFT" then return rect.left, rect.top
	elseif point == "TOPRIGHT" then return rect.right, rect.top
	elseif point == "BOTTOMLEFT" then return rect.left, rect.bottom
	elseif point == "BOTTOMRIGHT" then return rect.right, rect.bottom
	elseif point == "TOP" then return (rect.left + rect.right) / 2, rect.top
	elseif point == "BOTTOM" then return (rect.left + rect.right) / 2, rect.bottom
	elseif point == "LEFT" then return rect.left, (rect.bottom + rect.top) / 2
	elseif point == "RIGHT" then return rect.right, (rect.bottom + rect.top) / 2
	end
	return (rect.left + rect.right) / 2, (rect.bottom + rect.top) / 2
end

function M.GetScreenRect(obj)
	if obj == nil then return nil end
	if obj == UIParent then
		local w, h = UIParent:GetWidth(), UIParent:GetHeight()
		return { left = 0, bottom = 0, right = w, top = h, width = w, height = h, scale = 1 }
	end
	local p = obj.points and obj.points[1]
	if not p then return nil end
	local rel = p.rel or obj.parent
	if not rel then rel = UIParent end
	local pr = M.GetScreenRect(rel)
	if not pr then return nil end
	local ownScale = obj.scale or 1
	local effScale = pr.scale * ownScale
	local rx, ry = relPointXY(pr, p.relPoint or p.point or "TOPLEFT")
	local ax = rx + (p.x or 0) * effScale
	local ay = ry + (p.y or 0) * effScale
	local w, h
	if obj.isFontString then
		w = obj.w
		h = obj.h
		if not w or w == 0 then w = obj:GetStringWidth() end
		if not h or h == 0 then h = obj:GetStringHeight() end
	elseif obj.isTexture and obj.allPoints then
		local ar = M.GetScreenRect(obj.allPoints)
		if ar then return ar end
		w, h = obj.w, obj.h
	else
		w, h = obj.w, obj.h
	end
	w = (w or 0) * effScale
	h = (h or 0) * effScale
	local left, right, bottom, top
	local point = p.point or "TOPLEFT"
	if point == "TOPLEFT" then
		left, right, top, bottom = ax, ax + w, ay, ay - h
	elseif point == "TOPRIGHT" then
		right, left, top, bottom = ax, ax - w, ay, ay - h
	elseif point == "BOTTOMLEFT" then
		left, right, bottom, top = ax, ax + w, ay, ay + h
	elseif point == "BOTTOMRIGHT" then
		right, left, bottom, top = ax, ax - w, ay, ay + h
	elseif point == "TOP" then
		left, right, top, bottom = ax - w / 2, ax + w / 2, ay, ay - h
	elseif point == "BOTTOM" then
		left, right, bottom, top = ax - w / 2, ax + w / 2, ay, ay + h
	elseif point == "LEFT" then
		left, right = ax, ax + w
		bottom, top = ay - h / 2, ay + h / 2
	elseif point == "RIGHT" then
		right, left = ax, ax - w
		bottom, top = ay - h / 2, ay + h / 2
	else
		left, right = ax - w / 2, ax + w / 2
		bottom, top = ay - h / 2, ay + h / 2
	end
	return {
		left = left, right = right, bottom = bottom, top = top,
		width = right - left, height = top - bottom, scale = effScale,
	}
end

function GetTime() return nowSec end
function debugprofilestop() return profileMs end
function time() return M.fixedTime + math.floor(nowSec) end
function date(fmt, ts) return os.date("!%Y-%m-%d %H:%M:%S", ts or (M.fixedTime + math.floor(nowSec))) end
function GetScreenWidth() return M.screenW end
function GetScreenHeight() return M.screenH end
function GetFramerate() return M.framerate end
M.playerName = "Tester"
M.realmName = "TestRealm"
M.className = "Mage"
M.classToken = "MAGE"
function UnitName(unit)
	if unit == "player" then return M.playerName end
	return nil
end
function UnitClass(unit)
	if unit == "player" then return M.className, M.classToken end
	return nil
end
function GetRealmName() return M.realmName end
function GetNormalizedRealmName() return M.realmName end

-- Addon-message and custom-channel mock (C_ChatInfo modern path + globals).
M.addonPrefixes = {}
M.sentAddonMessages = {}
M.addonSendAttempts = {}
M.addonSendPlan = {}
M.channels = {}
M.channelLog = {}
M.channelNextId = 1
function RegisterAddonMessagePrefix(prefix)
	if type(prefix) ~= "string" or prefix == "" then return false end
	M.addonPrefixes[prefix] = true
	return true
end
function SendAddonMessage(prefix, text, chatType, target)
	local entry = {
		prefix = prefix, text = text, channel = chatType, target = target,
	}
	M.addonSendAttempts[#M.addonSendAttempts + 1] = entry
	if #M.addonSendPlan > 0 then
		local res = table.remove(M.addonSendPlan, 1)
		if res ~= true then return res end
	end
	M.sentAddonMessages[#M.sentAddonMessages + 1] = entry
	return true
end
function JoinChannelByName(name)
	local id = M.channels[name]
	if not id then
		id = M.channelNextId
		M.channelNextId = M.channelNextId + 1
		M.channels[name] = id
	end
	M.channelLog[#M.channelLog + 1] = { op = "join", name = name, id = id }
	return id
end
function GetChannelName(nameOrId)
	if type(nameOrId) == "number" then
		for name, id in pairs(M.channels) do
			if id == nameOrId then return name end
		end
		return nil
	end
	return M.channels[nameOrId] or 0
end
function LeaveChannel(id)
	for name, cid in pairs(M.channels) do
		if cid == id then
			M.channels[name] = nil
			M.channelLog[#M.channelLog + 1] = { op = "leave", name = name, id = id }
			return true
		end
	end
	M.channelLog[#M.channelLog + 1] = { op = "leave", name = nil, id = id }
	return false
end
C_ChatInfo = {
	RegisterAddonMessagePrefix = RegisterAddonMessagePrefix,
	SendAddonMessage = SendAddonMessage,
	JoinChannelByName = JoinChannelByName,
	GetChannelName = GetChannelName,
	LeaveChannel = LeaveChannel,
}
function M.EmitAddonMessage(prefix, text, channel, sender, channelName)
	local channelIndex = nil
	if channel == "CHANNEL" then
		if channelName then channelIndex = M.channels[channelName] end
		if not channelIndex then
			channelName = channelName or "FlightpathTouhou"
			channelIndex = M.channels[channelName] or 0
		end
	end
	SendEvent("CHAT_MSG_ADDON", prefix, text, channel, sender or "Peer-Realm",
		nil, nil, nil, channelIndex, channelName)
end
-- Sparse CVar map: unknown CVars return nil (like WoW), while seeded values
-- may be strings or numbers. SetCVar updates the map and records per-name call
-- counts so tests can assert lowering/restoring and no steady-frame churn.
M.cvars = { maxFPS = "120", maxFPSForeground = "120", vsync = "0" }
M.cvarSetCalls = {}
M.cvarCascadeCalls = {}
-- Optional per-name refusal map: M.cvarRefuse[name] = true makes SetCVar
-- return false without changing M.cvars (simulates rejected/invalid cvars).
M.cvarRefuse = {}
-- Optional preset maps for tests: M.graphicsQualityPresets[tostring(value)]
-- and M.raidGraphicsQualityPresets[tostring(value)] list the dependent CVars
-- the client rewrites internally when SetCVar("graphicsQuality"/
-- "raidGraphicsQuality", value) applies a graphics preset.
M.graphicsQualityPresets = nil
M.raidGraphicsQualityPresets = nil
function GetCVar(name)
	return M.cvars[name]
end
local function applyCvarPreset(tableMap, presetName, value)
	if type(tableMap) ~= "table" then return end
	local preset = tableMap[tostring(value)]
	if type(preset) ~= "table" then return end
	for dep, depValue in pairs(preset) do
		if dep ~= presetName then
			M.cvars[dep] = depValue
			M.cvarCascadeCalls[dep] = (M.cvarCascadeCalls[dep] or 0) + 1
		end
	end
end
function SetCVar(name, value)
	M.cvarSetCalls[name] = (M.cvarSetCalls[name] or 0) + 1
	if M.cvarRefuse[name] then return false end
	M.cvars[name] = value
	if name == "graphicsQuality" then
		applyCvarPreset(M.graphicsQualityPresets, name, value)
	elseif name == "raidGraphicsQuality" then
		applyCvarPreset(M.raidGraphicsQualityPresets, name, value)
	end
	return true
end

-- Native gamepad API mock (C_GamePad, Interface 16001). Tests configure
-- M.gamepad.buttonNames / state / enabled / activeDeviceID and emit the
-- GAME_PAD_* events via M.SendEvent. Existing tests boot with state = nil
-- (no mapped device state), so gamepad support is a clean no-op for them.
M.gamepad = {
	enabled = true,
	buttonNames = {
		"Up", "Right", "Down", "Left",
		"Face1", "Face2", "Face3", "Face4", "Face5", "Face6",
		"LStickIn", "RStickIn", "LShoulder", "RShoulder", "LTrigger", "RTrigger",
		"LStickUp", "LStickRight", "LStickDown", "LStickLeft",
		"RStickUp", "RStickRight", "RStickDown", "RStickLeft",
		"Paddle1", "Paddle2", "Paddle3", "Paddle4",
		"Forward", "Back", "System", "Social",
	},
	axisNames = { "LeftX", "LeftY", "RightX", "RightY", "LeftTrigger", "RightTrigger" },
	stickNames = { "Left", "Right" },
	state = nil,
	deviceIDs = { 5 },
	activeDeviceID = 5,
	combinedDeviceID = 5,
	vibrations = {},
	stopVibrations = 0,
	buttonBindingLookups = 0,
	buttonBindings = nil,
	noButtonBindingToIndex = false,
	buttonBindingError = false,
}
function M.NewGamepadState(opts)
	opts = opts or {}
	local sticks = opts.sticks or { { x = 0, y = 0, len = 0 }, { x = 0, y = 0, len = 0 } }
	local buttonCount = opts.buttonCount or #M.gamepad.buttonNames
	local buttons = opts.buttons
	if buttons == nil then
		buttons = {}
		for i = 1, buttonCount do buttons[i] = false end
	end
	return {
		name = opts.name or "Mock Gamepad",
		labelStyle = opts.labelStyle or "Xbox",
		buttonCount = buttonCount,
		axisCount = opts.axisCount or 6,
		stickCount = opts.stickCount or #sticks,
		buttons = buttons,
		axes = opts.axes or { 0, 0, 0, 0, 0, 0 },
		sticks = sticks,
	}
end
function M.GamepadSetButton(state, configIndex, down)
	if not state or not state.buttons then return end
	state.buttons[(tonumber(configIndex) or 0) + 1] = down and true or false
end
function M.GamepadSetStick(state, x, y, stickIndex)
	if not state then return end
	state.sticks = state.sticks or {}
	local idx = stickIndex or 1
	local s = state.sticks[idx]
	if not s then s = {}; state.sticks[idx] = s end
	s.x, s.y = tonumber(x) or 0, tonumber(y) or 0
	s.len = math.sqrt(s.x * s.x + s.y * s.y)
end
C_GamePad = {
	IsEnabled = function() return M.gamepad.enabled == true end,
	GetDeviceMappedState = function(deviceID)
		local st = M.gamepad.state
		if type(st) == "function" then return st(deviceID) end
		if st == nil then return nil end
		if M.gamepad.stateByDevice then
			return M.gamepad.stateByDevice[deviceID or M.gamepad.activeDeviceID]
		end
		return st
	end,
	GetAllDeviceIDs = function() return M.gamepad.deviceIDs end,
	GetActiveDeviceID = function() return M.gamepad.activeDeviceID end,
	GetCombinedDeviceID = function() return M.gamepad.combinedDeviceID end,
	ButtonIndexToConfigName = function(index)
		if M.gamepad.noButtonIndexToConfigName then return nil end
		return M.gamepad.buttonNames[(tonumber(index) or 0) + 1]
	end,
	ButtonBindingToIndex = function(bindingName)
		M.gamepad.buttonBindingLookups = (M.gamepad.buttonBindingLookups or 0) + 1
		if M.gamepad.noButtonBindingToIndex then return nil end
		if M.gamepad.buttonBindingError then error("mock ButtonBindingToIndex error") end
		local map = M.gamepad.buttonBindings
		if type(map) == "table" then
			if map[bindingName] ~= nil then return map[bindingName] end
			local lower = tostring(bindingName):lower()
			for k, v in pairs(map) do
				if tostring(k):lower() == lower then return v end
			end
			return nil
		end
		local want = tostring(bindingName):lower()
		for i = 1, #M.gamepad.buttonNames do
			if tostring(M.gamepad.buttonNames[i]):lower() == want then return i - 1 end
		end
		return nil
	end,
	AxisIndexToConfigName = function(index)
		return M.gamepad.axisNames[(tonumber(index) or 0) + 1]
	end,
	StickIndexToConfigName = function(index)
		return M.gamepad.stickNames[(tonumber(index) or 0) + 1]
	end,
	SetVibration = function(vibrationType, intensity)
		M.gamepad.vibrations[#M.gamepad.vibrations + 1] = {
			type = vibrationType, intensity = intensity,
		}
	end,
	StopVibration = function()
		M.gamepad.stopVibrations = M.gamepad.stopVibrations + 1
	end,
}

SlashCmdList = {}
DEFAULT_CHAT_FRAME = { AddMessage = function(_, message) addMessage(message) end }

function SendEvent(event, ...)
	for i = 1, #allFrames do
		local f = allFrames[i]
		if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
	end
end
M.SendEvent = SendEvent

local function effectivelyVisible(f)
	local p = f
	while p do
		if not p.visible then return false end
		p = p.parent
	end
	return true
end

function UpdateFrames(dt)
	for i = 1, #allFrames do
		local f = allFrames[i]
		if effectivelyVisible(f) and f.scripts.OnUpdate then
			f.scripts.OnUpdate(f, dt)
		end
	end
end

function M.Advance(dt)
	nowSec = nowSec + dt
	profileMs = profileMs + dt * 1000
end

function M.Step(dt)
	M.Advance(dt)
	UpdateFrames(dt)
end

-- Minimal mouse hit testing (UIParent coordinates, bottom-left origin): the
-- topmost visible mouse-enabled frame at the point wins (higher frame level,
-- then later creation order), matching how WoW routes click/down/up events.
-- Non-mouse-enabled frames (plain containers/labels/textures) do not block.
local function containsPoint(rect, sx, sy)
	if not rect then return false end
	return sx >= rect.left and sx <= rect.right and sy >= rect.bottom and sy <= rect.top
end
function M.MouseTargetAt(sx, sy)
	local best, bestLevel, bestOrder
	for i = 1, #allFrames do
		local f = allFrames[i]
		if f.mouseEnabled and effectivelyVisible(f) then
			local r = M.GetScreenRect(f)
			if containsPoint(r, sx, sy) then
				local lvl = f.level or 0
				local order = f.order or i
				if not best or lvl > bestLevel or (lvl == bestLevel and order > bestOrder) then
					best, bestLevel, bestOrder = f, lvl, order
				end
			end
		end
	end
	return best
end
function M.MouseDown(sx, sy, button)
	local target = M.MouseTargetAt(sx, sy)
	M.mouseDownTarget = target
	if target then target:MouseDown(button or "LeftButton") end
	return target
end
function M.MouseUp(sx, sy, button)
	local target = M.mouseDownTarget or M.MouseTargetAt(sx, sy)
	M.mouseDownTarget = nil
	if target then target:MouseUp(button or "LeftButton") end
	return target
end
function M.MouseLeave(frame)
	if frame then frame:MouseLeave() end
end
function M.ClickAt(sx, sy, button)
	button = button or "LeftButton"
	local target = M.MouseTargetAt(sx, sy)
	if not target then return nil end
	target:MouseDown(button)
	local released = M.MouseTargetAt(sx, sy)
	target:MouseUp(button)
	if released == target and target.scripts.OnClick then
		target:Click(button)
	end
	return target
end

function M.LoadAddon(dir, tocName)
	local tocPath = dir .. "/" .. tocName
	local f = assert(io.open(tocPath, "rb"), "missing toc " .. tocPath)
	local files = {}
	for line in f:lines() do
		line = line:gsub("\r", ""):gsub("^%s+", ""):gsub("%s+$", "")
		if line ~= "" and line:sub(1, 1) ~= "#" and line:match("%.lua$") then
			files[#files + 1] = line:gsub("\\", "/")
		end
	end
	f:close()
	for _, rel in ipairs(files) do
		local chunk = assert(loadfile(dir .. "/" .. rel))
		chunk()
	end
end

function LoadAddOn(name)
	local dir = M.addonPaths[name]
	if not dir then return false, "not installed" end
	local ok, err = pcall(M.LoadAddon, dir, name .. ".toc")
	if not ok then return false, err end
	return true
end

function M.Command(text)
	local name = text:match("^/(%S+)")
	assert(name, "not a slash command: " .. tostring(text))
	local lower = name:lower()
	local handler, arg = SlashCmdList[name:upper()], text:sub(#name + 2)
	if not handler then
		-- Resolve aliases the way WoW does, from the SLASH_<KEY><N> globals.
		for key, candidate in pairs(SlashCmdList) do
			local i = 1
			while true do
				local alias = _G["SLASH_" .. key .. i]
				if not alias then break end
				if alias:lower() == "/" .. lower then
					handler = candidate
					break
				end
				i = i + 1
			end
			if handler then break end
		end
	end
	assert(handler, "no slash command /" .. name)
	handler(arg)
end

function M.Frames() return allFrames end
function M.Textures()
	local out = {}
	for i = 1, #allFrames do
		for j = 1, #allFrames[i].textures do out[#out + 1] = allFrames[i].textures[j] end
	end
	return out
end
function M.ResetCounters()
	M.textureCalls, M.texcoordCalls, M.pointCalls, M.textCalls, M.blendCalls = 0, 0, 0, 0, 0
	M.rotationCalls = 0
end

return M
