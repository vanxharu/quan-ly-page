// Nhiều tài khoản ChatGPT trong app Windows: mỗi tài khoản là một bộ cookie đăng nhập của chatgpt.com / openai.com,
// mã hoá bằng khoá của Windows (safeStorage) trong thư mục app. Trang web chỉ nhận tên tài khoản, không bao giờ nhận cookie.
const fs = require('fs');
const REST = 12 * 3600e3; // tài khoản báo hết hạn mức nghỉ chừng này rồi mới tự dùng lại (như app Android)
const OURS = /(^|\.)(chatgpt|openai)\.com$/;
const MACHINE = /^(cf_|__cf|_cf)/; // cookie chống bot của Cloudflare gắn với máy, không gắn với tài khoản

// whoami: hỏi tên tài khoản ngay trong trang ChatGPT ngầm khi gọi thẳng không được.
module.exports = function createGptAccounts({ session, file, safeStorage, whoami = async () => null, now = Date.now }) {
  let queue = Promise.resolve();
  const oneByOne = fn => (...a) => { const r = queue.then(() => fn(...a)); queue = r.catch(() => {}); return r; };
  const load = () => { try { const d = JSON.parse(safeStorage.decryptString(fs.readFileSync(file))); return { current: d.current || '', list: d.list || [] }; } catch { return { current: '', list: [] }; } };
  const save = d => {
    if (!safeStorage.isEncryptionAvailable()) throw Error('Máy này chưa mã hoá được dữ liệu nên app không lưu tài khoản ChatGPT.');
    fs.writeFileSync(file + '.tmp', safeStorage.encryptString(JSON.stringify(d))); fs.renameSync(file + '.tmp', file);
  };
  const cookies = async () => (await session.cookies.get({})).filter(c => OURS.test(c.domain) && !MACHINE.test(c.name)); // lọc theo { domain } của Electron bỏ sót cookie của auth.openai.com
  const signedIn = list => list.some(c => /session-token/.test(c.name) && c.value);
  const urlOf = c => `https://${String(c.domain).replace(/^\./, '')}${c.path || '/'}`;
  // Tên tài khoản đang đăng nhập; '' = chưa đăng nhập, null = chưa đọc được.
  const who = async () => {
    try { const r = await session.fetch('https://chatgpt.com/api/auth/session', { credentials: 'include' });
      if (r.ok) { const u = (await r.json())?.user; return u ? String(u.email || u.name || '') || null : ''; } } catch {}
    return whoami().catch(() => null);
  };
  const clear = async () => { for (const c of await cookies()) await session.cookies.remove(urlOf(c), c.name); };
  const put = async list => {
    for (const c of list) await session.cookies.set({ url: urlOf(c), name: c.name, value: c.value, path: c.path, secure: c.secure, httpOnly: c.httpOnly, sameSite: c.sameSite,
      ...(c.hostOnly ? {} : { domain: c.domain }), ...(c.expirationDate ? { expirationDate: c.expirationDate } : {}) }).catch(() => {}); // một cookie phụ lỗi không làm hỏng cả bộ
    await session.cookies.flushStore();
  };
  // Lưu (cập nhật) tài khoản đang đăng nhập. strict: sắp thay phiên mà chưa biết đang là ai thì dừng, không để mất phiên đó.
  const remember = async strict => {
    const d = load(), jar = await cookies();
    if (!signedIn(jar)) { if (d.current) { d.current = ''; save(d); } return d; }
    const name = await who();
    if (name === null) { if (strict) throw Error('Chưa đọc được tài khoản ChatGPT đang dùng (mạng chậm?). Thử lại sau ít phút.'); return d; }
    d.current = name;
    if (name) { const a = d.list.find(x => x.name === name); if (a) a.cookies = jar; else d.list.push({ name, cookies: jar, limitedAt: 0 }); }
    save(d); return d;
  };
  const left = a => a.limitedAt ? Math.max(0, a.limitedAt + REST - now()) : 0;
  const view = d => ({ current: d.current, accounts: d.list.map(a => ({ name: a.name, hoursLeft: Math.ceil(left(a) / 3600e3), expired: !a.cookies.length })) });
  // Đổi sang tài khoản [name]; phiên đã lưu hết hạn thì đánh dấu và trả về false.
  const swap = async (d, name) => {
    const a = d.list.find(x => x.name === name); if (!a?.cookies.length) return false;
    await clear(); await put(a.cookies);
    if (await who() === '') { a.cookies = []; d.current = ''; save(d); return false; }
    d.current = name; save(d); return true;
  };
  return {
    list: oneByOne(async () => view(await remember(false))),
    use: oneByOne(async name => { const d = await remember(true); if (name !== d.current && !await swap(d, name)) throw Error(`Phiên đăng nhập của ${name} đã hết hạn. Bấm Thêm tài khoản để đăng nhập lại.`); return view(d); }),
    // Đăng xuất để đăng nhập tài khoản khác; tài khoản vừa dùng vẫn nằm trong danh sách.
    add: oneByOne(async () => { const d = await remember(true); await clear(); d.current = ''; save(d); return view(d); }),
    remove: oneByOne(async name => { const d = await remember(false); if (name === d.current) { await clear(); d.current = ''; } d.list = d.list.filter(a => a.name !== name); save(d); return view(d); }),
    // Tài khoản đang dùng báo hết hạn mức: đánh dấu rồi chuyển sang tài khoản kế tiếp còn dùng được. Trả về tên, '' = không còn tài khoản nào.
    limited: oneByOne(async () => {
      const d = await remember(true), i = d.list.findIndex(a => a.name === d.current); if (i < 0) return '';
      const from = d.current; d.list[i].limitedAt = now(); save(d);
      for (let k = 1; k < d.list.length; k++) { const a = d.list[(i + k) % d.list.length]; if (!left(a) && await swap(d, a.name)) return a.name; }
      if (d.current !== from) await swap(d, from); // các tài khoản kia đều hết phiên: trả lại tài khoản cũ
      return '';
    }),
    forget() { try { fs.rmSync(file, { force: true }); } catch {} }
  };
};
