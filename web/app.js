import {
  STATE_QUERY,
  buildFrame,
  unwrapFrame,
  parseState,
  powerPayload,
  segmentPayload,
  uniformSegments,
  pixelBasePayload,
  paintPointsPayload,
  animationPayload,
} from './protocol.js';
import {
  SEGMENT_COUNT,
  SCENARIOS,
  ANIMATIONS,
  SOFTWARE_ANIMATIONS,
  hsvToHex,
  hexToHsv,
  renderSoftwareAnimation,
  planLivePaint,
} from './effects.js';

const SERVICE_UUID = '0000ffff-0000-1000-8000-00805f9b34fb';
const WRITE_UUID = '0000ff01-0000-1000-8000-00805f9b34fb';
const NOTIFY_UUID = '0000ff02-0000-1000-8000-00805f9b34fb';
const TARGET_NAME = 'IOTBT3FA';
const LIVE_TICK_MS = 50;          // 20 fps live point painting
const LIVE_BASE_DELAY_MS = 280;   // wait for the E1 04 base frame to apply
const LIVE_CMD_BUDGET = 12;       // max E1 0D commands per frame
const LIVE_MAX_QUEUE = 24;        // pause painting if the GATT queue backs up
const SYNC_INTERVAL_MS = 2500;

// MARK: - State

const state = {
  status: 'disconnected', // disconnected | connecting | connected | unsupported
  isOn: false,
  brightness: 50,
  speed: 80,
  pickerHue: 0,
  pickerSat: 100,
  pickerValue: 100,
  pickerHex: '#ff0000',
  activeScenario: null,
  activeSwatch: null,
  activeAnimation: null,
  activeSoftwareAnimation: null,
  segments: uniformSegments(0, 100, SEGMENT_COUNT),
};

let hasSavedBrightness = false;
{
  const b = Number(localStorage.getItem('lights.brightness'));
  if (Number.isFinite(b) && b >= 1 && b <= 100) {
    state.brightness = b;
    hasSavedBrightness = true;
  }
  const s = Number(localStorage.getItem('lights.speed'));
  if (Number.isFinite(s) && s >= 1 && s <= 100) state.speed = s;
}

const COLORS_KEY = 'lights.colors';
const MAX_SAVED_COLORS = 24;
let savedColors = [];
try {
  const raw = JSON.parse(localStorage.getItem(COLORS_KEY) || '[]');
  if (Array.isArray(raw)) {
    savedColors = raw
      .filter((c) => typeof c === 'string' && /^#[0-9a-f]{6}$/i.test(c))
      .map((c) => c.toLowerCase());
  }
} catch (_) { /* ignore corrupt storage */ }
let colorEditMode = false;

function persistColors() {
  localStorage.setItem(COLORS_KEY, JSON.stringify(savedColors));
}

let effectTab = 0;
let lastSliderTouch = 0;
let actionGeneration = 0;

// BLE state
let device = null;
let writeChar = null;
let notifyChar = null;
let connecting = false;
let seq = 0;
let initialSyncDone = false;
let suppressUntil = 0;
let lastEffectTX = 0;

let txQueue = [];
let txBusy = false;

let reconnectTimer = null;
let syncTimer = null;
let verifyTimer = null;
let trailingEffectTimer = null;

// Live FX state
let liveTimer = null;
let liveBaseTimer = null;
let liveGeneration = 0;
let livePhase = 0;
let liveTickCount = 0;
let liveFramesSent = 0;
let liveCommandsSent = 0;
let liveSessionActive = false;
let paintedLEDs = Array(SEGMENT_COUNT).fill(null);

// DOM references
const $ = (id) => document.getElementById(id);
const els = {};
const scenarioButtons = new Map();
const animationButtons = new Map();
const softwareButtons = new Map();

// MARK: - Helpers

function clamp(v, lo, hi) {
  return Math.max(lo, Math.min(hi, v));
}

function currentBrightness() {
  return clamp(Math.round(state.brightness), 1, 100);
}

function currentSpeed() {
  return clamp(Math.round(state.speed), 1, 100);
}

function hex2(n) {
  return n.toString(16).padStart(2, '0');
}

const logLines = [];
function log(msg) {
  const now = new Date();
  const t = `${String(now.getHours()).padStart(2, '0')}:${String(now.getMinutes()).padStart(2, '0')}:${String(now.getSeconds()).padStart(2, '0')}.${String(now.getMilliseconds()).padStart(3, '0')}`;
  const line = `${t} ${msg}`;
  console.log(line);
  logLines.push(line);
  if (logLines.length > 250) logLines.shift();
  if (els.log) {
    els.log.textContent = logLines.join('\n');
    els.log.scrollTop = els.log.scrollHeight;
  }
}

let bannerTimer = null;
function showBanner(text, ms = 0) {
  if (!els.banner) return;
  els.banner.textContent = text;
  els.banner.classList.remove('hidden');
  clearTimeout(bannerTimer);
  if (ms > 0) bannerTimer = setTimeout(() => els.banner.classList.add('hidden'), ms);
}

// MARK: - GATT write queue

function enqueueFrame(payload, { withResponse = false } = {}) {
  const frame = buildFrame(payload, seq);
  seq = (seq + 1) & 0xff;
  txQueue.push({ frame, withResponse });
  pumpTx();
}

async function writeItem(item) {
  if (item.withResponse || typeof writeChar.writeValueWithoutResponse !== 'function') {
    await writeChar.writeValueWithResponse(item.frame);
    return;
  }
  try {
    await writeChar.writeValueWithoutResponse(item.frame);
  } catch (err) {
    // Some stacks reject frames larger than the negotiated MTU; retry as a long write.
    await writeChar.writeValueWithResponse(item.frame);
  }
}

async function pumpTx() {
  if (txBusy) return;
  txBusy = true;
  try {
    while (txQueue.length > 0) {
      const item = txQueue.shift();
      if (!writeChar || state.status !== 'connected') continue;
      try {
        await writeItem(item);
      } catch (err) {
        log('TX error: ' + (err && err.message ? err.message : String(err)));
      }
    }
  } finally {
    txBusy = false;
    if (txQueue.length > 0 && writeChar && state.status === 'connected') pumpTx();
  }
}

// MARK: - Protocol actions

function sendStateQuery() {
  if (state.status !== 'connected' || !writeChar) return;
  enqueueFrame(STATE_QUERY);
}

function scheduleVerify() {
  clearTimeout(verifyTimer);
  verifyTimer = setTimeout(() => {
    if (state.status === 'connected') sendStateQuery();
  }, 700);
}

function sendCommand(payload, label) {
  if (state.status !== 'connected' || !writeChar) return;
  suppressUntil = Date.now() + 450;
  enqueueFrame(payload);
  log(`TX ${label} len=${payload.length}`);
  scheduleVerify();
}

function throttledEffectSend() {
  if (!state.isOn || state.status !== 'connected') return;
  const now = Date.now();
  if (now - lastEffectTX >= 80) {
    clearTimeout(trailingEffectTimer);
    lastEffectTX = now;
    sendCurrentEffect();
  } else {
    clearTimeout(trailingEffectTimer);
    trailingEffectTimer = setTimeout(() => {
      trailingEffectTimer = null;
      if (!state.isOn || state.status !== 'connected') return;
      lastEffectTX = Date.now();
      sendCurrentEffect();
    }, 90);
  }
}

function sendNow() {
  clearTimeout(trailingEffectTimer);
  trailingEffectTimer = null;
  lastEffectTX = Date.now();
  sendCurrentEffect();
}

function sendCurrentEffect() {
  if (state.status !== 'connected' || !state.isOn) return;
  if (state.activeSoftwareAnimation) {
    const animId = state.activeSoftwareAnimation;
    if (!liveSessionActive) {
      beginLiveSession(animId);
      return;
    }
    if (!liveTimer) {
      // Power-on resume: repaint every LED in case the lamp cleared its buffer.
      paintedLEDs = Array(SEGMENT_COUNT).fill(null);
      startLiveTimer();
      liveTick();
    }
    return;
  }
  if (state.activeAnimation) {
    const anim = ANIMATIONS.find((a) => a.id === state.activeAnimation);
    if (anim) {
      sendCommand(
        animationPayload(anim, currentBrightness(), currentSpeed()),
        `anim(${anim.name} bri=${currentBrightness()} spd=${currentSpeed()})`,
      );
    }
    return;
  }
  sendCommand(
    segmentPayload(state.segments, currentBrightness()),
    `pattern(${state.segments.length}seg bri=${currentBrightness()})`,
  );
}

// MARK: - Live FX (E1 04 base + E1 0D point painting at 20 fps)

function cancelLiveStart() {
  clearTimeout(liveBaseTimer);
  liveBaseTimer = null;
  liveGeneration++;
}

function stopLiveTimer() {
  if (liveTimer !== null) {
    clearInterval(liveTimer);
    liveTimer = null;
  }
}

function clearSoftwareAnimation() {
  cancelLiveStart();
  stopLiveTimer();
  state.activeSoftwareAnimation = null;
  liveSessionActive = false;
  livePhase = 0;
  liveTickCount = 0;
  liveFramesSent = 0;
  liveCommandsSent = 0;
  paintedLEDs = Array(SEGMENT_COUNT).fill(null);
}

function applySoftwareAnimation(anim) {
  if (state.status !== 'connected') return;
  clearSoftwareAnimation();
  clearTimeout(trailingEffectTimer);
  clearTimeout(verifyTimer);
  state.activeSoftwareAnimation = anim.id;
  state.activeAnimation = null;
  state.activeScenario = null;
  state.activeSwatch = null;
  render();

  const gen = ++actionGeneration;
  const animId = anim.id;
  if (!state.isOn) {
    state.isOn = true;
    sendCommand(powerPayload(true), 'power-on');
    render();
    setTimeout(() => {
      if (gen !== actionGeneration || !state.isOn || state.status !== 'connected') return;
      if (state.activeSoftwareAnimation !== animId) return;
      beginLiveSession(animId);
    }, 90);
  } else {
    beginLiveSession(animId);
  }
}

function beginLiveSession(animId) {
  if (state.status !== 'connected' || !state.isOn || state.activeSoftwareAnimation !== animId || !writeChar) return;
  cancelLiveStart();
  stopLiveTimer();
  const base = pixelBasePayload(SEGMENT_COUNT);
  suppressUntil = Date.now() + 800;
  enqueueFrame(base);
  log(`TX live-base(${animId}) len=${base.length}`);
  paintedLEDs = Array.from({ length: SEGMENT_COUNT }, () => ({ hue: 0, sat: 0, val: 0 }));
  liveSessionActive = true;

  const gen = liveGeneration;
  liveBaseTimer = setTimeout(() => {
    liveBaseTimer = null;
    if (gen !== liveGeneration || state.status !== 'connected' || !state.isOn) return;
    if (state.activeSoftwareAnimation !== animId || !liveSessionActive) return;
    startLiveTimer();
    liveTick();
  }, LIVE_BASE_DELAY_MS);
}

function startLiveTimer() {
  stopLiveTimer();
  liveTimer = setInterval(liveTick, LIVE_TICK_MS);
}

function liveTick() {
  if (state.status !== 'connected' || !state.isOn || !state.activeSoftwareAnimation) return;
  if (!liveSessionActive) return;
  if (txQueue.length > LIVE_MAX_QUEUE) return; // wait for the link to catch up
  livePhase += 0.006 + 0.020 * (currentSpeed() / 100.0);
  if (livePhase >= 1.0) livePhase -= Math.floor(livePhase);
  liveTickCount++;
  sendLiveFrame();
}

function sendLiveFrame() {
  const sw = SOFTWARE_ANIMATIONS.find((a) => a.id === state.activeSoftwareAnimation);
  if (!sw) return;
  const frameSegs = renderSoftwareAnimation(sw.id, livePhase, SEGMENT_COUNT);
  const bri = currentBrightness();
  const plan = planLivePaint(frameSegs, bri, paintedLEDs, LIVE_CMD_BUDGET);
  paintedLEDs = plan.painted;
  for (const g of plan.groups) {
    suppressUntil = Date.now() + 600;
    enqueueFrame(paintPointsPayload(g.hue, g.sat, g.val, g.mask));
    liveCommandsSent++;
  }
  liveFramesSent++;
  if (liveFramesSent === 1 || liveFramesSent % 40 === 0) {
    const changed = plan.groups.length + plan.pending;
    log(`TX live(${sw.name} frame=${liveTickCount} bri=${bri} spd=${currentSpeed()} cmds=${plan.groups.length}/${changed} total=${liveCommandsSent})`);
  }
}

// MARK: - User actions

function togglePower() {
  if (state.status !== 'connected') return;
  actionGeneration++;
  if (state.isOn) {
    state.isOn = false;
    clearTimeout(trailingEffectTimer);
    trailingEffectTimer = null;
    stopLiveTimer();
    sendCommand(powerPayload(false), 'power-off');
    render();
  } else {
    state.isOn = true;
    sendCommand(powerPayload(true), 'power-on');
    render();
    const gen = actionGeneration;
    setTimeout(() => {
      if (gen !== actionGeneration || !state.isOn || state.status !== 'connected') return;
      sendNow();
    }, 90);
  }
}

function setBrightness(value, fromUser = false) {
  state.brightness = clamp(Number(value), 1, 100);
  hasSavedBrightness = true;
  localStorage.setItem('lights.brightness', String(state.brightness));
  if (els.brightnessValue) els.brightnessValue.textContent = `${Math.round(state.brightness)}%`;
  if (els.brightness && Number(els.brightness.value) !== Math.round(state.brightness)) {
    els.brightness.value = String(Math.round(state.brightness));
  }
  if (!fromUser) return;
  if (state.activeSoftwareAnimation) return; // next frame picks up the new level
  if (state.isOn && state.status === 'connected') throttledEffectSend();
}

function setSpeed(value) {
  state.speed = clamp(Number(value), 1, 100);
  localStorage.setItem('lights.speed', String(state.speed));
  if (els.speedValue) els.speedValue.textContent = `${Math.round(state.speed)}%`;
  if (els.speed && Number(els.speed.value) !== Math.round(state.speed)) {
    els.speed.value = String(Math.round(state.speed));
  }
  if (state.activeSoftwareAnimation) return; // next frame picks up the new pace
  if (state.activeAnimation && state.isOn && state.status === 'connected') throttledEffectSend();
}

function powerOnThenSend() {
  const gen = ++actionGeneration;
  if (!state.isOn) {
    state.isOn = true;
    sendCommand(powerPayload(true), 'power-on');
    render();
    setTimeout(() => {
      if (gen !== actionGeneration || !state.isOn || state.status !== 'connected') return;
      sendNow();
    }, 90);
  } else {
    sendNow();
  }
}

function normalizeHex(hex) {
  const m = /^#?([0-9a-f]{6}|[0-9a-f]{3})$/i.exec(String(hex || '').trim());
  if (!m) return null;
  let h = m[1].toLowerCase();
  if (h.length === 3) h = h[0] + h[0] + h[1] + h[1] + h[2] + h[2];
  return '#' + h;
}

function matchSavedColor(hue, sat) {
  for (const hex of savedColors) {
    const hs = hexToHsv(hex);
    let dh = Math.abs(hs.hue - hue);
    dh = Math.min(dh, 360 - dh);
    if (dh <= 3 && Math.abs(hs.sat - sat) <= 3) return hex;
  }
  return null;
}

function applySavedColor(hex) {
  if (state.status !== 'connected') return;
  clearSoftwareAnimation();
  const hs = hexToHsv(hex);
  state.activeSwatch = hex;
  state.activeScenario = null;
  state.activeAnimation = null;
  state.segments = uniformSegments(hs.hue, hs.sat, SEGMENT_COUNT, hs.value);
  state.pickerHue = hs.hue;
  state.pickerSat = hs.sat;
  state.pickerValue = hs.value;
  state.pickerHex = hex;
  render();
  powerOnThenSend();
}

function saveCurrentColor() {
  const hex = state.pickerHex;
  if (savedColors.includes(hex)) return;
  if (savedColors.length >= MAX_SAVED_COLORS) {
    showBanner(`You can save up to ${MAX_SAVED_COLORS} colors.`, 2500);
    return;
  }
  savedColors.push(hex);
  persistColors();
  if (state.activeScenario === null && state.activeAnimation === null && state.activeSoftwareAnimation === null) {
    state.activeSwatch = hex;
  }
  log('saved color ' + hex);
  render();
}

function removeSavedColor(hex) {
  savedColors = savedColors.filter((c) => c !== hex);
  if (state.activeSwatch === hex) state.activeSwatch = null;
  if (savedColors.length === 0) colorEditMode = false;
  persistColors();
  render();
}

function applyScenario(sc) {
  if (state.status !== 'connected') return;
  clearSoftwareAnimation();
  state.segments = sc.segments;
  state.activeScenario = sc.id;
  state.activeSwatch = null;
  state.activeAnimation = null;
  if (sc.uniform && sc.segments.length) {
    state.pickerHue = sc.segments[0].hue;
    state.pickerSat = sc.segments[0].sat;
    state.pickerValue = sc.segments[0].value === undefined ? 100 : sc.segments[0].value;
    state.pickerHex = hsvToHex(state.pickerHue, state.pickerSat, state.pickerValue / 100);
  }
  render();
  powerOnThenSend();
}

function applyAnimation(anim) {
  if (state.status !== 'connected') return;
  clearSoftwareAnimation();
  state.activeAnimation = anim.id;
  state.activeScenario = null;
  state.activeSwatch = null;
  render();
  powerOnThenSend();
}

function setColorFromPicker(hex) {
  clearSoftwareAnimation();
  const norm = normalizeHex(hex) || '#ff0000';
  const hs = hexToHsv(norm);
  state.pickerHue = hs.hue;
  state.pickerSat = hs.sat;
  state.pickerValue = hs.value;
  state.pickerHex = norm;
  state.activeScenario = null;
  state.activeAnimation = null;
  state.activeSwatch = savedColors.includes(norm) ? norm : null;
  state.segments = uniformSegments(hs.hue, hs.sat, SEGMENT_COUNT, hs.value);
  render();
  if (state.isOn && state.status === 'connected') throttledEffectSend();
}

// MARK: - BLE connection

function setStatus(status) {
  state.status = status;
  render();
}

function attachDevice(d) {
  if (device && device !== d) {
    device.removeEventListener('gattserverdisconnected', onDisconnected);
    try { if (device.gatt.connected) device.gatt.disconnect(); } catch (_) { /* ignore */ }
  }
  device = d;
  device.addEventListener('gattserverdisconnected', onDisconnected);
  try { if (device.id) localStorage.setItem('lights.deviceId', device.id); } catch (_) { /* ignore */ }
}

let tapArmed = false;
function onFirstTap() {
  disarmTapToConnect();
  if (state.status === 'connected' || connecting || !navigator.bluetooth) return;
  connectClick();
}
function armTapToConnect() {
  if (tapArmed || state.status === 'connected' || connecting) return;
  tapArmed = true;
  document.addEventListener('pointerdown', onFirstTap, true);
  document.addEventListener('keydown', onFirstTap, true);
}
function disarmTapToConnect() {
  if (!tapArmed) return;
  tapArmed = false;
  document.removeEventListener('pointerdown', onFirstTap, true);
  document.removeEventListener('keydown', onFirstTap, true);
}

async function connectClick() {
  disarmTapToConnect();
  if (state.status === 'unsupported' || connecting) return;
  if (!navigator.bluetooth) {
    setStatus('unsupported');
    showBanner('Web Bluetooth is not available in this browser. Open this page in Chrome on Android (or Bluefy on iPhone).');
    return;
  }
  connecting = true;
  setStatus('connecting');
  let d;
  try {
    d = await navigator.bluetooth.requestDevice({
      filters: [{ name: TARGET_NAME }, { services: [SERVICE_UUID] }],
      optionalServices: [SERVICE_UUID],
    });
  } catch (err) {
    connecting = false;
    log('Connect: ' + (err && err.message ? err.message : String(err)));
    setStatus(device && device.gatt && device.gatt.connected ? 'connected' : 'disconnected');
    return;
  }
  attachDevice(d);
  await connectDevice();
}

async function setupAutoConnect() {
  if (!('bluetooth' in navigator)) {
    state.status = 'unsupported';
    showBanner('Web Bluetooth is not available in this browser. Open this page in Chrome on Android (or Bluefy on iPhone).');
    render();
    return;
  }
  // Reconnect silently to a device this origin was already allowed to use.
  if (typeof navigator.bluetooth.getDevices === 'function') {
    try {
      const devices = await navigator.bluetooth.getDevices();
      if (state.status !== 'connected' && !connecting && !device) {
        let savedId = null;
        try { savedId = localStorage.getItem('lights.deviceId'); } catch (_) { /* ignore */ }
        const match = devices.find((d) => savedId && d.id === savedId)
          || devices.find((d) => d.name === TARGET_NAME)
          || devices.find((d) => (d.name || '').toUpperCase().startsWith('IOTBT'))
          || (devices.length === 1 ? devices[0] : null);
        if (match) {
          log('auto-connect ' + (match.name || match.id));
          attachDevice(match);
          connectDevice();
          return;
        }
      }
    } catch (err) {
      log('getDevices: ' + (err && err.message ? err.message : String(err)));
    }
  }
  // First visit needs one tap (browsers require a gesture for the device chooser).
  if (state.status !== 'connected' && !connecting && !device) armTapToConnect();
}

async function connectDevice() {
  if (!device) return;
  connecting = true;
  setStatus('connecting');
  try {
    if (!device.gatt.connected) await device.gatt.connect();
    const service = await device.gatt.getPrimaryService(SERVICE_UUID);
    writeChar = await service.getCharacteristic(WRITE_UUID);
    notifyChar = await service.getCharacteristic(NOTIFY_UUID);
    await notifyChar.startNotifications();
    notifyChar.removeEventListener('characteristicvaluechanged', onNotification);
    notifyChar.addEventListener('characteristicvaluechanged', onNotification);
    connecting = false;
    becomeReady();
  } catch (err) {
    connecting = false;
    log('connect error: ' + (err && err.message ? err.message : String(err)));
    setStatus('disconnected');
    scheduleReconnect();
  }
}

function scheduleReconnect() {
  clearTimeout(reconnectTimer);
  if (!device) return;
  reconnectTimer = setTimeout(() => {
    reconnectTimer = null;
    if (!device || connecting || state.status === 'connected') return;
    connectDevice();
  }, 1500);
}

function onDisconnected() {
  log('disconnected');
  connecting = false;
  writeChar = null;
  notifyChar = null;
  txQueue = [];
  txBusy = false;
  initialSyncDone = false;
  clearInterval(syncTimer); syncTimer = null;
  clearTimeout(verifyTimer); verifyTimer = null;
  clearTimeout(trailingEffectTimer); trailingEffectTimer = null;
  clearSoftwareAnimation();
  state.isOn = false;
  setStatus('disconnected');
  scheduleReconnect();
}

function becomeReady() {
  clearTimeout(reconnectTimer);
  reconnectTimer = null;
  initialSyncDone = false;
  suppressUntil = 0;
  seq = 0;
  txQueue = [];
  txBusy = false;
  clearSoftwareAnimation();
  clearInterval(syncTimer);
  clearTimeout(verifyTimer);
  clearTimeout(trailingEffectTimer);
  state.status = 'connected';
  render();

  syncTimer = setInterval(() => {
    if (state.status !== 'connected') return;
    if (Date.now() < suppressUntil) return;
    if (Date.now() - lastSliderTouch < 350) return;
    if (liveTimer !== null) return;
    sendStateQuery();
  }, SYNC_INTERVAL_MS);

  sendStateQuery();
}

function onNotification(event) {
  const dv = event.target.value;
  const bytes = new Uint8Array(dv.buffer, dv.byteOffset, dv.byteLength);
  const inner = (bytes.length >= 2 && bytes[0] === 0xea && bytes[1] === 0x81) ? bytes : unwrapFrame(bytes);
  if (!inner) return;
  const st = parseState(inner);
  if (!st) return;
  if (Date.now() < suppressUntil) {
    log(`state ignored (suppressed) on=${st.on}`);
    return;
  }
  applyDeviceState(st);
}

function applyDeviceState(st) {
  log(`state on=${st.on} mode=0x${hex2(st.mode)} sub=${st.sub} hue=${st.hue} sat=${st.sat} bri=${st.bri}`);
  if (!initialSyncDone) {
    initialSyncDone = true;
    state.isOn = st.on;
    clearSoftwareAnimation();
    state.activeScenario = null;
    state.activeSwatch = null;
    state.activeAnimation = null;
    if (st.mode === 0x24) {
      if (!hasSavedBrightness) {
        state.brightness = clamp(st.bri, 1, 100);
        hasSavedBrightness = true;
        localStorage.setItem('lights.brightness', String(state.brightness));
      }
      state.segments = uniformSegments(st.hue, st.sat, SEGMENT_COUNT);
      state.pickerHue = st.hue;
      state.pickerSat = st.sat;
      state.activeSwatch = matchSavedColor(st.hue, st.sat);
      if (state.activeSwatch) {
        const hs = hexToHsv(state.activeSwatch);
        state.pickerValue = hs.value;
        state.pickerHex = state.activeSwatch;
      } else {
        state.pickerValue = 100;
        state.pickerHex = hsvToHex(st.hue, st.sat, 1);
      }
    } else if (st.mode === 0x25 && st.sub >= 1 && st.sub <= 102) {
      const candidates = ANIMATIONS.filter((a) => a.model === st.sub);
      const anim = candidates.find((a) => a.colors.length > 0
        && Math.abs(a.colors[0].hue - st.hue) <= 3
        && Math.abs(a.colors[0].sat - st.sat) <= 2) || candidates[0];
      if (anim) state.activeAnimation = anim.id;
      if (st.speed > 0) {
        state.speed = clamp(st.speed, 1, 100);
        localStorage.setItem('lights.speed', String(state.speed));
      }
    }
    render();
    return;
  }
  state.isOn = st.on;
  render();
}

// MARK: - UI construction & rendering

function buildEffectButton(item, onSelect) {
  const btn = document.createElement('button');
  btn.type = 'button';
  btn.className = 'effect-btn';
  btn.style.setProperty('--tint', item.tint);
  const emoji = document.createElement('span');
  emoji.className = 'emoji';
  emoji.textContent = item.emoji;
  const name = document.createElement('span');
  name.className = 'name';
  name.textContent = item.name;
  btn.append(emoji, name);
  btn.addEventListener('click', () => onSelect(item));
  return btn;
}

function buildUI() {
  // Effect grids
  for (const sc of SCENARIOS) {
    const b = buildEffectButton(sc, applyScenario);
    scenarioButtons.set(sc.id, b);
    els.gridScenarios.appendChild(b);
  }
  for (const anim of ANIMATIONS) {
    const b = buildEffectButton(anim, applyAnimation);
    animationButtons.set(anim.id, b);
    els.gridNative.appendChild(b);
  }
  for (const sw of SOFTWARE_ANIMATIONS) {
    const b = buildEffectButton(sw, applySoftwareAnimation);
    softwareButtons.set(sw.id, b);
    els.gridLive.appendChild(b);
  }

  // Tabs
  for (const tab of els.tabs.querySelectorAll('.tab')) {
    tab.addEventListener('click', () => {
      effectTab = Number(tab.dataset.tab);
      render();
    });
  }

  // Power
  els.powerCard.addEventListener('click', togglePower);
  els.powerCard.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' || e.key === ' ') {
      e.preventDefault();
      togglePower();
    }
  });

  // Brightness
  els.brightness.addEventListener('input', () => {
    lastSliderTouch = Date.now();
    setBrightness(Number(els.brightness.value), true);
  });
  els.brightness.addEventListener('change', () => { lastSliderTouch = Date.now(); });

  // Speed
  els.speed.addEventListener('input', () => {
    lastSliderTouch = Date.now();
    setSpeed(Number(els.speed.value));
  });

  // Color picker
  els.colorPicker.addEventListener('input', () => {
    setColorFromPicker(els.colorPicker.value);
  });
  els.saveColorBtn.addEventListener('click', saveCurrentColor);
  els.editColorsBtn.addEventListener('click', () => {
    colorEditMode = !colorEditMode;
    render();
  });

  // Connect
  els.connectBtn.addEventListener('click', connectClick);
}

function renderSavedColors() {
  const container = els.swatches;
  if (!container) return;
  container.innerHTML = '';
  container.classList.toggle('editing', colorEditMode);
  els.editColorsBtn.classList.toggle('hidden', savedColors.length === 0);
  els.editColorsBtn.textContent = colorEditMode ? 'Done' : 'Edit';
  els.savedHint.classList.toggle('hidden', savedColors.length > 0);
  for (const hex of savedColors) {
    const b = document.createElement('button');
    b.type = 'button';
    b.className = 'swatch' + (state.activeSwatch === hex ? ' selected' : '');
    b.style.background = hex;
    b.title = colorEditMode ? `Remove ${hex}` : hex;
    b.setAttribute('aria-label', colorEditMode ? `Remove ${hex}` : `Color ${hex}`);
    const badge = document.createElement('span');
    badge.className = 'remove-badge';
    badge.textContent = '×';
    b.appendChild(badge);
    b.addEventListener('click', () => {
      if (colorEditMode) removeSavedColor(hex);
      else applySavedColor(hex);
    });
    container.appendChild(b);
  }
}

function updateSelected(buttons, activeId) {
  for (const [id, btn] of buttons) {
    btn.classList.toggle('selected', state.isOn && activeId === id);
  }
}

function render() {
  const status = state.status;

  // Header
  els.statusPill.className = 'pill ' + (
    status === 'connected' ? 'status-connected'
      : status === 'connecting' ? 'status-connecting'
        : 'status-disconnected'
  );
  els.statusPill.textContent = status === 'connected' ? 'Connected'
    : status === 'connecting' ? 'Connecting…'
      : status === 'unsupported' ? 'Unsupported'
        : 'Tap to connect';
  if (status === 'unsupported') {
    els.connectBtn.disabled = true;
    els.connectBtn.textContent = 'Unsupported';
  } else if (status === 'connected') {
    els.connectBtn.disabled = true;
    els.connectBtn.textContent = 'Connected';
  } else if (status === 'connecting') {
    els.connectBtn.disabled = true;
    els.connectBtn.textContent = 'Connecting…';
  } else {
    els.connectBtn.disabled = false;
    els.connectBtn.textContent = 'Connect';
  }

  // Power
  els.powerCard.classList.toggle('on', state.isOn);
  els.powerTitle.textContent = state.isOn ? 'Lights On' : 'Lights Off';
  els.powerSub.textContent = status !== 'connected'
    ? 'Connect to control'
    : state.isOn ? 'Tap to turn off' : 'Tap to turn on';

  // Brightness
  const bri = Math.round(state.brightness);
  if (els.brightnessValue) els.brightnessValue.textContent = `${bri}%`;
  if (els.brightness && Number(els.brightness.value) !== bri) els.brightness.value = String(bri);

  // Color
  const hex = state.pickerHex;
  if (els.colorPicker && els.colorPicker.value !== hex) els.colorPicker.value = hex;
  if (els.colorHex) els.colorHex.textContent = hex;
  if (els.colorLabel) {
    els.colorLabel.textContent = state.activeSwatch || 'Custom';
  }
  const alreadySaved = savedColors.includes(hex);
  if (els.saveColorBtn) {
    els.saveColorBtn.disabled = alreadySaved || savedColors.length >= MAX_SAVED_COLORS;
    els.saveColorBtn.textContent = alreadySaved ? 'Saved ✓' : '＋ Save color';
  }
  renderSavedColors();

  // Effects tabs
  for (const tab of els.tabs.querySelectorAll('.tab')) {
    tab.classList.toggle('active', Number(tab.dataset.tab) === effectTab);
  }
  els.panelScenarios.classList.toggle('hidden', effectTab !== 0);
  els.panelNative.classList.toggle('hidden', effectTab !== 1);
  els.panelLive.classList.toggle('hidden', effectTab !== 2);
  els.speedControl.classList.toggle('hidden', effectTab === 0);

  updateSelected(scenarioButtons, state.activeScenario);
  updateSelected(animationButtons, state.activeAnimation);
  updateSelected(softwareButtons, state.activeSoftwareAnimation);

  // Speed
  const spd = Math.round(state.speed);
  if (els.speedValue) els.speedValue.textContent = `${spd}%`;
  if (els.speed && Number(els.speed.value) !== spd) els.speed.value = String(spd);

  // Caption
  els.effectCaption.textContent = effectTab === 0
    ? 'Selecting any effect turns the lights on. Switching to a scenario, color, or native animation stops the live stream.'
    : effectTab === 1
      ? 'Lamp-side animations. Speed changes how fast the animation runs.'
      : 'Drawn live on this phone and painted point by point at 20 fps. Brightness and Speed apply instantly.';
}

// MARK: - Boot

function boot() {
  for (const id of [
    'statusPill', 'connectBtn', 'banner', 'powerCard', 'powerTitle', 'powerSub', 'powerSwitch',
    'brightness', 'brightnessValue', 'colorPicker', 'colorLabel', 'saveColorBtn', 'colorHex',
    'editColorsBtn', 'savedHint', 'swatches', 'tabs',
    'panelScenarios', 'panelNative', 'panelLive', 'gridScenarios', 'gridNative', 'gridLive',
    'speedControl', 'speedValue', 'speed', 'effectCaption', 'log', 'swState',
  ]) {
    els[id] = $(id);
  }

  buildUI();

  // Initial UI values
  els.brightness.value = String(Math.round(state.brightness));
  els.speed.value = String(Math.round(state.speed));

  render();
  log('Lights PWA ready');
  setupAutoConnect();

  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'visible' && device && state.status !== 'connected' && !connecting) {
      connectDevice();
    }
  });

  if ('serviceWorker' in navigator) {
    navigator.serviceWorker.register('./sw.js').then(() => navigator.serviceWorker.ready).then(() => {
      els.swState.textContent = 'Offline ready';
    }).catch((err) => {
      console.warn('SW registration failed', err);
    });
  }
}

boot();
