/* Flightpath Touhou web replay player - UI and playback loop.
 *
 * Uses the real addon Lua engine (engine.js on wasmoon) to run exported
 * FPTR1 replay lines at a fixed 60 Hz simulation rate decoupled from the
 * browser's requestAnimationFrame display loop, harvests the WoW frame tree
 * and paints it onto a <canvas> with renderer.js + the data pack's textures.
 */
(function () {
  'use strict';

  // Keep in sync with Replay.MAX_EXPORT_LENGTH / MAX_EXPORT_PAYLOAD in src/replay.lua.
  var MAX_REPLAY_LINE = 65535;
  var MAX_REPLAY_PAYLOAD = 49152;
  var FIXTURE_STAGE1 = 'FPTR1:7b12869e:1798518866:AghCN8r7PpzfgAEBym_NBABA9iD1aYqoCSCWzFkh1oCpQVayQYvE7AATgywD68eis4AsI2oJOoqYoC_KgwqkSKiZ8kAoBFKBqKaqsMKgRqgwaorSpiopVyIUGFlAJAFVQ2QHEyQ9lAgZYiQBUTzUKvlApAJVAlVQdUQVlQlQgkhFQk1QRpQaNUPRkglCbgDpA9VRNUQdUDWkAlBN1DPFSBlQSRQFNVEBUCPUAwVJwVI9lE7ZAJUApUUNkBNCcgAhSqj6qBQoHaqAGqIaKBMKkXwQCqYIhUAJUlJUAhVFUZArQsoAtUVZEKEmKCFKmlxAkkCoScqaqqIoqBEKpJqrkiovaoDaogYoTAJUQRVCFZAfRGoAOUCkA1CfJINQGZQhRUwBUQjUCGVStZAtSrIgpUxOEAlBVUaFQcYIKQPUJOVMTVtMloK1cWldV5bV2QMnjVw9JgBYk5YjBUANUqfUC0VAAVQUVCS1QDlSBZRB9UABUqAUCgGKoUqgPikJipAcUJJBKADKiBqgnigAaqCaqTAqAKqRGqAgqQPKkHqgGiqtaomCoIioCoqhKqCiqAISAKkL6oZUAAqEGqCeqAQSAKoC6pHaIAmQEiBQLRCkBCgSyoAqoQooEjIAKI1yREoRoSSoKaqCwqHWKCKKqmqoRopQBtQUxVVVVBLUDIVAkAKmgigFqpEioG4oCUqgGqBKKARCVDK1RAFQhhQAJUQWAJVC-VQJVQEJINQChUQNkwNISgD1UKVUMlQDJUiUUiEXgESAaopCoJIoYwqJ2qBmSAupbqiU6oVCIAGQaqIIyQwgGYjSoArJHiaBiPogQqScgVIHKEmqm5Ki2MgtIbmMbLDSgCohMoApRsqBaqFkygmh9kgDIgmYXCDKqdqpREgHJRecPCJSjsoBKA2kAiFARVEOVCJlQrVRQpRSdVCVVCMUAWVIDROijKoJ8glJLaVyKAsqiDohUp2QGUpKIMVNDVEC1AqFSg1SytQRlVQJkR9MsZIaQnVQUhQDNUMxgA8CkZAMSh1SwtQgJUBVVARUI8VK7ZAIUh1ULNUNZUHdUJWUNxVJUVBK5AWTEkgFEKKOKSVqqlIoQD1UC1QTKQFUCfmgJARSGRRElVQFUVZVEDVJgAh1QDlSEZREVVKNUA-UEsVADVEAlCE1QB2SB0D5UAOUFPVACVECVCIlSvWQFFJNUEUUATVQHVCGZAGQDlAFkBNIAgAlRQUQqDooHcqBWqIGKCTqgAKhFigX6oBSIv-AFCRyCkgqIpuAREIyA6iH0gPIFyEpgOIkA5oUR8qA4qgmqBNKgRKoDigRsgNID6QEqC2SgKqMKqXSqJIqJqqYeqSsqUvKgRIkJ4CEEDIOShYgLYgSoFSoCkqS7FCqhFSB6oNSIZukVILKqTqiUqgIioZKoCCpYqqK8iAHkFQA6qEaoHJIAqBCyDkg7ZBcAYqKRKDKoDwAyof8AAF3nAA';

  // Data-pack source files (must match FlightpathTouhou.toc order).
  var TOC_ORDER = [
    'src/core.lua', 'src/savewarn.lua', 'src/bench.lua', 'src/stage.lua', 'src/anm.lua', 'src/stage_bg.lua',
    'src/ecl.lua', 'src/stage_sim.lua', 'src/stage_combat.lua', 'src/settings.lua',
    'src/save.lua', 'src/checkpoint.lua', 'src/scores.lua', 'src/leaderboard.lua',
    'src/replay.lua', 'src/musicroom.lua', 'src/ending.lua', 'src/gamepad.lua', 'src/subtitles.lua', 'src/stage_layout.lua',
    'src/stage_dialogue.lua', 'src/stage_ui.lua', 'src/stage_saves.lua', 'src/ending_player.lua',
    'src/stage_play.lua', 'src/flight.lua', 'src/main.lua',
  ];
  var STAGE_NAMES = { 1: 'Mystic Flier', 2: 'Water Magus', 3: 'Scarlet Land', 4: 'Save the mind.', 5: 'An Elegant Servant for the Scarlet Moon', 6: 'Rain of Blood over Elysium', 7: 'Sister of Scarlet' };
  var DIFF_NAMES = ['Easy', 'Normal', 'Hard', 'Lunatic', 'Extra'];
  var SHOT_NAMES = ['ReimuA', 'ReimuB', 'MarisaA', 'MarisaB'];

  // ---- DOM handles
  var win, ctx, renderer, engine;
  var state = {
    ready: false, busy: false, line: '', meta: null,
    playing: false, speed: 1, loop: false,
    runTick: 0, maxTick: 0, acc: 0, lastTs: 0, dirty: true,
    ended: false, seekSeq: 0,
    fps: 0, fpsFrames: 0, fpsLast: 0, lastStepMs: 0, lastHarvestMs: 0,
  };

  function $(id) { return document.getElementById(id); }
  function setStatus(msg, isError) {
    var el = $('status');
    if (!el) return;
    el.textContent = msg || '';
    el.className = isError ? 'status error' : 'status';
  }
  function fmtTime(sec) {
    sec = Math.max(0, sec);
    var m = Math.floor(sec / 60), s = sec - m * 60;
    return (m < 10 ? '0' : '') + m + ':' + (s < 10 ? '0' : '') + s.toFixed(1);
  }
  function fmtInt(n) { return String(Math.floor(Number(n) || 0)).replace(/\B(?=(\d{3})+(?!\d))/g, ','); }

  // ---- replay URL query/link helpers
  function utf8ToBase64Url(str) {
    var bytes = new TextEncoder().encode(String(str || ''));
    var bin = '';
    for (var i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
    return btoa(bin).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  }

  function base64UrlToUtf8(str) {
    var s = String(str || '');
    if (!/^[A-Za-z0-9_-]+={0,2}$/.test(s)) throw new Error('not base64url');
    var unpadded = s.replace(/=+$/, '');
    if (unpadded.length % 4 === 1) throw new Error('bad base64url length');
    var b64 = unpadded.replace(/-/g, '+').replace(/_/g, '/');
    while (b64.length % 4) b64 += '=';
    var bin = atob(b64);
    var bytes = new Uint8Array(bin.length);
    for (var i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    return new TextDecoder('utf-8').decode(bytes);
  }

  function decodeReplayParam(raw) {
    var s = String(raw == null ? '' : raw).trim();
    if (!s) return null;
    if (s.indexOf('FPTR1:') === 0) return s;
    try {
      var line = base64UrlToUtf8(s).trim();
      return line.indexOf('FPTR1:') === 0 ? line : null;
    } catch (e) {
      return null;
    }
  }

  function buildReplayLink(line) {
    var base = location.href.split('#')[0].split('?')[0];
    return base + '?replay=' + utf8ToBase64Url(String(line || '').trim());
  }

  function copyReplayLink() {
    var line = state.line || $('replayLine').value.trim();
    if (!line) {
      setStatus('Load a replay first, then Copy link.', true);
      return null;
    }
    var url = buildReplayLink(line);
    function fallback(reason) {
      $('replayLine').value = url;
      setStatus('Clipboard unavailable (' + reason + ') - replay link shown in the Replay box; copy it manually.', true);
    }
    if (navigator.clipboard && navigator.clipboard.writeText) {
      try {
        var p = navigator.clipboard.writeText(url);
        if (p && typeof p.then === 'function') {
          p.then(function () {
            setStatus('Copied replay link to clipboard (' + url.length + ' chars).');
          }, function (err) {
            fallback(err && err.message ? err.message : 'write rejected');
          });
          return url;
        }
      } catch (e) {
        fallback(e && e.message ? e.message : 'unavailable');
        return url;
      }
    }
    fallback('not supported');
    return url;
  }

  // ---- asset provider
  function normalizeAssetKey(p) {
    var s = String(p || '').replace(/\\/g, '/').toLowerCase();
    if (s.indexOf('interface/addons/') === 0) s = s.slice('interface/addons/'.length);
    return s;
  }

  function makeBundleAssets(assetMap) {
    var images = {};
    var pending = [];
    Object.keys(assetMap).forEach(function (key) {
      var img = new Image();
      pending.push(new Promise(function (resolve) {
        img.onload = function () { resolve(); };
        img.onerror = function () { resolve(); };
      }));
      img.src = assetMap[key];
      images[key] = { img: img, width: 0, height: 0 };
    });
    var ready = Promise.all(pending).then(function () {
      Object.keys(images).forEach(function (k) {
        var e = images[k];
        e.width = e.img.naturalWidth || e.img.width;
        e.height = e.img.naturalHeight || e.img.height;
      });
    });
    return {
      ready: ready,
      get: function (path) {
        var e = images[normalizeAssetKey(path)];
        if (!e || !e.width || !e.height) return null;
        return e;
      },
    };
  }

  // Runtime TGA decode for http mode (data pack ships TGA textures).
  function decodeTGA(buffer) {
    var u8 = new Uint8Array(buffer);
    var idLen = u8[0], imgType = u8[2];
    var w = u8[12] | (u8[13] << 8), h = u8[14] | (u8[15] << 8);
    var bpp = u8[16], desc = u8[17];
    if (imgType !== 2 || (bpp !== 32 && bpp !== 24)) return null;
    var off = 18 + idLen;
    var stride = w * (bpp / 8);
    var topOrigin = (desc & 0x20) !== 0;
    var canvas = document.createElement('canvas');
    canvas.width = w; canvas.height = h;
    var c = canvas.getContext('2d');
    var img = c.createImageData(w, h);
    var out = img.data;
    for (var y = 0; y < h; y++) {
      var sy = topOrigin ? y : (h - 1 - y);
      var row = off + sy * stride;
      var dst = y * w * 4;
      for (var x = 0; x < w; x++) {
        var s = row + x * (bpp / 8);
        out[dst] = u8[s + 2];
        out[dst + 1] = u8[s + 1];
        out[dst + 2] = u8[s];
        out[dst + 3] = bpp === 32 ? u8[s + 3] : 255;
        dst += 4;
      }
    }
    c.putImageData(img, 0, 0);
    return { img: canvas, width: w, height: h };
  }

  function makeHttpAssets(packBase) {
    var cache = {};
    var addonBase = new URL('../../', location.href);
    var texBases = {
      'flightpathtouhou_data/tex/': new URL('tex/', packBase).href,
      'flightpathtouhou/tex/': new URL('tex/', addonBase).href,
    };
    return {
      ready: Promise.resolve(),
      get: function (path) {
        var key = normalizeAssetKey(path);
        var entry = cache[key];
        if (entry) return entry.ready ? entry : null;
        var prefix = null, bases = Object.keys(texBases);
        for (var i = 0; i < bases.length; i++) {
          if (key.indexOf(bases[i]) === 0) { prefix = bases[i]; break; }
        }
        if (!prefix) return null;
        var fname = key.slice(prefix.length).split('/').pop();
        var url = texBases[prefix] + fname;
        entry = { ready: false, img: null, width: 0, height: 0 };
        cache[key] = entry;
        var isTga = /\.tga$/.test(url);
        if (isTga) {
          fetch(url).then(function (r) { if (!r.ok) throw new Error('HTTP ' + r.status); return r.arrayBuffer(); })
            .then(function (buf) {
              var dec = null; try { dec = decodeTGA(buf); } catch (e) { console.warn('TGA decode', url, e && e.message ? e.message : e); }
              if (dec) { entry.img = dec.img; entry.width = dec.width; entry.height = dec.height; entry.ready = true; state.dirty = true; }
            }).catch(function (err) { entry.failed = true; console.warn('TGA load failed', url, err && err.message ? err.message : err); });
        } else {
          var im = new Image();
          im.onload = function () { entry.img = im; entry.width = im.naturalWidth; entry.height = im.naturalHeight; entry.ready = true; state.dirty = true; };
          im.src = url;
        }
        return null;
      },
    };
  }

  // ---- engine/source loading
  async function fetchText(url) {
    var r = await fetch(url);
    if (!r.ok) throw new Error('HTTP ' + r.status + ' for ' + url);
    return r.text();
  }

  async function loadSources() {
    var forceHttp = false;
    try { forceHttp = new URLSearchParams(location.search).get('mode') === 'http'; } catch (e) {}
    if (!forceHttp && window.FPT_WEB && window.FPT_WEB.sources && window.FPT_WEB.dataLua) {
      var src = {};
      Object.keys(window.FPT_WEB.sources).forEach(function (k) { src[k] = window.FPT_WEB.sources[k]; });
      src['data.lua'] = window.FPT_WEB.dataLua;
      return { sources: src, mode: 'bundle' };
    }
    if (location.protocol === 'http:' || location.protocol === 'https:') {
      var params = new URLSearchParams(location.search);
      var packArg = params.get('pack') || '../../../FlightpathTouhou_Data';
      var packBase = new URL(packArg.replace(/\/?$/, '/'), location.href);
      setStatus('Loading addon sources + data pack over HTTP...');
      var src2 = {};
      src2['wow_mock.lua'] = await fetchText('wow_mock.lua');
      src2['web_bridge.lua'] = await fetchText('web_bridge.lua');
      for (var i = 0; i < TOC_ORDER.length; i++) {
        src2[TOC_ORDER[i]] = await fetchText(new URL('../../' + TOC_ORDER[i], location.href).href);
      }
      src2['data.lua'] = await fetchText(new URL('data.lua', packBase).href);
      return { sources: src2, mode: 'http', packBase: packBase.href };
    }
    throw new Error(
      'webdata.js not found. Double-click mode needs the generated local bundle: run ' +
      '"python3 tools/replay_web/build_bundle.py" once (or run tools/replay_web/serve.py for the HTTP mode). ' +
      'See tools/replay_web/README.md.');
  }

  async function initEngine() {
    try {
      if (!window.wasmoon) throw new Error('wasmoon runtime failed to load (vendor/wasmoon.js + vendor/wasmoon-glue.js)');
      setStatus('Loading Lua runtime and addon modules...');
      var loaded = await loadSources();
      var assets;
      if (loaded.mode === 'bundle') {
        assets = makeBundleAssets(window.FPT_WEB.assets || {});
      } else {
        assets = makeHttpAssets(loaded.packBase);
      }
      renderer.setAssetProvider(assets);
      engine = new window.ReplayEngine(window.wasmoon, {});
      await engine.init(loaded.sources);
      await assets.ready;
      state.ready = true;
      setStatus('Engine ready in ' + Math.round(engine.loadMs) + ' ms (' + loaded.mode + ' mode).');
      $('loadBtn').disabled = false;
      $('copyLinkBtn').disabled = false;
      $('fixtureBtn').disabled = false;
      $('replayLine').placeholder = 'Paste an FPTR1:... replay line here, then click Load Replay.';
      var params = null;
      try { params = new URLSearchParams(location.search); } catch (e) {}
      var hasReplayParam = !!(params && params.has('replay'));
      var autoplay = !!(params && params.get('autoplay') === '1');
      if (hasReplayParam) {
        var urlLine = decodeReplayParam(params.get('replay'));
        if (urlLine) {
          $('replayLine').value = urlLine;
          var loadedUrlReplay = await startReplay(urlLine);
          if (loadedUrlReplay) {
            if (autoplay) togglePlay();
            return;
          }
        }
        if (FIXTURE_STAGE1) {
          $('replayLine').value = FIXTURE_STAGE1;
          await startReplay(FIXTURE_STAGE1);
        }
        setStatus('Replay URL parameter was missing or invalid; showing the built-in Stage 1 example instead.', true);
      } else if (FIXTURE_STAGE1) {
        $('replayLine').value = FIXTURE_STAGE1;
        await startReplay(FIXTURE_STAGE1);
      }
    } catch (err) {
      console.error(err);
      setStatus('Init failed: ' + (err && err.message ? err.message : err), true);
    }
  }

  // ---- replay playback
  function updateUI() {
    var m = state.meta;
    if (!m) return;
    $('btnPlay').textContent = state.ended ? 'Replay' : (state.playing ? 'Pause' : 'Play');
    $('seek').max = String(state.maxTick);
    $('seek').value = String(Math.min(state.runTick, state.maxTick));
    $('tickReadout').textContent = 'Tick ' + state.runTick + ' / ' + state.maxTick +
      '  -  ' + fmtTime(state.runTick / 60) + ' / ' + fmtTime(state.maxTick / 60) +
      '  -  ' + Number(state.speed).toFixed(2).replace(/0$/, '') + 'x';
    var tags = [];
    tags.push('Stage ' + m.stage + ' - ' + (STAGE_NAMES[m.stage] || ''));
    tags.push(DIFF_NAMES[m.difficulty] || ('Diff ' + m.difficulty));
    tags.push(SHOT_NAMES[m.character * 2 + m.shot] || ('Shot ' + m.shot));
    if (m.campaign) tags.push('Campaign');
    if (m.practice) tags.push('Practice');
    if (m.name) tags.push('"' + m.name + '"');
    $('metaLine').textContent = tags.join('  -  ');
    var sub = [];
    sub.push('Recorded score ' + fmtInt(m.score));
    sub.push(m.ticks + ' ticks (' + fmtTime(m.ticks / 60) + ')');
    sub.push('seed ' + m.seed);
    sub.push('reason: ' + m.reason);
    if (m.savedAt) {
      try { sub.push(new Date(m.savedAt * 1000).toISOString().replace('T', ' ').slice(0, 19) + ' UTC'); } catch (e) {}
    }
    $('metaSub').textContent = sub.join('  -  ');
    if (engine && state.ready) {
      var st = engine.getState();
      var run = [];
      run.push('Score ' + fmtInt(st.score));
      run.push('Lives ' + st.lives);
      run.push('Bombs ' + st.bombs);
      run.push('Power ' + st.power);
      if (st.stage) run.push('Stage ' + st.stage);
      if (state.ended || !st.playing) run.push('Replay finished');
      else if (st.dialogue) run.push('Dialogue');
      if (st.spellcard) run.push('Spell card');
      $('runLine').textContent = run.join('  -  ');
    }
  }

  function drawCurrentFrame() {
    if (!engine || !renderer) return;
    var t0 = performance.now();
    engine.renderNow();
    var h = engine.harvest();
    var t1 = performance.now();
    var stats = renderer.render(h);
    var t2 = performance.now();
    state.lastRenderMs = t1 - t0;
    state.lastPaintMs = t2 - t1;
    $('statsLine').textContent = 'draws ' + stats.draws + ' (tex ' + stats.textures + ', tint ' + stats.tints +
      ', solid ' + stats.solids + ', text ' + stats.texts + ')  -  render ' + (t1 - t0).toFixed(1) +
      ' ms, paint ' + (t2 - t1).toFixed(1) + ' ms  -  ' + state.fps.toFixed(0) + ' fps';
  }

  function finishAtEnd() {
    state.playing = false;
    state.ended = true;
    updateUI();
  }

  async function startReplay(line) {
    line = String(line || '').trim();
    if (!state.ready) { setStatus('Engine is still loading...', true); return false; }
    if (!line) { setStatus('Paste an FPTR1 replay line first.', true); return false; }
    if (line.length > MAX_REPLAY_LINE) {
      setStatus('Replay rejected: export data too long (max ' + MAX_REPLAY_LINE + ' chars).', true);
      return false;
    }
    var seq = ++state.seekSeq;
    state.busy = true;
    state.playing = false;
    state.ended = false;
    try {
      setStatus('Decoding replay...');
      var meta = engine.loadReplay(line);
      if (!meta.ok) {
        setStatus('Replay rejected: ' + (meta.error || 'invalid replay'), true);
        state.busy = false; state.meta = meta;
        updateUI();
        return false;
      }
      if (seq !== state.seekSeq) return;
      state.line = line;
      state.meta = meta;
      state.maxTick = Math.max(0, (meta.ticks || 1) - 1);
      state.runTick = 0;
      state.acc = 0;
      state.ended = false;
      state.ended = false;
      engine.setSkipRender(true);
      engine.renderNow();
      var h = engine.harvest();
      renderer.render(h);
      state.busy = false;
      setStatus('Loaded Stage ' + meta.stage + ' replay: ' + meta.ticks + ' ticks. Press Play.');
      if (seq !== state.seekSeq) return false;
      updateUI();
      return true;
    } catch (err) {
      console.error(err);
      state.busy = false;
      setStatus('Load failed: ' + (err && err.message ? err.message : err), true);
      return false;
    }
  }

  async function seekTo(target, keepPlaying) {
    if (!state.ready || !state.meta && !state.line) return;
    if (!state.line) return;
    target = Math.max(0, Math.min(state.maxTick, Math.floor(target)));
    var seq = ++state.seekSeq;
    var wasPlaying = keepPlaying !== undefined ? keepPlaying : state.playing;
    state.busy = true;
    state.playing = false;
    try {
      if (seq === state.seekSeq) $('status').textContent = 'Seeking to tick ' + target + '...';
      var meta = engine.loadReplay(state.line);
      if (!meta.ok) { setStatus('Replay rejected: ' + (meta.error || 'invalid replay'), true); state.busy = false; return; }
      engine.setSkipRender(true);
      var st = engine.getState();
      var guard = 0;
      if (target > 0) {
        // Periodic real renders let advanceVisuals catch up skipped visual
        // ticks in order (bounded by its 2000-tick guard).
        var stride = target > 1200 ? 1000 : (target > 200 ? 100 : 20);
        engine.setSeekRender(stride);
        while (st.runTick < target && st.playing && guard++ < target + 10000) {
          st = engine.step();
          if (seq !== state.seekSeq) return;
        }
      }
      engine.setSkipRender(true);
      state.runTick = st.playing ? st.runTick : Math.min(target, st.runTick);
      state.acc = 0;
      state.ended = !st.playing;
      engine.renderNow();
      var h = engine.harvest();
      renderer.render(h);
      state.busy = false;
      state.playing = !!wasPlaying && !state.ended;
      try {
        var hh = engine.harvest();
        var stt = renderer.render(hh);
        var s = engine.getState();
        $('statsLine').textContent = 'draws ' + stt.draws + ' (tex ' + stt.textures + ', tint ' + stt.tints +
          ', solid ' + stt.solids + ', text ' + stt.texts + ')  -  score ' + fmtInt(s.score);
      } catch (e) {}
      state.lastTs = 0;
      setStatus('Tick ' + state.runTick + ' / ' + state.maxTick + (state.playing ? ' - playing' : ' - paused'));
      updateUI();
    } catch (err) {
      console.error(err);
      state.busy = false;
      setStatus('Seek failed: ' + (err && err.message ? err.message : err), true);
    }
  }

  function togglePlay() {
    if (!state.meta || state.busy) return;
    if (state.ended) {
      seekTo(0, true);
      return;
    }
    state.playing = !state.playing;
    state.acc = 0;
    state.lastTs = 0;
    setStatus(state.playing ? 'Playing...' : 'Paused.');
    updateUI();
  }

  function stepFrames(delta) {
    if (!state.meta || state.busy) return;
    state.playing = false;
    state.ended = false;
    var target = Math.max(0, Math.min(state.maxTick, state.runTick + delta));
    if (delta === 1 && target === state.runTick + 1) {
      // one tick forward cheaply without reloading the replay
      var st = engine.step();
      if (!st.playing) { state.runTick = target; finishAtEnd(); return; }
      state.runTick = st.runTick;
      if (state.runTick > state.maxTick) state.runTick = state.maxTick;
      engine.renderNow();
      var h = engine.harvest();
      renderer.render(h);
      updateUI();
    } else {
      seekTo(target, false);
    }
  }

  function frame(ts) {
    requestAnimationFrame(frame);
    if (!state.ready) return;
    if (!state.lastTs) state.lastTs = ts;
    var dt = Math.min(0.1, Math.max(0, (ts - state.lastTs) / 1000));
    state.lastTs = ts;
    if (state.busy) return;
    if (state.playing && state.meta && !state.ended) {
      state.acc += dt * 60 * state.speed;
      var steps = Math.floor(state.acc);
      if (steps > 0) state.acc -= steps;
      var maxSteps = Math.max(2, Math.ceil(8 * state.speed));
      if (steps > maxSteps) steps = maxSteps;
      var advanced = 0;
      var endedNow = false;
      for (var i = 0; i < steps; i++) {
        if (state.runTick >= state.maxTick) { endedNow = true; break; }
        var st = engine.step();
        if (!st.playing) { endedNow = true; state.ended = true; break; }
        if (st.runTick !== state.runTick) advanced++;
        state.runTick = st.runTick;
        if (state.runTick >= state.maxTick) { endedNow = true; break; }
      }
      if (endedNow) {
        if (state.loop) {
          state.acc = 0;
          try {
            var meta2 = engine.loadReplay(state.line);
            if (meta2.ok) {
              engine.setSkipRender(true);
              state.meta = meta2;
              state.runTick = 0;
              state.ended = false;
              advanced++;
            } else { state.playing = false; state.ended = true; }
          } catch (e) {
            console.error(e);
            state.playing = false; state.ended = true;
          }
        } else {
          state.playing = false;
          state.ended = true;
          setStatus('Replay finished at tick ' + state.runTick + '.');
        }
      }
      if (advanced > 0 || endedNow) {
        try {
          drawCurrentFrame();
          if (state.meta) updateUI();
        } catch (e) {
          console.error(e);
          state.playing = false;
          setStatus('Render error: ' + (e && e.message ? e.message : e), true);
        }
      }
    } else if (state.dirty && state.meta) {
      state.dirty = false;
      try { drawCurrentFrame(); } catch (e) { console.error(e); }
    }
    // fps counter (rendered frames / wall second)
    state.fpsFrames++;
    if (!state.fpsLast) state.fpsLast = ts;
    if (ts - state.fpsLast >= 1000) {
      state.fps = state.fpsFrames * 1000 / (ts - state.fpsLast);
      state.fpsFrames = 0; state.fpsLast = ts;
    }
  }

  function bindUI() {
    $('loadBtn').addEventListener('click', function () { startReplay($('replayLine').value); });
    $('copyLinkBtn').addEventListener('click', function () { copyReplayLink(); });
    $('fixtureBtn').addEventListener('click', function () {
      if (!FIXTURE_STAGE1) { setStatus('No built-in fixture.', true); return; }
      $('replayLine').value = FIXTURE_STAGE1;
      startReplay(FIXTURE_STAGE1);
    });
    $('clearBtn').addEventListener('click', function () {
      $('replayLine').value = '';
      $('replayLine').focus();
    });
    $('fileInput').addEventListener('change', function (ev) {
      var f = ev.target.files && ev.target.files[0];
      if (!f) return;
      var reader = new FileReader();
      reader.onload = function () {
        var text = String(reader.result || '');
        var m = text.match(/FPTR1:[0-9a-fA-F]{8}:\d+:[A-Za-z0-9_\-]+/);
        var line = m ? m[0] : text.trim();
        $('replayLine').value = line;
        startReplay(line);
      };
      reader.readAsText(f);
    });
    $('btnPlay').addEventListener('click', togglePlay);
    $('btnBack').addEventListener('click', function () { stepFrames(-1); });
    $('btnStep').addEventListener('click', function () { stepFrames(1); });
    $('speed').addEventListener('change', function () {
      state.speed = Number($('speed').value) || 1;
      state.acc = 0;
      updateUI();
    });
    $('loop').addEventListener('change', function () { state.loop = $('loop').checked; });
    var seek = $('seek');
    seek.addEventListener('input', function () {
      var v = Number(seek.value);
      $('tickReadout').textContent = 'Tick ' + v + ' / ' + state.maxTick + '  -  ' + fmtTime(v / 60) + ' / ' + fmtTime(state.maxTick / 60);
    });
    seek.addEventListener('change', function () {
      var v = Number(seek.value);
      var was = state.playing;
      state.playing = false;
      seekTo(v, was);
    });
    document.addEventListener('keydown', function (ev) {
      if (ev.target && /INPUT|TEXTAREA|SELECT/.test(ev.target.tagName)) return;
      if (ev.code === 'Space') { ev.preventDefault(); togglePlay(); }
      else if (ev.code === 'ArrowRight') { ev.preventDefault(); stepFrames(1); }
      else if (ev.code === 'ArrowLeft') { ev.preventDefault(); stepFrames(-1); }
    });
    window.addEventListener('error', function (ev) {
      setStatus('JS error: ' + (ev.message || ev.error), true);
    });
    window.addEventListener('unhandledrejection', function (ev) {
      setStatus('Promise error: ' + (ev.reason && ev.reason.message ? ev.reason.message : ev.reason), true);
    });
  }

  function boot() {
    win = $('view');
    win.width = 1312;
    win.height = 1152;
    ctx = win.getContext('2d');
    ctx.fillStyle = '#0d0e13';
    ctx.fillRect(0, 0, win.width, win.height);
    renderer = new window.ReplayRenderer(win, { get: function () { return null; } });
    bindUI();
    requestAnimationFrame(frame);
    initEngine();
  }

  // Expose a small test/debug surface for the headless browser checks.
  window.FPTPlayer = {
    state: state,
    getEngine: function () { return engine; },
    getRenderer: function () { return renderer; },
    startReplay: startReplay,
    seekTo: seekTo,
    stepFrames: stepFrames,
    togglePlay: togglePlay,
    fixture: function () { return FIXTURE_STAGE1; },
    decodeReplayParam: decodeReplayParam,
    buildReplayLink: buildReplayLink,
    copyReplayLink: copyReplayLink,
  };

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot);
  else boot();
})();
