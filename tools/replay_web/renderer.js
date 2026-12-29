/* Flightpath Touhou web replay player - canvas painter.
 *
 * Paints the harvested WoW frame/texture tree (from engine.harvest()) onto a
 * 2D canvas using the data pack's textures.  Coordinates arrive in WoW
 * UIParent pixels (bottom-left origin, frame scale already applied); the
 * renderer maps the play window's content rect (info) onto the canvas and
 * replays draws in WoW order (outer-to-inner frames, layer buckets, creation
 * order) with BLEND/ADD compositing, vertex tint, alpha, rotation, UV rects
 * and solid colour quads, plus simple text for HUD/font strings.
 */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory();
  else root.ReplayRenderer = factory();
})(typeof self !== 'undefined' ? self : this, function () {
  'use strict';

  var FONT_PX = {
    GameFontNormalSmall: 11,
    GameFontNormal: 13,
    GameFontNormalLarge: 17,
    GameFontHighlightLarge: 20,
  };

  function ReplayRenderer(canvas, assetProvider) {
    this.canvas = canvas;
    this.ctx = canvas.getContext('2d');
    this.assets = assetProvider; // { get(path) -> image|canvas|null, key(path) -> key }
    this.scratch = document.createElement('canvas');
    this.sctx = this.scratch.getContext('2d');
    this.missing = {};
    this.lastStats = { draws: 0, textures: 0, tints: 0, solids: 0, texts: 0 };
  }

  ReplayRenderer.prototype.setAssetProvider = function (provider) {
    this.assets = provider;
    this.missing = {};
  };

  ReplayRenderer.prototype._tinted = function (img, iw, ih, r, g, b) {
    var s = this.scratch, sc = this.sctx;
    if (s.width !== iw || s.height !== ih) {
      s.width = iw; s.height = ih;
    }
    sc.globalCompositeOperation = 'source-over';
    sc.globalAlpha = 1;
    sc.clearRect(0, 0, iw, ih);
    sc.drawImage(img, 0, 0, iw, ih);
    sc.globalCompositeOperation = 'multiply';
    sc.fillStyle = 'rgb(' + Math.round(r * 255) + ',' + Math.round(g * 255) + ',' + Math.round(b * 255) + ')';
    sc.fillRect(0, 0, iw, ih);
    // Restore the sprite alpha mask after the multiply fill.
    sc.globalCompositeOperation = 'destination-in';
    sc.drawImage(img, 0, 0, iw, ih);
    sc.globalCompositeOperation = 'source-over';
    return s;
  };

  ReplayRenderer.prototype.render = function (harvest) {
    var ctx = this.ctx;
    var info = harvest.info;
    var canvas = this.canvas;
    var draws = harvest.draws;
    var stats = { draws: draws.length, textures: 0, tints: 0, solids: 0, texts: 0 };
    this.missing = {}; // per-frame: HTTP-mode textures may still be loading
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.globalCompositeOperation = 'source-over';
    ctx.globalAlpha = 1;
    ctx.fillStyle = '#0d0e13';
    ctx.fillRect(0, 0, canvas.width, canvas.height);
    if (!info || info.width <= 0 || info.height <= 0) {
      this.lastStats = stats;
      return stats;
    }
    var sx = canvas.width / info.width;
    var sy = canvas.height / info.height;
    var ox = info.left, oy = info.top;
    function cx(wx) { return (wx - ox) * sx; }
    function cy(wy) { return (oy - wy) * sy; }
    for (var i = 0; i < draws.length; i++) {
      var d = draws[i];
      if (d.kind === 'T') {
        var asset = this.assets.get(d.path);
        if (!asset) {
          this.missing[d.path] = (this.missing[d.path] || 0) + 1;
          continue;
        }
        var img = asset.img || asset;
        var iw = asset.width || img.width, ih = asset.height || img.height;
        if (!iw || !ih) continue;
        var left = cx(d.x), top = cy(d.y);
        var w = d.w * sx, h = d.h * sy;
        if (w <= 0 || h <= 0) continue;
        var ul = d.ul, vt = d.vt, ur = d.ur, vb = d.vb;
        var u0 = Math.min(ul, ur), u1 = Math.max(ul, ur);
        var v0 = Math.min(vt, vb), v1 = Math.max(vt, vb);
        var sw = (u1 - u0) * iw, sh = (v1 - v0) * ih;
        if (sw <= 0 || sh <= 0) continue;
        var sLeft = u0 * iw, sTop = v0 * ih;
        var src = img;
        if (Math.abs(d.r - 1) > 0.004 || Math.abs(d.g - 1) > 0.004 || Math.abs(d.b - 1) > 0.004) {
          src = this._tinted(img, iw, ih, d.r, d.g, d.b);
          stats.tints++;
        }
        ctx.save();
        ctx.globalAlpha = Math.max(0, Math.min(1, d.a));
        ctx.globalCompositeOperation = d.add ? 'lighter' : 'source-over';
        if (d.rot) {
          ctx.translate(left + w / 2, top + h / 2);
          ctx.rotate(d.rot);
          ctx.drawImage(src, sLeft, sTop, sw, sh, -w / 2, -h / 2, w, h);
        } else {
          ctx.drawImage(src, sLeft, sTop, sw, sh, left, top, w, h);
        }
        ctx.restore();
        stats.textures++;
      } else if (d.kind === 'C') {
        var cl = cx(d.x), ct = cy(d.y), cw = d.w * sx, ch = d.h * sy;
        if (cw <= 0 || ch <= 0) continue;
        var rr = (d.rgb >> 16) & 255, gg = (d.rgb >> 8) & 255, bb = d.rgb & 255;
        ctx.save();
        ctx.globalAlpha = Math.max(0, Math.min(1, d.a));
        ctx.globalCompositeOperation = d.add ? 'lighter' : 'source-over';
        ctx.fillStyle = 'rgb(' + rr + ',' + gg + ',' + bb + ')';
        if (d.rot) {
          ctx.translate(cl + cw / 2, ct + ch / 2);
          ctx.rotate(d.rot);
          ctx.fillRect(-cw / 2, -ch / 2, cw, ch);
        } else {
          ctx.fillRect(cl, ct, cw, ch);
        }
        ctx.restore();
        stats.solids++;
      } else if (d.kind === 'S') {
        var txt = d.text;
        if (!txt) continue;
        var tx = cx(d.x), ty = cy(d.y), tw = d.w * sx, th = d.h * sy;
        var px = Math.max(6, Math.round((FONT_PX[d.template] || 13) * sy));
        ctx.save();
        ctx.globalAlpha = Math.max(0, Math.min(1, d.a));
        ctx.globalCompositeOperation = 'source-over';
        ctx.fillStyle = 'rgb(' + Math.round(d.r * 255) + ',' + Math.round(d.g * 255) + ',' + Math.round(d.b * 255) + ')';
        ctx.font = '600 ' + px + 'px "Trebuchet MS", "Segoe UI", Arial, sans-serif';
        ctx.textBaseline = 'middle';
        var lines = txt.split('\n');
        var j = d.justify;
        if (j === 'CENTER') { ctx.textAlign = 'center'; tx += tw / 2; }
        else if (j === 'RIGHT') { ctx.textAlign = 'right'; tx += tw; }
        else { ctx.textAlign = 'left'; }
        if (lines.length === 1) {
          ctx.fillText(lines[0], tx, ty + th / 2);
        } else {
          var lineH = th / lines.length;
          for (var li = 0; li < lines.length; li++) {
            ctx.fillText(lines[li], tx, ty + lineH * (li + 0.5));
          }
        }
        ctx.restore();
        stats.texts++;
      }
    }
    this.lastStats = stats;
    return stats;
  };

  return ReplayRenderer;
});
