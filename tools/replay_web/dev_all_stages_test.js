const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright-core');
const HERE = __dirname;
const SHOTS = path.join(HERE, 'shots');
const lines = JSON.parse(fs.readFileSync('/tmp/opencode/extra_replays.json', 'utf8'));
(async () => {
  const browser = await chromium.launch({ executablePath: '/usr/bin/chromium', headless: true, args: ['--no-sandbox'] });
  const page = await browser.newPage({ viewport: { width: 1500, height: 1100 } });
  const errors = [];
  page.on('pageerror', e => errors.push('pageerror: ' + e.message));
  page.on('console', m => { if (m.type() === 'error') errors.push('console: ' + m.text()); });
  await page.goto('file://' + path.join(HERE, 'index.html'));
  await page.waitForFunction(() => window.FPTPlayer && window.FPTPlayer.state.ready, null, { timeout: 60000 });
  await page.waitForFunction(() => window.FPTPlayer.state.meta && !window.FPTPlayer.state.busy, null, { timeout: 60000 });
  let ok = true;
  for (const fx of lines) {
    const meta = await page.evaluate(line => window.FPTPlayer.startReplay(line), fx.line);
    await page.waitForFunction(() => window.FPTPlayer.state.meta && !window.FPTPlayer.state.busy && window.FPTPlayer.state.runTick === 0, null, { timeout: 30000 });
    const target = Math.max(0, fx.ticks - 80);
    await page.evaluate(t => window.FPTPlayer.seekTo(t, false), target);
    await page.waitForFunction(t => !window.FPTPlayer.state.busy && window.FPTPlayer.state.runTick === t, target, { timeout: 60000 });
    const res = await page.evaluate((expectedStage) => {
      const P = window.FPTPlayer;
      P.getEngine().renderNow();
      const h = P.getEngine().harvest();
      const st = P.getRenderer().render(h);
      const paths = {};
      for (const d of h.draws) if (d.kind === 'T') { const k = d.path.replace(/\\/g, '/').split('/').pop().toLowerCase(); paths[k] = (paths[k] || 0) + 1; }
      const cv = document.getElementById('view');
      const img = cv.getContext('2d').getImageData(0, 0, cv.width, cv.height).data;
      const colors = new Set();
      for (let i = 0; i < img.length; i += 32) colors.add((img[i] >> 3) << 10 | (img[i+1] >> 3) << 5 | (img[i+2] >> 3));
      const gs = P.getEngine().getState();
      return { stats: st, colors: colors.size, missing: Object.keys(P.getRenderer().missing), paths, state: { score: gs.score, stage: gs.stage, lives: gs.lives, runTick: gs.runTick }, meta: P.state.meta };
    }, fx.stage);
    const stageTex = Object.keys(res.paths).filter(k => k.indexOf('stage' + fx.stage + '_') === 0);
    const hasPlayer = Object.keys(res.paths).some(k => k === 'player.tga' || k === 'player_marisa.tga');
    const good = res.meta.ok && res.meta.stage === fx.stage && res.colors > 150 && res.missing.length === 0 && stageTex.length > 0 && res.stats.draws > 100 && hasPlayer;
    console.log('stage', fx.stage, fx.char === 0 ? 'Reimu' : 'Marisa', fx.shot, 'tick', res.state.runTick, 'draws', res.stats.draws, 'tex', res.stats.textures, 'colors', res.colors, 'stageTex', stageTex.join(','), 'player', hasPlayer, 'missing', res.missing.length, good ? 'OK' : 'FAIL');
    if (!good) { ok = false; console.log(JSON.stringify(res).slice(0, 800)); }
    await page.screenshot({ path: path.join(SHOTS, `stage${fx.stage}_mid.png`) });
  }
  if (errors.length) { console.error('errors:', errors.slice(0, 10)); ok = false; }
  console.log(ok ? 'ALL OK: all stages/shots fixtures' : 'STAGE FIXTURE CHECK FAILED');
  if (!ok) process.exitCode = 1;
  await browser.close();
})().catch(e => { console.error('FAILED', e); process.exit(1); });
