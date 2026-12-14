// Đăng / lên lịch bài cho Page qua giao diện facebook.com (www.facebook.com/post/create), như khi bạn tự soạn bài trên web:
// đổi sang Page (cookie i_user = mã Page, giống nút "Chuyển ngay"), điền chữ, ảnh, nút Nhận tin nhắn, bấm "Lên lịch" chọn ngày giờ rồi bấm Đăng / Lên lịch.
// Bài đăng qua giao diện này được Facebook coi như bài soạn tay của Page (không qua API) → tương tác tự nhiên hơn.
// Mỗi bước kiểm tra lại kết quả; bước nào không chắc thì KHÔNG bấm Đăng, trả lỗi để app chuyển sang Business Suite / Graph API.
'use strict';
const sleep = ms => new Promise(r => setTimeout(r, ms));
const FB = 'https://www.facebook.com';
const CREATE_URL = FB + '/post/create';

// Chuẩn hoá tên để so: bỏ dấu, viết thường, gộp khoảng trắng.
const plain = t => String(t || '').normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/[đĐ]/g, 'd').toLowerCase().replace(/\s+/g, ' ').trim();
// Ô ngày trên facebook.com có thể hiện "14/12/2026", "14 thg 12, 2026", "14 Tháng 12, 2026", "Dec 14, 2026", "12/14/2026".
function dateMatches(value, at) {
  const v = plain(value), d = at.getDate(), m = at.getMonth() + 1, y = at.getFullYear();
  if (!v || !v.includes(String(y))) return false;
  const nums = (v.match(/\d+/g) || []).map(Number);
  if (nums.length >= 3 && nums.includes(d) && nums.includes(m)) {
    const i = nums.indexOf(y); const rest = nums.filter((_, k) => k !== i);
    return (rest[0] === d && rest[1] === m) || (rest[0] === m && rest[1] === d);
  }
  const EN = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
  return nums.includes(d) && v.includes(EN[m - 1]);
}
// Giờ 24h → giá trị cho ô giờ 12h (có ô SA/CH) hoặc 24h.
const hour12 = h => ({ h: h % 12 || 12, pm: h >= 12 });
// Đọc giờ:phút từ chữ trong ô giờ ("09:30", "9:30 CH", "9:30 PM") → phút trong ngày, null nếu không đọc được.
function timeOf(value) {
  const v = plain(value), m = v.match(/(\d{1,2})\s*[:h.]\s*(\d{2})/); if (!m) return null;
  let h = Number(m[1]); const min = Number(m[2]);
  if (/\b(ch|pm|chieu|toi)\b/.test(v) && h < 12) h += 12;
  if (/\b(sa|am|sang)\b/.test(v) && h === 12) h = 0;
  return h * 60 + min;
}

// Chạy trong trang: tìm vùng "Bản xem trước" (hoặc cả trang) và xem tên Page có ở đó không → đang đăng với tư cách Page.
function actingAs(pageName) {
  const plain = t => String(t || '').normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/[đĐ]/g, 'd').toLowerCase().replace(/\s+/g, ' ').trim();
  const want = plain(pageName); if (want.length < 2) return { ok: false, why: 'thiếu tên Page' };
  const label = [...document.querySelectorAll('span,div,h2,h3')].find(e => !e.childElementCount && /^(bản xem trước|preview)$/i.test((e.innerText || '').trim()));
  let box = label; for (let i = 0; i < 4 && box?.parentElement; i++) box = box.parentElement;
  const area = plain((box || document.body).innerText);
  return { ok: area.includes(want), preview: !!label, sample: area.slice(0, 160) };
}
// Chạy trong trang: ô soạn chữ của trình tạo bài (bên trái, contenteditable).
function markEditor() {
  document.querySelectorAll('[data-ga-web-editor]').forEach(e => e.removeAttribute('data-ga-web-editor'));
  const vis = el => { const r = el.getBoundingClientRect(); return r.width > 80 && r.height > 10 && getComputedStyle(el).visibility !== 'hidden'; };
  const ed = [...document.querySelectorAll('[contenteditable="true"][role="textbox"], [contenteditable="true"]')].filter(vis)
    .filter(el => !el.closest('[role="search"],[role="banner"]'))
    .sort((a, b) => a.getBoundingClientRect().top - b.getBoundingClientRect().top)[0];
  if (!ed) return false;
  ed.setAttribute('data-ga-web-editor', '1');
  return true;
}
// Chạy trong trang: đọc hộp chọn ngày giờ (hộp thoại mở sau khi bấm "Lên lịch"): ô ngày, ô giờ, các ô spin giờ/phút/SA-CH.
function readScheduler() {
  const dlgs = [...document.querySelectorAll('[role="dialog"]')].filter(d => d.getBoundingClientRect().width > 0);
  const root = dlgs[dlgs.length - 1] || document;
  // Nhãn ô: aria-label / placeholder, hoặc chữ nhỏ cạnh ô ("Ngày", "Thời gian" ở hộp "Lựa chọn lịch đăng" 12/2026).
  const near = el => { for (let p = el.parentElement, i = 0; p && i < 4; p = p.parentElement, i++) { const t = (p.innerText || '').replace(el.value || '', '').trim(); if (t && t.length < 40) return t; } return ''; };
  const lab = el => (el.getAttribute('aria-label') || el.getAttribute('placeholder')
    || (el.getAttribute('aria-labelledby') || '').split(' ').map(id => document.getElementById(id)?.innerText || '').join(' ') || near(el)).trim();
  const inputs = [...root.querySelectorAll('input')].filter(i => i.getBoundingClientRect().width > 0 && i.type !== 'hidden' && i.type !== 'checkbox' && i.type !== 'radio');
  const mark = (el, k) => { if (el) el.setAttribute('data-ga-sched', k); return !!el; };
  root.querySelectorAll?.('[data-ga-sched]').forEach(e => e.removeAttribute('data-ga-sched'));
  const date = inputs.find(i => /dd\/mm|mm\/dd|ngày|date/i.test(lab(i)) || i.type === 'date');
  const spins = inputs.filter(i => i.getAttribute('role') === 'spinbutton');
  const hh = spins.find(i => /giờ|hour/i.test(lab(i))), mm = spins.find(i => /phút|minute/i.test(lab(i))), ap = spins.find(i => /sa|ch|am|pm|buổi|meridiem/i.test(lab(i)) && i !== hh && i !== mm);
  const time = !hh ? inputs.find(i => i !== date && (/giờ|thời gian|time/i.test(lab(i)) || i.type === 'time')) : null;
  mark(date, 'date'); mark(hh, 'hh'); mark(mm, 'mm'); mark(ap, 'ap'); mark(time, 'time');
  const val = i => i ? (i.value || i.getAttribute('aria-valuetext') || i.getAttribute('aria-valuenow') || '') : '';
  return { dialog: dlgs.length > 0, date: !!date, dateVal: val(date), hh: !!hh, hhVal: hh?.getAttribute('aria-valuenow') ?? val(hh), mm: !!mm, mmVal: mm?.getAttribute('aria-valuenow') ?? val(mm),
    ap: !!ap, apVal: val(ap), time: !!time, timeVal: val(time), labels: inputs.map(lab).slice(0, 12) };
}

// helpers: { findTarget, putImage } (từ meta-auto.js). step(id, state, note) ghi tiến độ.
function createWebCompose({ findTarget, putImage }) {
  const find = (wc, spec) => wc.executeJavaScript(`(${findTarget})(${JSON.stringify(spec)})`).catch(() => null);
  const click = async (wc, spec) => {
    const r = await find(wc, spec); if (!r) return false;
    for (const type of ['mouseMoved', 'mousePressed', 'mouseReleased']) await wc.debugger.sendCommand('Input.dispatchMouseEvent', { type, x: r.x, y: r.y, button: 'left', clickCount: 1 });
    return true;
  };
  const waitFor = async (wc, spec, ms = 5000) => { for (let t = 0; t < ms; t += 250) { if (await find(wc, spec)) return true; await sleep(250); } return false; };
  const key = async (wc, k, vk, text = '', modifiers = 0) => {
    await wc.debugger.sendCommand('Input.dispatchKeyEvent', { type: text ? 'keyDown' : 'rawKeyDown', key: k, windowsVirtualKeyCode: vk, text, unmodifiedText: text, modifiers });
    await wc.debugger.sendCommand('Input.dispatchKeyEvent', { type: 'keyUp', key: k, windowsVirtualKeyCode: vk, modifiers });
  };
  const typeText = async (wc, s) => { for (const ch of String(s)) { if (/\d/.test(ch)) await key(wc, ch, 48 + Number(ch), ch); else await wc.debugger.sendCommand('Input.insertText', { text: ch }); } };

  // Đổi phiên sang Page: đặt cookie i_user (như Facebook làm khi bấm "Chuyển ngay"). Trả hàm khôi phục cookie cũ.
  const actAsPage = async (ses, pageId) => {
    const old = (await ses.cookies.get({ url: FB, name: 'i_user' }).catch(() => []))[0];
    await ses.cookies.set({ url: FB, name: 'i_user', value: String(pageId), domain: '.facebook.com', path: '/', secure: true, sameSite: 'no_restriction', expirationDate: Math.floor(Date.now() / 1000) + 3600 });
    return async () => {
      try {
        if (old) await ses.cookies.set({ url: FB, name: 'i_user', value: old.value, domain: old.domain || '.facebook.com', path: old.path || '/', secure: true, httpOnly: !!old.httpOnly, sameSite: old.sameSite || 'no_restriction', ...(old.expirationDate ? { expirationDate: old.expirationDate } : {}) });
        else await ses.cookies.remove(FB, 'i_user');
      } catch {}
    };
  };
  // Cookie chưa đủ (Facebook đòi đổi qua nút): mở trang Page, bấm "Chuyển ngay" / "Switch now".
  const switchByButton = async (wc, pageId) => {
    await wc.loadURL(`${FB}/${pageId}`).catch(() => {});
    for (let i = 0; i < 12; i++) {
      await sleep(1000);
      if (await click(wc, { role: 'button', text: /^(chuyển ngay|chuyển|switch now|switch)$/i.source, enabled: true })) {
        await sleep(2500);
        await click(wc, { selector: '[role="dialog"] [role="button"], [role="dialog"] button', text: /^(chuyển|switch|tiếp tục|continue)$/i.source, enabled: true });
        await sleep(3000);
        return true;
      }
    }
    return false;
  };
  const openCreate = async (wc, step) => {
    await wc.loadURL(CREATE_URL).catch(() => {});
    for (let i = 0; i < 30; i++) {
      await sleep(1000);
      if (/\/(login|checkpoint)|two_step_verification/i.test(wc.getURL())) return 'login';
      if (await wc.executeJavaScript(`(${markEditor})()`).catch(() => false)) return 'ok';
    }
    return 'fail';
  };

  // Điền bài trên facebook.com. Không bấm Đăng. Trả { done, error, restore } — gọi restore() sau khi xong để trả lại phiên cá nhân.
  const fill = async (wc, { pageId, pageName, text, image, when, messageButton }, step = () => {}) => {
    const dbg = wc.debugger;
    if (!dbg.isAttached()) dbg.attach('1.3');
    await dbg.sendCommand('Emulation.setFocusEmulationEnabled', { enabled: true }).catch(() => {});
    await dbg.sendCommand('Page.setWebLifecycleState', { state: 'active' }).catch(() => {});
    const done = { identity: false, text: !text, image: !image, button: !messageButton, schedule: !when }; let noScheduler = false;
    step('open', 'run', 'facebook.com/post/create');
    const restore = await actAsPage(wc.session, pageId);
    let st = await openCreate(wc, step);
    if (st === 'login') { step('open', 'fail', 'cần đăng nhập facebook.com'); return { done, error: 'login', restore }; }
    let who = st === 'ok' ? await wc.executeJavaScript(`(${actingAs})(${JSON.stringify(pageName || '')})`).catch(() => ({ ok: false })) : { ok: false };
    if (!who.ok && await switchByButton(wc, pageId)) {
      st = await openCreate(wc, step);
      who = st === 'ok' ? await wc.executeJavaScript(`(${actingAs})(${JSON.stringify(pageName || '')})`).catch(() => ({ ok: false })) : { ok: false };
    }
    if (st !== 'ok') { step('open', 'fail', 'không mở được trình tạo bài'); return { done, error: 'Không mở được trình tạo bài trên facebook.com.', restore }; }
    // Không chắc đang là Page → tuyệt đối không đăng (tránh đăng nhầm lên trang cá nhân).
    if (!who.ok) { step('open', 'fail', 'chưa chuyển được sang Page'); return { done, error: `facebook.com chưa chuyển sang Page "${pageName}".`, restore, who }; }
    done.identity = true; step('open', 'ok');
    try {
      // 1) Nội dung.
      if (text) {
        step('text', 'run');
        await click(wc, { selector: '[data-ga-web-editor]' }); await sleep(300);
        await dbg.sendCommand('Input.insertText', { text: String(text) }); await sleep(600);
        const head = String(text).trim().slice(0, 20);
        done.text = await wc.executeJavaScript(`[...document.querySelectorAll('[contenteditable="true"]')].some(e => e.innerText.includes(${JSON.stringify(head)}))`).catch(() => false);
        step('text', done.text ? 'ok' : 'fail');
      }
      // 2) Ảnh: bắt hộp chọn file khi bấm "Thêm ảnh hoặc video", đưa ảnh từ bộ nhớ vào; hoặc dùng ô file có sẵn.
      if (image) {
        step('image', 'run');
        const pics = () => wc.executeJavaScript(`[...document.querySelectorAll('img, video')].filter(e => /^(blob|data):/.test(e.currentSrc || e.src || '')).length`).catch(() => 0);
        const before = await pics();
        await dbg.sendCommand('Page.enable').catch(() => {});
        await dbg.sendCommand('Page.setInterceptFileChooserDialog', { enabled: true }).catch(() => {});
        const chooser = new Promise(resolve => {
          const on = (_e, method, params) => { if (method === 'Page.fileChooserOpened') { dbg.removeListener('message', on); resolve(params); } };
          dbg.on('message', on); setTimeout(() => { dbg.removeListener('message', on); resolve(null); }, 6000);
        });
        const opened = await click(wc, { text: /^(thêm ảnh(\/| hoặc )video|add photos?(\/| or )videos?)/i.source }) || await click(wc, { role: 'button', label: /ảnh\/video|photo\/video/i.source });
        const params = opened ? await chooser : null;
        let objectId = params?.backendNodeId ? (await dbg.sendCommand('DOM.resolveNode', { backendNodeId: params.backendNodeId }).catch(() => null))?.object?.objectId : '';
        if (!objectId) objectId = (await dbg.sendCommand('Runtime.evaluate', { expression: `[...document.querySelectorAll('input[type="file"]')].find(i => /image|\\*/.test(i.accept || '*')) || null` }).catch(() => null))?.result?.objectId || '';
        if (objectId && await putImage(dbg, objectId, image, 'bai-viet')) for (let t = 0; t < 40 && !done.image; t++) { await sleep(250); done.image = await pics() > before; }
        await dbg.sendCommand('Page.setInterceptFileChooserDialog', { enabled: false }).catch(() => {});
        step('image', done.image ? 'ok' : 'fail');
      }
      // 3) Nút "Nhận tin nhắn" (bài có nút Gửi tin nhắn trên Messenger). Kiểm tra bản xem trước có nút.
      if (messageButton) {
        step('button', 'run');
        const hasBtn = () => wc.executeJavaScript(`/gửi tin nhắn|send message/i.test(document.body.innerText)`).catch(() => false);
        for (let i = 0; i < 2 && !done.button; i++) {
          if (!(await click(wc, { text: /^(nhận tin nhắn|get messages)$/i.source }))) break;
          await sleep(1500);
          // Có thể hiện hộp chọn Messenger / WhatsApp → chọn Messenger rồi Lưu.
          await click(wc, { selector: '[role="dialog"] [role="radio"], [role="dialog"] [role="option"], [role="dialog"] label', text: /messenger/i.source });
          await click(wc, { selector: '[role="dialog"] [role="button"], [role="dialog"] button', text: /^(lưu|xong|áp dụng|save|done|apply)$/i.source, enabled: true });
          await sleep(1200);
          done.button = await hasBtn();
        }
        step('button', done.button ? 'ok' : 'fail');
      }
      // 4) Lên lịch: bấm "Lên lịch" ở cuối trình tạo bài → hộp chọn ngày giờ. Chưa bấm xác nhận (bước đăng làm).
      if (when) {
        step('schedule', 'run');
        const at = new Date(when * 1000), pad = n => String(n).padStart(2, '0');
        const SCHED = { role: 'button', text: /^(lên lịch|schedule|t(ù|u)y chọn lên lịch|lựa chọn lịch đăng|scheduling options)$/i.source, enabled: true };
        // Hộp "Lựa chọn lịch đăng" mở sẵn ở "Đăng ngay": chọn "Lên lịch đăng sau" thì mới có ô Ngày / Thời gian.
        const LATER = { text: /^(lên lịch đăng sau|schedule for later)$/i.source };
        const read = () => wc.executeJavaScript(`(${readScheduler})()`).catch(() => null);
        let s = null;
        for (let i = 0; i < 3; i++) {
          if (!(await click(wc, SCHED))) { await sleep(800); continue; }
          await sleep(1500);
          s = await read();
          if (!(s?.date || s?.hh || s?.time) && await click(wc, LATER)) { await sleep(800); s = await read(); }
          if (s?.date || s?.hh || s?.time) break;
        }
        if (s && (s.date || s.hh || s.time)) {
          if (s.date) {
            await click(wc, { selector: '[data-ga-sched="date"]' }); await sleep(250);
            await key(wc, 'a', 65, '', 2);
            const us = /mm\/dd/i.test(s.labels.join(' '));
            // Gõ đúng kiểu ô đang hiện: "15 Tháng 12, 2026" (facebook.com tiếng Việt) hoặc dd/mm/yyyy, mm/dd/yyyy.
            const text = /tháng/i.test(s.dateVal) ? `${at.getDate()} Tháng ${at.getMonth() + 1}, ${at.getFullYear()}`
              : us ? `${pad(at.getMonth() + 1)}/${pad(at.getDate())}/${at.getFullYear()}` : `${pad(at.getDate())}/${pad(at.getMonth() + 1)}/${at.getFullYear()}`;
            await dbg.sendCommand('Input.insertText', { text });
            await key(wc, 'Enter', 13, '\r'); await sleep(500);
          }
          if (s.hh) {
            const h12 = s.ap ? hour12(at.getHours()) : null;
            await click(wc, { selector: '[data-ga-sched="hh"]' }); await sleep(200); await typeText(wc, pad(h12 ? h12.h : at.getHours())); await sleep(200);
            if (s.mm) { await click(wc, { selector: '[data-ga-sched="mm"]' }); await sleep(200); await typeText(wc, pad(at.getMinutes())); await sleep(200); }
            if (s.ap) { await click(wc, { selector: '[data-ga-sched="ap"]' }); await sleep(200); await key(wc, h12.pm ? 'ArrowUp' : 'ArrowDown', h12.pm ? 38 : 40); await sleep(150);
              const now = await wc.executeJavaScript(`(document.querySelector('[data-ga-sched="ap"]')?.getAttribute('aria-valuetext') || document.querySelector('[data-ga-sched="ap"]')?.value || '')`).catch(() => '');
              if (/^(ch|pm)/i.test(now) !== h12.pm) { await key(wc, 'ArrowUp', 38); await sleep(150); } }
          } else if (s.time) {
            await click(wc, { selector: '[data-ga-sched="time"]' }); await sleep(250); await key(wc, 'a', 65, '', 2);
            await dbg.sendCommand('Input.insertText', { text: `${pad(at.getHours())}:${pad(at.getMinutes())}` }); await key(wc, 'Enter', 13, '\r');
          }
          await sleep(600);
          const r = await wc.executeJavaScript(`(${readScheduler})()`).catch(() => null) || {};
          const dateOk = !r.date || dateMatches(r.dateVal, at);
          let timeOk = false;
          if (r.hh) { let h = Number(r.hhVal); if (r.ap) { const pm = /^(ch|pm)/i.test(plain(r.apVal)) || /\b(ch|pm)\b/i.test(plain(r.apVal)); h = (h % 12) + (pm ? 12 : 0); } timeOk = h === at.getHours() && (!r.mm || Number(r.mmVal) === at.getMinutes()); }
          else if (r.time) timeOk = timeOf(r.timeVal) === at.getHours() * 60 + at.getMinutes();
          done.schedule = !!r.date && dateOk && timeOk;
          step('schedule', done.schedule ? 'ok' : 'fail', `${r.dateVal || ''} ${r.hhVal ?? ''}:${r.mmVal ?? ''} ${r.apVal || r.timeVal || ''}`.trim());
          fill.lastSched = r;
        } else { step('schedule', 'fail', 'không thấy hộp chọn ngày giờ'); noScheduler = true; }
      }
    } catch (e) { step('open', 'fail', e.message); return { done, error: e.message, restore }; }
    return { done, restore, noScheduler };
  };

  // Bấm Đăng / Lên lịch rồi chờ facebook.com xác nhận. Trả 'ok' | 'uncertain' | 'noclick'.
  const publish = async (wc, { text, when }) => {
    const DONE = /đã (được )?lên lịch|đã đăng|đã chia sẻ|bài viết của bạn đã|has been scheduled|scheduled your post|your post (is|was) (now )?(published|shared|live)|post (was )?(published|shared)/i;
    const head = String(text || '').trim().slice(0, 20);
    const status = () => wc.executeJavaScript(`(() => ({ url: location.href, alert: [...document.querySelectorAll('[role="alert"],[role="status"],[aria-live]')].map(e => e.innerText || '').join('\\n'),
      dialog: [...document.querySelectorAll('[role="dialog"]')].some(d => d.getBoundingClientRect().width > 0),
      kept: !${JSON.stringify(head)} || [...document.querySelectorAll('[contenteditable="true"]')].some(e => (e.innerText || '').includes(${JSON.stringify(head)})) }))()`).catch(() => ({ url: wc.getURL(), alert: '', kept: true }));
    let clicked = false;
    if (when) {
      // Nút xác nhận trong hộp chọn ngày giờ ("Lên lịch" / "Lưu" / "Xong"), sau đó có thể còn nút "Lên lịch" ở cuối trình tạo bài.
      clicked = await click(wc, { selector: '[role="dialog"] [role="button"], [role="dialog"] button', text: /^(lên lịch( bài viết)?|schedule( post)?|lưu|xong|save|done)$/i.source, enabled: true });
      await sleep(2000);
      const st = await status();
      if (/\/post\/create/.test(st.url) && !st.dialog && st.kept && !DONE.test(st.alert)) clicked = await click(wc, { role: 'button', text: /^(lên lịch|schedule)$/i.source, enabled: true }) || clicked;
    } else clicked = await click(wc, { role: 'button', text: /^(đăng|post|publish)$/i.source, enabled: true });
    if (!clicked) return 'noclick';
    let cleared = 0;
    for (let i = 0; i < 45; i++) {
      await sleep(1000);
      const st = await status();
      if (!/\/post\/create/.test(st.url) || DONE.test(st.alert)) return 'ok';
      if (head && !st.kept) { if (++cleared >= 2) return 'ok'; } else cleared = 0;
      // Hộp xác nhận (vd "Tiếp tục", "Đăng") → bấm tiếp.
      if (st.dialog) await click(wc, { selector: '[role="dialog"] [role="button"], [role="dialog"] button', text: /^(tiếp tục|continue|đăng|post|xác nhận|confirm|ok)$/i.source, enabled: true });
    }
    return 'uncertain';
  };
  return { fill, publish };
}

module.exports = { createWebCompose, dateMatches, timeOf, hour12, plain, actingAs, readScheduler, markEditor, CREATE_URL };
