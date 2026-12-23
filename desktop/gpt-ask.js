// Hỏi ChatGPT ngầm (gợi ý trả lời khách trong Hộp thư): dùng tài khoản ChatGPT đã đăng nhập trong app (phiên mặc định, chung với Studio AI).
// Mỗi lần hỏi mở một cuộc trò chuyện tạm thời (không lưu vào lịch sử ChatGPT), dán lời nhắc, gửi, chờ ChatGPT viết xong rồi đọc chữ.
// Hỏi lần lượt (hàng đợi): một cửa sổ ngầm dùng lại cho mọi lần.
const sleep = ms => new Promise(r => setTimeout(r, ms));

module.exports = function createGpt({ BrowserWindow, session, url = 'https://chatgpt.com/?temporary-chat=true', saveDebug, isLimit = () => false, onLimit = async () => '' }) {
  let win = null, queue = Promise.resolve(), waiting = 0; // waiting: số việc đang xếp hàng / đang chạy
  const lineUp = opts => { if (waiting++ > 0) try { opts.onStep?.(`⏳ Đang chờ ChatGPT làm xong ${waiting - 1} việc trước (trả lời khách / nhắn khách / tạo ảnh…)`); } catch {} };
  const get = () => {
    if (win && !win.isDestroyed()) return win;
    win = new BrowserWindow({ show: false, width: 1100, height: 900, webPreferences: { ...(session ? { session } : {}), offscreen: true, sandbox: true, contextIsolation: true, backgroundThrottling: false } });
    win.webContents.setAudioMuted?.(true);
    win.webContents.setWindowOpenHandler?.(() => ({ action: 'deny' }));
    return win;
  };
  // ChatGPT báo hết lượt (thay cho câu trả lời): báo riêng để đổi sang tài khoản khác, tải lại trang không giúp gì.
  const checkLimit = (...texts) => { const t = texts.find(isLimit); if (t) throw Object.assign(Error('Tài khoản ChatGPT hết hạn mức: ' + t.trim().slice(0, 200)), { limit: true }); };
  const js = (w, code) => w.webContents.executeJavaScript(code, true);
  async function waitFor(w, expr, ms) {
    const end = Date.now() + ms;
    while (Date.now() < end) { try { const v = await js(w, expr); if (v) return v; } catch {} await sleep(400); }
    return null;
  }
  // ChatGPT có 2 kiểu giao diện: cũ (ô ProseMirror #prompt-textarea, tin [data-message-author-role]) và mới 11/2026
  // (ô textarea "Ask ChatGPT", nút gửi aria-label "Send message" trong form, tin li[data-message-role="assistant"] có data-message-complete khi xong).
  const EDITOR = `[...document.querySelectorAll('#prompt-textarea,[data-testid="prompt-textarea"],div[contenteditable="true"].ProseMirror,textarea#mobile-composer-prompt,form textarea')].find(e => { const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0; })`;
  // ChatGPT dùng chung một nút (#composer-submit-button) cho Gửi / Dừng / Giọng nói: phải loại nút Dừng, bấm nhầm là cắt ngang bài đang viết.
  const SEND = `(() => { const e = ${EDITOR}, f = e && e.closest('form');
    const ok = b => { const r = b.getBoundingClientRect(); return r.width > 0 && r.height > 0 && !/stop|dừng|ngừng|voice|speech|dictat|giọng/i.test((b.getAttribute('aria-label') || '') + ' ' + (b.dataset.testid || '')); };
    const pick = (root, sel) => root ? [...root.querySelectorAll(sel)].find(ok) : null;
    const known = '[data-testid="send-button"],[data-testid="fruitjuice-send-button"],#composer-submit-button,button[aria-label="Send prompt"],button[aria-label="Send message"],button[aria-label="Gửi lời nhắc"],button[aria-label="Gửi tin nhắn"]';
    return pick(f, known) || pick(document, known) || pick(f, 'button[type=submit]') || null; })()`;
  const ASSIST = `[...document.querySelectorAll('[data-message-author-role="assistant"],li[data-message-role="assistant"]')]`;

  async function run(prompt, { timeout = 150e3, onStep, fresh } = {}) {
    // fresh: bỏ cửa sổ ChatGPT cũ (có thể đang kẹt / lỗi), mở phiên mới.
    if (fresh && win && !win.isDestroyed()) { win.destroy(); win = null; }
    const w = get(), step = t => { try { onStep?.(t); } catch {} };
    await open(w, step);
    // Đánh dấu đầu / cuối câu trả lời bằng mã riêng: đọc được câu trả lời từ chữ trên trang mà không phụ thuộc cấu trúc giao diện
    // (ChatGPT khi đăng nhập / chưa đăng nhập / mỗi lần đổi giao diện dựng tin trả lời khác nhau).
    const id = String(1000 + Math.floor(Math.random() * 9000)), A = `⟦GH${id}⟧`, B = `⟦/GH${id}⟧`;
    prompt = `${prompt}\n\nQUAN TRỌNG: dòng đầu tiên của câu trả lời phải đúng là ${A} và dòng cuối cùng phải đúng là ${B}.`;
    try { return await send(w, prompt, A, B, timeout, step); }
    finally { await clearEditor(w); } // không để lại bản nháp
  }
  const clearEditor = w => js(w, `(() => { const e = ${EDITOR}; if (!e || !(e.value ?? e.innerText ?? '').trim()) return;
      if (e.tagName === 'TEXTAREA') { Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set.call(e, ''); e.dispatchEvent(new Event('input', { bubbles: true })); }
      else { e.focus(); document.execCommand('selectAll', false); document.execCommand('delete', false); } })()`).catch(() => {});
  async function open(w, step) {
    step('Đang mở ChatGPT…');
    await Promise.race([w.webContents.loadURL(url).catch(() => {}), new Promise(r => setTimeout(r, 60e3))]); // trang kẹt tải không giữ hàng chờ mãi
    const ready = await waitFor(w, `!!${EDITOR}`, 60e3); // chờ trang ChatGPT mở tới 60 giây (chỉ khi lỗi mới phải chờ hết)
    if (!ready) {
      const login = await js(w, `!!document.querySelector('[data-testid="login-button"],a[href*="/auth/login"]') || /log in|sign up|đăng nhập/i.test((document.body?.innerText || '').slice(0, 3000))`).catch(() => false);
      throw Error(login ? 'login' : 'ChatGPT chưa mở được (mạng chậm hoặc ChatGPT đang bắt xác minh). Mở Studio AI kiểm tra rồi thử lại.');
    }
    // Chưa đăng nhập ChatGPT (có nút "Log in"): dừng luôn, không dán gì. Dán rồi mà không gửi được thì ChatGPT giữ lời nhắc
    // làm bản nháp (chung phiên với Studio AI) → lời nhắc hiện sẵn trong ô soạn của Studio AI.
    const loggedOut = await js(w, `!!document.querySelector('[data-testid="login-button"],[data-testid="mobile-login-button"]') ||
      [...document.querySelectorAll('header a,header button,nav a,nav button')].some(b => /^(log in|đăng nhập)$/i.test((b.innerText || '').trim()) && b.getBoundingClientRect().width > 0)`).catch(() => false);
    if (loggedOut) throw Error('login');
  }
  // Tạo ảnh bằng công cụ tạo ảnh của ChatGPT (cho bài đăng tự động): bật "Tạo hình ảnh", gửi lệnh, chờ ảnh mới hiện ra,
  // tải ảnh ngay trong trang ChatGPT (cùng phiên) và nén JPEG ≤ ~600KB. Trả về data URL; không ghi file nào xuống máy.
  async function runImage(prompt, { timeout = 240e3, onStep } = {}) {
    const w = get(), step = t => { try { onStep?.(t); } catch {} };
    await open(w, step);
    step('Đang bật công cụ tạo ảnh…');
    await js(w, `(async () => { const sleep = ms => new Promise(r => setTimeout(r, ms)), vis = e => { const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0; };
      const press = el => { for (const t of ['pointerdown', 'mousedown', 'pointerup', 'mouseup', 'click']) el.dispatchEvent(new (t.startsWith('pointer') ? PointerEvent : MouseEvent)(t, { bubbles: true, cancelable: true, button: 0, pointerType: 'mouse' })); };
      const on = () => [...document.querySelectorAll('button,[role="button"],span,div')].some(el => vis(el) && el.childElementCount <= 3 && /^(create image|tạo hình ảnh|tạo ảnh|image)$/i.test((el.innerText || '').trim()) && el.closest('form,[data-testid*="composer"],#thread-bottom'));
      if (on()) return true;
      const plus = [...document.querySelectorAll('button')].find(b => vis(b) && (b.dataset.testid === 'composer-plus-btn' || /add files|thêm tệp|thêm ảnh|attach|upload|^\\+$/i.test(b.getAttribute('aria-label') || b.innerText.trim())));
      if (!plus) return false; press(plus);
      for (let i = 0; i < 20; i++) { await sleep(150); const it = [...document.querySelectorAll('[role="menuitem"],[role="menuitemradio"],[role="option"]')].find(el => vis(el) && /^(create image|tạo hình ảnh|tạo ảnh)/i.test((el.innerText || '').trim()));
        if (it) { press(it); await sleep(400); return on(); } }
      document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); return false; })()`).catch(() => false); // không bật được thì lệnh vẫn ghi "TẠO MỘT ẢNH"
    const base = await js(w, `[...document.images].map(i => i.currentSrc || i.src)`).catch(() => []);
    try {
      await submit(w, prompt, step);
      step('ChatGPT đang tạo ảnh (1–2 phút)…');
      const ok = `(u => { try { const x = new URL(u); return (x.protocol === 'blob:' && x.origin === 'https://chatgpt.com') || (x.protocol === 'https:' && (x.hostname === 'chatgpt.com' || x.hostname.endsWith('.oaiusercontent.com'))); } catch { return false; } })`;
      const end = Date.now() + timeout; let seen = '', since = 0;
      while (Date.now() < end) {
        await sleep(1500);
        const r = await js(w, `(() => { const base = new Set(${JSON.stringify(base)}), ok = ${ok};
          const img = [...document.images].filter(i => i.naturalWidth >= 256 && i.naturalHeight >= 256 && ok(i.currentSrc || i.src) && !base.has(i.currentSrc || i.src)
            && !/avatar|\\/icon/i.test(i.currentSrc || i.src) && !i.closest('[data-message-author-role="user"],li[data-message-role="user"]')).pop();
          const busy = !!document.querySelector('[data-testid="stop-button"],button[aria-label="Stop streaming"],button[aria-label="Stop generating"],button[aria-label="Dừng tạo"]');
          const err = (document.querySelector('[class*="text-token-text-error"],[data-testid="error-message"]')?.innerText || '').slice(0, 200);
          const a = ${ASSIST}, said = (a[a.length - 1]?.innerText || '').slice(0, 900); // cuộc trò chuyện tạm mới mở: chỉ có câu trả lời của lần này
          return { src: img ? (img.currentSrc || img.src) : '', busy, err, said }; })()`).catch(() => null);
        if (!r) continue;
        if (!r.src && !r.busy) checkLimit(r.said, r.err);
        if (r.err && !r.src) throw Error('ChatGPT báo lỗi: ' + r.err);
        if (r.src && r.src !== seen) { seen = r.src; since = Date.now(); continue; } // ảnh còn đang hiện dần: chờ đứng yên
        if (seen && !r.busy && Date.now() - since > 6000) {
          step('Đang tải ảnh về…');
          const data = await js(w, `(async () => { const res = await fetch(${JSON.stringify(seen)}, { credentials: 'include' }); if (!res.ok) throw Error('tải ảnh lỗi ' + res.status);
            const bmp = await createImageBitmap(await res.blob()), k = Math.min(1, 1350 / Math.max(bmp.width, bmp.height));
            const c = new OffscreenCanvas(Math.max(1, Math.round(bmp.width * k)), Math.max(1, Math.round(bmp.height * k))); c.getContext('2d').drawImage(bmp, 0, 0, c.width, c.height);
            for (const q of [.9, .84, .78, .7, .6]) { const b = await c.convertToBlob({ type: 'image/jpeg', quality: q });
              const d = await new Promise((ok, bad) => { const f = new FileReader(); f.onload = () => ok(f.result); f.onerror = bad; f.readAsDataURL(b); }); if (d.length <= 600000 || q === .6) return d; } })()`, true);
          if (!/^data:image\/jpeg;base64,/.test(String(data || ''))) throw Error('Không đọc được ảnh ChatGPT vừa tạo');
          return data;
        }
      }
      throw Error(seen ? 'Ảnh tạo chưa xong sau ' + Math.round(timeout / 1000) + ' giây' : 'ChatGPT không tạo ảnh (có thể hết lượt tạo ảnh hôm nay)');
    } finally { await clearEditor(w); }
  }
  async function send(w, prompt, A, B, timeout, step) {
    const before = await js(w, `${ASSIST}.length`).catch(() => 0);
    await submit(w, prompt, step);
    return waitText(w, A, B, timeout, step, before);
  }
  async function submit(w, prompt, step) {
    const USERS = `document.querySelectorAll('[data-message-author-role="user"],li[data-message-role="user"]').length`;
    const users0 = await js(w, USERS).catch(() => 0);
    step('Đang gửi câu hỏi cho ChatGPT…');
    // Trang ChatGPT mới dựng sẵn từ máy chủ rồi mới "gắn" xử lý: bấm Gửi quá sớm thì không có tác dụng.
    // Nên: dán → bấm Gửi → kiểm tra đã gửi chưa (có tin của mình / ô soạn trống / đổi địa chỉ); chưa thì đợi rồi làm lại.
    // Ô soạn có đúng lời nhắc lần này không (bỏ qua khoảng trắng / dấu câu); chữ khác là bản nháp cũ, phải thay chứ không gửi.
    // Sau khi app đã nhập (pasted) thì nới lỏng: ChatGPT có thể tự đổi vài ký tự (gạch đầu dòng, số thứ tự).
    let pasted = false;
    const same = () => `((e, want) => { const n = s => String(s || '').normalize('NFC').replace(/[^\\p{L}\\p{N}]+/gu, ''); if (!e) return false;
      const h = n(e.value ?? e.innerText), t = n(want), k = h.length / (t.length || 1);
      return h === t || (${pasted} && k > .9 && k < 1.1 && h.includes(t.slice(0, 20)) && h.includes(t.slice(-20))); })(${EDITOR}, ${JSON.stringify(prompt)})`;
    // redo: ô soạn đủ chữ mà nút Gửi vẫn mờ (trang chưa ghi nhận chữ) → xoá rồi nhập lại.
    const paste = async redo => { const ok = await js(w, `(() => { const e = ${EDITOR}; if (!e) return false; e.focus();
      const want = ${JSON.stringify(prompt)};
      if (!${!!redo} && ${same()}) return true;
      if (e.tagName === 'TEXTAREA') { const set = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set;
        for (const v of ['', want]) { set.call(e, v); e.dispatchEvent(new Event('input', { bubbles: true })); } }
      else { document.execCommand('selectAll', false); document.execCommand('delete', false); document.execCommand('insertText', false, want); }
      return (e.value ?? e.innerText ?? '').trim().length > 20; })()`).catch(() => false); pasted = true; return ok; };
    // Đã gửi khi: có tin của mình mới, hiện nút Dừng (đang viết), hoặc đổi sang địa chỉ cuộc trò chuyện.
    // Chưa thấy dấu hiệu: ô soạn còn nguyên lời nhắc → bấm Gửi lại (chưa gửi nên không bị trùng); ô soạn bị xoá (trang vừa dựng lại) → dán lại.
    const state = () => js(w, `(() => { if (${USERS} > ${Number(users0) || 0} || /\\/(c|uc)\\//.test(location.pathname) ||
        document.querySelector('[data-testid="stop-button"],button[aria-label="Stop streaming"],button[aria-label="Stop generating"],button[aria-label="Dừng tạo"]')) return 'sent';
      const e = ${EDITOR}; return !e || !(e.value ?? e.innerText ?? '').trim() ? 'empty' : ${same()} ? 'typed' : 'other'; })()`).catch(() => 'empty');
    await sleep(1500);
    let sent = false, redo = false;
    for (let i = 0; i < 10 && !sent; i++) {
      const st = await state(); if (st === 'sent') { sent = true; break; }
      if ((st !== 'typed' || redo) && !await paste(redo) && w.webContents.insertText) {
        await js(w, `(() => { const e = ${EDITOR}; if (!e) return; e.focus(); if (e.select) e.select(); else document.execCommand('selectAll', false); })()`).catch(() => {});
        w.webContents.focus?.(); await w.webContents.insertText(prompt); }
      redo = false;
      await sleep(Math.min(2200, 600 + i * 400));
      const ready = await state(); if (ready === 'sent') { sent = true; break; }
      if (ready !== 'typed') continue; // ô soạn chưa có đúng lời nhắc: không bấm Gửi
      const click = () => js(w, `(() => { const b = ${SEND}; if (b && !b.disabled && b.getAttribute('aria-disabled') !== 'true') { b.click(); return true; } return false; })()`).catch(() => false);
      let clicked = await click();
      for (let t = 0; t < 5 && !clicked; t++) { await sleep(400); clicked = await click(); }
      if (!clicked) { redo = true;
        if (w.webContents.sendInputEvent) { w.webContents.focus?.(); w.webContents.sendInputEvent({ type: 'keyDown', keyCode: 'Enter' }); w.webContents.sendInputEvent({ type: 'char', keyCode: '\r' }); w.webContents.sendInputEvent({ type: 'keyUp', keyCode: 'Enter' }); } }
      for (let t = 0; t < 20 && !sent; t++) { await sleep(400); const s2 = await state(); sent = s2 === 'sent'; if (!sent && t >= 6 && s2 !== 'empty') break; }
    }
    if (!sent) throw Error('Không gửi được câu hỏi cho ChatGPT (nút Gửi không phản hồi). Mở Studio AI xem ChatGPT có đang bắt đăng nhập / xác minh không.');
  }
  async function waitText(w, A, B, timeout, step, before) {
    step('ChatGPT đang viết…');
    // Xong khi: có tin trả lời mới, không còn nút Dừng, và chữ đứng yên 2 lần đọc liền nhau.
    const clean = t => t.replaceAll(A, '').replaceAll(B, '').trim();
    let last = '', stable = 0; const end = Date.now() + timeout;
    while (Date.now() < end) {
      await sleep(800);
      const r = await js(w, `(() => { const a = ${ASSIST}; const el = a.length > ${Number(before) || 0} ? a[a.length - 1] : null;
        const body = el && (el.querySelector('[data-assistant-markdown-root],.markdown,[data-message-content]') || el);
        const done = el && el.hasAttribute('data-message-role') ? el.hasAttribute('data-message-complete') : true;
        return { t: body ? (body.innerText || body.textContent || '').trim() : '', busy: !done || !!document.querySelector('[data-testid="stop-button"],button[aria-label="Stop streaming"],button[aria-label="Stop generating"],button[aria-label="Dừng phát trực tuyến"],button[aria-label="Dừng tạo"]'),
          err: (document.querySelector('[class*="text-token-text-error"],[data-testid="error-message"]')?.innerText || '').slice(0, 200) }; })()`).catch(() => null);
      if (!r) continue;
      // Cách 1: theo mã đánh dấu (lần xuất hiện cuối của mã đầu nằm trước lần cuối của mã cuối, và giữa có nội dung trả lời).
      const page = await js(w, `(document.querySelector('main') || document.body).innerText`).catch(() => '');
      const ia = page.lastIndexOf(A), ib = page.lastIndexOf(B);
      if (ia >= 0 && ib > ia) { const seg = page.slice(ia + A.length, ib).trim(); if (/"replies"|\{/.test(seg)) return seg; }
      if (!r.busy && !r.t.includes(A)) checkLimit(r.t, r.err);
      if (r.err && !r.t) throw Error('ChatGPT báo lỗi: ' + r.err);
      if (r.t && !r.busy && r.t === last) { if (++stable >= 2) return clean(r.t); } else stable = 0;
      last = r.t;
    }
    if (last) return clean(last);
    try { saveDebug?.({ when: new Date().toISOString(), url: w.webContents.getURL?.(),
      html: (await js(w, `(document.querySelector('main') || document.body).outerHTML`).catch(() => '')).slice(-200000) }); } catch {}
    const why = await js(w, `(() => { const a = ${ASSIST}; return 'tin trả lời: ' + a.length + ', có mã: ' + (document.body.innerText.split(${JSON.stringify(A)}).length - 1) + ', đang viết: ' + !!document.querySelector('button[aria-label*="Stop"],[data-testid="stop-button"]') + ', trang: ' + location.pathname; })()`).catch(() => '');
    throw Error('ChatGPT trả lời quá lâu, thử lại sau. (' + why + ')');
  }
  // Hết hạn mức → đổi tài khoản rồi làm lại, tối đa 3 lần mỗi việc.
  const withAccounts = async (work, opts) => {
    for (let n = 0; ; n++) try { return await work(); } catch (e) {
      const next = e.limit && n < 3 ? await onLimit().catch(() => '') : ''; if (!next) throw e;
      try { opts.onStep?.(`↻ Tài khoản ChatGPT hết hạn mức, đã đổi sang ${next}…`); } catch {}
      if (win && !win.isDestroyed()) win.destroy(); win = null;
    }
  };
  return {
    // Tên tài khoản đang đăng nhập, đọc ngay trong trang ChatGPT ngầm. '' = chưa đăng nhập, null = chưa đọc được.
    async whoami() { const w = get();
      if (!/^https:\/\/chatgpt\.com\//.test(w.webContents.getURL())) await Promise.race([w.webContents.loadURL(url).catch(() => {}), sleep(30e3)]);
      return Promise.race([js(w, `fetch('/api/auth/session').then(r => r.ok ? r.json() : null).then(j => !j ? null : j.user ? j.user.email || j.user.name || null : '')`).catch(() => null), sleep(15e3).then(() => null)]); },
    busy: () => waiting > 0,
    // Lỗi / treo (kể cả kẹt không trả lời) → bỏ cửa sổ ChatGPT, tải lại phiên mới và hỏi lại 1 lần. Mỗi lượt có hạn chờ cứng để hàng chờ không bị dừng mãi.
    ask(prompt, opts = {}) {
      const kill = () => { if (win && !win.isDestroyed()) win.destroy(); win = null; };
      const safe = o => { let t; const hard = o.hardMs ?? (o.timeout || 150e3) + 90e3; // 60 giây mở trang + thời gian trả lời + dư
        return Promise.race([run(prompt, o), new Promise((_, bad) => { t = setTimeout(() => { kill(); bad(Error('ChatGPT bị treo')); }, hard); })]).finally(() => clearTimeout(t)); };
      lineUp(opts);
      const r = queue.then(() => withAccounts(async () => { try { return await safe(opts); } catch (e) { if (e.message === 'login' || e.limit) throw e;
        try { opts.onStep?.('↻ ChatGPT lỗi (' + String(e.message).slice(0, 60) + '), đang tải lại ChatGPT…'); } catch {}
        kill(); return safe({ ...opts, fresh: true }); } }, opts)).finally(() => { waiting--; });
      queue = r.catch(() => {}); return r; },
    // Tạo ảnh: chung hàng chờ với hỏi chữ (một cửa sổ ChatGPT). Treo / lỗi quá 4 phút → bỏ cửa sổ, tải lại ChatGPT và tạo lại 1 lần.
    image(prompt, opts = {}) {
      const kill = () => { if (win && !win.isDestroyed()) win.destroy(); win = null; };
      const once = () => { let t; const hard = opts.hardMs ?? 240e3;
        return Promise.race([runImage(prompt, { ...opts, timeout: Math.max(1000, hard - 20e3) }), new Promise((_, bad) => { t = setTimeout(() => { kill(); bad(Error('ChatGPT tạo ảnh bị treo quá 4 phút')); }, hard); })]).finally(() => clearTimeout(t)); };
      lineUp(opts);
      const r = queue.then(() => withAccounts(async () => { try { return await once(); } catch (e) { if (e.message === 'login' || e.limit) throw e;
        try { opts.onStep?.('↻ Tạo ảnh lỗi (' + String(e.message).slice(0, 60) + '), đang tải lại ChatGPT…'); } catch {}
        kill(); return once(); } }, opts)).finally(() => { waiting--; });
      queue = r.catch(() => {}); return r; },
    close() { if (win && !win.isDestroyed()) win.destroy(); win = null; }
  };
};
