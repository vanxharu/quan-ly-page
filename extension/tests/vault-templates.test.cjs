// Tin mẫu tạo ở điện thoại và máy tính lúc máy chủ bị khoá (402): mở lại thì gộp từng mẫu, không bên nào mất, bên nào gửi trước cũng vậy.
const fs = require('fs'), vm = require('vm'), assert = require('assert/strict');
const src = fs.readFileSync(__dirname + '/../../js/vault.js', 'utf8');
const T0 = Date.now() - 1e6, tick = () => new Promise(r => setTimeout(r, 20));
function pc(cloud, initial) {
  const db = structuredClone(initial), ls = {}, st = { locked: false, writes: 0, sets: 0 };
  const DB = { get: async (k, f) => structuredClone(db[k] ?? f), set: async (k, v) => { if (k === 'templates') st.sets++; db[k] = structuredClone(v); (ls[k] || []).forEach(f => f(v)); } };
  const sb = { functions: { invoke: async (_n, { body }) => {
    if (st.locked) return { error: { message: '402', context: { status: 402, json: async () => ({}) } } };
    if (body.action === 'vault_set') for (const [k, v] of Object.entries(body.parts)) { if (k === 'tpl') st.writes++; if (!cloud[k] || v.at >= cloud[k].at) cloud[k] = structuredClone(v); }
    return { data: { data: structuredClone(cloud) } };
  } } };
  const App = { server: { sb }, userToken: 't', onLogin: [], on: (k, f) => (ls[k] ||= []).push(f), current: () => '', tabs: {} };
  vm.runInContext(src, vm.createContext({ DB, App, api: async () => ({ id: '1', name: 'V' }), toast() {}, window: {}, h: () => ({}), fmtTime: String,
    setTimeout: f => { f(); return 0; }, clearTimeout() {}, setInterval() {}, document: { hidden: false }, Date, JSON, Object, Array, Promise, String, Number, Error, Map, Set }));
  return { db, DB, App, st, sync: () => App.vault.syncNow() };
}
const ids = l => l.map(t => t.id).sort().join();
(async () => {
  const start = { templates: [{ id: 'a', content: '1' }, { id: 'b', content: '1' }, { id: 'c', content: '1' }], categories: [{ id: 'g', name: 'Giá' }], tags: [] };
  for (const restarted of [false, true]) {
    const cloud = { tpl: { at: T0, value: structuredClone(start) } };
    let A = pc(cloud, { ...start, vaultMetaV1: { user: '1', at: { tpl: T0 } } });
    await A.sync(); await tick();
    const seen = structuredClone(cloud.tpl);
    A.st.locked = true; await A.sync();
    // Máy tính lúc khoá: sửa a, thêm pc, xoá c, thêm nhóm.
    await A.DB.set('templates', [{ id: 'a', content: 'PC sửa' }, { id: 'b', content: '1' }, { id: 'pc', content: 'mới' }]); await tick();
    await A.DB.set('categories', [...A.db.categories, { id: 'g2', name: 'Mới' }]); await tick();
    if (restarted) { A = pc(cloud, A.db); }
    // Điện thoại gửi trước, chưa biết gì về bản máy tính: sửa b, thêm dt.
    const now = Date.now();
    cloud.tpl = { at: now + 5000, value: { ...seen.value, templates: [seen.value.templates[0], { id: 'b', content: 'ĐT sửa', updatedAt: now }, seen.value.templates[2], { id: 'dt', content: 'mới', updatedAt: now }], gone: {} } };
    A.st.locked = false; await A.sync(); await tick();
    for (const l of [A.db.templates, cloud.tpl.value.templates]) {
      assert.equal(ids(l), 'a,b,dt,pc'); const by = Object.fromEntries(l.map(t => [t.id, t.content]));
      assert.equal(by.a, 'PC sửa'); assert.equal(by.b, 'ĐT sửa');
    }
    assert.equal(cloud.tpl.value.categories.length, 2, 'group added on the PC is kept');
    // Không đổi gì thì không ghi lại.
    const { writes, sets } = A.st; await A.sync(); await A.sync(); await tick();
    assert.equal(A.st.writes, writes); assert.equal(A.st.sets, sets);
    // Điện thoại xoá mẫu: máy tính xoá theo, không đưa lên lại.
    cloud.tpl = { at: cloud.tpl.at + 1e4, value: { ...cloud.tpl.value, templates: cloud.tpl.value.templates.filter(t => t.id !== 'dt'), gone: { ...cloud.tpl.value.gone, dt: Date.now() } } };
    await A.sync(); await tick();
    assert.equal(ids(A.db.templates), 'a,b,pc'); assert.equal(ids(cloud.tpl.value.templates), 'a,b,pc');
  }
  // Máy tính mới cài (bộ mẫu có sẵn): nhận trọn bộ trên máy chủ, không trộn mẫu có sẵn vào.
  const cloud = { tpl: { at: T0, value: { ...start, gone: {} } } }, N = pc(cloud, { templates: [{ id: 'san' }] });
  await N.sync(); await tick(); assert.equal(ids(N.db.templates), 'a,b,c');
  console.log('PASS: templates merge after lock');
})().catch(e => { console.error(e); process.exitCode = 1; });
