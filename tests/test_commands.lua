-- Slash-command parsing, aliases, custom options, button behavior and error paths.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local env = H.boot({ apiCostMs = 0.001 })
local M, T, UI, Bench = env.M, env.T, env.UI, env.Bench

local function last() return H.lastMessage(env) end
local function expectLast(needle, label)
	H.contains(last(), needle, label or ("message contains " .. needle))
end

-- The short alias is registered too.
H.check(type(SlashCmdList.FPTBENCH) == "function", "/fptbench handler registered")
env.command("/fptb help")
H.check(H.findMessage(env, "/fptbench custom <count 0-640>"), "alias /fptb handled")

-- Parser and validation errors never start a run.
env.command("/fptbench custom")
expectLast("usage: /fptbench custom", "missing args")
env.command("/fptbench custom abc")
expectLast("count must be a number from 0 to 640", "non-numeric count")
env.command("/fptbench custom 641")
expectLast("count must be between 0 and 640", "count over cap rejected")
env.command("/fptbench custom -5")
expectLast("count must be between 0 and 640", "negative count rejected")
env.command("/fptbench custom 10 2 rainbow")
expectLast("blend must be add, alpha, blend or mod", "unknown blend rejected")
H.check(not Bench.IsRunning(), "validation errors did not start a benchmark")
H.eq(Bench.GetState(), "idle", "still idle after validation errors")

-- Zero is a valid custom count (loaded baseline, no sprites).
env.command("/fptbench custom 0 0.5")
H.check(Bench.IsRunning(), "zero-count custom starts")
local p = Bench.GetProgress()
H.eq(p.count, 0, "zero-count custom count")
H.eq(p.blend, "ADD", "zero-count custom defaults to ADD")
M.ResetCounters()
env.frames(2)
H.eq(M.pointCalls, 12, "zero-count custom only animates the six background quads")
env.command("/fptbench stop")
H.check(not Bench.IsRunning(), "zero-count custom stopped")

-- Default custom options: 4 seconds, ADD.
env.command("/fptbench custom 10")
H.check(Bench.IsRunning(), "custom numeric count starts")
p = Bench.GetProgress()
H.eq(p.label, "custom", "custom scenario label")
H.eq(p.count, 10, "custom count")
H.eq(p.blend, "ADD", "custom default blend")
H.eq(p.total, 1, "custom runs one scenario")
-- Starting another suite while running is refused.
env.command("/fptbench quick")
expectLast("a benchmark is already running", "second suite refused")
env.command("/fptbench stop")
H.check(not Bench.IsRunning(), "first custom stopped")
H.eq(Bench.GetReport().interrupted, true, "stopped custom marked interrupted")
H.eq(Bench.GetReport().scenarios[1], nil, "stopped before any result")

-- Blend-only second token uses defaults for count and seconds. "alpha" and
-- "blend" both request the client's BLEND mode.
env.command("/fptbench custom 12 alpha")
p = Bench.GetProgress()
H.check(p.running, "blend-only custom starts")
H.eq(p.count, 12, "blend-only custom count")
H.eq(p.blend, "BLEND", "alpha aliases BLEND")
env.command("/fptbench stop")
env.command("/fptbench custom 12 blend")
p = Bench.GetProgress()
H.check(p.running, "explicit blend token starts")
H.eq(p.blend, "BLEND", "blend accepted directly")
env.command("/fptbench stop")

-- Explicit seconds + blend, including 640 boundary and MOD.
env.command("/fptbench custom 640 0.5 mod")
p = Bench.GetProgress()
H.check(p.running, "cap custom starts")
H.eq(p.count, 640, "640 accepted")
H.eq(p.blend, "MOD", "MOD accepted")
M.ResetCounters()
env.frames(3)
H.check(M.pointCalls >= 3 * (6 + 640), "all 640 sprites and background are moving")
env.command("/fptbench stop")

-- Slash aliases for the suites.
env.command("/fptbench quick")
H.eq(Bench.GetProgress().total, 5, "quick command selects quick suite")
env.command("/fptbench stop")
env.command("/fptbench full")
H.eq(Bench.GetProgress().total, 8, "full command selects full suite")
H.eq(Bench.GetProgress().label, "bare-0", "full suite starts with hidden-view baseline")
H.check(not UI._GetView():IsShown(), "full suite hides view during bare-0")
env.command("/fptbench run")
H.check(Bench.IsRunning(), "run while already running is refused and does not replace suite")
H.eq(Bench.GetProgress().label, "bare-0", "suite unchanged after refused run")
env.command("/fptbench stop")
H.check(UI._GetView():IsShown(), "Stop restores view after bare-0")

-- Close command and empty command toggle visibility.
env.command("/fptbench close")
H.check(not UI.IsShown(), "close command hides")
env.command("/fptbench")
H.check(UI.IsShown(), "empty command shows")
env.command("/fptbench hide")
H.check(not UI.IsShown(), "hide command hides")

-- Clicking Run when visible starts the full suite; clicking a disabled button
-- directly through Click() must not start anything (the UI guards callbacks).
env.command("/fptbench")
env.click("run")
H.check(Bench.IsRunning(), "Run button starts suite")
H.eq(Bench.GetProgress().total, 8, "Run button runs full suite")
H.check(not env.btn("run").enabled, "Run disabled during run")
env.btn("run"):Click()
H.eq(Bench.GetProgress().label, "bare-0", "disabled Run click ignored")
env.click("stop")
H.check(not Bench.IsRunning(), "Stop button ends run")
H.check(UI._GetView():IsShown(), "Stop button restores view")
H.eq(Bench.GetReport().reason, "stopped by user", "Stop button reason")

-- Report button with no usable report still prints a friendly line after DB reset.
rawget(_G, "FlightpathTouhouDB").bench.last = nil
-- Bench.GetReport() still holds the stopped report, which is valid fallback data.
env.click("report")
H.check(H.findMessage(env, "result from ") ~= nil, "Report button prints current/last report")

env.command("/fptbench nonsense")
expectLast("Unknown command 'nonsense'", "unknown command")
env.command("/fptbench status")
H.check(H.findMessage(env, "textures: 650 total, 640 pooled sprites, 6 background quads"), "status after runs")

H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "FlightpathTouhouDB")
H.finish("commands")
