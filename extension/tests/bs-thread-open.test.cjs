// Mở hội thoại qua khung ngầm Business Suite (giả lập): bấm khách khi trang đang tải, khách nằm sâu, đổi khách liên tục, đang đọc trước.
// Đồng hồ giả chạy nhanh nên cả bài chỉ mất vài giây; số ms in ra là thời gian giả lập.
const Module = require('module'), assert = require('assert/strict'), path = require('path'), os = require('os');
const load = Module._load; Module._load = (n, ...a) => n === 'electron' ? { clipboard: {}, nativeImage: {}, app: { getPath: () => path.join(os.tmpdir(), 'bs-open-test') } } : n === './fb-web-compose' ? { createWebCompose: () => ({}) } : load(n, ...a);
const SPEED = 40, T = setTimeout, t0 = Date.now(), now = () => t0 + (Date0() - t0) * SPEED, Date0 = Date.now.bind(Date);
global.setTimeout = (f, ms, ...a) => T(f, (ms || 0) / SPEED, ...a); global.setInterval = () => 0; Date.now = now;
const wait = ms => new Promise(r => setTimeout(r, ms));
const { createMetaAuto } = require('../../desktop/meta-auto.js');

// Trang giả: tải mất LOAD ms, danh sách chỉ vẽ 10 dòng quanh chỗ cuộn, bấm dòng thì tin hiện sau 900 ms.
function page({ LOAD = 12000, total = 40 } = {}) {
  const p = { loads: 0, clicks: [], readyAt: Infinity, top: 0, shown: '', url: '', target: '', broken: new Set() };
  const uids = Array.from({ length: total }, (_, i) => String(100001 + i)), rows = () => now() >= p.readyAt;
  const vis = u => rows() && uids.indexOf(u) >= p.top && uids.indexOf(u) < p.top + 10;
  const wc = { on() {}, isDestroyed: () => false, isLoading: () => false, getURL: () => p.url, capturePage: async () => null,
    loadURL: async u => { p.loads++; p.url = u; p.top = 0; p.shown = ''; p.readyAt = now() + LOAD; await wait(1500); },
    debugger: { on() {}, sendCommand: async (m, a) => { if (a?.type === 'mouseReleased') { const u = p.target; p.clicks.push(u); setTimeout(() => { if (!p.broken.has(u) && p.clicks.at(-1) === u) p.shown = u; }, 900); } } },
    executeJavaScript: async code => {
      if (code.includes('function findTarget')) { const u = code.match(/data-maiba-contact-id=\\"(\d+)\\"/)?.[1]; if (!vis(u)) return null; p.target = u; return { x: 1, y: 1 }; }
      if (code.includes('function readMessages')) return p.shown ? { messages: [{ text: 'tin của ' + p.shown, ts: 1 }] } : null;
      if (code.includes('function readThreads')) return rows() ? uids.slice(0, 15).map(uid => ({ uid, name: 'K' + uid, snippet: 'x', time: '1 phút' })) : [];
      if (code.includes('lib:inbox:detail_column') && code.includes('data-message-id')) return !!p.shown && code.includes(p.shown);
      if (code.includes('scrollTop +=')) { if (!rows()) return false; const o = p.top; p.top = Math.min(total - 10, p.top + 8); return p.top !== o; }
      if (code.includes('scrollTop = 0')) { p.top = 0; return; }
      if (/^!!document\.querySelector/.test(code)) return rows();
      return null;
    } };
  p.worker = { webContents: wc, ready: Promise.resolve() }; return p;
}
const make = o => { const p = page(o), pane = { webContents: { debugger: { isAttached: () => true, sendCommand: async () => {}, on() {} } } };
  return { p, a: createMetaAuto({ worker: p.worker, makeWorker: () => { throw new Error('chỉ 1 Page'); }, composer: pane, metaView: pane }) }; };
const timed = async pr => { const s = now(), r = await pr; return { ms: Math.round(now() - s), r }; };
const read = (a, uid, o) => a.readThread({ pageId: '9', uid, ...o }), said = r => r.messages?.[0]?.text || r.error;

(async () => {
  const out = [], check = (name, fn) => { try { fn(); } catch (e) { out.push(`LỖI ${name}: ${e.message.split('\n')[0]}`); process.exitCode = 1; } };
  { const { p, a } = make(); a.listThreads({ pageId: '9' }); await wait(4000);
    const { ms, r } = await timed(read(a, '100003')); out.push(`bấm khách khi hộp thư đang tải: ${ms} ms, tải trang ${p.loads} lần, "${said(r)}"`);
    check('đang tải', () => { assert.equal(said(r), 'tin của 100003'); assert.equal(p.loads, 1, 'không tải lại từ đầu'); }); }
  { const { p, a } = make(); await a.listThreads({ pageId: '9' }); const n = p.loads;
    const { ms, r } = await timed(read(a, '100035')); out.push(`khách nằm sâu (thứ 35): ${ms} ms, tải lại ${p.loads - n} lần, "${said(r)}"`);
    check('khách sâu', () => { assert.equal(said(r), 'tin của 100035'); assert.equal(p.loads, n); }); }
  { const { p, a } = make(); await a.listThreads({ pageId: '9' }); p.broken.add('100002');
    const first = read(a, '100002'); await wait(600);
    const { ms, r } = await timed(read(a, '100004')); out.push(`bấm khách A (kẹt) rồi khách B: B mất ${ms} ms, "${said(r)}"`);
    check('đổi khách', () => { assert.equal(said(r), 'tin của 100004'); assert.ok(ms < 8000, ms + ' ms'); }); const f = await first; check('nhường chỗ', () => assert.ok(f.skipped)); }
  { const { p, a } = make(); await a.listThreads({ pageId: '9' });
    const bg = ['100005', '100006', '100007'].map(u => read(a, u, { bg: true }));
    const { ms, r } = await timed(read(a, '100007')); out.push(`bấm khách đang nằm trong hàng đọc trước: ${ms} ms, "${said(r)}"`);
    check('đọc trước', () => { assert.equal(said(r), 'tin của 100007'); assert.ok(ms < 8000, ms + ' ms'); }); await Promise.all(bg); }
  console.log(out.join('\n')); process.exit();
})().catch(e => { console.error(e); process.exit(1); });
