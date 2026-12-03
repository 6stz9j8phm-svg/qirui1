/* 哈基瑞 网页版（iPhone Safari 可直接用）
   协议与 Swift 版一致：Chery UAA 登录 → TSP 票 → Lion 车控（HMAC 签名）→ seq 回执轮询 */
'use strict';

const C = window.HJCrypto;
const UAA = 'https://uaa2c.chery.cn';
const CAR = 'https://mobile-consumer-sapp.chery.cn/web/chery/car-service';
const LION = 'https://app-lioncloud.mychery.com';

const S = {
  store: JSON.parse(localStorage.getItem('hj.session') || '{}'),
  vehicles: [],
  catalog: null,
  vehicle: null,
  log: [],
  tsp: null
};

const $ = (sel) => document.querySelector(sel);
const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) =>
  ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

function save() { localStorage.setItem('hj.session', JSON.stringify(S.store)); }
function toast(msg) {
  const el = $('#toast');
  el.textContent = msg;
  el.classList.add('show');
  clearTimeout(el._t);
  el._t = setTimeout(() => el.classList.remove('show'), 3200);
}
function logLine(t) {
  const d = new Date();
  S.log.unshift(`[${d.toTimeString().slice(0, 8)}] ${t}`);
  if (S.log.length > 60) S.log.pop();
  renderLog();
}

/* ---------- 网络（走本地代理绕开跨域） ---------- */
async function call(url, { method = 'POST', headers = {}, body } = {}) {
  const res = await fetch('/proxy?u=' + encodeURIComponent(url), {
    method,
    headers: Object.assign({ 'Content-Type': 'application/json; charset=utf-8', 'User-Agent': 'okhttp/5.2.1' }, headers),
    body: body === undefined ? undefined : (typeof body === 'string' ? body : JSON.stringify(body))
  });
  const text = await res.text();
  let json = null;
  try { json = text ? JSON.parse(text) : null; } catch (e) { /* 非 JSON */ }
  return { status: res.status, json, text };
}

function pick(keys, any) {
  if (!any || typeof any !== 'object') return '';
  if (Array.isArray(any)) {
    for (const v of any) { const r = pick(keys, v); if (r) return r; }
    return '';
  }
  for (const k of keys) {
    const v = any[k];
    if (v !== undefined && v !== null && v !== '') return typeof v === 'object' ? '' : String(v);
  }
  for (const k of Object.keys(any)) { const r = pick(keys, any[k]); if (r) return r; }
  return '';
}
function dicts(any) {
  if (Array.isArray(any)) return any.filter((x) => x && typeof x === 'object');
  if (any && typeof any === 'object') {
    for (const k of ['data', 'list', 'records', 'rows', 'body']) {
      if (Array.isArray(any[k])) return any[k];
    }
    for (const k of ['data', 'body']) if (any[k]) { const r = dicts(any[k]); if (r.length) return r; }
  }
  return [];
}

/* ---------- 签名 ---------- */
function flatten(v) {
  if (v === null || v === undefined) return '';
  if (Array.isArray(v)) return v.map(flatten).join('&');
  if (typeof v === 'object') {
    return Object.keys(v).sort().map((k) => `${k}=${flatten(v[k])}`).join('&');
  }
  if (typeof v === 'boolean') return v ? 'true' : 'false';
  return String(v);
}
function randomId(n) {
  const A = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';
  let s = '';
  const buf = new Uint8Array(n);
  (window.crypto || {}).getRandomValues ? window.crypto.getRandomValues(buf) : buf.forEach((_, i) => buf[i] = Math.random() * 256);
  for (let i = 0; i < n; i++) s += A[buf[i] % 62];
  return s;
}
function lionSign(body) {
  const secret = S.store.secretKey || '';
  const timestamp = String(Date.now());
  const nonce = randomId(16);
  const parts = Object.keys(body).sort()
    .filter((k) => body[k] !== null && body[k] !== undefined)
    .map((k) => `${k}=${flatten(body[k])}`);
  parts.push(`secretKey=${secret}`, `nonce=${nonce}`, `timestamp=${timestamp}`, 'x-App-Id=chery');
  const sign = C.hmacB64Upper(secret, parts.join('&'));
  return { timestamp, nonce, sign };
}

function lionHeaders(body) {
  const { timestamp, nonce, sign } = lionSign(body);
  const h = {
    'userId': S.tsp ? S.tsp.userId : '',
    'Authorization': S.tsp ? S.tsp.sdkToken : '',
    'x-sermant-group': '',
    'x-App-Id': 'chery',
    'x-App-Sys': 'Android',
    'x-App-Sys-Version': S.store.sysVersion || '16',
    'x-Mobile-Model': S.store.mobileModel || 'iPhone',
    'timestamp': timestamp,
    'nonce': nonce,
    'sign': sign,
    'Content-Type': 'application/json; charset=UTF8'
  };
  if (S.store.controlPassword) h['x-Rc-Pwd'] = S.store.controlPassword;
  return h;
}

async function lionPost(path, payload) {
  const body = Object.assign({}, payload);
  const r = await call(LION + path, { headers: lionHeaders(body), body });
  const code = pick(['code', 'resultCode'], r.json);
  const msg = pick(['msg', 'message', 'resultMessage'], r.json);
  const inner = r.json && typeof r.json === 'object' ? (r.json.body || r.json) : null;
  return { status: r.status, code, msg, body: inner, raw: r };
}

/* ---------- 登录 ---------- */
async function sendSms(phone) {
  const r = await call(`${UAA}/api/v1/common/mobile/sms`, { body: { mobile: phone, template: 'login' } });
  if (r.status >= 300) throw new Error('发送验证码失败：' + (pick(['message', 'msg'], r.json) || r.status));
  toast('验证码已发送');
}

async function loginSms(phone, code) {
  const r = await call(`${UAA}/api/v1/uaa/mobile/mobile-code-login`, { body: { mobile: phone, verificationCode: code } });
  if (r.status >= 300) throw new Error('登录失败：' + (pick(['message', 'msg'], r.json) || r.status));
  return tokens(r.json);
}

async function loginPassword(phone, password) {
  const s = await call(`${UAA}/api/v1/common/secret`, { body: { algorithm: 'aes', username: phone } });
  if (s.status >= 300) throw new Error('获取登录密钥失败：' + (pick(['message'], s.json) || s.status));
  const random = pick(['random'], s.json), iv = pick(['iv'], s.json);
  if (!random || !iv) throw new Error('密钥响应缺少 random / iv');
  const enc = C.aesCbcB64(password + '|' + random, random, iv);
  const r = await call(`${UAA}/api/v1/uaa/mobile/token/secret/app`,
    { body: { username: phone, password: enc, client_id: 'bigapp' } });
  if (r.status >= 300) throw new Error('密码登录失败：' + (pick(['message', 'msg'], r.json) || r.status));
  return tokens(r.json);
}

function tokens(json) {
  const access = pick(['access_token', 'accessToken', 'token'], json);
  const refresh = pick(['refresh_token', 'refreshToken'], json);
  if (!access) throw new Error('响应里没有 access_token');
  return { access, refresh };
}

async function loadVehicles() {
  const r = await call(`${CAR}/v2/car-manage/list`, { headers: authHeader(), body: {} });
  if (r.status >= 300) throw new Error('拉取车辆失败：' + (pick(['message'], r.json) || r.status));
  S.vehicles = dicts(r.json).map((row) => ({
    vin: pick(['vin', 'VIN'], row),
    name: pick(['vehicleName', 'nickName', 'carName', 'name'], row) || '我的车',
    model: pick(['modelName', 'seriesName'], row),
    plate: pick(['plateNumber', 'plateNo', 'licensePlate'], row)
  })).filter((v) => v.vin);
  renderGarage();
}

function authHeader() {
  const t = S.store.accessToken || '';
  return { Authorization: t.startsWith('Bearer') ? t : 'Bearer ' + t };
}

async function ensureTsp(vin) {
  if (S.tsp && S.tsp.vin === vin && S.tsp.expireAt > Date.now()) return S.tsp;
  const r = await call(`${CAR}/v2/car-appsdk/getTspSdkToken`, { headers: authHeader(), body: { vin } });
  if (r.status >= 300) throw new Error('换 TSP 票失败：' + (pick(['message'], r.json) || r.status));
  const sdkToken = pick(['sdkToken', 'token'], r.json);
  if (!sdkToken) throw new Error('响应里没有 sdkToken');
  S.tsp = { vin, userId: pick(['userId', 'stspUserId'], r.json), sdkToken, expireAt: Date.now() + 1500e3 };
  return S.tsp;
}

/* ---------- 车控 ---------- */
const CODE_MSG = {
  A00082: '上一条指令还没结束', A00083: '车辆不存在（VIN 或票不对）',
  A00088: '这台车不在新通道上，车控还没接', A00877: '签名被拒，密钥可能已轮换',
  A08980: '本车没有这项权限', A00079: '车辆执行失败'
};
const SLOW = new Set(['cooling_control', 'heating_control', 'vehicle_standby', 'pet_mode', 'battery_pack_heat', 'refrigerator_control']);

async function sendControl(control, fields) {
  const vin = S.vehicle.vin;
  await ensureTsp(vin);
  const payload = Object.assign({}, control.constants || {}, fields, { vin });

  try { await lionPost('/asc/v1/vc/wakeup', { vin }); } catch (e) { /* 车可能已在线 */ }

  const reply = await lionPost(control.path, payload);
  if (CODE_MSG[reply.code]) {
    const m = `${CODE_MSG[reply.code]}（code=${reply.code}）`;
    logLine(`${control.label} → 被拒：${m}`);
    toast(`${control.label}：${m}`);
    return false;
  }

  const seq = pick(['seq', 'commandSeq'], reply.body);
  if (!seq) {
    const m = '服务端没确认动作，也没有可回读的车况字段。请到车边确认。';
    logLine(`${control.label} → ambiguous（${reply.msg || 'no seq'}）`);
    toast(`${control.label}：${m}`);
    return false;
  }

  const deadline = Date.now() + (SLOW.has(control.key) ? 45000 : 30000);
  while (Date.now() < deadline) {
    await new Promise((r) => setTimeout(r, 2000));
    let r;
    try { r = await lionPost('/asd/v1/vehicle/control/result', { vin, seq }); }
    catch (e) { continue; }

    if (CODE_MSG[r.code]) {
      logLine(`${control.label} → ${CODE_MSG[r.code]}（${r.code}）`);
      toast(`${control.label}：${CODE_MSG[r.code]}`);
      return false;
    }
    const state = terminalFromBody(r.body);
    if (state === 'ok') { logLine(`${control.label} → 已执行 [seq=${seq}]`); toast(`${control.label}：已执行`); return true; }
    if (state === 'fail') { logLine(`${control.label} → 车辆执行失败 [seq=${seq}]`); toast(`${control.label}：车辆执行失败`); return false; }
  }
  logLine(`${control.label} → 超时，没拿到回执 [seq=${seq}]`);
  toast(`${control.label}：车辆没回报结果，指令可能已经执行。请到车边确认。`);
  return false;
}

function terminalFromBody(body) {
  if (!body || typeof body !== 'object') return '';
  const keys = ['result', 'status', 'state', 'execResult', 'controlResult', 'executeResult', 'resultCode', 'cmdResult'];
  for (const k of keys) {
    const v = pick([k], body);
    if (!v) continue;
    const s = v.toLowerCase();
    if (['1', 'ok', 'success', 'finish', 'finished', 'done'].includes(s)) return 'ok';
    if (['2', 'processing', 'pending', 'running'].includes(s)) return '';
    if (['3', 'fail', 'failed', 'error'].includes(s)) return 'fail';
  }
  if (pick(['execTime', 'finishTime', 'reportTime'], body)) return 'ok';
  return '';
}

async function loadSnapshot() {
  await ensureTsp(S.vehicle.vin);
  const r = await lionPost('/asd/v1/rt/data', { vin: S.vehicle.vin });
  logLine(`车况 → ${r.msg || r.code || r.status}`);
  return r.body;
}

const SNAP = [
  ['electricitySurplus', '电量', '%'], ['mileageSurplus', '续航', 'km'],
  ['pureElectricRange', '纯电续航', 'km'], ['oilSurplus', '油量', '%'],
  ['odometer', '总里程', 'km'], ['batteryTemperature', '电池温度', '℃'],
  ['inCarTemperature', '车内温度', '℃'], ['lAreaTemp', '空调设定', '℃'],
  ['doorLock', '车门锁', ''], ['liftgateState', '尾门', ''], ['sunroofState', '天窗', ''],
  ['frontLeftWindowState', '左前窗', ''], ['frontRightWindowState', '右前窗', ''],
  ['backLeftWindowState', '左后窗', ''], ['backRightWindowState', '右后窗', ''],
  ['leftFrontTyrekPa', '左前胎压', 'kPa'], ['rightFrontTyrekPa', '右前胎压', 'kPa'],
  ['leftRearTyrekPa', '左后胎压', 'kPa'], ['rightRearTyrekPa', '右后胎压', 'kPa'],
  ['engineState', '发动机', ''], ['sentinelMode', '哨兵模式', ''],
  ['acquisitionTime', '采集时间', '']
];

/* ---------- 渲染 ---------- */
function render() {
  const logged = !!S.store.accessToken;
  $('#view-login').hidden = logged;
  $('#view-main').hidden = !logged;
  if (logged) renderGarage();
}

function renderLog() {
  const el = $('#log');
  if (!el) return;
  el.innerHTML = S.log.length
    ? S.log.map((l) => `<div class="logline">${esc(l)}</div>`).join('')
    : '<div class="muted">还没有下发记录</div>';
}

function renderGarage() {
  const el = $('#vehicles');
  if (!el) return;
  el.innerHTML = S.vehicles.length
    ? S.vehicles.map((v, i) => `
        <button class="card veh" data-i="${i}">
          <div class="veh-name">${esc(v.name)}</div>
          <div class="muted">${esc([v.model, v.plate].filter(Boolean).join(' · '))}</div>
          <div class="vin">${esc(v.vin)}</div>
        </button>`).join('')
    : '<div class="muted">还没有车辆，点右上角刷新</div>';
  el.querySelectorAll('.veh').forEach((b) => {
    b.onclick = () => openVehicle(S.vehicles[+b.dataset.i]);
  });
}

async function openVehicle(v) {
  S.vehicle = v;
  S.store.vin = v.vin; save();
  $('#garage').hidden = true;
  $('#vehicle').hidden = false;
  $('#veh-title').textContent = v.name;
  renderControls();
  renderLog();
}

function renderControls() {
  const byCat = { energy: '能量', body: '车身', cabin: '座舱', assist: '辅助' };
  const groups = {};
  for (const c of S.catalog) (groups[c.category] = groups[c.category] || []).push(c);
  $('#controls').innerHTML = Object.keys(byCat).map((cat) => {
    const list = groups[cat] || [];
    if (!list.length) return '';
    return `<h3>${byCat[cat]}</h3><div class="grid">${list.map((c) => `
      <button class="ctl ${c.dangerous ? 'danger' : ''}" data-key="${esc(c.key)}">
        <span>${esc(c.label)}</span>${c.dangerous ? '<i>高风险</i>' : ''}
      </button>`).join('')}</div>`;
  }).join('');
  $('#controls').querySelectorAll('.ctl').forEach((b) => {
    b.onclick = () => openControl(S.catalog.find((c) => c.key === b.dataset.key));
  });
}

function openControl(control) {
  const fields = Object.keys(control.fields || {}).sort().map((name) => {
    const f = control.fields[name];
    const allowed = f.allowedValues || [];
    if (allowed.length) {
      return `<label class="row"><span>${esc(name)}</span>
        <select data-f="${esc(name)}" data-t="string">
          <option value="">未填</option>
          ${allowed.map((v) => `<option value="${esc(v)}">${esc(v)}</option>`).join('')}
        </select></label>`;
    }
    return `<label class="row"><span>${esc(name)}</span>
      <input data-f="${esc(name)}" data-t="${f.type === 'integer' ? 'int' : 'string'}"
             inputmode="${f.type === 'integer' ? 'numeric' : 'text'}" placeholder="值"></label>`;
  }).join('');

  const consts = Object.keys(control.constants || {}).map((k) =>
    `<div class="row"><span>${esc(k)}</span><b>${esc(control.constants[k])}</b></div>`).join('');

  $('#sheet-body').innerHTML = `
    <div class="sheet-title">${esc(control.label)}</div>
    <div class="vin">${esc(control.path)}</div>
    ${fields || '<div class="muted">这条指令不需要参数</div>'}
    ${consts}
    <button id="do-send" class="primary ${control.dangerous ? 'danger' : ''}">
      ${control.dangerous ? '确认下发（高风险）' : '下发指令'}</button>
    <button id="do-cancel" class="ghost">取消</button>`;

  $('#sheet').hidden = false;
  $('#do-cancel').onclick = () => { $('#sheet').hidden = true; };
  $('#do-send').onclick = async () => {
    if (control.dangerous && !confirm(`确认下发「${control.label}」？`)) return;
    const values = {};
    $('#sheet-body').querySelectorAll('[data-f]').forEach((el) => {
      if (!el.value) return;
      values[el.dataset.f] = el.dataset.t === 'int' ? Number(el.value) : el.value;
    });
    $('#do-send').disabled = true;
    $('#do-send').textContent = '下发中…';
    try { await sendControl(control, values); }
    catch (e) { toast(e.message); logLine(`${control.label} ✗ ${e.message}`); }
    $('#sheet').hidden = true;
  };
}

async function showSnapshot() {
  $('#sheet-body').innerHTML = `<div class="sheet-title">车况</div><div class="muted">读取中…</div>`;
  $('#sheet').hidden = false;
  $('#do-cancel') && ($('#do-cancel').onclick = () => { $('#sheet').hidden = true; });
  try {
    const body = await loadSnapshot();
    const rows = SNAP.map(([k, label, unit]) => {
      const v = pick([k], body);
      return v ? `<div class="row"><span>${label}</span><b>${esc(v)}${unit ? ' ' + unit : ''}</b></div>` : '';
    }).join('');
    $('#sheet-body').innerHTML = `<div class="sheet-title">车况</div>${rows || '<div class="muted">没识别到已知字段</div>'}
      <button id="do-cancel" class="ghost">关闭</button>`;
    $('#do-cancel').onclick = () => { $('#sheet').hidden = true; };
  } catch (e) {
    $('#sheet-body').innerHTML = `<div class="sheet-title">车况</div><div class="muted">${esc(e.message)}</div>
      <button id="do-cancel" class="ghost">关闭</button>`;
    $('#do-cancel').onclick = () => { $('#sheet').hidden = true; };
  }
}

/* ---------- 启动 ---------- */
async function boot() {
  S.catalog = await (await fetch('./control_catalog.json')).json()
    .then((j) => Object.keys(j.controls).map((k) => Object.assign({ key: k }, j.controls[k])))
    .catch(() => []);

  // 登录页
  let mode = 0;
  $('#tab-sms').onclick = () => { mode = 0; $('#tab-sms').classList.add('on'); $('#tab-pwd').classList.remove('on'); $('#code-row').hidden = false; $('#pwd-row').hidden = true; };
  $('#tab-pwd').onclick = () => { mode = 1; $('#tab-pwd').classList.add('on'); $('#tab-sms').classList.remove('on'); $('#code-row').hidden = true; $('#pwd-row').hidden = false; };

  let cd = 0;
  $('#send-code').onclick = async () => {
    const phone = $('#phone').value.trim();
    if (!phone) return;
    try { await sendSms(phone); cd = 60; tick(); } catch (e) { toast(e.message); }
  };
  function tick() {
    $('#send-code').disabled = cd > 0;
    $('#send-code').textContent = cd > 0 ? cd + 's' : '获取验证码';
    if (cd > 0) { cd--; setTimeout(tick, 1000); }
  }

  $('#do-login').onclick = async () => {
    const phone = $('#phone').value.trim();
    $('#do-login').disabled = true;
    try {
      const t = mode === 0
        ? await loginSms(phone, $('#code').value.trim())
        : await loginPassword(phone, $('#pwd').value);
      Object.assign(S.store, { phone, accessToken: t.access, refreshToken: t.refresh });
      if (!S.store.deviceId) S.store.deviceId = randomId(32);
      save();
      render();
      await loadVehicles();
    } catch (e) { toast(e.message); }
    $('#do-login').disabled = false;
  };

  $('#refresh').onclick = () => loadVehicles().catch((e) => toast(e.message));
  $('#to-garage').onclick = () => { $('#garage').hidden = false; $('#vehicle').hidden = true; renderGarage(); };
  $('#snapshot').onclick = showSnapshot;
  $('#logout').onclick = () => {
    S.store = { deviceId: randomId(32) }; S.vehicles = []; S.tsp = null; save(); render();
  };
  $('#save-cfg').onclick = () => {
    S.store.secretKey = $('#secretKey').value.trim();
    S.store.mobileModel = $('#mobileModel').value.trim() || 'iPhone';
    S.store.sysVersion = $('#sysVersion').value.trim() || '16';
    S.store.controlPassword = $('#controlPassword').value.trim();
    save(); toast('已保存');
  };

  $('#secretKey').value = S.store.secretKey || '';
  $('#mobileModel').value = S.store.mobileModel || 'iPhone';
  $('#sysVersion').value = S.store.sysVersion || '16';
  $('#controlPassword').value = S.store.controlPassword || '';

  render();
  if (S.store.accessToken) loadVehicles().catch((e) => toast(e.message));
}

document.addEventListener('DOMContentLoaded', boot);
