// IOTBT segment-light protocol (verified on IOTBT3FA, product 173, 20 LEDs).
// Every payload is wrapped in: 00 <seq> 80 00 <len BE16> <len+1> 0A <payload>

export const FRAME_FAMILY = 0x0a;
export const STATE_QUERY = [0xea, 0x81, 0x8a, 0x8b];

function clamp(v, lo, hi) {
  return Math.max(lo, Math.min(hi, v));
}

export function buildFrame(payload, seq) {
  const len = payload.length;
  const out = new Uint8Array(8 + len);
  out[0] = 0x00;
  out[1] = seq & 0xff;
  out[2] = 0x80;
  out[3] = 0x00;
  out[4] = (len >> 8) & 0xff;
  out[5] = len & 0xff;
  out[6] = (len + 1) & 0xff;
  out[7] = FRAME_FAMILY;
  out.set(payload, 8);
  return out;
}

/** Returns the inner payload of a wrapped notification, or null if malformed. */
export function unwrapFrame(data) {
  const b = data instanceof Uint8Array ? data : new Uint8Array(data);
  if (b.length < 8 || b[2] !== 0x80 || b[3] !== 0x00) return null;
  const payloadLen = b[6] - 1;
  if (payloadLen < 0 || b.length < 8 + payloadLen) return null;
  return b.subarray(8, 8 + payloadLen);
}

/** Decodes an EA 81 state reply. */
export function parseState(inner) {
  if (!inner || inner.length < 20 || inner[0] !== 0xea || inner[1] !== 0x81) return null;
  const packed = (inner[11] << 8) | inner[12];
  return {
    on: inner[6] === 0x23,
    mode: inner[7],
    sub: inner[8],
    speed: inner[9],
    hue: packed >> 7,
    sat: packed & 0x7f,
    bri: inner[13],
    leds: inner[18],
  };
}

function checksum(bytes) {
  let sum = 0;
  for (const b of bytes) sum = (sum + b) & 0xff;
  return sum;
}

export function powerPayload(on) {
  const p = [0x3b, on ? 0x23 : 0x24, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
  p.push(checksum(p));
  return p;
}

export function whitePayload(brightness) {
  const p = [0x3b, 0xb1, 0x00, 0x00, 0x00, 0x00, clamp(Math.round(brightness), 0, 100), 0x00, 0x00, 0x1e, 0x00, 0x00];
  p.push(checksum(p));
  return p;
}

/** E1 03 per-segment color/pattern frame. */
export function segmentPayload(segments, brightness) {
  const n = segments.length;
  const bri = clamp(Math.round(brightness), 1, 100);
  const out = [0xe1, 0x03, 0x00, n & 0xff, 0x00, 0x00, n & 0xff];
  for (const s of segments) {
    const h = ((s.hue % 360) + 360) % 360;
    const sat = clamp(s.sat, 0, 100);
    const packed = (h << 7) | sat;
    const v = clamp(s.value === undefined ? 100 : s.value, 0, 100);
    const scaled = v === 0 ? 0 : clamp(Math.floor((bri * v + 50) / 100), 1, 100);
    out.push(0xa1, (packed >> 8) & 0xff, packed & 0xff, scaled);
  }
  return out;
}

export function uniformSegments(hue, sat, count = 20, value = 100) {
  return Array.from({ length: count }, () => ({ hue, sat, value }));
}

/** E1 04 dark pixel frame ("Scribble") that clears the strip and enters pixel mode. */
export function pixelBasePayload(count = 20) {
  const n = clamp(count, 1, 255);
  const out = [0xe1, 0x04, 0x00, 0x00, 0x01, 0x50, 0x32, 0x00, n];
  for (let i = 0; i < n; i++) out.push(0x00, 0x00, 0x00, 0x00, 0x64);
  return out;
}

/** E1 0D live-brush command: paint the masked LEDs one color. */
export function paintPointsPayload(hue, sat, val, mask) {
  const h = ((hue % 360) + 360) % 360;
  const s = clamp(Math.round(sat), 0, 100);
  const v = clamp(Math.round(val), 0, 100);
  const packed = (h << 7) | s;
  return [
    0xe1, 0x0d, 0x00, 0x01, 0x50, 0x32, 0x00,
    (packed >> 8) & 0xff, packed & 0xff, v, 0x64,
    ...mask,
  ];
}

/** E1 01 native lamp animation. */
export function animationPayload(anim, brightness, speed) {
  const bri = clamp(Math.round(brightness), 1, 100);
  const spd = clamp(Math.round(speed), 1, 100);
  const out = [
    0xe1, 0x01, 0x00, bri,
    anim.model & 0xff, anim.modelExpand & 0xff,
    anim.direction & 0xff, anim.density & 0xff,
    spd, 0x00,
    0xa1, 0x00, 0x00, 0x00,
    anim.colors.length,
  ];
  for (const c of anim.colors) {
    const h = clamp(c.hue, 0, 359);
    const s = clamp(c.sat, 0, 100);
    const v = clamp(c.value, 0, 100);
    const packed = (h << 7) | s;
    out.push(0xa1, (packed >> 8) & 0xff, packed & 0xff, v);
  }
  return out;
}
