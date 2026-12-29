// Tự động hoá trang Meta Business Suite (đã đăng nhập trong app) cho những việc Graph API bị chặn khi app chưa Live:
//  - lookupProfile: mở hội thoại của khách trong một khung ẩn, đọc ảnh đại diện + UID (link trang cá nhân);
//  - composePost: đăng / lên lịch bài. Ưu tiên giao diện facebook.com (www.facebook.com/post/create, fb-web-compose.js);
//    chưa được thì dùng trình soạn Business Suite (điền sẵn nội dung + ảnh + nút Gửi tin nhắn + giờ, tự bấm hoặc để bạn bấm).
// Mỗi lần chỉ làm một việc, có nghỉ giữa các lượt, để giống thao tác người thật.
const { clipboard, nativeImage, app } = require('electron');
const fs = require('fs'), path = require('path');
const sleep = ms => new Promise(r => setTimeout(r, ms));
const { createWebCompose } = require('./fb-web-compose');
const isLogin = url => /\/(login|checkpoint)|loginpage|two_step_verification/i.test(url);

// Chạy trong trang Business Suite. Ưu tiên khung thông tin khách (có "Xem trang cá nhân" + ảnh lớn cạnh tên):
// lấy link trang cá nhân (UID nếu link dạng profile.php?id=… / số) và ảnh gần link đó; không có thì tìm ảnh gần tên khách.
function extractProfile({ pageId, name }) {
  const norm = s => String(s || '').normalize('NFC').replace(/\s+/g, ' ').trim().toLowerCase();
  const want = norm(name);
  const srcOf = el => el.tagName.toLowerCase() === 'img' ? el.currentSrc || el.src : el.getAttribute('xlink:href') || el.getAttribute('href') || '';
  const isPic = el => /fbcdn|fbsbx|scontent/.test(srcOf(el));
  const size = el => { const r = el.getBoundingClientRect(); return Math.max(r.width, r.height) || Number(el.getAttribute('width')) || 0; };
  const unwrap = href => { try { const u = new URL(href, location.href); if (u.hostname.startsWith('l.') || u.pathname === '/l.php') return u.searchParams.get('u') || href; return u.href; } catch { return href || ''; } };
  const uidOf = href => { const m = unwrap(href).match(/^https?:\/\/(?:www\.|m\.|web\.)?facebook\.com\/(?:profile\.php\?id=(\d{5,})|(\d{5,}))(?:[/?&#]|$)/); const id = m && (m[1] || m[2]); return id && id !== String(pageId) ? id : ''; };
  const picNear = (el, levels = 6) => {
    let best = null;
    for (let box = el, i = 0; i < levels && box; i++, box = box.parentElement) {
      const pics = [...box.querySelectorAll('img,image')].filter(isPic);
      if (pics.length) { for (const p of pics) if (!best || size(p) > size(best)) best = p; break; }
    }
    return best;
  };
  let uid = '', profileUrl = '', best = null;
  // 1) Link "Xem trang cá nhân" trong khung thông tin khách.
  const link = [...document.querySelectorAll('a,[role="link"]')].find(a => /xem trang cá nhân|view profile|trang cá nhân|xem hồ sơ/i.test(a.textContent || a.getAttribute('aria-label') || ''));
  if (link) {
    const href = link.getAttribute('href') ? unwrap(link.href) : '';
    if (/facebook\.com\//.test(href)) { profileUrl = href; uid = uidOf(href); if (uid) profileUrl = `https://www.facebook.com/profile.php?id=${uid}`; }
    best = picNear(link);
  }
  // 2) Link trang cá nhân dạng số ở bất kỳ đâu (bỏ qua Page).
  if (!uid) for (const a of document.querySelectorAll('a[href]')) { const id = uidOf(a.href); if (id) { uid = id; profileUrl = `https://www.facebook.com/profile.php?id=${id}`; break; } }
  // 3) Ảnh gần tên khách.
  if (!best && want) {
    const named = [...document.querySelectorAll('span,div,a,h1,h2,h3,[aria-label],img[alt]')]
      .filter(el => norm(el.getAttribute('aria-label')) === want || norm(el.getAttribute('alt')) === want || (el.childElementCount === 0 && norm(el.textContent) === want));
    for (const el of named) {
      const p = el.tagName.toLowerCase() === 'img' && isPic(el) ? el : picNear(el);
      if (p && (!best || size(p) > size(best))) best = p;
    }
  }
  const nameSeen = !!want && document.body.innerText.toLowerCase().includes(want);
  // Khung thông tin phải đúng khách (có tên) thì mới tin ảnh/link lấy từ đó.
  if (want && !nameSeen) return { pic: '', uid: '', profileUrl: '', nameSeen };
  return { pic: best ? srcOf(best) : '', uid, profileUrl, nameSeen };
}

// Chạy trong trang Business Suite: đọc các dòng hội thoại đang hiện; scroll=true thì cuộn danh sách xuống để tải thêm.
function readRows(scroll) {
  const rows = [...document.querySelectorAll('[data-maiba-contact-id][data-maiba-contact-type="fb_user"]')].map(el => ({
    uid: el.getAttribute('data-maiba-contact-id'),
    name: (el.querySelector('[data-surface$="lib:thread_title"]')?.innerText || '').trim(),
    pic: [...el.querySelectorAll('img')].map(i => i.currentSrc || i.src).find(u => /scontent|fbcdn\.net\/v\//.test(u) && !/static\.xx/.test(u)) || '',
  })).filter(r => /^\d{5,}$/.test(r.uid) && r.name);
  let end = false;
  if (scroll && rows.length) {
    let box = document.querySelector('[data-maiba-contact-id]');
    while (box && !(box.scrollHeight > box.clientHeight + 5 && /auto|scroll/.test(getComputedStyle(box).overflowY))) box = box.parentElement;
    if (box) { const before = box.scrollTop; box.scrollTop = box.scrollHeight; end = box.scrollTop === before && before > 0; } else end = true;
  }
  return { rows, end };
}

// Chạy trong trang Business Suite: các hội thoại đang hiện, kèm tin cuối, giờ (chữ Meta ghi) và chưa đọc (tin cuối in đậm).
function readThreads(scroll) {
  // Mốc giờ ở cuối mỗi dòng: "09:28", "Hôm qua", "T6"/"Thứ 6"/"Thứ Sáu", "13 Tháng 11", "13/11", "1 ngày", "Nov 13", "Fri"…
  const isTime = s => s.length <= 24 && /^(vừa xong|now|just now|hôm nay|today|hôm qua|yesterday|\d+\s*(giây|phút|giờ|ngày|tuần|tháng|năm|[smhdwy])|\d{1,2}:\d{2}(\s*[ap]m)?|(th|thứ|t)\s?[2-7]|thứ\s+(hai|ba|tư|năm|sáu|bảy)|chủ nhật|cn|(mon|tue|wed|thu|fri|sat|sun)[a-z]*|\d{1,2}\s*(thg|tháng)\s*\d{1,2}(,?\s*\d{4})?|[a-z]{3}\s+\d{1,2}(,\s*\d{4})?|\d{1,2}\/\d{1,2}(\/\d{2,4})?)$/i.test(s);
  // Mọi dòng có UID khách (trừ Instagram/WhatsApp): Meta có thể gắn loại khác "fb_user" cho một số hội thoại (vd đang do AI trả lời).
  const rows = [...document.querySelectorAll('[data-maiba-contact-id]')].filter(el => !/ig|instagram|whatsapp|wa_/i.test(el.getAttribute('data-maiba-contact-type') || '')).map(el => {
    const title = el.querySelector('[data-surface$="lib:thread_title"]'), name = (title?.innerText || '').trim();
    const leaves = [...el.querySelectorAll('span,div,abbr')].filter(x => x.childElementCount === 0 && !title?.contains(x));
    const lines = leaves.map(x => (x.innerText || x.textContent || '').trim()).filter(s => s && s !== name && !/^[·•]$/.test(s));
    // Mốc giờ: dòng chữ giống giờ; không có thì lấy từ thẻ <abbr>/<time>/aria-label (Meta hay đổi cách hiện).
    const tagged = [...el.querySelectorAll('abbr, time, [aria-label]')].map(x => (x.getAttribute('aria-label') || x.getAttribute('title') || x.innerText || '').trim()).find(isTime);
    const time = lines.find(s => isTime(s) && !/^(hôm nay|today)$/i.test(s)) || lines.find(isTime) || tagged || ''; // "Hôm nay" chỉ dùng khi không có giờ cụ thể
    // Bỏ nhãn của Business Suite trên dòng (vd "Đã chu…", "Khách …", "Nov 02", "AI đang phản hồi") khỏi tin cuối.
    // Nhãn của Business Suite trên dòng (giai đoạn khách, nhãn AI…), kể cả khi Meta cắt ngắn bằng "…" hoặc "..." (vd "Đã chu...").
    const CHIPS = ['Hôm nay', 'Hôm qua', 'Today', 'Yesterday', 'AI đang phản hồi', 'AI đã chuyển', 'Trao đổi thêm', 'Đã chuyển đổi', 'Khách hàng mới', 'Tiếp nhận', 'Đủ tiêu chuẩn', 'Không hoạt động', 'Ordered', 'Intake', 'Qualified', 'Converted'];
    const cut = s => s.replace(/\s*(…|\.{3})$/, '');
    const chip = s => (s.length <= 14 && /…$/.test(s)) || /^[A-Z][a-z]{2} \d{1,2}$/.test(s) || CHIPS.some(c => c.toLowerCase() === s.toLowerCase() || (/(…|\.{3})$/.test(s) && cut(s).length >= 2 && c.toLowerCase().startsWith(cut(s).toLowerCase()))) || /^\+\d+ nhãn/.test(s);
    const snippet = lines.filter(s => s !== time && !chip(s)).sort((a, b) => b.length - a.length)[0] || '';
    const leaf = snippet && leaves.find(x => (x.innerText || x.textContent || '').trim() === snippet);
    return {
      uid: el.getAttribute('data-maiba-contact-id'), name, snippet, time, raw: time ? undefined : lines.slice(0, 8),
      unread: !!leaf && Number(getComputedStyle(leaf).fontWeight) >= 600,
      pic: [...el.querySelectorAll('img')].map(i => i.currentSrc || i.src).find(u => /scontent|fbcdn\.net\/v\//.test(u) && !/static\.xx/.test(u)) || '',
    };
  }).filter(r => /^\d{5,}$/.test(r.uid) && r.name);
  if (scroll && rows.length) { // danh sách chỉ vẽ phần đang thấy: cuộn xuống để Business Suite vẽ thêm
    let box = document.querySelector('[data-maiba-contact-id]');
    while (box && !(box.scrollHeight > box.clientHeight + 5 && /auto|scroll/.test(getComputedStyle(box).overflowY))) box = box.parentElement;
    if (box) box.scrollTop += box.clientHeight;
  }
  return rows;
}

// Chạy trong trang Business Suite: tin của hội thoại đang mở. Mỗi tin là một khối [data-message-id] trong cột hội thoại
// (theo giao diện thật 11/2026); bong bóng lệch phải = Page gửi, lệch trái = khách; dòng mốc "20:55 28 Tháng 10, 2026" = mốc giờ.
// scrollUp=true thì cuộn lên đầu để Business Suite tải tin cũ hơn.
function readMessages(scrollUp) {
  const col = document.querySelector('[data-surface$="lib:inbox:detail_column"]');
  if (!col) return null;
  const blocks = [...col.querySelectorAll('[data-message-id]')];
  if (scrollUp) {
    let box = blocks[0]?.parentElement;
    while (box && box !== col && !(box.scrollHeight > box.clientHeight + 20)) box = box.parentElement;
    if (box) box.scrollTop = 0;
    return { scrolled: true };
  }
  // Khung detail_column gồm cả cột thông tin khách bên phải → lấy đúng vùng danh sách tin (hoặc hợp các khối tin) để chia trái/phải.
  const list = col.querySelector('[aria-label^="Vùng chứa danh sách tin nhắn"], [aria-label^="Message list container"], [role="log"], [role="grid"]');
  const lr = list?.getBoundingClientRect();
  const br = blocks.map(b => b.getBoundingClientRect()).filter(b => b.width > 0);
  const area = lr?.width > 100 ? lr : br.length ? { left: Math.min(...br.map(b => b.left)), right: Math.max(...br.map(b => b.right)), width: Math.max(...br.map(b => b.right)) - Math.min(...br.map(b => b.left)) } : col.getBoundingClientRect();
  const mid = area.left + area.width / 2, items = [];
  for (const el of blocks) {
    // Khối [data-message-id] có khi rộng cả cột → xét chính nội dung (chữ/ảnh): sát lề phải = tin của Page, sát lề trái = tin khách.
    const r = el.getBoundingClientRect();
    const parts = [...el.querySelectorAll('[dir="auto"]')].filter(x => !x.parentElement.closest('[dir="auto"]'));
    const boxes = [...parts, ...el.querySelectorAll('img')].map(x => x.getBoundingClientRect()).filter(b => b.width > 4 && b.height > 4);
    const L = boxes.length ? Math.min(...boxes.map(b => b.left)) : r.left, R = boxes.length ? Math.max(...boxes.map(b => b.right)) : r.right;
    const mine = boxes.length ? (L - area.left) > (area.right - R) : r.left + r.width / 2 > mid;
    const text = parts.map(x => (x.innerText || '').trim()).filter(Boolean).join('\n');
    const un = u => { for (let i = 0; i < 4; i++) { const m = String(u).match(/[?&](?:u|original_url|url)=([^&]+)/); if (!m || !/l\.php|media_fallback|safe_image/.test(u)) break; let x = m[1]; for (let j = 0; j < 3 && /%[0-9a-f]{2}/i.test(x); j++) { try { x = decodeURIComponent(x); } catch { break; } } u = x; } return u; };
    const share = [...el.querySelectorAll('a[href]')].map(a => un(a.href)).find(u => /^https?:\/\//.test(u) && !/fbcdn\.net|business\.facebook\.com\/latest|messenger\.com/.test(u) && /\/(share|posts|reel|reels|videos|watch|story\.php|permalink|photo|photos|groups|p)\b|fb\.watch|tiktok\.com|youtu|instagram\.com/i.test(u));
    if (text || share) items.push({ y: r.top, mine, text, ...(share ? { share } : {}) });
    for (const img of el.querySelectorAll('img')) {
      const b = img.getBoundingClientRect(), src = img.currentSrc || img.src;
      if (Math.max(b.width, b.height, img.naturalWidth || 0) >= 60 && /fbcdn\.net|scontent|^blob:/.test(src)) items.push({ y: b.top + 0.1, mine, pic: src });
    }
  }
  const SEP = /^\d{1,2}:\d{2}(\s+\d{1,2}\s+tháng\s+\d{1,2}(,\s*\d{4})?)?$|^(hôm nay|hôm qua|today|yesterday)\b/i;
  const seen = new Set();
  for (const el of col.querySelectorAll('div,span')) {
    if (el.childElementCount || el.closest('[data-message-id],[data-surface$="detail_view_header"],[contenteditable="true"]')) continue;
    const t = (el.innerText || '').trim(), y = el.getBoundingClientRect().top;
    if (SEP.test(t) && !seen.has(t + y)) { seen.add(t + y); items.push({ y: y - 0.1, sep: t }); }
  }
  items.sort((a, b) => a.y - b.y);
  // Trạng thái tin cuối của Page mà Business Suite đang hiện (avatar "Đã xem bởi…", biểu tượng Đã nhận / Đã gửi).
  const lab = el => (el.getAttribute('aria-label') || el.getAttribute('alt') || el.getAttribute('title') || '').trim();
  const marks = [...col.querySelectorAll('[aria-label],img[alt],[title]')].map(lab);
  const domRc = marks.some(t => /^(Đã xem|Seen)( bởi| by|$)/i.test(t)) ? 'seen' : marks.some(t => /^(Đã nhận|Delivered)$/i.test(t)) ? 'dlv' : marks.some(t => /^(Đã gửi|Sent)$/i.test(t)) ? 'sent' : '';
  return { messages: items.map(({ y, ...m }) => m), count: blocks.length, domRc };
}

// Chạy trong trang: link bài trong các thẻ chia sẻ đang hiện (mỗi khối tin [data-message-id] → link đã gỡ lớp bọc l.php?u=).
function domShares() {
  const un = u => { for (let i = 0; i < 4; i++) { const m = String(u).match(/[?&](?:u|original_url|url)=([^&]+)/); if (!m || !/l\.php|media_fallback|safe_image/.test(u)) break; let x = m[1]; for (let j = 0; j < 3 && /%[0-9a-f]{2}/i.test(x); j++) { try { x = decodeURIComponent(x); } catch { break; } } u = x; } return u; };
  const out = {};
  for (const el of document.querySelectorAll('[data-message-id]')) {
    const hrefs = [...el.querySelectorAll('a[href]')].map(a => un(a.href)).filter(u => /^https?:\/\//.test(u) && !/fbcdn\.net|business\.facebook\.com\/latest|\/messages\/|messenger\.com/.test(u));
    const u = hrefs.find(h => /\/(share|posts|reel|reels|videos|watch|story\.php|permalink|photo|photos|groups|p)\b|fb\.watch|tiktok\.com|youtu|instagram\.com/i.test(h)) || hrefs[0];
    if (u) out[el.getAttribute('data-message-id')] = u;
    const raw = [...el.querySelectorAll('a[href]')].map(a => a.href.slice(0, 300));
    if (raw.length || el.querySelector('img')) (out.__raw || (out.__raw = [])).push({ id: el.getAttribute('data-message-id'), hrefs: raw, text: (el.innerText || '').replace(/\s+/g, ' ').slice(0, 80), roles: [...el.querySelectorAll('[role=link],[role=button]')].map(b => (b.getAttribute('aria-label') || b.innerText || '').slice(0, 40)).slice(0, 6) });
  }
  return out;
}

// Chạy trong trang: tìm phần tử hiện trên màn hình theo selector / role / chữ / nhãn (aria-labelledby), cuộn vào giữa, trả toạ độ tâm.
function findTarget({ selector, role, text, label, enabled }) {
  const re = s => s ? new RegExp(s, 'i') : null, tRe = re(text), lRe = re(label);
  const shown = el => { const r = el.getBoundingClientRect(); return r.width > 2 && r.height > 2 && getComputedStyle(el).visibility !== 'hidden'; };
  const own = el => (el.innerText || el.getAttribute('aria-label') || '').trim();
  let list = [...document.querySelectorAll(selector || (role ? `[role="${role}"]` : 'button,[role="button"],a,span,div,label'))];
  if (tRe) list = list.filter(el => tRe.test(own(el)) && (selector || role || ![...el.children].some(c => tRe.test(own(c)))));
  if (lRe) list = list.filter(el => (el.getAttribute('aria-labelledby') || '').split(' ').some(id => lRe.test((document.getElementById(id)?.innerText || '').trim())));
  if (enabled) list = list.filter(el => el.getAttribute('aria-disabled') !== 'true' && !el.disabled);
  const el = list.find(shown);
  if (!el) return null;
  el.scrollIntoView({ block: 'center', inline: 'center' });
  const r = el.getBoundingClientRect();
  return { x: Math.round(r.left + r.width / 2), y: Math.round(r.top + r.height / 2) };
}

// Đưa ảnh (data URL) thẳng từ bộ nhớ vào ô chọn file của trang (không ghi file ra máy). Trả true nếu ô nhận đúng 1 file.
async function putImage(dbg, objectId, image, base) {
  const m = String(image || '').match(/^data:(image\/(\w+));base64,(.+)$/);
  if (!m || !objectId) return false;
  const r = await dbg.sendCommand('Runtime.callFunctionOn', { objectId, returnByValue: true,
    arguments: [{ value: m[3] }, { value: m[1] }, { value: `${base}.${m[2] === 'jpeg' ? 'jpg' : m[2]}` }],
    functionDeclaration: `function (b64, type, name) {
      const bin = atob(b64), bytes = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
      const dt = new DataTransfer(); dt.items.add(new File([bytes], name, { type }));
      this.files = dt.files;
      const n = this.files.length; // đếm trước: trang thường xoá ô chọn file ngay sau khi nhận ảnh
      this.dispatchEvent(new Event('input', { bubbles: true })); this.dispatchEvent(new Event('change', { bubbles: true }));
      return n;
    }` }).catch(() => null);
  return r?.result?.value === 1;
}

function createMetaAuto({ worker, makeWorker = null, composer, metaView, showMeta = () => () => {}, metaShown = () => true, notify = () => {}, progress = () => {}, threadChanged = () => {}, listChanged = () => {}, receiptChanged = () => {}, threadRead = () => {}, isAway = () => false, isSafe = () => false }) {
  // Hội thoại đang mở trong khung ẩn có tin mới/đổi → báo ngay cho Hộp thư (không phải chờ chu kỳ đọc lại).
  // Trang ẩn theo dõi khung tin bằng MutationObserver và in một dấu hiệu ra console; ở đây bắt dấu hiệu đó.
  const watchThread = wc => wc.executeJavaScript(`(() => { try { window.__gaObs?.disconnect(); } catch {}
    const col = document.querySelector('[data-surface$="lib:inbox:detail_column"]'); if (!col) return false;
    let t = 0; window.__gaObs = new MutationObserver(() => { clearTimeout(t); t = setTimeout(() => console.log('__GA_THREAD_CHANGED__'), 500); });
    window.__gaObs.observe(col, { childList: true, subtree: true, characterData: true }); return true; })()`).catch(() => false);
  // Hai hàng chờ riêng: đọc avatar (khung ẩn) không phải chờ trình soạn bài (có thể mở lâu).
  const makeQueue = () => { let chain = Promise.resolve(); return fn => (chain = chain.then(fn, fn)); };
  // Khung ẩn làm từng việc một. Việc bạn đang chờ (mở hội thoại, gửi tin) được chen lên trước việc chạy nền (đọc danh sách, tra avatar).
  const makePrioQueue = () => {
    const tasks = []; let running = false;
    const next = async () => {
      if (running || !tasks.length) return;
      running = true;
      tasks.sort((a, b) => b.prio - a.prio || a.n - b.n);
      const t = tasks.shift(); q.runningSince = Date.now(); q.runningPrio = t.prio; q.runningWhat = t.what || '';
      // Một việc treo (trang đang chuyển, lệnh không trả lời) không được chặn cả hàng: quá 2,5 phút thì bỏ, làm việc sau.
      let timer; const limit = new Promise((_, bad) => { timer = setTimeout(() => bad(new Error('Khung Business Suite không phản hồi (quá 150 giây). Thử lại.')), 150e3); });
      try { t.ok(await Promise.race([t.fn(), limit])); } catch (e) { t.bad(e); } finally { clearTimeout(timer); running = false; q.runningSince = 0; next(); }
    };
    let n = 0;
    const q = (fn, prio = 0, what = '') => new Promise((ok, bad) => { tasks.push({ fn, prio, ok, bad, n: n++, what }); next(); });
    q.size = () => tasks.length;
    q.urgent = () => tasks.some(t => t.prio > 0);
    q.waiting = () => tasks.length; // có việc bạn đang chờ (mở hội thoại, gửi tin) → việc nền nên dừng sớm
    return q;
  };
  const composeQueue = makeQueue();
  // Mỗi Page một khung ẩn riêng (chạy song song): đọc danh sách Page này không làm mất hội thoại đang mở của Page khác,
  // bấm khách Page nào cũng mở ngay trong khung của Page đó. Khung đầu tiên dùng cửa sổ có sẵn; tối đa 8 khung, dư thì đóng khung lâu không dùng.
  const slots = new Map();
  // Lệnh chạy trong trang có thể không bao giờ trả lời (trang đang tải lại, khung bị treo) → giới hạn 20 giây mỗi lệnh.
  const guard = wc => {
    if (!wc || wc.__gaGuard) return; wc.__gaGuard = true;
    const run = wc.executeJavaScript.bind(wc);
    wc.executeJavaScript = (code, ...rest) => Promise.race([run(code, ...rest), new Promise((_, bad) => setTimeout(() => bad(new Error('Trang không trả lời')), 20e3))]);
    const send = wc.debugger.sendCommand.bind(wc.debugger);
    wc.debugger.sendCommand = (...a) => Promise.race([send(...a), new Promise((_, bad) => setTimeout(() => bad(new Error('DevTools không trả lời')), 20e3))]);
  };
  guard(worker.webContents);
  // Khung ẩn chỉ cần chữ: chặn video, font và ảnh giao diện (sprite/biểu tượng của Meta) → trang tải nhanh, nhẹ máy.
  // Ảnh trong tin (scontent) và ảnh đại diện vẫn tải để app lấy được. Chỉ áp dụng cho khung ẩn, cột Meta bạn xem vẫn đầy đủ.
  // Kèm theo: ghi lại vài gói dữ liệu tin nhắn gốc Business Suite tải về (để chuyển sang đọc dữ liệu gốc, nhanh hơn đọc màn hình).
  const BLOCK = [{ resourceType: 'Media' }, { resourceType: 'Font' }, { urlPattern: '*static.xx.fbcdn.net*', resourceType: 'Image' }, { urlPattern: '*/rsrc.php/*', resourceType: 'Image' }];
  // ── Dữ liệu gốc Business Suite (giao thức "Lightspeed", qua WebSocket/HTTP của khung ẩn) ──
  // Mỗi gói là cây lệnh [5, "tênLệnh", ...tham số]; số lớn dạng [19,"123"], rỗng [9]. Vị trí tham số đọc từ mẫu thật 11/2026:
  //  upsertMessage: 0 chữ · 3 khách (thread) · 5 giờ (ms) · 8 mã tin · 10 người gửi
  //  insertBlobAttachment: 3/8 ảnh · 6 loại · 27 thread · 31 giờ · 32 mã tin   ·  insertXmaAttachment: 8 ảnh · 25 thread · 29 giờ · 30 mã tin · 58 tiêu đề
  //  deleteThenInsertThread: 0 giờ hoạt động · 1 đã đọc tới · 2 tin cuối · 4 ảnh · 7 thread · 10 thư mục · 18 Page
  //  deleteThenInsertContact: 0 id · 2 ảnh · 9 tên   ·  insertNewMessageRange: 0 thread (đã tải 1 đoạn tin của hội thoại)
  const lsStores = new Map(); // pageId -> { threads, contacts, msgs: Map(uid -> Map(mid -> tin)), loaded:Set(uid), at }
  const lsStore = pageId => { pageId = String(pageId); let st = lsStores.get(pageId); if (!st) lsStores.set(pageId, st = { threads: new Map(), contacts: new Map(), msgs: new Map(), loaded: new Set(), rcpt: new Map(), reacts: new Map(), shares: new Map(), at: 0 }); return st; };
  const lsVal = x => Array.isArray(x) ? (x[0] === 19 ? x[1] : x[0] === 9 ? null : x) : x;
  const lsMsg = (st, uid, mid) => { let m = st.msgs.get(uid); if (!m) st.msgs.set(uid, m = new Map()); let x = m.get(mid); if (!x) m.set(mid, x = { mid, ts: 0, text: '', mine: false, pic: '' }); return x; };
  // Lấy các gói Lightspeed { step: [...] } từ bất kỳ dạng bọc nào: gói WebSocket {"payload":"…"}, phản hồi GraphQL
  // {"data":{…{"payload":"…"}}}, hay trang HTML lúc mở Hộp thư (Meta gửi sẵn danh sách khách trong trang).
  function lsPayloads(raw) {
    const out = [], i = raw.indexOf('{"');
    if (i >= 0 && raw.length < 3e6) try { const outer = JSON.parse(raw.slice(i)); if (typeof outer.payload === 'string') { const p = JSON.parse(outer.payload); if (p?.step) return [p]; } } catch {}
    const re = /"payload":"((?:[^"\\]|\\.)*)"/g; let m, n = 0;
    while ((m = re.exec(raw)) && n++ < 200) {
      if (!m[1].includes('step')) continue;
      try { const p = JSON.parse(JSON.parse('"' + m[1] + '"')); if (p?.step) out.push(p); } catch {}
    }
    return out;
  }
  // Thẻ chia sẻ gần nhất (dữ liệu gốc + màn hình) → Downloads/GetHelps-debug/the-chia-se.json để tìm chỗ Meta để link bài.
const shareDump = { ls: [], dom: [] };
// Link bài trong thẻ chia sẻ: gỡ lớp bọc l.php?u= / media_fallback?original_url= (mã hoá 1–2 lần), bỏ link ảnh fbcdn.
function lsUnwrap(u) {
  u = String(u || '');
  for (let i = 0; i < 4; i++) {
    const m = u.match(/[?&](?:u|original_url|url)=([^&]+)/); if (!m || !/l\.php|media_fallback|\/emg1\/|safe_image|lookaside/.test(u)) break;
    let x = m[1]; for (let j = 0; j < 3 && /%[0-9a-f]{2}/i.test(x); j++) { try { x = decodeURIComponent(x); } catch { break; } }
    u = x;
  }
  if (u.startsWith('/')) return '';
  return /^https?:\/\//.test(u) ? u : '';
}
const LS_POST = /\/(share|posts|reel|reels|videos|watch|story\.php|permalink|photo|photos|groups|p)\b|fb\.watch|tiktok\.com|youtu|instagram\.com|threads\.(net|com)|shopee|lazada/i;
function lsShareUrl(vals) {
  const urls = (vals || []).filter(x => typeof x === 'string' && /https?:|original_url=|l\.php/.test(x)).map(lsUnwrap)
    .filter(u => u && !/fbcdn\.net|tiktokcdn|lookaside|\.(jpe?g|png|webp|gif|mp4)(\?|$)/i.test(u));
  return urls.find(u => LS_POST.test(u)) || urls.find(u => !/^https?:\/\/(www\.|m\.)?facebook\.com\/[^/?#]+\/?$/.test(u)) || '';
}
function lsIngest(pageId, raw) {
    if (!/payload/.test(raw)) return null;
    const ps = lsPayloads(raw); if (!ps.length) return null;
    const st = lsStore(pageId), pid = String(pageId), threads = new Set(), rc = new Set(), pr = new Set(); let list = false, seen = 0;
    // Mốc khách đã nhận / đã xem (ms). addParticipantIdToGroupThread: 0 thread · 1 người · 2 đã xem tới · 3 đã nhận tới;
    // updateReadReceipt / updateDeliveryReceipt: 0 mốc · 1 thread · 2 người. Chỉ lấy của chính khách (người = thread), bỏ của Page.
    const setRc = (uid, k, at) => { at = Number(at) || 0; if (!/^\d+$/.test(uid) || uid === pid || !at) return; let x = st.rcpt.get(uid); if (!x) st.rcpt.set(uid, x = { read: 0, dlv: 0 });
      if (at > x[k]) { x[k] = at; if (k === 'read' && at > x.dlv) x.dlv = at; rc.add(uid); } };
    for (const p of ps) (function walk(a) {
      if (!Array.isArray(a)) return;
      if (a[0] === 5 && typeof a[1] === 'string') {
        const v = a.slice(2).map(lsVal), n = a[1];
        if (n === 'upsertMessage' || n === 'insertMessage') {
          const uid = String(v[3] || ''); if (/^\d+$/.test(uid) && v[8]) {
            const x = lsMsg(st, uid, String(v[8])); x.ts = Number(v[5]) || x.ts; x.text = v[0] && v[0] !== 'null' ? String(v[0]) : x.text; x.mine = String(v[10]) !== uid; threads.add(uid);
            // Khách chưa có trong dữ liệu gốc (danh sách đầu Meta tải sẵn trước khi app nghe): tạo dòng từ tin này.
            if (uid !== pid && !st.threads.has(uid)) st.threads.set(uid, { uid, at: 0, read: 0, snippet: '', pic: '', folder: '' });
          }
        } else if (n === 'insertBlobAttachment' || n === 'insertXmaAttachment') {
          const blob = n === 'insertBlobAttachment', uid = String(v[blob ? 27 : 25] || ''), mid = v[blob ? 32 : 30];
          if (/^\d+$/.test(uid) && mid) { const x = lsMsg(st, uid, String(mid)); x.ts = x.ts || Number(v[blob ? 31 : 29]) || 0;
            const url = [v[8], v[3]].find(u => /^https:\/\//.test(u || '')); if (url) x.pic = url;
            if (!blob && !x.text && v[58]) x.text = String(v[58]);
            if (!blob) (st.xma || (st.xma = new Set())).add(String(mid));
            if (!blob) { shareDump.ls.unshift({ at: new Date().toISOString(), page: pid, mid: String(mid), kind: 'xma', link: st.shares.get(String(mid)) || '', vals: v.map((x, k) => [k, x]).filter(([, x]) => x !== null && x !== undefined && x !== '' && x !== false && x !== 0 && x !== '0').map(([k, x]) => k + ': ' + String(x).slice(0, 400)) }); shareDump.ls.splice(8); shareDump.dirty = 1; }
            // Thẻ chia sẻ (khách bấm Chia sẻ bài / reel / TikTok, tin không có chữ link): link bài nằm bọc trong ảnh dự phòng (original_url=…).
            if (!blob && !st.shares.has(String(mid))) { const su = lsShareUrl(v); if (su) st.shares.set(String(mid), su); }
            threads.add(uid); }
        } else if (n === 'deleteThenInsertThread') {
          const uid = String(v[7] || ''); if (/^\d+$/.test(uid) && uid !== pid && (!v[18] || String(v[18]) === pid)) {
            st.threads.set(uid, { uid, at: Number(v[0]) || 0, read: Number(v[1]) || 0, snippet: String(v[2] || ''), pic: /^https/.test(v[4] || '') ? v[4] : '', folder: String(v[10] || '') }); list = true; seen++; }
        } else if (n === 'deleteThenInsertContact') {
          const id = String(v[0] || ''); if (/^\d+$/.test(id) && v[9]) st.contacts.set(id, { name: String(v[9]), pic: /^https/.test(v[2] || '') ? v[2] : '' });
        } else if (n === 'insertAttachmentCta') {
          // Nút của thẻ chia sẻ: 5 mã tin · 7 loại (xma_web_url) · 9 link đích (thường bọc l.php?u=…) → link bài thật.
          const mid = String(v[5] || ''), url = lsShareUrl([v[9], v[8], v[10]]);
          if (/^mid\./.test(mid)) { shareDump.ls.unshift({ at: new Date().toISOString(), page: pid, mid, kind: 'cta', link: url, vals: v.map((x, k) => k + ': ' + String(x).slice(0, 400)) }); shareDump.ls.splice(8); shareDump.dirty = 1; }
          if (/^mid\./.test(mid) && url && /web_url|open_url|link/i.test(String(v[7] || 'web_url'))) { st.shares.set(mid, url); const uid = String(v[3] || ''); if (/^\d+$/.test(uid)) threads.add(uid); }
        } else if (n === 'upsertReaction' || n === 'deleteReaction') {
          // upsertReaction: 0 thread · 1 giờ tin · 2 mã tin · 3 người thả · 4 biểu tượng   ·  deleteReaction: 0 thread · 1 mã tin · 2 người
          const up = n === 'upsertReaction', uid = String(v[0] || ''), mid = String(up ? v[2] : v[1] || ''), who = String(up ? v[3] : v[2] || '');
          if (/^\d+$/.test(uid) && /^mid\./.test(mid) && who) { let r = st.reacts.get(mid); if (!r) st.reacts.set(mid, r = new Map());
            if (up && v[4]) r.set(who, String(v[4])); else r.delete(who); threads.add(uid); }
        } else if (n === 'addParticipantIdToGroupThread') {
          const uid = String(v[0] || ''); if (String(v[1]) === uid) { setRc(uid, 'read', v[2]); setRc(uid, 'dlv', v[3]); }
        } else if (n === 'updateReadReceipt' || n === 'updateDeliveryReceipt') {
          const uid = String(v[1] || ''); if (String(v[2]) === uid) setRc(uid, n === 'updateReadReceipt' ? 'read' : 'dlv', v[0]);
          // Page đã đọc hội thoại (bạn đọc trên điện thoại / Business Suite / trả lời): cập nhật mốc đã đọc → app bỏ số chưa đọc.
          else if (n === 'updateReadReceipt' && String(v[2]) === pid && /^\d+$/.test(uid)) { const t = st.threads.get(uid), at = Number(v[0]) || 0;
            if (t && at > (t.read || 0)) { t.read = at; pr.add(uid); list = true; } }
        } else if (n === 'insertNewMessageRange') {
          // Đoạn tin thật sự (tin đầu khác tin cuối) = đã tải hội thoại; danh sách hội thoại cũng gửi "đoạn" 1 tin cuối, không tính.
          const uid = String(v[0] || ''); if (/^\d+$/.test(uid) && v[3] && v[4] && v[3] !== v[4]) { st.loaded.add(uid); threads.add(uid); }
        }
      }
      for (const x of a) if (Array.isArray(x)) walk(x);
    })(p.step);
    if (seen >= 5) st.seeded = Date.now(); // vừa nhận nguyên danh sách hội thoại (lúc mở Hộp thư) → dữ liệu gốc đủ để dùng thay đọc màn hình
    // Tin mới của hội thoại: cập nhật luôn dòng hội thoại (giờ, tin cuối) để danh sách đúng ngay.
    for (const uid of threads) {
      const ms = [...(st.msgs.get(uid)?.values() || [])].sort((a, b) => b.ts - a.ts)[0], t = st.threads.get(uid);
      if (ms && t && ms.ts > t.at) { t.at = ms.ts; t.snippet = (ms.mine ? 'Bạn: ' : '') + (ms.text || (ms.pic ? 'Đã gửi một ảnh.' : st.shares.has(ms.mid) ? 'Đã chia sẻ một bài viết.' : '')); if (!ms.mine) t.read = 1; list = true; } // read=1 (< giờ tin) = chưa đọc
    }
    if (threads.size || list) st.at = Date.now();
    return { threads, list, rc, pr };
  }
  // Tin của một hội thoại từ dữ liệu gốc → định dạng như readMessages (mốc giờ khi cách nhau > 30 phút).
  const lsMessages = (pageId, uid) => {
    const sh = lsStore(pageId).shares;
    const all = [...(lsStore(pageId).msgs.get(String(uid))?.values() || [])].filter(m => m.ts && (m.text || m.pic || sh.has(m.mid))).sort((a, b) => a.ts - b.ts);
    const out = []; let last = 0;
    for (const m of all) {
      if (m.ts - last > 30 * 60e3) { const d = new Date(m.ts), hm = `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
        out.push({ sep: new Date().toDateString() === d.toDateString() ? hm : `${hm} ${d.getDate()} Tháng ${d.getMonth() + 1}, ${d.getFullYear()}` }); }
      const rx = lsStore(pageId).reacts.get(m.mid), re = rx?.size ? [...rx].map(([who, e]) => ({ e, mine: who === String(pageId) })) : null;
      last = m.ts; out.push({ mine: m.mine, text: m.text, ...(m.pic ? { pic: m.pic } : {}), ...(sh.has(m.mid) ? { share: sh.get(m.mid) } : lsStore(pageId).xma?.has(m.mid) ? { xma: true } : {}), ts: m.ts, mid: m.mid, ...(re ? { re } : {}) });
    }
    return out;
  };
  // Số câu khách nhắn liên tiếp ở cuối hội thoại (từ sau tin trả lời gần nhất của Page).
  const lsStreak = (st, uid) => { let n = 0; for (const m of [...(st.msgs.get(String(uid))?.values() || [])].filter(x => x.ts && (x.text || x.pic)).sort((a, b) => b.ts - a.ts)) { if (m.mine) break; n++; } return n; };
  // Có dữ liệu gốc mới: báo Hộp thư ngay (danh sách đổi / hội thoại đang mở có tin mới), không chờ đọc màn hình.
  const lsGot = (pageId, raw) => {
    const r = lsIngest(pageId, raw); if (!r) return;
    const sl = slots.get(String(pageId));
    if (r.list || r.threads.size) { if (Date.now() - (sl?.lastList || 0) > 800) { if (sl) sl.lastList = Date.now(); try { listChanged(String(pageId)); } catch {} } }
    // Kèm tin cuối của hội thoại → Hộp thư sửa ngay dòng khách (tin cuối, giờ, đưa lên đầu) không cần đọc lại danh sách.
    const st = lsStore(pageId);
    for (const uid of r.threads) {
      const m = [...(st.msgs.get(uid)?.values() || [])].filter(x => x.ts && (x.text || x.pic || st.shares.has(x.mid))).sort((a, b) => b.ts - a.ts)[0];
      const info = m ? { ts: m.ts, mid: m.mid, streak: lsStreak(st, uid), mine: m.mine, pic: m.pic || '', text: m.text || (m.pic ? 'Đã gửi một ảnh.' : ''), name: st.contacts.get(uid)?.name || '' } : null;
      try { threadChanged(`${pageId}:${uid}`, info); } catch {}
    }
    for (const uid of r.rc) { try { receiptChanged(`${pageId}:${uid}`, st.rcpt.get(uid)); } catch {} }
    for (const uid of r.pr) { try { threadRead(`${pageId}:${uid}`, st.threads.get(uid)?.read || 0); } catch {} }
  };
  const lsRcpt = (pageId, uid) => lsStores.get(String(pageId))?.rcpt.get(String(uid)) || null;
  const withRcpt = (args, r) => r && typeof r === 'object' && Array.isArray(r.messages) ? { ...r, rcpt: lsRcpt(args.pageId, args.uid) } : r;
  // Trạng thái các khung ẩn → Downloads/GetHelps-debug/trang-thai.json (30 giây/lần) để chẩn đoán khi chậm/kẹt.
  setInterval(() => {
    try {
      const now = Date.now(), data = { at: new Date().toISOString(), slots: [...slots.values()].map(sl => {
        const st = lsStores.get(sl.pageId) || {};
        return { page: sl.pageId, url: (() => { try { return sl.win.webContents.getURL().replace(/[?&](business_id|ir_qe_exposed)=[^&]*/g, '').slice(0, 120); } catch { return 'đã đóng'; } })(),
          opened: sl.opened, busySec: sl.queue.runningSince ? Math.round((now - sl.queue.runningSince) / 1000) : 0, busyPrio: sl.queue.runningPrio, waiting: sl.queue.waiting?.() || 0,
          wsFrames: st.frames || 0, lsThreads: st.threads?.size || 0, lsContacts: st.contacts?.size || 0, lsLoaded: st.loaded?.size || 0, lsAgoSec: st.at ? Math.round((now - st.at) / 1000) : null,
          rcpt: st.rcpt?.size || 0, rcptOpen: sl.opened ? st.rcpt?.get(String(sl.opened).split(':').pop()) || null : null,
          lsTop: st.threads ? [...st.threads.values()].sort((a, b) => b.at - a.at).slice(0, 3).map(t => (st.contacts.get(t.uid)?.name || '?').slice(0, 3) + '… ' + new Date(t.at).toISOString().slice(5, 16)) : [] };
      }), send: [...sendSlots.values()].map(ss => ({ page: ss.pageId, opened: ss.opened, busySec: ss.queue.runningSince ? Math.round((now - ss.queue.runningSince) / 1000) : 0, waiting: ss.queue.waiting?.() || 0,
        url: (() => { try { return ss.win.webContents.getURL().slice(0, 100); } catch { return 'đã đóng'; } })() })) };
      const dir = path.join(app.getPath('downloads'), 'GetHelps-debug'); fs.mkdirSync(dir, { recursive: true });
      fs.writeFileSync(path.join(dir, 'trang-thai.json'), JSON.stringify(data, null, 1));
      if (shareDump.dirty) { shareDump.dirty = 0; fs.writeFileSync(path.join(dir, 'the-chia-se.json'), JSON.stringify({ at: new Date().toISOString(), ls: shareDump.ls, dom: shareDump.dom }, null, 1)); }
    } catch {}
  }, 30e3);
  // Mẫu gói tin gửi (Downloads/GetHelps-debug/ls-gui-mau.json, 12 gói gần nhất): chỉ ghi trong ~20 giây quanh mỗi lần app gửi tin.
  const sentSamples = [];
  const sentSample = (pageId, x) => { try { sentSamples.unshift({ page: String(pageId), ...x }); sentSamples.splice(20); const dir = path.join(app.getPath('downloads'), 'GetHelps-debug'); fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(path.join(dir, 'ls-gui-mau.json'), JSON.stringify(sentSamples, null, 1)); } catch {} };
  // Giữ tham chiếu tới WebSocket của trang (cài trước khi trang tạo kết nối, có hiệu lực từ lần tải trang sau) → bước sau gửi thẳng qua kết nối này.
  const WS_HOOK = `(() => { const W = window.WebSocket; if (!W || W.__ga) return;
    const G = function (...a) { const ws = new W(...a); try { (window.__gaWS = window.__gaWS || []).push(ws); if (window.__gaWS.length > 8) window.__gaWS.shift();
        const send = ws.send; ws.send = function (d) {
          // Khung ĐỌC ngầm: không báo "đã xem" lên Meta (gói chỉ có task label 21) — đọc trước tin không được làm khách thấy "Đã xem" khi bạn chưa đọc.
          try { if (window.__gaNoRead) { const u0 = d instanceof ArrayBuffer ? new Uint8Array(d) : ArrayBuffer.isView(d) ? new Uint8Array(d.buffer, d.byteOffset, d.byteLength) : null;
            if (u0 && u0.length < 8000) { const t = new TextDecoder().decode(u0); if (t.indexOf('/ls_req') >= 0 && t.indexOf('label\\\\":\\\\"21\\\\"') >= 0 && !/label\\\\":\\\\"(?!21\\\\")/.test(t)) return; } } } catch (e) {}
          try { if (!ws.__ls) { const u = d instanceof ArrayBuffer ? new Uint8Array(d) : ArrayBuffer.isView(d) ? new Uint8Array(d.buffer, d.byteOffset, d.byteLength) : null;
          if (u && u.length > 12 && String.fromCharCode.apply(null, Array.from(u.subarray(0, 24))).indexOf('/ls_req') >= 0) ws.__ls = true; } } catch (e) {} return send.apply(this, arguments); }; // kết nối Lightspeed = kết nối trang gửi /ls_req
      } catch (e) {} return ws; };
    G.prototype = W.prototype; Object.setPrototypeOf(G, W); G.__ga = true;
    for (const k of ['CONNECTING', 'OPEN', 'CLOSING', 'CLOSED']) try { Object.defineProperty(G, k, { value: W[k] }); } catch (e) {}
    window.WebSocket = G; })();`;
  const lighten = async (wc, pageId, quiet = false) => {
    if (!wc || wc.__gaLight) return; wc.__gaLight = true;
    const got = quiet ? (pid, raw) => { lsIngest(pid, raw); } : lsGot; // khung gửi: chỉ ghi nhận dữ liệu gốc (để xác nhận đã gửi), không báo Hộp thư (khung đọc đã báo)
    const dbg = wc.debugger, pending = new Map();
    dbg.on('message', (_e, method, params) => {
      // Gói tin Business Suite gửi lên Meta (qua WebSocket) trong lúc app gửi tin → ghi mẫu để làm "gửi thẳng" (không bấm nút).
      if (method === 'Network.webSocketFrameSent' && params.response?.opcode === 2) { // học app_id / version_id của Business Suite (đổi theo bản web) để gửi thẳng
        const t = Buffer.from(String(params.response.payloadData || ''), 'base64').toString('utf8');
        if (t.includes('/ls_req')) { const a = t.match(/"app_id":"(\d+)"/), v = t.match(/version_id\\":\\"(\d+)/) || t.match(/\\"version\\":(\d+)/), g = t.match(/sync_group\\\\\\":(\d+)/);
          const c = lsStore(pageId).lsCfg ||= {}; if (a) c.app = a[1]; if (v) c.ver = v[1]; if (g) c.group = g[1]; c.at = Date.now(); c.wc = wc; }
      }
      if (method === 'Network.webSocketFrameSent' && Date.now() < (lsStore(pageId).capture || 0)) {
        const f = params.response || {}, raw = f.opcode === 2 ? Buffer.from(String(f.payloadData || ''), 'base64') : Buffer.from(String(f.payloadData || ''), 'utf8');
        if (raw.length > 40 && raw.includes('/ls_req') && !raw.includes('"type":2')) sentSample(pageId, { at: new Date().toISOString(), opcode: f.opcode, bytes: raw.length, text: raw.toString('utf8').replace(/[\x00-\x08\x0e-\x1f]/g, '·').slice(0, 20000), b64: raw.length < 60000 ? raw.toString('base64') : '' });
      }
      // Ảnh đang tải lên Meta (để chỉ bấm Gửi khi ảnh đã lên xong).
      if (method === 'Network.requestWillBeSent' && /upload|rupload/i.test(params.request?.url || '') && /POST|PUT/i.test(params.request?.method || '')) { const up = lsStore(pageId).uploads ||= new Map(); up.set(params.requestId, Date.now()); }
      else if ((method === 'Network.loadingFinished' || method === 'Network.loadingFailed') && lsStore(pageId).uploads?.delete(params.requestId)) lsStore(pageId).uploadsDone = Date.now();
      if (method === 'Fetch.requestPaused') dbg.sendCommand('Fetch.failRequest', { requestId: params.requestId, errorReason: 'BlockedByClient' }).catch(() => {});
      else if (method === 'Network.webSocketFrameReceived' && (lsStore(pageId).frames = (lsStore(pageId).frames || 0) + 1)) { const f = params.response || {}; const raw = f.opcode === 2 ? Buffer.from(String(f.payloadData || ''), 'base64').toString('utf8') : String(f.payloadData || '');
        const wq = lsStore(pageId).waitReq; if (wq && raw.includes(`"request_id":${wq}`)) { lsStore(pageId).reqAck = Date.now(); sentSample(pageId, { at: new Date().toISOString(), kind: 'tra-loi', bytes: raw.length, text: raw.replace(/[\x00-\x08\x0e-\x1f]/g, '·').slice(0, 20000) }); } if (/ls_resp|upsertMessage|deleteThenInsert|Reaction|ReadReceipt|DeliveryReceipt/.test(raw)) got(pageId, raw); }
      else if (method === 'Network.responseReceived' && (/\/api\/graphql|lightspeed|ls_req/i.test(params.response?.url || '') || (params.type === 'Document' && /\/latest\/inbox/.test(params.response?.url || '')))) pending.set(params.requestId, params.response.url);
      else if (method === 'Network.loadingFinished' && pending.has(params.requestId)) {
        const url = pending.get(params.requestId); pending.delete(params.requestId);
        dbg.sendCommand('Network.getResponseBody', { requestId: params.requestId }).then(b => { const raw = b?.base64Encoded ? Buffer.from(b.body, 'base64').toString('utf8') : String(b?.body || ''); if (/upsertMessage|deleteThenInsert/.test(raw)) { if (/^\s*</.test(raw)) got(pageId, raw); else for (const part of raw.split(/\r?\n(?=\{)/)) got(pageId, part); } }).catch(() => {});
      }
    });
    await dbg.sendCommand('Fetch.enable', { patterns: BLOCK }).catch(() => {});
    await dbg.sendCommand('Network.enable', { maxResourceBufferSize: 4e6, maxTotalBufferSize: 2e7 }).catch(() => {});
    await dbg.sendCommand('Page.enable').catch(() => {});
    await dbg.sendCommand('Page.addScriptToEvaluateOnNewDocument', { source: (quiet ? '' : 'window.__gaNoRead = 1;') + WS_HOOK }).catch(() => {});
  };
  const slot = pageId => {
    pageId = String(pageId);
    let sl = slots.get(pageId);
    if (!sl) {
      const rootFree = ![...slots.values()].some(x => x.win === worker);
      if (!rootFree && makeWorker && slots.size >= 8) { // đóng khung lâu không dùng nhất (không đóng cửa sổ gốc)
        const old = [...slots.entries()].filter(([, x]) => x.win !== worker).sort((a, b) => a[1].used - b[1].used)[0];
        if (old) { slots.delete(old[0]); lsStores.delete(old[0]); domTop.delete(old[0]); try { old[1].win.destroy(); } catch {} } // khung đóng rồi thì dữ liệu gốc không còn cập nhật: đừng dùng nữa
      }
      const shared = !rootFree && !makeWorker ? [...slots.values()].find(x => x.win === worker) : null; // không tạo được khung mới: dùng chung khung gốc
      const win = rootFree || !makeWorker ? worker : makeWorker();
      guard(win.webContents);
      sl = { pageId, win, opened: '', used: Date.now(), queue: shared?.queue || makePrioQueue(), lastPing: 0 };
      if (!shared) sl.win.webContents.on('console-message', (e, level, message) => {
        const msg = typeof e?.message === 'string' ? e.message : String(message || '');
        // Danh sách hội thoại của Page đổi (khách nhắn mới…) → báo Hộp thư đọc lại danh sách ngay.
        if (msg === '__GA_LIST_CHANGED__') {
          if (Date.now() - (sl.lastList || 0) < 2500) return; sl.lastList = Date.now();
          for (const x of slots.values()) if (x.win === sl.win && wcPage(x)) try { listChanged(x.pageId); } catch {}
          return;
        }
        if (msg !== '__GA_THREAD_CHANGED__' || Date.now() - sl.lastPing < 1500) return;
        // Khung gửi dấu hiệu → báo hội thoại đang mở của (các) Page dùng khung này.
        for (const x of slots.values()) if (x.win === sl.win && x.opened) { sl.lastPing = Date.now(); try { threadChanged(x.opened); } catch {} }
      });
      // Trang ngầm sập: dữ liệu gốc đứng yên, lần đọc sau phải tải lại trang.
      if (!shared) sl.win.webContents.on('render-process-gone', () => { for (const x of slots.values()) if (x.win === sl.win) { x.opened = ''; x.gone = true; lsStores.delete(x.pageId); domTop.delete(x.pageId); } });
      slots.set(pageId, sl);
    }
    sl.used = Date.now();
    return sl;
  };
  const wcPage = x => !x.gone && x.win.webContents.getURL().includes(`asset_id=${x.pageId}`);
  // Theo dõi danh sách hội thoại trong khung ẩn: dòng mới / tin mới / đổi thứ tự → báo ngay (chỉ những thay đổi đáng kể: tên, tin cuối, thứ tự).
  const watchList = wc => wc.executeJavaScript(`(() => { try { window.__gaListObs?.disconnect(); } catch {}
    let box = document.querySelector('[data-maiba-contact-id]'); if (!box) return false;
    while (box.parentElement && box !== document.body && !(box.scrollHeight > box.clientHeight + 5 && /auto|scroll/.test(getComputedStyle(box).overflowY))) box = box.parentElement;
    const sig = () => [...document.querySelectorAll('[data-maiba-contact-id]')].slice(0, 8).map(r => r.getAttribute('data-maiba-contact-id') + '|' + (r.innerText || '').replace(/\\s+/g, ' ').slice(0, 160)).join('#');
    let last = sig(), t = 0;
    window.__gaListObs = new MutationObserver(() => { clearTimeout(t); t = setTimeout(() => { const now = sig(); if (now !== last) { last = now; console.log('__GA_LIST_CHANGED__'); } }, 400); });
    window.__gaListObs.observe(box, { childList: true, subtree: true, characterData: true }); return true; })()`).catch(() => false);
  // ── Khung GỬI riêng cho mỗi Page: luôn mở sẵn Hộp thư, không chung hàng đợi với việc đọc nền (danh sách, đọc trước…) → bấm gửi là đi ngay.
  // Bạn mở hội thoại nào trong app thì khung gửi mở sẵn hội thoại đó. Không tạo được khung mới (app cũ) thì dùng khung đọc như trước.
  const sendSlots = new Map(), ONE_FRAME = true;
  const sendSlot = pageId => {
    // Mỗi Page chỉ 1 khung ngầm: gửi tin dùng luôn khung đọc của Page đó (bấm vào hội thoại rồi gửi). Không mở khung gửi riêng.
    pageId = String(pageId); if (ONE_FRAME || !makeWorker) return slot(pageId);
    let ss = sendSlots.get(pageId);
    if (!ss) {
      if (sendSlots.size >= 8) { const old = [...sendSlots.entries()].sort((a, b) => a[1].used - b[1].used)[0]; sendSlots.delete(old[0]); try { old[1].win.destroy(); } catch {} }
      const win = makeWorker(); guard(win.webContents);
      ss = { pageId, win, opened: '', used: Date.now(), queue: makePrioQueue(), send: true };
      sendSlots.set(pageId, ss);
    }
    ss.used = Date.now();
    return ss;
  };
  // Khung gửi chỉ mở khi cần (bạn mở khách của Page đó / gửi ảnh) và tự đóng sau 5 phút không dùng → bình thường chỉ ~1 khung gửi chạy.
  // Tin chữ vẫn gửi thẳng qua kết nối của khung đọc nên không cần khung gửi.
  const SEND_IDLE = 5 * 60e3;
  setInterval(() => { for (const [id, ss] of sendSlots) if (Date.now() - ss.used > SEND_IDLE && !ss.queue.runningSince && !ss.queue.waiting?.()) { sendSlots.delete(id); try { ss.win.destroy(); } catch {} } }, 60e3);
  const sendQueue = (pageId, fn, prio = 1, what = 'gửi') => { const ss = sendSlot(pageId); return ss.queue(async () => { ss.used = Date.now(); await ss.win.ready; await lighten(ss.win.webContents, ss.pageId, !!ss.send); return fn(ss); }, prio, what); };
  // Mở sẵn: tải Hộp thư của Page vào khung gửi (lúc app đọc danh sách), mở sẵn hội thoại bạn đang xem.
  const warmSend = pageId => { if (!makeWorker || !/^\d+$/.test(String(pageId))) return; const ss = sendSlot(pageId); if (ss.warmed) return; ss.warmed = true;
    sendQueue(pageId, async s => { const wc = s.win.webContents; if (!wc.getURL().includes(`asset_id=${pageId}`)) await wc.loadURL(`https://business.facebook.com/latest/inbox/messenger?asset_id=${pageId}&mailbox_id=${pageId}`).catch(() => {}); }, 0).catch(() => {}); };
  const preOpenSend = (pageId, uid) => { if (!makeWorker || !threadArgs({ pageId, uid })) return; const ss = sendSlot(pageId); if (ss.opened === `${pageId}:${uid}` || ss.queue.waiting()) return;
    sendQueue(pageId, s => openThreadHidden(String(pageId), String(uid), s, { bg: true }), 0).catch(() => {}); };
  const queue = (pageId, fn, prio = 0, what = 'đọc') => { const sl = slot(pageId); return sl.queue(async () => { await sl.win.ready; await lighten(sl.win.webContents, sl.pageId); return fn(); }, prio, what); };

  // Danh sách hội thoại Business Suite: mỗi dòng có data-maiba-contact-id (UID Facebook thật của khách), tên và ảnh.
  // Đọc cả danh sách của một Page một lần (lưu 10 phút), rồi so tên với khách trong app.
  const domTop = new Map(); // pageId -> uid các khách đầu danh sách lần đọc màn hình gần nhất
  const pageRows = new Map(); // pageId -> { at, rows: Map(nameKey -> [{uid,name,pic}]) }
  const key = s => String(s || '').normalize('NFC').replace(/\s+/g, ' ').trim().toLowerCase();
  const loadRows = async (pageId, wantName) => {
    const cached = pageRows.get(pageId);
    if (cached && Date.now() - cached.at < 10 * 60e3 && (!wantName || cached.rows.has(key(wantName)) || cached.full)) return cached;
    const sl = slot(pageId), wc = sl.win.webContents;
    if (!cached || !wc.getURL().includes(`asset_id=${pageId}`)) {
      sl.opened = '';
      await wc.loadURL(`https://business.facebook.com/latest/inbox/messenger?asset_id=${pageId}&mailbox_id=${pageId}`).catch(() => {});
      await sleep(2500);
    }
    const entry = { at: Date.now(), rows: new Map(), full: false };
    for (let i = 0; i < 12; i++) {
      if (isLogin(wc.getURL())) return { error: 'login' };
      const r = await wc.executeJavaScript(`(${readRows})(${JSON.stringify(i > 2)})`).catch(() => ({ rows: [] }));
      for (const row of r.rows) {
        const list = entry.rows.get(key(row.name)) || [];
        if (!list.some(x => x.uid === row.uid)) list.push(row);
        entry.rows.set(key(row.name), list);
      }
      if (wantName && entry.rows.has(key(wantName))) break;
      if (r.end) { entry.full = true; break; }
      await sleep(1200 + Math.random() * 800);
    }
    pageRows.set(pageId, entry);
    return entry;
  };
  const lookupProfile = ({ pageId, psid, name }) => queue(pageId, async () => {
    if (!/^\d+$/.test(String(pageId)) || !/^\d+$/.test(String(psid))) return { error: 'Thiếu Page hoặc khách.' };
    const entry = await loadRows(String(pageId), name);
    if (entry.error) return entry;
    const found = entry.rows.get(key(name)) || [];
    if (found.length !== 1) return { error: found.length ? 'trùng tên' : 'not-found' }; // trùng tên thì không đoán
    const { uid, pic } = found[0];
    return { pic, uid, profileUrl: `https://www.facebook.com/profile.php?id=${uid}` };
  });

  // Hộp thư dự phòng khi Graph API lỗi: đọc danh sách hội thoại mới nhất của Page trong khung ẩn.
  // Danh sách từ dữ liệu gốc (giờ chính xác tới mili giây, có cả khách chưa hiện trên màn hình) nếu đã có đủ; không thì đọc màn hình.
  const lsList = (pageId, max) => {
    const st = lsStores.get(String(pageId)); if (!st || st.threads.size < 3) return null;
    // Chỉ tin dữ liệu gốc khi nó có đủ các khách đầu danh sách trên màn hình (lần đọc gần nhất); thiếu → đọc màn hình.
    const top = domTop.get(String(pageId));
    if (top?.length ? top.some(uid => !st.threads.has(uid) || !st.threads.get(uid).at) : !st.seeded) return null;
    const names = pageRows.get(String(pageId))?.rows, nameOf = uid => { for (const [, l] of names || []) for (const r of l) if (r.uid === uid) return r.name; return ''; };
    const rows = [...st.threads.values()].filter(t => t.at && t.folder !== 'spam').sort((a, b) => b.at - a.at).slice(0, max).map(t => {
      const c = st.contacts.get(t.uid), name = c?.name || nameOf(t.uid);
      return { uid: t.uid, name: name || '', snippet: t.snippet, time: '', at: t.at, readAt: t.read || 0, unread: (t.read || 0) < t.at - 1000 && !/^Bạn:/.test(t.snippet) ? Math.max(1, lsStreak(st, t.uid)) : 0, pic: c?.pic || t.pic };
    });
    // Thiếu tên vài khách (dữ liệu liên hệ chưa về): vẫn dùng nếu đa số có tên; khách thiếu tên tạm ghi "Khách Messenger".
    if (rows.filter(r => r.name).length < Math.ceil(rows.length * 0.7)) return null;
    for (const r of rows) if (!r.name) r.name = 'Khách Messenger';
    return rows;
  };
  const listThreads = ({ pageId, max = 15, full = false }) => !/^\d+$/.test(String(pageId)) ? Promise.resolve({ error: 'Thiếu Page.' })
    : (!full && lsList(pageId, Math.min(Math.max(Number(max) || 15, 5), 80))) ? Promise.resolve({ rows: lsList(pageId, Math.min(Math.max(Number(max) || 15, 5), 80)), source: 'ls' })
    : queue(pageId, async () => {
    const sl = slot(pageId), wc = sl.win.webContents;
    // Đang ở hộp thư của đúng Page (vd vừa mở hội thoại): đọc danh sách tại chỗ, không tải lại trang → hội thoại đang theo dõi vẫn giữ.
    const here = wcPage(sl) && await wc.executeJavaScript(`!!document.querySelector('[data-maiba-contact-id]')`).catch(() => false);
    if (!here) { sl.opened = ''; sl.gone = false; await wc.loadURL(`https://business.facebook.com/latest/inbox/messenger?asset_id=${pageId}&mailbox_id=${pageId}`).catch(() => {}); }
    else { // lần đọc trước đã cuộn danh sách xuống: cuộn về đầu để lấy hội thoại mới nhất
      await wc.executeJavaScript(`(() => { let box = document.querySelector('[data-maiba-contact-id]');
        while (box && !(box.scrollHeight > box.clientHeight + 5 && /auto|scroll/.test(getComputedStyle(box).overflowY))) box = box.parentElement;
        if (box) box.scrollTop = 0; })()`).catch(() => {});
      await sleep(1200);
    }
    const seen = new Map(), started = Date.now();
    // Đã đọc đủ danh sách gần đây: lần làm mới chỉ đọc phần đầu (hội thoại mới luôn nổi lên trên), không cuộn → 1–2 giây thay vì 10 giây.
    const quick = !full && here && sl.listedAt && Date.now() - sl.listedAt < 10 * 60e3;
    max = Math.min(Math.max(Number(max) || 15, 5), 80);
    // Business Suite trong khung ẩn có khi tải 15–20 giây: còn vòng xoay (progressbar / aria-busy) và chưa có dòng nào thì chờ tiếp, tối đa 30 giây.
    // Chờ tới khi danh sách có dòng đầu tiên (tối đa 60 giây: nhiều Page tải cùng lúc thì mỗi trang chậm hơn), không chỉ lúc còn vòng xoay.
    const hasRows = () => wc.executeJavaScript(`!!document.querySelector('[data-maiba-contact-id]')`).catch(() => false);
    while (Date.now() - started < 60000 && !await hasRows()) { await sleep(700); if (isLogin(wc.getURL())) return { error: 'login' }; if (sl.queue.urgent() && Date.now() - started > 3000) return { error: 'Đang mở hội thoại bạn chọn, đọc danh sách sau.', busy: true }; }
    if (!await hasRows()) { const dir = await dumpPage(wc, 'khong-co-danh-sach'); return { error: `Business Suite chưa hiện danh sách hội thoại sau 60 giây (${wc.getURL().slice(0, 80)})${dir ? ' · đã lưu ảnh chụp vào ' + dir : ''}` }; }
    for (let i = 0, got = 0; i < (quick ? 1 : 12); i++) {
      await sleep(i ? 700 : quick ? 300 : 1500);
      if (i && sl.queue.urgent()) break; // bạn vừa bấm mở hội thoại: nhường khung ngay
      if (isLogin(wc.getURL())) return { error: 'login' };
      const part = await wc.executeJavaScript(`(${readThreads})(${JSON.stringify(seen.size > 0)})`).catch(() => []);
      for (const r of part) if (!seen.has(r.uid)) seen.set(r.uid, r);
      if (seen.size >= max || (seen.size && seen.size === got && i > 4)) break; // đủ, hoặc cuộn hết
      got = seen.size;
    }
    // Cuộn danh sách về đầu: hội thoại mới nhất luôn có sẵn để bấm mở ngay (danh sách chỉ vẽ phần đang thấy).
    await wc.executeJavaScript(`(() => { let box = document.querySelector('[data-maiba-contact-id]');
      while (box && !(box.scrollHeight > box.clientHeight + 5 && /auto|scroll/.test(getComputedStyle(box).overflowY))) box = box.parentElement;
      if (box) box.scrollTop = 0; })()`).catch(() => {});
    if (!quick && seen.size) sl.listedAt = Date.now();
    await watchList(wc);
    const rows = [...seen.values()].slice(0, max);
    // Nhiều dòng không đọc được giờ: lưu mẫu chữ của các dòng đó để chỉnh cách đọc (Downloads/GetHelps-debug).
    // Mẫu cấu trúc danh sách (loại dòng, thứ tự) để đối chiếu với Business Suite khi thiếu hội thoại.
    try {
      const dir = path.join(app.getPath('downloads'), 'GetHelps-debug'); fs.mkdirSync(dir, { recursive: true });
      const shape = await wc.executeJavaScript(`[...document.querySelectorAll('[data-maiba-contact-id]')].slice(0, 30).map(el => ({ type: el.getAttribute('data-maiba-contact-type'),
        uid: (el.getAttribute('data-maiba-contact-id') || '').slice(-4), name: ((el.querySelector('[data-surface$="lib:thread_title"]') || el).innerText || '').split('\\n')[0].slice(0, 3) + '…',
        top: Math.round(el.getBoundingClientRect().top) }))`).catch(e => 'lỗi ' + e.message);
      fs.writeFileSync(path.join(dir, `danh-sach-${pageId}.json`), JSON.stringify({ at: new Date().toISOString(), url: wc.getURL(), read: rows.map(r => r.name.slice(0, 3) + '… ' + r.time), shape }, null, 1));
    } catch {}
    const noTime = rows.filter(r => !r.time);
    if (noTime.length > rows.length / 3) try {
      const dir = path.join(app.getPath('downloads'), 'GetHelps-debug'); fs.mkdirSync(dir, { recursive: true });
      fs.writeFileSync(path.join(dir, `gio-danh-sach-${pageId}.json`), JSON.stringify(noTime.slice(0, 15).map(r => ({ name: r.name.slice(0, 2) + '…', raw: r.raw })), null, 1));
    } catch {}
    for (const r of rows) delete r.raw;
    // Dùng luôn cho tra avatar (cùng Page, khỏi tải lại).
    const entry = { at: Date.now(), rows: new Map(), full: false };
    for (const r of rows) entry.rows.set(key(r.name), [...(entry.rows.get(key(r.name)) || []), r]);
    if (rows.length) { pageRows.set(String(pageId), entry); domTop.set(String(pageId), rows.slice(0, 8).map(r => r.uid)); }
    return { rows };
  });

  // Mở hội thoại của khách (UID) trong khung ẩn: tải hộp thư của Page rồi bấm vào dòng của khách.
  const mouse = async (wc, spec) => {
    const r = await wc.executeJavaScript(`(${findTarget})(${JSON.stringify(spec)})`).catch(() => null); if (!r) return false;
    for (const type of ['mouseMoved', 'mousePressed', 'mouseReleased']) await wc.debugger.sendCommand('Input.dispatchMouseEvent', { type, x: r.x, y: r.y, button: 'left', clickCount: 1 });
    return true;
  };
  // bg = đọc nền (đọc trước): bạn bấm mở khách khác thì dừng ngay; không bao giờ tải lại cả trang (tải lại chiếm khung 15–35 giây).
  // reading = bạn đang chờ xem: được tải lại trang, nhưng bạn bấm sang khách khác thì nhường ngay. Gửi tin thì không bao giờ nhường.
  const openThreadHidden = async (pageId, uid, sl = slot(pageId), { bg = false, reading = false } = {}) => {
    const wc = sl.win.webContents, id = `${pageId}:${uid}`, yieldNow = () => (bg || reading) && sl.queue.urgent() && sl.want !== uid;
    if (sl.opened === id && wcPage(sl)) return true;
    // Khung chi tiết đã đúng khách này (data-surface "<uid>:<tên>") và có tin → xong.
    const ready = async () => !!(await wc.executeJavaScript(`(() => { const col = document.querySelector('[data-surface$="lib:inbox:detail_column"]');
      // Thẻ "<uid>:<tên>" có thể nằm ở cột thông tin khách (ngoài detail_column) → tìm trên toàn trang; cột tin phải có tin.
      // Hoặc địa chỉ trang đã chọn đúng khách (selected_item_id=<uid>) và cột tin đã có tin.
      return !!(col && (document.querySelector('[data-surface^="${uid}:"], [data-surface*="/${uid}:"]') || /[?&]selected_item_id=${uid}(&|$)/.test(location.search)) && col.querySelector('[data-message-id]')); })()`).catch(() => false));
    const done = async () => { sl.opened = id; await watchThread(wc); await watchList(wc); return true; };
    const scrollTo = async () => { for (let i = 0; i < 20; i++) {
      if (await mouse(wc, { selector: `[data-maiba-contact-id="${uid}"]` })) return true;
      if (yieldNow() || !await wc.executeJavaScript(`(() => { let box = document.querySelector('[data-maiba-contact-id]');
        while (box && !(box.scrollHeight > box.clientHeight + 5 && /auto|scroll/.test(getComputedStyle(box).overflowY))) box = box.parentElement;
        if (!box) return false; const old = box.scrollTop; box.scrollTop += Math.max(200, box.clientHeight * 0.8); return box.scrollTop !== old; })()`).catch(() => false)) return false;
      await sleep(500); } return false; };
    // Nhanh: đang ở hộp thư của đúng Page → bấm thẳng vào dòng của khách (cuộn danh sách về đầu nếu cần), không tải lại trang (tiết kiệm 10–30 giây).
    if (wcPage(sl)) {
      // Trang còn đang tải danh sách: chờ tiếp (tối đa 25 giây), đừng tải lại từ đầu.
      const hasRows = () => wc.executeJavaScript(`!!document.querySelector('[data-maiba-contact-id]')`).catch(() => false);
      for (const t = Date.now(); !await hasRows() && Date.now() - t < 25e3;) { if (isLogin(wc.getURL())) return 'login'; if (yieldNow()) return false; await sleep(500); }
      for (let i = 0; i < 2; i++) {
        if (await mouse(wc, { selector: `[data-maiba-contact-id="${uid}"]` })) {
          for (let k = 0; k < 20; k++) { await sleep(300); if (await ready()) return done(); if (yieldNow()) return false; }
          // Không nhận ra dấu hiệu nhưng trang đã chọn đúng khách và có tin → dùng luôn, không tải lại cả trang (tiết kiệm 15–25 giây).
          if (wc.getURL().includes(`selected_item_id=${uid}`) && (await wc.executeJavaScript(`(${readMessages})(false)`).catch(() => null))?.messages?.length) return done();
          break;
        }
        await wc.executeJavaScript(`(() => { let box = document.querySelector('[data-maiba-contact-id]');
          while (box && !(box.scrollHeight > box.clientHeight + 5 && /auto|scroll/.test(getComputedStyle(box).overflowY))) box = box.parentElement;
          if (box) box.scrollTop = 0; })()`).catch(() => {});
        await sleep(800);
        if (yieldNow()) return false;
      }
      // Khách nằm sâu trong danh sách (chỉ vẽ phần đang thấy): cuộn xuống tìm trước khi phải tải lại trang.
      if (!bg && await scrollTo()) for (let k = 0; k < 20; k++) { await sleep(300); if (await ready()) return done(); if (yieldNow()) return false; }
    }
    if (bg) return false; // đọc nền: không tải lại trang, để lần bạn mở khách đó mới tải
    if (yieldNow()) return false;
    sl.opened = ''; sl.gone = false;
    await wc.loadURL(`https://business.facebook.com/latest/inbox/messenger?asset_id=${pageId}&mailbox_id=${pageId}`).catch(() => {});
    for (let i = 0; i < 70; i++) { // Business Suite ẩn có khi tải chậm: chờ tối đa ~35 giây cho dòng của khách hiện ra
      await sleep(500);
      if (isLogin(wc.getURL())) return 'login';
      if (yieldNow()) return false;
      if (await mouse(wc, { selector: `[data-maiba-contact-id="${uid}"]` })) break;
      if (i % 10 === 9 && await scrollTo()) break;
      if (i === 69) return false;
    }
    for (let i = 0; i < 30; i++) {
      await sleep(400); if (yieldNow()) return false;
      if (await ready()) return done();
    }
    // Không nhận ra được khách trong khung chi tiết (Meta đổi giao diện): vẫn nhận nếu đã có tin.
    const r = await wc.executeJavaScript(`(${readMessages})(false)`).catch(() => null);
    if (r?.messages?.length) { sl.opened = id; await watchThread(wc); await watchList(wc); return true; }
    return false;
  };
  // Đưa ảnh vào khung trả lời của Business Suite, thử lần lượt 3 cách (giao diện Meta hay đổi):
  //  1) ô chọn file có sẵn trong trang; 2) bấm nút đính kèm ảnh và bắt hộp chọn file; 3) dán ảnh từ clipboard vào ô nhập.
  // Tìm ô soạn tin trên toàn trang (Business Suite 11/2026: ô trả lời nằm NGOÀI khung detail_column, có thể là textarea).
  // Đánh dấu ô nhập [data-ga-editor] và vùng soạn quanh nó [data-ga-composer] để các bước sau dùng selector cố định.
  function markComposer() {
    document.querySelectorAll('[data-ga-editor],[data-ga-composer]').forEach(e => { e.removeAttribute('data-ga-editor'); e.removeAttribute('data-ga-composer'); });
    const vis = el => { const r = el.getBoundingClientRect(); return r.width > 40 && r.height > 8 && getComputedStyle(el).visibility !== 'hidden' && getComputedStyle(el).display !== 'none'; };
    const W = innerWidth;
    const cands = [...document.querySelectorAll('[contenteditable="true"], textarea, [role="textbox"]')].filter(vis)
      .filter(el => el.getBoundingClientRect().left > W * 0.25 && !el.closest('[role="search"]') && !/tìm|search/i.test(el.getAttribute('aria-label') || el.getAttribute('placeholder') || ''));
    if (!cands.length) return null;
    const ed = cands.sort((a, b) => b.getBoundingClientRect().bottom - a.getBoundingClientRect().bottom)[0];
    ed.setAttribute('data-ga-editor', '1');
    let box = ed; while (box.parentElement && box.parentElement !== document.body && box.parentElement.getBoundingClientRect().height < 400) box = box.parentElement;
    box.setAttribute('data-ga-composer', '1');
    return { tag: ed.tagName.toLowerCase(), label: ed.getAttribute('aria-label') || ed.getAttribute('placeholder') || '', files: box.querySelectorAll('input[type="file"]').length,
      buttons: [...box.querySelectorAll('[role="button"],button,[aria-label]')].map(b => b.getAttribute('aria-label') || '').filter(Boolean).slice(0, 15) };
  }
  const findComposer = async (wc, wait = 10000) => {
    // Khung ẩn bị coi là "không hiện" → Meta có thể chưa vẽ ô trả lời. Giả như đang hiện và có focus.
    const dbg = wc.debugger;
    await dbg.sendCommand('Emulation.setFocusEmulationEnabled', { enabled: true }).catch(() => {});
    await dbg.sendCommand('Page.setWebLifecycleState', { state: 'active' }).catch(() => {});
    const end = Date.now() + wait; let r = null, tookOver = false;
    do {
      r = await wc.executeJavaScript(`(${markComposer})()`).catch(() => null); if (r) return r;
      // Meta Business AI đang trả lời hội thoại này → ô trả lời bị ẩn, chỉ có nút "Bạn hãy tự phản hồi". Bấm để giành lại quyền trả lời.
      if (!tookOver && await mouse(wc, { text: /^(bạn hãy )?tự phản hồi$|^reply yourself$|^take over$|^tự trả lời$/i.source })) { tookOver = true; await sleep(1500); continue; }
      await sleep(700);
    } while (Date.now() < end);
    return null;
  };
  // Không có ô trả lời: thường do Meta khoá hội thoại (khách nhắn lần cuối quá 7 ngày, bị chặn…). Đọc dòng thông báo của Meta để báo đúng lý do.
  const whyNoComposer = wc => wc.executeJavaScript(`(() => { const re = /không thể (trả lời|nhắn|gửi)|can.?t (reply|message|send)|unable to (reply|message)|7 ngày|24 giờ|7 days|24 hours|đã chặn|blocked|không còn khả dụng|unavailable/i;
    const hits = [...document.querySelectorAll('div,span')].filter(el => !el.childElementCount && re.test(el.innerText || '') && el.getBoundingClientRect().width > 0 && el.getBoundingClientRect().left > innerWidth * 0.25);
    return hits.map(el => el.innerText.trim()).filter((t, i, a) => t.length < 300 && a.indexOf(t) === i).slice(0, 2).join(' / '); })()`).catch(() => '');
  // Ghi ảnh chụp + cấu trúc trang của khung ẩn ra Downloads/GetHelps-debug để tìm ô trả lời khi Meta đổi giao diện.
  const dumpPage = async (wc, tag) => {
    try {
      const dir = path.join(app.getPath('downloads'), 'GetHelps-debug'); fs.mkdirSync(dir, { recursive: true });
      const base = path.join(dir, `${tag}-${new Date().toISOString().replace(/[:.]/g, '-')}`);
      const img = await wc.capturePage().catch(() => null); if (img) fs.writeFileSync(base + '.png', img.toPNG());
      const info = await wc.executeJavaScript(`(() => {
        const vis = el => { const r = el.getBoundingClientRect(); return [Math.round(r.left), Math.round(r.top), Math.round(r.width), Math.round(r.height)]; };
        const edit = [...document.querySelectorAll('[contenteditable], textarea, input, [role="textbox"]')].map(el => ({ tag: el.tagName, ce: el.getAttribute('contenteditable'), role: el.getAttribute('role'), type: el.type, label: el.getAttribute('aria-label') || el.getAttribute('placeholder') || '', box: vis(el) }));
        const btns = [...document.querySelectorAll('[aria-label]')].filter(el => el.getBoundingClientRect().left > innerWidth * 0.25).map(el => el.getAttribute('aria-label') + ' @' + vis(el).join(',')).slice(0, 120);
        const frames = [...document.querySelectorAll('iframe')].map(f => f.src.slice(0, 120));
        const surfaces = [...new Set([...document.querySelectorAll('[data-surface]')].map(e => e.getAttribute('data-surface').split(':').slice(-2).join(':')))].slice(0, 80);
        const shadows = [...document.querySelectorAll('*')].filter(e => e.shadowRoot).length;
        return JSON.stringify({ url: location.href, size: [innerWidth, innerHeight], visibility: document.visibilityState, focus: document.hasFocus(), edit, btns, frames, surfaces, shadows,
          bottomText: [...document.querySelectorAll('div,span')].filter(e => !e.childElementCount && e.getBoundingClientRect().top > innerHeight * 0.6 && e.getBoundingClientRect().left > innerWidth * 0.25).map(e => e.innerText.trim()).filter(Boolean).slice(0, 60) }, null, 1); })()`).catch(e => 'lỗi: ' + e.message);
      fs.writeFileSync(base + '.json', String(info));
      return dir;
    } catch { return ''; }
  };
  const describe = c => c ? `ô nhập: ${c.tag}${c.label ? ' "' + c.label + '"' : ''} · ô file: ${c.files} · nút: ${c.buttons.join(' | ') || '—'}` : 'không thấy ô nhập';
  // Đưa ảnh vào khung trả lời, thử lần lượt: ô file → giả dán → giả kéo-thả → nút đính kèm → dán clipboard thật. Ảnh hiện trong vùng soạn mới tính là xong.
  const attachImage = async (wc, image) => {
    const dbg = wc.debugger, tried = [];
    const fileInput = async () => (await dbg.sendCommand('Runtime.evaluate', { expression: `(() => { const box = document.querySelector('[data-ga-composer]');
      const all = [...(box ? box.querySelectorAll('input[type="file"]') : []), ...document.querySelectorAll('input[type="file"]')];
      return all.find(i => /image|\\*/.test(i.accept || '*')) || null; })()` }).catch(() => null))?.result?.objectId || '';
    // Ảnh xem trước của tệp đính kèm là blob:/data: (ảnh trong tin cũ là https fbcdn) → đếm trên toàn trang, cộng nút gỡ tệp đính kèm.
    const pics = () => wc.executeJavaScript(`(() => [...document.querySelectorAll('img, video, source')].filter(e => /^(blob|data):/.test(e.currentSrc || e.src || '')).length
      + [...document.querySelectorAll('[style*="background-image"]')].filter(e => /url\\(["']?(blob|data):/.test(e.style.backgroundImage)).length
      + document.querySelectorAll('[data-surface*="attachment-preview-button-close"], [aria-label*="Gỡ tệp" i], [aria-label*="Xóa tệp" i], [aria-label*="Xoá tệp" i], [aria-label*="Remove attachment" i]').length)()`).catch(() => 0);
    const comp = await findComposer(wc);
    attachImage.last = { tried, comp };
    if (!comp) { const why = await whyNoComposer(wc), dir = await dumpPage(wc, 'khong-o-nhap'); tried.push(why ? 'Meta báo: ' + why : 'trang không có ô trả lời'); if (dir) tried.push('đã lưu ảnh chụp vào ' + dir); attachImage.locked = true; return false; }
    attachImage.locked = false;
    const before = await pics();
    // Dấu hiệu đã nhận ảnh: có ảnh xem trước (blob/data) HOẶC vùng soạn tin đổi hẳn (Business Suite chèn khung đính kèm), kiểm tra mỗi 150ms.
    const compSize = () => wc.executeJavaScript(`(() => { const b = document.querySelector('[data-ga-composer]'); return b ? b.getElementsByTagName('*').length : 0; })()`).catch(() => 0);
    const size0 = await compSize();
    const waitPreview = async (ms = 4000) => { const end = Date.now() + ms; while (Date.now() < end) { await sleep(150); if (await pics() > before || await compSize() > size0 + 3) { await sleep(250); return true; } } return false; };
    const m = String(image).match(/^data:(image\/(\w+));base64,(.+)$/);
    // Các cách đưa ảnh vào ô nhập. Cách nào thành công thì nhớ lại (attach-method.txt) và lần sau thử cách đó trước → không mất thời gian cho cách hỏng.
    const ways = {
      file: async () => { const id = await fileInput(); tried.push(id ? 'ô file: có' : 'ô file: không'); return !!id && await putImage(dbg, id, image, 'anh') && await waitPreview(); },
      paste: () => synth('paste'), drop: () => synth('drop'),
      button: async () => {
        try {
          await dbg.sendCommand('Page.enable');
          await dbg.sendCommand('Page.setInterceptFileChooserDialog', { enabled: true });
          const chooser = new Promise(resolve => { const on = (_e, method, params) => { if (method === 'Page.fileChooserOpened') { dbg.removeListener('message', on); resolve(params); } };
            dbg.on('message', on); setTimeout(() => { dbg.removeListener('message', on); resolve(null); }, 5000); });
          const clicked = await mouse(wc, { selector: '[data-ga-composer] [role="button"], [data-ga-composer] button, [data-ga-composer] [aria-label]', text: /đính kèm|ảnh|photo|image|attach|tệp|file/i.source });
          const params = clicked ? await chooser : null;
          let id = params?.backendNodeId ? (await dbg.sendCommand('DOM.resolveNode', { backendNodeId: params.backendNodeId }).catch(() => null))?.object?.objectId : '';
          if (!id && clicked) id = await fileInput();
          tried.push(clicked ? (params ? 'nút đính kèm: mở hộp chọn' : 'nút đính kèm: không mở hộp chọn') : 'nút đính kèm: không thấy');
          return !!id && await putImage(dbg, id, image, 'anh') && await waitPreview();
        } catch (e) { tried.push('nút đính kèm lỗi: ' + e.message); return false; } finally { await dbg.sendCommand('Page.setInterceptFileChooserDialog', { enabled: false }).catch(() => {}); }
      },
      clip: async () => { // dán ảnh thật từ clipboard (trả lại chữ cũ trong clipboard sau đó)
        let oldText = '', oldImg = null; try { oldText = String(clipboard.readText() || ''); const im = clipboard.readImage(); if (!im.isEmpty()) oldImg = im; } catch {}
        try {
          const img = nativeImage.createFromDataURL(image); if (img.isEmpty()) { tried.push('ảnh hỏng'); return false; }
          if (!await mouse(wc, { selector: '[data-ga-editor]' })) { tried.push('dán: không bấm được ô nhập'); return false; }
          if (typeof clipboard.writeImage !== 'function') { tried.push('dán: không dùng được clipboard'); return false; }
          await sleep(200); clipboard.writeImage(img); wc.paste();
          if (await waitPreview()) return true;
          tried.push('dán: không thấy ảnh'); return false;
        } catch (e) { tried.push('dán lỗi: ' + e.message); return false; }
        finally { setTimeout(() => { try { if (oldImg) clipboard.writeImage(oldImg); else if (oldText) clipboard.writeText(oldText); } catch {} }, 1500); } // trả lại bộ nhớ tạm như cũ
      }
    };
    // Giả dán / kéo-thả ngay trên ô nhập.
    async function synth(kind) {
      const edId = (await dbg.sendCommand('Runtime.evaluate', { expression: `document.querySelector('[data-ga-editor]')` }).catch(() => null))?.result?.objectId || '';
      if (!edId || !m) { tried.push(kind + ': bỏ qua'); return false; }
      const r = await dbg.sendCommand('Runtime.callFunctionOn', { objectId: edId, returnByValue: true, arguments: [{ value: m[3] }, { value: m[1] }, { value: 'anh.' + (m[2] === 'jpeg' ? 'jpg' : m[2]) }, { value: kind }],
        functionDeclaration: `function (b64, type, name, kind) {
          const bin = atob(b64), bytes = new Uint8Array(bin.length); for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
          const dt = new DataTransfer(); dt.items.add(new File([bytes], name, { type })); this.focus();
          if (kind === 'paste') { const ev = new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }); this.dispatchEvent(ev); return ev.defaultPrevented; }
          let ok = false; for (const t of ['dragenter', 'dragover', 'drop']) { const ev = new DragEvent(t, { dataTransfer: dt, bubbles: true, cancelable: true }); this.dispatchEvent(ev); ok = ok || ev.defaultPrevented; }
          return ok; }` }).catch(e => ({ error: e.message }));
      // Trang đã nhận (chặn xử lý mặc định) = Messenger đã lấy ảnh → chỉ chờ ngắn cho khung đính kèm hiện (không chờ đủ 4 giây).
      if (await waitPreview(r?.result?.value ? 1500 : 4000)) return true;
      if (r?.result?.value) return true;
      tried.push(`${kind}: ${r?.error ? 'lỗi ' + r.error : 'không nhận'}`);
      return false;
    }
    // Dán ảnh thật (clip) trước: Messenger nhận là ẢNH (tự nén trước khi tải lên, có ảnh xem trước) thay vì tệp "anh.jpg" → tải lên nhanh hơn.
    const order = ['clip', 'paste', 'file', 'drop', 'button'], best = attachBest();
    for (const k of best ? [best, ...order.filter(x => x !== best)] : order) {
      if (await ways[k]()) { if (k !== best) attachBest(k); tried.push('ok: ' + k); return true; }
    }
    return false;
  };
  // Cách đính ảnh thành công gần nhất (nhớ qua các lần mở app).
  const attachFile = () => path.join(app.getPath('userData'), 'attach-method-v2.txt'); // v2: học lại với thứ tự mới (dán thật trước)
  let attachMem = null;
  function attachBest(set) {
    if (set) { attachMem = set; try { fs.writeFileSync(attachFile(), set); } catch {} return set; }
    if (attachMem == null) { try { attachMem = fs.readFileSync(attachFile(), 'utf8').trim(); } catch { attachMem = ''; } }
    return attachMem;
  }
  // Dọn ô nhập ngay tại chỗ (chữ + ảnh đính kèm còn sót từ lần trước) thay vì tải lại cả trang Business Suite (tiết kiệm 5–10 giây).
  // Trả về false nếu vẫn còn ảnh sót (khi đó mới tải lại trang).
  // Nút "×" gỡ ảnh đính kèm của ô soạn tin (cột tin nhắn). Cột thông tin khách bên phải cũng có nút cùng tên → phải lọc đúng vùng.
  const ATT_CLOSE = '[data-surface*="messenger_detail_view/lib:message-thread-attachment-preview-button-close"]';
  async function clearComposer(wc) {
    for (let i = 0; i < 6; i++) { if (!await mouse(wc, { selector: ATT_CLOSE })) break; await sleep(300); }
    const hasText = await wc.executeJavaScript(`!!(document.querySelector('[data-ga-editor]')?.innerText || '').trim()`).catch(() => false);
    if (hasText && await mouse(wc, { selector: '[data-ga-editor]' })) {
      const dbg = wc.debugger, mod = process.platform === 'darwin' ? 4 : 2;
      await dbg.sendCommand('Input.dispatchKeyEvent', { type: 'rawKeyDown', key: 'a', code: 'KeyA', windowsVirtualKeyCode: 65, modifiers: mod }).catch(() => {});
      await dbg.sendCommand('Input.dispatchKeyEvent', { type: 'keyUp', key: 'a', code: 'KeyA', windowsVirtualKeyCode: 65, modifiers: mod }).catch(() => {});
      await dbg.sendCommand('Input.dispatchKeyEvent', { type: 'rawKeyDown', key: 'Backspace', code: 'Backspace', windowsVirtualKeyCode: 8 }).catch(() => {});
      await dbg.sendCommand('Input.dispatchKeyEvent', { type: 'keyUp', key: 'Backspace', code: 'Backspace', windowsVirtualKeyCode: 8 }).catch(() => {});
      await sleep(100);
    }
    return !(await wc.executeJavaScript(`document.querySelectorAll('${ATT_CLOSE}').length`).catch(() => 0));
  }
  const threadArgs = ({ pageId, uid }) => /^\d+$/.test(String(pageId)) && /^\d+$/.test(String(uid));
  // Hội thoại đã có dữ liệu gốc (đã tải một đoạn tin, tin mới tự đổ về): trả ngay, không phải mở trong khung ẩn.
  const lsReady = args => !args.older && lsStores.get(String(args.pageId))?.loaded.has(String(args.uid)) && lsMessages(args.pageId, args.uid).some(m => !m.sep);
  // Đọc cùng một hội thoại nhiều lần liền nhau (tin mới tới dồn dập, đọc định kỳ 20 giây) → dùng chung một lượt đọc đang chờ, không xếp hàng chồng lên làm tắc việc gửi tin.
  const reading = new Map(), shareTried = new Set();
  const readThread = args => { if (!threadArgs(args)) return Promise.resolve({ error: 'Thiếu Page hoặc khách.' });
    if (!args.bg) slot(args.pageId).want = String(args.uid); // khách bạn đang chờ: việc đọc khách khác phải nhường
    if (lsReady(args)) { if (!args.bg) preOpenSend(args.pageId, args.uid); // có tin rồi, mở sẵn hội thoại trong khung ngầm để gửi / trả lời
      const ms = lsMessages(args.pageId, args.uid);
      // Thẻ chia sẻ mà dữ liệu gốc không kèm link: đọc link trên màn hình hội thoại đang mở trong khung ngầm (không mở lại, không xếp hàng).
      if (ms.some(m => m.xma) && slot(args.pageId).opened === `${args.pageId}:${args.uid}`) return fillShares(args).then(() => ({ messages: lsMessages(args.pageId, args.uid), source: 'ls' }));
      // Chưa mở hội thoại này trong khung ngầm: mở 1 lần (bạn đang xem khách) để đọc link thẻ chia sẻ trên màn hình.
      const sk = `${args.pageId}:${args.uid}:${ms.filter(m => m.xma).length}`;
      if (ms.some(m => m.xma) && !args.bg && !shareTried.has(sk)) { shareTried.add(sk); // hiện tin ngay, link thẻ chia sẻ đọc xong thì báo vẽ lại
        readThreadQ({ ...args, bg: true }).then(r => { if (r?.messages) threadChanged(`${args.pageId}:${args.uid}`); }).catch(() => {}); }
      return Promise.resolve({ messages: ms, source: 'ls' }); }
    const k = `${args.pageId}:${args.uid}:${args.older ? 'o' : ''}${args.bg ? 'n' : ''}`; // lượt nền có thể bị bỏ giữa chừng: người đang chờ không dùng chung
    if (reading.has(k)) return reading.get(k);
    const pr = readThreadQ(args).finally(() => reading.delete(k)); reading.set(k, pr); return pr; };
  const lsWaited = new Set();
  const fillShares = async args => { try { const wc = slot(args.pageId).win.webContents;
      const got = await Promise.race([wc.executeJavaScript(`(${domShares})()`), sleep(1500).then(() => ({}))]).catch(() => ({})), st = lsStore(args.pageId);
      if (got?.__raw) { shareDump.dom.unshift({ at: new Date().toISOString(), uid: String(args.uid).slice(-4), cards: got.__raw.slice(-12) }); shareDump.dom.splice(4); shareDump.dirty = 1; delete got.__raw; }
      const ent = Object.entries(got || {});
      for (const [mid, u] of ent) if (/^mid\./.test(mid) && !st.shares.has(mid)) st.shares.set(mid, u);
      // Mã khối trên màn hình không phải mã tin → ghép theo thứ tự từ cuối: thẻ chia sẻ thứ n từ dưới lên ↔ tin thẻ thứ n từ dưới lên.
      if (ent.length && !ent.some(([k]) => /^mid\./.test(k))) {
        const xs = [...(st.msgs.get(String(args.uid))?.values() || [])].filter(m => st.xma?.has(m.mid)).sort((a, b) => a.ts - b.ts), us = ent.map(e => e[1]);
        for (let i = 1; i <= Math.min(xs.length, us.length); i++) { const m = xs[xs.length - i]; if (!st.shares.has(m.mid)) st.shares.set(m.mid, us[us.length - i]); }
      } } catch {} };
  const readThreadQ = args => queue(args.pageId, async () => {
    const ok = await openThreadHidden(String(args.pageId), String(args.uid), slot(args.pageId), { bg: !!args.bg, reading: true });
    if (ok === 'login') return { error: 'login' };
    if (!ok && (args.bg || slot(args.pageId).want !== String(args.uid))) return { error: 'bỏ qua (đọc nền nhường chỗ)', skipped: true };
    if (!ok) return { error: 'Không mở được hội thoại trong Business Suite.' };
    const wc = slot(args.pageId).win.webContents, st = lsStore(args.pageId), uid = String(args.uid);
    if (args.older) { await wc.executeJavaScript(`(${readMessages})(true)`).catch(() => {}); await sleep(2500); }
    // Vừa mở hội thoại: dữ liệu gốc thường về trong ~1 giây → dùng nó (đủ, chính xác hơn đọc màn hình).
    if (!lsWaited.has(uid)) { lsWaited.add(uid); for (let i = 0; i < 6 && !st.loaded.has(uid); i++) await sleep(250); } // chỉ chờ lần đầu
    if (st.loaded.has(uid) && lsMessages(args.pageId, uid).some(m => !m.sep)) { if (lsMessages(args.pageId, uid).some(m => m.xma)) await fillShares(args); return { messages: lsMessages(args.pageId, uid), source: 'ls' }; }
    return await wc.executeJavaScript(`(${readMessages})(false)`).catch(() => null) || { error: 'Không đọc được tin.' };
  }, args.bg ? 0 : 1, args.bg ? 'đọc nền ' + String(args.uid).slice(-4) : 'đọc ' + String(args.uid).slice(-4)); // đọc trước (nền) nhường việc bạn đang chờ
  // Gửi tin như người dùng gõ trong Business Suite (không qua API → không bị giới hạn của app chưa duyệt).
  // ── Gửi thẳng tin CHỮ qua kết nối Lightspeed của Business Suite (đúng gói "label 46" mà Business Suite gửi khi bạn bấm Gửi) ──
  // Không cần mở hội thoại, gõ chữ hay bấm nút → thường < 1 giây. Mã otid/epoch = giờ(ms) << 22 | số ngẫu nhiên (như Business Suite).
  // Gói MQTT PUBLISH QoS1 lên chủ đề /ls_req; mã gói = request_id (dùng dải số cao để không trùng bộ đếm của trang).
  const snow = () => String(BigInt(Date.now()) * 4194304n + BigInt(Math.floor(Math.random() * 4194304)));
  // Trả lời trích dẫn (reply): thêm reply_metadata trỏ tới mã tin gốc (mid.$…).
  async function directSend(wc, pageId, uid, text, replyTo = '') {
    const R = learned.reply?.meta || {};
    const reply = /^mid\./.test(replyTo) ? `,"reply_metadata":${JSON.stringify({ ...R, reply_source_id: replyTo, reply_source_type: R.reply_source_type ?? 1, reply_type: R.reply_type ?? 0 })}` : '';
    return directTask(wc, pageId, '46', `{"thread_id":${uid},"otid":"${snow()}","source":4456448,"send_type":1,"sync_group":${Number(lsStore(pageId).lsCfg?.group) || 205},"mark_thread_read":1,"text":${JSON.stringify(text)}${reply}}`, String(uid));
  }
  async function directTask(wc, pageId, label, taskPayload, queueName) {
    const cfg = lsStore(pageId).lsCfg;
    if (!cfg?.app || !cfg?.ver) return 'chưa học được app_id/version_id';
    const req = 40000 + Math.floor(Math.random() * 25000); lsStore(pageId).waitReq = req; lsStore(pageId).reqAck = 0;
    const task = { failure_count: null, label, payload: taskPayload, queue_name: queueName, task_id: req };
    const payload = `{"epoch_id":${snow()},"tasks":[${JSON.stringify(task)}],"version_id":"${cfg.ver}"}`;
    const body = JSON.stringify({ app_id: cfg.app, payload, request_id: req, type: 3 });
    return wc.executeJavaScript(`(() => { const body = ${JSON.stringify(body)}, pid = ${req};
      const all = window.__gaWS || [], ws = all.filter(w => w.readyState === 1 && w.__ls).pop();
      if (!ws) return 'chưa thấy kết nối Lightspeed (' + all.length + ' socket: ' + all.map(w => String(w.url || '').replace('wss://', '').split('/')[0].split('?')[0] + (w.readyState === 1 ? '' : '·đóng')).join(', ') + ')';
      const enc = new TextEncoder(), topic = enc.encode('/ls_req'), data = enc.encode(body);
      const rest = 2 + topic.length + 2 + data.length, len = []; let n = rest; do { let b = n % 128; n = Math.floor(n / 128); if (n) b |= 128; len.push(b); } while (n);
      const out = new Uint8Array(1 + len.length + rest); let i = 0;
      out[i++] = 0x32; for (const b of len) out[i++] = b;
      out[i++] = topic.length >> 8; out[i++] = topic.length & 255; out.set(topic, i); i += topic.length;
      out[i++] = pid >> 8; out[i++] = pid & 255; out.set(data, i);
      ws.send(out); return 'ok'; })()`).catch(e => 'lỗi: ' + e.message);
  }
  // Nhật ký thời gian gửi (Downloads/GetHelps-debug/gui-tin.json, 20 lần gần nhất): chờ hàng đợi, mở hội thoại, đính ảnh, xác nhận…
  const sendLog = [];
  const writeSendLog = e => { try { sendLog.unshift(e); sendLog.splice(20); const dir = path.join(app.getPath('downloads'), 'GetHelps-debug'); fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(path.join(dir, 'gui-tin.json'), JSON.stringify(sendLog, null, 1)); } catch {} };
  const sendThread = args => { const T = { at: new Date().toISOString(), anh: !!args.image, kb: args.image ? Math.round(String(args.image).length * 0.75 / 1024) : 0, chu: String(args.text || '').length, buoc: {} }, t0 = Date.now();
    const mark = k => { T.buoc[k] = (Date.now() - t0) / 1000; };
    if (!threadArgs(args)) return Promise.resolve({ error: 'Thiếu Page hoặc khách.' });
    const finish = r => { mark('xong'); T.ketqua = r?.error ? 'lỗi: ' + String(r.error).slice(0, 80) : 'ok'; T.cach = args.image ? attachImage.last?.tried?.slice(-1)[0] || '' : sendCore.how || 'nut'; sendCore.how = ''; writeSendLog(T); return r; };
    // Ưu tiên GỬI THẲNG phần chữ (không xếp hàng, không mở hội thoại) qua khung nào của Page đã bám kết nối Meta.
    //  - Vừa mở app, chưa khung nào sẵn sàng: chờ khung đầu tiên sẵn sàng (tối đa 25 giây) — bấm nút lúc này cũng phải chờ khung khởi động.
    //  - Tin có cả chữ và ảnh: chữ đi thẳng ngay, ảnh đi sau bằng đường bấm nút (không gõ lại chữ).
    if (String(args.text || '').trim()) return (async () => {
      const pid = String(args.pageId), started = Date.now();
      let wc = null;
      while (!wc) {
        wc = await directReady(sendSlots.get(pid), pid) || await directReady(slots.get(pid), pid);
        // Khung của Page (1 khung / Page: khung đọc; bản cũ: khung gửi) đã tải xong mà chưa gửi thẳng được → thôi chờ sau 2 giây, gửi bằng cách bấm nút.
        // (Lỗi trước: chế độ 1 khung không có khung gửi → điều kiện này không bao giờ đúng → chờ đủ 25 giây trước khi gửi.)
        const sw = (sendSlots.get(pid) || slots.get(pid))?.win?.webContents, swLoaded = (() => { try { return !!sw && !sw.isDestroyed() && !sw.isLoading() && sw.getURL().includes(`asset_id=${pid}`); } catch { return false; } })();
        // Thôi chờ: quá 25 giây; hoặc khung gửi đã tải xong mà vẫn chưa bám được kết nối (chờ thêm cũng vô ích); hoặc Page chưa có khung nào.
        if (wc || Date.now() - started > 25e3 || (swLoaded && Date.now() - started > 2000) || (!sendSlots.has(pid) && !slots.has(pid) && Date.now() - started > 3000)) break;
        await sleep(400);
      }
      if (wc) {
        T.khung = wc === sendSlots.get(pid)?.win?.webContents ? 'gui' : 'doc'; mark('hang-doi');
        const d = await tryDirect(args, wc, mark);
        if (d && !args.image) return finish(d);
        if (d) { T.chu_thang = true; args = { ...args, text: '', directText: true }; } // chữ đã đi thẳng → chỉ còn gửi ảnh
        else args.directTried = true;
      }
      { const q = sendSlot(String(args.pageId)).queue; if (q.runningSince) T.dang_ban = { viec: q.runningWhat, giay: Math.round((Date.now() - q.runningSince) / 1000), xep_sau: q.size() }; }
      return sendQueue(args.pageId, ss => { mark('hang-doi-anh'); T.khung = T.khung || (ss.send ? 'gui' : 'doc'); return sendCore(args, mark, ss); }, 1)
        .then(r => { if (args.directText && r?.error && !/^Chữ đã gửi/.test(r.error)) r = { ...r, error: 'Chữ đã gửi, nhưng ' + String(r.error).replace(/^./, c => c.toLowerCase()) }; return finish(r); },
          e => { mark('xong'); T.ketqua = 'lỗi: ' + e.message; writeSendLog(T); throw e; });
    })();
    return sendQueue(args.pageId, ss => { mark('hang-doi'); T.khung = ss.send ? 'gui' : 'doc'; return sendCore(args, mark, ss); }, 1).then(r => { mark('xong'); T.ketqua = r?.error ? 'lỗi: ' + String(r.error).slice(0, 80) : 'ok'; T.cach = args.image ? attachImage.last?.tried?.slice(-1)[0] || '' : sendCore.how || 'nut'; sendCore.how = ''; writeSendLog(T); return r; },
      e => { mark('xong'); T.ketqua = 'lỗi: ' + e.message; writeSendLog(T); throw e; });
  };
  // Gửi thẳng tin chữ qua một khung của Page (không cần mở hội thoại); Meta xác nhận (tin của Page về qua dữ liệu gốc) thì xong.
  // Trả kết quả khi đã gửi được; null = chưa gửi được (gọi bên ngoài sẽ gõ + bấm Gửi như cũ).
  async function tryDirect(args, wc, mark) {
    const text = String(args.text || '').trim();
    const nn = t => String(t || '').normalize('NFC').replace(/[^\p{L}\p{N}]/gu, '').toLowerCase(), want = nn(text), t1 = Date.now();
    const echoed = () => [...(lsStore(args.pageId).msgs.get(String(args.uid))?.values() || [])].some(m => m.ts >= t1 - 3000 && want && nn(m.text).includes(want.slice(0, 40)));
    const r = await directSend(wc, String(args.pageId), String(args.uid), text, String(args.replyTo || ''));
    mark('gui-thang'); sendCore.how = 'thang: ' + r;
    if (r !== 'ok') return null;
    const done = () => { mark('xac-nhan-goc'); const lr = lsMessages(args.pageId, args.uid);
      return { done: true, direct: true, ...(lsStore(args.pageId).loaded.has(String(args.uid)) && lr.length ? { messages: lr, source: 'ls' } : {}) }; };
    for (let i = 0; i < 30 && !echoed(); i++) await sleep(100);
    if (echoed()) return done();
    const acked = lsStore(args.pageId).reqAck > t1;
    sendCore.how = 'thang: ' + (acked ? 'Meta đã nhận gói nhưng chưa thấy tin' : 'Meta không trả lời gói');
    // Meta đã nhận gói → tin có thể đang đi: chờ thêm 3 giây trước khi gửi lại bằng nút (tránh gửi 2 lần).
    // Gốc lỗi gửi 2 lần: Meta đã nhận gói nhưng tin hiện lại chậm (hay gặp ở hội thoại vừa giành lại từ AI của Meta) → app tưởng chưa gửi, bấm nút gửi lại.
    // Meta đã nhận gói = coi như đã gửi: chờ thêm tới ~10 giây cho tin hiện lại, không gửi lại bằng nút nữa.
    if (acked) { for (let i = 0; i < 70 && !echoed(); i++) await sleep(100); sendCore.how = 'thang: Meta đã nhận gói' + (echoed() ? '' : ', tin hiện lại chậm'); return done(); }
    return null;
  }
  // Khung đã sẵn sàng gửi thẳng: đã tải xong Hộp thư của Page và bám được kết nối Lightspeed.
  const directReady = async (sl, pageId) => { try { const wc = sl?.win?.webContents; if (!wc || wc.isDestroyed() || wc.isLoading() || !wc.getURL().includes(`asset_id=${pageId}`)) return null;
    const cfg = lsStore(pageId).lsCfg; if (!cfg?.app || !cfg?.ver) return null;
    return await Promise.race([wc.executeJavaScript(`(window.__gaWS || []).some(w => w.readyState === 1 && w.__ls)`).catch(() => false), sleep(500).then(() => false)]) ? wc : null; } catch { return null; } };
  // ── Gắn sẵn ảnh: bạn chọn ảnh / mẫu có ảnh trong Hộp thư → khung của Page mở hội thoại, gắn ảnh vào ô nhập để Meta tải lên trước
  //    trong lúc bạn còn gõ chữ. Bấm Gửi chỉ còn bấm nút. Ảnh đổi / bỏ / đổi khách thì lần gửi sau tự dọn và gắn lại như thường.
  const primeKey = (pageId, uid, image) => image ? `${pageId}:${uid}:${String(image).length}:${String(image).slice(-48)}` : '';
  const primedStill = (wc, sl) => wc.executeJavaScript(`(() => [...document.querySelectorAll('img, video')].some(e => /^(blob|data):/.test(e.currentSrc || e.src || ''))
    || !!document.querySelector('[data-surface*="attachment-preview-button-close"], [aria-label*="Gỡ tệp" i], [aria-label*="Remove attachment" i]'))()`).catch(() => false);
  const primeImage = args => {
    if (!threadArgs(args)) return Promise.resolve({ error: 'Thiếu Page hoặc khách.' });
    const pid = String(args.pageId), key = primeKey(pid, String(args.uid), args.image), sl = sendSlot(pid);
    if (!key) { sl.primed = null; return Promise.resolve({ ok: true }); }
    if (sl.primed?.key === key) return Promise.resolve({ ok: !!sl.primed.ok });
    sl.primed = { key, ok: false, at: Date.now() };
    return sendQueue(pid, async s => {
      if (s.primed?.key !== key) return { skip: true }; // đã đổi ảnh / đổi khách trong lúc chờ
      const ok = await openThreadHidden(pid, String(args.uid), s); if (ok !== true) { s.primed = null; return { error: 'Không mở được hội thoại.' }; }
      const wc = s.win.webContents;
      if (await findComposer(wc, 4000)) await clearComposer(wc);
      const att = await attachImage(wc, args.image);
      if (s.primed?.key === key) s.primed.ok = !!att; else if (att) await clearComposer(wc);
      return { ok: !!att };
    }, 1, 'gắn sẵn ảnh').catch(e => ({ error: e.message }));
  };
  const sendCore = async (args, mark, sl) => {
    const text = String(args.text || '').trim(), image = args.image || '';
    if (!text && !image) return { error: 'Thiếu nội dung.' };
    if (!image && sl.send && !args.directTried) { const d = await tryDirect(args, sl.win.webContents, mark); if (d) return d; }
    sendCore.how = sendCore.how || '';
    let ok = await openThreadHidden(String(args.pageId), String(args.uid), sl);
    mark('mo-hoi-thoai');
    if (ok !== true) return { error: ok === 'login' ? 'login' : 'Không mở được hội thoại trong Business Suite.' };
    const wc = sl.win.webContents, dbg = wc.debugger;
    // Ảnh đã được gắn sẵn (và tải lên Meta) từ lúc bạn chọn ảnh → bỏ qua bước dọn + gắn ảnh, chỉ còn bấm Gửi.
    const pk = primeKey(args.pageId, args.uid, image), primed = !!image && sl.primed?.key === pk && sl.primed.ok && await primedStill(wc, sl);
    sl.primed = null;
    // Dọn ô nhập tại chỗ (gỡ ảnh sót, xoá chữ cũ). Không tải lại trang nữa: dấu hiệu "còn ảnh sót" hay nhận nhầm, tốn 20+ giây.
    if (!primed && await findComposer(wc, 4000)) await clearComposer(wc);
    mark(primed ? 'anh-gan-san' : 'don-o-nhap');
    const read = () => wc.executeJavaScript(`(${readMessages})(false)`).catch(() => null);
    const myPics = r => (r?.messages || []).filter(m => m.mine && m.pic).length;
    const allPics = r => (r?.messages || []).filter(m => m.pic).length;
    const r0 = await read(), picsBefore = myPics(r0), allBefore = allPics(r0);
    // Vừa thử gửi thẳng không xác nhận được: mở hội thoại thấy tin cuối của Page đã là đúng nội dung này → tin đã đi, không gõ gửi lại.
    if (args.directTried && text) { const nn = t => String(t || '').normalize('NFC').replace(/[^\p{L}\p{N}]/gu, '').toLowerCase(), want = nn(text).slice(0, 40);
      const lastMine = [...(r0?.messages || [])].filter(m => m.text || m.pic).at(-1); // tin cuối cùng của cả hội thoại phải là của Page
      if (want && lastMine?.mine && nn(lastMine.text).includes(want)) { sendCore.how = 'thang: tin đã tới (thấy khi mở hội thoại), không gửi lại'; return { done: true, ...r0 }; } }
    const attached = image ? primed || await attachImage(wc, image) : true;
    if (image) mark('dinh-anh');
    if (!attached) {
      const d = attachImage.last;
      if (attachImage.locked) return { error: `Không thấy ô nhập tin trong Business Suite (khung ẩn). ${d?.tried.join(' · ')}` };
      return { error: `Không đưa được ảnh vào Business Suite. [${d?.tried.join(' · ')} · ${describe(d?.comp)}]` };
    }
    const comp = await findComposer(wc, image ? 2000 : 10000);
    if (!comp) { const why = await whyNoComposer(wc), dir = await dumpPage(wc, 'khong-o-nhap'); if (dir) return { error: `Không thấy ô nhập tin trong Business Suite.${why ? ' Meta báo: ' + why + '.' : ''} Đã lưu ảnh chụp vào ${dir}` }; return { error: `Business Suite không cho trả lời hội thoại này (không có ô nhập tin).${why ? ' Meta báo: ' + why + '.' : ''} Thường do khách nhắn lần cuối đã quá 7 ngày: chờ khách nhắn lại, hoặc liên hệ qua Zalo/SĐT.` }; }
    if (!await mouse(wc, { selector: '[data-ga-editor]' })) return { error: `Không bấm được ô nhập tin của Business Suite. [${describe(comp)}]` };
    await sleep(120);
    const lines = text ? text.split('\n') : [];
    for (const [i, line] of lines.entries()) {
      if (i) { // xuống dòng trong cùng một tin
        await dbg.sendCommand('Input.dispatchKeyEvent', { type: 'rawKeyDown', key: 'Enter', windowsVirtualKeyCode: 13, modifiers: 8 });
        await dbg.sendCommand('Input.dispatchKeyEvent', { type: 'keyUp', key: 'Enter', windowsVirtualKeyCode: 13, modifiers: 8 });
      }
      if (line) await dbg.sendCommand('Input.insertText', { text: line });
    }
    await sleep(image ? 300 : 100);
    if (image) { // chờ ảnh tải lên Meta xong (tối đa 10 giây) rồi mới bấm Gửi, nếu không Business Suite chỉ gửi chữ
      const st = lsStore(args.pageId);
      for (let i = 0; i < 66; i++) { const busy = [...(st.uploads?.values() || [])].some(t => Date.now() - t < 30e3); if (!busy && (i >= 2 || st.uploadsDone > Date.now() - 3000)) break; await sleep(150); }
      mark('tai-anh-len');
    }
    mark('go-chu'); const t0 = Date.now(); lsStore(args.pageId).capture = t0 + 20000;
    // Bấm nút "Gửi" của Business Suite (Enter có khi không gửi khi đang có ảnh đính kèm); không thấy nút thì bấm Enter.
    const pressEnter = async () => { await mouse(wc, { selector: '[data-ga-editor]' });
      await dbg.sendCommand('Input.dispatchKeyEvent', { type: 'keyDown', key: 'Enter', windowsVirtualKeyCode: 13, text: '\r', unmodifiedText: '\r' });
      await dbg.sendCommand('Input.dispatchKeyEvent', { type: 'keyUp', key: 'Enter', windowsVirtualKeyCode: 13 }); };
    const sendBtn = { selector: 'button, [role="button"]', text: '^(Gửi|Send)$', enabled: true };
    // Cách gắn ảnh trước có thể đã gắn mà chưa kịp hiện xem trước → cách sau gắn thêm bản nữa. Chỉ giữ 1 ảnh.
    if (image) for (let i = 0; i < 4 && await wc.executeJavaScript(`document.querySelectorAll('${ATT_CLOSE}').length`).catch(() => 0) > 1; i++) { await mouse(wc, { selector: ATT_CLOSE }); await sleep(300); }
    if (!await mouse(wc, sendBtn)) await pressEnter();
    // So khớp bỏ khoảng trắng: Business Suite gộp/bỏ dấu cách đầu dòng (vd dòng thụt lề "   Nội dung CK") nên so nguyên văn sẽ trượt.
    // So khớp chỉ theo chữ + số: Messenger hiện emoji (📌 💳…) thành hình nên chữ đọc trên màn hình không có emoji; tin dài có khi bị rút gọn "Xem thêm".
    const norm = t => String(t || '').normalize('NFC').replace(/[^\p{L}\p{N}]/gu, '').toLowerCase();
    const all = norm(text), head = all.slice(0, 30), tail = all.slice(-30);
    const hit = t => { const n = norm(t); return !!n && (n.includes(tail) || n.includes(head)); };
    // Hội thoại có thể đã có tin giống hệt (gửi lại cùng mẫu) → chỉ tính tin MỚI: đếm số tin khớp trước khi gửi.
    const hits = r => (r?.messages || []).filter(m => m.text && hit(m.text)).length, hitsBefore = hits(r0);
    const stillTyped = () => wc.executeJavaScript(`(document.querySelector('[data-ga-editor]')?.innerText || '')`).then(t => !!all && norm(t).includes(head)).catch(() => false);
    let backup = false;
    let textOk = !all, picOk = !image;
    // Xác nhận nhanh: dữ liệu gốc của Meta (WebSocket) báo tin của Page vừa gửi trong hội thoại này → xong ngay (thường < 1 giây).
    // Đọc màn hình chỉ là dự phòng (mỗi ~0,9 giây). Tối đa ~16 giây chữ / ~32 giây có ảnh.
    const lsSent = () => [...(lsStore(args.pageId).msgs.get(String(args.uid))?.values() || [])].some(m => m.ts >= t0 - 5000 && hit(m.text));
    // Ảnh: dữ liệu gốc không luôn ghi người gửi cho tệp đính kèm → ảnh mới xuất hiện trong hội thoại ngay sau khi bấm gửi là ảnh vừa gửi.
    const lsPic = () => [...(lsStore(args.pageId).msgs.get(String(args.uid))?.values() || [])].some(m => m.pic && m.ts >= t0 - 3000 && !(m.mine === false && m.text && !hit(m.text) && m.ts < t0));
    const done = async () => { const lr = lsMessages(args.pageId, args.uid); if (lsStore(args.pageId).loaded.has(String(args.uid)) && lr.length) return { done: true, messages: lr, source: 'ls' }; return { done: true, ...(await read()) }; };
    for (let i = 0; i < (image ? 210 : 105); i++) {
      await sleep(150);
      if (all) textOk ||= lsSent(); if (image) picOk ||= lsPic();
      // Không bấm Gửi lần 2 khi ảnh còn hiện trong ô: Business Suite đã xếp ảnh chờ tải lên, bấm nữa là gửi ảnh 2 lần.
      if (textOk && picOk) { mark('xac-nhan-goc'); return done(); }
      if (i % 6 === 5) {
        const r = await read();
        textOk ||= hits(r) > hitsBefore; picOk ||= myPics(r) > picsBefore;
        // Sau ~2 giây chữ vẫn nằm trong ô nhập = chưa gửi → bấm Enter thêm một lần (dự phòng).
        if (!backup && !textOk && i >= 11 && await stillTyped()) { backup = true; await pressEnter(); }
        if (textOk && picOk) { mark('xac-nhan-man-hinh'); return { done: true, ...r }; }
      }
    }
    if (textOk && !picOk) { await dumpPage(wc, 'gui-thieu-anh'); return { error: 'Chữ đã gửi, nhưng chưa thấy ảnh trong hội thoại. Kiểm tra cột Meta; nếu thiếu ảnh thì Copy ảnh và dán vào đó (đừng gửi lại cả tin để tránh lặp).' }; }
    return { error: 'Đã bấm gửi nhưng chưa thấy tin trong Business Suite — kiểm tra lại trong cột Meta trước khi gửi lại.' };
  };

  // Điền sẵn trình soạn bài Business Suite. Trả về khi người dùng đã đăng/hẹn (trang rời khỏi trình soạn) hoặc sau 15 phút.
  // Trình soạn Business Suite (giao diện 11/2026): nút "Thêm ảnh/video" mở hộp chọn file, ô văn bản nằm trong
  // pagelet BusinessComposerTextEditor (tải chậm), mục "Nút" là combobox, "Đặt ngày và giờ" là công tắc.
  // Mỗi bước làm riêng, bước nào hỏng thì báo để bạn làm tay; luôn chép sẵn nội dung vào clipboard.
  // Điền trình soạn trong một webContents (cột Meta đang hiện, hoặc cửa sổ vẽ ngầm). Trả về bước nào đã xong.
  const keepAwake = async dbg => { await dbg.sendCommand('Emulation.setFocusEmulationEnabled', { enabled: true }).catch(() => {});
    await dbg.sendCommand('Page.setWebLifecycleState', { state: 'active' }).catch(() => {}); };
  // Nhật ký lần đăng / hẹn giờ gần nhất (Downloads/GetHelps-debug/dang-bai.json): bước nào hỏng, lúc đó app có đang khoá / ở dưới không.
  let postLog = { t0: Date.now(), steps: [] }; const postLogs = [];
  const savePostLog = (extra = {}) => { try { postLogs.unshift({ at: new Date(postLog.t0).toISOString(), ...extra, steps: postLog.steps }); postLogs.splice(10);
    const dir = path.join(app.getPath('downloads'), 'GetHelps-debug'); fs.mkdirSync(dir, { recursive: true }); fs.writeFileSync(path.join(dir, 'dang-bai.json'), JSON.stringify(postLogs, null, 1)); } catch {} };
  const fill = async (wc, { pageId, text, image, when, messageButton = true }) => {
    const step = (id, state, note = '') => { postLog.steps.push({ s: id, st: state, note, t: Math.round((Date.now() - postLog.t0) / 1000), away: !!isAway() }); progress({ id, state, note }); };
    step('open', 'run');
    await wc.loadURL(`https://business.facebook.com/latest/composer/?asset_id=${pageId}`).catch(() => {});
    const find = spec => wc.executeJavaScript(`(${findTarget})(${JSON.stringify(spec)})`).catch(() => null);
    let ready = false;
    for (let i = 0; i < 30 && !ready; i++) {
      await sleep(1000);
      if (isLogin(wc.getURL())) return { error: 'login' };
      ready = !!(await find({ text: /^Thêm ảnh\/video$|^Add photo\/video$/i.source }));
    }
    if (!ready) { step('open', 'fail'); return { error: 'Không mở được trình soạn bài của Business Suite.' }; }
    step('open', 'ok');
    const dbg = wc.debugger, done = { image: !image, text: !text, button: !messageButton, schedule: !when };
    const click = async spec => {
      const r = await find(spec); if (!r) return false;
      for (const type of ['mouseMoved', 'mousePressed', 'mouseReleased']) await dbg.sendCommand('Input.dispatchMouseEvent', { type, x: r.x, y: r.y, button: 'left', clickCount: 1 });
      return true;
    };
    const BUTTON_BOX = { role: 'combobox', label: /^Nút$|^Button$/i.source };
    const buttonChosen = () => wc.executeJavaScript(`(() => { const re = /^(Nút|Button)$/i;
      const box = [...document.querySelectorAll('[role="combobox"]')].find(b => (b.getAttribute('aria-labelledby') || '').split(' ').some(id => re.test((document.getElementById(id)?.innerText || '').trim())));
      return !!box && /gửi tin nhắn|send message/i.test(box.innerText); })()`).catch(() => false);
    const ensureButton = async () => {
      for (let i = 0; i < 3; i++) {
        if (await buttonChosen()) return true;
        if (!(await click(BUTTON_BOX))) return false;
        await sleep(700);
        await click({ role: 'option', text: /gửi tin nhắn|send message/i.source });
        await sleep(700);
      }
      return buttonChosen();
    };
    const waitFor = async (spec, ms = 5000) => { for (let t = 0; t < ms; t += 250) { if (await find(spec)) return true; await sleep(250); } return false; };
    try {
      if (!dbg.isAttached()) dbg.attach('1.3');
      // Khung soạn ngầm phải luôn được coi là "đang hiện + đang được chọn". Thiếu bước này, khi app không ở trên cùng
      // (khoá app, chuyển sang cửa sổ khác) trang mất focus → gõ chữ / chọn ngày giờ / bấm Lên lịch không ăn → app phải mở cột Meta.
      await keepAwake(dbg);
      // 1) Nội dung TRƯỚC ảnh: ô "Văn bản" chỉ có khi trình soạn đang ở dạng bài viết; thêm ảnh trước có lúc làm ô này biến mất.
      if (text) step('text', 'run');
      if (text && await waitFor({ selector: '[data-pagelet="BusinessComposerTextEditor"] [contenteditable="true"], [contenteditable="true"][role="textbox"]' }, 15000)) {
        await click({ selector: '[data-pagelet="BusinessComposerTextEditor"] [contenteditable="true"], [contenteditable="true"][role="textbox"]' });
        await sleep(300);
        await dbg.sendCommand('Input.insertText', { text: String(text) });
        await sleep(500);
        // Đọc lại: ô thật phải chứa đầu nội dung (tránh gõ nhầm vào ô ẩn).
        const head = String(text).trim().slice(0, 20);
        done.text = await wc.executeJavaScript(`[...document.querySelectorAll('[contenteditable="true"]')].some(e => e.innerText.includes(${JSON.stringify(head)}))`).catch(() => false);
        step('text', done.text ? 'ok' : 'fail');
      }
      // 2) Ảnh: bắt hộp chọn file của trình duyệt rồi đưa ảnh thẳng từ bộ nhớ vào ô chọn file (không ghi file ra máy).
      if (image) step('image', 'run');
      const m = image && String(image).match(/^data:(image\/(\w+));base64,(.+)$/);
      if (m) {        await dbg.sendCommand('Page.enable');
        await dbg.sendCommand('Page.setInterceptFileChooserDialog', { enabled: true });
        const chooser = new Promise(resolve => {
          const on = (_e, method, params) => { if (method === 'Page.fileChooserOpened') { dbg.removeListener('message', on); resolve(params); } };
          dbg.on('message', on); setTimeout(() => { dbg.removeListener('message', on); resolve(null); }, 8000);
        });
        await click({ text: /^Thêm ảnh\/video$|^Add photo\/video$/i.source });
        await sleep(800);
        await click({ role: 'menuitem', text: /tải.*(lên|máy)|upload|máy tính|computer/i.source }); // nếu hiện menu nguồn ảnh
        const params = await chooser;
        // Không bắt được hộp chọn file (cửa sổ ẩn không có "thao tác người dùng"): dùng ô chọn ảnh có sẵn trong trang.
        let objectId = params?.backendNodeId ? (await dbg.sendCommand('DOM.resolveNode', { backendNodeId: params.backendNodeId })).object.objectId : '';
        if (!objectId) objectId = (await dbg.sendCommand('Runtime.evaluate', { expression: `[...document.querySelectorAll('input[type="file"]')].find(i => /image|\\*/.test(i.accept || '*')) || null` })).result?.objectId || '';
        if (objectId) {
          done.image = await putImage(dbg, objectId, image, 'bai-viet');
          step('image', done.image ? 'ok' : 'fail');
        }
        await dbg.sendCommand('Page.setInterceptFileChooserDialog', { enabled: false }).catch(() => {});
      }
      // 3) Nút: combobox "Nút" → "Gửi tin nhắn", rồi đọc lại combobox (bấm trúng menu chưa chắc đã chọn).
      if (messageButton) { done.button = await ensureButton(); step('button', done.button ? 'ok' : 'fail'); }
      // 4) Hẹn giờ: bật "Đặt ngày và giờ" → gõ ngày (ô dd/mm/yyyy) và giờ/phút (2 ô spinbutton "giờ", "phút"), rồi đọc lại để chắc đúng.
      if (when) {
        const at = new Date(when * 1000), pad = n => String(n).padStart(2, '0');
        const key = async (k, vk, text = '', modifiers = 0) => {
          await dbg.sendCommand('Input.dispatchKeyEvent', { type: text ? 'keyDown' : 'rawKeyDown', key: k, windowsVirtualKeyCode: vk, text, unmodifiedText: text, modifiers });
          await dbg.sendCommand('Input.dispatchKeyEvent', { type: 'keyUp', key: k, windowsVirtualKeyCode: vk, modifiers });
        };
        const typeDigits = async digits => { for (const d of digits) await key(d, 48 + Number(d), d); };
        const dateInput = { selector: 'input[placeholder="dd/mm/yyyy"]' };
        // Công tắc "Đặt ngày và giờ": có tài khoản là <label for>, có tài khoản chỉ là ô switch + chữ rời → thử lần lượt.
        const SW = /^Đặt ngày và giờ$|^Set date and time$/i.source;
        for (const spec of [{ selector: 'label[for]', text: SW }, { selector: 'input[role="switch"][aria-label="Đặt ngày và giờ"], input[role="switch"][aria-label="Set date and time"]' }, { text: SW }]) {
          if (await find(dateInput)) break;
          if (await click(spec)) await waitFor(dateInput, 2500);
        }
        if (await waitFor(dateInput, 5000)) {
          await click(dateInput); await sleep(300);
          await key('a', 65, '', 2); // Ctrl+A
          await dbg.sendCommand('Input.insertText', { text: `${pad(at.getDate())}/${pad(at.getMonth() + 1)}/${at.getFullYear()}` });
          await key('Enter', 13, '\r'); await sleep(400);
          for (const [label, value] of [['giờ', at.getHours()], ['phút', at.getMinutes()]]) {
            await click({ selector: `input[role="spinbutton"][aria-label="${label}"]` }); await sleep(200);
            await typeDigits(pad(value)); await sleep(200);
          }
          await key('Tab', 9); await sleep(400);
          const seen = await wc.executeJavaScript(`[document.querySelector('input[placeholder="dd/mm/yyyy"]')?.value || '',
            document.querySelector('input[role="spinbutton"][aria-label="giờ"]')?.getAttribute('aria-valuenow'),
            document.querySelector('input[role="spinbutton"][aria-label="phút"]')?.getAttribute('aria-valuenow')]`).catch(() => ['', '', '']);
          const d = at.getDate(), mo = at.getMonth() + 1, y = at.getFullYear();
          const dateOk = new RegExp(`^0?${d}( Tháng |/0?)${mo}(, |/)${y}$`).test(seen[0].trim());
          done.schedule = dateOk && Number(seen[1]) === at.getHours() && Number(seen[2]) === at.getMinutes();
          step('schedule', done.schedule ? 'ok' : 'fail', seen[0] + ' ' + seen[1] + ':' + seen[2]);
        }
      }
    } catch (e) { notify(`Business Suite: lỗi khi điền sẵn (${e.message}). Làm tay phần còn lại.`); }
    // Giữ debugger gắn: nó mang cấu hình giả Chrome (userAgentMetadata) cho Business Suite, tháo ra là mất.
    for (const k of ['image', 'text', 'button', 'schedule']) if (done[k] !== true) step(k, 'fail');
    return { done, find, click, waitFor, ensureButton };
  };
  const leftComposer = wc => wc.isDestroyed() || !/\/composer/.test(wc.getURL());

  // Đăng ngay (không hẹn giờ): làm hết trong cửa sổ vẽ ngầm, đủ ảnh + chữ + nút thì tự bấm Đăng, không hiện cột Meta.
  // Hẹn giờ, hoặc làm ngầm còn thiếu bước: mở cột Meta, điền sẵn, bạn kiểm tra rồi bấm; xong cột tự ẩn lại như trước.
  // Tìm bài trong danh sách của Business Suite: 'found' | 'missing' (danh sách đọc được mà không có) | 'unknown' (không đọc được).
  const verifyInBS = async (wc, pageId, text, when) => {
    const nn = t => String(t || '').normalize('NFC').toLowerCase().replace(/https?:\/\/\S+/g, '').replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
    const needle = nn(text).slice(0, 36); if (needle.length < 8) return 'unknown';
    const url = `https://business.facebook.com/latest/posts/${when ? 'scheduled_posts' : 'published_posts'}?asset_id=${pageId}`;
    let loaded = false;
    for (let round = 0; round < 2; round++) {
      await wc.loadURL(url).catch(() => {});
      for (let i = 0; i < 20; i++) {
        await sleep(1000);
        // Danh sách dài: cuộn các vùng cuộn xuống dần để tải thêm bài (bài hẹn xa ngày có thể nằm dưới).
        const body = await wc.executeJavaScript(`(() => { for (const el of document.querySelectorAll('div')) if (el.scrollHeight > el.clientHeight + 50 && /auto|scroll/.test(getComputedStyle(el).overflowY)) el.scrollTop += 900; scrollBy(0, 900); return document.body ? document.body.innerText : ''; })()`).catch(() => '');
        if (nn(body).includes(needle)) return 'found';
        if (/posts\//.test(wc.getURL()) && body.length > 1500) loaded = true;
      }
    }
    return loaded ? 'missing' : 'unknown';
  };
  // Đăng / hẹn giờ qua facebook.com trong cửa sổ vẽ ngầm. { done } | { uncertain } | { fail: lý do (chưa bấm Đăng, an toàn để thử cách khác) }.
  const web = createWebCompose({ findTarget, putImage });
  const webStep = (id, state, note = '') => { postLog.steps.push({ s: 'web:' + id, st: state, note, t: Math.round((Date.now() - postLog.t0) / 1000), away: !!isAway() }); progress({ id, state, note }); };
  const noWebSchedule = new Set(); // shortcut: chỉ nhớ trong phiên app, mở lại app thì thử facebook.com lại một lần
  const viaWeb = async args => {
    const wc = composer.webContents; let why = '';
    for (let attempt = 1; attempt <= 2; attempt++) {
      let r = null;
      try {
        r = await web.fill(wc, args, webStep);
        if (r.error === 'login') return { fail: 'login' };
        const full = !r.error && Object.values(r.done).every(Boolean);
        if (!full) { why = r.error || 'thiếu bước ' + Object.keys(r.done).filter(k => !r.done[k]).join(', '); postLog.steps.push({ s: 'web-luot-' + attempt, st: 'thieu', note: why, who: r.who, sched: web.fill.lastSched }); if (!r.done.identity) break;
          // Page này trên facebook.com không có hẹn giờ (Business Suite thì có): nhớ lại, chuyển ngay sang Business Suite.
          if (r.noScheduler) { noWebSchedule.add(String(args.pageId)); break; } continue; }
        progress({ id: 'publish', state: 'run' });
        const res = await web.publish(wc, args);
        if (res === 'ok') { progress({ id: 'publish', state: 'ok' }); savePostLog({ ketqua: 'xong qua facebook.com', luot: attempt }); return { done: true, filled: r.done, hidden: true, via: 'web' }; }
        if (res === 'uncertain') {
          await r.restore?.(); r.restore = null;
          progress({ id: 'publish', state: 'run', note: 'Đang kiểm tra trong Business Suite xem bài đã lên chưa…' });
          const v = await verifyInBS(wc, args.pageId, args.text, args.when);
          savePostLog({ ketqua: 'facebook.com: đã bấm, ' + (v === 'found' ? 'đã thấy bài' : 'chưa chắc'), kiem_tra: v, luot: attempt });
          if (v === 'found') { progress({ id: 'publish', state: 'ok' }); return { done: true, filled: r.done, hidden: true, via: 'web' }; }
          return { uncertain: true, verify: v, filled: r.done, via: 'web' };
        }
        why = 'không bấm được nút ' + (args.when ? 'Lên lịch' : 'Đăng'); postLog.steps.push({ s: 'web-luot-' + attempt, st: why });
      } catch (e) { why = e.message; postLog.steps.push({ s: 'web-luot-' + attempt, st: 'lỗi', note: e.message }); }
      finally { await r?.restore?.(); if (!wc.isDestroyed()) wc.loadURL('about:blank').catch(() => {}); }
      if (attempt < 2) progress({ id: 'reset', state: 'reset' });
    }
    return { fail: why || 'chưa rõ' };
  };
  const composePost = args => composeQueue(async () => {
    const { pageId, text, when } = args;
    if (!/^\d+$/.test(String(pageId))) return { error: 'Thiếu Page.' };
    if (text) clipboard.writeText(String(text));
    postLog = { t0: Date.now(), steps: [] };
    // 1) Ưu tiên facebook.com (giao diện tạo bài mới của Page). Xong / đã bấm mà chưa chắc → trả luôn, KHÔNG thử cách khác (tránh trùng bài).
    if (when && noWebSchedule.has(String(pageId))) progress({ id: 'reset', state: 'reset', route: 'bs' });
    if (composer && !args.visibleOnly && args.via !== 'bs' && !(when && noWebSchedule.has(String(pageId)))) {
      const w = await viaWeb(args);
      if (w.done || w.uncertain) return w;
      if (w.fail === 'login' && args.via === 'web') return { error: 'login' };
      postLog.steps.push({ s: 'fb.com', st: 'chuyển Business Suite', note: w.fail });
      notify(`facebook.com chưa đăng được (${w.fail === 'login' ? 'cần đăng nhập facebook.com' : w.fail}). Chuyển sang Business Suite…`);
      progress({ id: 'reset', state: 'reset', route: 'bs' });
    }
    // Làm ngầm tối đa 2 lượt (lượt 2 chỉ khi lượt 1 thiếu bước): lỗi thoáng qua (trang tải chậm, mất focus) không bắt bạn bấm tay.
    for (let attempt = 1; composer && !args.visibleOnly && attempt <= 2; attempt++) {
      const wc = composer.webContents, r = await fill(wc, args);
      if (r.error === 'login') { savePostLog({ ketqua: 'login' }); return r; }
      const full = !r.error && r.done.image && r.done.text && r.done.button && r.done.schedule === true;
      if (!full) { postLog.steps.push({ s: 'luot-' + attempt, st: 'thieu', note: r.error || JSON.stringify(r.done) }); if (attempt < 2) { progress({ id: 'reset', state: 'reset' }); continue; } }
      if (full) {
        const dbg = wc.debugger;
        try {
          if (!dbg.isAttached()) dbg.attach('1.3');
          await keepAwake(dbg);
          const publish = { role: 'button', text: (when ? /^Lên lịch$|^Schedule$/i : /^Đăng$|^Publish$|^Post$/i).source, enabled: true };
          // Đặt giờ xong trang có thể dựng lại form: kiểm tra nút Gửi tin nhắn lần cuối trước khi bấm.
          if (args.messageButton !== false && !(await r.ensureButton())) throw Error('Mất lựa chọn nút Gửi tin nhắn');
          progress({ id: 'publish', state: 'run' });
          if (await r.waitFor(publish, 60000) && await r.click(publish)) {
            // Xong khi: rời trình soạn, hoặc Business Suite báo đã lên lịch/đã đăng. Hộp xác nhận hiện ra thì bấm luôn;
            // nút Lên lịch còn nguyên và bấm được sau 8 giây = cú bấm chưa ăn → bấm lại một lần bằng element.click().
            const DONE = /đã (được )?lên lịch|đã đăng|đã chia sẻ|has been scheduled|scheduled your post|post (was )?(published|shared)/i;
            let reclicked = false, cleared = 0;
            for (let i = 0; i < 60 && !leftComposer(wc); i++) {
              await sleep(1000);
              const st = await wc.executeJavaScript(`(() => {
                const t = [...document.querySelectorAll('[role="alert"],[role="status"],[aria-live]')].map(e => e.innerText || '').join('\\n');
                const dlg = [...document.querySelectorAll('[role="dialog"] [role="button"],[role="dialog"] button')].find(b => /^(Lên lịch|Schedule|Tiếp tục|Continue|Xác nhận|Confirm|Đồng ý|OK)$/i.test((b.innerText || '').trim()) && b.getAttribute('aria-disabled') !== 'true');
                const kept = ${JSON.stringify(String(text || '').trim().slice(0, 20))};
                const still = !kept || [...document.querySelectorAll('[contenteditable="true"]')].some(e => (e.innerText || '').includes(kept));
                if (dlg) { dlg.click(); return { text: t, dialog: true, still }; }
                return { text: t, still };
              })()`).catch(() => ({ text: '', still: true }));
              if (DONE.test(st.text)) break;
              // Lên lịch xong Business Suite dọn trình soạn về trống (vẫn cùng địa chỉ) → nội dung bài biến mất 2 lần liền = đã lên lịch.
              if (text && st.still === false) { if (++cleared >= 2) break; } else cleared = 0;
              if (!reclicked && i >= 8 && !st.dialog) {
                const again = await r.find(publish);
                if (again) { reclicked = true; await wc.executeJavaScript(`(() => { const re = new RegExp(${JSON.stringify(publish.text)}, 'i'); const b = [...document.querySelectorAll('[role="button"],button')].filter(x => re.test((x.innerText || '').trim()) && x.getAttribute('aria-disabled') !== 'true').pop(); if (b) b.click(); })()`).catch(() => {}); }
              }
            }
            const ok = leftComposer(wc) || cleared >= 2 || DONE.test(await wc.executeJavaScript(`[...document.querySelectorAll('[role="alert"],[role="status"],[aria-live]')].map(e => e.innerText || '').join('\\n')`).catch(() => ''));
            if (ok) { progress({ id: 'publish', state: 'ok' }); savePostLog({ ketqua: 'xong ngầm', luot: attempt }); wc.loadURL('about:blank').catch(() => {}); return { done: true, filled: r.done, hidden: true }; }
            // Đã bấm mà không chắc kết quả: KHÔNG mở cột Meta ngay (dễ đăng trùng). Trang web kiểm tra lịch thật trên Meta trước.
            // Kiểm tra ngay trong Business Suite (danh sách bài đã lên lịch / đã đăng) — dùng phiên Business Suite, không cần mã Facebook của trang web.
            progress({ id: 'publish', state: 'run', note: 'Đang kiểm tra trong Business Suite xem bài đã lên lịch chưa…' });
            const v = await verifyInBS(wc, pageId, text, when);
            postLog.steps.push({ s: 'kiem-tra-bs', st: v, away: !!isAway() });
            if (v === 'found') { progress({ id: 'publish', state: 'ok' }); savePostLog({ ketqua: 'xong ngầm (kiểm tra danh sách)', luot: attempt }); wc.loadURL('about:blank').catch(() => {}); return { done: true, filled: r.done, hidden: true }; }
            savePostLog({ ketqua: 'đã bấm, chưa chắc', kiem_tra: v, luot: attempt });
            return { uncertain: true, verify: v, filled: r.done };
          }
          postLog.steps.push({ s: 'publish', st: 'không thấy / không bấm được nút', away: !!isAway() });
        } catch (e) { postLog.steps.push({ s: 'publish', st: 'lỗi', note: e.message, away: !!isAway() }); }
        // Đã đủ bước mà chưa bấm được nút Đăng / Lên lịch: thử lại lượt 2 trước khi bắt bạn làm tay.
        if (attempt < 2) { progress({ id: 'reset', state: 'reset' }); continue; }
      }
      savePostLog({ ketqua: 'chuyển sang làm tay', khoa: !!isAway() });
      // Giữ nguyên trang soạn ngầm để "Lưu chẩn đoán" chụp được (xem vì sao thiếu bước).
    }
    // Bài không cần nút Gửi tin nhắn: trang web đăng tiếp bằng Graph API thay vì bắt bạn làm tay.
    if (args.fallback === 'api' && !args.visibleOnly) return { error: 'Chưa đăng được qua facebook.com / Business Suite.', notPosted: true };
    if (composer && !args.visibleOnly) {
      notify('Đăng ngầm chưa xong (Business Suite thiếu bước). Mở cột Meta để bạn hoàn tất…');
      progress({ id: 'reset', state: 'reset' }); // chạy lại các bước trong cột Meta, bảng tiến độ làm mới
      progress({ id: 'publish', state: 'manual', note: 'Mở cột Meta: hoàn tất bước đỏ rồi bấm Đăng / Lên lịch' });
    }
    // App đang khoá: chưa mở cột Meta (bạn không thấy để bấm, và 15 phút chờ sẽ trôi mất) — chờ bạn mở khoá rồi mới mở.
    if (isAway()) { notify('Bài cần bạn bấm tay trong Business Suite — mở khoá app để hoàn tất.'); for (let i = 0; i < 3600 && isAway(); i++) await sleep(1000); }
    const wc = metaView.webContents, restore = showMeta();
    const r = await fill(wc, args);
    if (r.error) { restore(); return r; }
    const { done } = r;
    const todo = [!done.image && 'thêm ảnh (Thêm ảnh/video)', !done.text && 'dán nội dung (Ctrl+V, đã chép sẵn)', !done.button && 'chọn Nút › Gửi tin nhắn',
      when && done.schedule !== true && `chọn giờ ${new Date(when * 1000).toLocaleString('vi-VN', { hour: '2-digit', minute: '2-digit', day: '2-digit', month: '2-digit' })}`].filter(Boolean);
    notify(`Business Suite: ${todo.length ? 'còn ' + todo.join(', ') + ', rồi' : 'đã điền xong,'} bấm ${when ? 'Lên lịch' : 'Đăng'}. Bấm ✕ trên cột để huỷ.`);
    for (let i = 0; i < 900; i++) {
      await sleep(1000);
      if (wc.isDestroyed() || !/\/composer/.test(wc.getURL())) break;
      if (!metaShown()) return { error: 'Đã đóng trình soạn Business Suite, bài chưa được đăng.' }; // bấm ✕ trên cột = huỷ (cột đã ẩn sẵn)
    }
    restore();
    progress({ id: 'publish', state: leftComposer(wc) ? 'ok' : 'fail' });
    return { done: leftComposer(wc), filled: done };
  });

  // Trạng thái khung ngầm cho thanh trên cùng: khung đọc đã vào Hộp thư chưa, khung gửi đã mở sẵn chưa, đã gửi thẳng được chưa.
  const hiddenStatus = async () => {
    const one = async (sl, ws) => { if (!sl) return 'none'; try { const wc = sl.win.webContents; if (wc.isDestroyed()) return 'none';
      if (wc.isLoading() || !wc.getURL().includes(`asset_id=${sl.pageId}`)) return 'loading';
      if (!ws) return 'ready';
      const live = await Promise.race([wc.executeJavaScript(`(window.__gaWS || []).some(w => w.readyState === 1 && w.__ls)`).catch(() => false), sleep(800).then(() => false)]);
      const cfg = lsStore(sl.pageId).lsCfg; return live && cfg?.app && cfg?.ver ? 'fast' : 'ready'; } catch { return 'none'; } };
    const ids = [...new Set([...slots.keys(), ...sendSlots.keys()])];
    // Khung gửi đang nghỉ (chưa mở / đã tự đóng) = 'idle': không phải lỗi. Khung đọc bám được kết nối Meta → vẫn gửi nhanh tin chữ.
    return Promise.all(ids.map(async id => ({ page: id, read: await one(slots.get(id), false), readFast: (await one(slots.get(id), true)) === 'fast',
      send: ONE_FRAME ? await one(slots.get(id), true) : makeWorker ? (sendSlots.has(id) ? await one(sendSlots.get(id), true) : 'idle') : 'none',
      busy: !!slots.get(id)?.queue.runningSince, frames: lsStore(id).frames || 0 })));
  };
  // ── Học mẫu gói thật từ cột Meta: khi BẠN tự thả cảm xúc / trả lời trong cột Meta, ghi lại cấu trúc gói Business Suite gửi
  // (label 29 = cảm xúc, label 46 có reply_metadata = trả lời) vào userData/ls-mau-hoc.json, lần sau app gửi đúng y như vậy.
  const learnFile = path.join(app.getPath('userData'), 'ls-mau-hoc.json');
  let learned = {}; try { learned = JSON.parse(fs.readFileSync(learnFile, 'utf8')); } catch {}
  const learnFrame = text => {
    const i = text.indexOf('{"app_id"'); if (i < 0) return;
    let outer; try { outer = JSON.parse(text.slice(i)); } catch { return; }
    let inner; try { inner = JSON.parse(outer.payload); } catch { return; }
    let changed = false;
    for (const t of inner.tasks || []) {
      let pl; try { pl = JSON.parse(t.payload); } catch { continue; }
      if (String(t.label) === '29') { learned.react = { keys: pl, queue: t.queue_name, at: new Date().toISOString() }; changed = true; }
      if (String(t.label) === '46' && pl.reply_metadata) { learned.reply = { meta: pl.reply_metadata, at: new Date().toISOString() }; changed = true; }
    }
    if (changed) try { fs.writeFileSync(learnFile, JSON.stringify(learned, null, 1)); } catch {}
  };
  try { const dbg = metaView.webContents.debugger; if (!dbg.isAttached()) dbg.attach('1.3');
    dbg.sendCommand('Network.enable').catch(() => {});
    dbg.on('message', (_e, method, params) => { if (method !== 'Network.webSocketFrameSent') return; const f = params.response || {};
      const t = f.opcode === 2 ? Buffer.from(String(f.payloadData || ''), 'base64').toString('utf8') : String(f.payloadData || '');
      if (t.includes('/ls_req') && /\\"label\\":\\"(29|46)\\"/.test(t)) learnFrame(t); }); } catch {}
  // Thả / bỏ cảm xúc lên một tin (gói "label 29" như Business Suite): chờ Meta báo lại upsertReaction của Page cho tin đó.
  async function react(args) {
    const pid = String(args.pageId || ''), uid = String(args.uid || ''), mid = String(args.mid || ''), emoji = String(args.emoji || '');
    if (!/^\d+$/.test(pid) || !/^\d+$/.test(uid) || !/^mid\./.test(mid)) return { error: 'Tin này chưa có mã (đọc lại hội thoại rồi thử lại).' };
    const wc = await directReady(sendSlots.get(pid), pid) || await directReady(slots.get(pid), pid);
    if (!wc) return { error: 'Khung Business Suite của Page chưa sẵn sàng, thử lại sau vài giây.' };
    const st = lsStore(pid), m = st.msgs.get(uid)?.get(mid), ts = Number(args.ts) || m?.ts || Date.now();
    st.capture = Date.now() + 15e3; // ghi mẫu gói gửi / trả lời để chẩn đoán nếu Meta không nhận
    // Có mẫu học từ cột Meta: giữ nguyên mọi trường (sync_group, send_attribution…), chỉ thay khách / tin / cảm xúc.
    const L = learned.react?.keys || {};
    const obj = { ...L, thread_key: Number(uid), timestamp_ms: ts, message_id: mid, actor_id: Number(pid), reaction: emoji,
      reaction_style: L.reaction_style ?? null, sync_group: L.sync_group ?? (Number(st.lsCfg?.group) || 1), send_attribution: L.send_attribution ?? 4456448 };
    // Số lớn (id) phải giữ nguyên dạng số không làm tròn: ghép tay.
    const payload = JSON.stringify(obj).replace(`"thread_key":${Number(uid)}`, `"thread_key":${uid}`).replace(`"actor_id":${Number(pid)}`, `"actor_id":${pid}`);
    const queue = learned.react?.queue ? String(learned.react.queue).replace(/mid\.[^"\\]+/, mid) : JSON.stringify(['reaction', mid]);
    const r = await directTask(wc, pid, '29', payload, queue);
    if (r !== 'ok') return { error: 'Không gửi được cảm xúc: ' + r };
    const mineNow = () => st.reacts.get(mid)?.get(pid) || '';
    for (let i = 0; i < 40 && mineNow() !== emoji; i++) await sleep(100);
    if (mineNow() !== emoji) {
      const how = st.reqAck > Date.now() - 6000 ? 'Meta đã nhận gói nhưng không áp dụng' : 'Meta không trả lời gói';
      return { error: `Cảm xúc chưa lên Business Suite (${how}). Cách sửa: tự thả 1 cảm xúc bất kỳ cho 1 tin trong cột Meta (Ctrl+Shift+M) — app học đúng gói của Business Suite, lần sau thả trong app sẽ lên. ${learned.react ? '(đã có mẫu học: gửi Downloads/GetHelps-debug/ls-gui-mau.json cho người hỗ trợ)' : ''}` };
    }
    return { ok: true, messages: lsMessages(pid, uid), source: 'ls' };
  }
  // Chế độ an toàn Facebook: gửi tin lần lượt, cách nhau ≥10 giây (≤6 tin/phút) — gửi dồn dập là dấu hiệu bot.
  let sendChain = Promise.resolve(), lastSend = 0;
  const sendGate = () => !isSafe() ? Promise.resolve() : (sendChain = sendChain.then(async () => {
    const wait = lastSend + 10e3 - Date.now(); if (wait > 0) await new Promise(r => setTimeout(r, wait)); lastSend = Date.now(); }));
  return { primeImage, react, lookupProfile, listThreads, readThread: args => readThread(args).then(r => withRcpt(args, r)), sendThread: args => sendGate().then(() => sendThread(args)).then(r => withRcpt(args, r)), composePost, hiddenStatus };
}
module.exports = { readThreads, createMetaAuto, extractProfile, findTarget };
