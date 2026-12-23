/* Phần tính toán thuần chép nguyên từ tiện ích Meta Assistant (sales.js, post-schedule.js, topic-library.js, template-stats.js)
 * để trang web cho kết quả giống hệt tiện ích. Không đụng DOM. */
window.Pure = (() => {
  'use strict';
  const STATUS = { new: 'Mới', shipping: 'Đang giao', done: 'Hoàn thành', returned: 'Hoàn hàng', cancelled: 'Đã hủy' };
  const DAY = 864e5;
  // Hạng khách theo đơn đã hoàn thành.
  const TIERS = [['vip', 'VIP', c => c.orders >= 5 || c.spent >= 5e6], ['loyal', 'Thân thiết', c => c.orders >= 2], ['new', 'Mới', () => true]];
  const DORMANT = 60 * DAY; // quá 60 ngày chưa mua lại → gợi ý chăm sóc

  // ── Phần thuần (có test) ─────────────────────────────────────────────────
  const n = v => Math.max(0, Number(v) || 0);
  // revenue: tiền thực thu; cost: giá vốn + ship shop trả. Hoàn hàng: mất phí ship; Đã hủy: không tính.
  function orderTotals(order) {
    const items = Array.isArray(order.items) ? order.items : [];
    const goods = items.reduce((sum, item) => sum + n(item.qty) * n(item.price), 0);
    const goodsCost = items.reduce((sum, item) => sum + n(item.qty) * n(item.cost), 0);
    if (order.status === 'cancelled') return { revenue: 0, cost: 0, profit: 0 };
    if (order.status === 'returned') return { revenue: 0, cost: n(order.shipCost), profit: -n(order.shipCost) };
    const revenue = Math.max(0, goods - n(order.discount)) + n(order.shipFee), cost = goodsCost + n(order.shipCost);
    return { revenue, cost, profit: revenue - cost };
  }
  const counted = order => ['done', 'returned'].includes(order.status); // đã chốt kết quả tiền
  function summarize(orders, from = -Infinity, to = Infinity) {
    const list = orders.filter(order => order.at >= from && order.at < to);
    const done = list.filter(counted).map(orderTotals);
    const revenue = done.reduce((s, t) => s + t.revenue, 0), cost = done.reduce((s, t) => s + t.cost, 0);
    const doneCount = list.filter(order => order.status === 'done').length;
    return {
      count: list.length, doneCount, revenue, cost, profit: revenue - cost,
      margin: revenue ? (revenue - cost) / revenue : 0,
      avgOrder: doneCount ? revenue / doneCount : 0,
      pending: list.filter(order => ['new', 'shipping'].includes(order.status)).reduce((s, o) => s + orderTotals(o).revenue, 0),
      cancelRate: list.length ? list.filter(order => ['cancelled', 'returned'].includes(order.status)).length / list.length : 0
    };
  }
  function rangeOf(period, now = Date.now()) {
    const today = new Date(now); today.setHours(0, 0, 0, 0);
    const t = today.getTime(), y = today.getFullYear(), m = today.getMonth();
    switch (period) {
      case 'today': return [t, t + DAY];
      case '7d': return [t - 6 * DAY, t + DAY];
      case '30d': return [t - 29 * DAY, t + DAY];
      case 'month': return [new Date(y, m, 1).getTime(), new Date(y, m + 1, 1).getTime()];
      case 'lastmonth': return [new Date(y, m - 1, 1).getTime(), new Date(y, m, 1).getTime()];
      default: return [-Infinity, Infinity];
    }
  }
  // Doanh thu + lời theo ngày; tối đa 62 cột, khoảng dài hơn gom theo tháng.
  function series(orders, from, to) {
    const done = orders.filter(order => counted(order) && order.at >= from && order.at < to);
    if (!done.length) return [];
    const start = Number.isFinite(from) ? from : Math.min(...done.map(o => o.at));
    const end = Number.isFinite(to) ? to : Date.now() + 1;
    const byMonth = end - start > 62 * DAY;
    const keyOf = at => { const d = new Date(at); return byMonth ? `${d.getMonth() + 1}/${d.getFullYear()}` : `${d.getDate()}/${d.getMonth() + 1}`; };
    const buckets = new Map();
    for (let d = new Date(start); d.getTime() < end; byMonth ? d.setMonth(d.getMonth() + 1, 1) : d.setDate(d.getDate() + 1)) buckets.set(keyOf(d.getTime()), { label: keyOf(d.getTime()), revenue: 0, profit: 0 });
    for (const order of done) { const b = buckets.get(keyOf(order.at)); if (b) { const t = orderTotals(order); b.revenue += t.revenue; b.profit += t.profit; } }
    return [...buckets.values()];
  }
  function topProducts(orders, from, to, limit = 8) {
    const map = new Map();
    for (const order of orders) {
      if (order.status !== 'done' || order.at < from || order.at >= to) continue;
      for (const item of order.items || []) {
        const name = String(item.name || '').trim(); if (!name) continue;
        const row = map.get(name.toLowerCase()) || { name, qty: 0, revenue: 0, profit: 0 };
        row.qty += n(item.qty); row.revenue += n(item.qty) * n(item.price); row.profit += n(item.qty) * (n(item.price) - n(item.cost));
        map.set(name.toLowerCase(), row);
      }
    }
    return [...map.values()].sort((a, b) => b.revenue - a.revenue).slice(0, limit);
  }
  const phoneKey = phone => String(phone || '').replace(/\D/g, '').replace(/^84/, '0');
  const customerKey = c => phoneKey(c?.phone) || String(c?.name || '').trim().toLowerCase();
  function loyalCustomers(orders, now = Date.now()) {
    const map = new Map();
    for (const order of [...orders].sort((a, b) => a.at - b.at)) {
      const key = customerKey(order.customer);
      if (!key || order.status !== 'done') continue;
      const row = map.get(key) || { key, name: '', phone: '', orders: 0, spent: 0, profit: 0, first: order.at, last: 0 };
      const t = orderTotals(order);
      row.name = order.customer.name || row.name; row.phone = order.customer.phone || row.phone; // lấy thông tin mới nhất
      row.orders++; row.spent += t.revenue; row.profit += t.profit; row.last = order.at;
      map.set(key, row);
    }
    return [...map.values()].map(row => {
      const [tier, tierLabel] = TIERS.find(([, , test]) => test(row));
      return { ...row, tier, tierLabel, dormant: now - row.last > DORMANT };
    }).sort((a, b) => b.spent - a.spent);
  }
  // Dữ liệu Meta (1.0.29.118): giai đoạn khách từ Trung tâm khách hàng tiềm năng (pageInsightsV1.pages[*].leads) +
  // trạng thái đơn / nhãn của từng khách đọc ở tab Hộp thư (metaCrmV1).
  const META_STATUSES = ['Đã đặt hàng', 'Đã thanh toán', 'Đã vận chuyển', 'Đã đặt lịch'];
  function metaSummary(crm = {}, insightPages = {}) {
    const pages = new Map();
    const pageRow = (id, name = '', avatar = '') => {
      const row = pages.get(id) || { id, name, avatar, stages: {}, leads: 0, statuses: {}, buyers: 0 };
      row.name = row.name || name; row.avatar = row.avatar || avatar;
      pages.set(id, row); return row;
    };
    for (const p of Object.values(insightPages || {})) {
      const row = pageRow(String(p.assetId || ''), p.name, p.avatar);
      for (const st of p.leads?.stages || []) { row.stages[st.name] = (row.stages[st.name] || 0) + st.count; row.leads += st.count; }
    }
    const statuses = {}, customers = [];
    for (const c of Object.values(crm || {})) {
      const row = pageRow(String(c.pageId || ''), c.pageName);
      const orders = (c.activity || []).filter(a => /đã đặt hàng\./i.test(a.text)).length;
      if (c.orderStatus) { statuses[c.orderStatus] = (statuses[c.orderStatus] || 0) + 1; row.statuses[c.orderStatus] = (row.statuses[c.orderStatus] || 0) + 1; }
      if (c.orderStatus || orders) { row.buyers++; customers.push({ name: c.name, pageId: String(c.pageId || ''), status: c.orderStatus || '', orders, labels: c.labels || [] }); }
    }
    const stages = {};
    for (const row of pages.values()) for (const [k, v] of Object.entries(row.stages)) stages[k] = (stages[k] || 0) + v;
    return { stages, leads: Object.values(stages).reduce((a, b) => a + b, 0), statuses, customers, pages: [...pages.values()].filter(r => r.leads || r.buyers) };
  }
  const csv = rows => '﻿' + rows.map(row => row.map(value => `"${String(value ?? '').replace(/"/g, '""')}"`).join(',')).join('\r\n');

  const DEFAULT_WINDOWS = '07:00–09:00, 11:00–13:00, 19:00–22:00'; // sáng đi làm · nghỉ trưa · tối (đông nhất)
  const MIN_LEAD = 35 * 60e3, MAX_LEAD = 74 * 864e5, STEP = 5 * 60e3, PAGE_GAP = 15 * 60e3;
  const WEEKDAYS = [[1, 'T2'], [2, 'T3'], [3, 'T4'], [4, 'T5'], [5, 'T6'], [6, 'T7'], [0, 'CN']];
  // "07:00–09:00, 11h-13h, 19:30-22" → [[420, 540], [660, 780], [1170, 1320]] (phút trong ngày)
  const parseWindows = text => [...String(text || '').matchAll(/(\d{1,2})(?:[:h.](\d{2})|h)?\s*[-–—]\s*(\d{1,2})(?:[:h.](\d{2})|h)?/g)]
    .map(m => [Number(m[1]) * 60 + Number(m[2] || 0), Number(m[3]) * 60 + Number(m[4] || 0)])
    .filter(([start, end]) => start >= 0 && end <= 1440 && end > start).sort((x, y) => x[0] - y[0]);
  const hhmm = min => `${String(Math.floor(min / 60)).padStart(2, '0')}:${String(min % 60).padStart(2, '0')}`;
  const windowsLabel = list => list.map(([start, end]) => `${hhmm(start)}–${hhmm(end)}`).join(', ');
  const dayKeyOf = at => { const d = new Date(at); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };
  const roundStep = at => Math.round(at / STEP) * STEP;

  // Với mỗi ngày đã tick và mỗi Page: đủ "số bài/ngày" (trừ bài đã có trong hàng chờ ngày đó), đúng ngày trong tuần của Page.
  // Giờ ngẫu nhiên trong các khung tương tác (mỗi bài một khung khác nhau nếu đủ khung), bước 5 phút;
  // cùng Page cách nhau ≥ 1 giờ, khác Page cách nhau ≥ 15 phút, sau hiện tại ≥ 45 phút.
  // Ngày đăng đã chọn còn dùng được (hôm nay trở đi). Hết ngày nào → 14 ngày tới. Ngày đã qua không còn hiện trên lịch chọn,
  // nên giữ lại sẽ khiến "Xếp giờ tự động" xếp 0 bài mà người dùng không thấy lý do.
  function activeDays(days, now = Date.now(), span = 14) {
    const today = dayKeyOf(now), chosen = [...new Set((days || []).filter(d => typeof d === 'string' && d >= today))].sort();
    return chosen.length ? chosen : Array.from({ length: span }, (_, d) => dayKeyOf(now + d * 864e5));
  }
  function planTimes(pages, days, queue = [], now = Date.now(), rand = Math.random) {
    const live = queue.filter(item => item.status !== 'error');
    const taken = live.map(item => item.at);
    const plan = [];
    const today = dayKeyOf(now);
    pages = pages.map(p => ({ ...p, cfg: { ...p.cfg, days: (p.cfg.days || []).filter(d => d >= today) } }));
    const allDays = [...new Set([...days, ...pages.flatMap(({ cfg }) => cfg.days || [])])].filter(d => d >= today).sort();
    for (const day of allDays) {
      const [y, m, d] = day.split('-').map(Number);
      const weekday = new Date(y, m - 1, d).getDay();
      for (const { key, cfg } of pages) {
        // Page có ngày riêng: đăng đúng các ngày đã tick cho Page đó. Không có: ngày chung + lọc ngày trong tuần.
        const allowed = cfg.days?.length ? cfg.days.includes(day) : days.includes(day) && cfg.weekdays.includes(weekday);
        if (!allowed || !cfg.windows.length) continue;
        const mine = live.filter(item => item.pageKey === key && dayKeyOf(item.at) === day).map(item => item.at);
        const order = [...cfg.windows].sort(() => rand() - 0.5);
        for (let n = 0, need = cfg.perDay - mine.length; n < need; n++) {
          const [start, end] = order[n % order.length];
          let at = 0;
          for (let tries = 0; tries < 40 && !at; tries++) {
            const candidate = new Date(y, m - 1, d, 0, start + 5 * Math.floor(rand() * (Math.floor((end - start) / 5) + 1))).getTime();
            if (candidate < now + MIN_LEAD + 10 * 60e3 || mine.some(t => Math.abs(t - candidate) < 3600e3) ||
              taken.some(t => Math.abs(t - candidate) < PAGE_GAP)) continue;
            at = candidate;
          }
          if (at) { mine.push(at); taken.push(at); }
          plan.push({ key, day, at });
        }
      }
    }
    return plan;
  }


  const DEFAULT_TOPICS = [{id:MetaAIProtocol.WORKFLOW,title:'Marketing từ Reddit',dayLabel:'Mỗi lần tạo',postPrompt:MetaAIProtocol.POST_PROMPT,imagePrompt:MetaAIProtocol.IMAGE_PROMPT}];

  const CONVERTED = /đã chuyển đổi/i;

  // Thuần: gộp lượt gửi + khách chuyển đổi cho từng mẫu, sắp theo lượt gửi.
  function summarize_tpl(stats, crm) {
    const converted = key => { const c = crm?.[key]; return !!c && (CONVERTED.test(c.stage || '') || (c.labels || []).some(l => CONVERTED.test(l))); };
    return Object.entries(stats || {}).map(([id, s]) => {
      const customers = s.customers || [];
      const won = customers.filter(converted).length;
      return { id, title: s.title || 'Mẫu tin', sent: s.sent || 0, customers: customers.length, won, rate: customers.length ? Math.round(won / customers.length * 100) : 0, lastAt: s.lastAt || 0 };
    }).sort((a, b) => b.sent - a.sent || b.won - a.won);
  }

  // ── Máy chủ dịch vụ cần UID thay cho link (giống mobile/lib/fbuid.dart) ──
  // Ghi chú kiểu "link hoặc UID" thì link vẫn dùng được → không tính là cần UID.
  const UID = /\buid\b/i;
  const wantsUid = (name, notes) => { const t = String(notes || '').replace(/<style[\s\S]*?<\/style>/gi, ' ').replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ');
    return UID.test(name || '') || UID.test(t) && !/(link|url)\s*(hoặc|hay|\/|,)\s*uid|uid\s*(hoặc|hay|\/|,)\s*(link|url)|(không|ko)\s[^.!]{0,20}uid/i.test(t); };
  const POST_KEYS = ['story_fbid', 'fbid', 'v', 'multi_permalinks'];
  const fbUrl = link => { try { const u = new URL(/^https?:\/\//i.test(link) ? link : 'https://' + link); return /(^|\.)(facebook\.com|fb\.com|fb\.me|fb\.watch)$/i.test(u.hostname) ? u : null; } catch { return null; } };
  const isComment = u => u.searchParams.has('comment_id') || u.searchParams.has('reply_comment_id');
  // UID có sẵn trong link; chỉ gõ số thì chính là UID; không có → ''.
  function linkUid(link) {
    link = String(link || '').trim(); if (/^\d{5,30}$/.test(link)) return link;
    const u = fbUrl(link); if (!u || isComment(u)) return ''; // link bình luận: số trong link là mã bài, gửi đi sẽ chạy nhầm vào bài
    const num = v => (String(v || '').match(/^(?:\d+_)?(\d{5,30})$/) || [])[1] || '';
    for (const k of POST_KEYS) if (u.searchParams.has(k)) return num(u.searchParams.get(k)); // link bài: không lấy nhầm id người đăng
    const segs = u.pathname.split('/').filter(Boolean);
    if (!segs.length || segs[0] === 'share') return '';
    return num(segs[0] === 'profile.php' ? u.searchParams.get('id') : segs[segs.length - 1]);
  }
  // UID từ mã nguồn trang Facebook công khai; chỉ nhận dấu hiệu gắn đúng trang, không chắc → ''.
  function uidFromHtml(html, link) {
    const from = fbUrl(link); if (from && isComment(from)) return '';
    const meta = re => ((html.match(re) || [])[1] || '').replace(/&amp;/g, '&');
    const u = fbUrl(meta(/<meta[^>]+property="og:url"[^>]+content="([^"]+)"/i) || meta(/<link[^>]+rel="canonical"[^>]+href="([^"]+)"/i) || link); if (!u) return '';
    const direct = linkUid(u.href); if (direct) return direct;
    const only = re => { const ids = new Set([...html.matchAll(re)].map(m => m[1])); return ids.size === 1 ? [...ids][0] : ''; };
    const segs = u.pathname.split('/').filter(Boolean);
    if (POST_KEYS.some(k => u.searchParams.has(k)) || segs.some(s => /^(posts|permalink|permalink\.php|story\.php|videos|reel|photos?|photo\.php|watch)$/.test(s)) || /\/share\/[pvr]\//.test(link))
      return only(/"post_id":"(\d{5,30})"/g);
    if (segs.length !== 1 && !(segs.length === 2 && segs[0] === 'groups')) return ''; // tin, album, sự kiện…: mã trong trang là của chủ trang
    const app = only(/content="fb:\/\/(?:profile|page|group)\/(?:\?id=)?(\d{5,30})/g); if (app) return app;
    const v = segs[segs.length - 1].replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    return (html.match(new RegExp(`"userVanity":"${v}"[^{}]{0,200}"userID":"(\\d{5,30})"`, 'i')) || html.match(new RegExp(`"userID":"(\\d{5,30})"[^{}]{0,200}"userVanity":"${v}"`, 'i')) || [])[1] || '';
  }
  const fbLink = link => !!fbUrl(link);
  // Quy tắc bot khớp đầu tiên, như máy chủ (server/fb-webhook.ts matchRule): sửa một bên thì sửa cả bên kia.
  const foldText = s => String(s || '').toLowerCase().normalize('NFC').replace(/\s+/g, ' ').trim();
  function matchRule(rules, text, { pageId, postId } = {}) {
    const t = foldText(text), own = r => (r.page_id ? 1 : 0) + (r.post_id ? 1 : 0);
    return rules.filter(r => r.enabled && (!r.page_id || String(r.page_id) === String(pageId)) && (!r.post_id || r.post_id === postId))
      .sort((a, b) => ((Number(b.priority) || 0) - (Number(a.priority) || 0)) || own(b) - own(a))
      .find(r => !r.keywords?.length || r.keywords.some(k => k && (r.match === 'exact' ? t === foldText(k) : t.includes(foldText(k))))) || null;
  }
  // ── Tin tự động không được nhắc tới bảo hành (Văn yêu cầu 23/12/2026) ──
  // Bỏ câu có nhắc; câu có giá / link / mã đơn thì chỉ bỏ cụm bảo hành, giữ phần còn lại. Trả '' khi không còn gì.
  // Đoạn này chép y hệt ở js/lib/pure.js, server/fb-webhook.ts, server/fb-admin.ts (test no-warranty so 3 bản).
  const WARR = /bảo\s*hành|bao\s+hanh|(?<![\p{L}\d])k?bh(?=\s*\d|[^\p{L}\d]*$)|bù\s+(?:lại\s+)?miễn\s+phí|tụt[^.!?\n]{0,30}\sbù(?!\p{L})|cam\s+kết\s+không\s+tụt/imu;
  const WARR_PHRASE = /(?:(?<!\p{L})(?:đã|có|được|kèm|gồm|không|và)\s+)*(?:bảo\s*hành|bao\s+hanh|(?<![\p{L}\d])k?bh(?=\s*\d|[^\p{L}\d]*$)|bù\s+(?:lại\s+)?miễn\s+phí|cam\s+kết\s+không\s+tụt)(?:\s*(?:trọn đời|dài hạn|rõ ràng|tụt giảm|(?:trong\s+)?\d+\s*(?:ngày|tháng|năm|d|h)(?!\p{L})|trong thời gian bảo hành))*/giu;
  const WARR_KEEP = /\d[\d.,]*\s*(?:đ|k|vnđ|vnd|₫)(?!\p{L})|https?:\/\/|(?<!\p{L})(?:DV[A-Z0-9]{4,}|STK|SL\s*\d)/iu;
  function noWarranty(text) {
    const src = String(text ?? ''), s = src.normalize('NFC');
    if (!WARR.test(s)) return src;
    const strip = x => x.split(/(?<=,)\s+/).map(c => !WARR.test(c) ? c : WARR_KEEP.test(c) ? c.replace(WARR_PHRASE, '') : '').filter(c => c.trim()).join(' ');
    const line = l => {
      if (!WARR.test(l)) return l;
      l = l.replace(/\s*\(([^()]*)\)/g, (m, x) => { if (!WARR.test(x)) return m; const k = strip(x).replace(/[\s,;]+$/, ''); return k ? ` (${k})` : ''; });
      if (!WARR.test(l)) return l;
      // Một câu kết thúc bằng . ! ? hoặc biểu tượng cảm xúc; gạch nối " - " ngăn các ý trong dòng quảng cáo.
      const out = l.split(/(?<=[.!?…]|\p{Extended_Pictographic}\uFE0F?)\s+/u).flatMap(x => WARR_KEEP.test(x) ? [strip(x)] : x.split(/\s+(?=[-–—]\s)/).filter(c => !WARR.test(c)))
        .filter(x => x.trim()).join(' ').replace(/ {2,}/g, ' ').replace(/\s+([,;:.])/g, '$1').replace(/·(?:\s*·)+/g, '·').replace(/^\s*[-–—]\s+(?=\p{L})/u, '').replace(/[\s,;·–—-]+$/, '');
      return /[\p{L}\d]/u.test(out) ? out : null;
    };
    return s.split('\n').map(line).filter(l => l !== null).join('\n').replace(/\n{3,}/g, '\n\n').trim();
  }
  // Tên nút / tiêu đề ngắn: đổi chữ, không bỏ nút.
  const noWarrantyTitle = t => String(t ?? '').normalize('NFC').replace(/bảo\s*hành(?:\s+đơn(?:\s+hàng)?)?/giu, 'Hỗ trợ đơn');
  // ── hết đoạn chép chung ──
  // Khớp nhãn khách giữa app và Business Suite. before = nhãn trên Meta lần khớp trước (chưa có = gộp cả hai bên, không gỡ gì).
  function mergeLabels(app, meta, before) {
    const has = (list, l) => list.some(x => foldText(x) === foldText(l));
    const gone = (before || []).filter(l => !has(meta, l)); // vừa gỡ trên Business Suite
    const labels = [...app.filter(l => !has(gone, l)), ...meta.filter(l => !has(app, l) && !has(before || [], l))];
    return { labels, gone, add: labels.filter(l => !has(meta, l)), remove: meta.filter(l => !has(labels, l)) };
  }
  // So n ngày cuối với n ngày ngay trước. total: số tích luỹ (vd tổng theo dõi) → lấy chênh lệch đầu / cuối kỳ. pct null = kỳ trước bằng 0.
  function periodChange(daily, n, total = false) {
    const L = daily.length, part = (a, b) => { a = Math.max(0, a); b = Math.max(0, b); if (b <= a) return 0;
      return total ? daily[b - 1] - daily[a > 0 ? a - 1 : a] : daily.slice(a, b).reduce((t, v) => t + v, 0); };
    const cur = part(L - n, L), prev = part(L - 2 * n, L - n);
    return { cur, prev, pct: prev ? (cur - prev) / Math.abs(prev) * 100 : null };
  }
  // Kế hoạch tuần bắt đầu [from] (Chủ nhật), 6 nhiệm vụ như Business Suite. Danh sách null = Facebook không cho đọc.
  // ok: true xong, false chưa, null không biết. Số bài mục tiêu do Facebook giao, app không đọc được nên không tính xong.
  function weekPlan(from, { posts, ads, stories, instagram, msg, visits }) {
    const to = new Date(from.getFullYear(), from.getMonth(), from.getDate() + 7), key = d => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
    const inWeek = l => l.filter(t => t >= from && t < to).length, inDays = d => d >= key(from) && d < key(to), any = l => l ? inWeek(l) > 0 : null;
    let known = false, started = 0, replied = 0;
    (msg?.days || []).forEach((d, i) => { if (inDays(d)) { known = true; started += msg.started[i] || 0; replied += msg.replied[i] || 0; } });
    const rate = started ? replied / started * 100 : null;
    return [{ id: 'ad', title: 'Đăng một quảng cáo', ok: any(ads) },
      { id: 'post', title: 'Đăng bài viết trên Facebook', ok: null, note: posts ? `Đã đăng ${inWeek(posts)} bài · số bài mục tiêu do Facebook giao, xem trong Business Suite` : '' },
      { id: 'story', title: 'Đăng một tin trên Facebook', ok: any(stories) }, { id: 'ig', title: 'Kết nối với Instagram', ok: instagram ?? null },
      { id: 'reply', title: 'Duy trì tỷ lệ phản hồi từ 90%', ok: known ? rate == null || rate >= 90 : null, note: !known ? '' : rate == null ? 'Chưa có cuộc trò chuyện mới' : `${Math.round(rate)}%` },
      { id: 'visit', title: 'Truy cập vào phần thông tin chi tiết', ok: (visits || []).some(inDays) }];
  }
  return { noWarranty, noWarrantyTitle, matchRule, mergeLabels, periodChange, weekPlan, fbLink, wantsUid, linkUid, uidFromHtml, STATUS, orderTotals, summarize, rangeOf, series, topProducts, loyalCustomers, customerKey, phoneKey, csv,
    DEFAULT_WINDOWS, WEEKDAYS, MIN_LEAD, parseWindows, windowsLabel, hhmm, dayKeyOf, activeDays, planTimes, DEFAULT_TOPICS, summarizeTemplates: summarize_tpl };
})();
