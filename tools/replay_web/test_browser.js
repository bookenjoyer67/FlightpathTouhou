// Headless Chromium end-to-end check of the web replay player (dev tool).
// Usage: node tools/replay_web/test_browser.js [--headful]
// Requires: npm install (playwright-core) in tools/replay_web and a local webdata.js
// (python3 tools/replay_web/build_bundle.py).  Screenshots are written to
// tools/replay_web/shots/ (gitignored).
const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright-core');

const HERE = __dirname;
const SHOTS = path.join(HERE, 'shots');
const CHROME = process.env.CHROME_PATH || '/usr/bin/chromium';

function sleep(ms) { return new Promise(r => setTimeout(r, ms)); }

(async () => {
  fs.mkdirSync(SHOTS, { recursive: true });
  const browser = await chromium.launch({
    executablePath: CHROME,
    headless: true,
    args: ['--no-sandbox', '--disable-dev-shm-usage', '--autoplay-policy=no-user-gesture-required'],
  });
  const page = await browser.newPage({ viewport: { width: 1500, height: 1100 } });
  const errors = [];
  page.on('pageerror', e => errors.push('pageerror: ' + e.message));
  page.on('console', msg => {
    if (msg.type() === 'error') errors.push('console.error: ' + msg.text());
    else if (process.env.FPT_VERBOSE) console.log('[console]', msg.type(), msg.text());
  });
  const url = 'file://' + path.join(HERE, 'index.html');
  const V3_FIXTURE = 'FPTR1:f5521fd9:1790000010:AwgCO4DYBIhADA_goeIHtvig-gEf8AEf8AEf8AEfAAA';
  const t0 = Date.now();
  await page.goto(url);
  await page.waitForFunction(() => window.FPTPlayer && window.FPTPlayer.state.ready, null, { timeout: 60000 });
  console.log('engine ready in', Date.now() - t0, 'ms');
  await page.waitForFunction(() => window.FPTPlayer.state.meta && !window.FPTPlayer.state.busy, null, { timeout: 60000 });
  const info = await page.evaluate(() => {
    const P = window.FPTPlayer;
    return {
      meta: P.state.meta, runTick: P.state.runTick, maxTick: P.state.maxTick,
      status: document.getElementById('status').textContent,
      statsLine: document.getElementById('statsLine').textContent,
      metaLine: document.getElementById('metaLine').textContent,
      runLine: document.getElementById('runLine').textContent,
      tickReadout: document.getElementById('tickReadout').textContent,
      missing: Object.keys(P.getRenderer().missing),
    };
  });
  console.log('loaded:', JSON.stringify(info, null, 1));
  if (!info.meta || !info.meta.ok) throw new Error('fixture replay did not load');
  if (info.meta.stage !== 1 || info.meta.difficulty !== 1 || info.meta.shot !== 0) throw new Error('unexpected fixture metadata');
  if (info.missing.length) throw new Error('missing textures: ' + info.missing.join(', '));
  await page.screenshot({ path: path.join(SHOTS, 'stage1_tick0000.png') });

  // Canvas sanity at tick 0: non-blank + player sprite near expected start.
  async function canvasProbe() {
    return page.evaluate(() => {
      const cv = document.getElementById('view');
      const ctx = cv.getContext('2d');
      const img = ctx.getImageData(0, 0, cv.width, cv.height).data;
      let nonBg = 0, bgR = 13, bgG = 14, bgB = 19;
      const colors = new Set();
      for (let i = 0; i < img.length; i += 16) {
        const r = img[i], g = img[i + 1], b = img[i + 2];
        if (Math.abs(r - bgR) + Math.abs(g - bgG) + Math.abs(b - bgB) > 24) nonBg++;
        colors.add((r >> 3) << 10 | (g >> 3) << 5 | (b >> 3));
      }
      const st = window.FPTPlayer.getEngine().getState();
      const px = st.px, py = st.py;
      // playfield-relative logical coords -> canvas pixels (win 656x576 -> canvas 1312x1152)
      const cx = Math.round((40 + px) * 2), cy = Math.round((50 + py) * 2);
      let playerRegion = 0;
      const x0 = Math.max(0, cx - 30), x1 = Math.min(cv.width, cx + 30), y0 = Math.max(0, cy - 30), y1 = Math.min(cv.height, cy + 30);
      for (let y = y0; y < y1; y++) {
        for (let x = x0; x < x1; x++) {
          const i = (y * cv.width + x) * 4;
          const r = img[i], g = img[i + 1], b = img[i + 2];
          const bright = r + g + b;
          if (bright > 260 || (r > 140 && g > 40 && r > b + 30)) playerRegion++;
        }
      }
      return {
        width: cv.width, height: cv.height, nonBg, colors: colors.size,
        state: { tick: st.runTick, score: st.score, px, py, lives: st.lives, stage: st.stage, playing: st.playing },
        playerCanvas: [cx, cy], playerRegion,
      };
    });
  }
  let probe = await canvasProbe();
  console.log('probe tick0:', JSON.stringify(probe));
  if (probe.nonBg < 2000) throw new Error('canvas looks blank at tick 0');
  if (probe.colors < 25) throw new Error('canvas has too few colors');
  if (probe.playerRegion < 20) throw new Error('player sprite not found near expected start position ' + probe.playerCanvas);
  if (probe.state.tick !== 0 || probe.state.score !== 0) throw new Error('unexpected tick0 state');

  // Play for ~1.6 s and verify real-time progression.
  const before = await page.evaluate(() => window.FPTPlayer.state.runTick);
  await page.evaluate(() => window.FPTPlayer.togglePlay());
  await sleep(1600);
  const mid = await page.evaluate(() => ({ tick: window.FPTPlayer.state.runTick, playing: window.FPTPlayer.state.playing }));
  console.log('after 1.6s play:', mid, 'delta', mid.tick - before);
  if (!mid.playing) throw new Error('playback did not stay playing');
  if (mid.tick - before < 60 || mid.tick - before > 130) throw new Error('playback not roughly real-time (delta ' + (mid.tick - before) + ')');
  await page.evaluate(() => window.FPTPlayer.togglePlay());
  await sleep(150);
  const paused = await page.evaluate(() => ({ tick: window.FPTPlayer.state.runTick, playing: window.FPTPlayer.state.playing }));
  await sleep(300);
  const paused2 = await page.evaluate(() => window.FPTPlayer.state.runTick);
  if (paused.playing || paused2 !== paused.tick) throw new Error('pause did not stop playback');
  await page.screenshot({ path: path.join(SHOTS, 'stage1_playing.png') });

  // Deterministic seek to tick 1500 (bullets/enemies on screen).
  const tSeek = Date.now();
  await page.evaluate(() => window.FPTPlayer.seekTo(1500, false));
  await page.waitForFunction(() => !window.FPTPlayer.state.busy && window.FPTPlayer.state.runTick === 1500, null, { timeout: 60000 });
  console.log('seek to 1500 took ms', Date.now() - tSeek);
  probe = await canvasProbe();
  console.log('probe 1500:', JSON.stringify(probe));
  if (probe.state.score <= 0) throw new Error('score did not progress by tick 1500');
  await page.screenshot({ path: path.join(SHOTS, 'stage1_tick1500.png') });

  // Seek near the boss/spellcard section (tick 3000) and check draws include enemies/bullets.
  await page.evaluate(() => window.FPTPlayer.seekTo(3000, false));
  await page.waitForFunction(() => !window.FPTPlayer.state.busy && window.FPTPlayer.state.runTick === 3000, null, { timeout: 60000 });
  const drawsInfo = await page.evaluate(() => {
    const h = window.FPTPlayer.getEngine().harvest();
    const byPath = {};
    for (const d of h.draws) if (d.kind === 'T') byPath[d.path] = (byPath[d.path] || 0) + 1;
    return { total: h.draws.length, byPath, stats: window.FPTPlayer.state.lastRenderMs, paint: window.FPTPlayer.state.lastPaintMs };
  });
  console.log('draws at 3000:', JSON.stringify(drawsInfo));
  await page.screenshot({ path: path.join(SHOTS, 'stage1_tick3000.png') });

  // Frame stepping
  const beforeStep = await page.evaluate(() => window.FPTPlayer.state.runTick);
  await page.evaluate(() => window.FPTPlayer.stepFrames(1));
  const afterStep = await page.evaluate(() => window.FPTPlayer.state.runTick);
  if (afterStep !== beforeStep + 1) throw new Error('frame step forward failed: ' + beforeStep + ' -> ' + afterStep);
  await page.evaluate(() => window.FPTPlayer.stepFrames(-1));
  await page.waitForFunction(t => !window.FPTPlayer.state.busy && window.FPTPlayer.state.runTick === t, beforeStep, { timeout: 60000 });
  console.log('frame step ok', beforeStep, '->', afterStep, '-> back');

  // End of replay: seek near end and play out.
  const maxTick = await page.evaluate(() => window.FPTPlayer.state.maxTick);
  await page.evaluate(t => window.FPTPlayer.seekTo(t, false), maxTick - 4);
  await page.waitForFunction(() => !window.FPTPlayer.state.busy, null, { timeout: 60000 });
  await page.evaluate(() => window.FPTPlayer.togglePlay());
  await sleep(700);
  const endState = await page.evaluate(() => ({
    ended: window.FPTPlayer.state.ended, tick: window.FPTPlayer.state.runTick, maxTick: window.FPTPlayer.state.maxTick,
    status: document.getElementById('status').textContent, runLine: document.getElementById('runLine').textContent,
  }));
  console.log('end state:', JSON.stringify(endState));
  if (!endState.ended || endState.tick !== endState.maxTick) throw new Error('replay did not finish at max tick');
  await page.screenshot({ path: path.join(SHOTS, 'stage1_end.png') });

  // Speed select + loop smoke (short)
  await page.evaluate(() => { const s = document.getElementById('speed'); s.value = '4'; s.dispatchEvent(new Event('change')); });
  await page.evaluate(() => window.FPTPlayer.seekTo(100, true));
  await page.waitForFunction(() => !window.FPTPlayer.state.busy, null, { timeout: 60000 });
  await sleep(1000);
  const fast = await page.evaluate(() => ({ tick: window.FPTPlayer.state.runTick, speed: window.FPTPlayer.state.speed }));
  console.log('4x playback after 1s:', fast);
  if (fast.tick - 100 < 150) throw new Error('4x speed not advancing fast enough: ' + JSON.stringify(fast));
  await page.evaluate(() => window.FPTPlayer.togglePlay());

  // Compact v3 FPTR1 line (real addon encoder) loads/plays alongside the
  // legacy compact v2 built-in fixture.
  const v3Loaded = await page.evaluate(async (line) => {
    const ok = await window.FPTPlayer.startReplay(line);
    const m = window.FPTPlayer.state.meta;
    return { ok, meta: m, maxTick: window.FPTPlayer.state.maxTick };
  }, V3_FIXTURE);
  console.log('v3 fixture:', JSON.stringify({
    ok: v3Loaded.ok, stage: v3Loaded.meta && v3Loaded.meta.stage,
    ticks: v3Loaded.meta && v3Loaded.meta.ticks, score: v3Loaded.meta && v3Loaded.meta.score,
    maxTick: v3Loaded.maxTick,
  }));
  if (!v3Loaded.ok || !v3Loaded.meta || !v3Loaded.meta.ok) throw new Error('v3 fixture did not load');
  if (v3Loaded.meta.stage !== 1 || v3Loaded.meta.ticks !== 600 || v3Loaded.meta.score !== 8200) {
    throw new Error('v3 fixture metadata mismatch: ' + JSON.stringify(v3Loaded.meta));
  }
  await page.evaluate(() => window.FPTPlayer.stepFrames(1));
  const v3Tick = await page.evaluate(() => window.FPTPlayer.state.runTick);
  if (v3Tick !== 1) throw new Error('v3 fixture frame step failed: ' + v3Tick);

  // URL query parameters (?replay=<base64url|raw>&autoplay=1) + Copy link checks.
  const fixtureLine = await page.evaluate(() => window.FPTPlayer.fixture());
  const toBase64Url = s => Buffer.from(s, 'utf8').toString('base64')
    .replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  const encoded = toBase64Url(fixtureLine);
  const qErrors = [];
  function attachErr(p) {
    p.on('pageerror', e => qErrors.push('pageerror: ' + e.message));
    p.on('console', msg => { if (msg.type() === 'error') qErrors.push('console.error: ' + msg.text()); });
  }

  const urlPage = await browser.newPage({ viewport: { width: 1500, height: 1100 } });
  attachErr(urlPage);
  await urlPage.goto(url + '?replay=' + encoded + '&autoplay=1');
  await urlPage.waitForFunction(() => window.FPTPlayer && window.FPTPlayer.state.ready, null, { timeout: 60000 });
  await urlPage.waitForFunction(() => window.FPTPlayer.state.meta && !window.FPTPlayer.state.busy, null, { timeout: 60000 });
  await sleep(500);
  const qInfo = await urlPage.evaluate(() => ({
    meta: window.FPTPlayer.state.meta,
    playing: window.FPTPlayer.state.playing,
    tick: window.FPTPlayer.state.runTick,
    box: document.getElementById('replayLine').value,
    status: document.getElementById('status').textContent,
  }));
  console.log('?replay=<base64url>&autoplay=1:', JSON.stringify({
    ok: qInfo.meta && qInfo.meta.ok, stage: qInfo.meta && qInfo.meta.stage,
    playing: qInfo.playing, tick: qInfo.tick, boxLen: qInfo.box.length, status: qInfo.status,
  }));
  if (!qInfo.meta || !qInfo.meta.ok) throw new Error('?replay= base64url did not load');
  if (qInfo.box !== fixtureLine) throw new Error('?replay= did not prefill the Replay box');
  if (!qInfo.playing || qInfo.tick <= 0) throw new Error('autoplay=1 did not start playback');
  await urlPage.evaluate(() => window.FPTPlayer.togglePlay());

  const linkInfo = await urlPage.evaluate((fixture) => {
    const P = window.FPTPlayer;
    const link = P.buildReplayLink(fixture);
    // Force the clipboard-unavailable fallback deterministically.
    try {
      Object.defineProperty(navigator, 'clipboard', { get: () => undefined, configurable: true });
    } catch (e) {}
    const returned = P.copyReplayLink();
    return {
      link, returned,
      box: document.getElementById('replayLine').value,
      status: document.getElementById('status').textContent,
    };
  }, fixtureLine);
  console.log('copy link fallback:', JSON.stringify({
    linkLen: linkInfo.link.length, matches: linkInfo.returned === linkInfo.link,
    boxIsLink: linkInfo.box === linkInfo.link, status: linkInfo.status,
  }));
  if (!/^file:\/\/.*\/index\.html\?replay=[A-Za-z0-9_-]+$/.test(linkInfo.link)) {
    throw new Error('Copy link URL not built from file:// page path without query: ' + linkInfo.link.slice(0, 120));
  }
  if (linkInfo.returned !== linkInfo.link) throw new Error('copyReplayLink returned wrong URL');
  if (linkInfo.box !== linkInfo.link) throw new Error('clipboard fallback did not show link in Replay box');
  if (!/clipboard/i.test(linkInfo.status)) throw new Error('clipboard fallback status missing: ' + linkInfo.status);
  await urlPage.close();

  const rawPage = await browser.newPage({ viewport: { width: 1500, height: 1100 } });
  attachErr(rawPage);
  await rawPage.goto(url + '?replay=' + encodeURIComponent(fixtureLine));
  await rawPage.waitForFunction(() => window.FPTPlayer && window.FPTPlayer.state.ready, null, { timeout: 60000 });
  await rawPage.waitForFunction(() => window.FPTPlayer.state.meta && !window.FPTPlayer.state.busy, null, { timeout: 60000 });
  const rawQ = await rawPage.evaluate(() => ({
    meta: window.FPTPlayer.state.meta, playing: window.FPTPlayer.state.playing,
    box: document.getElementById('replayLine').value,
  }));
  console.log('?replay=<raw URL-encoded>:', JSON.stringify({
    ok: rawQ.meta && rawQ.meta.ok, stage: rawQ.meta && rawQ.meta.stage,
    playing: rawQ.playing, boxMatches: rawQ.box === fixtureLine,
  }));
  if (!rawQ.meta || !rawQ.meta.ok || rawQ.playing) throw new Error('raw URL-encoded ?replay= load/autoplay-off failed');
  if (rawQ.box !== fixtureLine) throw new Error('raw ?replay= did not prefill the Replay box');
  await rawPage.close();

  const badPage = await browser.newPage({ viewport: { width: 1500, height: 1100 } });
  attachErr(badPage);
  await badPage.goto(url + '?replay=not-a-valid-replay');
  await badPage.waitForFunction(() => window.FPTPlayer && window.FPTPlayer.state.ready, null, { timeout: 60000 });
  await badPage.waitForFunction(() => window.FPTPlayer.state.meta && !window.FPTPlayer.state.busy, null, { timeout: 60000 });
  const badQ = await badPage.evaluate(() => ({
    meta: window.FPTPlayer.state.meta,
    status: document.getElementById('status').textContent,
    statusClass: document.getElementById('status').className,
    box: document.getElementById('replayLine').value,
  }));
  console.log('invalid ?replay= fallback:', JSON.stringify({
    ok: badQ.meta && badQ.meta.ok, stage: badQ.meta && badQ.meta.stage,
    statusClass: badQ.statusClass, status: badQ.status, boxMatches: badQ.box === fixtureLine,
  }));
  if (!badQ.meta || !badQ.meta.ok || badQ.meta.stage !== 1) throw new Error('invalid ?replay= did not fall back to Stage 1 fixture');
  if (!/\berror\b/.test(badQ.statusClass) || !/invalid/i.test(badQ.status)) {
    throw new Error('invalid ?replay= fallback missing error status: ' + badQ.status);
  }
  if (badQ.box !== fixtureLine) throw new Error('invalid ?replay= fallback did not restore fixture in Replay box');
  await badPage.close();
  if (qErrors.length) errors.push(...qErrors);

  // Final error check on page/console + status
  const finalStatus = await page.evaluate(() => document.getElementById('status').textContent);
  console.log('final status:', finalStatus);
  if (errors.length) {
    console.error('BROWSER ERRORS:\n' + errors.join('\n'));
    process.exitCode = 1;
  } else if (/error|failed/i.test(finalStatus) && !/finished/i.test(finalStatus)) {
    console.error('bad final status:', finalStatus);
    process.exitCode = 1;
  } else {
    console.log('ALL OK: replay_web browser check');
  }
  await browser.close();
})().catch(err => {
  console.error('BROWSER TEST FAILED:', err);
  process.exit(1);
});
