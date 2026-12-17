// Prune's meadow, ported line for line from app/Sources/Prune/MeadowRenderer.swift.
// Draws one hard-edged pixel at a time into a small buffer; the page scales it up by a
// whole number. Deterministic: the same state and size always give the same picture.
(function () {
  'use strict';

  var rgb = function (hex) { return [hex >> 16 & 255, hex >> 8 & 255, hex & 255]; };
  var Paint = {
    dusk: [0x4B2638, 0x5A2E42, 0x6C384C, 0x5C2F44, 0x472338, 0x371B2C, 0x2A1521].map(rgb),
    light: rgb(0xFFE9B8),
    halo: rgb(0x7B5433),
    haloFar: rgb(0x5E3A38),
    grass: [0x55701F, 0x7C9A22, 0xA3BF28, 0xC3DA2E, 0xDCEE4C].map(rgb),
    blade: [0x5F7D1F, 0x86A524, 0xB4CF2C, 0xE9F77A].map(rgb),
    leafBack: [0x2C1F22, 0x3A2C22].map(rgb),
    leafMid: [0x3B4218, 0x515C1D].map(rgb),
    leafFront: [0x3F5218, 0x5E7A1E, 0x86A524].map(rgb),
    petals: [[0x8E2F4F, 0xC9537A], [0xB23E5C, 0xF08AA0], [0x7A2C5E, 0xB95A9C], [0xE9D9C8, 0xFFF6E6]].map(function (p) { return p.map(rgb); }),
    heart: rgb(0xFFC247),
    stem: rgb(0x4B661B),
    pollen: [0xF2B84B, 0xFFE08A].map(rgb)
  };

  var matrix = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5].map(function (v) { return (v + 0.5) / 16; });
  var bayer = function (x, y) { return matrix[(y & 3) * 4 + (x & 3)]; };
  var trunc = Math.trunc;
  // Swift rounds halves away from zero; Math.round rounds them up.
  var round = function (v) { return v < 0 ? -Math.round(-v) : Math.round(v); };

  // Repeatable 0–1 noise, with the same 32-bit wrapping as the Swift original.
  function noise(x, y, seed) {
    var n = (Math.imul(x, 374761393) + Math.imul(y, 668265263) + Math.imul(seed, 974634541)) >>> 0;
    n = Math.imul(n ^ (n >>> 13), 1274126177) >>> 0;
    return ((n ^ (n >>> 16)) & 0xFFFF) / 65536;
  }

  var blossom = ['bb...bb', 'bbb.bbb', '.bbabb.', '..aha..', '.bbabb.', 'aab.baa', 'aa...aa'];

  function Renderer(width, height) {
    this.width = width;
    this.height = height;
    this.px = new Uint8ClampedArray(width * height * 4);
  }

  Renderer.prototype.set = function (x, y, c) {
    if (x < 0 || y < 0 || x >= this.width || y >= this.height) return;
    var i = (y * this.width + x) * 4;
    this.px[i] = c[0]; this.px[i + 1] = c[1]; this.px[i + 2] = c[2]; this.px[i + 3] = 255;
  };

  Renderer.prototype.blend = function (x, y, c, amount) {
    if (x < 0 || y < 0 || x >= this.width || y >= this.height) return;
    var i = (y * this.width + x) * 4;
    var k = trunc(Math.min(Math.max(amount, 0), 1) * 256);
    for (var j = 0; j < 3; j++) this.px[i + j] = (this.px[i + j] * (256 - k) + c[j] * k) >> 8;
  };

  Renderer.prototype.paint = function (s) {
    var w = this.width, h = this.height;
    var strip = h < 70;
    var pulse = s.hover * (1 + 0.03 * Math.sin(s.time * 5));
    var main;
    if (strip) {
      main = { x: w * 0.74, y: h * 0.80, rx: w * 0.23 + 10 * pulse, ry: h * 0.40 + 3 * pulse };
    } else {
      var rx = Math.min(w * 0.37, h * 0.82) * (0.94 + 0.06 * s.growth) + 14 * pulse;
      main = { x: w * 0.5, y: h * 0.50, rx: rx, ry: rx * 0.31 + 2 * pulse };
    }
    this.backdrop(strip);
    this.beams(main, 0.16 + 0.10 * pulse, s.time);
    if (!strip) {
      var self = this;
      [0.16, 0.30, 0.50].forEach(function (t, i) {
        var y = h * (0.10 + 0.5 * t * t + 0.10 * t);
        var drift = [4, -7, 10][i] * (w / 250);
        self.pool({ x: w * 0.5 + drift, y: y, rx: main.rx * (0.10 + t * 0.52), ry: main.ry * (0.07 + t * 0.34) }, 0.6, i + 5);
      });
      this.ferns(s.time, true);
    }
    this.pool(main, 1 + 0.35 * pulse, 1);
    this.plants(main, s, strip);
    if (!strip) this.ferns(s.time, false);
    this.pollen(main, s, strip);
  };

  Renderer.prototype.backdrop = function (strip) {
    var stops = strip ? [[0, 4], [0.45, 5], [1, 6]] : [[0, 0], [0.12, 2], [0.34, 3], [0.60, 4], [0.80, 5], [0.97, 6]];
    for (var y = 0; y < this.height; y++) {
      var t = y / (this.height - 1);
      var i = 0;
      for (var k = 0; k < stops.length; k++) if (stops[k][0] <= t) i = k;
      var next = Math.min(i + 1, stops.length - 1);
      var along = next === i ? 0 : (t - stops[i][0]) / (stops[next][0] - stops[i][0]);
      var mix = (along - 0.5) * 2.2 + 0.5;
      for (var x = 0; x < this.width; x++) this.set(x, y, Paint.dusk[mix > bayer(x, y) ? stops[next][1] : stops[i][1]]);
    }
  };

  Renderer.prototype.beams = function (p, strength, time) {
    var slope = 0.95;
    var self = this;
    [[-0.62, 0.20], [-0.18, 0.30], [0.34, 0.22]].forEach(function (b) {
      var offset = b[0], size = b[1];
      var centre = p.x + offset * p.rx;
      var rows = Math.min(self.height, trunc(p.y + p.ry * 0.5));
      for (var y = 0; y < rows; y++) {
        var fade = strength * (0.75 + 0.25 * Math.sin(time * 0.5 + offset * 9));
        var mid = centre + (p.y - y) * slope;
        var half = p.rx * size * (0.55 + 0.45 * y / p.y);
        var from = Math.max(0, trunc(mid - half));
        var to = Math.max(from, Math.min(self.width, trunc(mid + half)));
        for (var x = from; x < to; x++) {
          var edge = 1 - Math.abs(x - mid) / half;
          var level = edge > 0.35 ? fade : (edge / 0.35 > bayer(x, y) ? fade : 0);
          if (level > 0) self.blend(x, y, Paint.light, level);
        }
      }
    });
  };

  Renderer.prototype.pool = function (p, glow, seed) {
    var reach = 1.42;
    var y0 = Math.max(0, trunc(p.y - p.ry * reach) - 1), y1 = Math.max(1, Math.min(this.height, trunc(p.y + p.ry * reach) + 2));
    var x0 = Math.max(0, trunc(p.x - p.rx * reach) - 1), x1 = Math.max(1, Math.min(this.width, trunc(p.x + p.rx * reach) + 2));
    for (var y = y0; y < y1; y++) {
      for (var x = x0; x < x1; x++) {
        var dx = (x + 0.5 - p.x) / p.rx, dy = (y + 0.5 - p.y) / p.ry;
        var wobble = (noise(trunc(x / 2), y, seed) - 0.5) * Math.min(0.10, 2.2 / p.ry);
        var d = Math.sqrt(dx * dx + dy * dy) + wobble;
        if (d < 1) {
          var texture = (noise(trunc(x / 5), trunc(y / 2), seed + 9) - 0.5) * 0.34 + (noise(trunc(x / 2), y, seed + 4) - 0.5) * 0.16;
          var lit = 1 - Math.sqrt((dx - 0.18) * (dx - 0.18) + (dy + 0.10) * (dy + 0.10));
          var level = (lit * 1.5 + 1.75 + texture * 3) * Math.min(glow, 1.25);
          var step = trunc(level) + (level % 1 > 0.35 + 0.5 * bayer(x, y) ? 1 : 0);
          this.set(x, y, Paint.grass[Math.min(Math.max(step, d > 0.955 ? 0 : 1), 4)]);
        } else if (d < 1.14) {
          this.blend(x, y, Paint.halo, 0.75 * Math.min(glow, 1.2));
        } else if (d < reach && (reach - d) / (reach - 1.14) > bayer(x, y) * 1.1) {
          this.blend(x, y, Paint.haloFar, 0.55 * Math.min(glow, 1.2));
        }
      }
    }
  };

  Renderer.prototype.plants = function (p, s, strip) {
    var plants = [];
    var density = p.rx * p.ry * Math.PI / 15;
    var blades = trunc(density * (0.30 + 0.70 * Math.min(Math.max(s.growth, 0), 1)));
    for (var i = 0; i < blades; i++) {
      var a = noise(i, 1, 71) * 2 * Math.PI, r = Math.sqrt(noise(i, 2, 72));
      var rim = i % 3 === 0 ? 0.90 + 0.12 * r : r;
      plants.push({ x: trunc(p.x + Math.cos(a) * rim * p.rx), y: trunc(p.y + Math.sin(a) * rim * p.ry), blade: i });
    }
    var flowers = Math.ceil(s.bloom);
    for (var f = 0; f < flowers; f++) {
      var fa = (0.5 + (f + 1) * 0.7548776662) % 1;
      var fb = (0.5 + (f + 1) * 0.5698402910) % 1;
      var angle = fa * 2 * Math.PI, fr = Math.sqrt(fb) * 0.86;
      plants.push({ x: trunc(p.x + Math.cos(angle) * fr * p.rx), y: trunc(p.y + Math.sin(angle) * fr * p.ry) + 1, flower: f, age: Math.min(1, s.bloom - f) });
    }
    plants.sort(function (m, n) { return m.y - n.y || m.x - n.x; });

    for (var k = 0; k < plants.length; k++) {
      var item = plants[k];
      var breeze = Math.sin(s.time * 1.6 + item.x * 0.09 + item.y * 0.05);
      if (item.blade !== undefined) {
        var b = item.blade;
        var tall = 2 + trunc(noise(b, 3, 73) * (strip ? 3 : 3.6) + s.growth * 1.4);
        var shade = trunc(noise(b, 4, 74) * 3.99);
        for (var step = 0; step < tall; step++) {
          var lean = step >= tall - 1 && breeze > 0.35 ? 1 : (step >= tall - 1 && breeze < -0.55 ? -1 : 0);
          this.set(item.x + lean, item.y - step, Paint.blade[step === 0 ? Math.max(0, shade - 1) : shade]);
        }
      } else {
        this.flower(item.flower, item.x, item.y, item.age, breeze > 0.5 ? 1 : 0, !strip);
      }
    }
  };

  Renderer.prototype.flower = function (i, x, y, age, lean, large) {
    var tall = trunc((4 + noise(i, 5, 80) * 4 + (large ? 3 : 0)) * Math.min(1, age * 1.6));
    for (var step = 0; step < Math.max(1, tall); step++) this.set(x, y - step, Paint.stem);
    if (tall > 3) this.set(x + (i % 2 === 0 ? 1 : -1), y - 2, Paint.stem);
    var fx = x + lean, fy = y - Math.max(1, tall);
    var petal = Paint.petals[trunc(noise(i, 6, 81) * 3.99)];
    if (age < 0.55) {
      this.set(fx, fy, petal[0]);
      this.set(fx, fy - 1, petal[1]);
      return;
    }
    if (large && i % 5 !== 4 && age > 0.8) {
      for (var row = 0; row < blossom.length; row++) {
        for (var col = 0; col < blossom[row].length; col++) {
          var mark = blossom[row][col];
          if (mark !== '.') this.set(fx + col - 3, fy + row - 3, mark === 'h' ? Paint.heart : petal[mark === 'a' ? 0 : 1]);
        }
      }
      return;
    }
    var wide = i % 3 !== 0;
    var self = this;
    [[-1, 0], [1, 0], [0, -1], [0, 1]].forEach(function (d) {
      self.set(fx + d[0], fy + d[1], petal[d[1] > 0 ? 0 : 1]);
      if (wide && age > 0.85) self.set(fx + d[0] * 2, fy + d[1] * 2, petal[0]);
    });
    if (wide && age > 0.85) {
      [[-1, -1], [1, -1], [-1, 1], [1, 1]].forEach(function (d) { self.set(fx + d[0], fy + d[1], petal[d[1] > 0 ? 0 : 1]); });
    }
    this.set(fx, fy, Paint.heart);
  };

  Renderer.prototype.ferns = function (time, back) {
    var w = this.width, h = this.height;
    var size = Math.min(w * 0.34, h * 0.72);
    var fronds = back
      ? [[-0.02, 0.72, -0.95, 0.95], [1.02, 0.70, -2.20, 0.95], [-0.03, 0.30, -0.10, 0.62], [1.03, 0.34, -3.06, 0.58], [0.10, -0.06, 0.95, 0.46], [0.91, -0.06, 2.2, 0.42]]
      : [[-0.03, 0.98, -0.62, 0.94], [1.03, 0.96, -2.54, 0.94], [-0.03, 0.86, -1.22, 0.70], [1.02, 0.88, -1.92, 0.62], [-0.02, 0.06, 0.42, 0.52], [1.02, 0.02, 2.66, 0.54]];
    for (var i = 0; i < fronds.length; i++) {
      var f = fronds[i];
      var paint = back ? Paint.leafBack : (i < 2 ? Paint.leafFront : Paint.leafMid);
      this.frond(f[0] * w, f[1] * h, f[2] + 0.025 * Math.sin(time * 0.7 + i * 1.7), f[3] * size, paint, i % 2 === 1);
    }
  };

  Renderer.prototype.frond = function (x, y, angle, length, paint, flip) {
    var px = x, py = y, a = angle;
    var steps = Math.max(6, trunc(length));
    var curl = (flip ? -1 : 1) * 0.9 / steps;
    var gap = Math.max(4, round(length * 0.085));
    for (var i = 0; i < steps; i++) {
      var t = i / steps;
      px += Math.cos(a);
      py += Math.sin(a);
      a += curl * (0.4 + 1.2 * t);
      if (i % gap === trunc(gap / 2) && i < steps - 2) {
        var leaf = length * 0.34 * Math.sin(Math.PI * (0.16 + 0.80 * t)) + 1.5;
        this.leaflet(px, py, a - 0.92, leaf, paint, true);
        this.leaflet(px, py, a + 0.92, leaf, paint, false);
      }
      this.set(round(px), round(py), paint[0]);
    }
  };

  Renderer.prototype.leaflet = function (x, y, angle, length, paint, bright) {
    var dx = Math.cos(angle), dy = Math.sin(angle);
    var n = trunc(length);
    for (var i = 0; i < n; i++) {
      var t = i / length;
      var half = Math.max(0.5, length * 0.095 * Math.sin(Math.PI * Math.min(1, t * 0.85 + 0.15)));
      var cx = x + dx * i, cy = y + dy * i;
      for (var o = -half; o <= half; o += 0.7) {
        var tone = (o < 0) === bright ? paint.length - 1 : Math.max(0, paint.length - 2);
        this.set(round(cx - dy * o), round(cy + dx * o), paint[tone]);
      }
    }
  };

  Renderer.prototype.pollen = function (p, s, strip) {
    var w = this.width, h = this.height;
    var count = strip ? 12 : 26;
    for (var i = 0; i < count; i++) {
      var speed = 1.2 + noise(i, 1, 90) * 2.2;
      var span = h * 0.95;
      var rise = (noise(i, 2, 91) * span + s.time * speed) % span;
      var spread = strip ? p.rx * 1.3 : w * 0.46;
      var x = p.x + (noise(i, 3, 92) - 0.5) * 2 * spread + Math.sin(s.time * 0.5 + i) * 3;
      var y = h * 0.92 - rise;
      var glint = 0.45 + 0.55 * Math.abs(Math.sin(s.time * 0.8 + i * 2.1));
      var px = trunc(x), py = trunc(y);
      if (i % 6 === 0) {
        var self = this;
        [[0, 0], [1, 0], [0, 1], [1, 1]].forEach(function (d) { self.blend(px + d[0], py + d[1], Paint.pollen[0], glint); });
        [[-1, 0], [-1, 1], [2, 0], [2, 1], [0, -1], [1, -1], [0, 2], [1, 2]].forEach(function (d) { self.blend(px + d[0], py + d[1], Paint.pollen[0], glint * 0.35); });
      } else {
        this.blend(px, py, Paint.pollen[i % 2], glint);
      }
    }
  };

  // Paints the meadow into a 2D canvas context whose canvas is width × height pixels.
  window.PruneMeadow = {
    defaults: { time: 0, growth: 0.45, hover: 0, bloom: 5 },
    draw: function (context, width, height, state) {
      if (width <= 8 || height <= 8) return;
      var r = new Renderer(width, height);
      r.paint(state);
      context.putImageData(new ImageData(r.px, width, height), 0, 0);
    }
  };
})();
