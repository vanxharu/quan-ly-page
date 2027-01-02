// @ts-nocheck
// Ảnh "vé tàu" cho tin bot tự gửi (báo giá khách tự đặt, đơn hoàn thành), cùng mẫu với js/services.js và mobile/lib/ticket.dart.
// Máy chủ không có canvas: ghép SVG rồi đổi sang PNG bằng resvg. Bộ đổi ảnh và phông tải từ GitHub Pages, giữ trong bộ nhớ cho lần sau.
// Lỗi gì cũng ném ra: nơi gọi gửi tin như cũ (ảnh QR trơn / chỉ có chữ).
import { initWasm, Resvg } from './resvg/resvg.mjs';

const SITE = 'https://vanxharu.github.io/quan-ly-page/';
const get = async url => { const r = await fetch(url, { signal: AbortSignal.timeout(8000) }); if (!r.ok) throw new Error(`Không tải được ${url.split('?')[0]} (${r.status})`); return new Uint8Array(await r.arrayBuffer()); };
const b64 = b => { let s = ''; for (let i = 0; i < b.length; i += 8192) s += String.fromCharCode(...b.subarray(i, i + 8192)); return btoa(s); };
// Ảnh đại diện Page (JPEG / PNG) → data URL; lỗi gì cũng trả '' để vé hiện chữ cái đầu của tên Page.
export const pageFace = async (pageId, token) => { try {
  const b = await get(`https://graph.facebook.com/v25.0/${pageId}/picture?width=200&access_token=${encodeURIComponent(token)}`), type = b[0] === 0xFF && b[1] === 0xD8 ? 'jpeg' : b[0] === 0x89 && b[1] === 0x50 ? 'png' : '';
  return type ? `data:image/${type};base64,${b64(b)}` : '';
} catch { return ''; } };
let kit = null, wasmOn = false;
const loadKit = () => kit ||= (async () => {
  const [wasm, ...ttf] = await Promise.all(['server/resvg/resvg.wasm', ...['SemiBold', 'Bold', 'ExtraBold'].map(w => `mobile/fonts/BeVietnamPro-${w}.ttf`)].map(p => get(SITE + p)));
  if (!wasmOn) { await initWasm(wasm); wasmOn = true; }
  return { ttf, glyphs: { 600: glyphs(ttf[0]), 700: glyphs(ttf[1]), 800: glyphs(ttf[2]) } };
})().catch(e => { kit = null; throw e; });
// Bề rộng từng chữ (tính theo cỡ 1px) đọc thẳng từ tệp phông; phông không có chữ đó → undefined.
function glyphs(buf) {
  const d = new DataView(buf.buffer, buf.byteOffset, buf.byteLength), tab = {};
  for (let i = 0; i < d.getUint16(4); i++) { const p = 12 + i * 16; tab[String.fromCharCode(...buf.subarray(p, p + 4))] = d.getUint32(p + 8); }
  const em = d.getUint16(tab.head + 18), nh = d.getUint16(tab.hhea + 34), out = new Map();
  let s = 0; for (let i = 0; i < d.getUint16(tab.cmap + 2); i++) { const p = tab.cmap + d.getUint32(tab.cmap + 8 + i * 8); if (d.getUint16(p) === 4) s = p; }
  if (!s) throw new Error('Phông không có bảng chữ dùng được');
  const n = d.getUint16(s + 6);
  for (let i = 0; i < n; i += 2) {
    const end = d.getUint16(s + 14 + i), start = d.getUint16(s + 16 + n + i), delta = d.getUint16(s + 16 + n * 2 + i), ro = s + 16 + n * 3 + i, off = d.getUint16(ro);
    for (let c = start; c <= end && c !== 0xFFFF; c++) {
      let g = off ? d.getUint16(ro + off + (c - start) * 2) : c; if (off && !g) continue;
      g = (g + delta) & 0xFFFF; if (g) out.set(c, d.getUint16(tab.hmtx + Math.min(g, nh - 1) * 4) / em);
    }
  }
  return out;
}

// ── chép y nguyên từ js/services.js (test bot-ticket.test.cjs so hai bản) ──
const TK = { blue: '#1240AB', yellow: '#FFD23F', ink: '#0E1B3D', gray: '#4C5A7D', bg: '#DCE7FF', dim: '#C9D6F5', line: '#E3EAFB', red: '#C81E1E',
  navy: '#1D4ED8', hot: '#E11D48', orange: '#C2410C', green: '#15803D', purple: '#7C3AED', pink: '#BE185D', teal: '#0F766E' };
// Màu chữ theo loại dịch vụ; chấm màu ở đầu vé [x, y, bán kính, màu]; màu các bước.
const TKC = { follow: TK.purple, like: TK.navy, tim: TK.hot, view: TK.orange, cmt: TK.teal, live: TK.pink, share: TK.green };
const TKD = [[584, 264, 9, '#FF6B9D'], [540, 274, 6, '#FFD23F'], [600, 182, 7, '#4ADE80'], [656, 236, 10, '#60A5FA'], [562, 224, 5, '#FFFFFF'], [492, 272, 5, '#C084FC'], [668, 272, 5, '#FB923C']];
const TKB = [TK.navy, TK.orange, TK.purple, TK.green];
// c = chữ, link; b = nền nhạt; a = số to và nút chạy; stops = nền chuyển màu từ trên xuống.
const TKP = {
  '': { bg: TK.bg, head: TK.blue, c: TK.blue, b: TK.dim, a: TK.yellow, bar: TK.blue },
  mix: { bg: '#1B2A5C', head: '#101A3D', c: '#1B2A5C', b: '#E3E8F7', a: TK.yellow, bar: '#1B2A5C' },
  facebook: { bg: '#1877F2', head: '#0A3F9C', c: '#0F56C4', b: '#DCE9FF', a: TK.yellow, bar: '#1877F2', logo: ['#1877F2'] },
  tiktok: { bg: '#010101', head: '#22232B', c: '#C2123D', b: '#E9EBF0', a: '#25F4EE', a2: '#B8F35A', bar: '#FE2C55', logo: ['#010101'] },
  instagram: { bg: '#E5601C', stops: ['#5A32C8', '#A3219B', '#D3225F', '#E5601C'], head: '#6A1B8E', c: '#A3219B', b: '#F9DFF1', a: TK.yellow, bar: '#C9267E', logo: ['#8134AF', '#DD2A7B', '#F58529'] },
  youtube: { bg: '#E00000', head: '#8E0000', c: '#B80000', b: '#FFDEDC', a: TK.yellow, bar: '#E00000', logo: ['#FF0000'] },
};
const TKI = {
  facebook: 'M15.12 5.32L17 5.32L17 2.14C16.09 2.05 15.18 2 14.26 2C11.54 2 9.68 3.66 9.68 6.7L9.68 9.32L6.61 9.32L6.61 12.88L9.68 12.88L9.68 22L13.36 22L13.36 12.88L16.42 12.88L16.88 9.32L13.36 9.32L13.36 7.05C13.36 6 13.64 5.32 15.12 5.32Z',
  tiktok: 'M12.53 0.02C13.84 0 15.13 0.01 16.44 0C16.52 1.53 17.07 3.09 18.19 4.17C19.31 5.28 20.89 5.79 22.43 5.96L22.43 9.99C20.99 9.94 19.54 9.64 18.23 9.02C17.66 8.76 17.13 8.43 16.61 8.09C16.6 11.01 16.62 13.93 16.59 16.84C16.51 18.24 16.05 19.63 15.24 20.78C13.93 22.7 11.66 23.95 9.33 23.99C7.9 24.07 6.47 23.68 5.25 22.96C3.23 21.77 1.81 19.59 1.6 17.25C1.58 16.75 1.57 16.25 1.59 15.76C1.77 13.86 2.71 12.04 4.17 10.8C5.83 9.36 8.15 8.67 10.32 9.08C10.34 10.56 10.28 12.04 10.28 13.52C9.29 13.2 8.13 13.29 7.26 13.89C6.63 14.3 6.15 14.93 5.9 15.64C5.69 16.15 5.75 16.71 5.76 17.25C6 18.89 7.58 20.27 9.26 20.12C10.38 20.11 11.45 19.46 12.03 18.51C12.22 18.18 12.43 17.84 12.44 17.45C12.54 15.66 12.5 13.88 12.51 12.09C12.52 8.06 12.5 4.04 12.53 0.02Z',
  youtube: 'M23.5 6.19C23.22 5.15 22.41 4.33 21.38 4.05C19.5 3.54 12 3.54 12 3.54C12 3.54 4.5 3.54 2.62 4.05C1.59 4.33 0.78 5.15 0.5 6.19C0 8.07 0 12 0 12C0 12 0 15.93 0.5 17.81C0.78 18.85 1.59 19.67 2.62 19.95C4.49 20.45 12 20.45 12 20.45C12 20.45 19.5 20.45 21.38 19.95C22.41 19.67 23.22 18.85 23.5 17.81C24 15.93 24 12 24 12C24 12 24 8.07 23.5 6.19ZM9.54 15.57L9.54 8.43L15.82 12L9.54 15.57Z',
  instagram: 'M7.5 1L16.5 1C20.09 1 23 3.91 23 7.5L23 16.5C23 20.09 20.09 23 16.5 23L7.5 23C3.91 23 1 20.09 1 16.5L1 7.5C1 3.91 3.91 1 7.5 1ZM7.6 3.2L16.4 3.2C18.83 3.2 20.8 5.17 20.8 7.6L20.8 16.4C20.8 18.83 18.83 20.8 16.4 20.8L7.6 20.8C5.17 20.8 3.2 18.83 3.2 16.4L3.2 7.6C3.2 5.17 5.17 3.2 7.6 3.2ZM6.4 12C6.4 8.91 8.91 6.4 12 6.4C15.09 6.4 17.6 8.91 17.6 12C17.6 15.09 15.09 17.6 12 17.6C8.91 17.6 6.4 15.09 6.4 12ZM8.5 12C8.5 10.07 10.07 8.5 12 8.5C13.93 8.5 15.5 10.07 15.5 12C15.5 13.93 13.93 15.5 12 15.5C10.07 15.5 8.5 13.93 8.5 12ZM16.45 6.2C16.45 5.45 17.05 4.85 17.8 4.85C18.55 4.85 19.15 5.45 19.15 6.2C19.15 6.95 18.55 7.55 17.8 7.55C17.05 7.55 16.45 6.95 16.45 6.2Z',
  follow: 'M6.4 7.1C6.4 4.01 8.91 1.5 12 1.5C15.09 1.5 17.6 4.01 17.6 7.1C17.6 10.19 15.09 12.7 12 12.7C8.91 12.7 6.4 10.19 6.4 7.1ZM1.8 22.5C1.8 17.5 6.2 14.5 12 14.5C17.8 14.5 22.2 17.5 22.2 22.5L1.8 22.5Z',
  like: 'M2 10L6.6 10L6.6 21.5L2 21.5L2 10ZM8 10.4L12 1.8C14 1.8 15.3 3.1 15.3 5.1L15.3 8.8L20 8.8C21.4 8.8 22.4 10 22.2 11.4L20.9 19.3C20.7 20.6 19.7 21.5 18.4 21.5L8 21.5L8 10.4Z',
  tim: 'M12 21.6C5 16 1.6 12.4 1.6 8.2C1.6 5 4 2.6 7 2.6C9.1 2.6 10.9 3.7 12 5.5C13.1 3.7 14.9 2.6 17 2.6C20 2.6 22.4 5 22.4 8.2C22.4 12.4 19 16 12 21.6Z',
  view: 'M5 3.5L19 3.5C21.21 3.5 23 5.29 23 7.5L23 16.5C23 18.71 21.21 20.5 19 20.5L5 20.5C2.79 20.5 1 18.71 1 16.5L1 7.5C1 5.29 2.79 3.5 5 3.5ZM9.5 8L9.5 16L16.5 12L9.5 8Z',
  cmt: 'M4.5 2.5L19.5 2.5C21.43 2.5 23 4.07 23 6L23 15C23 16.93 21.43 18.5 19.5 18.5L12 18.5L6 23L6 18.5L4.5 18.5C2.57 18.5 1 16.93 1 15L1 6C1 4.07 2.57 2.5 4.5 2.5Z',
  live: 'M12 4C6.2 4 2.5 8.4 0.8 12C2.5 15.6 6.2 20 12 20C17.8 20 21.5 15.6 23.2 12C21.5 8.4 17.8 4 12 4ZM8 12C8 9.79 9.79 8 12 8C14.21 8 16 9.79 16 12C16 14.21 14.21 16 12 16C9.79 16 8 14.21 8 12Z',
  share: 'M13.5 3L23 11.5L13.5 20L13.5 14.8C7.5 14.8 3.8 16.8 1 21C1.6 13.5 6 8.6 13.5 8.2L13.5 3Z',
};
const tkIcon = it => { const n = String(it?.name || '').normalize('NFC');
  return [['follow', /follow|theo dõi|thành viên|member|\bsub/i], ['cmt', /bình luận|comment|cmt/i], ['share', /share|chia sẻ/i], ['tim', /\btim\b|cảm xúc/i], ['like', /like|thích/i], ['live', /mắt|live/i], ['view', /view|lượt xem/i]].find(([, re]) => re.test(n))?.[0] || ''; };
const tkTheme = items => { const ps = [...new Set(items.map(tkPlat))], ic = [...new Set(items.map(tkIcon))]; return { ...TKP[ps.length > 1 ? 'mix' : ps[0] || ''], logos: ps.filter(Boolean), icon: ic.length === 1 ? ic[0] : '' }; };
const shortLink = l => { try { const u = new URL(l); const keep = [...u.searchParams].filter(([k]) => /^(id|story_fbid|fbid|v)$/i.test(k)).map(([k, v]) => k + '=' + v).join('&');
  return u.hostname.replace(/^(www|m|web)\./i, '') + u.pathname.replace(/\/+$/, '') + (keep ? '?' + keep : ''); } catch { return String(l || ''); } };
const metricOf = name => /follow|theo dõi/i.test(name) ? 'followers' : /view|lượt xem|mắt/i.test(name) ? 'views' : /bình luận|comment|cmt/i.test(name) ? 'comments' : /share|chia sẻ/i.test(name) ? 'shares' : /like|tim|thích|cảm xúc/i.test(name) ? 'likes' : '';
const LABEL = { followers: 'follower', following: 'following', likes: 'lượt thích', views: 'lượt xem', comments: 'bình luận', shares: 'chia sẻ' };
const BANKS = [['970436', 'Vietcombank'], ['970415', 'VietinBank'], ['970418', 'BIDV'], ['970405', 'Agribank'], ['970422', 'MBBank'], ['970407', 'Techcombank'],
  ['970416', 'ACB'], ['970432', 'VPBank'], ['970423', 'TPBank'], ['970403', 'Sacombank'], ['970437', 'HDBank'], ['970441', 'VIB'], ['970443', 'SHB'],
  ['970431', 'Eximbank'], ['970426', 'MSB'], ['970448', 'OCB'], ['970440', 'SeABank'], ['970449', 'LPBank'], ['970428', 'NamABank'], ['970409', 'BacABank'],
  ['970454', 'VietCapitalBank'], ['970429', 'SCB'], ['970452', 'KienLongBank'], ['970425', 'ABBANK'], ['970412', 'PVcomBank'], ['970419', 'NCB'],
  ['970433', 'VietBank'], ['970427', 'VietABank'], ['970430', 'PGBank'], ['970438', 'BaoVietBank'], ['970400', 'SaigonBank'], ['970424', 'ShinhanBank'],
  ['546034', 'CAKE'], ['546035', 'Ubank'], ['963388', 'Timo'], ['970406', 'Vikki'], ['970414', 'MBV'], ['971005', 'ViettelMoney'], ['971011', 'VNPTMoney']];
// ── hết đoạn chép ──
const platformOf = s => /tiktok/i.test(s) ? 'tiktok' : /instagram/i.test(s) ? 'instagram' : /youtu/i.test(s) ? 'youtube' : /facebook|fb\.(com|watch|me)/i.test(s) ? 'facebook' : '';
const tkPlat = it => [it.link, it.name, it.service].map(s => platformOf(String(s || ''))).find(Boolean) || '';
const vn = n => Math.round(Number(n) || 0).toLocaleString('vi-VN').replace(/,/g, '.'), money = v => vn(v) + 'đ';
const time = t => { const p = Object.fromEntries(new Intl.DateTimeFormat('en-GB', { timeZone: 'Asia/Ho_Chi_Minh', hour: '2-digit', minute: '2-digit', day: '2-digit', month: '2-digit', year: 'numeric' }).formatToParts(new Date(Number(t))).map(x => [x.type, x.value])); return `${p.hour}:${p.minute} ${p.day}/${p.month}/${p.year}`; };

async function ticket({ shop, face, items, tag, code, label, big, hello, who, steps, main, stub, theme }) {
  const { ttf, glyphs: G } = await loadKit(), th = theme ? { ...theme, logos: [], icon: '' } : tkTheme(items), out = [];
  const W = 720, M = 32, L = M + 40, R = W - L;
  const esc = t => t.replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
  // Chữ kiểu lạ (𝓛𝓪𝓷) đổi về chữ thường; biểu tượng phông không có thì bỏ, không để ô vuông.
  const clean = (t, w) => { const has = c => G[w].has(c.codePointAt(0)); return [...String(t ?? '').normalize('NFC')].map(c => has(c) ? c : [...c.normalize('NFKC')].filter(has).join('')).join('').replace(/\s+/g, ' ').replace(/ (?=[,!])/g, '').trim(); };
  const width = (t, w, sz) => [...clean(t, w)].reduce((s, c) => s + G[w].get(c.codePointAt(0)), 0) * sz;
  const fit = (t, maxW, w, sz) => { let a = [...clean(t, w)]; if (width(a.join(''), w, sz) <= maxW) return a.join(''); while (a.length > 1 && width(a.join('') + '…', w, sz) > maxW) a.pop(); return a.join('') + '…'; };
  const text = (t, x, y, col, w, sz, al = 'left') => { t = clean(t, w); out.push(`<text x="${x}" y="${y}" fill="${col}" font-weight="${w}" font-size="${sz}"${al === 'left' ? '' : ` text-anchor="${al === 'right' ? 'end' : 'middle'}"`}>${esc(t)}</text>`); return width(t, w, sz); };
  const whole = (t, x, y, col, w, sz, maxW, al) => { while (sz > 12 && width(t, w, sz) > maxW) sz--; return text(t, x, y, col, w, sz, al); };
  const wrap = (t, maxW, w, sz) => { const r = ['']; for (const x of clean(t, w).split(' ')) { const n = r.at(-1) ? r.at(-1) + ' ' + x : x; if (r.at(-1) && width(n, w, sz) > maxW) r.push(x); else r[r.length - 1] = n; } return r; };
  const box = (x, y, w, h, r, fill, stroke, lw = 4) => out.push(`<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${r}" fill="${fill || 'none'}"${stroke ? ` stroke="${stroke}" stroke-width="${lw}"` : ''}/>`);
  const icon = (k, x, y, s, col, more = '') => { if (k) out.push(`<path d="${TKI[k]}" transform="${more}translate(${x} ${y}) scale(${s / 24})" fill="${col}" fill-rule="evenodd"/>`); };
  const mark = (pl, x, y, s) => { const g = s * .58, d = (s - g) / 2;
    box(x, y, s, s, s * .26, TKP[pl].logo[1] ? 'url(#logo)' : TKP[pl].logo[0], '#fff', 3);
    if (pl === 'tiktok') { icon(pl, x + d - g / 24, y + d - g / 30, g, '#25F4EE'); icon(pl, x + d + g / 24, y + d + g / 30, g, '#FE2C55'); }
    icon(pl, x + d, y + d, g, '#fff'); };
  const badge = (it, y) => { if (!th.logos.length) return L; const pl = tkPlat(it), k = tkIcon(it), c = TKP[pl].c;
    if (!pl) { box(L, y, 64, 64, 17, TKP[pl].b); icon(k, L + 13, y + 13, 38, c); return L + 94; }
    mark(pl, L, y, 64); if (k) { box(L + 40, y + 34, 36, 36, 18, '#fff'); icon(k, L + 45, y + 39, 26, c); } return L + 94; };
  const pill = (t, rx, y, col, bg, sz = 22) => { const w = width(t, 800, sz) + 32; box(rx - w, y - sz - 5, w, sz + 18, 20, bg); text(t, rx - w / 2, y, col, 800, sz, 'center'); return w; };
  // Các hàm dưới giống bản PC: đoạn chữ nhiều màu, tiêu đề mục, nhãn số lượng, ô số, các bước của đơn, lời cảm ơn.
  const rich = (segs, tx, ty, w, sz, maxW, gap) => { const sp = width('a a', w, sz) - width('aa', w, sz); let cx = tx;
    for (const [t, col] of segs) { let run = '', rx = cx; const put = () => { if (run) text(run, rx, ty, col, w, sz); run = ''; };
      for (const k of String(t).split(/(\s+)/)) { if (!k.trim()) { if (k && cx > tx) { cx += sp; if (run) run += ' '; else rx = cx; } continue; } if (!clean(k, w)) continue;
        const kw = width(k, w, sz); if (cx > tx && cx + kw > tx + maxW) { put(); cx = rx = tx; ty += gap; } run += k; cx += kw; }
      put(); } return ty; };
  const sect = (t, y, col) => { box(L, y + 14, 8, 26, 4, col); text(t, L + 20, y + 35, col, 800, 22); return y + 44; };
  const chip = (t, rx, y, col) => pill(t, rx, y, col, col + '1A', 20);
  const cells = (list, y) => { const g = 12, w = (R - L - g * (list.length - 1)) / list.length;
    list.forEach(([k, v, col], i) => { const bx = L + i * (w + g); box(bx, y, w, 88, 16, col + '14'); text(k, bx + w / 2, y + 32, col, 700, 20, 'center'); whole(v, bx + w / 2, y + 70, col, 800, 32, w - 16, 'center'); }); return y + 88; };
  const drawSteps = ([names, at], y) => { box(L, y, R - L, 104, 18, '#F6F8FE'); const n = names.length, a = L + 66, d = (R - L - 132) / (n - 1), cols = n === 4 ? TKB : [TKB[0], TKB[2], TKB[3]];
    names.forEach((t, i) => { const cx = a + i * d, on = i <= at; if (i) box(cx - d + 26, y + 36, d - 52, 5, 2.5, on ? cols[i] : '#D5DCEC');
      if (i === at) box(cx - 27, y + 11, 54, 54, 27, cols[i] + '33'); box(cx - 20, y + 18, 40, 40, 20, on ? cols[i] : '#E3E8F4');
      if (i < at) out.push(`<path d="M${cx - 9} ${y + 39}l6 6l12 -13" fill="none" stroke="#fff" stroke-width="5" stroke-linecap="round" stroke-linejoin="round"/>`);
      else text(String(i + 1), cx, y + 46, on ? '#fff' : TK.gray, 800, 22, 'center');
      text(t, cx, y + 88, on ? cols[i] : TK.gray, i === at ? 800 : 600, 18, 'center'); }); return y + 104; };
  const bye = (t, y) => { icon('tim', L, y + 13, 23, TK.hot); return rich([[t, TK.pink]], L + 34, y + 32, 700, 22, R - L - 34, 30); };
  const row = (k, v, y, col = TK.ink) => { const w = text(k, L, y, TK.gray, 600, 24); text(fit(v, R - L - w - 20, 800, 24), R, y, col, 800, 24, 'right'); return y; };
  const p = { th, L, R, out, width, fit, text, whole, wrap, box, icon, badge, pill, row, rich, sect, chip, cells, bye };
  // Đầu vé: ảnh đại diện Page (không có thì chữ cái đầu của tên), logo nền tảng bên phải dòng dưới
  out.push(`<path d="M${M} ${M + 254}V${M + 28}a28 28 0 0 1 28 -28H${W - M - 28}a28 28 0 0 1 28 28V${M + 254}Z" fill="${th.head}"/>`);
  if (th.logos.length && th.icon) { out.push('<g clip-path="url(#head)" opacity=".24">'); icon(th.icon, -125, -125, 250, '#fff', `translate(${W - M - 107} ${M + 163}) rotate(-10) `); out.push('</g>'); }
  shop = clean(shop, 800) || 'Cửa hàng'; box(L, M + 20, 60, 60, 30, th.b);
  if (face) out.push(`<image x="${L}" y="${M + 20}" width="60" height="60" preserveAspectRatio="xMidYMid slice" clip-path="url(#face)" xlink:href="${face}"/>`);
  else text([...shop][0].toUpperCase(), L + 30, M + 61, th.c, 800, 32, 'center');
  box(L, M + 20, 60, 60, 30, '', '#fff', 3);
  for (const [dx, dy, dr, dc] of TKD) box(dx - dr, dy - dr, dr * 2, dr * 2, dr, dc);
  const lx = R + 8 - th.logos.length * 48; th.logos.forEach((pl, i) => mark(pl, lx + i * 48, M + 93, 40));
  const sx = L + 76, tw = pill(tag, R, M + 59, th.c, '#fff', 24);
  // Tên Page dài: thu nhỏ một chút, vẫn không vừa thì viết hai dòng (không cắt mất tên).
  const room = R - sx - tw - 20; let ns = 28; while (ns > 24 && width(shop, 800, ns) > room) ns--;
  if (width(shop, 800, ns) <= room) text(shop, sx, M + 60, '#fff', 800, ns);
  else { ns = 22; let nl = wrap(shop, room, 800, ns); while (nl.length > 2 && ns > 15) nl = wrap(shop, room, 800, --ns);
    [nl[0], nl.slice(1).join(' ')].filter(Boolean).forEach((t, i, a) => text(fit(t, room, 800, ns), sx, M + (a.length > 1 ? 46 + i * (ns + 5) : 60), '#fff', 800, ns)); }
  const lw = text(label, L, M + 122, '#fff', 600, 24); if (code) { text('·', L + lw + 8, M + 122, '#fff', 600, 24); whole(code, L + lw + 24, M + 122, th.a, 800, 24, lx - L - lw - 40); }
  whole(big, L, M + 212, 'url(#gold)', 800, 84, R - L);
  let y = M + 254 + 20;
  const hi = who ? hello.indexOf(who) : -1, he = hi < 0 ? 0 : hi + who.length + (/[,!]/.test(hello[hi + who.length] || '') ? 1 : 0);
  y = rich(hi < 0 ? [[hello, TK.ink]] : [[hello.slice(0, hi), TK.ink], [hello.slice(hi, he), TK.hot], [hello.slice(he), TK.ink]], L, y + 36, 700, 26, R - L, 36);
  if (steps) y = drawSteps(steps, y + 20);
  y = main(p, y + 14) + 14;
  const bg = th.stops ? 'url(#bg)' : th.bg;
  out.push(`<path d="M${M + 44} ${y + 24}H${W - M - 44}" stroke="${th.c}" stroke-width="4" stroke-dasharray="12 8" opacity=".35"/>`, ...[M, W - M].map(x => `<circle cx="${x}" cy="${y + 24}" r="24" fill="${bg}"/>`));
  const H = Math.ceil(stub(p, y + 60) + 34), stops = a => a.map((k, i) => `<stop offset="${i / (a.length - 1)}" stop-color="${k}"/>`).join('');
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="${W}" height="${H + M}" font-family="Be Vietnam Pro"><defs><clipPath id="head"><rect x="${M}" y="${M}" width="${W - M * 2}" height="254"/></clipPath><clipPath id="face"><circle cx="${L + 30}" cy="${M + 50}" r="30"/></clipPath>`
    + `<linearGradient id="gold" gradientUnits="userSpaceOnUse" x1="${L}" y1="0" x2="${L + 380}" y2="0"><stop offset="0" stop-color="${th.a}"/><stop offset="1" stop-color="${th.a2 || '#FF9F43'}"/></linearGradient>`
    + `<linearGradient id="logo" x1="1" y1="0" x2="0" y2="1">${stops(TKP.instagram.logo)}</linearGradient>${th.stops ? `<linearGradient id="bg" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="0" y2="${H + M}">${stops(th.stops)}</linearGradient>` : ''}</defs>`
    + `<rect width="${W}" height="${H + M}" fill="${bg}"/><rect x="${M}" y="${M}" width="${W - M * 2}" height="${H - M}" rx="28" fill="#fff"/>${out.join('')}</svg>`;
  const r = new Resvg(svg, { fitTo: { mode: 'zoom', value: 1.5 }, font: { fontBuffers: ttf, defaultFontFamily: 'Be Vietnam Pro' } });
  try { const im = r.render(); try { return im.asPng(); } finally { im.free(); } } finally { r.free(); }
}

// Báo giá khách tự đặt. q: báo giá trong kho; note đã lọc chữ bảo hành ở nơi gọi. Có tài khoản mà không tải được mã QR thì ném lỗi (nơi gọi gửi ảnh QR trơn).
// paid = { code, at }: đã nhận tiền và lên đơn (inv để trống, không hiện tài khoản nữa).
export async function quoteTicket(q, inv, note = '', paid = null) {
  // Gói VIP (cùng luật isVip của fb-admin): số lượng tính theo mỗi bài mới, không có lúc "chạy xong".
  const vip = l => /vip\s*(like|comment|cmt|bình luận)|theo tháng/i.test(`${l.displayName || ''} ${l.serviceName || ''}`);
  const who = q.customer?.name || 'bạn', lines = q.lines, items = lines.map(l => ({ name: l.displayName, link: l.link, service: l.serviceName })), pay = inv.bin && inv.acc;
  let qr = '';
  if (pay) { const b = await get(`https://img.vietqr.io/image/${inv.bin}-${encodeURIComponent(inv.acc)}-qr_only.png?amount=${Math.round(q.sell)}&addInfo=${encodeURIComponent(q.payCode)}&accountName=${encodeURIComponent(inv.holder || '')}`);
    if (b[0] !== 0x89 || b[1] !== 0x50) throw new Error('VietQR không trả ảnh PNG');
    qr = b64(b); }
  return ticket({ shop: q.pageName || inv.shop, face: q.face, items, tag: paid ? 'Đã nhận tiền' : 'Báo giá', code: paid ? paid.code : '#' + q.payCode, label: paid ? 'Đã thanh toán' : 'Tổng cần thanh toán', big: money(q.sell), who,
    steps: [['Báo giá', 'Thanh toán', ...(lines.every(vip) ? ['Kích hoạt', 'Bài mới tự lên'] : ['Đang chạy', 'Hoàn thành'])], paid ? 2 : 1],
    hello: paid ? `Shop nhận được tiền rồi nha ${who}, ${lines.every(vip) ? 'gói đang được kích hoạt' : 'đơn đang chạy'}!` : `Chào ${who}, shop gửi bạn báo giá nè!`,
    main: ({ th, L, R, text, wrap, width, fit, box, badge, sect, chip, row }, y) => { y = sect(lines.length > 1 ? `${lines.length} DỊCH VỤ` : 'DỊCH VỤ', y, th.c);
      lines.slice(0, 12).forEach((l, i) => { const tx = badge(items[i], y + 16), col = TKC[tkIcon(items[i])] || TK.ink; y += 46; const pw = text(money(l.sell), R, y, TK.hot, 800, 28, 'right');
        wrap(l.displayName || 'Dịch vụ', R - tx - pw - 20, 800, 28).forEach((t, j) => { if (j) y += 34; text(t, tx, y, col, 800, 28); });
        const unit = LABEL[metricOf(l.displayName || '')], qty = vip(l) ? `${vn(l.qty)} ${/comment|cmt|bình luận/i.test(l.displayName) ? 'bình luận' : 'like'} / bài mới` : unit ? `${vn(l.qty)} ${unit}` : 'SL ' + vn(l.qty);
        y += 36; if (l.link && text(fit(shortLink(l.link), R - tx, 600, 22), tx, y, th.c, 600, 22) > R - tx - width(qty, 800, 20) - 52) y += 38; // link dài: số lượng xuống dòng, không cắt link
        chip(qty, R, y, col === TK.ink ? TK.navy : col); y += 22; box(L, y, R - L, 2, 0, TK.line); });
      if (lines.length > 12) text(`… và ${lines.length - 12} dịch vụ khác (xem trong tin nhắn nha)`, L, y += 38, TK.gray, 600, 22);
      return lines.length > 1 ? row(`Tổng ${lines.length} dịch vụ`, money(q.sell), y + 42, TK.hot) : y; },
    stub: ({ th, L, R, out, text, whole, wrap, width, box, row, rich, sect, bye }, y) => {
      if (pay) { y = sect('QUÉT MÃ ĐỂ CHUYỂN KHOẢN', y - 14, TK.green) + 12; const rx = L + 270, tx = rx + 16;
        const rows = [['Ngân hàng', (BANKS.find(b => b[0] === String(inv.bin)) || [, String(inv.bin)])[1], TK.navy], ['Số tài khoản', String(inv.acc), TK.hot], inv.holder ? ['Chủ tài khoản', inv.holder, TK.purple] : null, ['Số tiền', money(q.sell), TK.green], ['Nội dung chuyển khoản', q.payCode, TK.orange]].filter(Boolean);
        const bh = Math.max(300, rows.length * 64), qy = y + (bh - 300) / 2;
        box(L + 2, qy + 2, 248, 248, 20, '#fff', th.c); out.push(`<image x="${L + 16}" y="${qy + 16}" width="220" height="220" xlink:href="data:image/png;base64,${qr}"/>`);
        text('Quét bằng app ngân hàng', L + 126, qy + 284, TK.green, 700, 19, 'center');
        rows.forEach(([k, v, col], i) => { const ry = y + i * 64 + (bh - rows.length * 64) / 2, last = i === rows.length - 1; box(rx, ry + 4, 5, 52, 2.5, col); text(k, tx, ry + 20, TK.gray, 600, 20);
          if (last) box(tx, ry + 26, Math.min(R - tx, width(v, 800, 26) + 24), 36, 8, TK.yellow);
          whole(v, last ? tx + 12 : tx, ry + 52, last ? TK.ink : col, 800, 26, R - tx - (last ? 24 : 0)); });
        y += bh + 10; }
      y = row(paid ? 'Lên đơn lúc' : 'Hạn thanh toán', time(paid ? paid.at : q.expiresAt), y + 28, paid ? TK.navy : TK.hot) + 12;
      if (note) { const nl = wrap('Lưu ý: ' + note, R - L - 36, 600, 20); y += 10; box(L, y, R - L, nl.length * 28 + 24, 14, '#FFF3C4'); rich([['Lưu ý:', TK.orange], [' ' + note, TK.ink]], L + 18, y + 33, 600, 20, R - L - 36, 28); y += nl.length * 28 + 28; }
      return bye(paid ? `Cảm ơn ${who} đã ủng hộ shop` : 'Chuyển khoản xong nhắn shop một tiếng nha', y); } });
}

// Báo hoàn thành. orders: [{ name, link, service, qty, got (đã lên), start, id, at (lúc xong) }]; đơn chạy một phần (got < qty) hiện đúng số đã lên, không ghi 100%.
export async function doneTicket({ shop, face, who = 'bạn', orders }) {
  const all = orders.map(o => ({ ...o, pct: o.qty ? Math.floor(o.got / o.qty * 100) : 100, full: o.got >= o.qty })), one = all.length === 1, full = all.every(m => m.full);
  const ids = [...new Set(all.map(o => o.id).filter(Boolean))], shown = all.slice(0, 12);
  return ticket({ shop, face, items: all, tag: 'Hoàn thành', code: ids.slice(0, 4).map(i => '#' + i).join(', ') + (ids.length > 4 ? ` +${ids.length - 4}` : ''), label: full ? 'Đã chạy đủ' : 'Đã chạy được',
    big: Math.floor(all.reduce((t, m) => t + m.pct, 0) / all.length) + '%', hello: `Đơn của ${who} chạy xong rồi nha!`, who, steps: full ? [['Nhận đơn', 'Đang chạy', 'Hoàn thành'], 3] : null,
    main: ({ th, L, R, out, text, wrap, fit, box, icon, badge, pill, sect, cells }, y) => { y = sect(one ? 'DỊCH VỤ' : `${all.length} DỊCH VỤ`, y, th.c);
      for (const m of shown) { const mt = tkPlat(m) ? TKP[tkPlat(m)] : th, sz = one ? 32 : 26, tx = one ? L : badge(m, y + 12);
        const sw = one ? 0 : pill(m.full ? 'Hoàn thành' : 'Một phần', R, y + 34, m.full ? '#fff' : TK.ink, m.full ? th.c : TK.yellow, 20) + 16;
        for (const t of wrap(m.name, R - tx - sw, 800, sz)) text(t, tx, y += 36, TKC[tkIcon(m)] || TK.ink, 800, sz);
        if (m.link) text(fit(shortLink(m.link), R - tx, 600, 22), tx, y += 32, th.c, 600, 22);
        y += 22; const w = R - L - 28, cx = L + 14 + w * m.pct / 100, k = tkIcon(m);
        box(L + 14, y + 27, w, 10, 5, mt.b); if (m.pct) box(L + 14, y + 27, w * m.pct / 100, 10, 5, mt.bar); box(cx - 32, y, 64, 64, 32, mt.a);
        if (k) icon(k, cx - 18, y + 14, 36, TK.ink); else out.push(`<path d="M${cx - 13} ${y + 33}l9 9l17 -19" fill="none" stroke="${TK.ink}" stroke-width="6" stroke-linecap="round" stroke-linejoin="round"/>`);
        y += 60;
        if (!one) { y += 30; const dw = text(vn(m.got), L, y, TK.green, 800, 24); text(`/ ${vn(m.qty)}`, L + dw + 7, y, TK.gray, 800, 24); text(m.pct + '%', R, y, th.c, 800, 24, 'right'); y += 22; continue; }
        if (m.start != null) y = cells([['Ban đầu', vn(m.start), TK.orange], ['Hiện tại', vn(m.start + m.got), TK.green], ['Mục tiêu', vn(m.start + m.qty), TK.purple]], y + 12) + 6;
      }
      if (all.length > shown.length) text(`… và ${all.length - shown.length} dịch vụ khác (xem trong tin nhắn nha)`, L, y += 38, TK.gray, 600, 22);
      return y; },
    stub: ({ row, bye }, y) => { const m = all[0];
      if (one) y = row('Đã lên', `${vn(m.got)} / ${vn(m.qty)} ${LABEL[metricOf(m.name)] || ''}`, y + 26, TK.green) + 18;
      y = row('Xong lúc', time(Math.max(...all.map(o => o.at))), y + 28, TK.navy) + 14;
      return bye(`Cảm ơn ${who}, cần thêm cứ nhắn shop nha`, y); } });
}

// ── Ảnh cảm ơn + nhờ giới thiệu (Văn chọn cả 8 mẫu 02/01/2027, gửi ngẫu nhiên), cùng mẫu với mobile/lib/ticket.dart thanksPng. ──
// t = { shop, face, who, last: đơn vừa xong { name, link, service, qty, id } | null, n: số đơn đã xong, qty: tổng lượt, paid: tổng tiền, since: lúc đơn đầu }.
export const OFFER = 'Cả hai được tặng thêm 10% số lượng cho một đơn';
export const refCode = who => String(who || '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[đĐ]/g, 'd').replace(/[^A-Za-z0-9]/g, '').toUpperCase().slice(0, 8) || 'BANBE';
const day = t => time(t).split(' ')[1];
const THANKS_THEMES = [null, { bg: '#E11D48', head: '#9F1239', c: '#BE123C', b: '#FFE4E6', a: TK.yellow, bar: '#E11D48' },
  { bg: '#1B2A5C', head: '#101A3D', c: '#1B2A5C', b: '#E3E8F7', a: TK.yellow, bar: '#1B2A5C' }, { bg: '#15803D', head: '#14532D', c: '#15803D', b: '#DCFCE7', a: TK.yellow, bar: '#15803D' }];

// Mẫu tự do (5–8): khung 720 rộng, draw vẽ rồi trả chiều cao.
async function freeCard(bg, defs, draw) {
  const { ttf, glyphs: G } = await loadKit(), o = [], W = 720;
  const esc = t => t.replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
  const clean = (t, w) => { const has = c => G[w].has(c.codePointAt(0)); return [...String(t ?? '').normalize('NFC')].map(c => has(c) ? c : [...c.normalize('NFKC')].filter(has).join('')).join('').replace(/\s+/g, ' ').trim(); };
  const width = (t, w, sz) => [...clean(t, w)].reduce((s, c) => s + G[w].get(c.codePointAt(0)), 0) * sz;
  const text = (t, x, y, col, w, sz, al = 'left') => { t = clean(t, w); o.push(`<text x="${x}" y="${y}" fill="${col}" font-weight="${w}" font-size="${sz}"${al === 'left' ? '' : ` text-anchor="${al === 'right' ? 'end' : 'middle'}"`}>${esc(t)}</text>`); return width(t, w, sz); };
  const whole = (t, x, y, col, w, sz, maxW, al) => { while (sz > 12 && width(t, w, sz) > maxW) sz--; return text(t, x, y, col, w, sz, al); };
  const lines = (t, maxW, w, sz) => { const r = ['']; for (const x of clean(t, w).split(' ')) { const n = r.at(-1) ? r.at(-1) + ' ' + x : x; if (r.at(-1) && width(n, w, sz) > maxW) r.push(x); else r[r.length - 1] = n; } return r; };
  // y = chân dòng đầu; trả chân dòng cuối.
  const para = (t, x, y, col, w, sz, maxW, gap, al) => { const ls = lines(t, maxW, w, sz); ls.forEach((s, i) => text(s, x, y + i * gap, col, w, sz, al)); return y + (ls.length - 1) * gap; };
  const box = (x, y, w, h, r, fill, stroke, lw = 4) => o.push(`<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${r}" fill="${fill}"${stroke ? ` stroke="${stroke}" stroke-width="${lw}"` : ''}/>`);
  const circ = (x, y, r, fill, stroke) => o.push(`<circle cx="${x}" cy="${y}" r="${r}" fill="${fill}"${stroke ? ` stroke="${stroke}" stroke-width="4"` : ''}/>`);
  const icon = (k, x, y, s, col, op = 1) => o.push(`<path d="${TKI[k]}" transform="translate(${x} ${y}) scale(${s / 24})" fill="${col}" fill-rule="evenodd"${op < 1 ? ` opacity="${op}"` : ''}/>`);
  const raw = t => o.push(t), under = t => o.unshift(t), first = t => [...clean(t, 800)][0]?.toUpperCase() || '?';
  const H = Math.ceil(draw({ W, width, text, whole, lines, para, box, circ, icon, raw, under, first }));
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${H}" font-family="Be Vietnam Pro"><defs>${defs}</defs><rect width="${W}" height="${H}" fill="${bg}"/>${o.join('')}</svg>`;
  const r = new Resvg(svg, { fitTo: { mode: 'zoom', value: 1.5 }, font: { fontBuffers: ttf, defaultFontFamily: 'Be Vietnam Pro' } });
  try { const im = r.render(); try { return im.asPng(); } finally { im.free(); } } finally { r.free(); }
}
const grad = (a, b, x2 = 0, y2 = 1) => `<linearGradient id="g" x1="0" y1="0" x2="${x2}" y2="${y2}"><stop offset="0" stop-color="${a}"/><stop offset="1" stop-color="${b}"/></linearGradient>`;

// pick: 0–7 (mặc định ngẫu nhiên).
export async function thanksTicket({ shop, face, who = 'bạn', last = null, n = 1, qty = 0, paid = 0, since = Date.now() }, pick = Math.floor(Math.random() * 8)) {
  shop = String(shop || '').trim() || 'Cửa hàng'; who = String(who || '').trim() || 'bạn';
  const code = last?.id ? '#' + last.id : '', ref = refCode(who), unit = last ? LABEL[metricOf(last.name || '')] || 'lượt' : '';
  const steps = (p, y, list, cols) => { list.forEach((t, i) => { y += 18; p.box(p.L, y, 48, 48, 24, cols[i]); p.text(String(i + 1), p.L + 24, y + 34, '#fff', 800, 24, 'center');
    const ls = p.wrap(t, p.R - p.L - 68, 700, 24); ls.forEach((s, j) => p.text(s, p.L + 68, y + 33 + j * 32, TK.ink, 700, 24)); y += Math.max(48, 14 + ls.length * 32); }); return y; };
  const shopBox = (p, y, col, bg) => { const ls = p.wrap(shop, p.R - p.L - 48, 800, 24); p.box(p.L, y, p.R - p.L, 66 + ls.length * 32, 18, bg); p.text('Tìm shop trên Facebook', p.L + 24, y + 38, TK.gray, 600, 20);
    ls.forEach((t, i) => p.text(t, p.L + 24, y + 74 + i * 32, col, 800, 24)); return y + 66 + ls.length * 32; };
  const note = (p, y, t, col, bg, bar) => { const ls = p.wrap(t, p.R - p.L - 60, 600, 22); p.box(p.L, y, p.R - p.L, ls.length * 32 + 36, 18, bg); p.box(p.L, y, 8, ls.length * 32 + 36, 4, bar);
    ls.forEach((s, i) => p.text(s, p.L + 32, y + 42 + i * 32, col, 600, 22)); return y + ls.length * 32 + 36; };
  const vé = a => ticket({ shop, face, who, items: [{ name: 'tim', link: last?.link }], theme: THANKS_THEMES[pick], ...a });
  switch (pick) {
    case 0: return vé({ tag: 'Cảm ơn', label: 'Đơn đã xong', code, big: 'Cảm ơn bạn!', hello: `Cảm ơn ${who} đã tin tưởng shop!`,
      main: (p, y) => steps(p, p.sect('NHỜ BẠN MỘT VIỆC NHỎ', y, p.th.c), ['Gửi tên shop cho bạn bè đang cần tăng like, follow', 'Bạn bè nhắn shop và nhắc tên bạn', OFFER], [TK.navy, TK.purple, TK.green]),
      stub: (p, y) => p.bye('Giới thiệu giúp shop nha, shop cảm ơn nhiều!', shopBox(p, y - 20, p.th.c, p.th.b) + 18) });
    case 1: return vé({ tag: 'Cảm ơn', label: code ? 'Đơn ' + code : 'Đơn của bạn', code: 'xong rồi', big: 'Thương lắm!', hello: `${who} ơi, cảm ơn bạn đã chọn shop nha!`,
      main: (p, y) => { if (last) { y = p.sect('ĐƠN CỦA BẠN', y, p.th.c) + 44; const cw = p.chip(`${vn(last.qty)} ${unit}`, p.R, y, TK.green); p.text(p.fit(last.name || 'Dịch vụ', p.R - p.L - cw - 16, 800, 28), p.L, y, TK.navy, 800, 28); y += 30; }
        y = note(p, p.sect('GỬI BẠN BÈ GIÚP SHOP', y + 10, p.th.c) + 12, `Mình hay dùng dịch vụ ở page "${shop}", làm nhanh, giá rẻ. Cần thì nhắn page, nhắc tên ${who} nha!`, TK.ink, '#FFF1F2', p.th.c);
        return note(p, y + 16, 'Bạn bè nhắc tên bạn khi đặt: ' + OFFER.toLowerCase(), TK.ink, '#FFF3C4', TK.orange); },
      stub: (p, y) => { p.text('Chép tin trên gửi bạn bè là được nè', p.L, y + 4, TK.gray, 600, 22); return p.bye('Có bạn giới thiệu là shop vui cả ngày!', y + 24); } });
    case 2: return vé({ tag: 'Khách quen', label: 'Mã giới thiệu của bạn', code: '', big: ref, hello: `Cảm ơn ${who} đã ủng hộ shop!`,
      main: (p, y) => steps(p, p.sect('CÁCH DÙNG MÃ', y, p.th.c), [`Gửi mã ${ref} cho bạn bè`, 'Bạn bè nhắn shop kèm mã khi đặt đơn', OFFER], [TK.orange, TK.purple, TK.green]),
      stub: (p, y) => p.bye('Cảm ơn bạn đã giới thiệu shop!', code ? p.row('Đơn vừa xong', code, y + 4, TK.navy) + 14 : y - 20) });
    case 3: return vé({ tag: 'Cảm ơn', label: 'Cùng shop', code: 'từ ' + day(since), big: `${vn(n)} đơn xong`, hello: `${who} ơi, shop cảm ơn bạn nhiều nha!`,
      main: (p, y) => { y = p.cells([['Đơn đã xong', vn(n), TK.navy], ['Lượt đã lên', vn(qty), TK.green], ['Đã ủng hộ', money(paid), TK.purple]], y + 20) + 20;
        const ls = p.wrap('Giới thiệu shop, bạn bè nhắc tên bạn: ' + OFFER.toLowerCase(), p.R - p.L - 48, 700, 24); p.box(p.L, y, p.R - p.L, 84 + ls.length * 34, 18, '#FFF3C4');
        p.text('Bạn bè cần tăng tương tác?', p.L + 24, y + 44, TK.orange, 800, 26); ls.forEach((t, i) => p.text(t, p.L + 24, y + 86 + i * 34, TK.ink, 700, 24)); return y + 84 + ls.length * 34; },
      stub: (p, y) => p.bye('Mỗi lời giới thiệu là một món quà cho shop', shopBox(p, y - 20, p.th.c, p.th.b) + 18) });
    case 4: return freeCard('url(#g)', grad('#FFE27A', '#FFB347'), p => {
      [[90, 120, 46, .9], [620, 90, 30, .6], [650, 300, 54, .8], [70, 420, 26, .5], [600, 560, 22, .5]].forEach(([x, y, s, op]) => p.icon('tim', x - s / 2, y - s / 2, s, TK.hot, op));
      p.text('CẢM ƠN', 360, 250, TK.ink, 800, 132, 'middle'); p.text('bạn nhiều lắm!', 360, 330, TK.hot, 800, 52, 'middle');
      p.circ(360, 440, 52, TK.blue, '#fff'); p.text(p.first(who), 360, 459, '#fff', 800, 52, 'middle'); p.whole(who, 360, 540, TK.ink, 800, 34, 600, 'middle');
      const ls = p.lines('Giới thiệu shop cho bạn bè giúp mình nha. Bạn bè nhắn page, nhắc tên bạn: ' + OFFER.toLowerCase() + '!', 520, 700, 24), sl = p.lines(shop, 540, 800, 19), h = 110 + ls.length * 34 + sl.length * 26 + 30;
      p.box(60, 584, 600, h, 30, '#fff'); p.text('Thấy shop làm ổn?', 360, 644, TK.blue, 800, 34, 'middle'); let y = p.para(ls.join(' '), 360, 694, TK.ink, 700, 24, 520, 34, 'middle');
      p.box(80, y + 22, 560, sl.length * 26 + 18, 20, '#FFE9A8'); p.para(shop, 360, y + 50, TK.orange, 800, 19, 540, 26, 'middle'); return 584 + h + 56; });
    case 5: return freeCard('#EEF3FF', grad('#0866FF', '#6B3CF5', 1, 1), p => {
      p.box(0, 0, 720, 200, 0, 'url(#g)'); p.text('Chia sẻ shop cho bạn bè', 360, 90, '#fff', 800, 44, 'middle'); p.whole(`Cảm ơn ${who} đã tin tưởng shop!`, 360, 144, TK.yellow, 700, 26, 640, 'middle');
      p.text('Bạn gửi bạn bè tin như này nè:', 60, 260, TK.gray, 700, 22);
      const bl = p.lines(`Ê, cần tăng like, follow thì nhắn page này nè, nhớ nhắc tên ${who} nha!`, 480, 700, 24); p.box(120, 290, 540, 56 + bl.length * 34, 30, '#0084FF'); p.para(bl.join(' '), 150, 340, '#fff', 700, 24, 480, 34);
      let y = 290 + 56 + bl.length * 34; p.circ(84, y - 24, 24, TK.yellow); p.text(p.first(who), 84, y - 15, TK.ink, 800, 24, 'middle');
      const sl = p.lines(shop, 370, 800, 22), top = y + 22, ch = Math.max(92, sl.length * 29 + 56); p.box(120, top, 540, ch + 100, 30, '#fff', '#D6E0F5', 2);
      p.circ(200, top + 30 + ch / 2 - 10, 46, TK.blue); p.text(p.first(shop), 200, top + 46 + ch / 2 - 10, '#fff', 800, 46, 'middle');
      p.para(shop, 266, top + 52, TK.ink, 800, 22, 370, 29); p.text('Trang Facebook · Tăng tương tác', 266, top + 52 + sl.length * 29 + 4, TK.gray, 600, 18);
      y = top + ch + 24; p.box(150, y, 480, 56, 16, '#E7F0FF'); p.icon('cmt', 284, y + 14, 28, '#0866FF'); p.text('Nhắn tin', 384, y + 38, '#0866FF', 800, 24, 'middle');
      y += 100; const ol = p.lines(OFFER + '. Shop chăm đơn của bạn bè chu đáo như đơn của bạn.', 540, 600, 22); p.box(60, y, 600, 104 + ol.length * 32, 26, '#fff');
      p.icon('tim', 90, y + 30, 34, TK.hot); p.text('Bạn bè nhắn page nhớ nhắc tên bạn', 138, y + 56, TK.hot, 800, 24); p.para(ol.join(' '), 90, y + 110, TK.ink, 600, 22, 540, 32);
      return y + 104 + ol.length * 32 + 40; });
    case 6: return freeCard('#F4EFE6', '', p => {
      p.text('Thư cảm ơn', 90, 150, TK.blue, 800, 56); p.box(90, 176, 90, 6, 3, '#FFB020'); p.circ(600, 150, 44, '#FFE4E6'); p.icon('tim', 578, 128, 44, TK.hot);
      p.whole(`Gửi ${who},`, 90, 246, TK.ink, 700, 28, 540);
      let y = p.para(`${code ? `Đơn ${code} đã chạy xong. ` : ''}Shop cảm ơn bạn đã chọn shop giữa rất nhiều nơi khác.`, 90, 300, '#2B3654', 600, 25, 540, 38);
      y = p.para('Nếu thấy shop làm tốt, bạn giới thiệu giúp shop cho bạn bè, người quen đang cần tăng tương tác nha. Bạn bè nhắn shop và nhắc tên bạn thì ' + OFFER.toLowerCase() + '.', 90, y + 60, '#2B3654', 600, 25, 540, 38);
      p.text('Thương mến,', 90, y + 80, TK.ink, 700, 26); y = p.para(shop, 90, y + 124, TK.blue, 800, 24, 540, 32);
      p.box(90, y + 50, 540, 60, 30, TK.blue); p.icon('tim', 132, y + 65, 30, TK.yellow); p.text('Giới thiệu shop giúp mình nha', 376, y + 90, '#fff', 800, 24, 'middle');
      const H = y + 150; p.under(`<rect x="40" y="40" width="640" height="${H - 80}" rx="24" fill="#FFFDF8" stroke="#E7DCC8" stroke-width="3"/><rect x="40" y="40" width="640" height="14" rx="7" fill="${TK.blue}"/>`);
      return H; });
    default: return freeCard('url(#g)', grad('#6D28D9', '#DB2777', 1, 1), p => {
      [[80, 80, 6], [640, 120, 8], [110, 300, 5], [620, 380, 6], [360, 60, 4], [660, 260, 4]].forEach(([x, y, r]) => p.circ(x, y, r, TK.yellow));
      p.circ(360, 230, 130, TK.yellow); p.circ(360, 230, 106, TK.purple); p.raw('<path d="M360 160l19 42 46 5-34 31 10 45-41-23-41 23 10-45-34-31 46-5z" fill="#FFD23F"/>');
      p.box(230, 340, 260, 52, 26, TK.hot); p.text('KHÁCH QUÝ', 360, 376, '#fff', 800, 26, 'middle');
      p.whole('Cảm ơn ' + who, 360, 470, '#fff', 800, 34, 620, 'middle'); p.text('đã đồng hành cùng shop!', 360, 516, '#E9D5FF', 700, 28, 'middle');
      const sl = p.lines(shop, 560, 800, 19); p.box(60, 570, 600, 290 + sl.length * 26, 30, '#fff'); p.text('Nhờ bạn một chút nha', 360, 630, TK.purple, 800, 30, 'middle');
      [['share', 'Giới thiệu shop cho bạn bè', TK.teal], ['cmt', 'Bạn bè nhắn page, nhắc tên bạn', TK.navy], ['tim', 'Cả hai được tặng thêm 10% số lượng', TK.hot]].forEach(([k, t, c], i) => {
        const y = 666 + i * 64; p.circ(120, y + 18, 26, c + '22'); p.icon(k, 104, y + 2, 32, c); p.whole(t, 164, y + 28, TK.ink, 700, 25, 480); });
      p.para(shop, 360, 880, TK.purple, 800, 19, 560, 26, 'middle'); return 570 + 290 + sl.length * 26 + 50; });
  }
}
