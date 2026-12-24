// Kho trên PC đang cũ: sửa / huỷ trước khi đăng nhập xong không bị bản cũ đè lại; tạo đơn từ báo giá cũ thì đồng bộ trước,
// điện thoại đã tạo đơn hoặc máy chủ vừa khoá thì không tạo lần hai.
const fs = require('fs'), vm = require('vm'), assert = require('assert/strict');
const src = fs.readFileSync(__dirname + '/../../js/vault.js', 'utf8');
let t = Date.now(), cloud = {}, down = false, calls = 0, midPull = null;
class Clock extends Date { constructor(...a) { super(...(a.length ? a : [t])); } static now() { return t; } }
const tick = (ms = 5) => new Promise(r => setTimeout(r, ms));
function machine(db) {
  const on = {}, doc = {}, DB = { get: async (k, f) => structuredClone(db[k] ?? f), set: async (k, v) => { db[k] = structuredClone(v); (on[k] || []).forEach(f => f(v)); } };
  const sb = { functions: { invoke: async (_n, { body }) => { calls++;
    if (down) return { error: { message: 'non-2xx', context: { status: 402, json: async () => ({}) } } };
    if (body.action === 'vault_get') { const data = structuredClone(cloud); await midPull?.(); return { data: { data } }; }
    for (const [k, v] of Object.entries(body.parts)) if (!cloud[k] || v.at >= cloud[k].at) cloud[k] = structuredClone(v);
    return { data: { data: {} } }; } } };
  const App = { server: { sb }, userToken: 't', onLogin: [], on: (k, f) => (on[k] ||= []).push(f), current: () => '', tabs: {} };
  vm.runInContext(src, vm.createContext({ DB, App, api: async () => ({ id: '1', name: 'V' }), toast() {}, window: {}, h: () => ({}), fmtTime: String, structuredClone,
    setTimeout: (f, ms) => ms === 3000 ? (setImmediate(f), 0) : 0, clearTimeout() {}, setInterval() {}, document: { hidden: false, addEventListener: (_e, f) => { doc.vis = f; } }, Date: Clock, JSON, Object, Array, Promise, String, Number, Error, Map, Set, Math }));
  return { db, DB, V: App.vault, doc };
}
(async () => {
  const q = id => ({ id, at: t - 3600e3, updatedAt: t - 3600e3 });
  const db = { svcQuotesV1: [q('a'), q('b')], svcSettingsV1: { apiKey: 'K', prices: { 1: 10 }, packages: ['p1'] } };
  await machine(db).V.syncNow(); await tick();
  assert.equal(cloud.quotes.value.items.length, 2);

  // Mở lại app: điện thoại vừa thêm gói; chưa đăng nhập Facebook xong đã huỷ báo giá a và sửa giá.
  t += 60e3; cloud.svc = { at: t, value: { ...cloud.svc.value, packages: ['p1', 'p2'] } };
  t += 60e3; const A = machine(db); await tick();
  await A.DB.set('svcQuotesV1', db.svcQuotesV1.filter(x => x.id !== 'a')); await A.DB.set('svcSettingsV1', { ...db.svcSettingsV1, prices: { 1: 20 } }); await tick();
  t += 1000; await A.V.syncNow(); await tick();
  assert.deepEqual(db.svcQuotesV1.map(x => x.id), ['b'], 'báo giá đã huỷ không sống lại');
  assert.deepEqual([db.svcSettingsV1.prices[1], db.svcSettingsV1.packages.length], [20, 2], 'giữ giá vừa sửa trên PC và gói vừa thêm trên điện thoại');
  assert.deepEqual([cloud.svc.value.prices[1], cloud.svc.value.packages.length], [20, 2]);

  // Sửa trong lúc đang kéo kho về (mạng chậm).
  t += 60e3; const B = machine(db); await tick();
  midPull = async () => { midPull = null; t += 10; await B.DB.set('svcSettingsV1', { ...db.svcSettingsV1, prices: { 1: 30 } }); await tick(); };
  cloud.svc = { ...cloud.svc, at: t + 5 }; t += 5; await B.V.syncNow(); await tick();
  assert.equal(db.svcSettingsV1.prices[1], 30, 'giá sửa giữa lúc đồng bộ không bị đè');

  // PC để lâu, điện thoại đã tạo đơn từ báo giá b: bấm Tạo đơn thì đồng bộ trước và thấy báo giá đã hết.
  calls = 0; const b = db.svcQuotesV1[0]; assert.equal(await B.V.orderGate(b), null); assert.equal(calls, 0, 'vừa đồng bộ xong thì không hỏi lại');
  t += 8 * 60e3; cloud.quotes = { at: t, value: { items: [], gone: { b: t } } };
  assert.equal(await B.V.orderGate(b), null); assert.deepEqual(db.svcQuotesV1, [], 'biết điện thoại đã tạo đơn');
  // Máy chủ khoá lúc PC không để ý: phát hiện ngay lúc bấm.
  t += 8 * 60e3; down = true; assert.match((await B.V.orderGate({ id: 'c', at: t - 20 * 60e3 })).block, /chỉ tạo đơn trên điện thoại/);

  // Quay lại cửa sổ sau lâu thì đồng bộ một lần, bấm qua lại liên tục thì không.
  down = false; t += 11 * 60e3; calls = 0; B.doc.vis(); await tick(); const n = calls; assert.ok(n > 0); B.doc.vis(); await tick(); assert.equal(calls, n);
  console.log('PASS: vault stale'); process.exit();
})().catch(e => { console.error(e); process.exit(1); });
