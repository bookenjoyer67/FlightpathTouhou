-- Boot, layout, pooling, window toggles and baseline slash-command behavior.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local env = H.boot()
local M, T, UI, Bench = env.M, env.T, env.UI, env.Bench

H.eq(T.VERSION, "0.33.0", "addon version")
H.check(UI.IsShown(), "benchmark window auto-shows after login")
local frame, view = env.refreshFrame()
H.check(frame ~= nil, "benchmark frame created")
H.eq(frame.name, "FlightpathTouhouBenchFrame", "named frame")
H.near(view:GetWidth(), 640, 0.01, "view width")
H.near(view:GetHeight(), 480, 0.01, "view height")

local total, pool, bg = Bench.TextureCounts()
H.eq(pool, 640, "640 pooled sprite textures")
H.eq(bg, 6, "6 scrolling background quads")
H.eq(total, 1 + 6 + 3 + 640, "backdrop + background + HUD bars + sprite pool")

-- All pooled sprites start hidden, so an idle window does not draw 640 quads.
local spriteLayer = view.textures and nil
local shownCount = 0
for _, f in ipairs(M.Frames()) do
	if f ~= frame and f ~= view and f.parent == view then
		for _, tex in ipairs(f.textures) do
			if tex.path and tex.path:find("atlas.tga", 1, true) then
				if tex.visible then shownCount = shownCount + 1 end
				H.check(tex.blend == "ADD", "pooled sprite uses additive blend by default")
			end
		end
	end
end
H.eq(shownCount, 0, "pooled sprites hidden while idle")

-- Controls.
H.check(env.btn("run").enabled, "Run enabled when idle")
H.check(env.btn("quick").enabled, "Quick enabled when idle")
H.check(not env.btn("stop").enabled, "Stop disabled when idle")
H.check(env.btn("report").enabled, "Report enabled")
H.check(env.btn("close").enabled, "Close enabled")
H.eq(Bench.GetState(), "idle", "initial state")

-- Status and help text.
env.command("/fptbench status")
H.check(H.findMessage(env, "phase=idle running=false"), "status reports idle")
H.check(H.findMessage(env, "textures: 650 total, 640 pooled sprites, 6 background quads"), "status reports texture counts")
H.check(H.findMessage(env, "last saved: none"), "status reports no saved result")

env.command("/fptbench help")
H.check(H.findMessage(env, "/fptbench custom <count 0-640>"), "help lists custom command")
H.check(H.findMessage(env, "/reload or log out"), "help mentions SavedVariables flush")

env.command("/fptbench report")
H.check(H.findMessage(env, "No benchmark result yet"), "report without result is friendly")
env.command("/fptbench export")
H.check(H.findMessage(env, "No benchmark result yet"), "export without result is friendly")
env.command("/fptbench bogus")
H.check(H.findMessage(env, "Unknown command 'bogus'"), "unknown command message")

-- Without the local data pack, the Stage 1 command explains how to build it
-- and the benchmark remains the auto-shown fallback window.
env.command("/fpttouhou status")
H.check(H.findMessage(env, "data pack: missing"), "status reports missing data pack")
env.command("/fpttouhou open")
H.check(H.findMessage(env, "Stage 1 data pack is not loaded"), "open without data pack explains")
H.check(H.findMessage(env, "tools/extract_stage1.py"), "missing-pack hint names the importer")

-- Slash toggles, close button, and reopening through a command.
env.command("/fptbench")
H.check(not UI.IsShown(), "slash command hides the window")
env.command("/fptbench")
H.check(UI.IsShown(), "slash command shows the window")
env.click("close")
H.check(not UI.IsShown(), "Close button hides the window")

M.ResetCounters()
env.frames(12)
H.eq(M.textCalls, 0, "hidden window does not run OnUpdate or update HUD text")
H.eq(M.pointCalls, 0, "hidden window does not move background quads")

env.command("/fptbench")
H.check(UI.IsShown(), "slash command reopens the window")
M.ResetCounters()
env.frames(6)
H.check(M.pointCalls >= 6 * 6, "background quads animate while visible")
H.check(M.textCalls <= 3, "idle window barely updates text")

-- SavedVariables shape is plain and serializable.
local TDB = rawget(_G, "FlightpathTouhouDB")
H.check(type(TDB) == "table", "SavedVariables table exists")
H.assertSerializable(TDB, "FlightpathTouhouDB")

H.finish("boot")
