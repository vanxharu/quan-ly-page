// Nhiều tài khoản ChatGPT: lưu, đổi qua lại, tự đổi khi hết hạn mức, không để mất phiên, không đưa cookie ra ngoài.
const assert = require('assert/strict'), fs = require('fs'), os = require('os'), path = require('path');
const createAcc = require('../gpt-accounts'), createGpt = require('../gpt-ask'), { isLimit } = require('../../extension/chatgpt-connector/protocol.js');
const file = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'gpt-')), 'a.bin');
let jar = [], time = 1e12, offline = false; const dead = new Set();
const login = n => { jar = [{ name: '__Secure-next-auth.session-token', value: 'SECRET-' + n, domain: '.chatgpt.com', path: '/', secure: true }, { name: '__Host-csrf', value: n, domain: 'chatgpt.com', hostOnly: true, path: '/', secure: true }, { name: 'cf_clearance', value: 'may', domain: '.chatgpt.com', path: '/' }]; };
const user = () => jar.find(c => /session-token/.test(c.name))?.value.slice(7) || '';
const session = { fetch: async () => { if (offline) throw Error('mạng'); return { ok: true, json: async () => user() && !dead.has(user()) ? { user: { email: user() }, accessToken: 'SECRET' } : {} }; },
  cookies: { get: async () => [...jar, { name: 'khac', value: '1', domain: '.google.com', path: '/' }], remove: async (u, n) => { jar = jar.filter(c => c.name !== n); }, flushStore: async () => {},
    set: async c => { assert.ok(!c.name.startsWith('__Host-') || !c.domain); jar.push({ hostOnly: !c.domain, ...c, domain: c.domain || new URL(c.url).hostname }); } } };
const safeStorage = { isEncryptionAvailable: () => true, encryptString: s => Buffer.from(s).map(b => b ^ 7), decryptString: b => Buffer.from(b).map(x => x ^ 7).toString() };
const A = createAcc({ session, file, safeStorage, now: () => time });
(async () => {
  login('a@x'); let v = await A.list(); assert.deepEqual(v, { current: 'a@x', accounts: [{ name: 'a@x', hoursLeft: 0, expired: false }] });
  assert.ok(!fs.readFileSync(file).includes('SECRET'), 'file mã hoá');
  await A.add(); assert.equal(user(), ''); assert.deepEqual(jar.map(c => c.name), ['cf_clearance'], 'giữ cookie của máy');
  login('b@x'); v = await A.list(); assert.equal(v.current, 'b@x'); assert.equal(v.accounts.length, 2); assert.ok(!JSON.stringify(v).includes('SECRET'));
  await A.use('a@x'); assert.equal(user(), 'a@x');
  offline = true; await assert.rejects(A.add(), /Chưa đọc được/); assert.equal(user(), 'a@x', 'chưa biết là ai thì không xoá phiên'); offline = false;
  assert.equal(await A.limited(), 'b@x'); assert.equal(user(), 'b@x');
  assert.equal(await A.limited(), '', 'cả hai đều hết hạn mức'); assert.equal(user(), 'b@x');
  time += 13 * 3600e3; dead.add('a@x'); assert.equal(await A.limited(), ''); assert.equal(user(), 'b@x', 'tài khoản kia hết phiên: trả lại tài khoản cũ');
  v = await A.list(); assert.equal(v.accounts.find(a => a.name === 'a@x').expired, true); await assert.rejects(A.use('a@x'), /hết hạn/); assert.equal(user(), 'b@x');
  await A.remove('b@x'); assert.equal(user(), ''); assert.deepEqual((await A.list()).accounts.map(a => a.name), ['a@x']);

  // gpt-ask: ChatGPT trả câu báo hết lượt → đổi tài khoản, hỏi lại; không còn tài khoản → báo lỗi ngay.
  let who = 1, made = 0;
  class BW { constructor() { made++; let sent = '', n = 0; const me = who; this.webContents = { loadURL: async () => {}, setAudioMuted() {}, setWindowOpenHandler() {}, getURL: () => 'https://chatgpt.com/', executeJavaScript: async code => {
      const id = code.match(/⟦GH\d+⟧/)?.[0]; if (id) sent = id;
      if (code.includes('login-button')) return false; if (code.includes("'sent'")) return n++ ? 'sent' : 'typed';
      if (code.includes('return { t:')) return { t: me === 1 ? "You've hit the Free plan limit. Try again in 5 hours." : `${sent} xong ${sent.replace('⟦', '⟦/')}`, busy: false, err: '' };
      if (code.includes('innerText`') || /innerText$/.test(code)) return ''; return code.includes('.length') ? 0 : true; } }; }
    isDestroyed() { return this.d; } destroy() { this.d = true; } }
  let g = createGpt({ BrowserWindow: BW, isLimit, onLimit: async () => { who = 2; return 'b@x'; } }); const steps = [];
  assert.equal(await g.ask('chào', { onStep: s => steps.push(s) }), 'xong'); assert.equal(made, 2); assert.ok(steps.some(s => /đã đổi sang b@x/.test(s)));
  who = 1; made = 0; g = createGpt({ BrowserWindow: BW, isLimit }); await assert.rejects(g.ask('chào'), /hết hạn mức/); assert.equal(made, 1, 'không tải lại vô ích');
  assert.equal(isLimit('Bạn đã đạt đến giới hạn tạo ảnh'), true); assert.equal(isLimit('Dạ bên em còn nhận đơn ạ'), false); assert.equal(isLimit('hết lượt '.repeat(200)), false);
  console.log('PASS: gpt-accounts'); process.exit();
})().catch(e => { console.error(e); process.exit(1); });
