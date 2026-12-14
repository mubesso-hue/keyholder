// The home page's pixel night, painted on <canvas> elements with the app's own
// sprites (sprites.js): the hero's sky and ground with the bear and the owls,
// the closing scene where the key flies between two bears, and the small
// pictures (lock and key, pact, privacy icons).
//
// Everything is drawn in device pixels with whole "art pixels", so the art
// stays crisp on any screen. The hero and the closing animate while they are
// on screen; with reduced motion, or after "Pause animations", they hold still.
(function () {
  "use strict";
  var INKS = window.INKS, SPRITES = window.SPRITES;
  if (!INKS || !SPRITES) return;

  var reduce = window.matchMedia("(prefers-reduced-motion: reduce)");
  var HONEY = { "#F6F4EF": "#F2C48A", "#D9D7E6": "#D9A060", "#EFE5D6": "#F7DDB2", "#BDB9D0": "#C08A4E" };
  var GOLD = "#FFD84D", MOON = "#F6E3A8", STAR = "#E9E4F7";

  // ---- helpers -------------------------------------------------------------
  function rand(seed) {   // mulberry32: the same sky on every visit
    return function () {
      seed |= 0; seed = seed + 0x6D2B79F5 | 0;
      var t = Math.imul(seed ^ seed >>> 15, 1 | seed);
      t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t;
      return ((t ^ t >>> 14) >>> 0) / 4294967296;
    };
  }
  function rects(path) {
    return path.split("M").filter(Boolean).map(function (p) { return p.match(/-?\d+/g).map(Number).slice(0, 4); });
  }
  // Pixels of a sprite as [color, x, y, w, h], from either format in sprites.js.
  var parsed = {};
  function pixels(name, recolor, tint) {
    var key = name + (recolor ? "+honey" : "") + (tint || "");
    if (parsed[key]) return parsed[key];
    var s = SPRITES[name], out = [];
    if (s.layers) {
      s.layers.forEach(function (layer) {
        var color = (recolor && recolor[layer[0]]) || layer[0] || tint || GOLD;
        rects(layer[1]).forEach(function (r) { out.push([color, r[0], r[1], r[2], r[3]]); });
      });
      out.w = s.w; out.h = s.h;
    } else {
      s.rows.forEach(function (row, j) {
        for (var i = 0; i < row.length; i++) if (row[i] !== ".") out.push([INKS[row[i]], i, j, 1, 1]);
      });
      (s.pupils || []).forEach(function (p) { out.push(["#22263F", p[0], p[1], 1, 1]); });
      out.w = s.rows[0].length; out.h = s.rows.length;
    }
    parsed[key] = out;
    return out;
  }
  // A sprite drawn once at a size into its own canvas, then reused every frame.
  var cache = {};
  function art(name, u, opts) {
    opts = opts || {};
    var key = [name, u, opts.flip ? 1 : 0, opts.recolor ? 1 : 0, opts.tint || "", opts.blink ? 1 : 0].join(",");
    if (cache[key]) return cache[key];
    var px = pixels(name, opts.recolor, opts.tint);
    var c = document.createElement("canvas");
    c.width = px.w * u; c.height = px.h * u;
    var g = c.getContext("2d");
    px.forEach(function (p) {
      var x = opts.flip ? px.w - p[1] - p[3] : p[1];
      g.fillStyle = p[0];
      g.fillRect(x * u, p[2] * u, p[3] * u, p[4] * u);
    });
    if (opts.blink && name === "bear") {   // eyes shut: fur over the two eye pixels
      g.fillStyle = opts.recolor ? HONEY["#F6F4EF"] : "#F6F4EF";
      [8, 15].forEach(function (ex) { g.fillRect((opts.flip ? px.w - 1 - ex : ex) * u, 6 * u, u, u); });
    }
    cache[key] = c;
    return c;
  }
  function glyph(g, lines, x, y, u, color) {
    g.fillStyle = color;
    lines.forEach(function (row, j) {
      for (var i = 0; i < row.length; i++) if (row[i] === "#") g.fillRect(x + i * u, y + j * u, u, u);
    });
  }

  // A canvas sized to its box in device pixels. Returns the context and the
  // scale (device pixels per CSS pixel).
  function fit(canvas, w, h) {
    var dpr = Math.min(window.devicePixelRatio || 1, 3);
    var W = Math.round(w * dpr), H = Math.round(h * dpr);
    if (canvas.width !== W || canvas.height !== H) { canvas.width = W; canvas.height = H; }
    canvas.style.width = w + "px"; canvas.style.height = h + "px";
    var g = canvas.getContext("2d");
    g.imageSmoothingEnabled = false;
    return { g: g, k: dpr, W: W, H: H };
  }
  function unit(css, k) { return Math.max(1, Math.round(css * k)); }
  function box(el, base) {
    var a = el.getBoundingClientRect(), b = base.getBoundingClientRect();
    return { left: a.left - b.left, top: a.top - b.top, right: a.right - b.left, bottom: a.bottom - b.top };
  }

  // Stars as data: position, size, brightness, and a twinkle phase.
  function starField(W, H, n, seed, avoid) {
    var r = rand(seed), out = [];
    for (var i = 0; i < n; i++) {
      var x = r() * W, y = r() * H, big = r() < 0.22, a = 0.35 + r() * 0.55, ph = r() * 6.28, tw = r() < 0.35;
      if (avoid.some(function (b) { return x > b.left - 24 && x < b.right + 24 && y > b.top - 24 && y < b.bottom + 24; })) continue;
      out.push({ x: x, y: y, big: big, a: a, ph: ph, tw: tw });
    }
    return out;
  }
  function paintStars(g, stars, k, t) {
    var u = unit(3, k), star = art("star", u);
    stars.forEach(function (s) {
      g.globalAlpha = s.tw ? s.a * (0.55 + 0.45 * Math.sin(t * 1.7 + s.ph)) : s.a;
      if (s.big) g.drawImage(star, Math.round(s.x * k), Math.round(s.y * k));
      else { g.fillStyle = STAR; g.fillRect(Math.round(s.x * k), Math.round(s.y * k), u, u); }
    });
    g.globalAlpha = 1;
  }
  // The ground, like the app's: tufts, a light edge, darker bands and specks.
  function groundLayer(Wcss, k, u, seed) {
    var W = Math.ceil(Wcss * k), U = unit(u, k), r = rand(seed);
    var c = document.createElement("canvas"), depth = 60;
    c.width = W; c.height = (depth + 2) * U;
    var g = c.getContext("2d"), G = 2 * U;
    for (var x = 0; x < W; x += U * (6 + Math.floor(r() * 30))) {
      var w = U * (3 + Math.floor(r() * 8)), h = U * (1 + Math.floor(r() * 2));
      g.fillStyle = "#353D62"; g.fillRect(x, G - h, w, h);
    }
    [[0, 2, "#353D62"], [2, 10, "#2C3354"], [12, 6, "#272D4B"], [18, depth, "#222742"]].forEach(function (b) {
      g.fillStyle = b[2]; g.fillRect(0, G + b[0] * U, W, b[1] * U);
    });
    for (var i = 0; i < W / (6 * k); i++) {
      g.fillStyle = r() < 0.5 ? "#353D62" : "#1F2340";
      g.fillRect(Math.floor(r() * W / U) * U, G + (3 + Math.floor(r() * 14)) * U, U * (1 + Math.floor(r() * 3)), U);
    }
    c.top = G;   // where the grass line is, inside this canvas
    return c;
  }

  // ---- animation clock -----------------------------------------------------
  var scenes = [];
  var paused = false;
  function still() { return paused || reduce.matches; }
  function loop(now) {
    var any = false;
    scenes.forEach(function (s) { if (s.visible && s.ready) { s.draw(now / 1000); any = true; } });
    if (any && !still()) requestAnimationFrame(loop); else running = false;
  }
  var running = false;
  function wake() {
    if (still()) { scenes.forEach(function (s) { if (s.ready) s.draw(0); }); return; }
    if (!running) { running = true; requestAnimationFrame(loop); }
  }
  function watch(scene, el) {
    scenes.push(scene);
    if ("IntersectionObserver" in window) {
      new IntersectionObserver(function (entries) {
        scene.visible = entries[0].isIntersecting;
        if (scene.visible) wake();
      }, { rootMargin: "80px" }).observe(el);
    } else scene.visible = true;
  }

  // ---- the hero ------------------------------------------------------------
  function hero() {
    var sec = document.querySelector(".hero");
    if (!sec) return;
    var back = sec.querySelector(".sky-back"), front = sec.querySelector(".sky-front");
    var phone = sec.querySelector(".hero .phone"), intro = sec.querySelector(".intro");
    var perch = sec.querySelector(".perch");
    var S = { visible: false, ready: false };
    function layout() {
      var W = sec.clientWidth, H = sec.clientHeight, mobile = W < 860;
      var groundH = mobile ? 70 : 92, G = H - groundH, u = mobile ? 4 : 5;
      var b = fit(back, W, H), f = fit(front, W, H), k = b.k;
      var p = box(phone, sec);
      S.b = b; S.f = f; S.k = k; S.W = W; S.H = H; S.G = G; S.u = u; S.mobile = mobile;
      S.stars = starField(W, G - 30, mobile ? 70 : 190, 11, [box(intro, sec), { left: 0, right: W, top: 0, bottom: mobile ? 56 : 70 }]);
      S.ground = groundLayer(W, k, u, 5);
      S.bearU = !mobile && W < 1200 ? 4 : u;   // a smaller bear where the page is narrower
      S.bear = mobile ? { x: W - 29 * 4 - 6, flip: false } : { x: Math.min(p.right + 22, W - 29 * S.bearU - 12), flip: false };
      if (mobile && S.bear.x < p.right - 40) S.bear.x = p.right - 40;
      S.moon = mobile ? { x: W - 64, y: p.top - 40, u: 6 } : { x: W - 150, y: 140, u: 9 };
      S.clouds = mobile
        ? [[W - 150, p.top + 40, 5, 4], [-20, p.top + 250, 6, 3], [W - 120, p.top + 330, 5, 5]]
        : [[W * 0.04, 110, 8, 4], [W - 250, 330, 8, 3], [W * 0.45, 690, 9, 5], [W * 0.5, 120, 6, 6], [W * 0.22, 745, 7, 4]];
      S.birds = mobile ? [] : [[W / 2 + 40, 560, 4], [W / 2 + 90, 586, 3]];
      // The owl flies in the sky above the words (behind them if there's no room).
      S.owlY = Math.max(84, Math.min(150, box(intro, sec).top - 76));
      // The perched owl sits on the phone's top edge and moves with it.
      var ou = mobile ? 4 : 5, owl = pixels("owl");
      var pc = fit(perch, owl.w * ou, owl.h * ou);
      pc.g.clearRect(0, 0, pc.W, pc.H);
      pc.g.drawImage(art("owl", unit(ou, pc.k)), 0, 0);
      S.ready = true;
      S.draw(0);
    }
    S.draw = function (t) {
      var b = S.b, f = S.f, k = S.k, W = S.W, G = S.G, u = S.u;
      b.g.clearRect(0, 0, b.W, b.H);
      paintStars(b.g, S.stars, k, t);
      b.g.drawImage(art("moon", unit(S.moon.u, k), { tint: MOON }), Math.round(S.moon.x * k), Math.round(S.moon.y * k));
      S.clouds.forEach(function (c) {   // drift right, wrapping round
        var cu = unit(c[2], k), cloud = art("cloud", cu), span = W + 200;
        var x = ((c[0] + t * c[3] + 100) % span + span) % span - 100;
        b.g.drawImage(cloud, Math.round(x * k), Math.round(c[1] * k));
      });
      f.g.clearRect(0, 0, f.W, f.H);
      f.g.drawImage(S.ground, 0, Math.round(G * k) - S.ground.top);
      // The bear blinks now and then.
      var blink = (t % 4.3) < 0.14 || ((t + 0.3) % 9.1) < 0.12;
      var bu = unit(S.bearU, k), bear = art("bear", bu, { flip: S.bear.flip, blink: blink });
      f.g.drawImage(bear, Math.round(S.bear.x * k), Math.round(G * k) - bear.height + bu);
      S.birds.forEach(function (bd, i) {
        var bob = Math.round(Math.sin(t * 3 + i) * 2);
        f.g.drawImage(art("bird", unit(bd[2], k)), Math.round(bd[0] * k), Math.round((bd[1] + bob) * k));
      });
      // Every 12 s the owl flies across the sky, wings beating. It is drawn on
      // the back layer, so it passes behind the words and the phone.
      var period = 12, run = 7, phase = t % period;
      if (t > 0 && phase < run && !S.mobile) {   // a phone has the perched owl only
        var ou = unit(4, k), owl = art("owlFlying", ou), q = phase / run;
        var x = -owl.width / k + q * (W + 2 * owl.width / k);
        var y = S.owlY + Math.sin(q * Math.PI * 2) * 12 + (Math.floor(t * 6) % 2) * 4;
        b.g.drawImage(owl, Math.round(x * k), Math.round(y * k));
      } else if (still() && !S.mobile) {
        var o = art("owlFlying", unit(4, k));
        b.g.drawImage(o, Math.round((W / 2 - 40) * k), Math.round(S.owlY * k));
      }
    };
    watch(S, sec);
    return layout;
  }

  // ---- the closing scene: the key flies between two bears --------------------
  function closing() {
    var sec = document.querySelector(".closing");
    if (!sec) return;
    var canvas = sec.querySelector("canvas");
    var S = { visible: false, ready: false };
    function layout() {
      var W = sec.clientWidth, H = sec.clientHeight, mobile = W < 860;
      var c = fit(canvas, W, H), k = c.k, u = mobile ? 4 : 6, G = H - (mobile ? 90 : 120);
      var text = Array.prototype.map.call(sec.querySelectorAll("h2, .slogan, .cta"), function (e) { return box(e, sec); });
      S.c = c; S.k = k; S.W = W; S.G = G; S.u = u; S.mobile = mobile;
      S.stars = starField(W, G - 30, mobile ? 60 : 160, 31, text);
      S.ground = groundLayer(W, k, u, 13);
      var bw = 29 * u, bh = 21 * u, sep = mobile ? 70 : 280;
      S.lx = W / 2 - sep / 2 - bw; S.rx = W / 2 + sep / 2; S.bh = bh; S.bw = bw;
      S.lift = mobile ? 90 : 120;
      S.ready = true;
      S.draw(0);
    }
    S.draw = function (t) {
      var c = S.c, g = c.g, k = S.k, W = S.W, G = S.G, u = S.u, U = unit(u, k);
      g.clearRect(0, 0, c.W, c.H);
      paintStars(g, S.stars, k, t);
      g.drawImage(art("moon", unit(S.mobile ? 6 : 11, k), { tint: MOON }), Math.round((S.mobile ? W - 60 : W * 0.8) * k), Math.round((S.mobile ? 40 : 70) * k));
      (S.mobile ? [[-20, 480, 6, 4], [W - 130, 420, 5, 3]] : [[W * 0.06, 120, 9, 4], [W * 0.72, 300, 8, 3], [W * 0.15, 420, 7, 5]]).forEach(function (cl) {
        var span = W + 200, x = ((cl[0] + t * cl[3] + 100) % span + span) % span - 100;
        g.drawImage(art("cloud", unit(cl[2], k)), Math.round(x * k), Math.round(cl[1] * k));
      });
      g.drawImage(S.ground, 0, Math.round(G * k) - S.ground.top);
      var blink = (t % 5.1) < 0.14;
      var left = art("bear", U, { blink: blink }), right = art("bear", U, { flip: true, recolor: HONEY, blink: ((t + 2) % 6.3) < 0.14 });
      g.drawImage(left, Math.round(S.lx * k), Math.round(G * k) - left.height + U);
      g.drawImage(right, Math.round(S.rx * k), Math.round(G * k) - right.height + U);
      // The key's arc, there and back: 2.4 s in the air, a pause in each paw.
      var x0 = S.lx + S.bw - 2 * u, x1 = S.rx + 2 * u, y0 = G - S.bh * 0.55;
      var cycle = 6.8, ph = still() ? 1.6 : t % cycle, q, dir;
      if (ph < 2.4) { q = ph / 2.4; dir = 1; } else if (ph < 3.4) { q = 1; dir = 1; }
      else if (ph < 5.8) { q = (ph - 3.4) / 2.4; dir = -1; } else { q = 1; dir = -1; }
      if (still()) { q = 0.68; dir = 1; }
      var ease = q < 0.5 ? 2 * q * q : 1 - Math.pow(-2 * q + 2, 2) / 2;
      var from = dir > 0 ? x0 : x1, to = dir > 0 ? x1 : x0;
      if (q < 1) {
        for (var s = 0.04; s < ease; s += 0.045) {   // a dotted trail behind it
          g.globalAlpha = Math.max(0, 0.15 + (s / Math.max(ease, 0.01)) * 0.75);
          g.fillStyle = GOLD;
          g.fillRect(Math.round((from + (to - from) * s) * k), Math.round((y0 - Math.sin(Math.PI * s) * S.lift) * k), U, U);
        }
        g.globalAlpha = 1;
        var kx = from + (to - from) * ease, ky = y0 - Math.sin(Math.PI * ease) * S.lift;
        var key = art("key", U, { tint: GOLD });
        g.drawImage(key, Math.round(kx * k - key.width / 2), Math.round(ky * k - key.height / 2));
      }
    };
    watch(S, sec);
    return layout;
  }

  // ---- still pictures --------------------------------------------------------
  var ICONS = {
    phone: [".#######.", ".#.....#.", ".#.....#.", ".#.###.#.", ".#.#.#.#.", ".#.###.#.", ".#.....#.", ".#..#..#.", ".#######."],
    eye: [".........", "...###...", ".##...##.", "#...#...#", "#..###..#", "#...#...#", ".##...##.", "...###...", "........."],
    noad: ["..#####..", ".#.....#.", "#.....#.#", "#....#..#", "#...#...#", "#..#....#", "#.#.....#", ".#.....#.", "..#####.."],
    trash: ["...###...", "#########", ".........", ".#######.", ".#.#.#.#.", ".#.#.#.#.", ".#.#.#.#.", ".#.#.#.#.", "..#####.."]
  };
  function stills() {
    Array.prototype.forEach.call(document.querySelectorAll("canvas[data-icon]"), function (c) {
      var f = fit(c, 56, 56), U = unit(4, f.k), size = 9 * U;
      f.g.clearRect(0, 0, f.W, f.H);
      glyph(f.g, ICONS[c.getAttribute("data-icon")], Math.round((f.W - size) / 2), Math.round((f.H - size) / 2), U, "#CBC3F0");
    });
    var problem = document.querySelector(".problem canvas");
    if (problem) {
      var sec = problem.parentNode, W = sec.clientWidth, H = sec.clientHeight, mobile = W < 860;
      var p = fit(problem, W, H), k = p.k;
      p.g.clearRect(0, 0, p.W, p.H);
      var avoid = Array.prototype.map.call(sec.querySelectorAll("h2, .sub, .kicker"), function (e) { return box(e, sec); });
      paintStars(p.g, starField(W, H, mobile ? 18 : 40, 21, avoid), k, 0);
      var lu = unit(mobile ? 5 : 9, k);
      p.g.drawImage(art("lock", lu, { tint: "#F3C977" }), Math.round((mobile ? 22 : W * 0.09) * k), Math.round((mobile ? 30 : 150) * k));
      p.g.drawImage(art("key", lu, { tint: GOLD }), Math.round((mobile ? W - 70 : W * 0.86) * k), Math.round((mobile ? 30 : H - 210) * k));
    }
    var pact = document.querySelector(".pact-art");
    if (pact) {
      var w = pact.parentNode.clientWidth, h = 200, f = fit(pact, w, h), U = unit(4, f.k), G = Math.round((h - 40) * f.k);
      f.g.clearRect(0, 0, f.W, f.H);
      var gl = groundLayer(w, f.k, 4, 9);
      f.g.drawImage(gl, 0, G - gl.top);
      var a = art("bear", U), b = art("bear", U, { flip: true, recolor: HONEY }), gap = Math.round(16 * f.k);
      f.g.drawImage(a, Math.round(f.W / 2 - a.width - gap / 2), G - a.height + U);
      f.g.drawImage(b, Math.round(f.W / 2 + gap / 2), G - b.height + U);
      var s = art("star", unit(3, f.k));
      [[0, -140, 1], [-36, -120, 0.6], [30, -128, 0.7]].forEach(function (st) {
        f.g.globalAlpha = st[2];
        f.g.drawImage(s, Math.round(f.W / 2 + st[0] * f.k), G + Math.round(st[1] * f.k));
      });
      f.g.globalAlpha = 1;
    }
    var lock = document.querySelector(".privacy-lock");
    if (lock && lock.offsetParent) {
      var l = fit(lock, 300, 220);
      l.g.clearRect(0, 0, l.W, l.H);
      paintStars(l.g, starField(300, 220, 14, 4, []), l.k, 0);
      l.g.drawImage(art("lock", unit(18, l.k), { tint: "#F3C977" }), Math.round(90 * l.k), Math.round(40 * l.k));
    }
  }

  // ---- wiring ----------------------------------------------------------------
  var layouts = [hero(), closing(), stills].filter(Boolean);
  function relayout() { layouts.forEach(function (f) { f(); }); wake(); }
  var timer;
  window.addEventListener("resize", function () { clearTimeout(timer); timer = setTimeout(relayout, 150); });
  document.addEventListener("visibilitychange", function () { if (!document.hidden) wake(); });
  if (reduce.addEventListener) reduce.addEventListener("change", wake);
  // Fonts change where the text sits, and the stars keep clear of the text.
  (document.fonts && document.fonts.ready ? document.fonts.ready : Promise.resolve()).then(relayout);
  relayout();

  window.KeyholderScene = {
    pause: function (on) { paused = !!on; wake(); },
    relayout: relayout
  };
})();
