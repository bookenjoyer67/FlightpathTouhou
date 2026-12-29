-- Flightpath Touhou web replay player: Lua-side bridge.
--
-- Loaded inside the browser/Node Lua VM (fengari) AFTER tests/mock_wow.lua,
-- the addon's src/*.lua files and the local data pack's data.lua.  It boots
-- the real addon headlessly against the mock WoW client, starts a replay with
-- the addon's own Replay.DecodeExport + Play.StartReplay, and exposes helpers
-- the JavaScript player calls:
--   __FPT.boot()                 boot addon events (ADDON_LOADED/PLAYER_LOGIN)
--   __FPT.loadReplay(line)       decode + start replay; returns JSON metadata
--   __FPT.step()                 advance one 60 Hz tick; returns JSON state
--   __FPT.harvest()              collect visible frame/texture tree draws
--   __FPT.setFastForward(bool)   suppress per-tick full renders while seeking
--   __FPT.getState()             current tick/phase/score JSON
-- This file is original addon code (no game data).

local M = __FPT_MOCK
local T = FlightpathTouhou
local Play, Replay = T.Play, T.Replay

local B = {}
_G.__FPT = B

local baseStep = (1 / 60)
local realRender = nil
local skipRender = false
local noopRender = function() end
local lastState = { tick = 0, phase = "hidden", playing = false, score = 0, lives = 0, bombs = 0, power = 0 }
B.runTick = 0

local function jsonString(s)
	s = tostring(s or "")
	s = s:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n"):gsub("\r", "\\r"):gsub("\t", "\\t")
	s = s:gsub("[%z\1-\31]", function(c) return string.format("\\u%04x", string.byte(c)) end)
	return '"' .. s .. '"'
end

local function jsonEncode(v)
	local t = type(v)
	if t == "nil" then return "null" end
	if t == "boolean" then return v and "true" or "false" end
	if t == "number" then
		if v ~= v or v == math.huge or v == -math.huge then return "null" end
		if v == math.floor(v) and math.abs(v) < 1e15 then
			return string.format("%d", math.floor(v))
		end
		return string.format("%.6f", v)
	end
	if t == "string" then return jsonString(v) end
	if t == "table" then
		local n = #v
		local isArray = n > 0
		if isArray then
			local count = 0
			for _ in pairs(v) do count = count + 1 end
			if count ~= n then isArray = false end
		end
		local parts = {}
		if isArray then
			for i = 1, n do parts[i] = jsonEncode(v[i]) end
			return "[" .. table.concat(parts, ",") .. "]"
		end
		for k, val in pairs(v) do
			parts[#parts + 1] = jsonString(k) .. ":" .. jsonEncode(val)
		end
		return "{" .. table.concat(parts, ",") .. "}"
	end
	return "null"
end
B.jsonEncode = jsonEncode

------------------------------------------------------------------------ boot
function B.boot()
	M.echo = false
	M.addonPaths = M.addonPaths or {}
	M.SendEvent("ADDON_LOADED", "FlightpathTouhou")
	M.SendEvent("PLAYER_LOGIN")
	M.SendEvent("PLAYER_ENTERING_WORLD", false, false)
	-- Windowed play window at the mock's 1600x900 UIParent; the web player
	-- renders the whole 656x576 content frame.
	if T.Settings and T.Settings.SetPlayFullscreen then pcall(T.Settings.SetPlayFullscreen, false) end
	realRender = Play.Render
	B.installFastMock()
	return "{}"
end

-- The offline test mock (tests/mock_wow.lua) is written for clarity and test
-- instrumentation; in the browser Lua VM (fengari) its bookkeeping (fresh
-- table allocation per SetPoint, simulated CPU work counters, method-call
-- layering) dominates the per-frame render cost.  Replace the hot region
-- mutators with lean equivalents that keep the same data shape the harvest
-- and addon rely on (points/path/color/tc/vc/rotation/blend/visible).
function B.installFastMock()
	local frame = Play._GetFrame() or (UIParent and UIParent.kind and UIParent)
	if not frame then return end
	local mtFrame = getmetatable(frame)
	local sampleTex = frame:CreateTexture(nil, "ARTWORK")
	sampleTex:Hide()
	local mtTex = getmetatable(sampleTex)
	local sampleFs = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	local mtFs = getmetatable(sampleFs)
	local seen = {}
	local function patch(mt)
		if not mt or seen[mt] then return end
		seen[mt] = true
		mt.SetPoint = function(self, point, rel, relPoint, x, y)
			local pts = self.points
			x = x or 0
			y = y or 0
			if pts and #pts == 1 then
				local p = pts[1]
				if p.point == point then
					p.rel = rel
					p.relPoint = relPoint
					p.x = x
					p.y = y
					self.px, self.py = x, y
					return
				end
			end
			if not pts then pts = {}; self.points = pts end
			local rec = { point = point, rel = rel, relPoint = relPoint, x = x, y = y }
			local replaced = false
			for i = 1, #pts do
				if pts[i].point == point then pts[i] = rec; replaced = true; break end
			end
			if not replaced then pts[#pts + 1] = rec end
			self.px, self.py = x, y
		end
		mt.SetSize = function(self, w, h) self.w, self.h = w, h end
		mt.SetWidth = function(self, w) self.w = w end
		mt.SetHeight = function(self, h) self.h = h end
		mt.SetTexCoord = function(self, ...)
			local n = select("#", ...)
			if n == 4 then
				local l, r, t, b = ...
				self.tc = { l, t, l, b, r, t, r, b }
			else
				self.tc = { ... }
			end
		end
		mt.SetVertexColor = function(self, r, g, b, a) self.vc = { r, g, b, a or 1 } end
		mt.SetRotation = function(self, angle) self.rotation = angle end
		mt.SetBlendMode = function(self, mode)
			if mode ~= "ADD" and mode ~= "BLEND" and mode ~= "MOD" then
				error("unsupported blend mode: " .. tostring(mode))
			end
			self.blend = mode
		end
		mt.Show = function(self) self.visible = true end
		mt.Hide = function(self) self.visible = false end
		mt.SetAlpha = function(self, a) self.alpha = a end
		mt.SetTexture = function(self, path, wrapH, wrapV, filter)
			self.path = path
			self.wrapH, self.wrapV, self.filter = wrapH, wrapV, filter
			self.color = nil
		end
		mt.SetColorTexture = function(self, r, g, b, a)
			self.color = { r, g, b, a or 1 }
			self.path = nil
		end
		mt.SetText = function(self, text) self.text = tostring(text or "") end
		mt.SetTextColor = function(self, r, g, b, a) self.textColor = { r, g, b, a or 1 } end
	end
	patch(mtTex)
	patch(mtFs)
	patch(mtFrame)
end

function B.info()
	local info = {
		version = T.VERSION,
		stages = Play.ListStages(),
		packLoaded = T.Stage1 and T.Stage1.HasPack and T.Stage1.HasPack() or false,
	}
	return jsonEncode(info)
end

------------------------------------------------------------------------ replay loading
function B.loadReplay(line)
	line = tostring(line or "")
	line = line:gsub("^%s+", ""):gsub("%s+$", "")
	if line == "" then return jsonEncode({ ok = false, error = "empty replay line" }) end
	if Replay.MAX_EXPORT_LENGTH and #line > Replay.MAX_EXPORT_LENGTH then
		return jsonEncode({ ok = false, error = "export data too long" })
	end
	local rec, err = Replay.DecodeExport(line, function(id) return Play.HasStage(id) end)
	if not rec then return jsonEncode({ ok = false, error = tostring(err or "invalid replay") }) end
	if rec.stage >= 7 or (rec.campaign and rec.seeds and #rec.seeds > 1) then
		Play.SetExtraUnlocked(true)
	end
	if not Play.Open() then
		return jsonEncode({ ok = false, error = "play window did not open (data pack missing?)" })
	end
	if not Play.StartReplay(rec) then
		return jsonEncode({ ok = false, error = "could not start replay playback" })
	end
	skipRender = false
	B.runTick = 0
	if realRender then Play.Render = realRender end
	lastState = B.getStateTable()
	local meta = {
		ok = true, stage = rec.stage, difficulty = rec.difficulty, character = rec.character,
		shot = rec.shot, seed = rec.seed, ticks = rec.ticks, score = rec.score,
		reason = rec.reason, name = rec.name or "", practice = rec.practice == true,
		continues = rec.continues or 0, campaign = rec.campaign == true,
		campaignStages = rec.seeds and #rec.seeds or 1, restore = rec.restore ~= nil,
		savedAt = rec.savedAt or 0, inputRuns = rec.runs and #rec.runs or 0,
		advances = rec.advances and #rec.advances or 0,
		stageName = (T.STAGE_DISPLAY_NAMES and T.STAGE_DISPLAY_NAMES[rec.stage]) or nil,
	}
	return jsonEncode(meta)
end

function B.getStateTable()
	local sim = Play._GetSim()
	local phase = Play._GetPhase()
	local playing = Play.IsReplay()
	local tick = 0
	if sim then
		tick = tonumber(sim.tick) or 0
	end
	-- Campaign runs use a global run tick that keeps counting across stage
	-- transitions; B.step tracks it (matches saveState.campaignTick).
	local runTick = B.runTick
	local st = {
		tick = tick,
		runTick = runTick or tick,
		phase = tostring(phase or ""),
		playing = playing,
		ended = not playing,
		score = 0, lives = 0, bombs = 0, power = 0, graze = 0,
		spellcard = false, dialogue = false, stage = 0,
	}
	if sim then
		st.score = tonumber(sim.score) or 0
		st.graze = tonumber(sim.graze) or 0
		st.power = tonumber(sim.power) or 0
		st.lives = tonumber(sim.player and sim.player.lives) or 0
		st.bombs = tonumber(sim.player and sim.player.bombs) or 0
		st.spellcard = sim.spellcardActive and true or false
		st.dialogue = sim.msgActive and true or false
		st.stage = tonumber(sim.stageId) or 0
		if sim.player then
			st.px = tonumber(sim.player.x) or 0
			st.py = tonumber(sim.player.y) or 0
			st.state = tonumber(sim.player.state) or 0
		end
		if sim.bossPresent then st.boss = true end
		st.rngSeed = sim.rngSeed
		st.rngGen = sim.rngGeneration
		st.patterns = sim.bulletPatternCount
		st.tl = sim.timelineTime
		st.enemies = sim.enemies and #sim.enemies or 0
		st.bossPresent = sim.bossPresent and true or false
		st.timelineIndex = sim.timelineIndex
	end
	local res = Play._GetReplayResult and Play._GetReplayResult() or nil
	if res and not playing then
		st.result = tostring(res.reason or "")
		if res.score then st.finalScore = tonumber(res.score) or 0 end
		if res.ticks then st.finalTick = tonumber(res.ticks) or 0 end
	end
	return st
end

function B.getState()
	return jsonEncode(B.getStateTable())
end

function B.debugEnemies()
	local sim = Play._GetSim()
	if not sim then return "" end
	local out = {}
	for i = 1, #sim.enemies do
		local e = sim.enemies[i]
		local f = e.flags or {}
		out[#out + 1] = table.concat({
			i, e.slot or -1, e.subId or -1, e.position and e.position.x or 0, e.position and e.position.y or 0,
			e.life or 0, f.isSlotOccupied and 1 or 0, f.isInteractable and 1 or 0, e._dead and 1 or 0,
			e.score or 0, e.spawnTick or -1,
		}, ",")
	end
	local combat = Play._GetCombat()
	local shots = {}
	if combat then
		for i = 1, #combat.playerBullets do
			local b = combat.playerBullets[i]
			if b and b.active then
				shots[#shots + 1] = table.concat({ i, b.x, b.y, b.damage or 0, b.sizeX or 0, b.sizeY or 0, b.spriteScript or 0 }, ",")
			end
		end
	end
	return table.concat(out, ";") .. "|" .. table.concat(shots, ";")
end

function B.debugBullets()
	local combat = Play._GetCombat()
	local sim = Play._GetSim()
	if not combat or not sim then return "" end
	local out = {}
	local pool = combat.enemyBullets
	for i = 1, #pool do
		local b = pool[i]
		if b and b.active then
			out[#out + 1] = table.concat({ i, b.x, b.y, b.angle, b.speed, b.state, b.sprite, b.spriteOffset, b.timer }, ",")
		end
	end
	return tostring(sim.tick) .. "|" .. tostring(sim.rngGeneration) .. "|" .. table.concat(out, ";")
end

------------------------------------------------------------------------ stepping
function B.step()
	local before = B.getStateTable()
	if not before.playing then
		lastState = before
		return jsonEncode(before)
	end
	M.Step(baseStep)
	local after = B.getStateTable()
	if after.playing then
		local beforeTick = before.tick or 0
		local afterTick = after.tick or 0
		if afterTick > beforeTick then
			B.runTick = (B.runTick or 0) + (afterTick - beforeTick)
		end
		after.runTick = B.runTick
		lastState = after
		return jsonEncode(after)
	end
	-- Final tick: OnUpdate stepped the sim (tick may have advanced before
	-- finishReplay cleared sim), but sim is now gone.  Keep the run tick
	-- counting the steps that happened while the phase was still playing.
	lastState = after
	return jsonEncode(after)
end

-- Decouple simulation from rendering: skipRender makes Play.OnUpdate's
-- per-tick Play.Render a no-op; renderNow() calls the real render once
-- (advanceVisuals inside catches up every skipped visual tick in order).
function B.setSkipRender(on)
	skipRender = on and true or false
	if not realRender then realRender = Play.Render end
	if skipRender then Play.Render = noopRender else Play.Render = realRender end
	return "{}"
end

function B.renderNow()
	if not realRender then realRender = Play.Render end
	realRender()
	return "{}"
end

function B.setFastForward(on, every)
	return B.setSkipRender(on)
end

-- Seeking helper: call the real render only every `every` ticks while
-- fast-forwarding (advanceVisuals inside Render catches up all skipped visual
-- ticks in order, bounded by its 2000-tick guard).
local strideCounter = 0
local strideEvery = 0
local strideRender = function()
	strideCounter = strideCounter + 1
	if strideCounter >= strideEvery then
		strideCounter = 0
		realRender()
	end
end
function B.setSeekRender(every)
	every = tonumber(every) or 0
	if not realRender then realRender = Play.Render end
	strideCounter = 0
	strideEvery = every
	if every > 0 then
		Play.Render = strideRender
	else
		Play.Render = realRender
	end
	return "{}"
end

function B.forceRender()
	return B.renderNow()
end

function B.stopReplay()
	pcall(Play.StopReplay)
	return "{}"
end

------------------------------------------------------------------------ draw harvest
local LAYER_RANK = { BACKGROUND = 1, BORDER = 2, ARTWORK = 3, OVERLAY = 4, HIGHLIGHT = 5 }
local floor = math.floor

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

local uiRect = nil
local function rectOf(obj, cache)
	if obj == nil then return nil end
	if obj == UIParent then
		if not uiRect then
			local w, h = UIParent:GetWidth(), UIParent:GetHeight()
			uiRect = { left = 0, bottom = 0, right = w, top = h, scale = 1 }
		end
		return uiRect
	end
	local cached = cache[obj]
	if cached ~= nil then return cached or nil end
	cache[obj] = false -- cycle guard
	local parent = obj.parent
	if obj == Play._GetFrame() then
		parent = UIParent
	end
	local pr = rectOf(parent or UIParent, cache)
	if not pr then cache[obj] = nil; return nil end
	local eff = pr.scale * (obj.scale or 1)
	if obj.allPoints and type(obj.allPoints) == "table" then
		local ar = rectOf(obj.allPoints, cache)
		if ar then
			-- A texture stretched over a frame: use the frame rect as-is.
			cache[obj] = ar
			return ar
		end
	end
	local w, h
	if obj.isFontString then
		w = obj.w
		h = obj.h
		if not w or w == 0 then w = obj.GetStringWidth and obj:GetStringWidth() or 0 end
		if not h or h == 0 then h = obj.GetStringHeight and obj:GetStringHeight() or 0 end
	else
		w, h = obj.w, obj.h
	end
	w = (w or 0) * eff
	h = (h or 0) * eff
	local pts = obj.points
	local L, R, T, Bt, CX, CY
	if pts and #pts > 0 then
		for i = 1, #pts do
			local p = pts[i]
			local rel = p.rel or parent or UIParent
			local rr = rectOf(rel, cache)
			if rr then
				local ax, ay = relPointXY(rr, p.relPoint or p.point or "CENTER")
				ax = ax + (p.x or 0) * eff
				ay = ay + (p.y or 0) * eff
				local pt = p.point or "CENTER"
				if pt == "TOPLEFT" then L = ax; T = ay
				elseif pt == "TOPRIGHT" then R = ax; T = ay
				elseif pt == "BOTTOMLEFT" then L = ax; Bt = ay
				elseif pt == "BOTTOMRIGHT" then R = ax; Bt = ay
				elseif pt == "TOP" then CX = ax; T = ay
				elseif pt == "BOTTOM" then CX = ax; Bt = ay
				elseif pt == "LEFT" then L = ax; CY = ay
				elseif pt == "RIGHT" then R = ax; CY = ay
				else CX = ax; CY = ay end
			end
		end
	end
	if not L and not R and not CX then
		-- Fall back to the parent's top-left like a default anchor.
		L = pr.left
		T = pr.top
	end
	if L and R then
		w = R - L
	elseif L then R = L + w
	elseif R then L = R - w
	elseif CX then L = CX - w / 2; R = CX + w / 2
	else L = 0; R = w end
	if T and Bt then
		h = T - Bt
	elseif T then Bt = T - h
	elseif Bt then T = Bt + h
	elseif CY then T = CY + h / 2; Bt = CY - h / 2
	else T = 0; Bt = -h end
	local rect = { left = L, right = R, top = T, bottom = Bt, width = R - L, height = T - Bt, scale = eff }
	cache[obj] = rect
	return rect
end

local function regionVisible(reg)
	local p = reg
	while p do
		if p.visible == false then return false end
		if p == Play._GetFrame() then break end
		p = p.parent
	end
	return true
end

-- Fast single-point region rect resolver: returns left, topEdge, width, height.
-- Falls back to the generic rectOf for multi-anchor regions or anchors on
-- non-frame parents (e.g. a font string centred on a texture).  Used by the
-- per-frame harvest where avoiding table allocation and generic constraint
-- math for every pooled sprite matters in the JS Lua VM.
local function fastRegionRect(r, parentRect, cache)
	local pts = r.points
	if r.allPoints and type(r.allPoints) == "table" then
		local ar = rectOf(r.allPoints, cache)
		if ar then return ar.left, ar.top, ar.width, ar.height end
	end
	if pts and #pts == 1 then
		local p = pts[1]
		local rel = p.rel or r.parent or UIParent
		if rel == UIParent or rel.CreateTexture then
			local pr = (rel == r.parent and parentRect) or rectOf(rel, cache)
			if pr then
				local rr, rp = p.relPoint, p.point or "CENTER"
				local rx, ry
				if rr == "TOPLEFT" or rr == nil then rx, ry = pr.left, pr.top
				elseif rr == "CENTER" then rx, ry = (pr.left + pr.right) * 0.5, (pr.bottom + pr.top) * 0.5
				elseif rr == "TOP" then rx, ry = (pr.left + pr.right) * 0.5, pr.top
				elseif rr == "BOTTOM" then rx, ry = (pr.left + pr.right) * 0.5, pr.bottom
				elseif rr == "TOPRIGHT" then rx, ry = pr.right, pr.top
				elseif rr == "BOTTOMLEFT" then rx, ry = pr.left, pr.bottom
				elseif rr == "BOTTOMRIGHT" then rx, ry = pr.right, pr.bottom
				elseif rr == "LEFT" then rx, ry = pr.left, (pr.bottom + pr.top) * 0.5
				elseif rr == "RIGHT" then rx, ry = pr.right, (pr.bottom + pr.top) * 0.5
				else rx, ry = (pr.left + pr.right) * 0.5, (pr.bottom + pr.top) * 0.5 end
				local eff = pr.scale * (r.scale or 1)
				local ax = rx + (p.x or 0) * eff
				local ay = ry + (p.y or 0) * eff
				local w, h
				if r.isFontString then
					w, h = r.w, r.h
					if not w or w == 0 then w = r.GetStringWidth and r:GetStringWidth() or 0 end
					if not h or h == 0 then h = r.GetStringHeight and r:GetStringHeight() or 0 end
				else
					w, h = r.w, r.h
				end
				w = (w or 0) * eff
				h = (h or 0) * eff
				if rp == "TOPLEFT" then return ax, ay, w, h
				elseif rp == "CENTER" then return ax - w * 0.5, ay + h * 0.5, w, h
				elseif rp == "TOP" then return ax - w * 0.5, ay, w, h
				elseif rp == "BOTTOM" then return ax - w * 0.5, ay + h, w, h
				elseif rp == "TOPRIGHT" then return ax - w, ay, w, h
				elseif rp == "BOTTOMLEFT" then return ax, ay + h, w, h
				elseif rp == "BOTTOMRIGHT" then return ax - w, ay + h, w, h
				elseif rp == "LEFT" then return ax, ay + h * 0.5, w, h
				elseif rp == "RIGHT" then return ax - w, ay + h * 0.5, w, h
				else return ax - w * 0.5, ay + h * 0.5, w, h end
			end
		end
	end
	local rect = rectOf(r, cache)
	if not rect then return nil end
	return rect.left, rect.top, rect.width, rect.height
end

local function harvest()
	local root = Play._GetFrame()
	if not root then return "0" end
	local win = Play._GetContentFrame() or root
	local cache = {}
	local winRect = rectOf(win, cache)
	if not winRect then return "0" end
	local push = __fpt_web_push
	local frames = {}
	local stack = { root }
	local stackN = 1
	stack[1] = root
	while stackN > 0 do
		local f = stack[stackN]
		stack[stackN] = nil
		stackN = stackN - 1
		if f.visible ~= false then
			frames[#frames + 1] = f
			local ch = f.children
			if ch then
				for i = 1, #ch do stackN = stackN + 1; stack[stackN] = ch[i] end
			end
		end
	end
	table.sort(frames, function(a, b)
		local la, lb = a.level or 0, b.level or 0
		if la ~= lb then return la < lb end
		return (a.order or 0) < (b.order or 0)
	end)
	push(0, winRect.left, winRect.top, winRect.width, winRect.height)
	local WL, WR, WB, WT = winRect.left - 64, winRect.right + 64, winRect.bottom - 64, winRect.top + 64
	local buckets = { {}, {}, {}, {}, {} }
	for i = 1, #frames do
		local f = frames[i]
		local fRect = rectOf(f, cache)
		if f.visible ~= false and fRect then
			local fa = 1
			local p = f
			while p do
				fa = fa * (p.alpha or 1)
				if p == root then break end
				p = p.parent
			end
			local regions = f:GetRegions()
			local nr = #regions
			if nr == 1 then
				local r = regions[1]
				if r.visible ~= false and (r.isTexture or r.isFontString) then
					local left, top, w, h = fastRegionRect(r, fRect, cache)
					if left and w > 0.01 and h > 0.01
						and left + w > WL and left < WR and top - h > WB and top < WT then
						if r.isTexture then
							local path = r.path
							local col = r.color
							if (path and path ~= "") or col then
								local tc = r.tc
								local l, t, rr, bb = 0, 0, 1, 1
								if tc then l, t, rr, bb = tc[1] or 0, tc[2] or 0, tc[5] or 1, tc[8] or 1 end
								local vc = r.vc
								local cr, cg, cb, ca = 1, 1, 1, 1
								if vc then cr, cg, cb, ca = vc[1] or 1, vc[2] or 1, vc[3] or 1, vc[4] or 1 end
								local alpha = ca * (r.alpha or 1) * fa
								if alpha > 0.002 then
									if path and path ~= "" then
										push(1, path, left, top, w, h, l, t, rr, bb, cr, cg, cb, alpha, r.rotation or 0, (r.blend == "ADD") and 1 or 0)
									else
										local ir = floor((col[1] or 0) * 255 + 0.5)
										local ig = floor((col[2] or 0) * 255 + 0.5)
										local ib = floor((col[3] or 0) * 255 + 0.5)
										if ir < 0 then ir = 0 elseif ir > 255 then ir = 255 end
										if ig < 0 then ig = 0 elseif ig > 255 then ig = 255 end
										if ib < 0 then ib = 0 elseif ib > 255 then ib = 255 end
										local sr = floor(ir * cr + 0.5)
										local sg = floor(ig * cg + 0.5)
										local sb = floor(ib * cb + 0.5)
										if sr < 0 then sr = 0 elseif sr > 255 then sr = 255 end
										if sg < 0 then sg = 0 elseif sg > 255 then sg = 255 end
										if sb < 0 then sb = 0 elseif sb > 255 then sb = 255 end
										push(3, sr * 65536 + sg * 256 + sb, left, top, w, h, alpha, r.rotation or 0, (r.blend == "ADD") and 1 or 0)
									end
								end
							end
						else
							local text = r.text or ""
							if text ~= "" then
								local tc = r.textColor
								local tr, tg, tb, ta = 1, 1, 1, 1
								if tc then tr, tg, tb, ta = tc[1] or 1, tc[2] or 1, tc[3] or 1, tc[4] or 1 end
								push(2, left, top, w, h, tr, tg, tb, ta * (r.alpha or 1) * fa, r.template or "GameFontNormal", r.justifyH or "LEFT", text)
							end
						end
					end
				end
			elseif nr > 1 then
				local ordered = {}
				for j = 1, nr do
					local r = regions[j]
					local b = buckets[LAYER_RANK[r.layer or ""] or 3]
					b[#b + 1] = r
				end
				for rank = 1, 5 do
					local b = buckets[rank]
					for j = 1, #b do ordered[#ordered + 1] = b[j] end
					b = b
					for j = #b, 1, -1 do b[j] = nil end
				end
				for j = 1, #ordered do
					local r = ordered[j]
					if r.visible ~= false and (r.isTexture or r.isFontString) then
						local left, top, w, h = fastRegionRect(r, fRect, cache)
						if left and w > 0.01 and h > 0.01
							and left + w > WL and left < WR and top - h > WB and top < WT then
							if r.isTexture then
								local path = r.path
								local col = r.color
								if (path and path ~= "") or col then
									local tc = r.tc
									local l, t, rr, bb = 0, 0, 1, 1
									if tc then l, t, rr, bb = tc[1] or 0, tc[2] or 0, tc[5] or 1, tc[8] or 1 end
									local vc = r.vc
									local cr, cg, cb, ca = 1, 1, 1, 1
									if vc then cr, cg, cb, ca = vc[1] or 1, vc[2] or 1, vc[3] or 1, vc[4] or 1 end
									local alpha = ca * (r.alpha or 1) * fa
									if alpha > 0.002 then
										if path and path ~= "" then
											push(1, path, left, top, w, h, l, t, rr, bb, cr, cg, cb, alpha, r.rotation or 0, (r.blend == "ADD") and 1 or 0)
										else
											local ir = floor((col[1] or 0) * 255 + 0.5)
											local ig = floor((col[2] or 0) * 255 + 0.5)
											local ib = floor((col[3] or 0) * 255 + 0.5)
											if ir < 0 then ir = 0 elseif ir > 255 then ir = 255 end
											if ig < 0 then ig = 0 elseif ig > 255 then ig = 255 end
											if ib < 0 then ib = 0 elseif ib > 255 then ib = 255 end
											local sr = floor(ir * cr + 0.5)
											local sg = floor(ig * cg + 0.5)
											local sb = floor(ib * cb + 0.5)
											if sr < 0 then sr = 0 elseif sr > 255 then sr = 255 end
											if sg < 0 then sg = 0 elseif sg > 255 then sg = 255 end
											if sb < 0 then sb = 0 elseif sb > 255 then sb = 255 end
											push(3, sr * 65536 + sg * 256 + sb, left, top, w, h, alpha, r.rotation or 0, (r.blend == "ADD") and 1 or 0)
										end
									end
								end
							else
								local text = r.text or ""
								if text ~= "" then
									local tc = r.textColor
									local tr, tg, tb, ta = 1, 1, 1, 1
									if tc then tr, tg, tb, ta = tc[1] or 1, tc[2] or 1, tc[3] or 1, tc[4] or 1 end
									push(2, left, top, w, h, tr, tg, tb, ta * (r.alpha or 1) * fa, r.template or "GameFontNormal", r.justifyH or "LEFT", text)
								end
							end
						end
					end
				end
			end
		end
	end
	return "0"
end
B.harvest = harvest

function B.stepSafe()
	local ok, res = xpcall(B.step, debug.traceback)
	if ok then return "OK" .. tostring(res) end
	return "ERR" .. tostring(res)
end
