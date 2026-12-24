// Gửi hàng loạt: khách đã nhận tin (đủ, thiếu ảnh, hoặc mới phần đầu tin dài) được bỏ tích, bấm gửi lại không lặp chữ; lỗi chưa gửi gì thì vẫn tích.
const fs = require('fs'), vm = require('vm'), assert = require('assert/strict');
const E = {}, logs = [], sent = [];
const mk = (p = {}) => ({ style: {}, value: '', checked: false, disabled: false, kids: [], prepend(x) { logs.push(x.textContent); }, append() {}, replaceChildren(...k) { this.kids = k; },
  querySelectorAll(q) { return this.kids.flatMap(k => k.kids || []).filter(i => i?.type === 'checkbox' && (!/checked/.test(q) || i.checked)); }, ...p });
const $ = id => E[id] ||= mk(), h = (tag, p, ...kids) => ({ tag, ...p, kids });
let tab;
const fail = { 902: { partialTextSent: true }, 903: { partialTextSent: true, unsentText: 'phần sau' }, 904: {} };
const App = { onPageChange: [], tab: (_i, t) => { tab = t; }, selected: () => [{ id: '1', name: 'P' }], crmKey: (p, n) => p + n, avatar: () => null, pageAvatarUrl: () => '', resolveVars: t => t,
  crm: { all: async () => ({}), update: async () => {} }, templates: { list: async () => [] }, recordTemplateUse: async () => {},
  sendMessage: async (_p, id) => { sent.push(id); if (fail[id]) throw Object.assign(Error('lỗi'), fail[id]); } };
const now = new Date().toISOString();
vm.runInContext(fs.readFileSync(__dirname + '/../../js/bulk.js', 'utf8'), vm.createContext({ App, $, h, icon() {}, empty: t => ({ textContent: t }), fmtTime: String, fmtShort: String, confirm: () => true, sleep: async () => {}, console, Math, Date,
  pool: (x, _n, f) => Promise.all(x.map(f)), document: { querySelector: () => ({ value: 'text' }) },
  apiPaged: async () => ['901', '902', '903', '904'].map(id => ({ updated_time: now, participants: { data: [{ id: '1' }, { id, name: 'K' + id }] }, messages: { data: [{ from: { id }, created_time: now }] } })) }));
(async () => {
  let root; tab.mount({ append: (...k) => { root = k; } });
  const find = (x, id, t) => !x || typeof x !== 'object' ? null : (id ? x.id === id : x.kids?.includes(t)) ? x : (x.kids || []).map(k => find(k, id, t)).find(Boolean);
  const card = { kids: root }; $('bk24').checked = false; $('bkText').value = 'chào'; $('bkPause').value = 0;
  await find(card, '', 'Tải khách').onclick(); await new Promise(r => setTimeout(r, 20));
  const go = async () => { sent.length = 0; find(card, 'bkStart').onclick(); await new Promise(r => setTimeout(r, 80)); return [...sent]; };
  assert.deepEqual(await go(), ['901', '902', '903', '904']);
  assert.ok(logs.some(l => /K902.*còn thiếu ảnh/.test(l))); assert.ok(logs.some(l => /K903.*phần sau/.test(l)));
  assert.deepEqual(await go(), ['904'], 'chỉ gửi lại khách chưa nhận gì');
  console.log('PASS: bulk partial');
})().catch(e => { console.error(e); process.exit(1); });
