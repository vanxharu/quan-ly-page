// Máy chủ bị khoá (402): máy tính không tạo đơn từ báo giá có từ trước lúc khoá (điện thoại tạo), báo giá mới thì vẫn tạo; mở lại thì hỏi trước.
const fs = require('fs'), vm = require('vm'), assert = require('assert/strict');
const src = fs.readFileSync(__dirname + '/../../js/vault.js', 'utf8');
const T0 = Date.parse('2026-12-20T00:00:00Z');
let t = T0, down = false;
class Clock extends Date { constructor(...a) { super(...(a.length ? a : [t])); } static now() { return t; } }
function machine(db = {}) {
  const DB = { get: async (k, f) => structuredClone(db[k] ?? f), set: async (k, v) => { db[k] = structuredClone(v); } };
  const sb = { functions: { invoke: async () => down ? { error: { message: 'non-2xx', context: { status: 402, json: async () => ({}) } } } : { data: { data: {} } } } };
  const App = { server: { sb }, userToken: 't', onLogin: [], on() {}, current: () => '', tabs: {} };
  vm.runInContext(src, vm.createContext({ DB, App, api: async () => ({ id: '1', name: 'V' }), toast() {}, window: {}, h: () => ({}), fmtTime: String,
    setTimeout: () => 0, clearTimeout() {}, setInterval() {}, document: { hidden: false }, Date: Clock, JSON, Object, Array, Promise, String, Number, Error, Map, Set, Math }));
  return { db, V: App.vault };
}
(async () => {
  const A = machine(); await A.V.syncNow();
  const old = { id: 'cu', at: T0 - 5000 }; assert.equal(await A.V.orderGate(old), null, 'máy chủ chạy bình thường');
  t += 3600e3; down = true; await A.V.syncNow();
  const fresh = { id: 'moi', at: t };
  assert.match((await A.V.orderGate(old)).block, /chỉ tạo đơn trên điện thoại/); assert.equal(await A.V.orderGate(fresh), null);
  t += 864e5; const B = machine(A.db); // mở lại app trong lúc khoá
  assert.ok((await B.V.orderGate(old)).block); assert.equal(await B.V.orderGate(fresh), null); assert.equal(await B.V.locked(), true);
  down = false; assert.match((await B.V.orderGate(old)).ask, /Mở app điện thoại/, 'hỏi lại máy chủ, thấy đã mở'); assert.equal(await B.V.locked(), false);
  t += 4 * 864e5; assert.equal(await B.V.orderGate(old), null);
  // Bản này chạy lần đầu khi máy chủ đã khoá sẵn: tính từ 24/12/2026.
  down = true; const C = machine(); await C.V.syncNow();
  assert.ok((await C.V.orderGate({ at: Date.parse('2026-12-23T10:00:00+07:00') })).block); assert.equal(await C.V.orderGate({ at: Date.parse('2026-12-24T10:00:00+07:00') }), null);
  console.log('PASS: vault lock'); process.exit();
})().catch(e => { console.error(e); process.exit(1); });
