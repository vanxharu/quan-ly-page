/* Lưu theo tài khoản Facebook: đơn hàng + báo giá dịch vụ (gộp giữa các máy), tin mẫu (+ nhóm, thẻ, biến mặc định), gói bán / bảng giá / API key dịch vụ, tài khoản ngân hàng hoá đơn,
 * kế hoạch tự động + Telegram, thông tin shop cho AI, cài đặt hộp thư, cài đặt lịch đăng.
 * Đăng nhập Facebook ở máy nào (hoặc sau khi xoá dữ liệu, cài lại app) cũng tự khôi phục, không phải làm lại từ đầu.
 * Hai nơi lưu: file trên máy (app Windows, mã hoá bằng khoá Windows) + máy chủ (bảng user_vault, hàm fb-admin xác minh token Facebook).
 * Mỗi phần có mốc giờ sửa; khi đăng nhập lấy bản mới nhất trong 3 nơi (trên app, file, máy chủ); sửa trên app → lưu lại sau 3 giây. */
(() => {
  const META = 'vaultMetaV1'; // { user, at: { tpl, vars, svc } }
  // Danh sách (đơn hàng, báo giá): GỘP giữa các máy theo id (bản sửa sau thắng), không ghi đè cả danh sách.
  // Xoá trên một máy → ghi id vào "gone" để máy khác cũng xoá (không hồi sinh báo giá đã chuyển thành đơn → tránh tạo đơn 2 lần).
  const GONE = 'vaultGoneV1', GONE_DAYS = 90;
  const stamp = x => Number(x?.updatedAt || x?.at || 0);
  // to/from: đổi dạng lưu trên máy ↔ danh sách có id (nhãn khách lưu dạng bảng khoá → khách).
  const listPart = (key, name, to = x => x || [], from = x => x) => ({ name, keys: [key], list: true,
    get: async () => ({ items: to(await DB.get(key, null)), gone: (await DB.get(GONE, {}))[key] || {} }),
    setItems: items => DB.set(key, from(items)),
    set: async v => { const g = await DB.get(GONE, {}); await DB.set(GONE, { ...g, [key]: v?.gone || {} }); await DB.set(key, from(v?.items || [])); },
    empty: v => !v?.items?.length && !Object.keys(v?.gone || {}).length });
  // Khách đã xoá khỏi danh sách mà sau đó được gắn nhãn / ghi chú tay lại thì sống lại (id khách có dấu |); đơn, báo giá đã xoá thì không.
  const revived = (x, t) => String(x.id).includes('|') && stamp(x) > t && !!(x.manualLabels?.length || x.notes?.length || x.stage || x.orderStatus);
  function mergeList(a, b) {
    const gone = { ...(a?.gone || {}) }; for (const [id, t] of Object.entries(b?.gone || {})) gone[id] = Math.max(gone[id] || 0, t);
    const old = Date.now() - GONE_DAYS * 864e5; for (const id in gone) if (gone[id] < old) delete gone[id];
    const by = new Map(); for (const x of [...(a?.items || []), ...(b?.items || [])]) { if (!x?.id || gone[x.id] && !revived(x, gone[x.id])) continue; const c = by.get(x.id); if (!c || stamp(x) > stamp(c)) by.set(x.id, x); }
    const order = new Map((a?.items || []).map((x, i) => [x.id, i]));
    return { items: [...by.values()].sort((x, y) => (order.get(x.id) ?? 1e9) - (order.get(y.id) ?? 1e9) || stamp(x) - stamp(y)), gone };
  }
  const PARTS = {
    orders: listPart('shopOrdersV1', 'đơn hàng (Bán hàng, Dịch vụ)'),
    quotes: listPart('svcQuotesV1', 'báo giá dịch vụ'),
    // Nhãn, ghi chú, giai đoạn khách (dùng chung với app Android).
    crm: listPart('metaCrmV1', 'nhãn & ghi chú khách',
      m => Object.entries(m || {}).map(([id, c]) => ({ ...c, id, updatedAt: Math.max(c.updatedAt || 0, c.readAt || 0) })),
      items => Object.fromEntries(items.map(({ id, ...c }) => [id, c]))),
    // "gone" = mẫu đã xoá (như danh sách), để gộp từng mẫu với bản điện thoại (mergeTpl).
    tpl: { name: 'tin mẫu', keys: ['templates', 'categories', 'tags'], setItems: items => DB.set('templates', items),
      get: async () => ({ gone: (await DB.get(GONE, {})).templates || {}, templates: await DB.get('templates', []), categories: await DB.get('categories', []), tags: await DB.get('tags', []) }),
      set: async v => { await DB.set(GONE, { ...(await DB.get(GONE, {})), templates: v?.gone || {} }); for (const k of ['templates', 'categories', 'tags']) if (Array.isArray(v?.[k])) await DB.set(k, v[k]); },
      empty: v => !v?.templates?.length },
    vars: { name: 'biến mẫu tin', keys: ['settings'],
      get: async () => (await DB.get('settings', {})).templateVars || {},
      set: async v => { await DB.set('settings', { ...(await DB.get('settings', {})), templateVars: v || {} }); App.templateVars = v || {}; },
      empty: v => !Object.values(v || {}).some(Boolean) },
    svc: { name: 'gói bán, bảng giá, API key, tài khoản ngân hàng', keys: ['svcSettingsV1'],
      get: async () => DB.get('svcSettingsV1', {}),
      set: async v => DB.set('svcSettingsV1', v || {}),
      empty: v => !v?.apiKey && !v?.packages?.length && !v?.invoice?.acc && !Object.keys(v?.prices || {}).length },
    // Máy chủ gốc / con theo cảm xúc (like, love…) đọc từ web Baostar trên app Windows: app điện thoại dùng để chọn cảm xúc.
    // Chỉ PC ghi (set không làm gì): bản đầy đủ của danh mục web vẫn nằm trên máy.
    svcweb: { name: 'nhóm cảm xúc dịch vụ', keys: ['svcWebCatalogV1'],
      get: async () => { const c = await DB.get('svcWebCatalogV1', null);
        return { at: c?.at || 0, list: (c?.list || []).filter(w => w.parent || w.child).map(w => ({ id: String(w.id), parent: String(w.parent || ''), child: String(w.child || '') })),
          uid: (c?.list || []).filter(w => Pure.wantsUid(w.name, w.notes)).map(w => String(w.id)) }; }, // máy chủ ghi chú cần UID
      set: async () => {},
      empty: v => !v?.list?.length },
    // Kế hoạch tự động + Telegram (bot token, Chat ID, báo cáo…). Bật/tắt kế hoạch và mở cùng Windows giữ riêng từng máy: 2 máy không cùng chạy.
    auto: { name: 'kế hoạch tự động & Telegram', keys: ['autoPlanV1'],
      get: async () => { const { on, sys, ...v } = await DB.get('autoPlanV1', {}); return v; },
      set: async v => { const { on, sys } = await DB.get('autoPlanV1', {}); await DB.set('autoPlanV1', { ...(v || {}), on: !!on, ...(sys ? { sys } : {}) }); },
      empty: v => !Object.keys(v || {}).length },
    ...Object.fromEntries([['shop', 'aiShopV1', 'thông tin shop cho AI'], ['inbox', 'inboxSettingsV1', 'cài đặt hộp thư'], ['plan', 'fbScheduleSettingsV1', 'cài đặt lịch đăng'],
      ['followup', 'followupV1', 'nhắc khách chưa chuyển khoản'], ['donenotify', 'donenotifyV1', 'báo khách khi đơn hoàn thành']]
      .map(([k, key, name]) => [k, { name, keys: [key], get: async () => DB.get(key, {}), set: async v => DB.set(key, v || {}), empty: v => !Object.keys(v || {}).length }]))
  };
  const V = App.vault = { user: '', name: '', state: '', error: '', cloud: '', at: 0 };
  let applying = false, pushTimer = 0, last = {}, pulledAt = 0, triedAt = 0;
  const sb = () => App.server?.sb;
  const redraw = () => { try { if (App.current?.() === 'settings') App.tabs.settings?.refresh?.(); } catch {} };
  // Máy chủ bị khoá (402): nhớ lần đồng bộ cuối, để biết báo giá nào điện thoại cũng có (có từ trước lúc khoá).
  // Văn chọn 24/12/2026: lúc khoá chỉ điện thoại tạo đơn từ báo giá cũ, máy tính không tạo (hai máy không thấy đơn của nhau).
  const LOCK = 'vaultLockV1', FIRST_LOCK = Date.parse('2026-12-24T00:00:00+07:00'); // bản đầu có tính năng này chạy khi máy chủ đã khoá từ hôm đó
  async function noteLock(on) {
    const s = await DB.get(LOCK, {});
    if (on) { if (!s.locked) await DB.set(LOCK, { ...s, locked: true, since: s.ok || FIRST_LOCK }); }
    else await DB.set(LOCK, { ...s, ok: Date.now(), locked: false, ...(s.locked ? { until: Date.now() } : {}) });
  }
  // Đang khoá? Hỏi lại máy chủ trước khi trả lời, để vừa mở lại là dùng được ngay.
  V.locked = async () => { if ((await DB.get(LOCK, {})).locked) await pull().catch(() => {}); return !!(await DB.get(LOCK, {})).locked; };
  // Tạo đơn từ báo giá q trên máy tính: { block } = không được; { ask } = máy chủ mới mở lại, điện thoại có thể đã tạo mà chưa đồng bộ; null = được.
  // Máy này để lâu (cửa sổ ẩn, máy ngủ) thì kho đang cũ: điện thoại / máy chủ có thể đã tạo đơn, hoặc máy chủ vừa bị khoá mà chưa biết
  // → đồng bộ trước rồi mới xét. Báo giá vừa lập hoặc vừa đồng bộ trong 1 phút thì không hỏi lại máy chủ.
  // true = kho trên máy này đã khớp máy chủ trong 1 phút gần đây (cũ hơn thì đồng bộ ngay, chờ tối đa 10 giây); false = không chắc.
  V.fresh = async () => {
    if (!App.userToken || Date.now() - pulledAt <= 60e3) return true;
    if ((await DB.get(LOCK, {})).locked) return false;
    toast('Đang xem máy khác vừa tạo đơn chưa…', 4000);
    return await Promise.race([V.syncNow().then(() => true), new Promise(r => setTimeout(() => r(false), 10e3))]) && Date.now() - pulledAt <= 60e3;
  };
  V.orderGate = async q => {
    const fresh = Date.now() - q.at <= 60e3 || await V.fresh();
    const locked = await V.locked(), s = await DB.get(LOCK, {});
    const unsure = locked || fresh ? null : { ask: 'Chưa đồng bộ được với máy chủ nên không biết điện thoại đã tạo đơn cho báo giá này chưa.\n\nXem app điện thoại hoặc Lịch sử đơn trên Baostar trước, không thì có thể bị trừ tiền 2 lần. Vẫn tạo đơn ngay?' };
    if (!s.since || Number(q.at) > s.since) return unsure;
    if (locked) return { block: 'Máy chủ đang bị khoá: báo giá có từ trước lúc khoá chỉ tạo đơn trên điện thoại, để không bị trừ tiền 2 lần. Điện thoại không có báo giá này thì lập báo giá mới.' };
    return Date.now() - (s.until || 0) < 3 * 864e5 ? { ask: 'Máy chủ vừa mở lại. Điện thoại có thể đã tạo đơn cho báo giá này lúc máy chủ khoá.\n\nMở app điện thoại, đợi đồng bộ, rồi bấm Đồng bộ ngay ở Cài đặt trên máy tính. Vẫn tạo đơn ngay?' } : unsure;
  };
  async function cloud(action, extra = {}) {
    if (!sb()) throw new Error('Không kết nối được máy chủ.');
    const { data, error } = await sb().functions.invoke('fb-admin', { body: { action, userToken: App.userToken, ...extra } });
    if (error?.context?.status === 402) await noteLock(true); else if (!error) await noteLock(false);
    if (error) { let msg = App.server.limitError?.(error) || error.message; try { msg = (await error.context.json()).error || msg; } catch {} throw new Error(msg); }
    if (data?.error) throw new Error(data.error);
    return data;
  }
  // Bản sao kho trên máy chủ (giữ trong bộ nhớ): gửi mốc từng phần đã có để máy chủ chỉ trả phần đổi, không tải lại vài MB ảnh tin mẫu mỗi lần.
  let copy = { user: '', data: {} };
  const have = () => Object.fromEntries(Object.entries(copy.data).map(([k, v]) => [k, v?.at]));
  async function pull() {
    if (copy.user !== V.user) copy = { user: V.user, data: {} };
    const mine = copy, r = await cloud('vault_get', { have: have() });
    if (r.user && V.user && String(r.user) !== V.user) throw Object.assign(new Error('Vừa đổi tài khoản Facebook, đang đồng bộ lại.'), { switched: true }); // không trộn kho của hai tài khoản
    mine.data = { ...mine.data, ...(r.data || {}) }; pulledAt = Date.now();
    return JSON.parse(JSON.stringify(mine.data));
  }
  // So nội dung, bỏ qua thứ tự khoá (CSDL jsonb xếp lại khoá). Danh sách: mọi mục và mọi id đã xoá ở máy này đã có trên máy chủ.
  const canon = v => JSON.stringify(v, (_k, x) => x && typeof x === 'object' && !Array.isArray(x) ? Object.fromEntries(Object.entries(x).sort(([a], [b]) => a < b ? -1 : 1)) : x);
  function saved(p, value, there) {
    if (!there?.value) return false;
    if (!p.list) return canon(value) === canon(there.value);
    const by = new Map((there.value.items || []).map(x => [x.id, canon(x)])), gone = there.value.gone || {};
    return by.size === value.items.length && value.items.every(x => by.get(x.id) === canon(x)) && Object.entries(value.gone || {}).every(([id, t]) => gone[id] >= t);
  }
  const oldServer = e => /Thiếu action|user_vault|schema cache|PGRST205|42P01|FB_APP_SECRET/i.test(String(e?.message || e));
  const snapshot = async () => Object.fromEntries(await Promise.all(Object.entries(PARTS).map(async ([k, p]) => [k, JSON.stringify(await p.get())])));

  // Bản máy chủ mà mỗi phần cài đặt trên máy này đang dựa vào. Máy khác (điện thoại) sửa sau bản đó thì gộp theo từng mục:
  // mục nào sửa ở đây lấy ở đây, còn lại lấy của máy kia; không gửi cả cục đè mất gói / giá / API key vừa sửa trên điện thoại.
  const base = {};
  const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
  // Tin mẫu: gộp từng mẫu theo id, bản sửa sau thắng, giữ thứ tự của máy chủ (mẫu mới ở máy này nằm cuối). Hai bản khác nhau mà cùng mốc
  // (sửa trước khi có mốc từng mẫu) thì lấy bản máy này và đóng mốc mới, để các máy không đè qua đè lại.
  function mergeTpl(local, remote) {
    const m = mergeList({ items: local.templates, gone: local.gone }, { items: remote.templates, gone: remote.gone });
    const there = new Map((remote.templates || []).map((x, i) => [x.id, [x, i]])), at = x => there.get(x.id)?.[1] ?? 1e9;
    const templates = m.items.map(x => { const r = there.get(x.id)?.[0]; return r && stamp(r) === stamp(x) && canon(r) !== canon(x) ? { ...x, updatedAt: Date.now() } : x; });
    // Nhóm / thẻ: sửa ở máy này thì lấy ở đây; chưa rõ (mới mở app) thì lấy của máy chủ, thêm nhóm chỉ có ở máy này.
    const id = x => x?.id || x, add = key => { const r = remote[key] || [], had = new Set(r.map(id)); return [...r, ...(local[key] || []).filter(x => !had.has(id(x)))]; };
    const pick = key => base.tpl && !same(local[key], base.tpl.value?.[key]) ? local[key] : add(key);
    const out = { ...remote, categories: pick('categories'), tags: pick('tags'), templates: templates.sort((a, b) => at(a) - at(b)), gone: m.gone };
    return canon(out) === canon(local) ? local : out; // không đổi gì thì trả đúng bản cũ: khỏi ghi lại vài MB ảnh
  }
  function merge3(k, local, remote) {
    if (k === 'tpl' && remote?.value?.gone) return mergeTpl(local, remote.value);
    const b = base[k]; if (!b || k === 'svcweb' || !remote?.value || !(remote.at > b.at)) return local;
    const out = { ...remote.value };
    for (const key of new Set([...Object.keys(local), ...Object.keys(b.value)])) if (!same(local[key], b.value[key])) { if (key in local) out[key] = local[key]; else delete out[key]; }
    return out;
  }

  async function push() {
    if (!V.user) return;
    const meta = await DB.get(META, {}), parts = {};
    // Danh sách: kéo bản trên máy chủ về gộp trước khi gửi (máy khác vừa thêm đơn thì không bị mất).
    let remote = null; try { remote = await pull(); } catch (e) { if (e.switched) return; }
    const file0 = window.metaDesktop?.vaultGet ? (await window.metaDesktop.vaultGet(V.user).catch(() => null))?.data || {} : {};
    for (const [k, p] of Object.entries(PARTS)) {
      let value = await p.get();
      if (p.list) { const m = [file0[k]?.value, remote?.[k]?.value].reduce((acc, v) => v ? mergeList(acc, v) : acc, value);
        if (JSON.stringify(m) !== JSON.stringify(value)) { applying = true; try { await p.set(m); } finally { applying = false; } last[k] = JSON.stringify(m); value = m; } }
      else { const m = merge3(k, value, remote?.[k]);
        if (remote?.[k]?.at > (meta.at?.[k] || 0) && !same(m, remote[k].value)) meta.at = { ...meta.at, [k]: remote[k].at + 1 }; // máy chủ chỉ nhận bản có mốc mới hơn
        if (!same(m, value)) { applying = true; try { await p.set(m); } finally { applying = false; } last[k] = JSON.stringify(m); value = m; } }
      if (!p.empty(value) || meta.at?.[k]) parts[k] = { at: p.list ? Date.now() : meta.at?.[k] || Date.now(), value }; }
    if (!Object.keys(parts).length) return;
    if (window.metaDesktop?.vaultSet) {
      const file = (await window.metaDesktop.vaultGet(V.user).catch(() => null))?.data || {};
      for (const [k, v] of Object.entries(parts)) if (!file[k] || v.at >= (file[k].at || 0)) file[k] = v;
      await window.metaDesktop.vaultSet(V.user, file).catch(() => {});
    }
    // Phần máy chủ đã có y hệt thì không gửi: gửi lại chỉ đổi mốc, làm mọi máy khác phải tải lại phần đó.
    const send = Object.fromEntries(Object.entries(parts).filter(([k, v]) => !saved(PARTS[k], v.value, remote?.[k])));
    try {
      if (Object.keys(send).length) { const mine = copy, r = await cloud('vault_set', { parts: send, have: have() }); mine.data = { ...mine.data, ...(r.data || {}) }; }
      for (const [k, v] of Object.entries(parts)) base[k] = send[k] || remote[k]; V.cloud = 'ok'; V.error = ''; }
    catch (e) { V.cloud = oldServer(e) ? 'old' : 'err'; V.error = e.message; }
    V.at = Date.now(); V.state = 'ok'; redraw();
  }
  const schedule = () => { clearTimeout(pushTimer); pushTimer = setTimeout(() => push().catch(() => {}), 3000); };

  // Sửa trên app → đánh dấu phần đó vừa đổi (mốc giờ mới) rồi lưu.
  for (const [k, p] of Object.entries(PARTS)) for (const key of p.keys) App.on(key, async () => {
    if (applying) return;
    const rows = v => (p.list ? v.items : k === 'tpl' && v.templates) || [];
    let cur = await p.get(), now = JSON.stringify(cur); if (now === last[k]) return; // vd đổi cài đặt khác trong "settings", biến mẫu tin không đổi
    if (p.setItems && last[k]) { // id có trước mà giờ mất = vừa xoá → ghi "gone" để máy khác xoá theo
      const prev = new Map(rows(JSON.parse(last[k])).map(x => [x.id, x]));
      // Đơn sửa mà không đổi mốc (vd ghi bảo hành) → đóng mốc sửa để máy khác nhận bản này khi gộp.
      const bumped = rows(cur).map(x => { const o = prev.get(x.id); return o && stamp(x) <= stamp(o) && JSON.stringify(o) !== JSON.stringify(x) ? { ...x, updatedAt: Date.now() } : x; });
      if (bumped.some((x, i) => x !== rows(cur)[i])) { applying = true; try { await p.setItems(bumped); } finally { applying = false; } cur = await p.get(); now = JSON.stringify(cur); }
      const ids = new Set(rows(cur).map(x => x.id)), lost = [...prev.keys()].filter(id => id && !ids.has(id));
      if (lost.length) { const g = await DB.get(GONE, {}), key = p.keys[0]; g[key] = { ...(g[key] || {}), ...Object.fromEntries(lost.map(id => [id, Date.now()])) }; await DB.set(GONE, g); cur = await p.get(); now = JSON.stringify(cur); }
    }
    const was = last[k]; last[k] = now;
    // Chưa đăng nhập xong (mới mở app, phiên Facebook hết hạn): vẫn ghi mốc cho tài khoản đang dùng, đăng nhập xong không bị bản cũ đè mất.
    const meta = await DB.get(META, {}), user = V.user || meta.user;
    if (!user || !V.user && !p.list && (!was || p.empty(JSON.parse(was)))) return; // phần đang trống tự nạp mẫu có sẵn lúc mở app: không phải bạn sửa
    if (!p.list && !base[k] && was && meta.user === user) base[k] = { at: meta.at?.[k] || 0, value: JSON.parse(was) }; // bản trước khi sửa, để gộp với bản điện thoại
    await DB.set(META, { user, at: { ...(meta.user === user ? meta.at : {}), [k]: Date.now() } });
    if (V.user) schedule();
  });

  // Đăng nhập: lấy bản mới nhất của từng phần trong 3 nơi, khôi phục nếu bản trên app cũ hơn / trống, rồi lưu lại cả 2 nơi.
  async function restore() {
    triedAt = Date.now(); V.state = 'loading'; redraw();
    const me = await api('/me', { fields: 'id,name' }, 'GET', App.userToken);
    V.user = String(me.id); V.name = me.name || '';
    const sameUser = (await DB.get(META, {})).user === V.user; // đổi tài khoản Facebook: bản trên app coi như cũ nhất
    const file = window.metaDesktop?.vaultGet ? (await window.metaDesktop.vaultGet(V.user).catch(() => null))?.data || {} : {};
    let remote = {};
    try { remote = await pull(); V.cloud = 'ok'; V.error = ''; } catch (e) { if (e.switched) throw e; V.cloud = oldServer(e) ? 'old' : 'err'; V.error = e.message; }
    const mine = sameUser ? (await DB.get(META, {})).at || {} : {}; // đọc sau khi kéo: phần vừa sửa trong lúc chờ mạng không bị đè
    const at = { ...mine }, got = [];
    applying = true;
    try {
      for (const [k, p] of Object.entries(PARTS)) {
        if (p.list) { const local = await p.get(), m = [file[k]?.value, remote[k]?.value].reduce((acc, v) => v ? mergeList(acc, v) : acc, local);
          const added = m.items.length - local.items.length;
          if (JSON.stringify(m) !== JSON.stringify(local)) { await p.set(m); if (added > 0) got.push(`${added} ${p.name}`); }
          at[k] = Date.now(); continue; }
        // Máy này và máy chủ đều có bộ mẫu của tài khoản này: gộp từng mẫu, không lấy trọn một bên (điện thoại thêm mẫu lúc máy chủ khoá).
        if (k === 'tpl' && mine[k] && remote[k]?.value?.gone) {
          const local = await p.get(), v = mergeTpl(local, remote[k].value);
          if (!same(local, v)) { await p.set(v); got.push(p.name); }
          at[k] = canon(v) === canon(remote[k].value) ? remote[k].at : Math.max(remote[k].at, mine[k]) + 1; base[k] = remote[k]; continue;
        }
        const best = [file[k], remote[k]].filter(x => x && typeof x.at === 'number' && !p.empty(x.value)).sort((a, b) => b.at - a.at)[0];
        const local = await p.get();
        if (best && (best.at > (mine[k] || 0) || p.empty(local))) {
          // Trên app có sửa chưa lưu cùng mốc mới hơn → giữ bản trên app.
          const v = best === remote[k] && base[k] && !p.empty(local) ? merge3(k, local, best) : best.value;
          if (!same(local, v)) { await p.set(v); got.push(p.name); }
          at[k] = same(v, best.value) ? best.at : best.at + 1; if (remote[k]) base[k] = remote[k];
        } else if (remote[k] && remote[k].at === mine[k]) base[k] = remote[k];
        else if (!p.empty(local) && !at[k]) at[k] = Date.now();
      }
    } finally { applying = false; }
    await DB.set(META, { user: V.user, at });
    last = await snapshot();
    if (got.length) { toast(`Đã khôi phục ${got.join(', ')} theo tài khoản Facebook ${V.name}.`, 7000); try { App.tabs[App.current?.()]?.refresh?.(); } catch {} }
    await push(); App.syncAiKeys?.();
  }
  // Bấm dồn thì dùng chung một lượt; vừa đăng nhập tài khoản khác thì đợi lượt cũ xong rồi chạy lượt mới cho tài khoản đó.
  let syncing = null;
  V.syncNow = () => {
    if (syncing?.token === App.userToken) return syncing.run;
    const job = { token: App.userToken };
    job.run = Promise.resolve(syncing?.run).then(restore).catch(e => { V.state = 'err'; V.error = e.message; redraw(); }).finally(() => { if (syncing === job) syncing = null; });
    return (syncing = job).run;
  };
  snapshot().then(s => { last = { ...s, ...last }; }).catch(() => {}); // để xoá / sửa trước khi đăng nhập xong vẫn nhận ra
  App.onLogin.push(() => setTimeout(V.syncNow, 1500));
  // Mở lại app / quay lại cửa sổ sau lâu: kéo bản mới (máy khác vừa sửa).
  setInterval(() => { if (V.user && !document.hidden) V.syncNow(); }, 10 * 60e3);
  document.addEventListener?.('visibilitychange', () => { if (V.user && !document.hidden && Date.now() - triedAt > 10 * 60e3) V.syncNow(); });

  // Thẻ trạng thái (tab Cài đặt).
  V.card = () => h('div', { className: 'card', style: 'margin-top:12px' },
    h('h3', { className: 'card-title', textContent: '☁ Lưu theo tài khoản Facebook' }),
    h('p', { className: 'hint', textContent: 'Đơn hàng, báo giá dịch vụ, nhãn & ghi chú khách, tin mẫu, gói bán, bảng giá, API key dịch vụ, tài khoản ngân hàng, Telegram & kế hoạch tự động, thông tin shop cho AI, cài đặt hộp thư và lịch đăng tự lưu theo tài khoản Facebook đang đăng nhập. Đăng nhập ở máy khác hoặc sau khi cài lại app sẽ tự khôi phục.' }),
    h('div', { className: 'row', style: 'gap:8px;align-items:center;flex-wrap:wrap' },
      h('span', { className: 'status ' + (V.state === 'err' ? 'err' : V.cloud === 'ok' ? 'ok' : 'pending'), textContent:
        !V.user ? 'Chưa đăng nhập Facebook' : V.state === 'loading' ? 'Đang đồng bộ…' : V.state === 'err' ? 'Lỗi: ' + V.error
          : V.cloud === 'ok' ? `Đã lưu theo ${V.name || 'tài khoản'} (máy này + máy chủ) · ${V.at ? fmtTime(V.at) : ''}`
          : V.cloud === 'old' ? `Đã lưu trên máy này theo ${V.name || 'tài khoản'}. Máy chủ chưa cập nhật để lưu sang máy khác (chạy SQL user_vault + cập nhật hàm fb-admin).`
          : `Đã lưu trên máy này. Máy chủ: ${V.error || 'chưa kết nối'}` }),
      h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: 'Đồng bộ ngay', disabled: !V.user, onclick: () => V.syncNow() })));
})();
