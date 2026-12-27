// The long scene behind the App Store pictures: one landscape that goes from
// night through the day and back to night, one time of day per picture. The
// colours are the app's own skies (ios/Shared/SkyPalette.swift), the tree is
// the home screen's (ios/Keyholder/Views/HomeSceneArt.swift), and the animals
// come from sprites.js. Two liberties: dawn's glow reaches higher than in the
// app, where a phone would hide it, and the skies change through a colour in
// between (BETWEEN), so sunrise and nightfall don't turn grey.
const PW = 1320, PH = 2868;
const GROUND = 2672;            // top of the grass

// Sky stops from the top of the picture (0) to the ground (1); clouds as
// [body, lit or shaded underside], high to low; the tree's inks 1 to 6.
const WARM_SUN = { core: '#FF8F4F', rim: '#EE5F4C', ray: '#FFB27C' };
const SKIES = {
  night: {
    sky: [[0, '#1B1F35'], [0.532, '#22263F'], [1, '#2E3356']], stars: 1,
    clouds: [['#343A60', '#343A60']],
    ground: { base: '#2C3354', grass: '#353D62', soil: '#272D4B', deep: '#222742', stones: '#3A4068' },
    tree: ['#4A3A3D', '#3A2E35', '#5E4943', '#2F5C4C', '#274A45', '#3F7658'],
    ink: { text: '#E6ECFB', muted: '#A6B2D9', key: '#F3C977' },
  },
  dawn: {
    sky: [[0, '#262A4C'], [0.30, '#2D3055'], [0.48, '#383861'], [0.62, '#4A406C'], [0.76, '#6B4C78'],
          [0.87, '#A05E7C'], [0.95, '#D98279'], [1, '#F4A882']], stars: 0.5,
    clouds: [['#30335A', '#5E4E7C'], ['#33345C', '#6A5384'], ['#383862', '#7A5A88'], ['#7A5280', '#D08482']],
    ground: { base: '#3A3656', grass: '#5A4A6C', soil: '#322E4A', deep: '#2A2740', stones: '#4D4466' },
    tree: ['#4A3B4A', '#3A2F3E', '#7A5468', '#34565A', '#2B474E', '#5E7068'],
    ink: { text: '#F0EEFB', muted: '#CFD0EE', key: '#F3C977' },
  },
  morning: {
    sky: [[0, '#9BCBEA'], [0.647, '#AED6EE'], [0.830, '#C4E1EF'], [0.953, '#DCEBE6'], [1, '#F2EACB']], stars: 0,
    clouds: [['#F8FBFF', '#DAE9F5']],
    ground: { base: '#4C8A55', grass: '#6DB066', soil: '#7A5B45', deep: '#614737', stones: '#A0968A' },
    tree: ['#765640', '#5A4131', '#9A7552', '#4C9455', '#3A7748', '#7CC06A'],
    ink: { text: '#141A33', muted: '#2B3357', key: '#2E2F86' },
  },
  midday: {
    sky: [[0, '#6DB2E6'], [0.716, '#84C0EA'], [0.920, '#A2D0EE'], [1, '#A2D0EE']], stars: 0,
    clouds: [['#FFFFFF', '#DCEDF9']],
    ground: { base: '#4F9248', grass: '#72BA5A', soil: '#7E5A3C', deep: '#644630', stones: '#A69A86' },
    tree: ['#7B5536', '#5E3F28', '#A0714A', '#4F9A48', '#3C7D3E', '#84C95E'],
    ink: { text: '#121731', muted: '#252D51', key: '#2E2F86' },
  },
  afternoon: {
    sky: [[0, '#7DB0D8'], [0.658, '#98C0DA'], [0.852, '#B9CDD3'], [0.963, '#DCD3B8'], [1, '#EDDDB0']], stars: 0,
    clouds: [['#FCF8EE', '#E6DAC2']],
    ground: { base: '#5C9142', grass: '#84BB50', soil: '#87603A', deep: '#6B4B2D', stones: '#AE9C7E' },
    tree: ['#82573A', '#634028', '#AE7A48', '#5C9A42', '#487E37', '#97C657'],
    ink: { text: '#191A2E', muted: '#30324F', key: '#2E2F86' },
  },
  sunset: {
    sky: [[0, '#3B3568'], [0.313, '#57407A'], [0.463, '#7E4A86'], [0.594, '#AE5684'], [0.701, '#D86A7A'],
          [0.809, '#EE8A6E'], [0.901, '#F6A867'], [0.970, '#FBCB78'], [1, '#FFE39A']], stars: 0,
    clouds: [['#58437A', '#E88A7E'], ['#764B84', '#F59A7A'], ['#A55888', '#FFB27C'], ['#F2A070', '#FFE3A0']],
    ground: { base: '#4B3452', grass: '#8A5466', soil: '#3B2944', deep: '#302238', stones: '#62465C' },
    tree: ['#5A3A40', '#42282F', '#B0684E', '#42573F', '#344535', '#9C8A4C'],
    ink: { text: '#FFF8FC', muted: '#F1E4F6', key: '#FFE08A' },
  },
};

// Halfway from one time of day to the next, where a plain mix would be grey.
const BETWEEN = {
  'dawn morning': [[0, '#6F83BC'], [0.35, '#A79CCB'], [0.6, '#DDAEC0'], [0.8, '#F6BFA6'], [1, '#FFDDA6']],
  'afternoon sunset': [[0, '#6C7DB6'], [0.35, '#A08DBC'], [0.6, '#DB9DA6'], [0.8, '#F4B48C'], [1, '#FFE0A0']],
  'sunset night': [[0, '#292A4C'], [0.4, '#40345E'], [0.62, '#624070'], [0.8, '#8B5074'], [0.92, '#B2687A'], [1, '#CF8A7C']],
};

// The friend's bear: the same drawing in honey, as on the website.
const HONEY = { '#F6F4EF': '#F2C48A', '#D9D7E6': '#D9A060', '#EFE5D6': '#F7DDB2', '#BDB9D0': '#C08A4E' };

function rand(seed) {   // mulberry32: the same scene every time
  return () => { seed |= 0; seed = seed + 0x6D2B79F5 | 0; let t = Math.imul(seed ^ seed >>> 15, 1 | seed);
    t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; };
}
const rgb = hex => [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16));
const css = c => `rgb(${c.map(v => Math.round(v)).join(',')})`;
const mix = (a, b, t) => a.map((v, i) => v + (b[i] - v) * t);

/// The landscape for a list of times of day, one per picture.
function Scene(phases) {
  const N = phases.length, W = PW * N;
  // Each picture keeps its own sky; the change happens around the cut.
  const CHANGE = 640;
  function at(x) {   // [phase, phase, how far from the first to the second]
    const cut = Math.round(x / PW), d = x - cut * PW;
    if (cut < 1 || cut > N - 1 || Math.abs(d) >= CHANGE / 2) {
      const p = SKIES[phases[Math.min(N - 1, Math.max(0, Math.floor(x / PW)))]];
      return [p, p, 0];
    }
    const t = (d + CHANGE / 2) / CHANGE;
    return [SKIES[phases[cut - 1]], SKIES[phases[cut]], t * t * (3 - 2 * t)];
  }
  const nameOf = new Map(Object.entries(SKIES).map(([name, p]) => [p, name]));
  const colorAt = (x, pick) => { const [a, b, t] = at(x); return mix(rgb(pick(a)), rgb(pick(b)), t); };
  const amountAt = (x, pick) => { const [a, b, t] = at(x); return pick(a) * (1 - t) + pick(b) * t; };

  function column(sky, rows) {
    const stops = sky.map(([y, c]) => [y, rgb(c)]);
    return Array.from({ length: rows }, (_, j) => {
      const y = Math.min(1, j / (rows - 1) * PH / GROUND);
      let i = stops.findIndex(s => y <= s[0]); if (i < 1) i = 1;
      const [a, b] = [stops[i - 1], stops[i]];
      return mix(a[1], b[1], Math.min(1, Math.max(0, (y - a[0]) / (b[0] - a[0]))));
    });
  }

  function sky(ctx) {
    const k = 4, w = W / k, h = PH / k, small = document.createElement('canvas');
    small.width = w; small.height = h;
    const sc = small.getContext('2d'), image = sc.createImageData(w, h), columns = new Map();
    const of = sky => { if (!columns.has(sky)) columns.set(sky, column(sky, h)); return columns.get(sky); };
    for (let x = 0; x < w; x++) {
      let [a, b, t] = at(x * k + k / 2);
      const between = BETWEEN[`${nameOf.get(a)} ${nameOf.get(b)}`];
      let ca = of(a.sky), cb = of(b.sky);
      if (t && between) { if (t < 0.5) { cb = of(between); t *= 2; } else { ca = of(between); t = t * 2 - 1; } }
      for (let y = 0; y < h; y++) {
        const c = t ? mix(ca[y], cb[y], t) : ca[y], o = (y * w + x) * 4;
        image.data[o] = c[0]; image.data[o + 1] = c[1]; image.data[o + 2] = c[2]; image.data[o + 3] = 255;
      }
    }
    sc.putImageData(image, 0, 0);
    ctx.imageSmoothingEnabled = true;
    ctx.drawImage(small, 0, 0, W, PH);
    ctx.imageSmoothingEnabled = false;
  }

  function rects(path) {
    return path.split('M').filter(Boolean).map(part => part.match(/-?\d+/g).map(Number).slice(0, 4));
  }
  function sprite(ctx, s, x, y, u, { flip = false, tint = null, alpha = 1, recolor = {}, upTo = 99 } = {}) {
    ctx.globalAlpha = alpha;
    for (const [color, path] of s.layers) {
      ctx.fillStyle = recolor[color] || color || tint;
      for (const [rx, ry, w, h] of rects(path)) {
        if (rx >= upTo) continue;
        ctx.fillRect(x + (flip ? s.w - rx - w : rx) * u, y + ry * u, w * u, h * u);
      }
    }
    ctx.globalAlpha = 1;
  }
  function rows(ctx, art, x, y, u, { flip = false, swap = {}, asleep = false } = {}) {
    const width = art.rows[0].length;
    art.rows.forEach((row, j) => [...row].forEach((ink, i) => {
      if (ink === '.') return;
      ctx.fillStyle = INKS[swap[ink] || ink];
      ctx.fillRect(x + (flip ? width - 1 - i : i) * u, y + j * u, u, u);
    }));
    ctx.fillStyle = '#22263F';
    for (const [px, py] of art.pupils || []) ctx.fillRect(x + (flip ? width - 1 - px : px) * u, y + py * u, u, u);
  }

  function stars(ctx, count, seed) {
    const r = rand(seed);
    for (let n = 0; n < count; n++) {
      const x = Math.floor(r() * W), y = 60 + Math.floor(r() * (GROUND - 160)), big = r() < 0.3, glow = 0.35 + r() * 0.5;
      const light = amountAt(x, p => p.stars), local = x % PW;
      if (light < 0.05 || (y > 150 && y < 760 && local > 80 && local < 1250)) continue;
      if (big) sprite(ctx, SPRITES.star, x, y, 7, { alpha: (glow + 0.1) * light });
      else { ctx.globalAlpha = glow * light; ctx.fillStyle = '#E9E4F7'; ctx.fillRect(x, y, 7, 7); ctx.globalAlpha = 1; }
    }
  }

  function cloud(ctx, x, y, u) {
    const pick = part => css(colorAt(x + 5 * u, p => p.clouds[Math.min(p.clouds.length - 1, Math.floor(y / GROUND * p.clouds.length))][part]));
    ctx.fillStyle = pick(0);
    ctx.fillRect(x + 2 * u, y, 4 * u, u); ctx.fillRect(x + u, y + u, 7 * u, u);
    ctx.fillStyle = pick(1);
    ctx.fillRect(x, y + 2 * u, 10 * u, u);
  }

  /// The app's sun (SunArt): a round core with a rim, rays when high, flat
  /// bands across its lower half when it sets.
  function sun(ctx, cx, cy, r, u, { core, rim, ray }, { rays = false, stripes = false } = {}) {
    const x0 = Math.round(cx / u - r) * u, y0 = Math.round(cy / u - r) * u, size = r * 2;
    const dot = (i, j) => ctx.fillRect(x0 + i * u, y0 + j * u, u, u);
    for (let j = 0; j < size; j++) for (let i = 0; i < size; i++) {
      const d = Math.hypot(i + 0.5 - r, j + 0.5 - r);
      if (d > r - 0.15 || (stripes && j > r && (j - r) % 3 === 1 && j < size - 1)) continue;
      ctx.fillStyle = d > r - 1.2 ? rim : core; dot(i, j);
    }
    if (!rays) return;
    ctx.fillStyle = ray;
    const o = r - 1;
    for (const k of [1, 2]) for (const [i, j] of [[o, -1 - k], [o + 1, -1 - k], [o, size + k], [o + 1, size + k],
      [-1 - k, o], [-1 - k, o + 1], [size + k, o], [size + k, o + 1]]) dot(i, j);
    const diagonal = Math.round(r * 0.78);
    for (const [sx, sy] of [[-1, -1], [1, -1], [-1, 1], [1, 1]]) {
      const i = r + sx * (diagonal + 1) - (sx > 0 ? 1 : 0), j = r + sy * (diagonal + 1) - (sy > 0 ? 1 : 0);
      dot(i, j); dot(i + sx, j + sy);
    }
  }

  function ground(ctx, seed) {
    const r = rand(seed), u = 10, rowsDown = Math.ceil((PH - GROUND) / u), columns = W / u;
    const paint = (part, x, row, w, h, alpha = 1) => {
      ctx.globalAlpha = alpha;
      for (let i = 0; i < w; i++) {
        ctx.fillStyle = css(colorAt((x + i) * u, p => p.ground[part]));
        ctx.fillRect((x + i) * u, GROUND + row * u, u, h * u);
      }
      ctx.globalAlpha = 1;
    };
    paint('base', 0, 0, columns, rowsDown);
    let soil = 0, deep = 0;
    for (let x = 0; x < columns;) {
      const run = Math.min(columns - x, 3 + Math.floor(r() * 6));
      soil = Math.min(1, Math.max(-1, soil + Math.floor(r() * 3) - 1));
      deep = Math.min(1, Math.max(-1, deep + Math.floor(r() * 3) - 1));
      paint('soil', x, 8 + soil, run, rowsDown);
      paint('deep', x, 14 + deep, run, rowsDown);
      x += run;
    }
    for (let n = 0; n < columns; n++) {
      const x = Math.floor(r() * columns), row = 2 + Math.floor(r() * (rowsDown - 3)), kind = Math.floor(r() * 6);
      if (kind === 0) { paint('stones', x, row, 2, 1); paint('deep', x, row + 1, 2, 1, 0.7); }
      else if (kind < 3) paint('grass', x, row, 1 + Math.floor(r() * 3), 1);
      else paint('deep', x, row, 1 + Math.floor(r() * 2), 1, 0.7);
    }
    paint('grass', 0, 0, columns, 1);
    for (let x = 0; x < columns; x += 6 + Math.floor(r() * 26)) {
      const h = 1 + Math.floor(r() * 3);
      paint('grass', x, -h, 2 + Math.floor(r() * 7), h);
    }
  }

  function tree(ctx, trunkX, u, { flip = false } = {}) {
    const inks = [0, 1, 2, 3, 4, 5].map(i => css(colorAt(trunkX, p => p.tree[i])));
    for (const [i, j, ink] of TREE) {
      const x = flip ? trunkX - (i - TRUNK) * u : trunkX + (i - TRUNK) * u;
      ctx.fillStyle = inks[ink - 1];
      ctx.fillRect(x, GROUND + (j - 170) * u, u, u);
    }
  }

  return { N, W, sky, stars, cloud, sun, ground, tree, sprite, rows, ink: i => SKIES[phases[i]].ink };
}

// The home screen's tree, grown from the same lines: [column, row, ink].
const TRUNK = 9;
const TREE = (() => {
  const columns = 84, height = 180, cell = 3, left = -12, top = 280, mask = new Uint8Array(columns * height), out = [];
  const limbs = [
    [[4, 806, 9], [7, 760, 8], [9, 700, 7], [13, 620, 6], [17, 540, 5.2], [21, 460, 4.2], [28, 390, 3.2], [35, 336, 2]],
    [[-12, 800, 4], [4, 792, 5], [22, 798, 3.5], [30, 803, 2]],
    [[16, 546, 4], [60, 531, 3.4], [105, 522, 3], [160, 522, 2.6], [190, 512, 2], [212, 500, 1]],
    [[166, 520, 1.6], [176, 498, 1]], [[176, 517, 1.6], [192, 534, 1]],
    [[21, 456, 3], [58, 438, 2.4], [98, 427, 2], [136, 420, 1]], [[66, 435, 1.5], [80, 451, 1]],
    [[30, 374, 2], [58, 348, 1.6], [82, 330, 1]], [[25, 400, 1.8], [4, 378, 1]],
    [[12, 630, 2.2], [45, 614, 1.6], [70, 604, 1]], [[13, 588, 2.2], [-12, 572, 1.5]],
  ];
  const leaves = [[36, 322, 8, 5], [86, 326, 6.5, 4.5], [1, 372, 6, 4], [140, 417, 7, 4.4], [97, 419, 5, 3.2],
    [83, 455, 3.6, 2.6], [214, 497, 6.5, 4.2], [178, 493, 4.6, 3.2], [195, 538, 4, 2.8], [73, 601, 4.6, 3], [-6, 568, 5, 3.4]];
  const inside = (i, j) => i >= 0 && j >= 0 && i < columns && j < height;
  const filled = (i, j) => inside(i, j) && mask[j * columns + i] === 1;
  const dab = (x, y, thickness) => {
    const cx = (x - left) / cell, cy = (y - top) / cell, r = thickness / 2;
    const fill = (i, j) => { if (inside(i, j)) mask[j * columns + i] = 1; };
    fill(Math.floor(cx), Math.floor(cy));
    for (let j = Math.floor(cy - r); j <= Math.ceil(cy + r); j++) for (let i = Math.floor(cx - r); i <= Math.ceil(cx + r); i++)
      if ((i + 0.5 - cx) ** 2 + (j + 0.5 - cy) ** 2 <= r * r) fill(i, j);
  };
  for (const limb of limbs) for (let k = 0; k < limb.length - 1; k++) {
    const [a, b] = [limb[k], limb[k + 1]], steps = Math.max(1, Math.ceil(Math.hypot(b[0] - a[0], b[1] - a[1]) / 1.2));
    for (let s = 0; s <= steps; s++) dab(...[0, 1, 2].map(i => a[i] + (b[i] - a[i]) * s / steps));
  }
  const bark = rand(7);
  for (let j = 0; j < height; j++) for (let i = 0; i < columns; i++) if (filled(i, j)) {
    const shaded = !filled(i - 1, j) || !filled(i, j + 1), lit = !filled(i + 1, j) || !filled(i, j - 1);
    out.push([i, j, shaded && !lit ? 2 : lit && !shaded ? 3 : bark() < 0.05 ? 2 : 1]);
  }
  leaves.forEach(([cx, cy, rx, ry], index) => {
    const r = rand(100 + index * 17), reach = Math.ceil(rx + 3), rise = Math.ceil(ry + 3);
    const column = Math.round((cx - left) / cell) - reach, row = Math.round((cy - top) / cell) - rise;
    for (let j = -rise; j <= rise; j++) for (let i = -reach; i <= reach; i++) {
      const nx = (i + 0.5) / rx, ny = (j + 0.5) / ry, d = Math.hypot(nx, ny), jitter = r();
      if (!(d < 0.78 + jitter * 0.3 ? r() > 0.07 : d < 1.3 && r() < 0.1)) continue;
      out.push([column + i + reach, row + j + rise, ny > 0.3 + jitter * 0.3 ? 5 : nx * 0.55 - ny > 0.35 + jitter * 0.25 ? 6 : 4]);
    }
  });
  return out;
})();
