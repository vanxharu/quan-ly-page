/* Lõi trang web Meta Assistant: tiện ích DOM, kho dữ liệu (IndexedDB), Graph API, đăng nhập, điều hướng.
 * Mỗi tính năng là một file js/*.js gọi App.tab(id, { mount, refresh }) để đăng ký tab. */
'use strict';
const App = window.App = { tabs: {}, pages: [], listeners: {} };

App.VERSION = 'v25.0';
App.GRAPH = `https://graph.facebook.com/${App.VERSION}`;
// Ứng dụng "VNPAGE" (trước tên INBOX, Live từ 14/12/2026) dùng Facebook Login for Business: quyền nằm trong cấu hình (config_id), không truyền scope.
App.DEFAULT_APP_ID = '1062977306762250';
App.CONFIG_ID = '1092800303751533';

// Điều hướng 2 tầng giống tiện ích: nhóm → tab con [id, nhãn, biểu tượng].
App.NAV = {
  messages: ['Tin nhắn', [['inbox', 'Hộp thư', 'i-msg'], ['templates', 'Mẫu tin', 'i-msg'], ['crm', 'Khách hàng', 'i-user'], ['bulk', 'Gửi hàng loạt', 'i-send']]],
  publishing: ['Đăng bài', [['planner', 'Lịch đăng', 'i-cal'], ['scheduled', 'Lịch nội dung', 'i-cal'], ['posts', 'Bài đã đăng', 'i-grid'], ['social', 'Đăng 3 nền tảng', 'i-send'], ['topics', 'Cách AI viết', 'i-grid']]],
  auto: ['Tự động', [['autoplan', 'Kế hoạch', 'i-cal'], ['botrules', 'Từ khoá', 'i-msg'], ['botcomments', 'Bình luận tự động', 'i-like'], ['botflows', 'Kịch bản', 'i-grid'], ['botmenu', 'Menu & lời chào', 'i-gear'], ['botnotice', 'Nhắc & báo khách', 'i-send'], ['botlog', 'Nhật ký & đơn bot', 'i-cal']]],
  engage: ['Tương tác', [['comments', 'Bình luận', 'i-like'], ['scanner', 'Quét bài viết', 'i-search']]],
  manage: ['Quản lý', [['dashboard', 'Tổng quan', 'i-grid'], ['pagehub', 'Chi tiết Page', 'i-grid'], ['stats', 'Số liệu', 'i-grid'], ['assets', 'Tài sản của tôi', 'i-user'], ['activity', 'Nhật ký hoạt động', 'i-cal'], ['sales', 'Bán hàng', 'i-cart'], ['services', 'Dịch vụ', 'i-like'], ['settings', 'Cài đặt', 'i-gear']]]
};

// ── Tiện ích DOM ───────────────────────────────────────────
const $ = id => document.getElementById(id);
// Dựng DOM bằng textContent: nội dung tin nhắn/bình luận là của người lạ, không được chèn làm HTML.
function h(tag, { dataset, style, ...props } = {}, ...kids) {
  const el = document.createElement(tag);
  // aria-*, list… là thuộc tính HTML (không có property ghi được) nên phải setAttribute.
  for (const [k, v] of Object.entries(props)) if (k.includes('-') || k === 'list') { if (v != null) el.setAttribute(k, v); } else el[k] = v;
  if (dataset) Object.assign(el.dataset, dataset);
  if (style) el.style.cssText = style;
  for (const k of kids.flat()) if (k != null && k !== false) el.append(k);
  return el;
}
// replaceChildren/append biến null thành chữ "null"; bỏ qua null/false để viết được `cond ? el : null`.
for (const fn of ['replaceChildren', 'append']) {
  const orig = Element.prototype[fn];
  Element.prototype[fn] = function (...kids) { return orig.apply(this, kids.filter(k => k != null && k !== false)); };
}
function icon(id) {
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg'); svg.setAttribute('class', 'ico');
  const use = document.createElementNS('http://www.w3.org/2000/svg', 'use'); use.setAttribute('href', '#' + id);
  svg.append(use); return svg;
}
const norm = v => String(v || '').toLowerCase().replace(/\s+/g, ' ').trim();
// Dùng lại bộ định dạng: toLocaleString có tuỳ chọn dựng bộ mới mỗi lần gọi, bảng vài trăm dòng là khựng.
const dateFmt = opt => { const f = new Intl.DateTimeFormat('vi-VN', opt); return t => { const d = new Date(t); return isNaN(d) ? 'Invalid Date' : f.format(d); }; };
const DM = { hour: '2-digit', minute: '2-digit', day: '2-digit', month: '2-digit' };
const longFmt = dateFmt({ ...DM, year: 'numeric' }), shortFmt = dateFmt(DM), fmtHour = dateFmt({ hour: '2-digit', minute: '2-digit' });
const fmtTime = t => t ? longFmt(typeof t === 'number' && t < 1e12 ? t * 1000 : t) : '';
const fmtShort = t => t ? shortFmt(t) : '';
const money = v => `${Math.round(Number(v) || 0).toLocaleString('vi-VN')}đ`;
const num = v => Number(v || 0).toLocaleString('vi-VN');
const initials = name => (name || '?').trim().split(/\s+/).slice(-2).map(w => w[0]).join('').toUpperCase();
const empty = text => h('div', { className: 'empty', textContent: text });
const uid = prefix => `${prefix}-${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
// Gõ tìm: chờ ngừng gõ một nhịp rồi mới vẽ lại, chữ không bị khựng.
const later = (fn, ms = 150) => { let t; return () => { clearTimeout(t); t = setTimeout(fn, ms); }; };
// Danh sách dài: chỉ dựng phần đầu, bấm để dựng thêm.
const moreBtn = (total, limit, onclick) => total > limit ? h('button', { type: 'button', className: 'btn btn-ghost btn-sm', style: 'margin:8px', textContent: `Xem thêm (${total - limit})`, onclick }) : null;
const sleep = ms => new Promise(r => setTimeout(r, ms));
const toLocalInput = at => at ? new Date(at - new Date(at).getTimezoneOffset() * 60e3).toISOString().slice(0, 16) : '';
const LABEL_TONE = { 'tiếp nhận': 'blue', 'đủ tiêu chuẩn': 'amber', 'đã chuyển đổi': 'green', 'không hoạt động': 'gray', 'khách hàng mới': 'purple', 'vip': 'red', 'hỏi giá': 'orange', 'có sđt': 'teal' };
const TONES = ['blue', 'green', 'amber', 'purple', 'pink', 'teal', 'orange', 'red'];
const toneOf = name => LABEL_TONE[norm(name)] || TONES[[...norm(name)].reduce((x, ch) => (x * 31 + ch.codePointAt(0)) >>> 0, 7) % TONES.length];
const tag = (text, onRemove) => h('span', { className: 'tag tone-' + toneOf(text) }, text, onRemove ? h('button', { type: 'button', textContent: '×', title: 'Bỏ nhãn', onclick: onRemove }) : null);

// Bấm nút mà việc phía sau lỗi (mất mạng, không chép được…) và không chỗ nào bắt: báo ra thay vì im lặng. Việc nền thì thôi.
addEventListener?.('unhandledrejection', e => { if (navigator.userActivation?.isActive && e.reason?.name !== 'AbortError') toast('Chưa làm được: ' + (e.reason?.message || e.reason), 6000); });
function toast(text, ms = 2600) {
  document.querySelector('.toast')?.remove();
  const el = h('div', { className: 'toast', role: 'status', textContent: text });
  document.body.append(el);
  setTimeout(() => el.remove(), ms);
}
function download(name, content, type = 'application/json') {
  const url = URL.createObjectURL(new Blob([content], { type }));
  h('a', { href: url, download: name }).click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}
const csvDownload = (name, rows) => download(name, Pure.csv(rows), 'text/csv;charset=utf-8');
// Chạy fn cho từng phần tử, tối đa n việc cùng lúc.
async function pool(items, n, fn) {
  const out = new Array(items.length); let i = 0;
  await Promise.all(Array.from({ length: Math.min(n, items.length) }, async () => { while (i < items.length) { const k = i++; out[k] = await fn(items[k], k); } }));
  return out;
}
const fileToDataUrl = file => new Promise((res, rej) => { const r = new FileReader(); r.onload = () => res(r.result); r.onerror = () => rej(r.error); r.readAsDataURL(file); });

// ── Kho dữ liệu: IndexedDB (mẫu tin có ảnh vượt giới hạn 5MB của localStorage). Hỏng thì dùng bộ nhớ tạm. ──
const DB = (() => {
  let dbp = null; const mem = new Map();
  const open = () => dbp ||= new Promise((res, rej) => {
    const r = indexedDB.open('meta-assistant', 1);
    r.onupgradeneeded = () => r.result.createObjectStore('kv');
    r.onsuccess = () => res(r.result); r.onerror = () => rej(r.error);
  }).catch(() => null);
  const req = r => new Promise((res, rej) => { r.onsuccess = () => res(r.result); r.onerror = () => rej(r.error); });
  const os = async mode => (await open())?.transaction('kv', mode).objectStore('kv');
  return {
    async get(key, fallback) { const s = await os('readonly'); const v = s ? await req(s.get(key)) : mem.get(key); return v === undefined ? fallback : v; },
    async set(key, value) { const s = await os('readwrite'); if (s) await req(s.put(value, key)); else mem.set(key, value); (App.listeners[key] || []).forEach(fn => fn(value)); },
    async del(key) { const s = await os('readwrite'); if (s) await req(s.delete(key)); else mem.delete(key); },
    async all() {
      const s = await os('readonly'); if (!s) return Object.fromEntries(mem);
      const [keys, vals] = await Promise.all([req(s.getAllKeys()), req((await os('readonly')).getAll())]);
      return Object.fromEntries(keys.map((k, i) => [k, vals[i]]));
    },
    async clear() { const s = await os('readwrite'); if (s) await req(s.clear()); mem.clear(); }
  };
})();
App.on = (key, fn) => (App.listeners[key] ||= []).push(fn);
const local = { get: k => { try { return localStorage.getItem(k); } catch { return null; } }, set: (k, v) => { try { localStorage.setItem(k, v); } catch {} } };

// ── Graph API ──────────────────────────────────────────────
// Các Page đang chọn ở trên cùng: mọi tab chạy theo danh sách này. App.page() = Page đầu tiên (cho thao tác cần 1 Page).
let selected = new Set();
// Nhớ lựa chọn ở cả localStorage và IndexedDB để khôi phục qua các phiên đăng nhập.
function parseSelectedPages(value) {
  try {
    const ids = typeof value === 'string' ? JSON.parse(value) : value;
    return Array.isArray(ids) ? [...new Set(ids.filter(id => typeof id === 'string' || typeof id === 'number').map(String))] : [];
  } catch { return []; }
}
async function restoreSelectedPages() {
  let ids = parseSelectedPages(local.get('selPages'));
  if (!ids.length) ids = parseSelectedPages(await DB.get('selectedPagesV1', []).catch(() => []));
  return ids.filter(id => App.pages.some(p => String(p.id) === id));
}
function rememberSelectedPages() {
  const ids = [...selected];
  local.set('selPages', JSON.stringify(ids));
  DB.set('selectedPagesV1', ids).catch(() => {});
}
App.selected = () => App.pages.filter(p => selected.has(p.id));
App.isSelected = id => selected.has(String(id));
App.page = () => App.selected()[0] || App.pages[0];
App.pageById = id => App.pages.find(p => p.id === String(id));
// Hạn mức Meta có hai tầng: cả ứng dụng (mã 4/17/613, x-app-usage) và từng Page (mã 32/800xx, x-business-use-case-usage).
// Page bị chặn chỉ khoá đúng Page đó; Page khác, đăng nhập và đăng bài vẫn chạy. Giữ trạng thái qua F5/tab mới.
App.graphTraffic = (() => {
  const key = () => 'graphTrafficV1:' + ($('appId')?.value?.trim() || App.DEFAULT_APP_ID);
  const read = () => { try { return JSON.parse(local.get(key()) || '{}'); } catch { return {}; } };
  const save = value => local.set(key(), JSON.stringify(value));
  const appCodes = new Set([4, 17, 613]);
  const pageCodes = new Set([32, 80001, 80002, 80004, 80005, 80006, 80008, 80014]);
  const rateCodes = new Set([...appCodes, ...pageCodes]);
  const SLOW_PERCENT = 75, PAUSE = 15 * 60e3;
  const clock = at => new Date(at).toLocaleTimeString('vi-VN', {hour:'2-digit',minute:'2-digit'});
  const message = at => 'Meta đang giới hạn yêu cầu của ứng dụng. Web đã tạm dừng gọi Facebook; bạn có thể thử lại sau ' + clock(at) + '. Thời điểm Meta mở lại có thể lâu hơn; không cần đăng nhập liên tục.';
  const pageMessage = (id, at) => 'Meta đang giới hạn Page ' + (App.pageById?.(id)?.name || id) + '. Tạm dừng gọi Facebook cho Page này đến ' + clock(at) + '; các Page khác vẫn dùng bình thường.';
  const pageOf = token => { const p = token && (App.pages || []).find(x => x.access_token === token); return p ? String(p.id) : ''; };
  const pages = s => (s.pages && typeof s.pages === 'object') ? s.pages : (s.pages = {});
  const percent = u => Math.max(...['call_count','total_cputime','total_time'].map(k => Number(u?.[k]) || 0));
  const until = () => Number(read().until) || 0;
  const pageUntil = id => id ? Number(read().pages?.[id]?.until) || 0 : 0;
  // Mức dùng cao: giãn việc chạy nền (quét hộp thư, avatar) để dành hạn mức cho thao tác người dùng.
  const slowUntil = id => { const s = read(); return Math.max(Number(s.slowUntil) || 0, id ? Number(s.pages?.[id]?.slowUntil) || 0 : 0); };
  // Meta trả 100/33 cho hồ sơ khách khi ứng dụng chưa có Business Asset User Profile Access (Advanced Access).
  // Từ 3 khách khác nhau của cùng Page bị từ chối mà không có khách nào thành công → ngừng hỏi ảnh Page đó 6 giờ.
  const DENY_IDS = 3, DENY_PAUSE = 6 * 3600e3;
  // VNPAGE Live + Business Asset User Profile Access: hạn mức theo từng Page rộng hơn nhiều, nên nới trần avatar/giờ (trước 40).
  const AVATAR_CALLS_HOUR = 200;
  const profileDeniedUntil = id => id ? Number(read().profileDenied?.[id]?.until) || 0 : 0;
  const deniedMessage = at => 'Meta chưa cấp quyền đọc hồ sơ khách (Business Asset User Profile Access) cho ứng dụng; tạm ngừng hỏi ảnh khách của Page này đến ' + clock(at) + '.';
  return {
    until, pageUntil, slowUntil, pageOf, profileDeniedUntil,
    noteProfileDenied(pageId, customerId) {
      if (!pageId || !customerId) return;
      const s = read(), now = Date.now(), all = (s.profileDenied && typeof s.profileDenied === 'object') ? s.profileDenied : (s.profileDenied = {});
      const row = all[pageId] ||= { ids: [] };
      if (Number(row.until) > now) return;
      row.ids = [...new Set([...(Array.isArray(row.ids) ? row.ids : []), String(customerId)])].slice(-10);
      if (row.ids.length >= DENY_IDS) { row.until = now + DENY_PAUSE; row.ids = []; }
      save(s);
    },
    noteProfileOk(pageId) { const s = read(); if (s.profileDenied?.[pageId]) { delete s.profileDenied[pageId]; save(s); } },
    blockedUntil(id) { return Math.max(until(), pageUntil(id)); },
    avatarUntil(id) { const s=read(), now=Date.now(), calls=(Array.isArray(s.avatarCalls)?s.avatarCalls:[]).filter(at=>Number.isFinite(at)&&at>now-3600e3);return Math.max(Number(s.until)||0,Number(s.avatarUntil)||0,calls.length>=AVATAR_CALLS_HOUR?calls[0]+3600e3:0,pageUntil(id),id?slowUntil(id):0,profileDeniedUntil(id)); },
    before(options = {}) {
      if (typeof options !== 'object') options = { background: options === true };
      const now=Date.now(), s=read(), id=options.pageId ? String(options.pageId) : '';
      if(Number(s.until)>now)throw Object.assign(Error(message(s.until)),{code:Number(s.code)||4,retryAt:s.until,rateLimited:true});
      const p = id && s.pages?.[id];
      if(p && Number(p.until)>now)throw Object.assign(Error(pageMessage(id,p.until)),{code:Number(p.code)||80001,retryAt:p.until,rateLimited:true,pageId:id});
      if(options.low){const at=slowUntil(id);if(at>now)throw Object.assign(Error('Đang giãn quét nền vì Page gần chạm hạn mức Meta.'),{code:'BACKGROUND_PAUSED',retryAt:at});}
      if(!options.background)return;
      const denied = profileDeniedUntil(id);
      if(denied>now)throw Object.assign(Error(deniedMessage(denied)),{code:'AVATAR_PERMISSION',retryAt:denied});
      const calls=(Array.isArray(s.avatarCalls)?s.avatarCalls:[]).filter(at=>Number.isFinite(at)&&at>now-3600e3);
      const retryAt=Math.max(Number(s.avatarUntil)||0,calls.length>=AVATAR_CALLS_HOUR?calls[0]+3600e3:0,id?slowUntil(id):0);
      if(retryAt>now)throw Object.assign(Error('Đang tạm nghỉ tải avatar để dành hạn mức cho đăng nhập, tin nhắn và đăng bài.'),{code:'AVATAR_BUDGET',retryAt});
      calls.push(now);save({...s,avatarCalls:calls});
    },
    observe(res, error, pageId = '') {
      const now=Date.now(), s=read(), code=Number(error?.code), id=pageId ? String(pageId) : '';
      let changed = false, regainAt = 0;
      // x-business-use-case-usage: {ID Page/doanh nghiệp: [{type, call_count, total_time, total_cputime, estimated_time_to_regain_access}]}
      try {
        const buc = JSON.parse(res.headers?.get?.('x-business-use-case-usage') || '{}');
        for (const [owner, rows] of Object.entries(buc || {})) for (const row of Array.isArray(rows) ? rows : []) {
          const target = /^\d+$/.test(owner) ? owner : id;
          if (!target) continue;
          const st = pages(s)[target] ||= {}, wait = Number(row?.estimated_time_to_regain_access) || 0;
          if (wait > 0) { st.until = Math.max(Number(st.until) || 0, now + wait * 60e3); if (target === id) regainAt = Math.max(regainAt, st.until); changed = true; }
          if (percent(row) >= SLOW_PERCENT) { st.slowUntil = Math.max(Number(st.slowUntil) || 0, now + PAUSE); changed = true; }
        }
      } catch {}
      if(rateCodes.has(code)||res.status===429){
        const raw=res.headers?.get?.('retry-after'), seconds=Number(raw), date=Date.parse(raw||'');
        const retry=raw?(Number.isFinite(seconds)?now+Math.max(0,seconds)*1000:date):0;
        const safeRetry=Number.isFinite(retry)?retry:0;
        if (pageCodes.has(code) && id) {
          const st = pages(s)[id] ||= {};
          st.until = Math.max(Number(st.until) || 0, regainAt || now + PAUSE, safeRetry); st.code = code; st.slowUntil = Math.max(Number(st.slowUntil) || 0, st.until + PAUSE);
          save(s);
          return Object.assign(Error(pageMessage(id, st.until)), { code, retryAt: st.until, rateLimited: true, pageId: id });
        }
        s.until=Math.max(Number(s.until)||0,now+PAUSE,safeRetry);s.code=rateCodes.has(code)?code:4;save(s);
        return Object.assign(Error(message(s.until)),{code:s.code,retryAt:s.until,rateLimited:true});
      }
      // Chỉ lưu mức sử dụng; không lưu header thô, token hoặc URL yêu cầu.
      try { const usage = JSON.parse(res.headers?.get?.('x-app-usage') || '{}');
        if (percent(usage) >= 80) { s.avatarUntil = Math.max(Number(s.avatarUntil) || 0, now + PAUSE); changed = true; }
        if (percent(usage) >= SLOW_PERCENT) { s.slowUntil = Math.max(Number(s.slowUntil) || 0, now + PAUSE); changed = true; }
      } catch {}
      try { const usage = JSON.parse(res.headers?.get?.('x-page-usage') || '{}');
        if (percent(usage) >= 80) { s.avatarUntil = Math.max(Number(s.avatarUntil) || 0, now + PAUSE); changed = true; }
        if (id && percent(usage) >= SLOW_PERCENT) { const st = pages(s)[id] ||= {}; st.slowUntil = Math.max(Number(st.slowUntil) || 0, now + PAUSE); changed = true; }
      } catch {}
      // Bỏ bản ghi Page đã hết hạn để localStorage không phình.
      for (const [pid, st] of Object.entries(s.pages || {})) if (Math.max(Number(st.until) || 0, Number(st.slowUntil) || 0) < now) { delete s.pages[pid]; changed = true; }
      if (changed) save(s);
      return null;
    }
  };
})();
async function api(path, params = {}, method = 'GET', token = App.page()?.access_token, options = {}) {
  const pageId = options.pageId ? String(options.pageId) : App.graphTraffic.pageOf(token);
  App.graphTraffic.before({ background: options.background === true, low: options.low === true, pageId });
  const url = new URL(path.startsWith('http') ? path : App.GRAPH + path);
  let body;
  const enc = v => typeof v === 'object' ? JSON.stringify(v) : String(v);
  if (params instanceof FormData) { body = params; body.set('access_token', token); }
  else if (method === 'GET' || method === 'DELETE') { for (const [k, v] of Object.entries(params)) url.searchParams.set(k, enc(v)); url.searchParams.set('access_token', token); }
  else { body = new URLSearchParams(); for (const [k, v] of Object.entries(params)) body.set(k, enc(v)); body.set('access_token', token); }
  const res = await fetch(url, { method, body, ...(options.signal?{signal:options.signal}:{}) });
  const json = await res.json().catch(() => ({ error: { message: `HTTP ${res.status}` } }));
  const limited=App.graphTraffic.observe(res,json.error,pageId);
  if(limited)throw limited;
  if (json.error) {
    // Token hết hạn (190): xin token mới ngầm rồi chạy lại đúng 1 lần với token mới của cùng tài khoản/Page.
    if (Number(json.error.code) === 190 && !options.retried && token) {
      let next = currentToken(token);
      if (next === token) { await App.refreshToken().catch(() => {}); next = currentToken(token); } // chưa có token mới cho token này → xin
      if (next === token) next = App.pages.find(p => String(p.id) === pageId)?.access_token;
      if (next && next !== token) return api(path, params, method, next, { ...options, retried: true });
    }
    throw Object.assign(new Error(json.error.error_user_msg || json.error.message), { code: json.error.code, sub: json.error.error_subcode });
  }
  if (method !== 'GET') try { App.onApi?.(url.pathname.replace(/^\/v[\d.]+/, ''), params, method, pageId); } catch {} // Nhật ký hoạt động
  return json;
}
// Token Facebook đăng nhập trong app chỉ sống ~1–2 giờ (lỗi "Session has expired"). Xin token mới bằng phiên Facebook sẵn có
// (app Windows: khung ẩn dùng phiên của cột Meta; web: Facebook SDK), cập nhật token của mọi Page tại chỗ.
// tokenAlias ghi token cũ → token mới, để lệnh đang chạy dở bằng token cũ đổi sang token mới mà không xin lại.
// Trả false nếu Facebook đòi đăng nhập lại (khi đó hiện nút Đăng nhập lại).
let tokenRefresh = null;
const tokenAlias = new Map();
const currentToken = t => { for (let i = 0; i < 20 && tokenAlias.has(t); i++) t = tokenAlias.get(t); return t; };
App.refreshToken = (opts = {}) => tokenRefresh ||= (async () => {
  let fresh = '';
  if (window.metaDesktop?.refreshLogin) fresh = (await window.metaDesktop.refreshLogin({ appId: local.get('appId') || App.DEFAULT_APP_ID, configId: App.CONFIG_ID }).catch(() => ({})))?.token || '';
  else if (window.FB) fresh = await new Promise(r => { try { FB.getLoginStatus(s => r(s.authResponse?.accessToken || ''), true); } catch { r(''); } });
  if (!fresh) { if (!opts.quiet) askRelogin(); return false; }
  local.set('fbTokLongUntil', 0);
  const pages = await apiPaged('/me/accounts', { fields: 'id,access_token', limit: 100 }, fresh, 3);
  const oldUser = App.userToken || local.get('fbTok'); // lúc mở app token đã lưu có thể đã hết hạn
  if (oldUser && oldUser !== fresh) tokenAlias.set(oldUser, fresh);
  for (const p of App.pages) { const n = pages.find(x => String(x.id) === String(p.id)); if (n?.access_token && n.access_token !== p.access_token) { tokenAlias.set(p.access_token, n.access_token); p.access_token = n.access_token; } }
  App.userToken = fresh; local.set('fbTok', fresh);
  App.longToken(fresh).catch(() => {}); // đổi luôn sang token 60 ngày nếu máy chủ hỗ trợ
  return true;
})().finally(() => { tokenRefresh = null; }); // lỗi dồn dập cùng lúc dùng chung một lần xin
// Token 60 ngày (máy chủ đổi giúp, cần FB_APP_SECRET): đổi xong thì token Page lấy từ đó không hết hạn → khỏi đăng nhập lại mỗi 1–2 giờ.
// Máy chủ chưa có lệnh này / lỗi → im lặng, dùng cách xin token ngắn hạn như cũ.
App.longToken = async (userToken = App.userToken) => {
  const sb = App.server?.sb; if (!sb || !userToken) return false;
  try {
    const { data, error } = await sb.functions.invoke('fb-admin', { body: { action: 'long_token', userToken } });
    if (error || !data?.token) return false;
    if (data.token !== App.userToken && App.userToken) tokenAlias.set(App.userToken, data.token);
    for (const p of App.pages || []) { const n = (data.pages || []).find(x => String(x.id) === String(p.id)); if (n?.access_token && n.access_token !== p.access_token) { tokenAlias.set(p.access_token, n.access_token); p.access_token = n.access_token; } }
    App.userToken = data.token; local.set('fbTok', data.token); local.set('fbTokLongUntil', Date.now() + data.expires_in * 1000);
    return true;
  } catch { return false; }
};
const longValid = () => (Number(local.get('fbTokLongUntil')) || 0) - Date.now() > 3 * 86400e3 && local.get('fbTok') === App.userToken;
function askRelogin() {
  if (document.getElementById('reloginBar')) return;
  const bar = h('div', { id: 'reloginBar', className: 'status err', style: 'position:fixed;left:50%;top:60px;transform:translateX(-50%);z-index:90;display:flex;gap:10px;align-items:center;box-shadow:0 8px 24px #0004' },
    'Phiên đăng nhập Facebook đã hết hạn.',
    h('button', { className: 'btn btn-primary btn-sm', textContent: 'Đăng nhập lại', onclick: () => {
      bar.remove();
      const appId = local.get('appId') || App.DEFAULT_APP_ID;
      if (window.metaDesktop?.loginFacebook) return window.metaDesktop.loginFacebook({ appId, configId: App.CONFIG_ID, browser: window.metaDesktop.canLoginBrowser && local.get('loginVia') !== 'app' }); // xong thì app tự tải lại với token mới
      try { FB.login(r => { if (r.authResponse) { tokenRefresh = null; App.refreshToken(); } }, { config_id: App.CONFIG_ID }); } catch {}
    } }),
    h('button', { className: 'btn btn-ghost btn-sm', textContent: '✕', 'aria-label': 'Đóng', onclick: () => bar.remove() }));
  document.body.append(bar);
}
async function guard(target, fn) {
  try { await fn(); } catch (e) { target.replaceChildren(h('div', { className: 'status err', textContent: e.message })); }
}
// Đọc hết các trang kết quả (tối đa maxPages lần gọi).
async function apiPaged(path, params, token, maxPages = 5) {
  let res = await api(path, params, 'GET', token), out = [...(res.data || [])];
  for (let i = 1; i < maxPages && res.paging?.next; i++) { res = await api(res.paging.next, {}, 'GET', token); out.push(...(res.data || [])); }
  return out;
}

// ── Tin nhắn & biến mẫu ────────────────────────────────────
App.crmKey = (pageId, name) => `${pageId || ''}|${norm(name)}`;
// Giống resolveVariables của tiện ích: {tên_khách}, {tên}, {họ}, {tên_page}… lấy theo khách đang mở + biến mặc định.
App.resolveVars = (text, { name = '', pageName = '' } = {}, vars = App.templateVars || {}) => {
  const parts = name.trim().split(/\s+/).filter(Boolean);
  const first = parts.at(-1) || '', last = parts.length > 1 ? parts[0] : '';
  const map = {
    '{tên_khách}': name || vars.name || 'bạn', '{full_name}': name || vars.name || 'bạn', '{tên}': first || vars.name || 'bạn', '{first_name}': first || vars.name || 'bạn',
    '{họ}': last, '{last_name}': last, '{danh_xưng}': 'Anh/Chị', '{gender}': 'Anh/Chị', '{tên_page}': pageName || vars.pageName || 'Shop', '{page_name}': pageName || vars.pageName || 'Shop',
    '{sản_phẩm}': vars.product, '{giá}': vars.price, '{sdt}': vars.phone, '{địa_chỉ}': vars.address, '{hotline}': vars.hotline,
    '{đơn_vị_ship}': vars.shipper, '{mã_vận_đơn}': vars.trackingCode, '{link_tra_cứu}': vars.trackingLink
  };
  let out = String(text || '');
  for (const [k, v] of Object.entries(map)) if (v != null && v !== '') out = out.replaceAll(k, v);
  return out;
};
// Gửi chữ rồi ảnh (nếu có) vào hội thoại Messenger. Ngoài 24 giờ kể từ tin cuối của khách, Meta từ chối tin thường.
// Hội thoại do app khác (chatbot cũ: Fchat, AhaChat, ManyChat…) giữ quyền: giành lại quyền rồi gửi lại một lần.
// opts.humanAgent: tin do người gõ tay ở Hộp thư. Quá 24 giờ nhưng chưa quá 7 ngày thì gửi lại kèm thẻ HUMAN_AGENT
// (Meta chỉ cho tin trả lời của nhân viên thật, không cho tin tự động/hàng loạt/quảng cáo; app cần quyền Human Agent được duyệt).
const MSG_DAY = 864e5;
App.humanAgent = {
  // Meta KHÔNG duyệt Human Agent cho VNPAGE (14/12/2026): mặc định không gắn thẻ, quá 24 giờ thì trả lời trong Business Suite.
  // Chỉ thử thẻ khi bạn bấm "Thử lại" (đã được duyệt lại); Meta từ chối lần nữa thì tắt lại.
  KEY: 'humanAgentOkV1',
  denied: () => local.get('humanAgentOkV1') !== '1',
  markDenied: () => local.set('humanAgentOkV1', '0'),
  reset: () => local.set('humanAgentOkV1', '1'),
  // Trạng thái khung nhắn theo giờ tin cuối của khách: open (<24h), human (24h–7 ngày), closed (>7 ngày), unknown.
  windowOf: lastCustomerAt => !lastCustomerAt ? 'unknown' : Date.now() - lastCustomerAt < MSG_DAY ? 'open' : Date.now() - lastCustomerAt < 7 * MSG_DAY ? 'human' : 'closed',
  NEED: 'Đã quá 24 giờ. Muốn trả lời tới 7 ngày, ứng dụng cần quyền "Human Agent" được Meta duyệt (App Review › Human Agent). Trong lúc chờ, trả lời khách trong Hộp thư Meta Business Suite (cho nhân viên trả lời tới 7 ngày).',
  CLOSED: 'Đã quá 7 ngày kể từ tin cuối của khách: Meta không cho Page trả lời nữa, kể cả kèm thẻ. Cách còn lại: chờ khách nhắn lại, chạy quảng cáo tới người từng nhắn Page, hoặc dùng Marketing Messages (khách phải đồng ý nhận tin, có tính phí).'
};
App.businessInboxUrl = (pageId, psid) => `https://business.facebook.com/latest/inbox/all?asset_id=${encodeURIComponent(String(pageId || ''))}${psid ? `&selected_item_id=${encodeURIComponent(String(psid))}` : ''}`;
const outsideWindow = e => Number(e.sub) === 2018278 || (Number(e.code) === 10 && /window|24/i.test(String(e.message)));
const tagRefused = e => [3, 10, 200, 230].includes(Number(e.code)) || (Number(e.code) === 100 && /tag|human/i.test(String(e.message))) || outsideWindow(e);
App.sendMessage = async (page, psid, text, imageData, opts = {}) => {
  try { return await sendOwned(page, psid, text, imageData, ''); } catch (e) {
    if (!opts.humanAgent || e.partialTextSent || !outsideWindow(e)) throw e;
    const win = App.humanAgent.windowOf(opts.lastCustomerAt);
    if (win === 'closed') throw Object.assign(new Error(App.humanAgent.CLOSED), { code: e.code, sub: e.sub, window: 'closed' });
    if (App.humanAgent.denied()) throw Object.assign(new Error(App.humanAgent.NEED), { code: e.code, sub: e.sub, window: 'human' });
    try { await sendOwned(page, psid, text, imageData, 'HUMAN_AGENT'); return { humanAgent: true }; }
    catch (e2) {
      if (e2.partialTextSent || !tagRefused(e2)) throw e2;
      App.humanAgent.markDenied();
      throw Object.assign(new Error(App.humanAgent.NEED), { code: e2.code, sub: e2.sub, window: 'human' });
    }
  }
};
async function sendOwned(page, psid, text, imageData, tag) {
  try { return await sendRaw(page, psid, text, imageData, tag); } catch (e) {
    if (e.sub !== 2018300 || e.partialTextSent) throw e;
    try { await api(`/${page.id}/take_thread_control`, { recipient: { id: psid }, metadata: 'mabot' }, 'POST', page.access_token); }
    catch { throw Object.assign(new Error('Hội thoại này đang do một ứng dụng chatbot khác giữ (Fchat, AhaChat, ManyChat…). Vào Cài đặt Page › Nhắn tin nâng cao / Định tuyến cuộc trò chuyện, đặt ứng dụng này làm ứng dụng chính hoặc gỡ ứng dụng kia.'), { code: e.code, sub: e.sub }); }
    // Hội thoại do AI của Meta / app khác giữ: có lúc Meta vẫn giao tin dù báo lỗi → xem tin đã tới chưa rồi mới gửi lại (tránh gửi 2 lần).
    if (text && !imageData && await alreadySent(page, psid, text)) return;
    return sendRaw(page, psid, text, imageData, tag);
  }
}
async function alreadySent(page, psid, text) {
  try {
    const r = await api(`/${page.id}/conversations`, { user_id: psid, fields: 'messages.limit(5){message,from,created_time}' }, 'GET', page.access_token);
    const msgs = r.data?.[0]?.messages?.data || [];
    return msgs.some(m => String(m.from?.id) === String(page.id) && String(m.message || '').trim() === String(text).trim() && Date.now() - new Date(m.created_time) < 120e3);
  } catch { return false; }
}
// Messenger từ chối tin quá 2000 ký tự: cắt ở chỗ xuống dòng / khoảng trắng rồi gửi nhiều tin (giống splitText của máy chủ).
App.splitText = (text, max = 2000) => {
  const out = []; let rest = String(text || '');
  while (rest.length > max) {
    let cut = rest.lastIndexOf('\n', max); if (cut < max / 2) cut = rest.lastIndexOf(' ', max); if (cut < max / 2) cut = max;
    if (/[\uD800-\uDBFF]/.test(rest[cut - 1])) cut--;
    out.push(rest.slice(0, cut).trimEnd()); rest = rest.slice(cut).replace(/^[ \n]+/, '');
  }
  if (rest.trim()) out.push(rest);
  return out;
};
// Tin thử: máy chủ bỏ qua tin có dấu này, bot không im lặng với bạn.
App.sendTest = (page, psid, text, imageData) => sendRaw(page, psid, text, imageData, '', { metadata: 'mabot' });
async function sendRaw(page, psid, text, imageData, tag = '', extra = {}) {
  const type = tag ? { messaging_type: 'MESSAGE_TAG', tag } : { messaging_type: 'RESPONSE' };
  const parts = App.splitText(text);
  for (const [i, part] of parts.entries()) {
    try { await api(`/${page.id}/messages`, { recipient: { id: psid }, ...type, message: { text: part, ...extra } }, 'POST', page.access_token); }
    // unsentText: phần khách chưa nhận, để ô nhập chỉ giữ phần này (gửi lại không lặp phần đầu).
    catch (e) { if (i) Object.assign(e, { partialTextSent: true, unsentText: parts.slice(i).join('\n') }); throw e; }
  }
  if (imageData) {
    const blob = await (await fetch(imageData)).blob();
    const form = new FormData();
    form.append('recipient', JSON.stringify({ id: psid }));
    form.append('messaging_type', type.messaging_type);
    if (tag) form.append('tag', tag);
    form.append('message', JSON.stringify({ attachment: { type: 'image', payload: { is_reusable: false } }, ...extra }));
    form.append('filedata', blob, `anh.${(blob.type.split('/')[1] || 'png').replace('jpeg', 'jpg')}`);
    try { await api(`/${page.id}/messages`, form, 'POST', page.access_token); }
    catch (e) { if (text) e.partialTextSent = true; throw e; }
  }
}
App.recordTemplateUse = async (tpl, customerKey) => {
  const stats = await DB.get('templateStatsV1', {});
  const s = stats[tpl.id] ||= { title: tpl.title, sent: 0, customers: [], lastAt: 0 };
  s.title = tpl.title; s.sent++; s.lastAt = Date.now();
  if (customerKey && !s.customers.includes(customerKey)) s.customers.push(customerKey);
  await DB.set('templateStatsV1', stats);
};
// Nút "Gửi tin nhắn": bài chữ gắn nút Messenger thật (call_to_action MESSAGE_PAGE). Bài có ảnh: Facebook bỏ mất ảnh khi
// gắn nút qua API, nên thay bằng link m.me ở cuối nội dung (khách bấm vẫn mở Messenger của Page).
App.messengerLink = page => `https://m.me/${encodeURIComponent(String(page.id))}`;
App.withMessengerLine = (page, text) => { const link = App.messengerLink(page); return App.withZaloLine(String(text || '').includes(link.replace('https://', '')) ? String(text || '') : `${String(text || '').trimEnd()}${text ? '\n\n' : ''}💬 Nhắn tin cho Page: ${link}`); };
// Số Zalo ghi ở cuối mọi bài đăng ('' = không ghi), mỗi máy nhớ riêng; giống withZaloLine bên app Android.
App.zaloPhone = () => local.get('postZaloPhone') ?? '0899779488';
// link = false: chỉ ghi số (Instagram không bấm được link trong bài).
App.withZaloLine = (text, link = true) => { const p = App.zaloPhone(), t = String(text || '').trimEnd(); if (!p || t.includes(link ? 'zalo.me/' + p : p)) return String(text || '');
  return `${t}${!t ? '' : /https:\/\/m\.me\/\S+$/.test(t) ? '\n' : '\n\n'}📱 Zalo: ${link ? 'https://zalo.me/' : ''}${p}`; };
// '' = để trống, null = sai số.
App.cleanZaloPhone = s => { const d = String(s || '').replace(/[\s.\-()+]/g, '').replace(/^84/, '0'); return !d ? '' : /^0\d{9}$/.test(d) ? d : null; };
// Ô sửa số Zalo, dùng ở trình soạn bài, Đăng 3 nền tảng và Cài đặt.
App.zaloField = onchange => h('label', { className: 'row', style: 'gap:8px;margin:6px 0' }, 'Link Zalo ở cuối mọi bài:',
  h('input', { type: 'tel', className: 'zalo-phone', style: 'width:150px', value: App.zaloPhone(), placeholder: 'Để trống = tắt', 'aria-label': 'Số Zalo ở cuối bài', onchange: e => {
    const p = App.cleanZaloPhone(e.target.value); if (p === null) { e.target.value = App.zaloPhone(); return toast('Số Zalo gồm 10 số, bắt đầu bằng 0. Chưa lưu.', 5000); }
    local.set('postZaloPhone', p); document.querySelectorAll('.zalo-phone').forEach(x => { x.value = p; }); toast(p ? 'Đã lưu số Zalo ' + p : 'Đã tắt dòng Zalo.'); onchange?.(); } }));
// Bài có ảnh + nút "Gửi tin nhắn" thật: Graph API đăng bài thường xoá ảnh khi gắn nút, nên làm như Business Suite:
// tạo mẫu quảng cáo (không chạy quảng cáo, không tốn tiền) → Facebook sinh một bài ẩn của Page có ảnh + nút →
// đăng bài ẩn đó lên Page (ngay, hoặc máy chủ bot đăng đúng giờ hẹn). Cần quyền ads_management và một tài khoản quảng cáo.
App.adAccount = async () => {
  const saved = (await DB.get('settings', {})).adAccountId;
  if (saved) return saved;
  const list = (await api('/me/adaccounts', { fields: 'id,name,account_status', limit: 50 }, 'GET', App.userToken)).data || [];
  const acc = list.find(a => a.account_status === 1) || list[0];
  if (!acc) throw Error('Tài khoản Facebook này chưa có tài khoản quảng cáo. Tạo một tài khoản ở business.facebook.com (không cần nạp tiền) để gắn nút Gửi tin nhắn vào bài có ảnh.');
  return acc.id;
};
// App Windows: điền sẵn trình soạn bài Business Suite (ảnh + nội dung) ở cột bên; bạn bật "Gửi tin nhắn", chọn giờ và bấm Đăng.
// Không cần tài khoản quảng cáo. Chờ tới khi bạn đăng xong (trang rời trình soạn) rồi mới sang bài tiếp theo.
// Thanh tiến trình trên đầu nội dung: mọi việc chạy hàng loạt ghim ở đây, chuyển tab nào cũng thấy, giữ tới khi bấm ✕ (✕ chỉ ẩn thanh, việc vẫn chạy).
// key trùng = lần chạy mới thay thanh cũ. open: bấm vào thanh (mặc định quay lại tab đã bấm chạy); gán lại t.open được. stop: hiện nút Dừng.
App.task = (key, title, total, { open, stop } = {}) => {
  let dock = $('taskDock');
  if (!dock) {
    $('main').prepend(dock = h('div', { id: 'taskDock', className: 'task-dock', role: 'region', 'aria-label': 'Tiến trình đang chạy' }));
    new ResizeObserver(() => document.documentElement.style.setProperty('--task-dock-h', dock.offsetHeight + 'px')).observe(dock);
  }
  const from = App.current(), n = { ok: 0, fail: 0, skip: 0 }; let ended = false, text = 'Đang chạy…'; const t0 = Date.now();
  const ico = h('span', { className: 'task-ico' }), sum = h('span', { className: 'task-sum' }), note = h('span', { className: 'task-note' }), fill = h('span');
  const stopBtn = stop ? h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: 'Dừng', onclick: () => { stopBtn.disabled = true; stop(); } }) : null;
  const el = h('div', { className: 'task-row', dataset: { task: key } },
    h('button', { type: 'button', className: 'task-main', title: 'Bấm để xem chi tiết', onclick: () => t.open() }, ico, h('b', { textContent: title }), sum, note),
    stopBtn, h('button', { type: 'button', className: 'icon-btn task-x', title: 'Đóng thanh này (việc đang chạy vẫn chạy tiếp)', 'aria-label': 'Đóng thanh tiến trình', textContent: '✕', onclick: () => el.remove() }),
    h('div', { className: 'svc-prog-bar' }, fill));
  const paint = () => { const done = n.ok + n.fail + n.skip;
    el.dataset.state = !ended ? 'run' : n.fail || done < total ? 'warn' : 'ok';
    ico.textContent = { run: '⏳', warn: '⚠', ok: '✓' }[el.dataset.state];
    const left = ended || !done ? 0 : Math.round((Date.now() - t0) / done * (total - done) / 60e3); // ước theo tốc độ từ đầu, từ 1 phút mới hiện
    sum.textContent = `${done}/${total}` + (n.ok ? ` · ✓ ${n.ok}` : '') + (n.fail ? ` · ✗ ${n.fail} lỗi` : '') + (n.skip ? ` · bỏ qua ${n.skip}` : '') + (left > 0 ? ` · còn ~${left} phút` : '');
    note.textContent = note.title = text; fill.style.width = `${total ? Math.round(done / total * 100) : 0}%`; };
  const t = { open: open || (() => App.show(from)),
    say(s) { text = s; paint(); },
    step(state, s) { n[state]++; if (s) text = s; paint(); }, // state: ok | fail | skip
    end(s) { if (ended) return; ended = true; stopBtn?.remove(); text = s || (n.ok + n.fail + n.skip < total ? 'Đã dừng giữa chừng' : 'Đã xong'); paint(); } };
  dock.querySelector(`[data-task="${CSS.escape(key)}"]`)?.remove(); dock.append(el); paint();
  return t;
};
// Thanh tiến độ đăng qua Business Suite (góc dưới phải): từng bước ✓ / đang làm / ✗, app Windows báo về qua App.composeProgress.
// Bảng tiến độ góc dưới phải: phần "lượt nhiều bài" (#cpBatch) + phần các bước của bài đang đăng qua Business Suite (#cpSteps).
const ICON = { wait: '○', run: '⏳', ok: '✓', fail: '✗', manual: '✋' }, TONE = { ok: 'var(--green,#059669)', fail: 'var(--red,#DC2626)', manual: 'var(--amber,#D97706)', run: 'var(--brand,#6D28D9)' };
const progressBox = () => {
  let box = $('composeProgress');
  if (!box) {
    box = h('div', { id: 'composeProgress', className: 'cp-box', role: 'status', 'aria-live': 'polite' },
      h('div', { className: 'cp-head' }, h('span', { className: 'cp-head-ico', textContent: '📅' }), h('strong', { id: 'cpTitle' }),
        h('button', { type: 'button', className: 'icon-btn cp-x', 'aria-label': 'Ẩn bảng tiến độ', textContent: '✕', onclick: () => { box.hidden = true; } })),
      h('div', { id: 'cpBatch' }), h('div', { id: 'cpSteps' }));
    document.body.append(box);
  }
  if (!box._batch) box.hidden = false; // đang chạy cả lượt mà đã ẩn thì không tự bật lại (thanh trên đầu vẫn chạy)
  return box;
};
const bar = (id, pct, color) => h('div', { className: 'cp-track' }, h('div', { id, className: 'cp-fill', style: `width:${pct}%;${color ? 'background:' + color : ''}` }));
const BADGE = { wait: 'Chờ', run: 'Đang đăng', ok: 'Đã hẹn', fail: 'Lỗi', manual: 'Làm tay' };
const paintRow = (li, state, note) => {
  const icon = li.querySelector('.cp-icon'); icon.textContent = ICON[state] || '○';
  li.dataset.state = state;
  const b = li.querySelector('.cp-badge'); if (b) b.textContent = BADGE[state] || '';
  if (note != null) li.querySelector('.cp-note').textContent = note;
};
const row = (attrs, label) => h('li', { ...attrs, className: 'cpg-step' },
  h('span', { className: 'cp-icon', textContent: '○' }), h('span', { className: 'cpg-step-txt' }, label, h('span', { className: 'cp-note' })));
// Một bài trong lượt: logo Page + tên Page + giờ hẹn + nhãn trạng thái.
const postRow = it => { const pg = it.page || {}, d = it.at ? new Date(it.at) : null;
  return h('li', { className: 'cp-post', dataset: { item: it.id, state: 'wait' } },
    App.avatar(pg.name || it.label, App.pageAvatarUrl(pg), 32),
    h('div', { className: 'cp-post-main' }, h('b', { className: 'cp-post-name', textContent: pg.name || it.label, title: pg.name || it.label }),
      h('span', { className: 'cp-post-time', textContent: d ? `🕒 ${d.toLocaleTimeString('vi-VN', { hour: '2-digit', minute: '2-digit' })} · ${d.toLocaleDateString('vi-VN', { weekday: 'short', day: '2-digit', month: '2-digit' })}` : 'Chưa có giờ' }),
      h('span', { className: 'cp-note' })),
    h('span', { className: 'cp-badge' }, h('span', { className: 'cp-icon', textContent: '○' }), h('span', { className: 'cp-badge-txt', textContent: BADGE.wait }))); };

// Lượt lên lịch nhiều bài: tổng tiến độ + danh sách từng bài (chờ / đang làm / xong / lỗi).
App.batchProgress = {
  start(items) {
    const box = progressBox();
    $('cpTitle').textContent = `Lên lịch ${items.length} bài`;
    $('cpSteps').replaceChildren();
    $('cpBatch').replaceChildren(h('div', { className: 'cp-sum' }, h('span', { id: 'cpBatchSum' }), h('span', { id: 'cpBatchPct', className: 'cp-pct' })), bar('cpBatchBar', 0),
      h('ol', { id: 'cpBatchList', className: 'cp-posts' }, ...items.map(postRow)));
    box._batch = items.length; box.hidden = false; this.sum();
    this.task = App.task('schedule', `📅 Lên lịch ${items.length} bài`, items.length, { open: () => { App.show('planner'); box.hidden = false; } });
  },
  set(id, state, note = '') {
    const li = $('cpBatchList')?.querySelector(`[data-item="${CSS.escape(String(id))}"]`); if (!li) return;
    li.dataset.state = state; li.querySelector('.cp-icon').textContent = ICON[state] || '○'; li.querySelector('.cp-badge-txt').textContent = BADGE[state] || '';
    li.querySelector('.cp-note').textContent = note;
    const name = li.querySelector('.cp-post-name').textContent;
    if (state === 'run') { li.scrollIntoView({ block: 'nearest' }); this.task.say(`Đang lên lịch: ${name}`); } else this.task.step(state, note ? `${name}: ${note}` : name);
    this.sum();
  },
  sum() {
    const all = [...($('cpBatchList')?.children || [])], n = s => all.filter(li => li.dataset.state === s).length, done = n('ok') + n('fail');
    $('cpBatchSum').textContent = `Đã xong ${done}/${all.length}` + (n('ok') ? ` · ✓ ${n('ok')} đã hẹn` : '') + (n('fail') ? ` · ✗ ${n('fail')} lỗi` : '');
    const pct = all.length ? Math.round(done / all.length * 100) : 0; $('cpBatchPct').textContent = pct + '%';
    $('cpBatchBar').style.width = `${pct}%`;
    $('cpBatchBar').style.background = n('fail') ? 'var(--amber,#D97706)' : done === all.length ? 'var(--green,#059669)' : '';
  },
  end() { this.task?.end(); const box = $('composeProgress'); if (!box) return; box._batch = 0; $('cpSteps').replaceChildren(); $('cpTitle').textContent += ' · xong'; },
};
// Các bước của một bài đăng qua facebook.com / Business Suite (nằm dưới danh sách lượt nếu đang đăng nhiều bài).
App.composeSteps = (page, { image, text, when, messageButton = true, route = 'web' }) => {
  const steps = route === 'graph' ? [['perm', 'Kiểm tra quyền quảng cáo (ads_management)'], ['ad', 'Chọn tài khoản quảng cáo'], ['image', 'Tải ảnh lên'],
    ['creative', 'Tạo bài có nút Gửi tin nhắn'], ['story', 'Chờ Facebook tạo xong bài'], ['publish', when ? `Hẹn ${fmtTime(when * 1000)} trên máy chủ bot` : 'Đăng lên Page']]
    : [['open', route === 'web' ? 'Mở facebook.com › Tạo bài viết (với tư cách Page)' : 'Mở trình soạn Business Suite'], text && ['text', 'Điền nội dung'], image && ['image', 'Đưa ảnh vào bài'],
    messageButton && ['button', route === 'web' ? 'Bật Nhận tin nhắn (nút Gửi tin nhắn)' : 'Chọn Nút › Gửi tin nhắn'], when && ['schedule', `Lên lịch ${fmtTime(when * 1000)}`], ['publish', when ? 'Bấm Lên lịch' : 'Bấm Đăng']].filter(Boolean);
  const box = progressBox();
  if (!box._batch) { $('cpTitle').textContent = when ? 'Hẹn giờ đăng bài' : 'Đăng bài'; $('cpBatch').replaceChildren(); }
  $('cpSteps').replaceChildren(h('div', { className: 'cp-now' },
    h('div', { className: 'cp-now-head' }, App.avatar(page.name, App.pageAvatarUrl(page), 22),
      h('span', { className: 'cp-now-txt' }, h('small', { id: 'cpRoute', textContent: box._batch ? 'Bài đang đăng' : route === 'graph' ? 'Qua Graph API (VNPAGE)' : route === 'web' ? 'Qua facebook.com' : 'Qua Business Suite' }), h('b', { textContent: page.name, title: page.name }))),
    bar('cpBar', 0),
    h('ol', { id: 'cpList', className: 'cp-steps' }, ...steps.map(([id, label]) => row({ dataset: { step: id, state: 'wait' } }, label)))));
};
App.composeProgress = ({ id, state, note = '', route = '' }) => {
  const box = $('composeProgress'); if (!box || !$('cpList')) return;
  // facebook.com chưa được → chuyển sang Business Suite: đổi tên bước mở trình soạn.
  if (route === 'bs') { const li = box.querySelector('#cpList [data-step="open"]'), t = li?.querySelector('.cpg-step-txt'); if (t?.firstChild?.nodeType === 3) t.firstChild.textContent = 'Mở trình soạn Business Suite (facebook.com chưa được)';
    if ($('cpRoute') && !box._batch) $('cpRoute').textContent = 'Qua Business Suite'; }
  if (state === 'reset') { box.querySelectorAll('#cpList [data-step]').forEach(li => paintRow(li, 'wait', '')); $('cpBar').style.width = '0'; return; }
  const li = box.querySelector(`#cpList [data-step="${id}"]`); if (!li) return;
  paintRow(li, state, state === 'fail' && !note ? 'Chưa làm được: mở cột Meta để làm tay' : note);
  const all = [...box.querySelectorAll('#cpList [data-step]')];
  $('cpBar').style.width = `${Math.round(all.filter(x => x.dataset.state === 'ok').length / all.length * 100)}%`;
  if (id === 'publish' && state === 'ok') { $('cpBar').style.background = 'var(--green,#059669)'; }
};
// Đăng / lên lịch qua giao diện facebook.com (app Windows): ưu tiên www.facebook.com/post/create với tư cách Page,
// chưa được thì Business Suite. opts.fallback: 'manual' = mở cột Meta để bạn làm tay; 'api' = báo notPosted để đăng bằng Graph API.
App.composeOnFacebook = async (page, text, imageData, when = 0, { messageButton = true, fallback = 'manual', via = '' } = {}) => {
  const image = !imageData ? '' : imageData instanceof Blob ? await new Promise((ok, bad) => { const r = new FileReader(); r.onload = () => ok(r.result); r.onerror = bad; r.readAsDataURL(imageData); }) : String(imageData);
  toast(`Đang ${when ? 'lên lịch' : 'đăng'} ngầm bài cho ${page.name} qua facebook.com…`, 8000);
  App.composeSteps(page, { image, text, when, messageButton, route: via === 'bs' ? 'bs' : 'web' });
  const args = { pageId: String(page.id), pageName: page.name || '', text: text || '', image, when, messageButton: !!messageButton, fallback, via };
  let r = await globalThis.metaDesktop.composePost(args);
  if (r.notPosted) { const e = Error(r.error || 'Chưa đăng được qua facebook.com.'); e.notPosted = true; throw e; }
  if (r.uncertain) {
    // Đã bấm Lên lịch/Đăng ngầm nhưng Business Suite không báo rõ: tra lịch thật trên Meta (≈1 phút) trước khi mở cột Meta, tránh đăng trùng.
    const key = t => String(t || '').normalize('NFC').toLowerCase().replace(/https?:\/\/\S+/g, '').replace(/\s+/g, ' ').trim().slice(0, 160);
    const want = key(text);
    let apiOk = false;
    for (let i = 0; i < 6; i++) {
      await new Promise(ok => setTimeout(ok, i ? 10000 : 4000));
      const path = when ? `/${page.id}/scheduled_posts` : `/${page.id}/published_posts`;
      // Lỗi tra cứu (vd phiên Facebook của trang web hết hạn) KHÔNG có nghĩa là bài chưa lên lịch.
      const res = await api(path, { fields: 'id,message', limit: 100 }, 'GET', page.access_token).then(x => (apiOk = true, x)).catch(() => null);
      const list = res?.data || [];
      const hit = want && list.find(p => key(p.message) === want || (want.length > 30 && key(p.message).startsWith(want.slice(0, 60))));
      if (hit) { App.composeProgress?.({ id: 'publish', state: 'ok' }); return { id: hit.id, post_id: hit.id, viaBusinessSuite: true }; }
      if (!res && i >= 1) break;
    }
    // Không tra được (cả trong Business Suite lẫn qua Facebook): không mở trình soạn mới — dễ lên lịch trùng 2 bài.
    if (!apiOk || r.verify === 'unknown') {
      App.composeProgress?.({ id: 'publish', state: 'fail', note: 'Đã bấm Lên lịch nhưng chưa xác nhận được — xem mục Bài đã lên lịch trong Business Suite' });
      throw Error(`Đã bấm ${when ? 'Lên lịch' : 'Đăng'} ngầm nhưng chưa xác nhận được trên Meta${!apiOk ? ' (phiên Facebook của app đã hết hạn — bấm Đăng nhập lại)' : ''}. Xem mục "Bài đã lên lịch" trong Business Suite trước khi làm lại, tránh trùng bài.`);
    }
    toast('Chưa thấy bài trên Meta: mở cột Meta để bạn kiểm tra rồi bấm.', 8000);
    r = await globalThis.metaDesktop.composePost({ ...args, visibleOnly: true });
  }
  if (r.error === 'login') throw Error('Đăng nhập Facebook / Business Suite ở cột Hộp thư Meta trước.');
  if (r.error) throw Error(r.error);
  if (!r.done) throw Error('Chưa đăng trong Business Suite (đóng trình soạn hoặc quá 15 phút).');
  return { id: '', post_id: '', viaBusinessSuite: true, viaWeb: r.via === 'web' };
};
App.composeInBusinessSuite = (page, text, imageData, when = 0) => App.composeOnFacebook(page, text, imageData, when, { messageButton: true, fallback: 'manual' });
// Cách đăng bài: 'api' (mặc định: Graph API qua app VNPAGE, bài công khai vì app đã Live) hoặc 'web' (giao diện facebook.com trong app Windows).
// Khoá mới 'postViaV2' để mọi máy quay về Graph API một lần, kể cả máy đã lưu 'web' lúc app chưa Live.
App.postVia = () => local.get('postViaV2') === 'web' ? 'web' : 'api';
App.setPostVia = v => local.set('postViaV2', v === 'web' ? 'web' : 'api');
// VNPAGE vừa Live: xoá một lần ghi nhớ "Meta từ chối ảnh khách" từ lúc app còn ở chế độ phát triển để thử lại ngay.
if (local.get('vnpageLiveV1') !== '1') {
  try { for (const k of Object.keys(localStorage)) if (k.startsWith('graphTrafficV1:')) try { const s = JSON.parse(localStorage.getItem(k) || '{}'); delete s.profileDenied; localStorage.setItem(k, JSON.stringify(s)); } catch {} } catch {}
  local.set('vnpageLiveV1', '1');
}
App.publishWithMessengerButton = async (page, text, imageData, when = 0) => {
  // Bảng tiến độ góc dưới phải: từng bước ✓ / ⏳ / ✗ như khi đăng qua facebook.com.
  App.composeSteps(page, { when, route: 'graph' });
  let cur = 'perm';
  const go = id => { App.composeProgress({ id: cur, state: 'ok' }); cur = id; App.composeProgress({ id, state: 'run' }); };
  App.composeProgress({ id: 'perm', state: 'run' });
  try { return await graphMessengerPost(page, text, imageData, when, go); }
  catch (e) { App.composeProgress({ id: cur, state: 'fail', note: e.message }); throw e; }
};
async function graphMessengerPost(page, text, imageData, when, go) {
  if (!App.userToken) throw Error('Đăng nhập Facebook lại để đăng bài có nút Gửi tin nhắn.');
  if (when && !App.server?.user) throw Error('Bài có ảnh + nút Gửi tin nhắn được máy chủ bot đăng đúng giờ: đăng nhập máy chủ ở Quản lý › Cài đặt trước.');
  // Bài ảnh + nút tạo qua tài khoản quảng cáo: token phải có ads_management, thiếu thì Meta chỉ báo "(#100) Unsupported get request".
  App._adsPerm ||= {};
  if (App._adsPerm[App.userToken] === undefined) App._adsPerm[App.userToken] = await api('/me/permissions', {}, 'GET', App.userToken)
    .then(r => (r.data || []).some(p => p.permission === 'ads_management' && p.status === 'granted')).catch(() => true);
  if (!App._adsPerm[App.userToken]) throw Error('phiên đăng nhập chưa có quyền ads_management — thêm quyền này vào cấu hình đăng nhập của VNPAGE rồi đăng nhập Facebook lại');
  go('ad'); const act = await App.adAccount();
  go('image');
  const image = imageData instanceof Blob ? imageData : await (await fetch(imageData)).blob();
  if (!image.size || !/^image\//.test(image.type)) throw Error('Không đọc được ảnh bài viết. Chưa gửi bài lên Facebook.');
  const form = new FormData(); form.append('filename', image, 'bai-viet.' + (image.type.split('/')[1] || 'jpg'));
  const hash = Object.values((await api(`/${act}/adimages`, form, 'POST', App.userToken)).images || {})[0]?.hash;
  if (!hash) throw Error('Facebook chưa nhận ảnh cho bài có nút Gửi tin nhắn.');
  go('creative');
  const creative = await api(`/${act}/adcreatives`, { name: `Meta Assistant ${new Date().toISOString()}`, object_story_spec: { page_id: String(page.id), link_data: {
    image_hash: hash, link: 'https://fb.com/messenger_doc/', message: text || '', call_to_action: { type: 'MESSAGE_PAGE', value: { app_destination: 'MESSENGER' } } } } }, 'POST', App.userToken);
  go('story'); let story = '';
  // Meta thường mất 10–60 giây mới tạo xong bài từ mẫu quảng cáo: chờ tối đa ~90 giây.
  for (let i = 0; i < 30 && !story; i++) {
    if (i) await new Promise(r => setTimeout(r, 3000));
    if (i) App.composeProgress({ id: 'story', state: 'run', note: `đã chờ ${i * 3} giây (tối đa 90)` });
    story = (await api(`/${creative.id}`, { fields: 'effective_object_story_id' }, 'GET', App.userToken)).effective_object_story_id || '';
  }
  if (!story) throw Error('Facebook chưa tạo xong bài có nút Gửi tin nhắn. Thử lại sau ít phút.');
  go('publish');
  try {
    if (!when) await api(`/${story}`, { is_published: true }, 'POST', page.access_token);
    else await App.server.call('schedule_post', { pageId: String(page.id), postId: story, at: new Date(when * 1000).toISOString() });
  } catch (e) {
    // Rớt mạng đúng lúc này: bài có thể đã đăng / đã hẹn. Đừng để App.publish đăng lại bằng đường khác → trùng bài.
    if (when ? !/failed to send a request/i.test(e.message) : e.code) throw e;
    throw Object.assign(Error(`mất kết nối lúc ${when ? 'hẹn giờ' : 'đăng'}, bài có thể đã ${when ? 'được hẹn' : 'lên Page'}. Kiểm tra Page trước khi làm lại để tránh trùng bài`), { maybePosted: true });
  }
  App.composeProgress({ id: 'publish', state: 'ok' });
  return when ? { id: story, post_id: story, viaServer: true } : { id: story, post_id: story };
}
// Đăng (hoặc hẹn) một bài lên Page. when: giây Unix, 0 = đăng ngay. options.messageButton: gắn nút Gửi tin nhắn.
// Bài không có nút (tắt nút, nhiều ảnh, video) thì luôn có dòng link m.me của Page ở cuối.
App.publish = async (page, text, imageData, when = 0, options = {}) => {
  const sched = when ? { published: false, scheduled_publish_time: when, unpublished_content_type:'SCHEDULED' } : {};
  // Nhiều ảnh (2–10): tải từng ảnh ẩn rồi đăng 1 bài. Facebook không cho nút trên bài nhiều ảnh → thêm dòng link m.me.
  if (Array.isArray(imageData) && imageData.length < 2) imageData = imageData[0] || '';
  const isVideo = typeof imageData === 'string' ? imageData.startsWith('data:video/') : !!imageData?.type?.startsWith('video/');
  if (!options.messageButton || Array.isArray(imageData) || isVideo) text = App.withMessengerLine(page, text); else text = App.withZaloLine(text);
  if (Array.isArray(imageData)) {
    const ids = [];
    for (const src of imageData.slice(0, 10)) {
      const image = src instanceof Blob ? src : await (await fetch(src)).blob();
      if (!image.size || !/^image\//.test(image.type)) throw Error('Bài nhiều ảnh chỉ nhận ảnh. Chưa gửi bài lên Facebook.');
      const form = new FormData(); form.append('source', image, 'bai-viet.' + (image.type.split('/')[1] || 'jpg')); form.append('published', 'false'); if (when) form.append('temporary', 'true');
      ids.push((await api(`/${page.id}/photos`, form, 'POST', page.access_token)).id);
    }
    return api(`/${page.id}/feed`, { message: text, attached_media: ids.map(id => ({ media_fbid: String(id) })), ...sched }, 'POST', page.access_token);
  }
  // Video: đăng / hẹn qua /{page}/videos (nút Gửi tin nhắn không áp cho video).
  if (isVideo) {
    const video = imageData instanceof Blob ? imageData : await (await fetch(imageData)).blob();
    const form = new FormData(); form.append('source', video, 'video.' + (video.type.split('/')[1] || 'mp4'));
    form.append('description', text);
    if (when) { form.append('published', 'false'); form.append('scheduled_publish_time', String(when)); }
    return api(`/${page.id}/videos`, form, 'POST', page.access_token);
  }
  // App Windows: bài có ảnh + nút Gửi tin nhắn (Graph API cần tài khoản quảng cáo), hoặc khi bạn bật "qua facebook.com": đăng bằng giao diện facebook.com.
  // Chưa được (chưa bấm Đăng) thì đăng tiếp bằng Graph API bên dưới; bài có ảnh + nút thì mở cột Meta làm tay.
  // Ảnh + nút Gửi tin nhắn qua VNPAGE (Graph): /feed không cho nút trên bài ảnh, nên tạo bài qua tài khoản quảng cáo (cần ads_management
  // trong cấu hình đăng nhập; bài hẹn giờ cần máy chủ bot). Lỗi thì chưa có bài công khai nào → đăng qua facebook.com như trước.
  const imgButton = options.messageButton && imageData;
  // Ưu tiên Graph: bài ảnh + nút luôn thử Graph trước, kể cả khi bật "qua facebook.com".
  if (globalThis.metaDesktop?.composePost && imgButton && when && !App.server?.user) {
    toast('Bài hẹn giờ có ảnh + nút qua Graph cần đăng nhập máy chủ bot (Quản lý › Cài đặt): chuyển sang facebook.com.', 8000);
    await new Promise(r => setTimeout(r, 3000)); // để kịp đọc trước khi thông báo facebook.com thay chỗ
  }
  if (globalThis.metaDesktop?.composePost && imgButton && (!when || App.server?.user)) {
    toast(`Đang ${when ? 'hẹn' : 'đăng'} bài ảnh + nút cho ${page.name} qua Graph (VNPAGE)…`, 6000);
    try { return await App.publishWithMessengerButton(page, text, imageData, when); }
    catch (e) { if (e.maybePosted) throw e; toast(`Graph chưa đăng được bài ảnh + nút cho ${page.name} (${e.message}): chuyển sang facebook.com.`, 15000); await new Promise(r => setTimeout(r, 4000)); }
  }
  if (globalThis.metaDesktop?.composePost && (App.postVia() === 'web' || (options.messageButton && imageData))) {
    try { return await App.composeOnFacebook(page, text, imageData, when, { messageButton: !!options.messageButton, fallback: options.messageButton && imageData ? 'manual' : 'api', via: App.postVia() === 'api' && !imgButton ? 'bs' : '' }); }
    catch (e) { if (!e.notPosted) throw e; toast(`facebook.com chưa đăng được cho ${page.name}: chuyển sang Graph API.`, 6000); }
  }
  if (options.messageButton && imageData) return App.publishWithMessengerButton(page, text, imageData, when);
  if (options.messageButton && !imageData) {
    const link = App.messengerLink(page);
    return api(`/${page.id}/feed`, { message: text, link, call_to_action: { type: 'MESSAGE_PAGE', value: { app_destination: 'MESSENGER', link } }, ...sched }, 'POST', page.access_token);
  }
  if (imageData) {
    const image=imageData instanceof Blob?imageData:await (await fetch(imageData)).blob();
    if(!image.size||!/^image\//.test(image.type))throw Error('Không đọc được ảnh bài viết. Chưa gửi bài lên Facebook.');
    const form = new FormData();form.append('source',image,'bai-viet.'+(image.type.split('/')[1]||'jpg'));
    if(when){
      // Meta: ảnh dùng cho bài hẹn giờ phải tải lên với published=false VÀ temporary=true; thiếu temporary thì đến giờ đăng bài có thể mất ảnh.
      form.append('published','false');form.append('temporary','true');
      const upload=await api(`/${page.id}/photos`,form,'POST',page.access_token);
      if(!upload.id)throw Error('Facebook chưa trả mã ảnh; chưa tạo bài hẹn.');
      const post=await api(`/${page.id}/feed`,{message:text||'',attached_media:[{media_fbid:String(upload.id)}],...sched},'POST',page.access_token);
      // Đọc lại bài hẹn: nếu Facebook không giữ ảnh thì huỷ ngay, không để bài tự đăng thiếu ảnh.
      const postId=post.post_id||post.id;
      let check=null;try{check=await api(`/${postId}`,{fields:'full_picture,attachments{media,subattachments{media}}'},'GET',page.access_token);}catch{}
      if(check&&!App.scheduledPostImage(check)){
        await api(`/${postId}`,{},'DELETE',page.access_token).catch(()=>{});
        throw Error('Facebook tạo bài hẹn nhưng không giữ ảnh, nên đã huỷ bài đó để không đăng thiếu ảnh. Bấm hẹn lại giúp bạn.');
      }
      return post;
    }
    if(text)form.append('caption',text);
    return api(`/${page.id}/photos`,form,'POST',page.access_token);
  }
  return api(`/${page.id}/feed`, { message: text, ...sched }, 'POST', page.access_token);
};
// Vừa đăng / hẹn (kể cả lỗi giữa chừng): Lịch nội dung và Bài đã đăng phải đọc lại, không dùng danh sách nhớ tạm 3 phút.
App.postsChanged = () => { App.postsAt = Date.now(); App.forgetServerPosts?.(); };
{ const publish = App.publish; App.publish = async (...args) => { try { return await publish(...args); } finally { App.postsChanged(); } }; }
// Rớt mạng lúc gửi (không có mã lỗi Facebook): bài có thể đã lên, phải hỏi trước khi gửi lại.
App.maybePosted = e => !!e?.maybePosted || !e?.code && /failed to (fetch|send a request)|networkerror|load failed/i.test(e?.message || '');
// Link mở đúng chỗ trên Meta: danh sách bài đã lên lịch của Page trong Meta Business Suite, hoặc bài đã đăng.
App.metaScheduledUrl=pageId=>`https://business.facebook.com/latest/posts/scheduled_posts?asset_id=${encodeURIComponent(String(pageId||''))}`;
App.metaPostUrl=postId=>`https://www.facebook.com/${encodeURIComponent(String(postId||''))}`;
// App Windows: hộp thư Business Suite mở ở cột bên phải thay vì cửa sổ mới.
App.openMetaInbox=href=>window.metaDesktop?.openMetaInbox?window.metaDesktop.openMetaInbox(href):window.open(href,'_blank','noopener');
App.metaLink=(href,text='Xem trên Meta ↗')=>h('a',{className:'btn btn-ghost btn-sm',href,target:'_blank',rel:'noopener noreferrer',textContent:text,
  onclick:e=>{if(window.metaDesktop&&href.startsWith('https://business.facebook.com/latest/inbox')){e.preventDefault();App.openMetaInbox(href);}}});
App.scheduledPostImage=post=>{
  if(post.full_picture)return post.full_picture;
  const find=items=>{for(const item of items||[]){if(item.media?.image?.src)return item.media.image.src;const nested=find(item.subattachments?.data);if(nested)return nested;}return '';};
  return find(post.attachments?.data);
};

// ── Sáng / Tối ─────────────────────────────────────────────
function setDark(on) {
  document.body.classList.toggle('dark-mode', on);
  $('btnDark').querySelector('use').setAttribute('href', on ? '#i-sun' : '#i-moon');
  $('btnDark').setAttribute('aria-label',on?'Chuyển sang giao diện sáng':'Chuyển sang giao diện tối');
  $('btnDark').title=on?'Đang dùng giao diện tối · Chuyển sang sáng':'Đang dùng giao diện sáng · Chuyển sang tối';
  local.set('darkMode', on ? '1' : '0');
  window.dispatchEvent(new Event('meta-theme-changed'));
}
setDark(local.get('darkMode') ? local.get('darkMode') === '1' : matchMedia('(prefers-color-scheme: dark)').matches);
$('btnDark').onclick = () => setDark(!document.body.classList.contains('dark-mode'));

// ── Đăng nhập ──────────────────────────────────────────────
let loginInFlight = null, loginPrompt = false, loginCooldownTimer;
function syncLoginCooldown() {
  clearTimeout(loginCooldownTimer);
  const blocked = App.graphTraffic.until() > Date.now();
  $('fbLogin').disabled = blocked || !!loginInFlight || loginPrompt || !window.FB;
  $('useToken').disabled = blocked || !!loginInFlight || loginPrompt;
  if(blocked){
    try{App.graphTraffic.before();}catch(error){$('loginStatus').textContent=error.message;}
    loginCooldownTimer=setTimeout(syncLoginCooldown,1000);
  }
}
function loadSdk(appId) {
  if (!/^\d+$/.test(appId)) return;
  window.fbAsyncInit = () => {
    FB.init({ appId, version: App.VERSION });
    syncLoginCooldown();
    if(App.graphTraffic.until()>Date.now())return;
    $('loginStatus').textContent = 'Phiên đăng nhập được ghi nhớ trên trình duyệt này. Bấm Đăng xuất để xoá phiên.';
    // Tự vào bằng phiên Facebook sẵn có (SDK cấp token mới), trừ khi người dùng vừa bấm Đăng xuất.
    if (local.get('autoLogin') !== '0' && !App.pages.length) {
      $('loginStatus').textContent = 'Đang kiểm tra phiên Facebook…';
      const saved = local.get('fbTok');
      const viaSdk = () => FB.getLoginStatus(r => {
        if (r.status === 'connected' && !App.pages.length) start(r.authResponse.accessToken);
        else $('loginStatus').textContent = 'Bấm nút để đăng nhập.';
      }, true);
      // Ưu tiên token đã lưu (Facebook Login for Business thường không báo "connected" sau khi tải lại trang).
      if (saved || savedStart) (savedStart || start(saved)).then(ok => { if (!ok && [102,190].includes(Number(start.lastError?.code))) viaSdk(); }); else viaSdk();
    }
  };
  if (window.FB) return window.fbAsyncInit();
  document.head.append(h('script', { src: 'https://connect.facebook.net/vi_VN/sdk.js', async: true, crossOrigin: 'anonymous',
    onerror: () => { $('loginStatus').textContent = 'Không tải được Facebook SDK. Dùng "Tuỳ chọn khác" để dán token.'; } }));
}
// Có token đã lưu: vào luôn, không chờ Facebook SDK tải xong (SDK chỉ cần khi token hỏng hoặc bấm Đăng nhập).
// Chờ DOMContentLoaded để các tệp tab (App.onLogin) đã đăng ký xong.
let savedStart = null;
document.addEventListener('DOMContentLoaded', () => {
  if (local.get('autoLogin') !== '0' && local.get('fbTok') && !App.pages.length && App.graphTraffic.until() <= Date.now()) savedStart = start(local.get('fbTok'));
});
$('appId').value = local.get('appId') || App.DEFAULT_APP_ID;
loadSdk($('appId').value);
$('saveApp').onclick = () => { local.set('appId', $('appId').value.trim()); loadSdk($('appId').value.trim()); };
$('fbLogin').onclick = () => {
  if(loginInFlight||loginPrompt||App.graphTraffic.until()>Date.now()){syncLoginCooldown();return;}
  local.set('autoLogin', '1');
  // App Windows: đăng nhập trong trình duyệt mặc định (đã có phiên Facebook), app tự nhận token khi xong.
  if(window.metaDesktop?.loginFacebook){
    local.set('loginVia','app');
    window.metaDesktop.loginFacebook({appId:$('appId').value.trim()||App.DEFAULT_APP_ID,configId:App.CONFIG_ID});
    $('loginStatus').textContent='Đã mở Facebook ở cột bên phải. Nhập mật khẩu Facebook nếu được hỏi (đừng chọn Google) rồi bấm Tiếp tục, xong app tự vào.';
    return;
  }
  loginPrompt=true;syncLoginCooldown();
  const finish=r=>{
    loginPrompt=false;
    if(r.authResponse)start(r.authResponse.accessToken);
    else{
      const error=r.error||{};const limited=App.graphTraffic.observe({status:200},error);
      $('loginStatus').textContent=limited?.message||error.message||'Đăng nhập bị huỷ.';
    }
    syncLoginCooldown();
  };
  try{FB.login(finish,{config_id:App.CONFIG_ID});}catch(error){finish({error});}
  // Cửa sổ đăng nhập bị chặn/đóng mà SDK không gọi lại: mở khoá nút sau 20 giây để bấm lại được.
  setTimeout(()=>{if(loginPrompt){loginPrompt=false;syncLoginCooldown();if(!App.pages.length)$('loginStatus').textContent='Chưa đăng nhập xong. Bấm lại để thử.';}},20000);
};
// App Windows: nút chính mở Facebook ở Chrome / Edge (Google trong app không vào được); đăng nhập trong cột phải là nút phụ. Nhớ cách này cho nút Đăng nhập lại.
if(window.metaDesktop?.canLoginBrowser){$('fbLoginBrowser').hidden=false;$('fbLogin').className='btn btn-ghost';$('fbLogin').textContent='Đăng nhập trong app';}
$('fbLoginBrowser').onclick=()=>{
  local.set('autoLogin','1');local.set('loginVia','browser');
  window.metaDesktop.loginFacebook({appId:$('appId').value.trim()||App.DEFAULT_APP_ID,configId:App.CONFIG_ID,browser:true});
  $('loginStatus').textContent='Đã mở Facebook ở trình duyệt. Đăng nhập nếu được hỏi, bấm Tiếp tục, rồi chọn Mở để quay lại app.';
};
$('useToken').onclick = () => start($('token').value.trim());
// Chỉ thoát khỏi trang, không gọi FB.logout (sẽ đăng xuất luôn facebook.com).
$('btnLogout').onclick = () => { local.set('autoLogin', '0'); local.set('fbTok', ''); location.reload(); };

function start(userToken) {
  if(loginInFlight)return loginInFlight;
  if(App.pages.length)return Promise.resolve(true);
  start.lastError=null;
  loginInFlight=startSession(userToken).finally(()=>{loginInFlight=null;syncLoginCooldown();});
  syncLoginCooldown();
  return loginInFlight;
}
async function startSession(userToken) {
  $('loginStatus').textContent = 'Đang tải danh sách Page…';
  try {
    App.pages = await apiPaged('/me/accounts', { fields: 'id,name,access_token,picture.width(64){url}', limit: 100 }, userToken, 3);
    if (!App.pages.length) throw new Error('Tài khoản không quản lý Page nào, hoặc chưa cấp quyền pages_show_list.');
  } catch (e) {
    start.lastError=e;$('loginStatus').textContent = `Lỗi: ${e.message}`;
    // Hết hạn mức không làm token mất hiệu lực. Chỉ xoá phiên khi Meta báo token sai/hết hạn.
    if([102,190].includes(Number(e.code)))local.set('fbTok','');
    else if(e.rateLimited)local.set('fbTok',userToken);
    return false;
  }
  userToken = currentToken(userToken); // token đã lưu hết hạn và vừa được làm mới trong lúc tải Page
  local.set('fbTok', userToken);
  $('token').value = '';
  App.userToken = userToken; // dùng để kết nối Page với máy chủ bot
  // App Windows: làm mới token mỗi 45 phút, trước khi Facebook cho hết hạn (lịch đăng, hộp thư chạy ngầm không bị ngắt).
  // Đã có token 60 ngày: không cần xin lại; chưa có thì xin token mới ngầm (không hiện nút Đăng nhập lại khi xin hụt).
  if (window.metaDesktop?.refreshLogin && !App.tokenTimer) App.tokenTimer = setInterval(() => { if (!longValid()) App.refreshToken({ quiet: true }).catch(() => {}); }, 45 * 60e3);
  if (!longValid()) setTimeout(() => App.longToken(userToken).catch(() => {}), 1500); // chờ kết nối máy chủ khởi tạo
  App.templateVars = (await DB.get('settings', {})).templateVars || {};
  const saved = await restoreSelectedPages();
  selected = new Set(saved.length ? saved : App.pages.map(p => p.id));
  rememberSelectedPages();
  $('login').hidden = true;
  $('pagePicker').hidden = $('btnLogout').hidden = $('nav').hidden = false;
  $('dot').className = 'dot on'; $('dot').title = `Đã kết nối ${App.pages.length} Page`;
  for (const fn of App.onLogin || []) fn();
  const [g, t] = (local.get('lastTab') || 'messages:inbox').split(':');
  showGroup(App.NAV[g] ? g : 'messages', t);
  return true;
}
App.onLogin = [];

// ── Điều hướng ─────────────────────────────────────────────
App.tab = (id, mod) => {
  App.tabs[id] = mod;
  // Phiên khôi phục nhanh có thể mở tab trước khi tệp chức năng tải xong.
  const panel = document.querySelector(`[data-panel="${id}"]`);
  if (panel && !panel.dataset.mounted) {
    mod.mount?.(panel); panel.dataset.mounted = '1';
    if (current === id) mod.refresh?.(panel);
  }
};
let current = '';
$('groups').replaceChildren(...Object.entries(App.NAV).map(([g, [label]]) => h('button', { type: 'button', textContent: label, dataset: { g }, onclick: () => showGroup(g) })));
function showGroup(g, tabId) {
  if(tabId==='post'){g='publishing';tabId='planner';}
  if(tabId==='calendar'){g='publishing';tabId='scheduled';}
  if(!App.NAV[g])g='messages';
  [...$('groups').children].forEach(b => b.setAttribute('aria-pressed', b.dataset.g === g));
  $('subnav').replaceChildren(...App.NAV[g][1].map(([id, label, ic]) => h('button', { type: 'button', role: 'tab', dataset: { tab: id }, onclick: () => showTab(id) }, icon(ic), label)));
  showTab(App.NAV[g][1].some(([id]) => id === tabId) ? tabId : App.NAV[g][1][0][0]);
}
function showTab(id) {
  if(id==='post')id='planner';
  if(id==='calendar')id='scheduled'; // Lịch tháng đã gộp vào Lịch nội dung
  const g = Object.keys(App.NAV).find(k => App.NAV[k][1].some(([t]) => t === id));
  if (!g) return; // tab cũ/không còn: bỏ qua thay vì làm hỏng thanh điều hướng
  if (![...$('subnav').children].some(b => b.dataset.tab === id)) return showGroup(g, id);
  current = id;
  local.set('lastTab', `${g}:${id}`);
  window.metaDesktop?.tabChanged?.(g); // app Windows: Studio AI chỉ hiện ở nhóm Đăng bài
  [...$('subnav').children].forEach(b => b.setAttribute('aria-selected', b.dataset.tab === id));
  let panel = document.querySelector(`[data-panel="${id}"]`);
  const mod = App.tabs[id];
  if (!panel) { panel = h('section', { className: 'panel', dataset: { panel: id } }); $('main').append(panel); }
  if (mod && !panel.dataset.mounted) { mod.mount?.(panel); panel.dataset.mounted = '1'; }
  document.querySelectorAll('[data-panel]').forEach(s => s.hidden = s !== panel);
  mod?.refresh?.(panel);
}
App.show = showTab;
// Mở lại tab trong 3 phút với cùng Page: giữ dữ liệu đã tải, không đọc lại Facebook (nút Tải lại / đổi Page vẫn đọc mới).
// panel là phần tử khi showTab gọi refresh; gọi refresh() không đối số = buộc tải lại. Trả null = dùng lại; ngược lại gọi hàm trả về khi tải xong.
App.reuseLoad = (panel, st) => { const key = App.selected().map(p => p.id).join();
  if (panel instanceof Element && st.key === key && Date.now() - st.at < 180e3 && !(App.postsAt >= st.at)) return null;
  const at = Date.now(); return () => { st.key = key; st.at = at; }; }; // tính từ lúc bắt đầu tải: bài đăng trong lúc tải vẫn được đọc lại
App.current = () => current;
App.setSelected = ids => {
  const next = new Set(ids.map(String).filter(id => App.pageById(id)));
  if (!next.size) return drawPicker();
  if ([...next].join() === [...selected].join()) { rememberSelectedPages(); return drawPicker(); }
  selected = next; rememberSelectedPages();
  drawPicker();
  for (const fn of App.onPageChange || []) fn();
  App.tabs[current]?.refresh?.(document.querySelector(`[data-panel="${current}"]`));
};
App.onPageChange = [];
App.pageChecks = (selected = []) => h('div', { className: 'pages' }, ...App.pages.map(p => h('label', { title: p.name }, h('input', { type: 'checkbox', value: p.id, checked: selected.includes(p.id) }), App.avatar(p.name, App.pageAvatarUrl(p), 20), p.name)));

// ── Ảnh đại diện ───────────────────────────────────────────
App.pageAvatarUrl = p => p?.picture?.data?.url || '';
// Ảnh tròn; chưa có ảnh (hoặc ảnh lỗi) thì hiện chữ cái đầu trên nền gradient.
// AI dùng chung. "AI chính" chọn được: ChatGPT đăng nhập trong app, hoặc một mô hình của AI API (Gemini / Groq / OpenRouter miễn phí, DeepSeek tính phí).
// AI chính lỗi / chưa đăng nhập / quá 60 giây (viết bài: 5 phút) → tự thử AI còn lại. Key từng nhà chỉ lưu trên máy này (aiDeepseekV1.keys).
const DS_KEY = 'aiDeepseekV1';
App.AI_PROV = {
  gemini: { name: 'Google Gemini', free: true, url: 'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions', models: ['gemini-flash-latest', 'gemini-flash-lite-latest', 'gemini-pro-latest'], keyUrl: 'https://aistudio.google.com/apikey' },
  groq: { name: 'Groq', free: true, url: 'https://api.groq.com/openai/v1/chat/completions', models: ['llama-3.3-70b-versatile', 'openai/gpt-oss-120b', 'llama-3.1-8b-instant'], keyUrl: 'https://console.groq.com/keys' },
  openrouter: { name: 'OpenRouter', free: true, url: 'https://openrouter.ai/api/v1/chat/completions', models: ['meta-llama/llama-3.3-70b-instruct:free', 'openai/gpt-oss-120b:free'], keyUrl: 'https://openrouter.ai/keys' },
  deepseek: { name: 'DeepSeek', free: false, url: 'https://api.deepseek.com/chat/completions', models: ['deepseek-chat', 'deepseek-reasoner'], keyUrl: 'https://platform.deepseek.com/api_keys' },
};
const dsFix = v => { v = { ...(v || {}) }; v.keys = { ...(v.keys || {}) }; if (v.key && !Object.values(v.keys).some(Boolean)) v.keys[v.prov || 'deepseek'] = v.key; delete v.key; v.use ||= 'chatgpt'; return v; }; // key cũ = DeepSeek
App._ds = null; DB.get(DS_KEY, {}).then(v => { App._ds = dsFix(v); }).catch(() => {});
const dsGet = async () => (App._ds ||= dsFix(await DB.get(DS_KEY, {}).catch(() => ({}))));
App.setDeepseek = async v => { App._ds = dsFix({ ...(await dsGet()), ...v }); await DB.set(DS_KEY, App._ds); };
App.setAiKey = async (prov, key) => { const d = await dsGet(); await App.setDeepseek({ keys: { ...d.keys, [prov]: String(key || '').trim() } }); };
App.hasAI = () => !!(window.metaDesktop?.gptAsk || Object.values(App._ds?.keys || {}).some(Boolean));
// Lựa chọn AI: 'chatgpt' và 'nhà|mô hình' cho mỗi nhà đã có key.
App.aiChoices = () => [...(window.metaDesktop?.gptAsk ? [['chatgpt', '💬 ChatGPT (trong app)']] : []),
  ...Object.entries(App.AI_PROV).filter(([k]) => App._ds?.keys?.[k]).flatMap(([k, P]) => P.models.map(m => [k + '|' + m, `🧠 ${P.name} · ${m}${P.free ? '' : ' (tính phí)'}`]))];
App.aiPicker = (onChange = () => {}) => { const cur = App._ds?.use || 'chatgpt', ch = App.aiChoices();
  if (!ch.some(([v]) => v === cur)) ch.unshift([cur, cur === 'chatgpt' ? '💬 ChatGPT (trong app)' : '🧠 ' + cur.replace('|', ' · ')]);
  return h('select', { className: 'ai-picker', title: 'AI soạn tin', 'aria-label': 'Chọn AI soạn tin', onchange: async e => { await App.setDeepseek({ use: e.target.value }); onChange(e.target.value); } },
    ...ch.map(([v, t]) => h('option', { value: v, textContent: t, selected: v === cur }))); };
App.callAiApi = async (prov, model, prompt) => {
  const P = App.AI_PROV[prov], key = (await dsGet()).keys[prov];
  if (!P || !key) return { error: `Chưa nhập API key ${P?.name || prov || ''}`.trim() };
  const body = { model: model || P.models[0], messages: [{ role: 'user', content: String(prompt) }], temperature: 0.7, stream: false };
  try {
    const D = window.metaDesktop || {};
    const web = async () => (await fetch(P.url, { method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + key }, body: JSON.stringify(body), signal: AbortSignal.timeout(60e3) })).json();
    const late = ms => new Promise(ok => setTimeout(() => ok({ error: { message: 'quá ' + ms / 1000 + ' giây không trả lời' } }), ms));
    // Qua app (tiến trình chính) trước; app treo / lỗi mạng thì gọi thẳng từ trang. Luôn có hạn chờ, không treo mãi.
    let j = D.aiApi ? await Promise.race([D.aiApi({ url: P.url, key, body }), late(65e3)]).catch(e => ({ error: { message: e.message } })) : null;
    if (!j || (!j.choices && /giây|fetch|network|net::|ERR_|cert/i.test(String(j?.error?.message || '')))) j = await Promise.race([web(), late(65e3)]).catch(e => j || { error: { message: e.message } });
    const r = Array.isArray(j) ? j[0] : j, text = r?.choices?.[0]?.message?.content || '';
    return text.trim() ? { text, via: prov + '|' + body.model } : { error: P.name + ': ' + (r?.error?.message || r?.error || 'không trả lời') };
  } catch (e) { return { error: P.name + ': ' + e.message }; }
};
// Gọi 1 nhà API (Thử key / dự phòng): mô hình đang chọn của nhà đó, không thì mô hình đầu.
App.deepseekAsk = async (prompt, prov) => { const d = await dsGet(), p = prov || Object.keys(App.AI_PROV).find(k => d.keys[k]); if (!p) return { error: 'Chưa nhập API key nào' };
  return App.callAiApi(p, d.use?.startsWith(p + '|') ? d.use.split('|')[1] : '', prompt); };
App.gptAsk = async args => {
  const d = await dsGet(), use = args?.use || d.use || 'chatgpt', D = window.metaDesktop || {};
  const chat = () => !D.gptAsk ? { error: 'Không có ChatGPT trong app' }
    : Promise.race([D.gptAsk((({ onStep, use, wait, ...x }) => x)(args || {})), new Promise(ok => setTimeout(() => ok({ error: `ChatGPT trả lời quá ${Math.round((args?.wait || 60e3) / 1e3)} giây` }), args?.wait || 60e3))]).catch(e => ({ error: e.message }));
  const firstApi = Object.keys(App.AI_PROV).find(k => d.keys[k]);
  const order = use === 'chatgpt' || !use.includes('|') ? [chat, firstApi && (() => App.deepseekAsk(args?.prompt, firstApi))] : [() => App.callAiApi(...use.split('|'), args?.prompt), chat];
  // Báo từng bước cho người dùng (args.onStep): đang hỏi AI nào, AI chính lỗi gì → đang chuyển sang AI nào.
  const step = t => { try { args?.onStep?.(t); } catch {} }, nameOf = u => u === 'chatgpt' || !u.includes('|') ? 'ChatGPT' : (App.AI_PROV[u.split('|')[0]]?.name || u);
  const names = use === 'chatgpt' || !use.includes('|') ? ['ChatGPT', firstApi && App.AI_PROV[firstApi].name] : [nameOf(use), 'ChatGPT'];
  let first = null;
  for (const [i, run] of order.entries()) { if (!run) continue;
    if (i === 0 && names[0] !== 'ChatGPT') step(`🧠 Đang hỏi ${names[0]}…`);
    const r = await run(); if (String(r?.text || '').trim()) return r; first ||= r;
    if (order[i + 1]) { const er = String(r?.error === 'login' ? 'chưa đăng nhập' : r?.error || 'không trả lời'); step(`⚠ ${er.startsWith(names[i]) ? '' : names[i] + ': '}${er.slice(0, 140)} → đang thử ${names[i + 1]}…`); } }
  return first || { error: 'Chưa có AI: đăng nhập ChatGPT trong app hoặc nhập API key' };
};
App.avatar = (name, url, size = 36, onError) => {
  const el = h('span', { className: 'avatar', style: `width:${size}px;height:${size}px;font-size:${Math.round(size * .36)}px`, textContent: initials(name) });
  if (url) { const img = h('img', { src: url, alt: '', loading: 'lazy', referrerPolicy: 'no-referrer', onerror: () => { img.remove(); onError?.(url); } }); el.append(img); }
  return el;
};
// Ảnh khách Messenger: lấy bằng link picture của đúng ID khách và Page; không đưa token vào img.src.
const PIC_TTL = 3 * 864e5;
const MISSING_PIC_TTL = 6 * 3600e3;
const avatarWarnings = new Set();
function reportAvatarError(error) {
  const detail = JSON.stringify({ code: error.code, subcode: error.error_subcode ?? error.sub, message: String(error.message || 'Phản hồi ảnh không hợp lệ.').replace(/access_token=[^&\s]+/g, 'access_token=[ẩn]') });
  if (!avatarWarnings.has(detail)) { avatarWarnings.add(detail); console.warn('[Avatar khách]', detail); }
}
App.customerAvatarLink = id => {
  if (!/^\d+$/.test(String(id))) return '';
  const link = new URL(`${App.GRAPH}/${id}/picture`);
  link.searchParams.set('width', '128'); link.searchParams.set('height', '128');
  link.searchParams.set('redirect', 'false');
  return link.href;
};
const customerIdentityStatus = App.customerIdentityStatus = new Map();
let identityWrites=Promise.resolve();
function publicIdentity(profile){
  const uid=String(profile?.uid||''),image=new URL(profile?.avatar),url=new URL(profile?.profileUrl);
  if(!/^\d{5,30}$/.test(uid)||image.protocol!=='https:'||!image.hostname.endsWith('.fbcdn.net')||image.username||image.password||url.origin!=='https://www.facebook.com'||/(?:[?&])(access_token|token|authorization)=/i.test(image.search))throw Error('UID hoặc ảnh công khai chưa hợp lệ.');
  const avatarData=typeof profile.avatarData==='string'&&profile.avatarData.length<=200000&&/^data:image\/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$/.test(profile.avatarData)?profile.avatarData:'';
  return {...(avatarData?{avatarData}:{}),uid,name:String(profile.name||'').slice(0,200),profileUrl:url.href,avatar:image.href,...(/^\d{5,30}$/.test(String(profile.sourceId||''))?{sourceId:String(profile.sourceId)}:{}),verifiedAt:Date.now()};
}
async function rememberCustomerIdentities(changes){
  const write=identityWrites.catch(()=>{}).then(async()=>DB.set('customerIdentitiesV1',{...await DB.get('customerIdentitiesV1',{}),...changes}));identityWrites=write;await write;
}
App.customerIdentity = async (page,id) => (await DB.get('customerIdentitiesV1',{}))[page.id+':'+id];
const customerContexts = new Map(), customerEvidence = new Map(), dirtyCustomerEvidence = new Set();
const avatarDiagnostics = new Map(), avatarReportTimers = new Map();
function recordAvatarDiagnostic(page,id,hasPhoto,error,stage=''){
  const key=page.id+':'+id,row=avatarDiagnostics.get(key)||{pageId:String(page.id),id:String(id),hasPhoto:false,errors:[]};
  if(typeof hasPhoto==='boolean')row.hasPhoto=hasPhoto;if(stage)row.stage=stage;row.updatedAt=Date.now();
  const text=value=>{let result=String(value||'');if(page.access_token)result=result.split(page.access_token).join('[ẩn]');return result.replace(/https?:\/\/\S+/gi,'[link]').replace(/(?:access_token|authorization|cookie|token)\s*[:=]\s*[^\s,;]+/gi,'[ẩn]').replace(/EA[A-Za-z0-9_-]{20,}/g,'[ẩn]').slice(0,120);};
  if(error){const item={stage:text(stage),code:text(error.code),subcode:text(error.error_subcode??error.sub),message:text(error.message||'Không có phản hồi ảnh.')};if(!row.errors.some(e=>JSON.stringify(e)===JSON.stringify(item)))row.errors.push(item);row.errors=row.errors.slice(-8);}
  avatarDiagnostics.set(key,row);if(avatarDiagnostics.size>2000)avatarDiagnostics.delete(avatarDiagnostics.keys().next().value);
  if(typeof App.reportCustomerAvatarDiagnostics!=='function'||avatarReportTimers.has(page.id))return;
  avatarReportTimers.set(page.id,setTimeout(()=>{
    avatarReportTimers.delete(page.id);
    const items=[...avatarDiagnostics.values()].filter(r=>r.pageId===String(page.id)).slice(0,50).map(r=>({id:r.id,hasPhoto:r.hasPhoto,errors:r.errors.length>1?[r.errors[0],r.errors.at(-1)]:r.errors}));
    App.reportCustomerAvatarDiagnostics(String(page.id),items).catch(()=>{});
  },1500));
}
App.customerAvatarDiagnostic = () => ({capturedAt:new Date().toISOString(),sourceVersion:'avatar-pipeline250',transport:App.avatarDiagnosticTransport||{ok:false,error:'Chưa gửi báo lỗi qua tiện ích.'},items:[...avatarDiagnostics.values()].map(row=>({...row,errors:row.errors.map(e=>({...e}))}))});
App.flushCustomerAvatarDiagnostics=()=>{for(const row of avatarDiagnostics.values())recordAvatarDiagnostic({id:row.pageId},row.id,row.hasPhoto);};
App.noteCustomerAvatarImageError=(page,id)=>recordAvatarDiagnostic(page,String(id),false,Error('Ảnh đã có URL nhưng trình duyệt tải thất bại.'),'image_load');
async function avatarRequest(page,id,path,params={},method='GET'){
  recordAvatarDiagnostic(page,id,null,null,params.fields||'picture');
  const controller=typeof AbortController==='function'?new AbortController():null;
  const timer=controller?setTimeout(()=>controller.abort(),12000):null;
  const profileCall=/picture|profile_pic/.test(String(params.fields||''))||/\/picture(\?|$)/.test(String(path));
  try{const result=await api(path,params,method,page.access_token,{background:true,pageId:String(page.id),...(controller?{signal:controller.signal}:{})});if(profileCall&&(result?.profile_pic||result?.picture?.data?.url||result?.data?.url))App.graphTraffic?.noteProfileOk?.(String(page.id));return result;}
  catch(error){if(profileCall&&Number(error.code)===100&&Number(error.sub??error.error_subcode)===33)App.graphTraffic?.noteProfileDenied?.(String(page.id),String(id));
    if(controller?.signal.aborted)error=Object.assign(Error('Facebook chưa phản hồi ảnh sau 12 giây; đang thử nguồn khác.'),{code:'AVATAR_TIMEOUT'});recordAvatarDiagnostic(page,id,null,error,params.fields||'picture');throw error;}
  finally{if(timer!==null)clearTimeout(timer);}
}
function facebookCustomerLink(value){
  try{const u=new URL(value);if(u.protocol!=='https:'||!['www.facebook.com','facebook.com','m.facebook.com'].includes(u.hostname)||u.username||u.password)return '';
    const p=u.pathname.replace(/^\/+|\/+$/g,'');
    if(p==='profile.php'&&/^\d{5,30}$/.test(u.searchParams.get('id')||''))return 'https://www.facebook.com/profile.php?id='+u.searchParams.get('id');
    if(/^app_scoped_user_id\/\d{5,30}$/.test(p))return 'https://www.facebook.com/'+p+'/';
    if(/^[a-zA-Z0-9.]{3,100}$/.test(p)&&!['login','checkpoint','help','privacy','settings','photo.php','l.php','home.php','watch','reel','groups','pages','recover','dialog','share'].includes(p.toLowerCase()))return 'https://www.facebook.com/'+p;
  }catch{}return '';
}
App.noteCustomerConversation = (page,c,other) => {
  if(!other?.id)return;const participants=(c.participants?.data||[]).filter(p=>String(p.id)!==String(page.id));
  if(participants.length!==1||String(participants[0].id)!==String(other.id))return;
  const ids=[...new Set((c.messages?.data||[]).map(m=>String(m.from?.id||'')).filter(id=>/^\d{5,30}$/.test(id)&&id!==String(page.id)))];
  const key=page.id+':'+other.id,previous=customerContexts.get(key),conversationId=String(c.id||previous?.conversationId||'');
  const same=previous&&previous.conversationId===conversationId;
  const next={conversationId,profileLink:facebookCustomerLink(other.link||other.profile_url)||(same?previous.profileLink:''),senderIds:ids.length===1?ids:(!ids.length&&same?previous.senderIds:[])};
  if(JSON.stringify(previous)===JSON.stringify(next))return false;
  customerContexts.set(key,next);customerEvidence.delete(key);dirtyCustomerEvidence.add(key);return true;
};
async function automaticCustomerEvidence(page,id,force=false){
  const key=page.id+':'+id,ctx=customerContexts.get(key),cached=customerEvidence.get(key);
  const signature=JSON.stringify(ctx||{});
  if(!force&&cached&&Date.now()-cached.at<600e3&&cached.signature===signature)return cached;
  const result={at:Date.now(),signature,conversationId:ctx?.conversationId||'',links:new Set(),ids:new Set(ctx?.senderIds||[]),avatar:''};
  if(ctx?.profileLink)result.links.add(ctx.profileLink);
  // Dùng bằng chứng đã có, không tiếp tục dò Graph khi đang phải nghỉ tải ảnh.
  if((App.graphTraffic?.avatarUntil?.(page.id)||0)>Date.now())return result;
  const mayTryFields=error=>!error.rateLimited&&error.code!=='AVATAR_BUDGET'&&error.code!=='AVATAR_PERMISSION'&&Number(error.code)!==3&&!(Number(error.code)===100&&Number(error.sub??error.error_subcode)===33);
  const acceptProfile=profile=>{if(!/^\d{5,30}$/.test(String(profile?.id||'')))return;result.ids.add(String(profile.id));const link=facebookCustomerLink(profile.link);if(link)result.links.add(link);if(profile.picture?.data?.is_silhouette===false)result.avatar=profile.picture.data.url;};
  try{acceptProfile(await avatarRequest(page,id,'/'+encodeURIComponent(id),{fields:'id,link,picture.width(128).height(128)'},'GET'));}
  catch(error){reportAvatarError(error);
    // Một trường không được cấp quyền không được làm mất trường ảnh/link vẫn đọc được.
    if(mayTryFields(error))for(const fields of ['id,picture.width(128).height(128)','id,link'])try{acceptProfile(await avatarRequest(page,id,'/'+encodeURIComponent(id),{fields},'GET'));}catch(e){reportAvatarError(e);if(!mayTryFields(e))break;}
  }
  if(ctx?.conversationId)try{
    let thread;
    try{thread=await avatarRequest(page,id,'/'+encodeURIComponent(ctx.conversationId),{fields:'id,participants,senders,link'},'GET');}
    catch(error){reportAvatarError(error);if(!mayTryFields(error))throw error;thread=await avatarRequest(page,id,'/'+encodeURIComponent(ctx.conversationId),{fields:'id,participants'},'GET');try{const extra=await avatarRequest(page,id,'/'+encodeURIComponent(ctx.conversationId),{fields:'id,senders'},'GET');if(!extra.id||String(extra.id)===ctx.conversationId)thread={...thread,senders:extra.senders};}catch(e){reportAvatarError(e);}}
    const others=(thread.participants?.data||[]).filter(p=>String(p.id)!==String(page.id));
    if(others.length===1&&(!thread.id||String(thread.id)===ctx.conversationId)){
      if(/^\d{5,30}$/.test(String(others[0].id)))result.ids.add(String(others[0].id));
      const link=facebookCustomerLink(others[0].link);if(link)result.links.add(link);
      const senders=(thread.senders?.data||[]).filter(p=>String(p.id)!==String(page.id));if(senders.length===1){const sender=senders[0],profileLink=facebookCustomerLink(sender.link);if(profileLink)result.links.add(profileLink);if(/^\d{5,30}$/.test(String(sender.id)))result.ids.add(String(sender.id));}
      try{const u=new URL(thread.link);if(['facebook.com','www.facebook.com','business.facebook.com'].includes(u.hostname)){const match=u.pathname.match(/^\/messages\/t\/(\d{5,30})\/?$/),selected=u.searchParams.get('selected_item_id');if(match)result.ids.add(match[1]);if(/^\d{5,30}$/.test(selected||''))result.ids.add(selected);}}catch{}
    }
  }catch(error){reportAvatarError(error);}
  customerEvidence.set(key,result);return result;
}
let avatarWrites = Promise.resolve();
App.customerPics = async (page, psids, { force = false, onResult, onIdentity } = {}) => {
  const cache = await DB.get('avatarCacheV7', {}), changes = {}, identities=await DB.get('customerIdentitiesV1',{}), identityChanges={};
  // Một lần sau khi VNPAGE Live: quên các khách "không có ảnh" ghi từ lúc Meta còn từ chối hồ sơ khách, để hỏi Graph lại ngay.
  if(local.get('avatarMissResetV1')!=='1'){let n=0;for(const k of Object.keys(cache))if(!cache[k]?.url){delete cache[k];n++;}if(n)await DB.set('avatarCacheV7',cache);local.set('avatarMissResetV1','1');}
  const safeURL = value => { if(typeof value==='string'&&value.length<=200000&&/^data:image\/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$/.test(value))return value;try { const u = new URL(value); return u.protocol === 'https:' && !u.username && !u.password && ![...u.searchParams.keys()].some(k => /^(access_token|token|authorization)$/i.test(k)) ? u.href : ''; } catch { return ''; } };
  const out = new Map(), need = [];
  const emit = (id, url) => { out.set(id, url); recordAvatarDiagnostic(page,id,!!url);onResult?.(id, url); };
  for (const id of new Set(psids.filter(Boolean).map(String).filter(id => /^\d+$/.test(id)))) {
    const c = cache[page.id + ':' + id];
    if(identities[page.id+':'+id])onIdentity?.(id,identities[page.id+':'+id]);
    const evidenceChanged=dirtyCustomerEvidence.delete(page.id+':'+id);
    const fresh=c&&(c.url?Date.now()-c.at<PIC_TTL:c.retryAt?Date.now()<c.retryAt:Date.now()-c.at<MISSING_PIC_TTL);
    if (!force && fresh && (c.url||!evidenceChanged)) emit(id, safeURL(c.url)); else need.push(id);
  }
  const knownTargets=[...new Set([...need,...[...out].filter(([,url])=>!url).map(([id])=>id)])];
  if(knownTargets.length&&typeof App.lookupKnownCustomerProfiles==='function')try{
    const known=await App.lookupKnownCustomerProfiles(knownTargets);
    for(const entry of known){const profile=publicIdentity(entry),id=profile.sourceId||profile.uid;if(!knownTargets.includes(id)||!profile.avatarData)continue;
      const key=page.id+':'+id;identityChanges[key]=profile;changes[key]={url:profile.avatarData,at:Date.now()};customerIdentityStatus.delete(key);onIdentity?.(id,profile);emit(id,profile.avatarData);
    }
  }catch(error){reportAvatarError(error);}
  const writes=[],publicTasks=[],publicWaiters=[];let publicActive=0;
  const save = (id,url,profile) => {
    const key=page.id+':'+id;changes[key]={url,at:Date.now()};emit(id,url);
    const retryAt=App.graphTraffic?.avatarUntil?.(page.id)||0;if(!url&&retryAt>Date.now())changes[key].retryAt=retryAt;
    if(url)customerIdentityStatus.delete(key);
    if(profile){identityChanges[key]=profile;onIdentity?.(id,profile);writes.push(rememberCustomerIdentities({[key]:profile}));}
    const snapshot={...changes[key]};const write=avatarWrites.catch(()=>{}).then(async()=>{const latest=await DB.get('avatarCacheV7',{});await DB.set('avatarCacheV7',{...latest,[key]:snapshot});});avatarWrites=write;writes.push(write);
  };
  // Lưu từng ảnh ngay khi nhận; không đợi các khách/API còn lại.
  for(const [key,value] of Object.entries(changes)){const id=key.slice(String(page.id).length+1);save(id,value.url,identityChanges[key]);}
  async function publicFallback(id){
    if(publicActive<2)publicActive++;else await new Promise(resolve=>publicWaiters.push(resolve));
    const key=page.id+':'+id;
    try {
      const saved=identities[key],evidence=await automaticCustomerEvidence(page,id,force);
      const graphPhoto=safeURL(evidence.avatar);if(graphPhoto){save(id,graphPhoto);return;}
      for(const senderId of evidence.ids){if(senderId===id||senderId===String(page.id))continue;let photo='';
        try{const profile=await avatarRequest(page,id,'/'+encodeURIComponent(senderId),{fields:'profile_pic'});if(!profile.id||String(profile.id)===senderId)photo=safeURL(profile.profile_pic);}catch(error){reportAvatarError(error);}
        if(!photo)try{const picture=await avatarRequest(page,id,App.customerAvatarLink(senderId));if(picture.data?.is_silhouette===false)photo=safeURL(picture.data.url);}catch(error){reportAvatarError(error);}
        if(photo){save(id,photo);return;}
      }
      if(typeof App.lookupCustomerProfile!=='function')throw Error('Facebook chưa trả ảnh qua API.');
      const candidates=saved?[{target:saved.profileUrl,linked:true}]:[...evidence.links].map(target=>({target,linked:true})).concat([...new Set([id,...evidence.ids])].map(target=>({target,linked:false})));
      let profile,lastError;
      for(const candidate of candidates){try{const found=publicIdentity(await App.lookupCustomerProfile(candidate.target,force));
        if(saved&&found.uid!==saved.uid)throw Error('UID công khai đã đổi; chưa dùng ảnh khác.');
        if(!candidate.linked&&found.uid!==String(candidate.target)&&found.sourceId!==String(candidate.target))throw Error('Chưa có bằng chứng Facebook nối ID hội thoại với UID này.');
        profile=found;break;
      }catch(error){lastError=error;recordAvatarDiagnostic(page,id,null,error,'public_profile');}}
      if(!profile)throw lastError||Error('Facebook chưa trả đủ dữ liệu để tự xác minh UID.');
      save(id,profile.avatarData||profile.avatar,profile);
    }catch(error){customerIdentityStatus.set(key,String(error.message||'Chưa xác minh được UID.'));save(id,'');}
    finally{if(publicWaiters.length)publicWaiters.shift()();else publicActive--;}
  }
  await pool(need.filter(id=>!out.get(id)),4,async id=>{
    let url='';
    // PSID của Messenger dùng User Profile API; /picture chỉ là nguồn dự phòng.
    try{const profile=await avatarRequest(page,id,'/'+encodeURIComponent(id),{fields:'profile_pic'});if(!profile.id||String(profile.id)===id)url=safeURL(profile.profile_pic);}catch(error){reportAvatarError(error);}
    if(!url)try{const picture=await avatarRequest(page,id,App.customerAvatarLink(id));if(picture.data?.is_silhouette===false)url=safeURL(picture.data.url);}catch(error){reportAvatarError(error);}
    if(url)save(id,url);else publicTasks.push(publicFallback(id));
  });
  await Promise.all(publicTasks);await Promise.all(writes);
  return out;
};
// Ảnh khách theo UID Facebook bạn nhập tay (Meta không trả ảnh khách khi app chưa có Business Asset User Profile Access).
// Lấy link ảnh bằng token của bạn (redirect=0) để token không nằm trong img.src; không được thì dùng link công khai.
App.customerUidKey = 'customerUidV1';
App.parseFacebookUid = text => {
  const v = String(text || '').trim();
  if (/^\d{5,30}$/.test(v)) return v;
  try { const id = new URL(v.startsWith('http') ? v : 'https://' + v).searchParams.get('id'); if (/^\d{5,30}$/.test(id || '')) return id; } catch {}
  return '';
};
App.uidPicture = async uid => {
  if (App.userToken) try {
    const r = await api(`/${uid}/picture`, { redirect: 0, width: 160, height: 160 }, 'GET', App.userToken);
    if (r?.data?.url && !r.data.is_silhouette) return r.data.url;
  } catch {}
  return `https://graph.facebook.com/${uid}/picture?width=160&height=160`;
};
// Dòng Page nhỏ: ảnh + tên (dùng trong danh sách bài, bình luận…).
App.pageTag = p => h('span', { className: 'page-chip', style: 'display:inline-flex;align-items:center;gap:4px', title: p?.name || '' }, App.avatar(p?.name, App.pageAvatarUrl(p), 14), p?.name || 'Page không rõ');

// ── Bộ chọn nhiều Page trên cùng ───────────────────────────
App.pageSearchField = props => {
  const field=h('input',{type:'search',name:'meta-assistant-page-filter',readOnly:true,...props});
  for(const [key,value] of Object.entries({autocomplete:'off',autocapitalize:'off',spellcheck:'false','data-lpignore':'true','data-1p-ignore':'true','data-form-type':'other'}))field.setAttribute(key,value);
  field.onpointerdown=()=>{field.readOnly=false;};
  field.onkeydown=e=>{if(e.key!=='Tab')field.readOnly=false;};
  const input=props?.oninput;field.oninput=e=>{if(field.readOnly){field.value='';return;}input?.(e);};
  return field;
};
let pickerQuery = '';
function drawPicker() {
  const list = App.selected();
  $('pageBtn').replaceChildren(
    h('span', { className: 'stack' }, ...list.slice(0, 4).map(p => App.avatar(p.name, App.pageAvatarUrl(p), 24))),
    h('span', { className: 'label', textContent: list.length === App.pages.length ? `Tất cả ${list.length} Page` : list.length === 1 ? list[0].name : `${list.length} Page` }),
    h('span', { className: 'caret', textContent: '▾' }));
  if ($('pageMenu').hidden) return;
  const draft = new Set(selected);
  const rows = h('div', { className: 'page-menu-list' });
  const drawRows = () => rows.replaceChildren(...App.pages.filter(p => !pickerQuery || norm(p.name+' '+p.id).includes(norm(pickerQuery))).map(p => h('label', { className: 'page-row' + (draft.has(p.id) ? ' on' : '') },
    h('input', { type: 'checkbox', checked: draft.has(p.id), onchange: e => { e.target.checked ? draft.add(p.id) : draft.delete(p.id); e.target.closest('label').classList.toggle('on', e.target.checked); count.textContent = `${draft.size} đã chọn`; } }),
    App.avatar(p.name, App.pageAvatarUrl(p), 28), h('span', { className: 'grow', textContent: p.name }),
    h('button', { type: 'button', className: 'btn btn-ghost btn-sm only', textContent: 'Chỉ Page này', onclick: e => { e.preventDefault(); closePicker(); App.setSelected([p.id]); } }))));
  const count = h('span', { className: 'hint', textContent: `${draft.size} đã chọn` });
  $('pageMenu').replaceChildren(
    App.pageSearchField({placeholder:'Tìm tên hoặc ID Page…','aria-label':'Tìm Page',value:pickerQuery,oninput:e=>{pickerQuery=e.target.value;drawRows();}}),
    h('div', { className: 'row', style: 'margin:8px 0;gap:6px' },
      h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: 'Chọn hết', onclick: () => { App.pages.forEach(p => draft.add(p.id)); drawRows(); count.textContent = `${draft.size} đã chọn`; } }),
      h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: 'Bỏ hết', onclick: () => { draft.clear(); drawRows(); count.textContent = '0 đã chọn'; } }), count),
    rows,
    h('div', { className: 'row', style: 'margin-top:10px;justify-content:flex-end' },
      h('button', { type: 'button', className: 'btn btn-ghost', textContent: 'Huỷ', onclick: closePicker }),
      h('button', { type: 'button', className: 'btn btn-primary', textContent: 'Áp dụng', onclick: () => { if (!draft.size) return toast('Chọn ít nhất 1 Page.'); closePicker(); App.setSelected([...draft]); } })));
  drawRows();
}
function closePicker() { $('pageMenu').hidden = true; $('pageBtn').setAttribute('aria-expanded', 'false'); }
$('pageBtn').onclick = () => { const open = $('pageMenu').hidden; if(open)pickerQuery=''; $('pageMenu').hidden = !open; $('pageBtn').setAttribute('aria-expanded', String(open)); drawPicker(); if (open) $('pageMenu').querySelector('input')?.focus(); };
// composedPath: phần tử bị bấm có thể đã được vẽ lại (rời DOM) khi sự kiện tới document.
document.addEventListener('click', e => { if (!e.composedPath().includes($('pagePicker'))) closePicker(); });
document.addEventListener('keydown', e => { if (e.key === 'Escape') closePicker(); });
App.onLogin.push(drawPicker);
App.checkedPages = box => [...box.querySelectorAll('input:checked')].map(i => App.pageById(i.value)).filter(Boolean);

// App Windows: phiên bản cạnh tên app + nút Cập nhật (tải bản mới từ GitHub Releases, khởi động lại để cài).
if (window.metaDesktop?.version) (async () => {
  const v = await window.metaDesktop.version(), tag = document.querySelector('.pro-tag'), btn = $('btnUpdate');
  // Thanh trên gọn cho app: nhãn chỉ ghi phiên bản (bấm để kiểm tra cập nhật), nút Cập nhật chỉ hiện khi có bản mới.
  document.body.classList.add('desktop-app');
  tag.textContent = 'v' + v; tag.title = `Meta Assistant ${v} · bấm để kiểm tra cập nhật`; tag.style.cursor = 'pointer';
  tag.onclick = () => btn.onclick();
  btn.hidden = true;
  // Kiểm tra ngầm khi mở app: có bản mới thì tải sẵn, nút đổi thành "Mở lại để lên x.y.z" (tắt app cũng tự cập nhật).
  window.metaDesktop.checkUpdate().then(r => { if (r.state === 'ready') { btn.dataset.ready = '1'; btn.hidden = false; btn.textContent = `Cập nhật ${r.version}`; btn.classList.add('btn-primary'); } }).catch(() => {});
  // Đang mở app lâu: 30 phút kiểm tra lại một lần, nút luôn ghi bản mới nhất.
  setInterval(() => window.metaDesktop.checkUpdate().then(r => { if (r.state === 'ready' && !btn.disabled) { btn.dataset.ready = '1'; btn.hidden = false; btn.textContent = `Cập nhật ${r.version}`; btn.classList.add('btn-primary'); } }).catch(() => {}), 30 * 60e3);
  btn.onclick = async () => {
    if (btn.dataset.ready) { btn.disabled = true; btn.textContent = 'Đang lấy bản mới nhất…'; return window.metaDesktop.installUpdate(); }
    btn.disabled = true; tag.textContent = 'Đang kiểm tra…';
    try {
      let r = await window.metaDesktop.checkUpdate();
      // Bản mới đang tải ngầm: hiện % trên nhãn phiên bản, hỏi lại mỗi 3 giây tới khi tải xong (tối đa 15 phút), không đứng ở "Đang kiểm tra…".
      if (r.state === 'downloading') toast(`Có bản ${r.version}, đang tải về… (bạn cứ dùng app bình thường)`, 5000);
      for (let i = 0; r.state === 'downloading' && i < 300; i++) { tag.textContent = `Tải ${r.version} · ${r.percent || 0}%`; await new Promise(ok => setTimeout(ok, 3000)); r = await window.metaDesktop.checkUpdate(); }
      if (r.state === 'downloading') throw new Error(`tải bản ${r.version} quá lâu (mạng chậm hoặc bị chặn). Tải bộ cài ở github.com/vanxharu/quan-ly-page/releases`);
      if (r.state === 'ready') { btn.dataset.ready = '1'; btn.hidden = false; btn.classList.add('btn-primary'); btn.textContent = `Cập nhật ${r.version}`; toast(`Đã tải bản ${r.version}. Bấm "Cập nhật ${r.version}": app tự cập nhật và mở lại, không cần cài đặt.`, 7000); }
      else { toast(r.state === 'latest' ? `Đang dùng bản mới nhất (${v}).` : 'Bản chạy thử không tự cập nhật.'); }
    } catch (e) { toast('Không kiểm tra được bản mới: ' + e.message, 6000); }
    btn.disabled = false; tag.textContent = 'v' + v;
  };
})();
