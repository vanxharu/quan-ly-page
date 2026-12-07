// ChatGPT ngầm bị treo (trang không phản hồi) → hết hạn chờ cứng thì bỏ cửa sổ, tải lại phiên mới hỏi lại 1 lần; hàng chờ không bị dừng mãi.
const assert = require('assert/strict'), createGpt = require('../gpt-ask');
let made = 0, destroyed = 0;
class BW { constructor() { made++; this.d = false; this.webContents = { loadURL: () => new Promise(() => {}), executeJavaScript: () => new Promise(() => {}), setAudioMuted() {}, setWindowOpenHandler() {} }; }
  isDestroyed() { return this.d; } destroy() { this.d = true; destroyed++; } }
(async () => {
  const g = createGpt({ BrowserWindow: BW }), steps = [], t0 = Date.now();
  await assert.rejects(g.ask('x', { hardMs: 300, onStep: s => steps.push(s) }), /treo/);
  assert.equal(made, 2, 'reloaded a fresh ChatGPT window'); assert.ok(destroyed >= 2); assert.ok(steps.some(s => /tải lại ChatGPT/.test(s)));
  assert.ok(Date.now() - t0 < 5000, 'bounded');
  await assert.rejects(g.ask('y', { hardMs: 200 }), /treo/); // hàng chờ vẫn chạy tiếp
  console.log('PASS: gpt-ask reloads ChatGPT when stuck, queue keeps going');
})().catch(e => { console.error(e); process.exitCode = 1; });
// Tạo ảnh treo → sau hạn chờ (4 phút thật, ở đây rút ngắn) tải lại ChatGPT và tạo lại 1 lần.
(async () => { await new Promise(r => setTimeout(r, 3000)); made = 0;
  const g = createGpt({ BrowserWindow: BW }), steps = [];
  await assert.rejects(g.image('vẽ', { hardMs: 300, onStep: s => steps.push(s) }), /treo/);
  assert.equal(made, 2, 'image: reloaded ChatGPT once'); assert.ok(steps.some(s => /tải lại ChatGPT/.test(s)));
  console.log('PASS: gpt image reloads ChatGPT when stuck'); process.exit(process.exitCode || 0); // cửa sổ giả còn hẹn giờ 60 giây mở trang
})().catch(e => { console.error(e); process.exitCode = 1; });
