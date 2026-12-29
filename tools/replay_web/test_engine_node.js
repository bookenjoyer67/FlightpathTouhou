// Node.js engine parity test for the web replay player (dev tool).
// Usage: node tools/replay_web/test_engine_node.js
// Runs the real addon Lua inside the vendored wasmoon (Lua 5.4) engine against
// the local data pack and checks the Stage 1 fixture replay matches the
// LuaJIT reference result (8059 ticks, final score 2,109,340) and renders.
const fs = require('fs');
const path = require('path');

const HERE = __dirname;
const ROOT = path.resolve(HERE, '../..');
const PACK = process.env.FPT_PACK || path.join(ROOT, 'local/generated/FlightpathTouhou_Data');

function read(p) { return fs.readFileSync(p, 'utf8'); }

async function main() {
  const glue = path.join(HERE, 'node_modules/wasmoon/dist/glue.wasm');
  if (!fs.existsSync(glue)) { console.log('SKIP: wasmoon not installed (npm install in tools/replay_web)'); return; }
  if (!fs.existsSync(path.join(PACK, 'data.lua'))) { console.log('SKIP: data pack missing at ' + PACK); return; }
  globalThis.__WASMOON_WASM_BINARY = fs.readFileSync(glue);
  const wasmoon = require(path.join(HERE, 'vendor/wasmoon.js'));
  const ReplayEngine = require(path.join(HERE, 'engine.js'));
  const fixture = read(path.join(HERE, 'fixture.txt')).trim();
  // Real addon-encoded compact v3 fixture (Stage 1 ReimuA Normal, 600 ticks).
  const v3Fixture = 'FPTR1:f5521fd9:1790000010:AwgCO4DYBIhADA_goeIHtvig-gEf8AEf8AEf8AEfAAA';

  const sources = {
    'wow_mock.lua': read(path.join(HERE, 'wow_mock.lua')),
    'web_bridge.lua': read(path.join(HERE, 'web_bridge.lua')),
    'data.lua': read(path.join(PACK, 'data.lua')),
  };
  for (const rel of ReplayEngine.TOC_ORDER) sources[rel] = read(path.join(ROOT, rel));

  const engine = new ReplayEngine(wasmoon, {});
  const t0 = Date.now();
  await engine.init(sources);
  console.log('init', Date.now() - t0, 'ms', JSON.stringify(engine.info()));
  const info = engine.info();
  if (info.version !== '1.1.2' && !/^\d+\.\d+\.\d+$/.test(info.version)) throw new Error('bad version');
  if (info.stages.indexOf(7) < 0) throw new Error('data pack stages missing');

  // 1. Full deterministic replay playback (skip rendering) must match LuaJIT.
  let meta = engine.loadReplay(fixture);
  if (!meta.ok || meta.stage !== 1 || meta.ticks !== 8059) throw new Error('fixture meta mismatch');
  engine.setSkipRender(true);
  let st = engine.getState();
  let steps = 0;
  let rng1242 = null;
  while (st.playing && steps < 9000) {
    st = engine.step();
    steps++;
    if (st.runTick === 1242 && !rng1242) rng1242 = [st.rngSeed, st.rngGen];
  }
  console.log('sim-only replay steps', steps, 'rng@1242', rng1242, 'final', st.runTick, st.result, st.finalScore, st.finalTick);
  if (rng1242 && (rng1242[0] !== 47335 || rng1242[1] !== 1508)) throw new Error('RNG state diverged at tick 1242: ' + rng1242);
  if (st.finalScore !== 2109340) throw new Error('final score mismatch: ' + st.finalScore);
  if (steps < 8059) throw new Error('replay ended early at ' + steps);

  // 1b. Legacy v2 fixture still loads and compact v3 FPTR1 lines decode too.
  meta = engine.loadReplay(v3Fixture);
  if (!meta.ok || meta.stage !== 1 || meta.difficulty !== 1 || meta.shot !== 0 ||
      meta.ticks !== 600 || meta.score !== 8200) {
    throw new Error('v3 fixture meta mismatch: ' + JSON.stringify(meta));
  }
  engine.setSkipRender(true);
  st = engine.getState();
  for (let i = 0; i < 20 && st.playing; i++) st = engine.step();
  if (st.runTick !== 20) throw new Error('v3 fixture did not advance to tick 20: ' + st.runTick);
  console.log('v3 fixture loaded', meta.ticks, 'ticks, advanced to', st.runTick);

  // 2. Rendered frame at tick 1500 + harvest checks.
  meta = engine.loadReplay(fixture);
  engine.setSkipRender(true);
  let guard = 0;
  st = engine.getState();
  while (st.runTick < 1500 && st.playing && guard++ < 3000) st = engine.step();
  if (st.runTick !== 1500) throw new Error('seek failed at ' + st.runTick);
  if (st.score !== 177630) throw new Error('score at 1500 mismatch: ' + st.score);
  engine.renderNow();
  const h = engine.harvest();
  const kinds = { T: 0, C: 0, S: 0 };
  let hasPlayer = false, hasBg = false, hasBullets = false;
  for (const d of h.draws) {
    kinds[d.kind]++;
    if (d.kind === 'T') {
      if (/player\.tga$/.test(d.path)) hasPlayer = true;
      if (/stage1_bg_objects\.tga$/.test(d.path)) hasBg = true;
      if (/bullets\.tga$/.test(d.path)) hasBullets = true;
    }
  }
  console.log('harvest tick 1500:', JSON.stringify(h.info), JSON.stringify(kinds), 'player', hasPlayer, 'bg', hasBg, 'bullets', hasBullets);
  if (!h.info || h.info.width !== 984 || h.info.height !== 864) throw new Error('unexpected window rect');
  if (!hasPlayer || !hasBg || !hasBullets) throw new Error('missing expected sprites in harvest');
  if (kinds.T + kinds.C < 300) throw new Error('too few draws: ' + JSON.stringify(kinds));
  const texts = h.draws.filter(d => d.kind === 'S').map(d => d.text);
  if (!texts.some(t => /SCORE/.test(t)) || !texts.some(t => /177,630/.test(t))) throw new Error('HUD score text missing: ' + JSON.stringify(texts.slice(0, 20)));

  // 3. Seek timing sanity (reload + fast-forward to 2500 with periodic renders).
  const t1 = Date.now();
  meta = engine.loadReplay(fixture);
  engine.setSeekRender(500);
  st = engine.getState();
  guard = 0;
  while (st.runTick < 2500 && st.playing && guard++ < 4000) st = engine.step();
  engine.setSkipRender(true);
  engine.renderNow();
  const h2 = engine.harvest();
  console.log('seek to 2500 ms', Date.now() - t1, 'draws', h2.draws.length, 'tick', st.runTick);
  if (st.runTick !== 2500 || st.score !== 433880) throw new Error('score at 2500 mismatch: ' + st.score);

  console.log('ALL OK: replay_web engine node');
}

main().catch(err => { console.error('FAIL:', err); process.exit(1); });
