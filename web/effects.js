// Scenarios, native animations, color helpers and the software Live FX
// renderer, ported from LightsUI.swift.

export const SEGMENT_COUNT = 20;

// MARK: - Color helpers

export function hsvToRgb(hue, sat, value = 1) {
  const h = (((hue % 360) + 360) % 360) / 360;
  const s = Math.max(0, Math.min(100, sat)) / 100;
  const v = Math.max(0, Math.min(1, value));
  const i = Math.floor(h * 6);
  const f = h * 6 - i;
  const p = v * (1 - s);
  const q = v * (1 - f * s);
  const t = v * (1 - (1 - f) * s);
  let r, g, b;
  switch (i % 6) {
    case 0: [r, g, b] = [v, t, p]; break;
    case 1: [r, g, b] = [q, v, p]; break;
    case 2: [r, g, b] = [p, v, t]; break;
    case 3: [r, g, b] = [p, q, v]; break;
    case 4: [r, g, b] = [t, p, v]; break;
    default: [r, g, b] = [v, p, q];
  }
  return [Math.round(r * 255), Math.round(g * 255), Math.round(b * 255)];
}

export function hsvToCss(hue, sat, value = 1) {
  const [r, g, b] = hsvToRgb(hue, sat, value);
  return `rgb(${r}, ${g}, ${b})`;
}

export function hsvToHex(hue, sat, value = 1) {
  const [r, g, b] = hsvToRgb(hue, sat, value);
  return '#' + [r, g, b].map((x) => x.toString(16).padStart(2, '0')).join('');
}

export function hsvFromRgb(r, g, b) {
  const rf = r / 255, gf = g / 255, bf = b / 255;
  const mx = Math.max(rf, gf, bf), mn = Math.min(rf, gf, bf), d = mx - mn;
  let h = 0;
  if (d > 0) {
    if (mx === rf) h = ((gf - bf) / d) % 6;
    else if (mx === gf) h = (bf - rf) / d + 2;
    else h = (rf - gf) / d + 4;
    h *= 60;
    if (h < 0) h += 360;
  }
  const s = mx === 0 ? 0 : d / mx;
  return { hue: Math.round(h) % 360, sat: Math.round(s * 100), value: Math.round(mx * 100) };
}

export function hexToHsv(hex) {
  const m = /^#?([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i.exec(hex.trim());
  if (!m) return { hue: 0, sat: 100, value: 100 };
  return hsvFromRgb(parseInt(m[1], 16), parseInt(m[2], 16), parseInt(m[3], 16));
}

// MARK: - Presets (kept in sync with LightsUI.swift)

export const SWATCHES = [
  { id: 'Red', hue: 0, sat: 100 },
  { id: 'Orange', hue: 30, sat: 100 },
  { id: 'Yellow', hue: 55, sat: 100 },
  { id: 'Green', hue: 120, sat: 100 },
  { id: 'Cyan', hue: 185, sat: 100 },
  { id: 'Blue', hue: 215, sat: 100 },
  { id: 'Purple', hue: 275, sat: 100 },
  { id: 'Pink', hue: 325, sat: 100 },
  { id: 'Warm White', hue: 35, sat: 25 },
  { id: 'Cool White', hue: 205, sat: 8 },
];

function uniform(hue, sat) {
  return Array.from({ length: SEGMENT_COUNT }, () => ({ hue, sat, value: 100 }));
}

export const SCENARIOS = [
  {
    id: 'redgreen', name: 'Red & Green', emoji: '🎄', tint: 'rgb(242, 64, 64)', uniform: false,
    segments: Array.from({ length: SEGMENT_COUNT }, (_, i) => (i % 2 === 0 ? { hue: 0, sat: 100, value: 100 } : { hue: 120, sat: 100, value: 100 })),
  },
  {
    id: 'rainbow', name: 'Rainbow', emoji: '🌈', tint: 'rgb(191, 115, 255)', uniform: false,
    segments: Array.from({ length: SEGMENT_COUNT }, (_, i) => ({ hue: i * 18, sat: 100, value: 100 })),
  },
  { id: 'warm', name: 'Warm White', emoji: '☀️', tint: 'rgb(255, 184, 102)', uniform: true, segments: uniform(30, 20) },
  { id: 'cool', name: 'Cool White', emoji: '❄️', tint: 'rgb(166, 217, 255)', uniform: true, segments: uniform(205, 8) },
  {
    id: 'ocean', name: 'Ocean', emoji: '🌊', tint: 'rgb(51, 191, 255)', uniform: false,
    segments: Array.from({ length: SEGMENT_COUNT }, (_, i) => ({ hue: 185 + (i % 4) * 10, sat: 90, value: 100 })),
  },
  { id: 'candle', name: 'Candle', emoji: '🕯️', tint: 'rgb(255, 153, 51)', uniform: true, segments: uniform(25, 75) },
];

export const ANIMATIONS = [
  {
    id: 'xmas1', name: 'Christmas', emoji: '🎁', tint: 'rgb(242, 77, 77)',
    model: 3, modelExpand: 0, direction: 1, density: 100,
    colors: [{ hue: 0, sat: 100, value: 100 }, { hue: 51, sat: 100, value: 100 }, { hue: 119, sat: 100, value: 100 }, { hue: 205, sat: 100, value: 100 }, { hue: 266, sat: 100, value: 100 }],
  },
  {
    id: 'party', name: 'Party', emoji: '🎉', tint: 'rgb(255, 140, 51)',
    model: 3, modelExpand: 0, direction: 1, density: 100,
    colors: [{ hue: 24, sat: 100, value: 100 }, { hue: 60, sat: 100, value: 100 }, { hue: 180, sat: 100, value: 100 }, { hue: 217, sat: 100, value: 100 }, { hue: 300, sat: 100, value: 100 }],
  },
  {
    id: 'fireworks', name: 'Fireworks', emoji: '🎆', tint: 'rgb(255, 204, 77)',
    model: 16, modelExpand: 0, direction: 1, density: 100,
    colors: [{ hue: 0, sat: 100, value: 100 }, { hue: 60, sat: 100, value: 100 }, { hue: 120, sat: 100, value: 100 }, { hue: 180, sat: 100, value: 100 }, { hue: 296, sat: 100, value: 100 }, { hue: 0, sat: 0, value: 100 }],
  },
  {
    id: 'aurora', name: 'Northern Lights', emoji: '🌌', tint: 'rgb(77, 242, 153)',
    model: 2, modelExpand: 0, direction: 1, density: 100,
    colors: [{ hue: 225, sat: 100, value: 100 }, { hue: 191, sat: 100, value: 100 }, { hue: 143, sat: 100, value: 100 }],
  },
  {
    id: 'twinkle', name: 'Twinkle', emoji: '⭐', tint: 'rgb(242, 242, 255)',
    model: 12, modelExpand: 1, direction: 1, density: 100,
    colors: [{ hue: 0, sat: 0, value: 100 }, { hue: 0, sat: 0, value: 0 }, { hue: 0, sat: 0, value: 100 }, { hue: 0, sat: 0, value: 0 }, { hue: 0, sat: 0, value: 0 }],
  },
  {
    id: 'candycane', name: 'Candy Cane', emoji: '🍬', tint: 'rgb(255, 115, 115)',
    model: 6, modelExpand: 0, direction: 1, density: 100,
    colors: [{ hue: 0, sat: 100, value: 100 }, { hue: 60, sat: 100, value: 100 }, { hue: 0, sat: 100, value: 100 }, { hue: 60, sat: 100, value: 100 }, { hue: 0, sat: 100, value: 100 }, { hue: 60, sat: 100, value: 100 }, { hue: 0, sat: 100, value: 100 }, { hue: 60, sat: 100, value: 100 }],
  },
  {
    id: 'rainbowflow', name: 'Rainbow Flow', emoji: '💧', tint: 'rgb(140, 153, 255)',
    model: 5, modelExpand: 0, direction: 1, density: 100,
    colors: [{ hue: 0, sat: 100, value: 100 }, { hue: 60, sat: 100, value: 100 }, { hue: 120, sat: 100, value: 100 }, { hue: 180, sat: 100, value: 100 }, { hue: 240, sat: 100, value: 100 }, { hue: 300, sat: 100, value: 100 }],
  },
  {
    id: 'breathe', name: 'Breathe', emoji: '🫧', tint: 'rgb(115, 230, 179)',
    model: 9, modelExpand: 0, direction: 1, density: 100,
    colors: [{ hue: 136, sat: 100, value: 100 }, { hue: 175, sat: 100, value: 80 }, { hue: 61, sat: 96, value: 100 }],
  },
  {
    id: 'fireice', name: 'Fire & Ice', emoji: '🔥', tint: 'rgb(115, 191, 255)',
    model: 3, modelExpand: 0, direction: 1, density: 100,
    colors: [{ hue: 205, sat: 100, value: 100 }, { hue: 190, sat: 70, value: 100 }, { hue: 0, sat: 0, value: 100 }, { hue: 35, sat: 100, value: 100 }, { hue: 10, sat: 100, value: 100 }],
  },
  {
    id: 'sunset', name: 'Sunset', emoji: '🌇', tint: 'rgb(255, 115, 115)',
    model: 1, modelExpand: 0, direction: 1, density: 100,
    colors: [{ hue: 280, sat: 100, value: 100 }, { hue: 320, sat: 90, value: 100 }, { hue: 15, sat: 100, value: 100 }, { hue: 42, sat: 100, value: 100 }],
  },
  {
    id: 'galaxy', name: 'Galaxy', emoji: '🌠', tint: 'rgb(166, 128, 255)',
    model: 2, modelExpand: 0, direction: 1, density: 100,
    colors: [{ hue: 250, sat: 100, value: 100 }, { hue: 285, sat: 85, value: 100 }, { hue: 320, sat: 70, value: 100 }, { hue: 210, sat: 25, value: 100 }],
  },
  {
    id: 'snowfall', name: 'Snowfall', emoji: '🌨️', tint: 'rgb(179, 224, 255)',
    model: 12, modelExpand: 1, direction: 1, density: 100,
    colors: [{ hue: 210, sat: 20, value: 100 }, { hue: 0, sat: 0, value: 100 }, { hue: 0, sat: 0, value: 0 }, { hue: 210, sat: 20, value: 100 }, { hue: 0, sat: 0, value: 0 }, { hue: 0, sat: 0, value: 100 }, { hue: 0, sat: 0, value: 0 }],
  },
];

export const SOFTWARE_ANIMATIONS = [
  { id: 'rainbowwave', name: 'Rainbow Wave', emoji: '🌈', tint: 'rgb(191, 115, 255)' },
  { id: 'comet', name: 'Comet', emoji: '☄️', tint: 'rgb(102, 217, 255)' },
  { id: 'knight', name: 'Knight Rider', emoji: '⚡', tint: 'rgb(255, 64, 51)' },
  { id: 'police', name: 'Police', emoji: '🚨', tint: 'rgb(242, 77, 89)' },
  { id: 'twinkle', name: 'Twinkle', emoji: '✨', tint: 'rgb(255, 230, 128)' },
  { id: 'fire', name: 'Fire', emoji: '🔥', tint: 'rgb(255, 140, 38)' },
  { id: 'plasma', name: 'Plasma', emoji: '🌀', tint: 'rgb(217, 115, 255)' },
  { id: 'chase', name: 'Theater Chase', emoji: '🎭', tint: 'rgb(77, 230, 140)' },
];

// MARK: - Live FX renderer

/** Deterministic pseudo-random 0..<1, bit-identical to the Swift hash01. */
export function hash01(a, b) {
  const MASK = (1n << 64n) - 1n;
  let x = (BigInt(a) * 374761393n + BigInt(b) * 668265263n) & MASK;
  x = ((x ^ (x >> 13n)) * 1274126177n) & MASK;
  x = (x ^ (x >> 16n)) & MASK;
  return Number(x % 100003n) / 100003;
}

/** One frame of a software animation. `phase` loops 0..<1. */
export function renderSoftwareAnimation(id, phase, count = SEGMENT_COUNT) {
  const n = Math.max(1, count);
  const p = phase - Math.floor(phase);
  const seg = (hue, sat, value) => ({ hue, sat, value });
  switch (id) {
    case 'rainbowwave':
      return Array.from({ length: n }, (_, i) => {
        const h = (i / n) * 360 + p * 360;
        const hq = ((Math.round(h / 30) * 30) % 360 + 360) % 360;
        return seg(hq, 100, 100);
      });

    case 'comet': {
      const head = p * n;
      const tailLen = n * 0.55;
      const hues = [0, 215, 210, 205, 200, 195];
      const sats = [100, 100, 100, 100, 95, 80];
      const vals = [0, 12, 30, 50, 70, 90];
      return Array.from({ length: n }, (_, i) => {
        let d = head - i;
        d -= Math.floor(d / n) * n;
        if (d < 0.8) return seg(200, 10, 100);
        if (d < tailLen) {
          const f = 1 - d / tailLen;
          const k = Math.max(1, Math.min(5, Math.ceil(f * 5)));
          return seg(hues[k], sats[k], vals[k]);
        }
        return seg(215, 100, 4);
      });
    }

    case 'knight': {
      const span = n - 1;
      const q = p * 2;
      const tri = q - Math.floor(q / 2) * 2;
      const pos = tri <= 1 ? tri : 2 - tri;
      const head = span * pos;
      return Array.from({ length: n }, (_, i) => {
        const d = Math.abs(i - head);
        if (d < 0.55) return seg(0, 25, 100);
        if (d < 1.5) return seg(0, 100, 85);
        if (d < 2.3) return seg(0, 100, 55);
        if (d < 3.1) return seg(0, 100, 25);
        return seg(0, 0, 0);
      });
    }

    case 'police': {
      const blue = 240;
      const q = Math.floor(p * 48);
      const blueSide = q % 4 >= 2;
      const bright = q % 2 === 0;
      return Array.from({ length: n }, (_, i) => {
        const left = i < Math.floor(n / 2);
        if (blueSide) {
          if (left) return seg(0, 0, 0);
          return seg(blue, 100, bright ? 100 : 22);
        }
        if (left) return seg(0, 100, bright ? 100 : 22);
        return seg(0, 0, 0);
      });
    }

    case 'twinkle': {
      const beat = Math.floor(p * 16);
      const hues = [0, 205, 45, 190];
      const sats = [0, 18, 55, 60];
      const levels = [55, 78, 100];
      const base = seg(215, 100, 5);
      return Array.from({ length: n }, (_, i) => {
        const r = hash01(beat, i);
        if (r < 0.26) {
          const pick = Math.floor(hash01(beat + 5, i) * 4) % 4;
          const lvl = Math.floor(hash01(beat + 17, i) * 3) % 3;
          return seg(hues[pick], sats[pick], levels[lvl]);
        }
        return base;
      });
    }

    case 'fire':
      return Array.from({ length: n }, (_, i) => {
        const offset = hash01(900 + i, 31);
        const u = p * 12 + offset;
        const step = Math.floor(u);
        const r = hash01(step, i * 7 + 3);
        const warmth = hash01(step + 13, i * 5 + 1);
        const v = 14 + Math.round(r * 86);
        const hue = 4 + Math.round(warmth * 26);
        return seg(hue, 100, v);
      });

    case 'plasma':
      return Array.from({ length: n }, (_, i) => {
        const x = i / n;
        const a = Math.sin((x * 1.0 + p) * 2 * Math.PI);
        const b = Math.sin((x * 2.0 - p) * 2 * Math.PI + 1.0);
        const raw = 215 + 70 * a + 35 * b;
        const hq = ((Math.round(raw / 30) * 30) % 360 + 360) % 360;
        const wave = 0.5 + 0.5 * Math.sin((x * 1.5 + p * 2) * 2 * Math.PI);
        const v = wave < 0.33 ? 52 : wave < 0.66 ? 74 : 95;
        return seg(hq, 100, v);
      });

    case 'chase': {
      const palette = [0, 55, 120, 185, 240, 300];
      const step = Math.floor(p * 24);
      const hue = palette[Math.floor(step / 4) % palette.length];
      return Array.from({ length: n }, (_, i) => {
        if ((i + step) % 3 === 0) return seg(hue, 100, 100);
        return seg(hue, 100, 6);
      });
    }

    default:
      return uniform(0, 100);
  }
}

/** Effective color of one LED after master brightness scaling. */
export function effectiveLiveColor(segColor, brightness) {
  const v = Math.max(0, Math.min(100, segColor.value === undefined ? 100 : segColor.value));
  const bri = Math.max(1, Math.min(100, brightness));
  const scaled = v === 0 ? 0 : Math.max(1, Math.min(100, Math.floor((bri * v + 50) / 100)));
  if (scaled === 0) return { hue: 0, sat: 0, val: 0 };
  return {
    hue: ((segColor.hue % 360) + 360) % 360,
    sat: Math.max(0, Math.min(100, segColor.sat)),
    val: scaled,
  };
}

/**
 * Computes the E1 0D paint commands needed to move `painted` (array of 20
 * colors, entries may be null) to `frameSegs` at the given brightness.
 * Returns { groups, painted }. `groups` entries: { hue, sat, val, mask, indices }.
 */
export function planLivePaint(frameSegs, brightness, painted, budget = 12) {
  const n = frameSegs.length;
  const maskBytes = Math.ceil(n / 8);
  const order = [];
  const groups = new Map();
  for (let i = 0; i < n; i++) {
    const target = effectiveLiveColor(frameSegs[i], brightness);
    const prev = painted[i];
    if (prev && prev.hue === target.hue && prev.sat === target.sat && prev.val === target.val) continue;
    const key = `${target.hue},${target.sat},${target.val}`;
    if (!groups.has(key)) {
      groups.set(key, {
        hue: target.hue, sat: target.sat, val: target.val,
        mask: new Array(maskBytes).fill(0), indices: [],
      });
      order.push(key);
    }
    const g = groups.get(key);
    g.mask[Math.floor(i / 8)] |= 1 << (7 - (i % 8));
    g.indices.push(i);
  }
  const sent = [];
  for (const key of order) {
    if (sent.length >= budget) break;
    sent.push(groups.get(key));
  }
  const nextPainted = painted.slice();
  for (const g of sent) {
    for (const i of g.indices) nextPainted[i] = { hue: g.hue, sat: g.sat, val: g.val };
  }
  return { groups: sent, pending: order.length - sent.length, painted: nextPainted };
}
