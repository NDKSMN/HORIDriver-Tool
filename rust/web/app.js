/* HORIDriver Tool (Rust edition) — UI logic.  Mirrors the SwiftUI views. */
'use strict';

// ---------- Control table (must match HORIProtocol.h order) ----------
const CONTROLS = [
  { idx: 0,  title: 'A',                       short: 'A',     gip: 0x0010, xbox: 0x1000, pedal: false },
  { idx: 1,  title: 'B',                       short: 'B',     gip: 0x0020, xbox: 0x2000, pedal: false },
  { idx: 2,  title: 'X',                       short: 'X',     gip: 0x0040, xbox: 0x4000, pedal: false },
  { idx: 3,  title: 'Y',                       short: 'Y',     gip: 0x0080, xbox: 0x8000, pedal: false },
  { idx: 4,  title: 'LB (left bumper)',        short: 'LB',    gip: 0x1000, xbox: 0x0100, pedal: false },
  { idx: 5,  title: 'RB (right bumper)',       short: 'RB',    gip: 0x2000, xbox: 0x0200, pedal: false },
  { idx: 6,  title: 'Menu (Start)',            short: 'MENU',  gip: 0x0004, xbox: 0x0010, pedal: false },
  { idx: 7,  title: 'View (Back)',             short: 'VIEW',  gip: 0x0008, xbox: 0x0020, pedal: false },
  { idx: 8,  title: 'Left stick click',        short: 'LS',    gip: 0x4000, xbox: 0x0040, pedal: false },
  { idx: 9,  title: 'Right stick click',       short: 'RS',    gip: 0x8000, xbox: 0x0080, pedal: false },
  { idx: 10, title: 'D-pad Up',                short: 'UP',    gip: 0x0100, xbox: 0x0001, pedal: false },
  { idx: 11, title: 'D-pad Down',              short: 'DOWN',  gip: 0x0200, xbox: 0x0002, pedal: false },
  { idx: 12, title: 'D-pad Left',              short: 'LEFT',  gip: 0x0400, xbox: 0x0004, pedal: false },
  { idx: 13, title: 'D-pad Right',             short: 'RIGHT', gip: 0x0800, xbox: 0x0008, pedal: false },
  { idx: 14, title: 'Guide (Xbox button)',     short: 'GUIDE', gip: 0x0000, xbox: 0x0400, pedal: false },
  { idx: 15, title: 'Brake pedal (LT)',        short: 'BRAKE', gip: 0x0000, xbox: 0x0000, pedal: true  },
  { idx: 16, title: 'Gas pedal (RT)',          short: 'GAS',   gip: 0x0000, xbox: 0x0000, pedal: true  },
];
const BUTTON_CONTROLS = CONTROLS.filter(c => !c.pedal);
const PEDAL_CONTROLS = CONTROLS.filter(c => c.pedal);

const TABS = [
  { id: 'remap',       title: 'Remap',       subtitle: 'Choose what each wheel button and pedal does', icon: 'sync' },
  { id: 'sensitivity', title: 'Sensitivity', subtitle: 'Tune steering range, sensitivity and deadzone', icon: 'wheel' },
  { id: 'test',        title: 'Test',        subtitle: 'Test every button and check for stick drift',    icon: 'gauge' },
  { id: 'logs',        title: 'Logs',        subtitle: 'Driver and app logs, ready to copy',             icon: 'doc' },
];
const MIN_DRIVER = '1.0.0';

// ---------- Icons (simple SVG stand-ins for the SF Symbols) ----------
const ICONS = {
  wheel:   '<circle cx="12" cy="12" r="9"/><path d="M3 12h18"/><path d="M12 12v9"/>',
  sync:    '<path d="M20 11a8 8 0 0 0-14.9-3"/><path d="M4 4v4h4"/><path d="M4 13a8 8 0 0 0 14.9 3"/><path d="M20 20v-4h-4"/>',
  gauge:   '<path d="M4 16a8 8 0 1 1 16 0"/><path d="M12 16l4-4"/><circle cx="12" cy="16" r="1.2" fill="currentColor" stroke="none"/>',
  doc:     '<rect x="5" y="3" width="14" height="18" rx="2"/><path d="M8.5 8h7M8.5 12h7M8.5 16h4"/>',
  info:    '<circle cx="12" cy="12" r="9" fill="currentColor" stroke="none"/><path d="M12 10.6v5.8" stroke="#fff" stroke-width="2.1"/><circle cx="12" cy="7.5" r="1.25" fill="#fff" stroke="none"/>',
  dpad:    '<path d="M9.2 3.5h5.6V9h5.7v6h-5.7v5.5H9.2V15H3.5V9h5.7z" fill="currentColor" stroke="none"/>',
  pedal:   '<rect x="7.5" y="3.5" width="9" height="17" rx="2"/><path d="M10 8.5h4M10 12h4M10 15.5h4"/>',
  sliders: '<path d="M4 7h16M4 12h16M4 17h16"/><circle cx="9" cy="7" r="2.1" fill="currentColor" stroke="none"/><circle cx="15" cy="12" r="2.1" fill="currentColor" stroke="none"/><circle cx="8" cy="17" r="2.1" fill="currentColor" stroke="none"/>',
  scope:   '<circle cx="12" cy="12" r="7.5"/><path d="M12 2.5v3.8M12 17.7v3.8M2.5 12h3.8M17.7 12h3.8"/><circle cx="12" cy="12" r="1.4" fill="currentColor" stroke="none"/>',
  wave:    '<path d="M2.5 12h4l2.3-6.5 4.2 13 2.3-6.5h6.2"/>',
  arrowRight: '<path d="M4 12h15"/><path d="M13 6l6 6-6 6"/>',
  copy:    '<rect x="8.5" y="8.5" width="12" height="12.5" rx="2"/><path d="M15.5 8.5V5.8a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v8.7a2 2 0 0 0 2 2h2.5"/>',
  download:'<path d="M12 3.5v12"/><path d="M7 10.5l5 5 5-5"/><path d="M4 20.5h16"/>',
  check:   '<path d="M4.5 12.6l5 5L19.8 6.6"/>',
  checkCircle: '<circle cx="12" cy="12" r="9"/><path d="M7.6 12.3l2.9 2.9 5.9-6.3"/>',
  warn:    '<path d="M12 3.2 22.2 20H1.8z" fill="currentColor" stroke="none"/><path d="M12 9.4v4.6" stroke="#fff" stroke-width="2"/><circle cx="12" cy="16.9" r="1.1" fill="#fff" stroke="none"/>',
  arrowsH: '<circle cx="12" cy="12" r="9" fill="currentColor" stroke="none"/><path d="M7.4 8.8 4.6 12l2.8 3.2M16.6 8.8 19.4 12l-2.8 3.2M5.2 12h13.6" stroke="#fff" stroke-width="1.8" fill="none"/>',
  arrowRightCircle: '<circle cx="12" cy="12" r="9"/><path d="M7.2 12h9M12.6 8.4 16.2 12l-3.6 3.6"/>',
  arrowDownCircle: '<circle cx="12" cy="12" r="9" fill="currentColor" stroke="none"/><path d="M12 6.8v8.6M8.4 11.8 12 15.4l3.6-3.6" stroke="#fff" stroke-width="2"/>',
  syncCircle: '<circle cx="12" cy="12" r="9" fill="currentColor" stroke="none"/><path d="M8.2 10.6a4.1 4.1 0 0 1 7.1-2.2M15.8 13.4a4.1 4.1 0 0 1-7.1 2.2M15.4 5.8v2.7h-2.7M8.6 18.2v-2.7h2.7" stroke="#fff" stroke-width="1.7" fill="none"/>',
  sealCheck: '<circle cx="12" cy="12" r="9" fill="currentColor" stroke="none"/><path d="M7.8 12.3l2.8 2.8 5.6-6" stroke="#fff" stroke-width="2.2"/>',
  trash:   '<path d="M4.5 6.2h15M9.2 6.2V4h5.6v2.2M6.6 6.2l1 13.8h8.8l1-13.8"/><path d="M10 10.2v6.2M14 10.2v6.2"/>',
  downToLine: '<path d="M12 4v11"/><path d="M7.5 10.5 12 15l4.5-4.5"/><path d="M5 20h14"/>',
  refreshCcw: '<path d="M3 12a9 9 0 1 0 9-9 9.75 9.75 0 0 0-6.74 2.74L3 8"/><path d="M3 3v5h5"/>',
  refreshCw: '<path d="M21 12a9 9 0 1 1-9-9c2.52 0 4.93 1 6.74 2.74L21 8"/><path d="M21 3v5h-5"/>',
};

function icon(name, size, cls) {
  const s = size || 14;
  return '<svg class="ic ' + (cls || '') + '" width="' + s + '" height="' + s + '" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">' + (ICONS[name] || '') + '</svg>';
}
function wheelMark(size) { return icon('wheel', size, 'wheelmark'); }

// ---------- State ----------
function defaultConfig() {
  return { deadzonePct10: 0, generation: 0, rangeDeg: 900, remap: Array.from({ length: 17 }, (_, i) => i), sensitivity: 100, steerCenter: 0, steerLeft: -32768, steerRight: 32767 };
}
const S = {
  setup: { kind: 'checking' },
  info: null,
  tab: 'remap',
  config: defaultConfig(),
  epoch: -1,
  live: { active: false, hasInput: false, recent: false, age: 0xFFFFFFFF, packets: 0, gip: 0, rawSteer: 0, rawBrake: 0, rawGas: 0, guide: false, hid: 0, lt: 0, rt: 0, outLX: 0, remapActive: false },
  logs: '',
  logEpoch: -1,
  hasUnsaved: false,
  savedFlash: false,
  copyFlash: false,
  alert: null,
  version: '',
};
let lastPushedTab = null;
let pendingTab = null;
let pendingTabAt = 0;
let dismissedAlerts = new Set();
let openAlerts = new Set();
let alertReturnFocus = null;
let lastWheelAnnounce = null;
let lastShell = '';
let lastFlags = '';
let dragging = false;
let pendingPush = null;
let followTail = true;

function esc(s) {
  return String(s == null ? '' : s).replace(/[&<>"']/g, m => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[m]));
}
function num(v) { return typeof v === 'number' && isFinite(v) ? v : 0; }
function clamp(v, a, b) { return Math.max(a, Math.min(b, v)); }
function roundHalfEven(x) {
  if (typeof x !== 'number' || !isFinite(x)) return 0;
  const f = Math.floor(x);
  const d = x - f;
  let r;
  if (d < 0.5) r = f;
  else if (d > 0.5) r = f + 1;
  else r = (f % 2 === 0) ? f : f + 1;
  if (r === 0 && (x < 0 || Object.is(x, -0))) return -0;
  return r;
}
function fmtSigned(v) {
  if (Object.is(v, -0)) return '-0';
  return (v >= 0 ? '+' : '') + v;
}
function text2(el, text) { if (el) el.textContent = text; }
function setText(id, text) { const el = document.getElementById(id); if (el && el.textContent !== text) el.textContent = text; }
function send(obj) { try { if (window.ipc) window.ipc.postMessage(JSON.stringify(obj)); } catch (e) { /* no bridge (UI preview) */ } }

// ---------- Derived live helpers ----------
function rawPressed(c) {
  const l = S.live;
  if (c.idx === 14) return !!l.guide;
  if (c.idx === 15) return num(l.rawBrake) >= 512;
  if (c.idx === 16) return num(l.rawGas) >= 512;
  return c.gip !== 0 && (num(l.gip) & c.gip) !== 0;
}
function rawLevel(c) {
  const l = S.live;
  if (c.idx === 15) return clamp(num(l.rawBrake) / 1023.0, 0, 1);
  if (c.idx === 16) return clamp(num(l.rawGas) / 1023.0, 0, 1);
  return rawPressed(c) ? 1 : 0;
}
function outputPressed(c) {
  const l = S.live;
  if (c.idx === 15) return num(l.lt) >= 8;
  if (c.idx === 16) return num(l.rt) >= 8;
  return c.xbox !== 0 && (num(l.hid) & c.xbox) !== 0;
}
function outputLevel(c) {
  const l = S.live;
  if (c.idx === 15) return clamp(num(l.lt) / 255.0, 0, 1);
  if (c.idx === 16) return clamp(num(l.rt) / 255.0, 0, 1);
  return outputPressed(c) ? 1 : 0;
}

function gaugeHtml(id, fillId, knobId, withScale) {
  return '<div class="gauge-area" style="margin-top:0">' +
    '<div class="gauge" id="' + id + '">' +
      '<div class="gauge-track"></div><div class="gauge-center"></div>' +
      '<div class="gauge-fill" id="' + fillId + '"></div><div class="gauge-knob" id="' + knobId + '"></div>' +
    '</div>' +
    (withScale ? '<div class="gauge-scale"><span id="sMin">-450°</span><span>0°</span><span id="sMax">+450°</span></div>' : '') +
  '</div>';
}

// ---------- Views ----------

function sidebarHtml() {
  const ready = S.setup.kind === 'ready';
  const live = S.live;
  const connected = ready && !!live.active;
  const info = S.info;
  const modelName = (info && info.model) || 'HORI Racing Wheel';
  const driverVersion = (info && info.version) || S.version || '';
  const tabs = TABS.map(t => {
    const sel = S.tab === t.id;
    return '<button class="tab-btn' + (sel ? ' sel' : '') + '" id="tabbtn-' + t.id + '" role="tab" aria-selected="' + (sel ? 'true' : 'false') + '" tabindex="' + (sel ? '0' : '-1') + '" data-tab="' + t.id + '">' +
      '<span class="tab-icon">' + icon(t.icon, 14) + '</span>' +
      '<span>' + esc(t.title) + '</span>' +
      (sel ? '<span class="tab-dot"></span>' : '') +
    '</button>';
  }).join('');
  return '<aside class="sidebar">' +
    '<div class="sidebar-top">' +
      '<span class="brand-mark">' + wheelMark(30) + '</span>' +
      '<div class="brand-text"><div class="brand-name">HORIDriver</div><div class="brand-sub">Tool</div></div>' +
    '</div>' +
    '<nav class="tabs" role="tablist" aria-label="Sections">' + tabs + '</nav>' +
    '<div class="sidebar-spacer"></div>' +
    '<div class="status-card">' +
      '<div class="status-head"><span class="dot ' + (connected ? 'on' : 'off') + '" id="sbDot"></span><span id="sbHead">' + (connected ? 'Wheel connected' : 'Wheel offline') + '</span></div>' +
      '<div class="status-model">' + esc(modelName) + '</div>' +
      '<div class="status-foot">Driver ' + esc(driverVersion) + ' · Xbox 360 mode</div>' +
    '</div>' +
    '<div class="sidebar-version">HORIDriver Tool ' + esc(S.version || '') + ' · <span class="sidebar-edition">Rust</span></div>' +
  '</aside>';
}

function topbarActionsHtml() {
  let actions = '';
  if (S.tab === 'logs') {
    actions += '<button class="btn sec" id="copyLogs">' + icon(S.copyFlash ? 'check' : 'copy', 13) + '<span>' + (S.copyFlash ? 'Copied' : 'Copy Logs') + '</span></button>';
  }
  if (S.hasUnsaved) {
    actions += '<span class="unsaved"><span class="dot"></span>Unsaved changes</span>';
  } else if (S.savedFlash) {
    actions += '<span class="saved-note">Saved to driver</span>';
  }
  actions += '<button class="btn primary save-btn" id="saveBtn" title="Save remap and sensitivity settings to the driver (⌘S)">' + icon(S.savedFlash ? 'checkCircle' : 'download', 13) + '<span class="save-label">' + (S.savedFlash ? 'Saved' : 'Save') + '</span></button>';
  return actions;
}

function topbarHtml() {
  const tab = TABS.find(t => t.id === S.tab) || TABS[0];
  return '<header class="topbar">' +
    '<div class="topbar-text"><div class="topbar-title">' + esc(tab.title) + '</div><div class="topbar-sub">' + esc(tab.subtitle) + '</div></div>' +
    '<div class="topbar-actions" id="topbarActions">' + topbarActionsHtml() + '</div>' +
  '</header><div class="hsep"></div>';
}

function remapRowHtml(c) {
  const cfg = S.config;
  const dest = (c.idx < cfg.remap.length) ? cfg.remap[c.idx] : c.idx;
  let opts = CONTROLS.map(t => '<option value="' + t.idx + '"' + (dest === t.idx ? ' selected' : '') + '>' + esc(t.title) + '</option>').join('');
  opts += '<option disabled>──────────────────</option>';
  opts += '<option value="255"' + (dest === 255 ? ' selected' : '') + '>Nothing (disabled)</option>';
  return '<div class="remap-row">' +
    '<div class="chip" id="chip' + c.idx + '" data-chip="' + c.idx + '"><div class="chip-fill" id="chipfill' + c.idx + '" data-chipfill="' + c.idx + '"></div><span class="chip-text" id="chiptext' + c.idx + '" data-chiptext="' + c.idx + '">' + esc(c.short) + '</span></div>' +
    '<div class="row-text"><div class="row-title">' + esc(c.title) + '</div><div class="row-cap" id="cap' + c.idx + '" data-cap="' + c.idx + '">No data yet</div></div>' +
    '<span class="row-arrow" data-arrow="' + c.idx + '"' + (dest !== c.idx ? '' : ' hidden') + '>' + icon('arrowRight', 11) + '</span>' +
    '<select class="picker" data-pick="' + c.idx + '" aria-label="Remap ' + esc(c.title) + '">' + opts + '</select>' +
  '</div>';
}

function remapRowsHtml(list) {
  return list.map((c, i) => remapRowHtml(c) + (i < list.length - 1 ? '<div class="hdiv inset"></div>' : '')).join('');
}

function changedRemapCount(cfg) {
  if (!cfg || !Array.isArray(cfg.remap)) return 0;
  return cfg.remap.filter((d, i) => d !== i).length;
}

function isDefaultConfig(cfg) {
  if (!cfg) return true;
  return changedRemapCount(cfg) === 0 && cfg.rangeDeg === 900 && cfg.sensitivity === 100 && cfg.deadzonePct10 === 0 && cfg.steerCenter === 0 && cfg.steerLeft === -32768 && cfg.steerRight === 32767;
}

function remapTabHtml() {
  const cfg = S.config;
  const changed = changedRemapCount(cfg);
  const isDefault = isDefaultConfig(cfg);
  return '<div class="tab-anim"><div class="scroll"><div class="pad">' +
    '<div class="card"><div class="info-row">' +
      '<span class="ib">' + icon('info', 15) + '</span>' +
      '<div><div class="info-title">What each control does</div><div class="info-text">The driver receives the wheel input, then sends the control you pick here to macOS. Press Save at the top right to keep your changes. Without saving, the change is only a live preview.</div></div>' +
    '</div></div>' +
    '<div class="card p0">' +
      '<div class="card-head"><div class="card-title"><span class="ticon">' + icon('dpad', 12) + '</span>Buttons</div><span class="muted-11 t3 right">' + BUTTON_CONTROLS.length + ' controls</span></div>' +
      '<div class="hdiv"></div>' + remapRowsHtml(BUTTON_CONTROLS) +
    '</div>' +
    '<div class="card p0">' +
      '<div class="card-head"><div class="card-title"><span class="ticon">' + icon('pedal', 12) + '</span>Pedals</div><span class="muted-11 t3 right">Analog triggers</span></div>' +
      '<div class="hdiv"></div>' + remapRowsHtml(PEDAL_CONTROLS) +
    '</div>' +
    '<div class="foot-row">' +
      '<button class="btn sec" id="resetAll"' + (isDefault ? ' disabled' : '') + '>' + icon('refreshCcw', 13) + '<span>Reset all to default</span></button>' +
      '<span class="note">Active remaps: <span id="remapCount">' + changed + '</span></span>' +
    '</div>' +
  '</div></div></div>';
}

function settingRowHtml(id, title, pillId, sliderId, min, max, step, ticks, caption, extra) {
  return '<div class="setting-row">' +
    '<div class="setting-head"><span class="st">' + esc(title) + '</span><span class="pill rounded tnum" id="' + pillId + '"></span></div>' +
    '<div class="slider-wrap">' +
      '<input type="range" id="' + sliderId + '" data-slider="' + id + '" aria-label="' + esc(title) + '" min="' + min + '" max="' + max + '" step="' + step + '">' +
      (ticks ? '<div class="ticks" style="background-size: calc((100% - 0px) / ' + ticks + ') 100%"></div>' : '') +
      (extra || '') +
    '</div>' +
    '<div class="caption">' + esc(caption) + '</div>' +
  '</div>';
}

function sensitivityTabHtml() {
  const presets = [180, 270, 360, 540, 720, 900, 1080];
  const presetBtns = presets.map(d => {
    const on = S.config.rangeDeg === d;
    return '<button class="preset' + (on ? ' sel' : '') + '" aria-pressed="' + (on ? 'true' : 'false') + '" data-deg="' + d + '">' + d + '°</button>';
  }).join('');
  return '<div class="tab-anim"><div class="scroll"><div class="pad">' +
    '<div class="card"><div class="card-title"><span class="ticon">' + icon('wheel', 13) + '</span>Live steering<span class="live-status" id="liveStatus"></span></div>' +
      '<div class="gauge-area">' + gaugeHtml('sGauge', 'sFill', 'sKnob', true) + '</div>' +
      '<div class="readouts">' +
        '<div class="readout"><div class="ro-label">Steering angle</div><div class="ro-val accent rounded tnum" id="roAngle">+0°</div></div>' +
        '<div class="vdiv"></div>' +
        '<div class="readout"><div class="ro-label">Output</div><div class="ro-val rounded tnum" id="roOutput">+0%</div></div>' +
        '<div class="vdiv"></div>' +
        '<div class="readout"><div class="ro-label">Raw wheel input</div><div class="ro-val rounded tnum" id="roRaw">0</div></div>' +
        '<div class="vdiv"></div>' +
        '<div class="readout"><div class="ro-label">Lock to lock</div><div class="ro-val rounded tnum" id="roLock">900°</div></div>' +
      '</div>' +
    '</div>' +
    '<div class="card"><div class="settings">' +
      '<div class="card-title" style="margin-bottom:-4px"><span class="ticon">' + icon('sliders', 13) + '</span>Steering settings</div>' +
      settingRowHtml('range', 'Steering range', 'pillRange', 'slRange', 90, 1080, 15, 66, 'Lock-to-lock angle. A lower range reaches full lock with less wheel turn, so steering feels faster.', '<div class="presets">' + presetBtns + '</div>') +
      '<div class="hdiv"></div>' +
      settingRowHtml('sens', 'Steering sensitivity', 'pillSens', 'slSens', 50, 200, 5, 30, 'Extra multiplier on top of the range. 100% is normal. Use it for a small fine tune.') +
      '<div class="hdiv"></div>' +
      settingRowHtml('dz', 'Steering deadzone', 'pillDz', 'slDz', 0, 20, 0.5, 40, 'Ignore small movements around the center. This stops drift at rest. Keep it low for precise steering.') +
    '</div></div>' +
    '<div class="foot-row">' +
      '<button class="btn sec" id="resetSteering">' + icon('refreshCcw', 13) + '<span>Reset steering settings</span></button>' +
      '<span class="note">Fast steering in a game? Try 360° or 540° here, then Save.</span>' +
    '</div>' +
  '</div></div></div>';
}

function testTabHtml() {
  const chips = BUTTON_CONTROLS.map(c =>
    '<div class="btnchip" id="bc' + c.idx + '"><div class="fill" id="bcf' + c.idx + '"></div><span class="lbl rounded" id="bcl' + c.idx + '">' + esc(c.short) + '</span></div>'
  ).join('');
  const calStep = (n, title, detailId, btnId, btnTitle) =>
    '<div class="cal-step">' +
      '<div class="step-num rounded" id="step' + n + 'num">' + n + '</div>' +
      '<div class="step-text"><div class="step-title">' + esc(title) + '</div><div class="step-detail" id="' + detailId + '"></div></div>' +
      '<button class="btn sec" id="' + btnId + '">' + esc(btnTitle) + '</button>' +
    '</div>';
  return '<div class="tab-anim"><div class="scroll"><div class="pad">' +
    '<div class="test-grid">' +
      '<div class="test-col">' +
        '<div class="card"><div class="test-card-pad">' +
          '<div class="card-title"><span class="ticon">' + icon('wheel', 13) + '</span>Steering test<span class="waiting" id="waitSteer" hidden>Waiting for wheel data…</span></div>' +
          gaugeHtml('tGauge', 'tFill', 'tKnob', false) +
          '<div class="test-stats">' +
            '<div class="readout"><div class="ro-label">Output angle</div><div class="ro-val accent rounded tnum" id="tAngle">+0°</div></div>' +
            '<div class="vdiv"></div>' +
            '<div class="readout"><div class="ro-label">Output</div><div class="ro-val rounded tnum" id="tOutput">+0%</div></div>' +
            '<div class="vdiv"></div>' +
            '<div class="readout"><div class="ro-label">Raw value</div><div class="ro-val rounded tnum" id="tRaw">0</div></div>' +
          '</div>' +
          '<div class="drift" id="driftBanner"></div>' +
        '</div></div>' +
        '<div class="card"><div class="test-card-pad">' +
          '<div class="card-title"><span class="ticon">' + icon('scope', 13) + '</span>Calibration &amp; drift fix<button class="btn sec small" id="resetCalibration" style="margin-left:auto">Reset range</button></div>' +
          '<div class="caption" id="calRaw"></div>' +
          '<div class="cal-steps">' +
            calStep(1, 'Let the wheel rest straight', 'calD1', 'zeroCenter', 'Zero Center') +
            calStep(2, 'Turn the wheel fully left', 'calD2', 'setLeftLock', 'Set Left Lock') +
            calStep(3, 'Turn the wheel fully right', 'calD3', 'setRightLock', 'Set Right Lock') +
          '</div>' +
          '<div class="cal-values">' +
            '<div class="cal-val"><div class="cl">Left</div><div class="cv rounded tnum" id="calLeft">-32768</div></div>' +
            '<div class="cal-val"><div class="cl">Center</div><div class="cv rounded tnum" id="calCenter">0</div></div>' +
            '<div class="cal-val"><div class="cl">Right</div><div class="cv rounded tnum" id="calRight">32767</div></div>' +
          '</div>' +
        '</div></div>' +
      '</div>' +
      '<div class="test-col">' +
        '<div class="card"><div class="test-card-pad">' +
          '<div class="card-title"><span class="ticon">' + icon('dpad', 12) + '</span>Buttons<span class="muted-11 t3" style="margin-left:auto">Output to macOS</span></div>' +
          '<div class="chip-grid">' + chips + '</div>' +
          '<div class="caption">Chips light up after remapping, so you see exactly what macOS receives.</div>' +
        '</div></div>' +
        '<div class="card"><div class="test-card-pad">' +
          '<div class="card-title"><span class="ticon">' + icon('pedal', 12) + '</span>Pedals</div>' +
          '<div class="pedal-row"><span class="pl">Brake</span><div class="pedal-bar"><div class="fill" id="pb15"></div></div><span class="pv rounded tnum" id="pv15">0%</span></div>' +
          '<div class="pedal-row"><span class="pl">Gas</span><div class="pedal-bar"><div class="fill" id="pb16"></div></div><span class="pv rounded tnum" id="pv16">0%</span></div>' +
        '</div></div>' +
        '<div class="card"><div class="test-card-pad">' +
          '<div class="card-title"><span class="ticon">' + icon('wave', 13) + '</span>Raw wheel data</div>' +
          '<div class="raw-grid">' +
            '<div class="raw-line">' +
              '<div class="raw-item"><div class="rl">GIP buttons</div><div class="rv mono tnum" id="rawGip">0x0000</div></div>' +
              '<div class="raw-item"><div class="rl">Gas raw</div><div class="rv mono tnum" id="rawGas">0</div></div>' +
              '<div class="raw-item"><div class="rl">Brake raw</div><div class="rv mono tnum" id="rawBrake">0</div></div>' +
            '</div>' +
            '<div class="raw-line">' +
              '<div class="raw-item"><div class="rl">HID buttons</div><div class="rv mono tnum" id="rawHid">0x0000</div></div>' +
              '<div class="raw-item"><div class="rl">LT / RT</div><div class="rv mono tnum" id="rawLtRt">0 / 0</div></div>' +
              '<div class="raw-item"><div class="rl">Packets</div><div class="rv mono tnum" id="rawPackets">0</div></div>' +
            '</div>' +
          '</div>' +
        '</div></div>' +
      '</div>' +
    '</div>' +
  '</div></div></div>';
}

function logsTabHtml() {
  return '<div class="tab-anim"><div class="logs-wrap">' +
    '<div class="logs-head">' +
      '<div class="card-title"><span class="ticon">' + icon('doc', 13) + '</span>Driver + App log</div>' +
      '<span class="muted-11 tnum" id="logLines">0 lines</span>' +
      '<button class="btn sec" id="refreshLogs">' + icon('refreshCw', 13) + '<span>Refresh</span></button>' +
      '<button class="btn sec" id="clearLog">' + icon('trash', 13) + '<span>Clear driver log</span></button>' +
    '</div>' +
    '<div class="log-box-wrap">' +
      '<div class="log-box" id="logBox" role="log" aria-label="Driver and app log" tabindex="0"><pre id="logText">Loading logs…</pre></div>' +
      '<button class="btn sec jump-btn" id="jumpLatest" hidden>' + icon('downToLine', 13) + '<span>Jump to latest</span></button>' +
    '</div>' +
    '<div class="logs-foot">The same log is saved at ~/Library/Logs/HORIDriverTool.log. The driver part shows why the wheel started, stopped or recovered. Use Copy Logs at the top right to share it.</div>' +
  '</div></div>';
}

function mainView() {
  let content = '';
  switch (S.tab) {
    case 'sensitivity': content = sensitivityTabHtml(); break;
    case 'test': content = testTabHtml(); break;
    case 'logs': content = logsTabHtml(); break;
    default: content = remapTabHtml(); break;
  }
  const panelTab = TABS.some(t => t.id === S.tab) ? S.tab : 'remap';
  return '<div class="app">' + sidebarHtml() + '<div class="vsep"></div>' +
    '<main class="main">' + topbarHtml() + '<div class="content" id="tabpanel-' + panelTab + '" role="tabpanel" aria-labelledby="tabbtn-' + panelTab + '">' + content + '</div></main></div>';
}

function setupCardHtml(o) {
  return '<div class="setup-card">' +
    '<div class="icon-circle" style="--ic: var(--' + (o.color || 'accent-ink') + ')">' + icon(o.icon, 32) + '</div>' +
    '<div class="badge rounded" style="--ic: var(--' + (o.color || 'accent-ink') + ')">' + esc(o.badge) + '</div>' +
    '<div class="setup-title">' + esc(o.title) + '</div>' +
    '<div class="setup-msg">' + esc(o.message) + '</div>' +
    '<div class="setup-btns">' +
      '<button class="btn primary" id="' + o.primaryId + '">' + esc(o.primary) + '</button>' +
      '<button class="btn sec" id="' + o.secondaryId + '">' + esc(o.secondary) + '</button>' +
    '</div>' +
  '</div>';
}

function setupView() {
  const st = S.setup || { kind: 'checking' };
  let body = '';
  switch (st.kind) {
    case 'notInstalled':
      body = setupCardHtml({
        icon: 'arrowDownCircle', badge: 'Setup', title: 'Driver not detected',
        message: 'HORIDriver Tool talks to the HORIGIPWheel driver. It is not installed on this Mac yet. Install it now to use your HORI wheel.',
        primaryId: 'installDriver', primary: 'Install Now?', secondaryId: 'checkAgain', secondary: 'Check Again',
      });
      break;
    case 'updateRequired':
      body = setupCardHtml({
        icon: 'syncCircle', badge: 'Update needed', title: 'Driver update needed',
        message: 'Version ' + st.installed + ' is installed. This app needs driver ' + MIN_DRIVER + '. Install the new driver now.',
        primaryId: 'installDriver', primary: 'Install Now?', secondaryId: 'checkAgain', secondary: 'Check Again',
      });
      break;
    case 'installing':
      body = '<div class="setup-center">' + wheelMark(68) + '<div class="s-title2">Installing the driver…</div><div class="s-sub">Enter your Mac password when macOS asks.</div><div class="spinner"></div></div>';
      break;
    case 'restartRequired': {
      const msg = st.loaded
        ? 'Driver ' + st.installed + ' is installed. Version ' + st.loaded + ' is still running until you restart. Restart your Mac, then open HORIDriver Tool again to finish setup.'
        : 'Driver ' + st.installed + ' is installed. Restart your Mac, then open HORIDriver Tool again to finish setup.';
      body = setupCardHtml({
        icon: 'sealCheck', color: 'green-ink', badge: 'Almost done', title: 'Restart your Mac', message: msg,
        primaryId: 'restartMac', primary: 'Restart Mac', secondaryId: 'checkAgain', secondary: 'Check Again',
      });
      break;
    }
    case 'noWheel':
      body = '<div class="setup-center">' + wheelMark(56) +
        '<div class="s-title2">Driver ' + esc(st.installed) + ' is ready</div>' +
        '<div class="s-note">Connect your HORI wheel with the USB cable. HORIDriver Tool will continue when the wheel is found.</div>' +
        '<div class="wheel-looking"><span class="spinner"></span><span>Looking for the wheel…</span></div>' +
        '<button class="btn sec" id="checkAgain">Check Again</button></div>';
      break;
    case 'wheelDetected': {
      const info = st.info || (S.info || {});
      const line = (l, v) => '<div class="info-line"><span class="il">' + esc(l) + '</span><span class="iv">' + esc(v) + '</span></div>';
      body = '<div class="setup-card wheel">' + wheelMark(62) +
        '<div class="badge rounded" style="--ic: var(--green-ink)">WHEEL DETECTED</div>' +
        '<div class="setup-title">' + esc(info.model || '') + '</div>' +
        '<div class="wheel-sub">Ready to continue</div>' +
        '<div class="info-table">' +
          line('Connection', 'USB') +
          line('USB ID', info.usb || '') +
          line('Driver', 'HORIGIPWheel ' + (info.version || '')) +
          line('Output mode', 'Xbox 360 Wired Controller') +
          line('Force feedback', 'Not supported yet') +
        '</div>' +
        '<button class="btn primary" id="continueBtn">' + icon('arrowRightCircle', 14) + '<span style="min-width:120px;text-align:center">Continue</span></button>' +
      '</div>';
      break;
    }
    default:
      body = '<div class="setup-center">' + wheelMark(68) + '<div class="s-title">Looking for the HORI wheel driver…</div><div class="spinner"></div></div>';
      break;
  }
  return '<div class="setup"><div class="setup-drag"></div><div id="setupBody" style="display:flex;flex-direction:column;align-items:center;justify-content:center;max-height:100%">' + body + '</div></div>';
}

// ---------- Render + live updates ----------

function applyConfigLocal(patch) {
  Object.assign(S.config, patch);
}

function setSlider(id, pillId, value, fmt, force) {
  const el = document.getElementById(id);
  if (el) {
    const min = Number(el.min), max = Number(el.max);
    const v = clamp(Number(value), min, max);
    // A forced sync (config push) never moves the thumb while the user is
    // dragging; the push applied after the drag ends sets the settled value.
    if (force) {
      if (!dragging && Number(el.value) !== v) el.value = String(v);
    } else if (document.activeElement !== el) {
      if (Number(el.value) !== v) el.value = String(v);
    }
    el.style.setProperty('--p', (((Number(el.value) - min) / (max - min)) * 100).toFixed(2) + '%');
  }
  setText(pillId, fmt(Number(value)));
}

function syncConfigUi(force) {
  const cfg = S.config;
  if (!cfg) return;
  setSlider('slRange', 'pillRange', cfg.rangeDeg, v => v + '°', force);
  setSlider('slSens', 'pillSens', cfg.sensitivity, v => v + '%', force);
  setSlider('slDz', 'pillDz', cfg.deadzonePct10 / 10, v => Number(v).toFixed(1) + '%', force);
  document.querySelectorAll('.preset[data-deg]').forEach(b => {
    const on = Number(b.dataset.deg) === Number(cfg.rangeDeg);
    b.classList.toggle('sel', on);
    b.setAttribute('aria-pressed', on ? 'true' : 'false');
  });
}

function syncRemapUi() {
  const cfg = S.config;
  if (!cfg || !Array.isArray(cfg.remap)) return;
  const rc = document.getElementById('remapCount');
  if (rc) rc.textContent = String(changedRemapCount(cfg));
  const ra = document.getElementById('resetAll');
  if (ra) ra.disabled = isDefaultConfig(cfg);
  document.querySelectorAll('select[data-pick]').forEach(sel => {
    const idx = Number(sel.dataset.pick);
    const dest = idx < cfg.remap.length ? cfg.remap[idx] : idx;
    if (Number(sel.value) !== Number(dest)) sel.value = String(dest);
    const arrow = document.querySelector('[data-arrow="' + idx + '"]');
    if (arrow) arrow.hidden = (Number(dest) === idx);
  });
}

function syncAllUi() {
  syncConfigUi(true);
  syncRemapUi();
}

function mergeConfig(c) {
  const d = defaultConfig();
  const out = Object.assign({}, d, (c && typeof c === 'object') ? c : {});
  if (!Array.isArray(out.remap)) out.remap = d.remap.slice();
  return out;
}

function setGauge(gaugeId, fillId, knobId, norm) {
  const gauge = document.getElementById(gaugeId);
  if (!gauge) return;
  const w = gauge.clientWidth;
  if (!w) return;
  const usable = Math.max(w - 28, 1);
  const center = w / 2;
  const x = center + norm * usable / 2;
  const knob = document.getElementById(knobId);
  const fill = document.getElementById(fillId);
  if (knob) knob.style.left = x + 'px';
  if (fill) {
    fill.style.left = Math.min(x, center) + 'px';
    fill.style.width = Math.abs(x - center) + 'px';
  }
}

function updateLive() {
  const l = S.live || {};
  const cfg = S.config;
  if (!cfg) return;
  const ready = S.setup && S.setup.kind === 'ready';
  const outNorm = clamp(num(l.outLX) / 32767.0, -1, 1);
  const rawSteer = Math.trunc(num(l.rawSteer));
  const rangeDeg = num(cfg.rangeDeg);

  if (ready) {
    const connected = !!l.active;
    setClass('sbDot', 'dot ' + (connected ? 'on' : 'off'));
    setText('sbHead', connected ? 'Wheel connected' : 'Wheel offline');
    if (lastWheelAnnounce !== connected) {
      lastWheelAnnounce = connected;
      announce(connected ? 'Wheel connected' : 'Wheel offline');
    }
  } else {
    lastWheelAnnounce = null;
  }

  if (ready && S.tab === 'sensitivity') {
    setGauge('sGauge', 'sFill', 'sKnob', outNorm);
    setText('roAngle', fmtSigned(roundHalfEven(outNorm * rangeDeg / 2)) + '°');
    setText('roOutput', fmtSigned(roundHalfEven(outNorm * 100)) + '%');
    setText('roRaw', String(rawSteer));
    setText('roLock', rangeDeg + '°');
    setText('sMin', '-' + Math.floor(rangeDeg / 2) + '°');
    setText('sMax', '+' + Math.floor(rangeDeg / 2) + '°');
    const ls = document.getElementById('liveStatus');
    if (ls) {
      if (!l.recent) {
        const txt = l.hasInput ? 'No recent input' : 'Waiting for wheel data…';
        if (ls.dataset.k !== 'warn') { ls.dataset.k = 'warn'; ls.className = 'live-status warn'; ls.textContent = txt; }
        else setText2(ls, txt);
      } else if (ls.dataset.k !== 'live') {
        ls.dataset.k = 'live'; ls.className = 'live-status'; ls.innerHTML = '<span class="dot green"></span>Live';
      }
    }
  }

  if (ready && S.tab === 'remap') {
    for (const c of CONTROLS) {
      const pressed = rawPressed(c);
      const level = rawLevel(c);
      const fill = document.getElementById('chipfill' + c.idx);
      const chip = document.getElementById('chip' + c.idx);
      const ct = document.getElementById('chiptext' + c.idx);
      const cap = document.getElementById('cap' + c.idx);
      if (chip) chip.style.background = pressed ? 'var(--accent-fill)' : 'var(--fill-07)';
      if (fill) {
        fill.style.width = (pressed ? 100 : level * 100) + '%';
        fill.style.opacity = pressed ? '1' : String(0.35 * level);
      }
      if (ct) ct.style.color = pressed ? '#fff' : 'var(--t2)';
      if (cap) {
        let txt;
        if (c.pedal) txt = l.hasInput ? 'Input ' + Math.round(level * 100).toFixed(0) + '%' : 'No data yet';
        else txt = l.hasInput ? (pressed ? 'Pressed now' : 'Released') : 'No data yet';
        if (cap.textContent !== txt) cap.textContent = txt;
        cap.classList.toggle('active', pressed && !!l.hasInput);
      }
    }
  }

  if (ready && S.tab === 'test') {
    setGauge('tGauge', 'tFill', 'tKnob', outNorm);
    setText('tAngle', fmtSigned(roundHalfEven(outNorm * rangeDeg / 2)) + '°');
    setText('tOutput', fmtSigned(roundHalfEven(outNorm * 100)) + '%');
    setText('tRaw', String(rawSteer));
    const wait = document.getElementById('waitSteer');
    if (wait) wait.hidden = !!l.recent;

    // Drift banner
    const center = num(cfg.steerCenter), leftLock = num(cfg.steerLeft), rightLock = num(cfg.steerRight);
    const leftSpan = Math.max(center - leftLock, 1);
    const rightSpan = Math.max(rightLock - center, 1);
    const restDist = Math.abs(rawSteer - center);
    // Use the span of the side the wheel is on, not the larger side.
    const nearSpan = rawSteer < center ? leftSpan : rightSpan;
    const near = restDist < nearSpan * 0.05;
    const hasData = !!l.recent;
    const drifting = hasData && near && Math.abs(num(l.outLX)) > 400;
    const resting = hasData && near && !drifting;
    let color, ic, text;
    if (!l.hasInput) { color = 'blue'; ic = 'arrowsH'; text = 'Turn the wheel to see live values.'; }
    else if (!hasData) { color = 'blue'; ic = 'arrowsH'; text = 'No recent wheel data. Touch the wheel to check for drift.'; }
    else if (drifting) { color = 'amber-ink'; ic = 'warn'; text = 'Drift detected: the wheel is near center but macOS still gets ' + num(l.outLX) + '. Press Zero Center below to fix it.'; }
    else if (resting) {
      color = 'green-ink'; ic = 'checkCircle';
      text = num(l.outLX) === 0 ? 'No drift. The wheel rests at center and macOS gets zero.' : 'No drift. The wheel rests near center. macOS gets only ' + num(l.outLX) + '.';
    }
    else { color = 'blue'; ic = 'arrowsH'; text = 'Wheel is turned. Let go of the wheel so it rests straight to check drift.'; }
    const db = document.getElementById('driftBanner');
    if (db) {
      const key = color + '|' + ic + '|' + text;
      if (db.dataset.k !== key) {
        db.dataset.k = key;
        db.style.background = 'color-mix(in srgb, var(--' + color + ') 11%, transparent)';
        db.style.border = '1px solid color-mix(in srgb, var(--' + color + ') 28%, transparent)';
        db.innerHTML = '<span class="di" style="color: var(--' + color + ')">' + icon(ic, 14) + '</span><span class="dt">' + esc(text) + '</span>';
      }
    }

    // Calibration
    setText('calRaw', 'Calibrate once if the wheel pulls to one side or does not reach full lock. Raw value now: ' + rawSteer);
    // Locks need real wheel input: with no data rawSteer is 0 and a saved
    // center far from zero would otherwise enable a lock with a bogus value.
    // Each side uses its own span so a narrow side does not need to reach a
    // threshold based on the wider side.
    const canLeft = !!l.hasInput && rawSteer < center - leftSpan * 0.10;
    const canRight = !!l.hasInput && rawSteer > center + rightSpan * 0.10;
    const calWait = 'Waiting for wheel input.';
    setText('calD1', l.hasInput ? 'Zeroes the center. This also fixes drift.' : calWait);
    setText('calD2', !l.hasInput ? calWait : (canLeft ? 'At the left lock. Press to save this position.' : 'Turn further left until the button turns on.'));
    setText('calD3', !l.hasInput ? calWait : (canRight ? 'At the right lock. Press to save this position.' : 'Turn further right until the button turns on.'));
    setDisabled('zeroCenter', !l.hasInput);
    setDisabled('setLeftLock', !canLeft);
    setDisabled('setRightLock', !canRight);
    setClass('step1num', 'step-num rounded' + (l.hasInput ? '' : ' off'));
    setClass('step2num', 'step-num rounded' + (canLeft ? '' : ' off'));
    setClass('step3num', 'step-num rounded' + (canRight ? '' : ' off'));
    setText('calLeft', String(num(cfg.steerLeft)));
    setText('calCenter', String(num(cfg.steerCenter)));
    setText('calRight', String(num(cfg.steerRight)));

    // Output chips
    for (const c of BUTTON_CONTROLS) {
      const chip = document.getElementById('bc' + c.idx);
      const fill = document.getElementById('bcf' + c.idx);
      const lbl = document.getElementById('bcl' + c.idx);
      if (!chip) continue;
      const active = outputPressed(c);
      chip.classList.toggle('on', active);
      if (fill) fill.style.width = (outputLevel(c) * 100) + '%';
      if (lbl) lbl.style.color = active ? '#fff' : 'var(--text)';
    }
    // Pedals
    for (const c of PEDAL_CONTROLS) {
      const level = outputLevel(c);
      const bar = document.getElementById('pb' + c.idx);
      if (bar) bar.style.width = (level * 100) + '%';
      setText('pv' + c.idx, Math.round(level * 100) + '%');
    }
    // Raw data
    setText('rawGip', '0x' + (num(l.gip) & 0xFFFF).toString(16).toUpperCase().padStart(4, '0'));
    setText('rawGas', String(num(l.rawGas)));
    setText('rawBrake', String(num(l.rawBrake)));
    setText('rawHid', '0x' + (num(l.hid) & 0xFFFF).toString(16).toUpperCase().padStart(4, '0'));
    setText('rawLtRt', num(l.lt) + ' / ' + num(l.rt));
    setText('rawPackets', String(num(l.packets)));
  }
}
function setText2(el, text) { if (el.textContent !== text) el.textContent = text; }
function setClass(id, cls) { const el = document.getElementById(id); if (el && el.className !== cls) el.className = cls; }
function setDisabled(id, off) { const el = document.getElementById(id); if (el) el.disabled = !!off; }
function announce(text) {
  const el = document.getElementById('srStatus');
  if (!el) return;
  // Identical text must still change the node so screen readers announce it
  // again: append a no-break space and alternate on repeat.
  el.textContent = el.textContent === text ? text + '\u00a0' : text;
}
function logLineCount(logs) {
  if (!logs) return 0;
  const s = String(logs).replace(/\n$/, '');
  return s.length ? s.split('\n').length : 0;
}

function scrollLogBottom() {
  const box = document.getElementById('logBox');
  if (box) box.scrollTop = box.scrollHeight;
}
function toggleJump() {
  const b = document.getElementById('jumpLatest');
  if (!b) return;
  if (followTail && document.activeElement === b) {
    // Hand focus back to the log before the focused button is hidden.
    const box = document.getElementById('logBox');
    if (box) box.focus({ preventScroll: true });
  }
  b.hidden = followTail;
}
// A log that now fits on screen cannot be scrolled up: turn follow-tail back
// on and hide "Jump to latest" (replacing the text fires no scroll event).
function maybeFollowShortLog() {
  if (followTail) return;
  const box = document.getElementById('logBox');
  if (box && box.scrollHeight <= box.clientHeight + 4) { followTail = true; toggleJump(); }
}
function updateLogs() {
  const pre = document.getElementById('logText');
  if (!pre) return;
  const logs = typeof S.logs === 'string' ? S.logs : '';
  const text = logs.length ? logs : 'Loading logs…';
  if (pre.textContent !== text) {
    pre.textContent = text;
    setText('logLines', logLineCount(logs) + ' lines');
    if (followTail) scrollLogBottom();
    else maybeFollowShortLog();
  }
}
function updateAlert(msg) {
  if (typeof msg !== 'undefined') {
    if (msg === null || msg === undefined || msg === '') {
      // Rust confirmed there is no alert: a later alert with the same text
      // must show again.
      dismissedAlerts.clear();
      openAlerts.clear();
      S.alert = null;
    } else if (!dismissedAlerts.has(msg)) {
      S.alert = msg;
      openAlerts.add(msg);
    }
  }
  const a = document.getElementById('alert');
  const m = document.getElementById('alertMsg');
  if (!a) return;
  const rootEl = document.getElementById('root');
  if (S.alert) {
    const wasHidden = a.hidden;
    const changed = m.textContent !== S.alert;
    if (changed) m.textContent = S.alert;
    a.hidden = false;
    if (wasHidden) {
      // Remember where focus was BEFORE the page becomes inert, so closing
      // the dialog returns it there (WKWebView may blur inert controls).
      const active = document.activeElement;
      alertReturnFocus = (active && active !== document.body && document.contains(active) && !a.contains(active)) ? active : null;
    }
    // The page behind an open alert is inert: keyboard, pointer and assistive
    // tech cannot reach it until the alert closes.
    if (rootEl) rootEl.inert = true;
    if (wasHidden) {
      const box = a.querySelector('.alert-box');
      if (box) box.scrollTop = 0;
      const ok = document.getElementById('alertOk');
      if (ok) ok.focus();
      // A long message can make focus scroll the box: show the top first.
      if (box) box.scrollTop = 0;
    } else if (changed) {
      // A replaced message must reach screen readers too.
      announce(S.alert);
    }
  } else if (!a.hidden) {
    a.hidden = true;
    if (rootEl) rootEl.inert = false;
    restoreAlertFocus();
  }
}

// Give focus back to the control that had it before the alert, or to the
// selected tab (or first enabled button) when that control is gone.  When
// nothing can take focus (for example a setup screen with only a spinner),
// move focus out of the hidden dialog.
function restoreAlertFocus() {
  const el = alertReturnFocus;
  alertReturnFocus = null;
  if (el && el.isConnected && !el.disabled && el.offsetParent !== null) { el.focus({ preventScroll: true }); return; }
  const fallback = document.querySelector('.tab-btn.sel') || document.querySelector('#root button:not([disabled])');
  if (fallback) { fallback.focus({ preventScroll: true }); return; }
  const a = document.getElementById('alert');
  const active = document.activeElement;
  if (a && active && a.contains(active) && typeof active.blur === 'function') active.blur();
}

// Close the alert at once; a push that was already in flight with the same
// text must not pop it open again before Rust confirms the dismissal.
function dismissAlert() {
  if (!S.alert) return;
  dismissedAlerts.add(S.alert);
  openAlerts.forEach(m => dismissedAlerts.add(m));
  openAlerts.clear();
  S.alert = null;
  const a = document.getElementById('alert');
  const wasOpen = a && !a.hidden;
  if (a) a.hidden = true;
  // The page must be reachable again before focus returns to it.
  const rootEl = document.getElementById('root');
  if (rootEl) rootEl.inert = false;
  if (wasOpen) restoreAlertFocus();
  send({ cmd: 'dismissAlert' });
}

function render() {
  const root = document.getElementById('root');
  if (!root) return;
  // Remember whether keyboard focus was inside the view that is rebuilt, so
  // a Rust-driven change (tab, setup, info) does not drop focus to <body>.
  const active = document.activeElement;
  const focusInView = !!(active && active !== document.body && active.dataset && root.contains(active));
  const focusTab = focusInView && active.closest ? active.closest('.tab-btn') : null;
  const focusId = focusInView ? active.id : '';
  const focusPick = focusInView && active.dataset.pick !== undefined ? active.dataset.pick : null;
  const focusSlider = focusInView && active.dataset.slider ? active.dataset.slider : null;
  const ready = S.setup && S.setup.kind === 'ready';
  // Rebuilding the view creates a new log box; keep the reading position when
  // the user scrolled up (follow-tail off).
  const oldBox = ready && S.tab === 'logs' ? document.getElementById('logBox') : null;
  const oldScroll = oldBox && !followTail ? oldBox.scrollTop : 0;
  root.innerHTML = ready ? mainView() : setupView();
  if (ready && S.tab === 'logs') {
    toggleJump();
    const logs = typeof S.logs === 'string' ? S.logs : '';
    const pre = document.getElementById('logText');
    if (pre) pre.textContent = logs.length ? logs : 'Loading logs…';
    setText('logLines', logLineCount(logs) + ' lines');
    if (followTail) {
      // Scroll now (so the first frame is already at the bottom) and again
      // after layout settles.
      scrollLogBottom();
      requestAnimationFrame(scrollLogBottom);
    } else if (oldScroll > 0) {
      const nb = document.getElementById('logBox');
      if (nb) {
        nb.scrollTop = oldScroll;
        requestAnimationFrame(function () {
          const again = document.getElementById('logBox');
          if (again && !followTail) again.scrollTop = oldScroll;
        });
      }
    }
    maybeFollowShortLog();
  }
  syncAllUi();
  updateLive();
  updateAlert();
  if (focusInView) {
    let target = null;
    if (focusTab) target = document.querySelector('.tab-btn.sel');
    else if (focusPick !== null) target = document.querySelector('select[data-pick="' + focusPick + '"]');
    else if (focusSlider) target = document.querySelector('input[data-slider="' + focusSlider + '"]');
    else if (focusId) target = document.getElementById(focusId);
    // The remembered control may be gone (for example a select on the tab
    // that Rust just left): fall back to the selected tab.
    if (!target) target = document.querySelector('.tab-btn.sel');
    if (target && document.activeElement !== target) target.focus({ preventScroll: true });
  }
}

// ---------- Incoming state from Rust ----------

function shellSig() {
  return JSON.stringify([S.tab, S.setup, S.info, S.version]);
}

function applyPush(p, force) {
  if (!p) return;
  if (p.version) S.version = p.version;
  // Only a newer epoch replaces the config; a delayed older push is ignored.
  if (p.config && p.epoch > S.epoch) { S.epoch = p.epoch; S.config = mergeConfig(p.config); syncAllUi(); }
  if (p.logs !== null && p.logs !== undefined) { S.logs = typeof p.logs === 'string' ? p.logs : ''; S.logEpoch = p.logEpoch; }
  updateAlert(p.alert);
  if (dragging) {
    pendingPush = p;
    S.live = p.live || S.live;
    updateLive();
    return;
  }
  // Take the tab from Rust only when Rust changed it. A push that was in
  // flight while the user clicked a tab must not flip the view back: while a
  // click waits for Rust's answer, only that answer may change the tab.
  if (p.tab && TABS.some(t => t.id === p.tab)) {
    if (pendingTab && Date.now() - pendingTabAt > 1500) pendingTab = null;
    if (pendingTab) {
      if (p.tab === pendingTab) {
        pendingTab = null;
        lastPushedTab = p.tab;
      }
    } else if (lastPushedTab === null || p.tab !== lastPushedTab) {
      const prevTab = S.tab;
      S.tab = p.tab;
      lastPushedTab = p.tab;
      if (p.tab === 'logs' && prevTab !== 'logs') followTail = true;
    }
  }
  const nextSaved = !!p.savedFlash;
  const nextCopy = !!p.copyFlash;
  if (nextSaved && !S.savedFlash) announce('Saved to driver');
  if (nextCopy && !S.copyFlash) announce('Logs copied');
  const flags = JSON.stringify([!!p.hasUnsaved, nextSaved, nextCopy]);
  const nextSetup = p.setup || { kind: 'checking' };
  const nextInfo = p.info || null;
  const shell = JSON.stringify([S.tab, nextSetup, nextInfo, S.version]);
  if (force || shell !== lastShell) {
    // Setup, wheel identity, version or tab changed: rebuild the window.
    lastShell = shell;
    lastFlags = flags;
    S.setup = nextSetup;
    S.info = nextInfo;
    S.hasUnsaved = !!p.hasUnsaved;
    S.savedFlash = !!p.savedFlash;
    S.copyFlash = !!p.copyFlash;
    render();
  } else if (flags !== lastFlags) {
    // Only the top bar changed (unsaved dot, saved/copied flash): update it
    // in place so the scroll position and the open tab never jump.
    lastFlags = flags;
    S.hasUnsaved = !!p.hasUnsaved;
    S.savedFlash = !!p.savedFlash;
    S.copyFlash = !!p.copyFlash;
    const ta = document.getElementById('topbarActions');
    if (ta) {
      // Keep keyboard focus on the button that was rebuilt (Save / Copy Logs).
      const active = document.activeElement;
      const keepId = (active && ta.contains(active)) ? active.id : '';
      ta.innerHTML = topbarActionsHtml();
      if (keepId) { const el = document.getElementById(keepId); if (el) el.focus({ preventScroll: true }); }
    }
  }
  S.live = p.live || S.live;
  updateLive();
  updateLogs();
}

window.__hPush = function (p) {
  try { applyPush(p, false); } catch (e) { if (window.console) console.error(e); }
};

// ---------- Events ----------

function onDragEnd() {
  if (!dragging) return;
  dragging = false;
  if (pendingPush) {
    const p = pendingPush;
    pendingPush = null;
    // Do not force a full rebuild here: it would reset the scroll position.
    applyPush(p, false);
  }
  // A buffered push may have advanced the epoch while the slider skipped its
  // thumb update during the drag: re-sync the controls now the drag is over.
  syncConfigUi(true);
  updateLive();
}

document.addEventListener('pointerdown', function (e) {
  const t = e.target;
  if (t && t.closest && t.closest('input[type=range]')) dragging = true;
});
window.addEventListener('pointerup', onDragEnd);
window.addEventListener('pointercancel', onDragEnd);
// A release outside the window (Cmd+Tab while dragging) must not leave the
// drag flag set: flush the buffered push when the window loses focus.
window.addEventListener('blur', onDragEnd);

// Arrow keys move between tabs (roving tabindex: only the selected tab is a Tab stop).
document.addEventListener('keydown', function (e) {
  const tb = e.target && e.target.closest ? e.target.closest('.tab-btn') : null;
  if (!tb || S.alert || e.metaKey || e.ctrlKey || e.altKey) return;
  const cur = TABS.findIndex(x => x.id === tb.dataset.tab);
  if (cur < 0) return;
  let next = -1;
  if (e.key === 'ArrowRight' || e.key === 'ArrowDown') next = (cur + 1) % TABS.length;
  else if (e.key === 'ArrowLeft' || e.key === 'ArrowUp') next = (cur - 1 + TABS.length) % TABS.length;
  else if (e.key === 'Home') next = 0;
  else if (e.key === 'End') next = TABS.length - 1;
  if (next < 0) return;
  e.preventDefault();
  const want = TABS[next].id;
  if (S.tab !== want) {
    S.tab = want;
    pendingTab = want;
    pendingTabAt = Date.now();
    if (want === 'logs') followTail = true;
    render();
    lastShell = shellSig();
    lastFlags = JSON.stringify([S.hasUnsaved, S.savedFlash, S.copyFlash]);
    send({ cmd: 'tab', tab: want });
  }
  const nb = document.querySelector('.tab-btn[data-tab="' + want + '"]');
  if (nb) nb.focus({ preventScroll: true });
});

document.addEventListener('keydown', function (e) {
  if (S.alert) {
    if (e.key === 'Escape') { dismissAlert(); return; }
    if (e.key === 'Tab') {
      // Keep keyboard focus inside the alert dialog.
      e.preventDefault();
      const ok = document.getElementById('alertOk');
      if (ok) ok.focus();
      return;
    }
    // While the dialog is open no shortcut or plain key acts on the app
    // behind it (Enter / Space on the focused OK button still clicks it).
    return;
  }
  if (!e.metaKey || e.ctrlKey || e.altKey || e.shiftKey) return;
  const k = String(e.key || '').toLowerCase();
  if (k === 's') { e.preventDefault(); send({ cmd: 'save' }); }
  else if (k === 'q') { e.preventDefault(); send({ cmd: 'quit' }); }
});

document.addEventListener('mousedown', function (e) {
  if (e.button !== 0) return;
  const t = e.target;
  if (!t || !t.closest) return;
  if (t.closest('button, select, input, textarea, pre, .log-box, .alert-box')) return;
  if (t.closest('.sidebar-top, .topbar, .setup-drag')) send({ cmd: 'drag' });
});

document.addEventListener('click', function (e) {
  const t = e.target;
  if (!t || !t.closest) return;
  const tabBtn = t.closest('[data-tab]');
  if (tabBtn) {
    const tab = tabBtn.dataset.tab;
    if (S.tab !== tab) {
      S.tab = tab;
      pendingTab = tab;
      pendingTabAt = Date.now();
      if (tab === 'logs') followTail = true;
      render();
      lastShell = shellSig();
      lastFlags = JSON.stringify([S.hasUnsaved, S.savedFlash, S.copyFlash]);
    }
    send({ cmd: 'tab', tab: tab });
    // render() rebuilds the sidebar; keep focus on the selected tab.
    const nb = document.querySelector('.tab-btn[data-tab="' + tab + '"]');
    if (nb && document.activeElement !== nb) nb.focus({ preventScroll: true });
    return;
  }
  const preset = t.closest('[data-deg]');
  if (preset) {
    const deg = Number(preset.dataset.deg);
    applyConfigLocal({ rangeDeg: deg });
    send({ cmd: 'config', patch: { rangeDeg: deg } });
    // Force the slider to follow the preset even when it still has focus
    // (WKWebView keeps focus on the range input after a click on a button).
    syncConfigUi(true); updateLive();
    return;
  }
  const btn = t.closest('button');
  if (!btn) return;
  switch (btn.id) {
    case 'saveBtn': send({ cmd: 'save' }); break;
    case 'copyLogs': send({ cmd: 'copyLogs' }); break;
    case 'resetAll': send({ cmd: 'resetAll' }); break;
    case 'resetSteering': send({ cmd: 'resetSteering' }); break;
    case 'resetCalibration': send({ cmd: 'resetCalibration' }); break;
    case 'zeroCenter': send({ cmd: 'zeroCenter' }); break;
    case 'setLeftLock': send({ cmd: 'setLeftLock' }); break;
    case 'setRightLock': send({ cmd: 'setRightLock' }); break;
    case 'refreshLogs': send({ cmd: 'refreshLogs' }); break;
    case 'clearLog': send({ cmd: 'clearDriverLog' }); break;
    case 'jumpLatest': {
      followTail = true;
      const box = document.getElementById('logBox');
      if (box) box.focus({ preventScroll: true });
      toggleJump();
      scrollLogBottom();
      break;
    }
    case 'installDriver': send({ cmd: 'installDriver' }); break;
    case 'checkAgain': send({ cmd: 'checkAgain' }); break;
    case 'continueBtn': send({ cmd: 'continue' }); break;
    case 'restartMac': send({ cmd: 'restartMac' }); break;
    case 'alertOk': dismissAlert(); break;
  }
});

document.addEventListener('change', function (e) {
  const t = e.target;
  if (t && t.matches && t.matches('select[data-pick]')) {
    const idx = Number(t.dataset.pick);
    const dst = Number(t.value);
    if (Array.isArray(S.config.remap) && idx >= 0 && idx < S.config.remap.length) S.config.remap[idx] = dst;
    syncRemapUi();
    send({ cmd: 'remap', src: idx, dst: dst });
  }
});

document.addEventListener('input', function (e) {
  const t = e.target;
  if (t && t.matches && t.matches('input[type=range][data-slider]')) {
    const k = t.dataset.slider;
    const v = Number(t.value);
    if (k === 'range') {
      const x = Math.round(v);
      applyConfigLocal({ rangeDeg: x });
      send({ cmd: 'config', patch: { rangeDeg: x } });
    } else if (k === 'sens') {
      const x = Math.round(v);
      applyConfigLocal({ sensitivity: x });
      send({ cmd: 'config', patch: { sensitivity: x } });
    } else if (k === 'dz') {
      const x = Math.round(v * 10);
      applyConfigLocal({ deadzonePct10: x });
      send({ cmd: 'config', patch: { deadzonePct10: x } });
    }
    syncConfigUi();
    updateLive();
  }
});

document.addEventListener('scroll', function (e) {
  const box = e.target;
  if (!box || box.id !== 'logBox') return;
  const atBottom = box.scrollTop + box.clientHeight >= box.scrollHeight - 24;
  if (atBottom !== followTail) {
    followTail = atBottom;
    toggleJump();
  }
}, true);

window.addEventListener('resize', function () {
  updateLive();
  const box = document.getElementById('logBox');
  if (box) {
    if (followTail) scrollLogBottom();
    else maybeFollowShortLog();
  }
});

// Tell Rust the page is loaded so it resends the full log snapshot, and make
// sure the next push rebuilds the whole view even if an earlier push ran
// before the page was ready.
function notifyUiReady() {
  lastShell = '';
  lastFlags = '';
  send({ cmd: 'uiReady' });
}
if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', notifyUiReady);
} else {
  notifyUiReady();
}
