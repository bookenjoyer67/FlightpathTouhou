/* Flightpath Touhou web replay player - Lua engine host (wasmoon / Lua 5.4).
 *
 * Runs the REAL addon Lua modules (src/*.lua) and the real data pack
 * (FlightpathTouhou_Data/data.lua) inside a WebAssembly Lua 5.4 VM (wasmoon)
 * using tools/replay_web/wow_mock.lua as the WoW API surface.  A small Lua
 * bridge (web_bridge.lua) starts replay playback with the addon's own
 * Replay.DecodeExport + Play.StartReplay and harvests the visible
 * frame/texture tree each rendered tick.
 *
 * Why wasmoon (Lua 5.4) instead of fengari (Lua 5.3): fengari's Lua integers
 * are 32-bit, so the addon's 32-bit RNG / ECL arithmetic diverges from Lua
 * 5.1/LuaJIT doubles (e.g. randomU32() overflowed to negative numbers and
 * replay playback desynced at tick 1310).  wasmoon's Lua 5.4 has 64-bit
 * integers, matches the Lua 5.1/LuaJIT reference trace bit-for-bit, and is
 * an order of magnitude faster.
 *
 * Used from the browser (window.ReplayEngine, global wasmoon) and from
 * Node.js dev tests (require('./engine.js') + require('wasmoon')).
 */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) {
    module.exports = factory();
  } else {
    root.ReplayEngine = factory();
  }
})(typeof self !== 'undefined' ? self : this, function () {
  'use strict';

  // Tiny Lua 5.1 -> 5.4 compatibility shim: the addon is pure Lua 5.1 syntax
  // and uses a handful of library functions removed in 5.4.
  var SHIM = [
    'unpack = unpack or table.unpack',
    'loadstring = loadstring or load',
    'table.getn = table.getn or function(t) return #t end',
    'math.mod = math.mod or math.fmod',
    'if not math.atan2 then math.atan2 = function(y, x) if x == nil then return math.atan(y) end return math.atan(y, x) end end',
    'if not math.frexp then',
    '  math.frexp = function(x)',
    '    if x == 0 or x ~= x then return x, 0 end',
    '    if x == math.huge or x == -math.huge then return x, 0 end',
    '    local neg = x < 0',
    '    if neg then x = -x end',
    '    local e = math.floor(math.log(x, 2)) + 1',
    '    local m = x / (2 ^ e)',
    '    if m >= 1 then m = m / 2; e = e + 1 elseif m < 0.5 then m = m * 2; e = e - 1 end',
    '    if neg then m = -m end',
    '    return m, e',
    '  end',
    'end',
  ].join('\n');

  var TOC_ORDER = [
    'src/core.lua', 'src/savewarn.lua', 'src/bench.lua', 'src/stage.lua', 'src/anm.lua', 'src/stage_bg.lua',
    'src/ecl.lua', 'src/stage_sim.lua', 'src/stage_combat.lua', 'src/settings.lua',
    'src/save.lua', 'src/checkpoint.lua', 'src/scores.lua', 'src/leaderboard.lua',
    'src/replay.lua', 'src/musicroom.lua', 'src/ending.lua', 'src/gamepad.lua', 'src/subtitles.lua', 'src/stage_layout.lua',
    'src/stage_dialogue.lua', 'src/stage_ui.lua', 'src/stage_saves.lua', 'src/ending_player.lua',
    'src/stage_play.lua', 'src/flight.lua', 'src/main.lua',
  ];

  function ReplayEngine(wasmoon, options) {
    this.W = wasmoon;
    this.options = options || {};
    this.lua = null;
    this.ready = false;
    this.loadMs = 0;
    this._info = null;
    this._draws = [];
  }

  ReplayEngine.prototype._exec = function (code, label) {
    try {
      return this.lua.doStringSync(code);
    } catch (err) {
      var msg = err && err.message ? err.message : String(err);
      throw new Error((label ? label + ': ' : '') + msg);
    }
  };

  ReplayEngine.prototype._load = function (src, name) {
    this.lua.global.set('__FPT_SRC', src);
    this._exec('assert(load(__FPT_SRC, ' + JSON.stringify(name) + '))()', 'load ' + name);
  };

  /* sources: object mapping logical path -> string.  Required keys:
   *   "wow_mock.lua", "data.lua", "web_bridge.lua" and every TOC src file. */
  ReplayEngine.prototype.init = async function (sources) {
    var t0 = (typeof performance !== 'undefined' && performance.now) ? performance.now() : Date.now();
    var factory = new this.W.LuaFactory();
    var lua = await factory.createEngine();
    this.lua = lua;
    lua.global.set('print', function () {});
    this._exec(SHIM, 'shim');
    this._load(sources['wow_mock.lua'], 'wow_mock.lua');
    this._exec('__FPT_MOCK = assert(load(__FPT_SRC, "wow_mock.lua"))()', 'mock');
    var toc = (this.options.toc || TOC_ORDER).slice();
    for (var i = 0; i < toc.length; i++) {
      var key = toc[i];
      if (sources[key] === undefined) throw new Error('missing Lua source ' + key);
      this._load(sources[key], key);
    }
    if (sources['data.lua'] === undefined) throw new Error('missing data pack data.lua');
    this._load(sources['data.lua'], 'FlightpathTouhou_Data/data.lua');
    if (sources['web_bridge.lua'] === undefined) throw new Error('missing web_bridge.lua');
    this._load(sources['web_bridge.lua'], 'web_bridge.lua');
    lua.global.set('__FPT_SRC', '');
    this._installPush();
    this.call('boot');
    var t1 = (typeof performance !== 'undefined' && performance.now) ? performance.now() : Date.now();
    this.loadMs = t1 - t0;
    this.ready = true;
    return this;
  };

  /* Registers __fpt_web_push: the Lua harvest calls this once per visible
   * draw with plain numbers/strings (reading primitives through the wasm
   * boundary is much faster than formatting a JSON/TSV string in Lua). */
  ReplayEngine.prototype._installPush = function () {
    var self = this;
    this._info = null;
    this._draws = [];
    function num(v) { return typeof v === 'number' ? v : Number(v); }
    this.lua.global.set('__fpt_web_push', function () {
      var a = arguments;
      var kind = num(a[0]);
      if (kind === 0) {
        self._info = { left: num(a[1]), top: num(a[2]), width: num(a[3]), height: num(a[4]) };
      } else if (kind === 1) {
        // T path left top w h ul vt ur vb r g b a rot add
        self._draws.push({
          kind: 'T', path: String(a[1]),
          x: num(a[2]), y: num(a[3]), w: num(a[4]), h: num(a[5]),
          ul: num(a[6]), vt: num(a[7]), ur: num(a[8]), vb: num(a[9]),
          r: num(a[10]), g: num(a[11]), b: num(a[12]), a: num(a[13]),
          rot: num(a[14]), add: num(a[15]) === 1,
        });
      } else if (kind === 3) {
        // solid colour: rgb 0xRRGGBB, left top w h alpha rot add
        self._draws.push({
          kind: 'C', rgb: num(a[1]),
          x: num(a[2]), y: num(a[3]), w: num(a[4]), h: num(a[5]),
          a: num(a[6]), rot: num(a[7]), add: num(a[8]) === 1,
        });
      } else if (kind === 2) {
        // text left top w h r g b a template justify text
        self._draws.push({
          kind: 'S', x: num(a[1]), y: num(a[2]), w: num(a[3]), h: num(a[4]),
          r: num(a[5]), g: num(a[6]), b: num(a[7]), a: num(a[8]),
          template: String(a[9]), justify: String(a[10]), text: String(a[11]),
        });
      }
      return 0;
    });
  };

  ReplayEngine.prototype.call = function (name, args) {
    if (!this.lua) throw new Error('engine not initialised');
    if (args && args.length) {
      for (var i = 0; i < args.length; i++) {
        this.lua.global.set('__FPT_ARG' + (i + 1), args[i]);
      }
      var argList = [];
      for (var j = 0; j < args.length; j++) argList.push('__FPT_ARG' + (j + 1));
      var out = this._exec('return __FPT.' + name + '(' + argList.join(',') + ')', '__FPT.' + name);
      return out === undefined ? '' : String(out);
    }
    var r = this._exec('return __FPT.' + name + '()', '__FPT.' + name);
    return r === undefined ? '' : String(r);
  };

  ReplayEngine.prototype.info = function () { return JSON.parse(this.call('info')); };
  ReplayEngine.prototype.loadReplay = function (line) { return JSON.parse(this.call('loadReplay', [line])); };
  ReplayEngine.prototype.step = function () { return JSON.parse(this.call('step')); };
  ReplayEngine.prototype.getState = function () { return JSON.parse(this.call('getState')); };
  ReplayEngine.prototype.setSkipRender = function (on) { this.call('setSkipRender', [on ? true : false]); };
  ReplayEngine.prototype.renderNow = function () { this.call('renderNow'); };
  ReplayEngine.prototype.setSeekRender = function (every) { this.call('setSeekRender', [every || 0]); };
  ReplayEngine.prototype.forceRender = function () { this.call('renderNow'); };
  ReplayEngine.prototype.stopReplay = function () { this.call('stopReplay'); };

  /* Runs the Lua harvest, which calls __fpt_web_push for every visible draw.
   * Returns {info:{left,top,width,height}, draws:[...]}. */
  ReplayEngine.prototype.harvest = function () {
    this._info = null;
    this._draws = [];
    this._exec('__FPT.harvest()', 'harvest');
    return { info: this._info, draws: this._draws };
  };

  ReplayEngine.TOC_ORDER = TOC_ORDER;
  ReplayEngine.SHIM = SHIM;
  return ReplayEngine;
});
