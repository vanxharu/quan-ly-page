// @ts-nocheck
// Supabase Edge Function "fb-admin": trang web (đã đăng nhập Supabase) gọi để
//  - connect: đổi token Facebook của bạn thành token Page dài hạn, lưu vào page_tokens, đăng ký webhook cho Page;
//  - profile: cài nút Bắt đầu, lời chào, menu cố định, câu hỏi gợi ý cho Messenger của Page;
//  - status: Page đã kết nối và trạng thái đăng ký webhook.
//  - bot, stats, bot_settings: app Android (cài đặt bot, câu trả lời từ khoá, menu Messenger) bật/tắt bot, tạm dừng bot với khách, số liệu 7 ngày (xác minh token Facebook).
//  - inbox: app Android đọc danh sách hội thoại / tin nhắn từ CSDL (xác minh bằng token Facebook).
//  - push_register: app Android gửi mã FCM (xác minh bằng token Facebook) để nhận thông báo tin khách mới.
//  - orderWatch (pg_cron): theo dõi đơn dịch vụ qua API Baostar, tự nhắn khách khi đơn hoàn thành.
//  - scheduledOrders (pg_cron): tới giờ hẹn thì tạo đơn Baostar cho báo giá đã thu tiền mà app hẹn giờ lên đơn.
//  - long_token: đổi token đăng nhập ngắn hạn thành token 60 ngày + token Page không hết hạn (app khỏi phải đăng nhập lại mỗi 1–2 giờ).
//  - social_*: kết nối và đăng / hẹn bài lên Threads, Instagram (tài khoản chuyên nghiệp) của chủ app; socialCron (pg_cron) đăng bài tới giờ.
// Cần secret FB_APP_SECRET (dán ở Edge Functions › Secrets). Tắt "Verify JWT": hàm tự kiểm tra phiên đăng nhập qua /auth/v1/user.

const GRAPH = 'https://graph.facebook.com/v25.0';
const APP_ID = '1062977306762250';
const FIELDS = 'messages,messaging_postbacks,message_echoes,message_reads,message_deliveries,feed';
// standby: tin khách khi app khác (vd AI của Meta) đang giữ hội thoại → vẫn lưu + báo điện thoại. App chưa bật trường này thì đăng ký không có nó.
const subscribe = (pageId, token) => fb(`/${pageId}/subscribed_apps`, token, { subscribed_fields: FIELDS + ',standby' })
  .catch(() => fb(`/${pageId}/subscribed_apps`, token, { subscribed_fields: FIELDS }));
// Facebook chỉ gửi trường nào ứng dụng Meta cũng bật (mục Webhooks): tự bật trường còn thiếu (đã xem, đã nhận, standby…), giữ nguyên địa chỉ nhận.
let appFieldsOk = false;
async function ensureAppFields() {
  if (appFieldsOk) return;
  const tok = `${APP_ID}|${env('FB_APP_SECRET')}`;
  const sub = ((await fb(`/${APP_ID}/subscriptions`, tok)).data || []).find(s => s.object === 'page');
  if (!sub?.callback_url) return;
  const have = (sub.fields || []).map(f => f.name || f), miss = [...FIELDS.split(','), 'standby'].filter(f => !have.includes(f));
  appFieldsOk = true; // Facebook từ chối thì cũng không gửi lại mỗi lần app đăng ký thông báo
  if (miss.length) await fb(`/${APP_ID}/subscriptions`, tok, { object: 'page', callback_url: sub.callback_url, verify_token: 'ma-c4fff574ff450b501732aa93', fields: [...have, ...miss].join(',') });
}
const env = k => (globalThis.Deno ? Deno.env.get(k) : process.env[k]) || '';
const CORS = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type', 'Access-Control-Allow-Methods': 'POST, OPTIONS' };
const json = (data, status = 200) => new Response(JSON.stringify(data), { status, headers: { ...CORS, 'Content-Type': 'application/json' } });

async function db(path, { method = 'GET', body, prefer } = {}) {
  const key = env('SUPABASE_SERVICE_ROLE_KEY');
  const r = await fetch(`${env('SUPABASE_URL')}/rest/v1/${path}`, { method, body: body ? JSON.stringify(body) : undefined,
    headers: { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json', ...(prefer ? { Prefer: prefer } : {}) } });
  if (!r.ok) throw new Error(`db ${path.split('?')[0]}: ${r.status} ${await r.text()}`);
  const t = await r.text(); return t ? JSON.parse(t) : null;
}
// Sửa kho (user_vault) của một tài khoản trên bản mới nhất. Máy khác ghi xen vào giữa lúc đọc và lúc ghi thì đọc lại rồi sửa lại,
// không đè mất đơn / báo giá máy kia vừa lưu. Chỉ đọc đúng các phần [keys] (cả kho vài MB vì ảnh tin mẫu: đọc cả kho mỗi lần ghi
// làm vượt 5 GB Egress của gói Supabase miễn phí) và ghi gộp các phần đó bằng hàm vault_patch. [edit] sửa thẳng vào data, trả false = không cần ghi.
const vaultCols = keys => keys.map(k => `${k}:data->${k}`).join(',');
async function vaultPatch(uid, parts, at) {
  try { return (await db('rpc/vault_patch', { method: 'POST', body: { p_uid: String(uid), p_parts: parts, p_at: at } })) === true; }
  catch (e) { if (!/PGRST202/.test(e.message)) throw e; }
  // Chưa chạy lại server/schema.sql nên CSDL chưa có hàm vault_patch (PGRST202): đọc cả kho rồi ghi như trước, tốn dung lượng hơn nhưng không mất đơn.
  const row = (await db(`user_vault?fb_user_id=eq.${uid}&select=data,updated_at`))?.[0], body = { data: { ...row?.data, ...parts }, updated_at: new Date().toISOString() };
  if (at && row?.updated_at !== at) return false;
  if (!row) { await db('user_vault', { method: 'POST', body: { fb_user_id: String(uid), ...body } }); return true; }
  return !!(await db(`user_vault?fb_user_id=eq.${uid}&updated_at=eq.${encodeURIComponent(row.updated_at)}&select=fb_user_id`, { method: 'PATCH', prefer: 'return=representation', body }))?.length;
}
async function editVault(uid, keys, edit) {
  for (let i = 0; ; i++) {
    const row = (await db(`user_vault?fb_user_id=eq.${uid}&select=updated_at,${vaultCols(keys)}`))?.[0];
    const data = Object.fromEntries(keys.filter(k => row?.[k] != null).map(k => [k, row[k]]));
    if (edit(data) === false) return data;
    const parts = Object.fromEntries(keys.filter(k => data[k] !== undefined).map(k => [k, data[k]]));
    // Sau 5 lần vẫn bị ghi xen (hoặc chưa có kho) thì gộp không kiểm mốc: vẫn chỉ thay đúng các phần này.
    if (await vaultPatch(uid, parts, row?.updated_at && i < 5 ? row.updated_at : null)) return data;
    if (i >= 5) throw new Error('Chưa ghi được kho: nhiều máy đang ghi cùng lúc, thử lại sau ít giây.');
  }
}
// Mốc giờ mới của một phần trong kho: luôn lớn hơn mốc đang lưu (đồng hồ máy khác chạy nhanh hơn vẫn nhận bản này).
const bump = (part, at, value) => ({ at: Math.max(Number(at) || 0, Number(part?.at || 0) + 1), value });
// Tin dài hơn 2000 ký tự bị Messenger từ chối cả tin: chia ở cuối dòng / dấu cách thành nhiều tin (như splitMessage của app).
function splitText(text, max = 2000) {
  const out = []; let rest = String(text || '');
  while (rest.length > max) {
    let cut = rest.lastIndexOf('\n', max); if (cut < max / 2) cut = rest.lastIndexOf(' ', max); if (cut < max / 2) cut = max;
    if (/[\uD800-\uDBFF]/.test(rest[cut - 1])) cut--;
    out.push(rest.slice(0, cut).trimEnd()); rest = rest.slice(cut).replace(/^[ \n]+/, '');
  }
  if (rest.trim() || !out.length) out.push(rest);
  return out;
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
// Nhắn khách bằng bot; tin dài gửi nhiều phần. Trả kết quả phần đầu: phần sau lỗi thì khách đã nhận phần đầu, không ném lỗi (thử lại sẽ nhắn trùng).
async function tellPsid(token, psid, text) {
  let first = null;
  for (const part of splitText(text)) {
    try { const r = await fb('/me/messages', token, { recipient: { id: psid }, messaging_type: 'RESPONSE', message: { text: part, metadata: 'mabot' } }); first ||= r; }
    catch (e) { if (!first) throw e; break; }
  }
  return first;
}
// Ảnh vé gửi sau tin chữ. Vẽ tốn khoảng 0,3 giây CPU một ảnh, máy chủ chỉ cho 2 giây mỗi lượt: tối đa 3 ảnh một lượt và vẽ sau cùng,
// khi mọi thứ đã ghi xong (máy chủ có dừng giữa chừng cũng không nhắn trùng, không lên đơn trùng). Ảnh lỗi thì thôi, khách đã có tin chữ.
// Ảnh cảm ơn + nhờ giới thiệu (sau ảnh hoàn thành) chỉ dùng chỗ còn trống, không giành lượt của ảnh hoàn thành / đã nhận tiền.
// shortcut: hết chỗ thì bỏ ảnh cảm ơn của lượt đó (không gửi bù), khách vẫn có ảnh hoàn thành; cần chắc có thì xếp hàng trong kho.
const PIC_MAX = 3, pics = [], thanks = [];
async function sendPics() {
  const extra = thanks.splice(0).slice(0, Math.max(0, PIC_MAX - pics.length));
  for (const [pid, token, psid, draw] of [...pics.splice(0), ...extra]) try {
    const T = await import('./ticket.ts'), png = await draw(T, await T.pageFace(pid, token)), form = new FormData();
    form.append('access_token', token); form.append('recipient', JSON.stringify({ id: psid })); form.append('messaging_type', 'RESPONSE');
    form.append('message', JSON.stringify({ attachment: { type: 'image', payload: {} }, metadata: 'mabot' }));
    form.append('filedata', new Blob([png], { type: 'image/png' }), 've.png');
    const j = await (await fetch(`${GRAPH}/me/messages`, { method: 'POST', body: form })).json();
    if (j.error) throw new Error(j.error.message);
  } catch (e) { await db('logs', { method: 'POST', body: { page_id: pid, kind: 'error', detail: { where: 'ticket_image', message: e.message } } }).catch(() => {}); }
}
const picName = o => noWarranty(svcName(o)) || 'Dịch vụ', picPlat = o => `${o.displayName || ''} ${o.serviceName || ''}`;
const drawDone = (shop, who, group) => (T, face) => T.doneTicket({ shop, face, who: who || 'bạn', orders: group.filter(o => o.status === 'done').map(o => {
  const qty = qtyOfOrder(o), rem = /^partial$/i.test(o.svcStatus || '') ? Math.min(qty, Math.max(0, Number(o.remains) || 0)) : 0, start = o.startCount != null && o.startCount !== '' ? Number(o.startCount) : NaN;
  return { name: picName(o), link: o.link, service: picPlat(o), qty, got: qty - rem, start: Number.isFinite(start) ? start : null, id: o.providerOrderId, at: Number(o.completedAt) || Date.now() }; }) });
// Ảnh cảm ơn + nhờ giới thiệu gửi ngay sau ảnh hoàn thành, số liệu tính trên mọi đơn đã xong của khách này (cùng Page + PSID).
const drawThanks = (shop, who, group, items) => (T, face) => { const mine = items.filter(o => o.status === 'done' && !o.own && String(o.pageKey) === String(group[0].pageKey) && o.psid && o.psid === group[0].psid), all = mine.length ? mine : group, o = group.at(-1);
  return T.thanksTicket({ shop, face, who: who || 'bạn', last: { name: picName(o), link: o.link, service: picPlat(o), qty: qtyOfOrder(o), id: o.providerOrderId },
    n: all.length, qty: all.reduce((t, x) => t + qtyOfOrder(x), 0), paid: all.reduce((t, x) => t + (Number(x.paidAmount) || 0), 0), since: Math.min(...all.map(x => Number(x.at) || Date.now())) }); };
const drawPlaced = (q, made, now) => (T, face) => T.quoteTicket({ pageName: q.pageName, face, customer: q.customer, sell: Number(q.paidAmount) > 0 ? Number(q.paidAmount) : Number(q.sell || 0),
  lines: made.map(o => ({ displayName: picName(o), serviceName: picPlat(o), link: o.link, qty: qtyOfOrder(o), sell: (o.items?.[0]?.price || 0) * qtyOfOrder(o) })) }, {}, '', { code: made.map(o => '#' + o.providerOrderId).join(', '), at: now });
async function fb(path, token, body, method = body ? 'POST' : 'GET') {
  const url = new URL(path.startsWith('http') ? path : GRAPH + path); if (token) url.searchParams.set('access_token', token);
  const r = await fetch(url, { method, headers: body ? { 'Content-Type': 'application/json' } : {}, body: body ? JSON.stringify(body) : undefined });
  const j = await r.json().catch(() => ({}));
  if (j.error) throw new Error(j.error.message);
  return j;
}
const pageToken = async id => (await db(`page_tokens?page_id=eq.${id}&select=token`))?.[0]?.token;

async function connect({ userToken, pageIds, botOff = false }) {
  const secret = env('FB_APP_SECRET');
  if (!secret) throw new Error('Chưa dán FB_APP_SECRET vào Secrets của Edge Functions.');
  // Token người dùng dài hạn (60 ngày) → token Page lấy từ đó không hết hạn.
  const long = await fb(`/oauth/access_token?grant_type=fb_exchange_token&client_id=${APP_ID}&client_secret=${encodeURIComponent(secret)}&fb_exchange_token=${encodeURIComponent(userToken)}`);
  let next = `${GRAPH}/me/accounts?fields=id,name,access_token,picture.width(64){url}&limit=100&access_token=${long.access_token}`, pages = [];
  for (let i = 0; next && i < 5; i++) { const r = await fb(next); pages.push(...(r.data || [])); next = r.paging?.next; }
  if (pageIds?.length) pages = pages.filter(p => pageIds.includes(p.id));
  const out = [];
  for (const p of pages) {
    const row = { id: p.id, name: p.name, ok: true, error: '' };
    try {
      await db('pages', { method: 'POST', prefer: 'resolution=merge-duplicates', body: { id: p.id, name: p.name, picture: p.picture?.data?.url || '' } });
      await db('page_tokens', { method: 'POST', prefer: 'resolution=merge-duplicates', body: { page_id: p.id, token: p.access_token, updated_at: new Date().toISOString() } });
      // Page app Android tự nối (botOff): tắt cả ẩn/thích bình luận, giống mặc định PC (js/bot.js) khi Page chưa có cài đặt.
      const off = { page_id: p.id, bot_enabled: false, hide_phone: false, hide_link: false, like_comments: false };
      await db('page_settings', { method: 'POST', prefer: 'resolution=ignore-duplicates', body: botOff ? off : { page_id: p.id } });
      await subscribe(p.id, p.access_token);
    } catch (e) { row.ok = false; row.error = e.message; }
    out.push(row);
  }
  return { pages: out };
}

async function profile({ pageId }) {
  const token = await pageToken(pageId);
  if (!token) throw new Error('Page chưa kết nối với máy chủ.');
  const s = (await db(`page_settings?page_id=eq.${pageId}&select=*`))?.[0] || {};
  // type 'reply' (app Android "Trả lời"): bot gửi đúng chữ này; 'text' (PC "như khách gõ chữ"): xét như từ khoá. Payload tối đa 1000 ký tự.
  const payloadOf = m => m.type === 'flow' ? `FLOW:${m.value}` : m.type === 'reply' ? `REPLY:${String(m.value).slice(0, 990)}` : `TEXT:${String(m.value || m.title).slice(0, 990)}`;
  const action = m => m.type === 'url' ? { type: 'web_url', title: Array.from(noWarrantyTitle(m.title)).slice(0, 30).join(''), url: m.value } : { type: 'postback', title: Array.from(noWarrantyTitle(m.title)).slice(0, 30).join(''), payload: payloadOf(m) };
  const body = { get_started: { payload: 'GET_STARTED' } };
  const greeting = noWarranty(s.greeting || ''); if (greeting) body.greeting = [{ locale: 'default', text: greeting.slice(0, 160) }];
  // Giống trang web: mục chưa có đích (hoặc link sai) bị Facebook từ chối cả menu → bỏ riêng mục đó.
  const all = (s.persistent_menu || []).filter(m => m.title && m.value);
  const menu = all.filter(m => m.type !== 'url' || /^https?:\/\/\S+$/i.test(String(m.value).trim())).slice(0, 20);
  const skipped = all.length - menu.length;
  if (menu.length) body.persistent_menu = [{ locale: 'default', composer_input_disabled: false, call_to_actions: menu.map(action) }];
  const ice = (s.ice_breakers || []).filter(q => q.question).slice(0, 4);
  if (ice.length) body.ice_breakers = [{ locale: 'default', call_to_actions: ice.map(q => ({ question: q.question.slice(0, 80), payload: q.flow_id ? `FLOW:${q.flow_id}` : q.text ? `REPLY:${String(q.text).slice(0, 990)}` : `TEXT:${q.question}` })) }];
  let menuBlocked = false;
  try { await fb('/me/messenger_profile', token, body); }
  catch (e) {
    // Menu cố định cần app là "ứng dụng chính" của Page: vẫn áp lời chào, nút Bắt đầu, câu hỏi gợi ý.
    if (!body.persistent_menu || !/ứng dụng chính|primary|default app|chưa đặt ứng dụng|not.*(primary|default).*app|thread owner/i.test(e.message)) throw e;
    delete body.persistent_menu; menuBlocked = true;
    await fb('/me/messenger_profile', token, body);
  }
  // Mục để trống thì xoá. Facebook chỉ nhận tên viết hoa và không cho xoá lời chào qua API.
  const remove = [['persistent_menu', 'PERSISTENT_MENU'], ['ice_breakers', 'ICE_BREAKERS']].filter(([k]) => !body[k] && !(k === 'persistent_menu' && menuBlocked)).map(([, f]) => f);
  if (remove.length) await fb('/me/messenger_profile', token, { fields: remove }, 'DELETE');
  // Không đọc lại từ Facebook: Messenger Profile chỉ cho 10 lần gọi / 10 phút / Page; lệnh trên thành công nghĩa là đã áp.
  const live = menuBlocked ? null : { menu: menu.length, ice: ice.length };
  return { ok: true, menuBlocked, live, skipped };
}

async function status() {
  const pages = await db('pages?select=id,name,picture');
  const rows = [];
  for (const p of pages) {
    const token = await pageToken(p.id);
    let subscribed = false, error = '';
    try { subscribed = !!(await fb(`/${p.id}/subscribed_apps`, token)).data?.some(a => a.id === APP_ID); } catch (e) { error = e.message; }
    rows.push({ ...p, subscribed, error });
  }
  return { secret: !!env('FB_APP_SECRET'), pages: rows };
}

// Bài có ảnh + nút Gửi tin nhắn (bài ẩn tạo từ mẫu quảng cáo): Facebook không hẹn giờ được loại bài này,
// nên máy chủ giữ lịch và đăng (is_published=true) khi tới giờ. pg_cron gọi publish_due mỗi phút.
async function schedule_post({ pageId, postId, at }) {
  if (!/^\d+$/.test(String(pageId)) || !/^\d+_\d+$/.test(String(postId)) || !Date.parse(at)) throw new Error('Thiếu Page, bài hoặc giờ đăng.');
  if (!(await pageToken(pageId))) throw new Error('Page chưa kết nối với máy chủ bot (Cài đặt › Máy chủ bot › Kết nối Page).');
  await db('scheduled_posts', { method: 'POST', prefer: 'resolution=merge-duplicates', body: { post_id: postId, page_id: pageId, publish_at: new Date(at).toISOString(), status: 'pending', error: '' } });
  return { ok: true };
}
// App Android: lịch đăng của MỌI bài hẹn giờ (app tạo bài ẩn published=false hoặc bài ẩn từ mẫu quảng cáo; app không dùng lịch
// hẹn của Facebook vì Graph hay trả thiếu). Xác minh bằng token Facebook, chỉ Page của đúng tài khoản.
// op add: giữ lịch (Page chưa nối máy chủ thì tự nối, bot tắt) · list: bài đang chờ / lỗi · update: đổi giờ · cancel: bỏ lịch (app tự xoá bài ẩn; dòng giữ lại với status cancelled).
async function post_schedule({ userToken, op, pageId, postId, at }) {
  const ids = await userPages(userToken);
  if (op === 'list') {
    if (!ids.length) return { posts: [] };
    const rows = await db(`scheduled_posts?page_id=in.(${ids.join(',')})&status=in.(pending,error)&order=publish_at.asc&limit=200&select=post_id,page_id,publish_at,status,error`);
    return { posts: rows || [] };
  }
  if (!/^\d+_\d+$/.test(String(postId))) throw new Error('Thiếu mã bài.');
  if (op === 'add') {
    if (!/^\d+$/.test(String(pageId)) || !ids.includes(String(pageId)) || !String(postId).startsWith(pageId + '_')) throw new Error('Không có quyền hẹn bài cho Page này.');
    if (!Date.parse(at)) throw new Error('Thiếu giờ đăng.');
    if (!(await pageToken(pageId))) await connect({ userToken, pageIds: [String(pageId)], botOff: true });
    if (!(await pageToken(pageId))) throw new Error('Máy chủ chưa có quyền Page này để đăng đúng giờ.');
    await db('scheduled_posts', { method: 'POST', prefer: 'resolution=merge-duplicates', body: { post_id: postId, page_id: String(pageId), publish_at: new Date(at).toISOString(), status: 'pending', error: '' } });
    return { ok: true };
  }
  const row = (await db(`scheduled_posts?post_id=eq.${postId}&select=page_id`))?.[0];
  if (!row || !ids.includes(String(row.page_id))) throw new Error('Không tìm thấy bài hẹn.');
  if (op === 'update') {
    if (!Date.parse(at)) throw new Error('Thiếu giờ đăng.');
    await db(`scheduled_posts?post_id=eq.${postId}`, { method: 'PATCH', body: { publish_at: new Date(at).toISOString(), status: 'pending', error: '' } });
    return { ok: true };
  }
  if (op === 'cancel') {
    // Giữ dòng với trạng thái cancelled (không xoá): đơn tự lên cho bài này biết lịch đã bỏ, hỏi Facebook bài còn không rồi mới lên đơn.
    await db(`scheduled_posts?post_id=eq.${postId}`, { method: 'PATCH', body: { status: 'cancelled', done_at: new Date().toISOString() } });
    return { ok: true };
  }
  throw new Error('Thiếu thao tác.');
}
async function publish_due() {
  const due = await db(`scheduled_posts?status=eq.pending&publish_at=lte.${new Date().toISOString()}&select=post_id,page_id,error&order=publish_at.asc&limit=20`);
  for (const p of due || []) {
    let patch = { status: 'published', error: '', done_at: new Date().toISOString() };
    try { await fb(`/${p.post_id}`, await pageToken(p.page_id), { is_published: true }); }
    catch (e) {
      // Facebook lỗi tạm (mạng, "unexpected error… retry"): thử lại 1 lần sau 3 phút; lần hai mới báo lỗi.
      patch = !p.error && /unexpected|retry|temporar|timeout|try again|fetch|network/i.test(e.message)
        ? { status: 'pending', error: `Thử lại: ${e.message}`.slice(0, 300), publish_at: new Date(Date.now() + 180e3).toISOString() }
        : { ...patch, status: 'error', error: e.message };
    }
    await db(`scheduled_posts?post_id=eq.${p.post_id}`, { method: 'PATCH', body: patch });
    if (patch.status === 'error') await pushScheduleError(p.page_id, patch.error).catch(() => {});
  }
  return { published: (due || []).length };
}

// Bài hẹn máy chủ đăng lỗi: báo về điện thoại người quản lý Page (thông báo thường, Android tự hiện, bấm mở app).
// Chưa có secret FCM_SERVICE_ACCOUNT thì bỏ qua. Cách lấy mã truy cập FCM giống fb-webhook.ts (fcmToken).
const b64url = buf => btoa(String.fromCharCode(...new Uint8Array(buf))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
async function fcmAccess(sa) {
  const now = Math.floor(Date.now() / 1000), enc = o => b64url(new TextEncoder().encode(JSON.stringify(o)));
  const head = `${enc({ alg: 'RS256', typ: 'JWT' })}.${enc({ iss: sa.client_email, scope: 'https://www.googleapis.com/auth/firebase.messaging', aud: 'https://oauth2.googleapis.com/token', iat: now, exp: now + 3600 })}`;
  const der = Uint8Array.from(atob(sa.private_key.replace(/-----[^-]+-----|\s/g, '')), c => c.charCodeAt(0));
  const key = await crypto.subtle.importKey('pkcs8', der, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['sign']);
  const jwt = `${head}.${b64url(await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, new TextEncoder().encode(head)))}`;
  const r = await (await fetch('https://oauth2.googleapis.com/token', { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: `grant_type=urn:ietf:params:oauth:grant-type:jwt-bearer&assertion=${jwt}` })).json();
  if (!r.access_token) throw new Error('FCM: ' + (r.error_description || r.error || 'không lấy được token'));
  return r.access_token;
}
async function pushScheduleError(pageId, error) {
  const raw = env('FCM_SERVICE_ACCOUNT'); if (!raw) return 0;
  const devices = await db(`push_devices?page_ids=cs.%7B${pageId}%7D&select=token`);
  if (!devices?.length) return 0;
  const sa = JSON.parse(raw), auth = await fcmAccess(sa), page = (await db(`pages?id=eq.${pageId}&select=name`))?.[0];
  const notification = { title: `⚠️ Bài hẹn chưa đăng được · ${page?.name || 'Page'}`, body: `Lỗi: ${String(error || '').slice(0, 150)}. Mở app › Bài viết › Đã lên lịch để đổi giờ đăng lại.` };
  let n = 0;
  for (const d of devices) {
    const r = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, { method: 'POST', headers: { Authorization: `Bearer ${auth}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ message: { token: d.token.replace(/^d:/, ''), notification, android: { priority: 'HIGH', notification: { channel_id: 'messages' } } } }) });
    if (r.ok) n++;
  }
  return n;
}

// ── Nhắc khách đã báo giá mà chưa chuyển khoản (pg_cron, 5 phút/lần) ──
// Cài đặt theo tài khoản: phần kho 'followup' {enabled, hours, text} (app Android ghi). Báo giá: phần kho 'quotes' (PC + app).
// Chỉ nhắc 1 lần mỗi báo giá (đánh dấu app_config 'fu:<id>'), khi khách im từ lúc báo giá và vẫn trong 24 giờ Facebook cho nhắn.
const fillFollowup = (t, q, name) => String(t).replace(/\{tên\}/g, String(name || '').trim().split(/\s+/).pop() || 'bạn')
  .replace(/\{mã\}/g, q.payCode || '').replace(/\{tiền\}/g, Math.max(0, Number(q.sell || 0) - Number(q.paidAmount || 0)).toLocaleString('vi-VN'));
// Tìm khách theo đúng tên (không phân biệt hoa thường): thoát % _ \ để ilike không coi là ký tự đại diện.
const likeName = n => encodeURIComponent(n.replace(/[*,()]/g, '').replace(/[\\%_]/g, '\\$&'));
const NEVER = 9e15;
async function followups(now = Date.now(), rows = null) {
  rows ||= await db(`user_vault?select=fb_user_id,fu:data->followup,quotes:data->quotes&data->followup->value->>enabled=eq.true`);
  let sent = 0;
  for (const r of rows || []) {
    const cfg = r.fu?.value || {}, hours = Math.min(20, Math.max(1, Number(cfg.hours) || 3)), text = String(cfg.text || '').trim();
    if (!text) continue;
    const gone = r.quotes?.value?.gone || {};
    for (const q of r.quotes?.value?.items || []) {
      if (q.state !== 'quote' || gone[q.id] || !q.pageKey || !q.id || now - q.at < hours * 36e5 || now - q.at > 22 * 36e5 || sent >= 30) continue;
      const pid = String(q.pageKey), name = String(q.customer?.name || '');
      if (!/^\d+$/.test(pid) || !/^[\w-]{1,80}$/.test(String(q.id))) continue;
      if ((await db(`app_config?key=eq.fu:${q.id}&select=key`))?.length) continue;
      const conv = q.psid ? (await db(`conversations?page_id=eq.${pid}&psid=eq.${encodeURIComponent(q.psid)}&select=psid,name,last_customer_at`))?.[0]
        : (await db(`conversations?page_id=eq.${pid}&name=ilike.${likeName(name)}&select=psid,name,last_customer_at&order=last_at.desc&limit=1`))?.[0];
      const lastCust = Date.parse(conv?.last_customer_at || '') || 0;
      // Khách đã nhắn sau khi báo giá (đang trao đổi) hoặc đã quá 24 giờ từ tin cuối của khách: không nhắc.
      if (!conv || lastCust > q.at || now - lastCust > 23 * 36e5) continue;
      // Giữ khoá trước khi gửi: 2 lượt cron chạy chồng không nhắc khách 2 lần.
      const token = await pageToken(pid); if (!token) continue; // Page chưa có token: chưa giữ khoá, lượt sau thử lại
      if (!(await db('app_config', { method: 'POST', prefer: 'resolution=ignore-duplicates,return=representation', body: { key: `fu:${q.id}`, value: String(now) } }))?.length) continue;
      const msg = noWarranty(fillFollowup(text, q, conv.name || name)) || `Dạ báo giá ${q.payCode || ''} shop vẫn giữ cho mình ạ, mình cần hỗ trợ gì cứ nhắn shop nhé.`;
      try {
        const res = await tellPsid(token, conv.psid, msg);
        await db('messages', { method: 'POST', prefer: 'resolution=ignore-duplicates', body: { page_id: pid, psid: conv.psid, from_page: true, by_bot: true, mid: res.message_id || null, text: msg, payload: { followup: true, mabot: true } } }).catch(() => {});
        sent++;
      } catch (e) { await db('logs', { method: 'POST', body: { page_id: pid, kind: 'error', detail: { where: 'followup', message: e.message } } }).catch(() => {}); }
    }
  }
  return { followups: sent };
}

// ── Theo dõi đơn dịch vụ qua API + tự báo khách khi đơn hoàn thành (pg_cron, 3 phút/lần) ──
// Chạy cả khi PC và điện thoại đều tắt. Đơn: phần kho 'orders' (PC + app), API key: phần 'svc' (PC nhập ở tab Dịch vụ).
// Cài đặt: phần kho 'donenotify' {enabled, text} (app Android ghi); chưa có = bật, dùng tin mặc định.
// Mỗi đơn (hoặc cả báo giá nhiều dịch vụ cùng mã chuyển khoản) báo đúng 1 lần (khoá app_config 'od:<ref>').
// Facebook chỉ cho Page nhắn trong 24 giờ từ tin cuối của khách (thẻ POST_PURCHASE_UPDATE đã bị Meta bỏ): quá hạn thì
// đánh dấu doneWaitAt để thấy trên app/PC và tự gửi ngay khi khách nhắn lại (trong 7 ngày).
const SVC_FINAL = /^(completed|partial|canceled|cancelled|refunded)$/i;
const svcMap = s => /^(completed|partial)$/i.test(s) ? 'done' : /^(canceled|cancelled|refunded)$/i.test(s) ? 'cancelled' : /progress|processing/i.test(s) ? 'shipping' : 'new';
const isVip = o => !!(o?.vipEnd || o?.termMonths) || /vip\s*(like|comment|cmt|bình luận)|theo tháng/i.test(`${o?.displayName || ''} ${o?.serviceName || ''}`);
const qtyOfOrder = o => Number(o.qty ?? o.items?.[0]?.qty ?? 0) || 0;
// Tên dịch vụ cho khách: không lộ tên máy chủ Baostar (S46, KBH, "Tài nguyên page"…), đuôi "(love)" thành icon (như custLabel của app).
const RX = { like: '👍', 'mặc định': '👍', love: '❤️', tim: '❤️', 'thả tim': '❤️', care: '🥰', 'thương thương': '🥰', haha: '😆', wow: '😮', sad: '😢', angry: '😡' };
const PLAT_PREFIX = /^\s*(facebook|fb|instagram|ig|tiktok|tik tok|youtube|yt|shopee|threads|telegram|twitter|google)\b\s*[-|:·]?\s*/i;
const RAW_NAME = /\||\bS\d+\b|\bKBH\b|\bBH\b|tài nguyên|server|\bsv\s?\d|#\d|\bmc\s?\d/i;
const PLATS = [['Facebook', /facebook|\bfb\b|fanpage/i], ['Instagram', /instagram|\big\b/i], ['TikTok', /tiktok|tik tok/i], ['YouTube', /youtube|\byt\b/i], ['Shopee', /shopee/i], ['Threads', /threads/i], ['Telegram', /telegram/i], ['X', /twitter|\bx\.com/i], ['Google', /google|map/i]];
function guessService(t) {
  const p = (PLATS.find(([, re]) => re.test(t)) || [''])[0], l = String(t).toLowerCase(), has = re => re.test(l);
  const kind = has(/comment|bình luận|\bcmt\b/) ? 'Bình luận' : has(/share|chia sẻ/) ? 'Chia sẻ' : has(/member|thành viên|mem nhóm/) ? 'Thành viên nhóm'
    : has(/follow|theo dõi|\bsub|đăng ký/) ? (p === 'YouTube' ? 'Đăng ký kênh' : 'Theo dõi') : has(/like page|thích trang|like fanpage/) ? 'Like trang'
    : has(/mắt|livestream|\blive\b/) ? 'Mắt xem live' : has(/view|lượt xem/) ? 'Lượt xem' : has(/like|cảm xúc|\btim\b|love|reaction/) ? 'Like bài viết' : 'Tương tác';
  return p ? `${kind} ${p}` : kind;
}
function svcName(o) {
  const raw = String(o.serviceName || ''), d = String(o.displayName || '').replace(/\s*·\s*\d[\d.,]*\s*$/, '').trim(), tail = /\s*\(\s*([^()]+?)\s*\)\s*$/;
  const m = d.match(tail) || raw.match(tail), emo = m && RX[m[1].toLowerCase()];
  let base = d.replace(tail, '').replace(PLAT_PREFIX, '').trim();
  if (!base || d === raw || RAW_NAME.test(base)) base = guessService(`${d} ${raw}`);
  return emo ? `${base} ${emo}` : base;
}
const vn = n => Number(n || 0).toLocaleString('vi-VN');
// Gửi link. Chỉ máy chủ dịch vụ cần UID mới gửi UID, và chỉ l.uid chủ shop đã chốt trên app hoặc UID dán thẳng vào ô link (sai UID là mất tiền).
function orderTarget(svc, svcweb, l) {
  const id = String(l.serviceId), need = svc.uidServers?.[id] ?? ((svcweb?.uid || []).map(String).includes(id) || /\buid\b/i.test(l.serviceName || ''));
  if (!need) return l.link;
  const uid = l.uid || (String(l.link).trim().match(/^(?:https?:\/\/(?:www\.|m\.)?facebook\.com\/)?(\d{5,30})\/?$/) || [])[1];
  if (!uid) throw new Error(`Máy chủ #${id} cần UID. Mở app, tab Đơn hàng bấm tạo đơn lại để lấy hoặc dán UID`);
  return uid;
}
async function smmCall(svc, action, params) {
  // unsure: đã gửi lệnh mà không đọc được trả lời → không biết Baostar đã làm hay chưa (tạo đơn thì không được tự tạo lại).
  const r = await fetch(svc.apiUrl || 'https://smm.baostar.net/api/v2', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ key: svc.apiKey, action, ...params }) })
    .catch(e => { throw Object.assign(new Error('Mất kết nối tới API dịch vụ: ' + e.message), { unsure: true }); });
  const j = await r.json().catch(() => null);
  if (!j) throw Object.assign(new Error(`API dịch vụ trả lỗi HTTP ${r.status}`), { unsure: true });
  if (j.error) throw new Error('API dịch vụ: ' + j.error);
  // Baostar bọc kết quả { success, message, data }; API SMM chuẩn trả thẳng (như callRaw của PC).
  if (typeof j === 'object' && !Array.isArray(j) && 'success' in j) {
    if (j.success === false || j.success === 0 || j.success === 'false') throw new Error('API dịch vụ: ' + (j.message || j.msg || 'lỗi'));
    return j.data ?? j;
  }
  return j;
}
// Hỏi trạng thái nhiều đơn (100 đơn/lần), như refreshStatus của PC. Trả { mã đơn: {status, start_count, remains, charge} }.
async function svcStatuses(svc, ids) {
  const out = {};
  for (let i = 0; i < ids.length; i += 100) {
    const part = ids.slice(i, i + 100);
    let r = part.length === 1 ? { [part[0]]: await smmCall(svc, 'status', { order: Number(part[0]) }) } : await smmCall(svc, 'status', { orders: part.join(',') });
    if (Array.isArray(r)) r = Object.fromEntries(r.map(x => [String(x.order ?? x.id ?? x.order_id), x]));
    if (part.length > 1 && !part.some(id => r?.[id])) { r = {}; for (const id of part.slice(0, 20)) { try { r[id] = await smmCall(svc, 'status', { order: Number(id) }); } catch {} } }
    Object.assign(out, r || {});
  }
  return out;
}
// Ghi kết quả trạng thái vào đơn như PC. Trả các trường đổi (rỗng = không đổi).
function statusPatch(o, st, now) {
  if (!st || typeof st !== 'object' || st.error) return {};
  const p = {}, svcStatus = String(st.status || o.svcStatus || '');
  if (svcStatus !== String(o.svcStatus || '')) p.svcStatus = svcStatus;
  if (st.start_count != null && String(st.start_count) !== String(o.startCount)) p.startCount = st.start_count;
  if (st.remains != null && String(st.remains) !== String(o.remains)) p.remains = st.remains;
  const status = svcMap(svcStatus); if (status !== o.status) p.status = status;
  if (SVC_FINAL.test(svcStatus) && status === 'done' && !o.completedAt) p.completedAt = now;
  // Tiền Baostar trừ thật: chỉ nhận khi hợp lý so với giá gốc ước tính (0,2×–5×), như PC.
  const charge = Number(String(st.charge ?? '').replace(/[^0-9.\-]/g, '')), q = o.items?.[0]?.qty || 0, est = (o.items?.[0]?.cost || 0) * q;
  if (Number.isFinite(charge) && charge > 0 && q && charge !== o.charge && (!(est > 0) || o.charge || (charge >= est * 0.2 && charge <= est * 5))) {
    p.items = [{ ...o.items[0], cost: charge / q }]; p.charge = charge;
  }
  return p;
}
// Tin báo hoàn thành. Mặc định giống gợi ý "Báo hoàn thành" của PC; tin riêng: {tên}, {đơn} (danh sách dịch vụ), {mã}.
function doneMessage(group, text, name) {
  const ok = group.filter(o => o.status === 'done');
  // Đơn chạy một phần (partial): ghi đúng số đã lên, không báo đủ số lượng.
  const part = o => /^partial$/i.test(o.svcStatus || ''), rem = o => Math.min(qtyOfOrder(o), Math.max(0, Number(o.remains) || 0));
  const line = o => `• ${svcName(o)} · +${part(o) ? `${vn(qtyOfOrder(o) - rem(o))}/${vn(qtyOfOrder(o))} (chạy được một phần)` : vn(qtyOfOrder(o))}${o.link ? ` · ${o.link}` : ''}`;
  if (String(text || '').trim()) return String(text).replace(/\{tên\}/g, String(name || '').trim().split(/\s+/).pop() || 'bạn')
    .replace(/\{đơn\}/g, ok.map(line).join('\n')).replace(/\{mã\}/g, group[0]?.payCode || group[0]?.providerOrderId || '');
  if (ok.length > 1) return [ok.some(part) ? 'Dạ đơn của mình đã chạy xong ạ ✅ Phần còn thiếu shop sẽ xử lý cho mình nhé:' : 'Dạ đơn của mình đã HOÀN THÀNH hết rồi ạ ✅', ...ok.map(line), '', 'Mình kiểm tra giúp shop nha. Cảm ơn mình đã tin tưởng và ủng hộ shop ạ 🙏❤️'].join('\n');
  const o = ok[0], q = qtyOfOrder(o), start = o.startCount != null && o.startCount !== '' ? Number(o.startCount) : null;
  return `Dạ đơn ${svcName(o)} của mình đã HOÀN THÀNH ✅${o.link ? `\n• Link: ${o.link}` : ''}\n• Đã tăng: ${vn(q)}${Number.isFinite(start) && start != null ? ` (từ ${vn(start)} → ${vn(start + q)})` : ''}\nMình kiểm tra giúp shop nha. Cảm ơn mình đã tin tưởng và ủng hộ shop ạ 🙏❤️`;
}
// Ghi các trường đã đổi vào phần 'orders' (đọc lại bản mới nhất ngay trước khi ghi: PC/app vừa sửa thì không mất).
// Trả mốc "at" mới của phần đơn nếu không máy nào sửa đơn từ lúc đọc (readAt) tới lúc ghi; có sửa xen vào → null, lượt sau đọc lại.
const patchOrders = async (uid, patches, now, readAt) => { let same = false; const saved = await editVault(uid, ['orders'], d => {
  if (!d.orders?.value) return false;
  const v = d.orders.value; same = d.orders.at === readAt;
  d.orders = bump(d.orders, now, { ...v, items: (v.items || []).map(o => patches[o.id] ? { ...o, ...patches[o.id], updatedAt: now } : o) });
}); return same ? saved.orders?.at ?? null : null; };
// Mỗi dòng trong rows nhận thêm plan: { at, next, st, waits } cho cronVaults biết khi nào mới cần đọc lại cả phần đơn.
const PROGRESS_SAVE = 2 * 36e5;
async function orderWatch(now = Date.now(), rows = null) {
  rows ||= await db(`user_vault?select=fb_user_id,svc:data->svc,orders:data->orders,dn:data->donenotify`);
  const out = { checked: 0, updated: 0, notified: 0, waiting: 0 };
  for (const r of rows || []) {
    const uid = String(r.fb_user_id || ''), svc = r.svc?.value || {}, cfg = r.dn?.value || {}, gone = r.orders?.value?.gone || {};
    if (!/^\d+$/.test(uid)) continue;
    const items = (r.orders?.value?.items || []).filter(o => o?.id && !gone[o.id] && o.source === 'service');
    const plan = r.plan = { at: r.orders?.at ?? null, next: NEVER, st: {}, waits: [] }, by = t => { plan.next = Math.min(plan.next, t); };
    const patches = {}, patch = (o, p) => { if (Object.keys(p).length) { patches[o.id] = { ...(patches[o.id] || {}), ...p }; Object.assign(o, p); } };
    // 1. Hỏi API trạng thái đơn chưa xong (tạo trong 30 ngày).
    const open = items.filter(o => o.providerOrderId && !SVC_FINAL.test(o.svcStatus || '') && now - Number(o.at || 0) < 30 * 864e5);
    if (svc.apiKey && open.length) {
      out.checked += open.length;
      try {
        const st = await svcStatuses(svc, open.map(o => String(o.providerOrderId)));
        for (const o of open) patch(o, statusPatch(o, st[String(o.providerOrderId)], now));
      } catch (e) { await db('logs', { method: 'POST', body: { kind: 'error', detail: { where: 'order_watch', user: uid, message: e.message } } }).catch(() => {}); }
    }
    // 2. Báo khách đơn đã hoàn thành (kể cả đơn PC/app thấy xong trước). Chỉ đơn xong sau khi bật tính năng: không nhắn lại đơn cũ.
    if (cfg.enabled !== false) {
      const startKey = `od-start:${uid}`;
      let since = Number((await db(`app_config?key=eq.${encodeURIComponent(startKey)}&select=value`))?.[0]?.value || 0);
      if (!since) { since = now; await db('app_config', { method: 'POST', prefer: 'resolution=ignore-duplicates', body: { key: startKey, value: String(now) } }); }
      const groups = new Map();
      for (const o of items) {
        if (o.status !== 'done' || !/^completed$/i.test(o.svcStatus || '') || o.doneSentAt || o.warrantyFor || isVip(o) || !/^\d+$/.test(String(o.pageKey || ''))) continue;
        const at = Number(o.completedAt || 0);
        // Chờ 8 phút sau khi xong: PC đang bật kế hoạch tự động có thể đã gửi tin hoàn thành (kèm ảnh) và ghi doneSentAt.
        if (!at || at < since || now - at > 7 * 864e5) continue;
        if (now - at < 8 * 60e3) { by(at + 8 * 60e3); continue; }
        const ref = o.payCode && Number(o.groupSize) > 1 ? 'pc:' + o.payCode : o.id;
        if (!groups.has(ref)) groups.set(ref, ref.startsWith('pc:') ? items.filter(x => x.payCode === o.payCode && !isVip(x)) /* gói VIP chạy cả tháng: không bắt đơn thường chờ theo */ : [o]);
      }
      for (const [ref, group] of groups) {
        if (!group.every(x => SVC_FINAL.test(x.svcStatus || ''))) continue; // báo giá nhiều dịch vụ: chờ xong hết rồi báo 1 tin
        if (!group.some(x => x.doneSentAt)) for (const x of group) if (now - Number(x.completedAt || 0) < 8 * 60e3) by(Number(x.completedAt) + 8 * 60e3);
        if (group.some(x => x.doneSentAt || now - Number(x.completedAt || 0) < 8 * 60e3)) continue; // đơn cuối cũng chờ 8 phút; PC đã báo 1 đơn trong nhóm thì thôi
        if (pics.length >= PIC_MAX) by(now); // đủ ảnh của lượt này: còn lại báo ở lượt sau (3 phút)
        if (!/^[\w:.-]{1,100}$/.test(ref) || pics.length >= PIC_MAX) continue;
        const o = group.find(x => x.status === 'done'), pid = String(o.pageKey), name = String(o.customer?.name || '');
        const conv = o.psid ? (await db(`conversations?page_id=eq.${pid}&psid=eq.${encodeURIComponent(o.psid)}&select=psid,name,last_customer_at`))?.[0]
          : name ? (await db(`conversations?page_id=eq.${pid}&name=ilike.${likeName(name)}&select=psid,name,last_customer_at&order=last_at.desc&limit=1`))?.[0] : null;
        const lastCust = Date.parse(conv?.last_customer_at || '') || 0, token = conv ? await pageToken(pid) : null;
        if (!conv || !token || now - lastCust > 23.5 * 36e5) { // quá 24 giờ / Page chưa nối máy chủ: chờ khách nhắn lại
          for (const x of group) if (!x.doneWaitAt) patch(x, { doneWaitAt: now });
          // Có mã khách và Page đã nối: lượt sau chỉ hỏi "khách này nhắn lại chưa"; không thì 30 phút xem lại một lần.
          if (conv && token) plan.waits.push([pid, String(conv.psid)]); else by(now + 30 * 60e3);
          out.waiting++; continue;
        }
        // Giữ khoá trước khi gửi (2 lượt cron chạy chồng không gửi 2 lần); gửi lỗi thì trả khoá để thử lại lượt sau.
        const claimed = await db('app_config', { method: 'POST', prefer: 'resolution=ignore-duplicates,return=representation', body: { key: `od:${ref}`, value: String(now) } });
        if (!claimed?.length) continue;
        const msg = noWarranty(doneMessage(group, cfg.text, conv.name || name)) || 'Dạ đơn của mình đã xong rồi ạ ✅';
        try {
          const res = await tellPsid(token, conv.psid, msg);
          await db('messages', { method: 'POST', prefer: 'resolution=ignore-duplicates', body: { page_id: pid, psid: conv.psid, from_page: true, by_bot: true, mid: res.message_id || null, text: msg, payload: { orderDone: true, mabot: true } } }).catch(() => {});
          for (const x of group) patch(x, { doneSentAt: now, doneWaitAt: 0 });
          out.notified++; pics.push([pid, token, conv.psid, drawDone(o.pageName, conv.name || name, group)]);
          thanks.push([pid, token, conv.psid, drawThanks(o.pageName, conv.name || name, group.map(x => ({ ...x, psid: x.psid || conv.psid })), items)]);
        } catch (e) {
          by(now); // gửi lỗi: lượt sau thử lại
          await db(`app_config?key=eq.${encodeURIComponent('od:' + ref)}`, { method: 'DELETE' }).catch(() => {});
          await db('logs', { method: 'POST', body: { page_id: pid, kind: 'error', detail: { where: 'order_done', ref, message: e.message } } }).catch(() => {});
        }
      }
    }
    if (Object.keys(patches).length) { out.updated += Object.keys(patches).length; plan.at = await patchOrders(uid, patches, now, plan.at); }
    for (const o of open) if (!SVC_FINAL.test(o.svcStatus || '')) { plan.st[String(o.providerOrderId)] = String(o.svcStatus || ''); if (svc.apiKey) by(now + PROGRESS_SAVE); }
  }
  return out;
}

// ── Hẹn giờ lên đơn (pg_cron, mỗi phút) ──
// Báo giá đã thu tiền có scheduleAt (app Android hẹn giờ): tới giờ máy chủ tạo đơn Baostar cho từng dòng như PC/app,
// ghi đơn vào phần 'orders' (cùng dạng orderRecord của app), bỏ báo giá, nhắn khách nếu còn trong 24 giờ. Chạy cả khi PC và điện thoại tắt.
// Mỗi lần hẹn chạy đúng 1 lần (khoá app_config 'sch:<id>:<giờ hẹn>'); dòng lỗi → bỏ hẹn giờ, ghi lỗi: báo giá ở "Đã thu, chưa tạo đơn" để tạo tay.
const UNSURE = 'Chưa rõ Baostar đã tạo đơn chưa, xem Lịch sử đơn trên Baostar trước khi tạo lại';
const linesOfQ = q => q.lines?.length ? q.lines : [{ id: 'l1', serviceId: q.serviceId, serviceName: q.serviceName, displayName: q.displayName, packageId: q.packageId, link: q.link, qty: q.qty, sell: q.sell, cost: q.cost, comments: q.comments || '' }];
const rid = p => `${p}_${Date.now().toString(36)}${Math.floor(Math.random() * 2 ** 30).toString(36)}`;
function orderRec(providerOrderId, provider, l, q, now) {
  const qty = Number(l.qty) || 0, sell = Number(l.sell || 0), cost = Number(l.cost || 0), n = Math.max(q.lines?.length || 0, 1);
  const total = Number(q.sell || 0), share = total > 0 ? sell / total : 1 / n;
  return { id: rid('ord'), at: now, source: 'service', provider, providerOrderId: String(providerOrderId), payCode: q.payCode || '', quoteLineId: l.id || '', groupSize: n,
    paidAmount: q.paidAmount == null ? sell : Math.round(Number(q.paidAmount) * share), paidAt: q.paidAt || now,
    serviceId: l.serviceId, serviceName: l.serviceName, displayName: l.displayName || l.serviceName, link: l.link, comments: l.comments || '',
    customerKey: q.customerKey || '', psid: q.psid || '', pageKey: q.pageKey || '', pageName: q.pageName || '', pageAvatar: q.pageAvatar || '',
    customer: { name: q.customer?.name || '', phone: '', address: '' },
    items: [{ name: l.displayName || l.serviceName, qty, price: qty > 0 ? sell / qty : 0, cost: qty > 0 ? cost / qty : 0 }],
    discount: 0, shipFee: 0, shipCost: 0, status: 'new', svcStatus: 'Pending', scheduled: true,
    ...(q.own || q.customerKey === 'own' ? { own: true } : {}), // đơn cho tài sản của mình (app Android): không tính doanh thu / lãi
    note: `Đơn dịch vụ #${providerOrderId} · ${q.payCode || ''} · lên theo giờ hẹn` };
}
// Ghi đơn mới + báo giá (sửa hoặc bỏ) vào kho, đọc lại bản mới nhất ngay trước khi ghi.
const saveScheduled = (uid, q, made, done, now) => editVault(uid, ['orders', 'quotes'], d => {
  if (!Object.keys(d).length) return false;
  const ov = d.orders?.value || { items: [], gone: {} }, qv = d.quotes?.value || { items: [], gone: {} };
  if (made.length) d.orders = bump(d.orders, now, { ...ov, items: [...(ov.items || []), ...made] });
  d.quotes = bump(d.quotes, now, done ? { ...qv, items: (qv.items || []).filter(x => x.id !== q.id), gone: { ...(qv.gone || {}), [q.id]: now } }
    : { ...qv, items: (qv.items || []).map(x => x.id === q.id ? { ...q, updatedAt: now } : x) });
});
// Tin báo khách đơn đã lên theo giờ hẹn: từng dịch vụ · số lượng · mã đơn, link, tiền đã nhận (như orderDoneText của app).
function placedText(q, made) {
  // Tên máy chủ ghi sẵn giới hạn gói: "… | 5 bài / ngày | VN( 1 tháng )".
  const limit = o => { const t = `${o.serviceName || ''} ${o.displayName || ''}`, d = t.match(/(\d+)\s*bài\s*\/\s*ngày/i), m = t.match(/(\d+)\s*tháng/i); return (d ? ` · tối đa ${d[1]} bài / ngày` : '') + (m ? ` · ${m[1]} tháng` : ''); };
  const all = made.every(isVip), how = 'mình cứ đăng bài bình thường, bài mới sẽ tự lên ạ ❤️', unit = o => /comment|cmt|bình luận/i.test(`${o.displayName || ''} ${o.serviceName || ''}`) ? 'bình luận' : 'like';
  const links = [...new Set(made.map(o => o.link).filter(Boolean))], paid = Number(q.paidAmount) > 0 ? Number(q.paidAmount) : Number(q.sell || 0);
  return ['Dạ shop đã lên đơn cho mình đúng giờ hẹn rồi ạ ✅',
    ...made.map(o => `• ${svcName(o)} · ${vn(o.items?.[0]?.qty)}${isVip(o) ? ` ${unit(o)} / bài mới${limit(o)}` : ''} · đơn #${o.providerOrderId}${links.length > 1 ? `\n   ${o.link}` : ''}`),
    ...(links.length === 1 ? [`🔗 ${links[0]}`] : []),
    // UID app đã lấy lúc hẹn giờ; Messenger tự biến thành link bấm được.
    ...new Set(linesOfQ(q).filter(l => made.some(o => o.quoteLineId === l.id)).map(l => [l.uid, l.uidShow].find(v => /^\d{5,30}$/.test(v || ''))).filter(Boolean).map(u => `🆔 UID: ${u}\n👉 Mở: https://www.facebook.com/${u}`)),
    ...(paid > 0 ? [`💰 Đã nhận: ${vn(paid)}đ${q.payCode ? ` (mã ${q.payCode})` : ''}`] : []),
    all ? `⏳ Gói đang được kích hoạt. Từ giờ ${how}` : '⏳ Đơn đang chạy, thường bắt đầu sau vài phút. Chạy xong shop báo mình nhé ❤️',
    ...(!all && made.some(isVip) ? [`📌 Riêng gói VIP: ${how}`] : [])].join('\n');
}
// Trạng thái bài hẹn (scheduled_posts) mà đơn tự lên trỏ tới; null = không phải bài hẹn của app.
async function postStateOf(q) {
  const m = String(linesOfQ(q)[0]?.link || '').match(/facebook\.com\/(\d+)\/posts\/(\d+)/);
  const row = m ? (await db(`scheduled_posts?post_id=eq.${m[1]}_${m[2]}&select=status,publish_at,error`))?.[0] || null : null;
  // Bài PC hẹn bằng lịch của Facebook (không có dòng scheduled_posts): hỏi Facebook bài đã công khai chưa; không đọc được thì không lên đơn.
  if (m && !row) return fb(`/${m[1]}_${m[2]}?fields=is_published`, await pageToken(m[1])).then(j => j.is_published === false ? { status: 'pending' } : null, e => ({ status: 'error', error: e.message }));
  // Bỏ lịch vì bấm "Đăng ngay" thì bài đã công khai, vẫn lên đơn; bỏ lịch vì xoá bài (Facebook báo không còn bài) thì không.
  if (row?.status === 'cancelled') {
    const live = await fb(`/${m[1]}_${m[2]}?fields=is_published`, await pageToken(m[1])).then(j => j.is_published === true, () => false);
    if (live) row.status = 'published';
  }
  return row;
}
// Khoá báo giá ngay trước khi tạo đơn (creatingAt, app và PC đều tôn trọng): đọc bản mới nhất, vì chủ shop có thể vừa bấm Tạo đơn,
// huỷ hoặc đổi giờ. Trả báo giá mới nhất đã khoá, null = không được tạo lúc này.
async function lockQuote(uid, q0, now) {
  let got = null;
  await editVault(uid, ['quotes'], d => {
    got = null;
    const q = (d.quotes?.value?.items || []).find(x => x?.id === q0.id);
    if (!q || q.state !== 'paid' || Number(q.scheduleAt) !== Number(q0.scheduleAt) || now - Number(q.creatingAt || 0) < 180e3) return false;
    Object.assign(q, { creatingAt: now, updatedAt: now });
    d.quotes = bump(d.quotes, now, d.quotes.value);
    got = q;
  });
  return got;
}
// Trễ hơn mức này là máy chủ đã ngừng / bị khoá qua giờ hẹn: chủ shop có thể đã bấm tạo tay trên điện thoại (chưa kịp đồng bộ) → không tự tạo.
const LATE_MS = 15 * 60e3;
async function scheduledOrders(now = Date.now()) {
  const rows = await db(`user_vault?select=fb_user_id,svc:data->svc,quotes:data->quotes,orders:data->orders,svcweb:data->svcweb&data->quotes->>value=like.*scheduleAt*`);
  const out = { scheduled: 0, scheduleErrors: 0 };
  for (const r of rows || []) {
    const uid = String(r.fb_user_id || ''), svc = r.svc?.value || {}, gone = r.quotes?.value?.gone || {}, orders = r.orders?.value?.items || [];
    if (!/^\d+$/.test(uid)) continue;
    const due = (r.quotes?.value?.items || []).filter(q => q?.state === 'paid' && Number(q.scheduleAt) > 0 && Number(q.scheduleAt) <= now && !gone[q.id]
      && now - Number(q.creatingAt || 0) >= 180e3 && /^[\w-]{1,80}$/.test(String(q.id)));
    for (const q0 of due) {
      if (out.scheduled + out.scheduleErrors >= 10) return out;
      // Đơn tự lên cho bài hẹn giờ: bài chưa đăng (hoặc đăng lỗi) thì chưa tạo đơn, tránh mất tiền cho bài đang ẩn.
      const post = q0.auto ? await postStateOf(q0) : null;
      if (post?.status === 'pending') {
        const at = Math.max((Date.parse(post.publish_at) || 0) + 180e3, now + 120e3);
        await saveScheduled(uid, { ...q0, scheduleAt: at }, [], false, now).catch(() => {});
        continue;
      }
      if (post?.status === 'cancelled') { await saveScheduled(uid, q0, [], true, now).catch(() => {}); continue; }
      if (post?.status === 'error') {
        await saveScheduled(uid, { ...q0, scheduleAt: 0, lastError: `Bài hẹn chưa đăng được (${post.error || 'lỗi'}) nên chưa lên đơn.`.slice(0, 300) }, [], false, now).catch(() => {});
        out.scheduleErrors++; continue;
      }
      const locked = await lockQuote(uid, q0, now);
      if (!locked) continue;
      const claimed = await db('app_config', { method: 'POST', prefer: 'resolution=ignore-duplicates,return=representation', body: { key: `sch:${q0.id}:${q0.scheduleAt}`, value: String(now) } });
      if (!claimed?.length) {
        // Lượt trước đã nhận lần hẹn này mà đứt giữa chừng: không biết dòng nào đã tạo → đánh dấu "chưa rõ" cho chủ shop xem lại, không kẹt mãi.
        const at = Number((await db(`app_config?key=eq.${encodeURIComponent(`sch:${q0.id}:${q0.scheduleAt}`)}&select=value`))?.[0]?.value || 0);
        if (at && now - at >= 180e3) {
          const lines = linesOfQ(locked).map(l => l.done?.providerOrderId ? l : { ...l, uncertain: now, error: UNSURE });
          await saveScheduled(uid, { ...locked, lines, creatingAt: 0, scheduleAt: 0, lastError: UNSURE }, [], false, now).catch(() => {});
          out.scheduleErrors++;
        }
        continue;
      }
      const q = JSON.parse(JSON.stringify(locked)), multi = !!q.lines?.length, made = [], errs = [];
      q.lines = linesOfQ(q);
      if (now - Number(q.scheduleAt) > LATE_MS) errs.push('Máy chủ ngừng qua giờ hẹn nên không tự tạo. Mở app điện thoại cho đồng bộ, còn thấy báo giá này thì bấm Tạo đơn.');
      else if (!svc.apiKey) errs.push('Chưa có API key dịch vụ trong kho chung (nhập ở PC, tab Dịch vụ).');
      else {
        const provider = (() => { try { return new URL(svc.apiUrl || 'https://smm.baostar.net/api/v2').host; } catch { return 'smm.baostar.net'; } })();
        for (const l of q.lines) {
          if (l.done?.providerOrderId) continue;
          const dup = orders.find(o => q.payCode && o.payCode === q.payCode && (!multi || o.quoteLineId === l.id));
          if (dup) { l.done = { orderId: dup.id, providerOrderId: dup.providerOrderId }; l.providerOrderId = dup.providerOrderId; continue; }
          // Lần trước mất kết nối lúc tạo (app hoặc máy chủ ghi): có thể đã trừ tiền, để chủ shop kiểm tra rồi bấm tạo lại trên app.
          if (l.uncertain) { errs.push(UNSURE); continue; }
          // Báo giá bot tạo khi gói chưa chọn máy chủ: lấy máy chủ đã gắn cho gói (như app lúc tạo đơn).
          l.serviceId ||= (svc.packages || []).find(p => p.id === l.packageId)?.serviceId;
          if (!l.serviceId) { l.error = `Gói ${l.displayName || ''} chưa chọn máy chủ`; errs.push(l.error); continue; }
          try {
            const res = await smmCall(svc, 'add', { service: Number(l.serviceId), link: orderTarget(svc, r.svcweb?.value, l), quantity: Number(l.qty), ...(String(l.comments || '').trim() ? { comments: l.comments } : {}) });
            const id = String(res?.order ?? res?.order_id ?? res?.orderId ?? res?.id ?? ''); // cùng cách đọc với PC và app
            if (!id || id === '0') throw Object.assign(new Error('Web dịch vụ không trả mã đơn.'), { unsure: true }); // không báo lỗi mà thiếu mã: có thể đã trừ tiền
            const rec = orderRec(id, provider, l, q, now);
            made.push(rec); l.done = { orderId: rec.id, providerOrderId: String(id) }; l.providerOrderId = String(id); l.error = '';
          } catch (e) { l.error = e.unsure ? `${e.message} · ${UNSURE}` : e.message; if (e.unsure) l.uncertain = now; errs.push(l.error); }
        }
      }
      const done = !errs.length;
      q.creatingAt = 0;
      if (!done) Object.assign(q, { scheduleAt: 0, lastError: `Hẹn giờ lên đơn lỗi: ${[...new Set(errs)].join('; ')}`.slice(0, 300) });
      try { await saveScheduled(uid, q, made, done, now); }
      catch (e) { await db('logs', { method: 'POST', body: { kind: 'error', detail: { where: 'schedule_save', user: uid, quote: q.id, made: made.map(o => o.providerOrderId), message: e.message } } }).catch(() => {}); }
      if (done) out.scheduled++; else out.scheduleErrors++;
      if (!made.length) { await db('logs', { method: 'POST', body: { kind: 'error', detail: { where: 'schedule', user: uid, quote: q.id, message: errs.join('; ') } } }).catch(() => {}); continue; }
      // Báo khách đơn đã lên (chỉ khi còn trong 24 giờ Facebook cho nhắn).
      const pid = String(q.pageKey || ''), psid = String(q.psid || '');
      if (!/^\d+$/.test(pid) || !psid) continue;
      try {
        const conv = (await db(`conversations?page_id=eq.${pid}&psid=eq.${encodeURIComponent(psid)}&select=psid,last_customer_at`))?.[0];
        const token = conv && now - (Date.parse(conv.last_customer_at || '') || 0) < 23.5 * 36e5 ? await pageToken(pid) : null;
        if (!token) continue;
        const msg = noWarranty(placedText(q, made));
        const res = await tellPsid(token, psid, msg);
        await db('messages', { method: 'POST', prefer: 'resolution=ignore-duplicates', body: { page_id: pid, psid, from_page: true, by_bot: true, mid: res.message_id || null, text: msg, payload: { scheduled: true, mabot: true } } }).catch(() => {});
        if (pics.length < PIC_MAX) pics.push([pid, token, psid, drawPlaced(q, made, now)]);
      } catch (e) { await db('logs', { method: 'POST', body: { page_id: pid, kind: 'error', detail: { where: 'schedule_notify', message: e.message } } }).catch(() => {}); }
    }
  }
  return out;
}

// ── Kho theo tài khoản Facebook: tin mẫu, gói bán, API key, tài khoản ngân hàng… ──
// Xác minh token người dùng thuộc đúng app này (debug_token) rồi dùng user_id Facebook làm khoá; không cần đăng nhập máy chủ.
// Lưu tạm 10 phút theo token: app hỏi máy chủ mỗi 10–15 giây, gọi debug_token mỗi lần sẽ hết hạn mức gọi Graph của app.
const userCache = new Map(), pagesCache = new Map(), CACHE_TTL = 10 * 60e3;
const cacheGet = (m, k) => { const h = m.get(k); return h && h.until > Date.now() ? h.v : undefined; };
const cacheSet = (m, k, v, until = Date.now() + CACHE_TTL) => { if (m.size > 1000) m.clear(); m.set(k, { v, until: Math.min(until, Date.now() + CACHE_TTL) }); return v; };
async function fbUser(userToken) {
  const hit = cacheGet(userCache, userToken); if (hit) return hit;
  const secret = env('FB_APP_SECRET');
  if (!secret) throw new Error('Chưa dán FB_APP_SECRET vào Secrets của Edge Functions.');
  if (!userToken) throw new Error('Thiếu token Facebook.');
  const d = (await fb(`/debug_token?input_token=${encodeURIComponent(userToken)}`, `${APP_ID}|${secret}`)).data || {};
  if (!d.is_valid || String(d.app_id) !== APP_ID || !/^\d+$/.test(String(d.user_id || ''))) throw new Error('Token Facebook không hợp lệ.');
  return cacheSet(userCache, userToken, String(d.user_id), Number(d.expires_at) ? Number(d.expires_at) * 1000 : Infinity);
}
// have = { phần: at } máy đã có: chỉ trả phần đổi (app điện thoại giữ bản sao, khỏi tải lại vài MB ảnh tin mẫu mỗi lần).
const changedParts = (data, have) => !have || typeof have !== 'object' ? data : Object.fromEntries(Object.entries(data).filter(([k, v]) => have[k] !== v?.at));
// Máy đã có bản sao: hỏi mốc của từng phần trước, chỉ đọc từ CSDL phần đã đổi. Phần mới thêm vào kho phải ghi tên vào đây.
const VAULT_PARTS = ['orders', 'quotes', 'crm', 'crmApp', 'tpl', 'vars', 'svc', 'svcweb', 'auto', 'shop', 'inbox', 'plan', 'followup', 'donenotify'];
async function vault_get({ userToken, have }) {
  const id = await fbUser(userToken);
  if (have && typeof have === 'object' && Object.keys(have).length) {
    const names = [...new Set([...VAULT_PARTS, ...Object.keys(have)])].filter(k => /^\w{1,40}$/.test(k));
    const ats = (await db(`user_vault?fb_user_id=eq.${id}&select=updated_at,${names.map(k => `${k}:data->${k}->at`).join(',')}`))?.[0] || {};
    const changed = names.filter(k => ats[k] != null && ats[k] !== have[k]);
    const row = changed.length ? (await db(`user_vault?fb_user_id=eq.${id}&select=${changed.map(k => `${k}:data->${k}`).join(',')}`))?.[0] || {} : {};
    return { user: id, data: Object.fromEntries(changed.filter(k => row[k]).map(k => [k, row[k]])), updated_at: ats.updated_at || null };
  }
  const row = (await db(`user_vault?fb_user_id=eq.${id}&select=data,updated_at`))?.[0];
  return { user: id, data: changedParts(row?.data || {}, have), updated_at: row?.updated_at || null };
}
// Danh sách { items, gone } (đơn, báo giá, nhãn khách): gộp theo id như mergeList của PC / app, bản sửa sau thắng, id đã xoá không quay lại.
// Khách đã xoá mà sau đó được gắn nhãn / ghi chú tay lại thì sống lại (id khách có dấu |); đơn, báo giá đã xoá thì không.
const revived = (x, t) => String(x.id).includes('|') && Number(x.updatedAt || x.at || 0) > t && !!(x.manualLabels?.length || x.notes?.length || x.stage || x.orderStatus);
const isList = v => Array.isArray(v?.items) && !!v.gone && typeof v.gone === 'object';
function mergeLists(mine, cur) {
  const stamp = x => Number(x?.updatedAt || x?.at || 0), gone = { ...cur.gone }, by = new Map();
  for (const [id, t] of Object.entries(mine.gone)) gone[id] = Math.max(Number(gone[id]) || 0, Number(t) || 0);
  for (const x of [...mine.items, ...cur.items]) { if (!x?.id || x.id in gone && !revived(x, gone[x.id])) continue; const c = by.get(x.id); if (!c || stamp(x) > stamp(c)) by.set(x.id, x); }
  return { ...cur, ...mine, items: [...by.values()], gone };
}
// Tin mẫu { templates, categories, tags, gone }: gộp theo từng mẫu (điện thoại và PC cùng thêm mẫu lúc máy chủ khoá thì giữ cả hai).
// Bản app cũ (một trong hai bên thiếu "gone") thì vẫn thay cả phần như trước. Gộp xong y hệt bản vừa gửi thì giữ mốc của máy gửi, khỏi trả lại vài MB ảnh.
const isTpl = v => Array.isArray(v?.templates);
function mergeTpl(v, cur) {
  const m = mergeLists({ items: v.value.templates, gone: v.value.gone }, { items: cur.value.templates, gone: cur.value.gone });
  const same = v.at > (cur.at || 0) && m.items.length === v.value.templates.length && m.items.every((x, i) => x === v.value.templates[i]) && Object.keys(m.gone).length === Object.keys(v.value.gone).length;
  const value = { ...cur.value, ...v.value, templates: m.items, gone: m.gone };
  return same ? { at: v.at, value } : bump(cur, v.at + 1, value);
}
// Ghi từng phần (parts: { tên: { at, value } }). Danh sách thì gộp (máy kia vừa thêm đơn, hoặc đồng hồ hai máy lệch nhau, không mất đơn nào);
// phần khác thì bản trên máy chủ mới hơn được giữ.
async function vault_set({ userToken, parts, have }) {
  const id = await fbUser(userToken);
  if (!parts || typeof parts !== 'object') throw new Error('Thiếu dữ liệu.');
  if (JSON.stringify(parts).length > 15e6) throw new Error('Dữ liệu quá lớn (tối đa 15MB, thường do ảnh trong tin mẫu).');
  const keys = Object.keys(parts).filter(k => /^\w{1,40}$/.test(k) && parts[k] && typeof parts[k].at === 'number');
  const cur = keys.length ? await editVault(id, keys, d => {
    for (const k of keys) {
      const v = parts[k];
      if (isList(v.value) && isList(d[k]?.value)) d[k] = bump(d[k], v.at, mergeLists(v.value, d[k].value));
      else if (isTpl(v.value) && v.value.gone && isTpl(d[k]?.value) && d[k].value.gone) d[k] = mergeTpl(v, d[k]);
      else if (!d[k] || v.at >= (d[k].at || 0)) d[k] = { at: v.at, value: v.value };
    }
  }) : {};
  // Trả máy gửi: phần vừa ghi mà bản trên máy chủ khác bản máy gửi (đã gộp), cộng phần khác đã đổi so với have (như vault_get, chỉ đọc mốc trước).
  const out = Object.fromEntries(Object.entries(cur).filter(([k, v]) => v?.at !== parts[k]?.at));
  const rest = await vault_get({ userToken, have: have && typeof have === 'object' ? { ...have, ...Object.fromEntries(Object.entries(cur).map(([k, v]) => [k, v?.at])) } : have });
  return { user: id, data: { ...rest.data, ...out } };
}

// Mã API AI (Cloudflare, Agnes, ModelScope) điền trên máy tính, app Android cùng tài khoản Facebook tự nhận. Tách khỏi user_vault vì kho được giữ dạng chữ thường
// trên các máy. Mã hoá AES-GCM bằng khoá suy từ FB_APP_SECRET (không nằm trong CSDL), gắn với uid nên bản của người này không giải được cho người khác.
const aiKeyCipher = async () => crypto.subtle.importKey('raw', await crypto.subtle.digest('SHA-256', new TextEncoder().encode('ai-keys|' + env('FB_APP_SECRET'))), 'AES-GCM', false, ['encrypt', 'decrypt']);
const b64 = u8 => btoa(String.fromCharCode(...u8)), unb64 = s => Uint8Array.from(atob(s), c => c.charCodeAt(0));
async function ai_keys({ userToken, value, have }) {
  const uid = await fbUser(userToken), key = `aikeys:${uid}`, aad = new TextEncoder().encode(uid);
  if (value) {
    const v = {}, ok = (k, re) => { if (re.test(String(value[k] || ''))) v[k] = String(value[k]); };
    ok('account', /^[a-f0-9]{32}$/i); ok('token', /^[\w-]{20,200}$/); ok('agnes', /^[\x21-\x7e]{10,300}$/); ok('modelscope', /^[\x21-\x7e]{10,300}$/);
    if (!v.account || !v.token) throw new Error('Mã API Cloudflare không đúng dạng.');
    const iv = crypto.getRandomValues(new Uint8Array(12)), at = Date.now();
    const enc = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: aad }, await aiKeyCipher(), new TextEncoder().encode(JSON.stringify(v))));
    await db('app_config', { method: 'POST', prefer: 'resolution=merge-duplicates', body: { key, value: JSON.stringify({ at, iv: b64(iv), enc: b64(enc) }) } });
    return { at };
  }
  const row = JSON.parse((await db(`app_config?key=eq.${encodeURIComponent(key)}&select=value`))?.[0]?.value || 'null');
  if (!row || row.at === have) return { at: row?.at || 0 };
  const raw = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: unb64(row.iv), additionalData: aad }, await aiKeyCipher(), unb64(row.enc));
  return { at: row.at, value: JSON.parse(new TextDecoder().decode(raw)) };
}

// Đổi token đăng nhập ngắn hạn (1–2 giờ) của app thành token 60 ngày, kèm token Page lấy từ đó (không hết hạn).
// Chỉ trả cho người đang cầm token hợp lệ của đúng app này và đúng tài khoản đó (debug_token) → không cần đăng nhập máy chủ.
async function long_token({ userToken }) {
  await fbUser(userToken);
  const long = await fb(`/oauth/access_token?grant_type=fb_exchange_token&client_id=${APP_ID}&client_secret=${encodeURIComponent(env('FB_APP_SECRET'))}&fb_exchange_token=${encodeURIComponent(userToken)}`);
  let next = `${GRAPH}/me/accounts?fields=id,access_token&limit=100&access_token=${long.access_token}`, pages = [];
  for (let i = 0; next && i < 5; i++) { const r = await fb(next); pages.push(...(r.data || []).map(p => ({ id: p.id, access_token: p.access_token }))); next = r.paging?.next; }
  await refreshPageTokens(pages).catch(() => {});
  return { token: long.access_token, expires_in: Number(long.expires_in) || 60 * 86400, pages };
}
// Đổi mật khẩu / Facebook đóng phiên → mọi token Page lấy từ phiên cũ chết ("session has been invalidated").
// Trước đây chỉ nút Kết nối trên PC ghi lại token, nên đăng nhập lại trên app vẫn để máy chủ cầm token chết.
// Mỗi lần long_token (đăng nhập app / PC) ghi token Page mới (lấy từ token 60 ngày → không hết hạn) cho Page máy chủ đã có.
async function refreshPageTokens(pages) {
  const ok = (pages || []).filter(p => /^\d+$/.test(String(p.id)) && p.access_token);
  if (!ok.length) return 0;
  const have = new Map(((await db(`page_tokens?page_id=in.(${ok.map(p => p.id).join(',')})&select=page_id,token`)) || []).map(r => [String(r.page_id), r.token]));
  const stale = ok.filter(p => have.has(String(p.id)) && have.get(String(p.id)) !== p.access_token);
  await Promise.all(stale.map(p => db(`page_tokens?page_id=eq.${p.id}`, { method: 'PATCH', body: { token: p.access_token, updated_at: new Date().toISOString() } })));
  return stale.length;
}

// App Android: các Page tài khoản Facebook này quản lý (đọc bằng chính token người dùng).
async function myPages(userToken) {
  let next = `${GRAPH}/me/accounts?fields=id&limit=100&access_token=${encodeURIComponent(userToken)}`, ids = [];
  for (let i = 0; next && i < 5; i++) { const r = await fb(next); ids.push(...(r.data || []).map(p => String(p.id))); next = r.paging?.next; }
  return ids;
}
// App Android › Kiểm tra nhận tin: từng mắt xích Facebook → máy chủ → điện thoại, để thấy chỗ hỏng.
async function diag({ userToken }) {
  const id = await fbUser(userToken), ids = await myPages(userToken);
  const sub = await fb(`/${APP_ID}/subscriptions`, `${APP_ID}|${env('FB_APP_SECRET')}`).then(r => (r.data || []).find(s => s.object === 'page') || null, e => ({ error: e.message }));
  const app = sub?.error ? { error: sub.error } : { active: !!sub?.active, url: sub?.callback_url || '', fields: (sub?.fields || []).map(f => f.name || f) };
  const pages = await Promise.all(ids.map(async pid => {
    const token = await pageToken(pid).catch(() => '');
    const fields = token ? await fb(`/${pid}/subscribed_apps`, token).then(r => (r.data || []).find(a => a.id === APP_ID)?.subscribed_fields || [], e => 'Lỗi: ' + e.message + (/session has been invalidated|Error validating access token/i.test(e.message) ? ' → Đăng xuất rồi đăng nhập lại app để máy chủ lấy token Page mới.' : '')) : [];
    const last = (await db(`messages?page_id=eq.${pid}&from_page=eq.false&order=created_at.desc&limit=1&select=created_at`))?.[0]?.created_at || null;
    const err = (await db(`logs?page_id=eq.${pid}&kind=eq.error&order=created_at.desc&limit=1&select=created_at,detail`))?.[0] || null;
    const name = (await db(`pages?id=eq.${pid}&select=name`))?.[0]?.name || pid;
    return { id: pid, name, token: !!token, fields, lastCustomerAt: last, lastError: err };
  }));
  const devices = ((await db(`push_devices?fb_user_id=eq.${id}&select=token,updated_at&order=updated_at.desc`)) || []).map(d => ({ reply: d.token.startsWith('d:'), updated_at: d.updated_at }));
  return { app, pages, devices };
}
// App Android: lưu mã FCM của máy cùng các Page tài khoản Facebook này quản lý → webhook báo tin khách mới về máy.
async function push_register({ userToken, fcmToken, mode }) {
  const id = await fbUser(userToken);
  if (!/^[\w:-]{20,4096}$/.test(String(fcmToken || ''))) throw new Error('Mã thông báo không hợp lệ.');
  const ids = await myPages(userToken);
  pagesCache.delete(userToken);
  // mode 'data': app tự hiện thông báo (có ô Trả lời) → lưu mã kèm tiền tố "d:" để webhook gửi tin chỉ có dữ liệu; xoá dòng kiểu kia để không báo 2 lần.
  const data = mode === 'data', key = (data ? 'd:' : '') + fcmToken, other = (data ? '' : 'd:') + fcmToken;
  await db('push_devices?on_conflict=token', { method: 'POST', prefer: 'resolution=merge-duplicates', body: { token: key, fb_user_id: id, page_ids: ids, updated_at: new Date().toISOString() } });
  await db(`push_devices?token=eq.${encodeURIComponent(other)}`, { method: 'DELETE' }).catch(() => {});
  // Page chưa từng "Kết nối" trên PC thì máy chủ không có token và Facebook không gửi tin về → app không nhận được gì
  // cho tới khi tải lại. Tự kết nối các Page đó (bot để tắt, không tự trả lời khách); Page đã kết nối thì đăng ký lại webhook.
  const missing = [];
  await ensureAppFields().catch(() => {});
  await Promise.all(ids.map(async pid => { const t = await pageToken(pid).catch(() => ''); if (t) await subscribe(pid, t).catch(() => {}); else missing.push(pid); }));
  if (missing.length) await connect({ userToken, pageIds: missing, botOff: true }).catch(() => {});
  await fixAutoConnected(ids.filter(pid => /^\d+$/.test(String(pid)) && !missing.includes(pid))).catch(() => {});
  return { ok: true, pages: ids.length };
}
// Page app tự nối trước khi sửa (chỉ ghi bot_enabled=false) vẫn ẩn/thích bình luận vì cột mặc định bật. Dấu hiệu chắc chắn:
// dòng cài đặt tạo cùng lúc với Page (updated_at ≈ pages.connected_at; mọi chỗ sửa cài đặt ở PC/app đều ghi updated_at mới),
// bot tắt ngay từ đầu (PC nối Page thì bot bật) và chưa có gì khác được đặt. Dòng Văn đã sửa thì không đụng. Chạy lại vô hại.
async function fixAutoConnected(ids) {
  if (!ids.length) return;
  const [rows, pages] = await Promise.all([
    db(`page_settings?page_id=in.(${ids.join(',')})&bot_enabled=eq.false&or=(hide_phone.eq.true,hide_link.eq.true,like_comments.eq.true)&select=*`),
    db(`pages?id=in.(${ids.join(',')})&select=id,connected_at`),
  ]);
  const at = new Map((pages || []).map(p => [String(p.id), Date.parse(p.connected_at)]));
  const untouched = s => Math.abs(Date.parse(s.updated_at) - at.get(String(s.page_id))) < 60e3 && (s.pause_minutes ?? 30) === 30 && !s.fallback_text && !s.greeting
    && !s.welcome_flow_id && !(s.persistent_menu || []).length && !(s.ice_breakers || []).length;
  const fix = (rows || []).filter(untouched).map(s => s.page_id);
  if (fix.length) await db(`page_settings?page_id=in.(${fix.join(',')})`, { method: 'PATCH', body: { hide_phone: false, hide_link: false, like_comments: false } });
}
// App Android: hộp thư đọc thẳng từ CSDL máy chủ bot (nhanh, có tên + ảnh khách), chỉ Page của đúng tài khoản Facebook đó.
// Có pageId + psid → tin nhắn của một khách; không có → danh sách hội thoại mới nhất.
async function userPages(userToken) {
  const id = await fbUser(userToken);
  const hit = cacheGet(pagesCache, userToken); if (hit) return hit;
  const stored = (await db(`push_devices?fb_user_id=eq.${id}&select=page_ids`)) || [];
  // Hỏi Facebook (10 phút một lần), không tin danh sách lưu lúc đăng ký thông báo: người đã bị gỡ khỏi Page phải mất quyền đọc tin.
  // Chỉ khi không hỏi được Facebook (mạng, hạn mức) mới dùng tạm danh sách đã lưu.
  let ids;
  try { ids = await myPages(userToken); } catch (e) {
    if (!stored.length) throw e;
    return [...new Set(stored.flatMap(r => r.page_ids || []))];
  }
  // Bỏ Page đã mất quyền khỏi danh sách nhận thông báo đẩy.
  if (stored.some(r => (r.page_ids || []).some(p => !ids.includes(p)))) await db(`push_devices?fb_user_id=eq.${id}`, { method: 'PATCH', body: { page_ids: ids } }).catch(() => {});
  return cacheSet(pagesCache, userToken, ids);
}
// Kịch bản tài khoản này được xem / sửa. Bảng flows không có cột chủ mà app Meta mở cho mọi người đăng nhập:
//  - kịch bản do tài khoản ngoài tạo có dấu app_config 'flowown:<id>' = mã Facebook → chỉ người đó thấy;
//  - còn lại (PC, chủ máy chủ tạo) chỉ dành cho người quản lý Page nối đầu tiên, hoặc Page đang dùng một kịch bản trong số đó.
async function myFlows(userToken) {
  const uid = await fbUser(userToken), ids = await userPages(userToken);
  if (!ids.length) return { boss: false, uid, list: [] };
  const inPages = `page_id=in.(${ids.join(',')})`;
  const [all, marks, first, rules, welcome] = await Promise.all([
    db('flows?select=id,name,steps,created_at&order=created_at'), db('app_config?key=like.flowown:*&select=key,value'),
    db('pages?select=id&order=connected_at.asc&limit=1'),
    db(`rules?${inPages}&flow_id=not.is.null&select=flow_id`), db(`page_settings?${inPages}&welcome_flow_id=not.is.null&select=welcome_flow_id`),
  ]);
  const own = new Map((marks || []).map(m => [m.key.slice(8), m.value]));
  const used = [...(rules || []).map(r => r.flow_id), ...(welcome || []).map(r => r.welcome_flow_id)];
  const boss = ids.includes(String(first?.[0]?.id)) || (all || []).some(f => !own.has(f.id) && used.includes(f.id));
  return { boss, uid, list: (all || []).filter(f => own.has(f.id) ? own.get(f.id) === uid : boss) };
}
// since: chỉ hội thoại có tin mới từ mốc đó. last: giờ tin cuối máy đã có → không có tin mới thì trả rỗng, khỏi gửi lại 50 tin mỗi 10 giây.
async function inbox({ userToken, pageId, psid, since, last }) {
  const ids = await userPages(userToken);
  if (pageId) {
    if (!/^\d+$/.test(String(pageId)) || !/^\d+$/.test(String(psid)) || !ids.includes(String(pageId))) throw new Error('Không có quyền xem hội thoại này.');
    if (last && Date.parse((await db(`messages?page_id=eq.${pageId}&psid=eq.${psid}&order=created_at.desc&limit=1&select=created_at`))?.[0]?.created_at) === Date.parse(last)) {
      await db(`conversations?page_id=eq.${pageId}&psid=eq.${psid}&unread=gt.0`, { method: 'PATCH', body: { unread: 0 } }).catch(() => {});
      return { messages: [], same: true };
    }
    const [messages, conv, dlv] = await Promise.all([
      db(`messages?page_id=eq.${pageId}&psid=eq.${psid}&order=created_at.desc&limit=50&select=from_page,text,created_at`),
      db(`conversations?page_id=eq.${pageId}&psid=eq.${psid}&select=read_watermark,last_customer_at&limit=1`).catch(() => []),
      db(`app_config?key=eq.dlv:${pageId}:${psid}&select=value&limit=1`).catch(() => []),
    ]);
    // Mở hội thoại trên app = đã đọc (không thì số chưa đọc quay lại ở lần tải sau).
    await db(`conversations?page_id=eq.${pageId}&psid=eq.${psid}&unread=gt.0`, { method: 'PATCH', body: { unread: 0 } }).catch(() => {});
    // readAt: khách đã xem mọi tin Page gửi trước mốc này (webhook message_reads).
    return { messages, readAt: conv?.[0]?.read_watermark || null, lastCustomerAt: conv?.[0]?.last_customer_at || null, deliveredAt: dlv?.[0]?.value || null };
  }
  if (!ids.length) return { conversations: [] };
  return { conversations: await db(`conversations?page_id=in.(${ids.join(',')})&last_customer_at=not.is.null${Number.isNaN(Date.parse(since)) ? '' : `&last_at=gte.${new Date(since).toISOString()}`}&order=last_at.desc&limit=300&select=page_id,psid,name,pic,last_text,last_at,unread,last_customer_at,bot_paused_until`) };
}

// App Android: bình luận khách mà webhook đã lưu (logs kind=comment_in) trong `days` ngày gần nhất, chỉ Page của người dùng.
// App gộp với bình luận đọc từ Facebook để thấy bình luận ở mọi bài, kể cả bài cũ.
async function comments({ userToken, days = 30 }) {
  const ids = await userPages(userToken);
  if (!ids.length) return { comments: [] };
  const nd = Math.min(Math.max(Number(days) || 30, 1), 90);
  const since = new Date(Date.now() - nd * 864e5).toISOString();
  const rows = (await db(`logs?kind=eq.comment_in&page_id=in.(${ids.join(',')})&created_at=gte.${since}&order=created_at.desc&limit=500&select=page_id,detail`)) || [];
  return { comments: rows.map(r => ({ page_id: r.page_id, ...(r.detail || {}) })) };
}

// App Android, tab Tự động: nhật ký việc máy chủ đã tự làm (trả lời từ khoá, ẩn / thích / trả lời bình luận, khách đặt đơn, lỗi)
// cho các Page của người dùng, mới nhất trước.
const AUTO_KINDS = ['keyword', 'comment', 'order', 'error'];
async function auto_log({ userToken, days = 7 }) {
  const ids = await userPages(userToken);
  if (!ids.length) return { logs: [] };
  const since = new Date(Date.now() - Math.min(Math.max(Number(days) || 7, 1), 30) * 864e5).toISOString();
  const rows = (await db(`logs?page_id=in.(${ids.join(',')})&kind=in.(${AUTO_KINDS.join(',')})&created_at=gte.${since}&order=created_at.desc&limit=300&select=page_id,kind,detail,created_at`)) || [];
  return { logs: rows };
}

// App Android: bật/tắt bot từng Page, tạm dừng bot với một khách (minutes = 0 → bật lại ngay).
// App Android: đọc/sửa cài đặt bot (page_settings), câu trả lời theo từ khoá (rules kind=message), menu Messenger.
// set: chỉ nhận các cột dưới đây; rules: {upsert:[...], remove:[id]}; apply: đẩy lời chào/menu/câu hỏi gợi ý lên Messenger.
// Danh sách từ cấm: mảng hoặc chữ nhiều dòng / dấu phẩy → tối đa 200 từ, bỏ trùng, bỏ rỗng.
const cleanWords = v => [...new Set((Array.isArray(v) ? v : String(v || '').split(/[\n,]/)).map(w => String(w).trim().toLowerCase()).filter(Boolean))].slice(0, 200);
const SETTING_KEYS = ['bot_enabled', 'pause_minutes', 'fallback_text', 'welcome_flow_id', 'greeting', 'persistent_menu', 'ice_breakers', 'hide_phone', 'hide_link', 'like_comments'];
const RULE_KEYS = ['name', 'keywords', 'match', 'reply', 'enabled', 'priority', 'flow_id', 'image_url', 'quick_replies'];
// Quy tắc trả lời bình luận (kind=comment): thêm câu trả lời công khai và bài áp dụng (post_id trống = mọi bài).
const COMMENT_KEYS = [...RULE_KEYS, 'public_reply', 'post_id'];
async function bot_settings({ userToken, pageId, set, rules, apply }) {
  const ids = await userPages(userToken);
  if (pageId !== undefined && !ids.includes(String(pageId))) throw new Error('Không có quyền với Page này.');
  const pick = (o, keys) => Object.fromEntries(Object.entries(o || {}).filter(([k]) => keys.includes(k)));
  let applied = null;
  if (pageId !== undefined) {
    const row = pick(set, SETTING_KEYS);
    if ('welcome_flow_id' in row && !/^[0-9a-f-]{36}$/i.test(String(row.welcome_flow_id))) row.welcome_flow_id = null;
    if (set && 'typing_seconds' in set) await db('app_config?on_conflict=key', { method: 'POST', prefer: 'resolution=merge-duplicates', body: { key: `typing:${pageId}`, value: String(Math.max(0, Math.min(10, Number(set.typing_seconds) || 0))) } });
    // Từ cấm (mỗi dòng một từ): bình luận chứa từ này bị ẩn. Lưu app_config 'hidewords:<page>', không thêm cột CSDL.
    if (set && 'hide_words' in set) await db('app_config?on_conflict=key', { method: 'POST', prefer: 'resolution=merge-duplicates', body: { key: `hidewords:${pageId}`, value: cleanWords(set.hide_words).join('\n') } });
    if (Object.keys(row).length) await db('page_settings?on_conflict=page_id', { method: 'POST', prefer: 'resolution=merge-duplicates', body: { ...row, page_id: String(pageId), updated_at: new Date().toISOString() } });
    for (const r of rules?.upsert || []) {
      const kind = r.kind === 'comment' ? 'comment' : 'message';
      const body = { ...pick(r, kind === 'comment' ? COMMENT_KEYS : RULE_KEYS), kind, page_id: String(pageId) };
      if ('post_id' in body && !/^[\d_]{1,64}$/.test(String(body.post_id || ''))) body.post_id = null;
      if (r.id) { if (!/^[0-9a-f-]{36}$/i.test(String(r.id))) throw new Error('Mã câu trả lời không hợp lệ.'); await db(`rules?id=eq.${r.id}&page_id=eq.${pageId}`, { method: 'PATCH', body }); }
      else await db('rules', { method: 'POST', body });
    }
    for (const id of rules?.remove || []) if (/^[0-9a-f-]{36}$/i.test(String(id))) await db(`rules?id=eq.${id}&page_id=eq.${pageId}`, { method: 'DELETE' });
    // Đã lưu CSDL; Facebook từ chối thì báo riêng để app không nói nhầm là chưa lưu.
    if (apply) applied = await profile({ pageId: String(pageId) }).catch(e => ({ ok: false, error: e.message }));
  }
  if (!ids.length) return { settings: [], rules: [], comment_rules: [], flows: [] };
  const [settings, list, commentRules, flows] = await Promise.all([
    db(`page_settings?page_id=in.(${ids.join(',')})&select=*`),
    db(`rules?kind=eq.message&page_id=in.(${ids.join(',')})&select=id,page_id,${RULE_KEYS.join(',')},hits&order=priority.desc,created_at`),
    // Riêng khoá comment_rules: app cũ đọc 'rules' là từ khoá tin nhắn, không lẫn quy tắc bình luận.
    db(`rules?kind=eq.comment&page_id=in.(${ids.join(',')})&select=id,page_id,${COMMENT_KEYS.join(',')},hits&order=priority.desc,created_at`),
    myFlows(userToken).then(r => r.list.map(({ id, name, steps }) => ({ id, name, steps })), () => []), // steps: xem trước bước đầu ở "Thử từ khoá"
  ]);
  // Số giây "đang soạn tin" lưu ở app_config (không thêm cột CSDL).
  const typing = await db(`app_config?key=in.(${ids.flatMap(i => ['typing:' + i, 'hidewords:' + i]).join(',')})&select=key,value`).catch(() => []);
  for (const t of typing || []) {
    const [k, id] = t.key.split(':'), s = settings.find(x => x.page_id === id);
    if (s && k === 'typing') s.typing_seconds = Number(t.value);
    if (s && k === 'hidewords') s.hide_words = cleanWords(t.value);
  }
  return { settings, rules: list, comment_rules: commentRules, flows, applied };
}

// App Android: kịch bản bot (bảng flows, dùng chung với mục Tự động › Kịch bản trên PC). save: [{id?, name, steps}], remove: [id].
async function flows({ userToken, save, remove }) {
  if (!(await userPages(userToken)).length) throw new Error('Tài khoản này chưa nối Page nào với máy chủ bot.');
  const uuid = v => /^[0-9a-f-]{36}$/i.test(String(v || ''));
  const { boss, uid, list } = await myFlows(userToken), mine = id => list.some(f => f.id === String(id).toLowerCase());
  if ([...(save || []).map(f => f.id), ...(remove || [])].some(id => uuid(id) && !mine(id))) throw new Error('Kịch bản này không thuộc tài khoản của bạn (hoặc đã bị xoá).');
  const saved = [];
  for (const f of save || []) {
    const row = { name: String(f.name || '').trim().slice(0, 120), steps: Array.isArray(f.steps) ? f.steps : [] };
    if (!row.name || !row.steps.length) throw new Error('Kịch bản cần tên và ít nhất 1 bước.');
    if (JSON.stringify(row.steps).length > 200e3) throw new Error('Kịch bản quá dài.');
    const r = uuid(f.id) ? await db(`flows?id=eq.${f.id}`, { method: 'PATCH', prefer: 'return=representation', body: row })
      : await db('flows', { method: 'POST', prefer: 'return=representation', body: row });
    if (!r?.[0]) continue;
    saved.push(r[0].id);
    if (!uuid(f.id) && !boss) await db('app_config', { method: 'POST', body: { key: `flowown:${r[0].id}`, value: uid } });
  }
  for (const id of remove || []) if (uuid(id)) {
    // Gỡ kịch bản khỏi quy tắc / lời chào đang trỏ tới (như PC) để bot không im lặng.
    await db(`rules?flow_id=eq.${id}`, { method: 'PATCH', body: { flow_id: null } }).catch(() => {});
    await db(`page_settings?welcome_flow_id=eq.${id}`, { method: 'PATCH', body: { welcome_flow_id: null } }).catch(() => {});
    await db(`flows?id=eq.${id}`, { method: 'DELETE' });
    await db(`app_config?key=eq.flowown:${id}`, { method: 'DELETE' }).catch(() => {});
  }
  return { flows: save?.length || remove?.length ? (await myFlows(userToken)).list : list, saved };
}

// App: gửi kịch bản cho 1 khách từ màn hội thoại. Hàm fb-webhook chạy kịch bản (nó có runStep); gửi qua chữ ký FB_APP_SECRET như Facebook.
async function run_flow({ userToken, pageId, psid, flowId, stepId }) {
  if (!(await userPages(userToken)).includes(String(pageId))) throw new Error('Không có quyền với Page này.');
  if (!/^\d+$/.test(String(psid)) || !/^[0-9a-f-]{36}$/i.test(String(flowId || ''))) throw new Error('Thiếu khách hoặc kịch bản.');
  if (stepId != null && !/^[\w-]{1,64}$/.test(String(stepId))) throw new Error('Bước kịch bản không hợp lệ.');
  if (!(await myFlows(userToken)).list.some(f => f.id === String(flowId).toLowerCase())) throw new Error('Kịch bản này không thuộc tài khoản của bạn (hoặc đã bị xoá).');
  const raw = JSON.stringify({ object: 'run_flow', pageId: String(pageId), psid: String(psid), flowId: String(flowId), ...(stepId ? { stepId: String(stepId) } : {}) });
  const key = await crypto.subtle.importKey('raw', new TextEncoder().encode(env('FB_APP_SECRET')), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const sig = [...new Uint8Array(await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(raw)))].map(b => b.toString(16).padStart(2, '0')).join('');
  const r = await fetch(`${env('SUPABASE_URL')}/functions/v1/fb-webhook`, { method: 'POST', headers: { 'content-type': 'application/json', 'x-hub-signature-256': 'sha256=' + sig }, body: raw });
  const j = await r.json().catch(() => ({}));
  if (!r.ok || j.ok === false) {
    const why = String(j.error || `Máy chủ bot trả lỗi ${r.status}`);
    // Facebook không cho gửi: hội thoại do AI của Meta / app khác giữ, hoặc quá 24 giờ từ tin cuối của khách.
    throw new Error(/thread|owner|#10\b|outside of allowed window|24/i.test(why)
      ? `Facebook không cho gửi: hội thoại đang do AI của Meta giữ hoặc khách nhắn đã quá 24 giờ. (${why.slice(0, 160)})` : why);
  }
  return { ok: true };
}

// ── Khách bấm "Tôi đã chuyển khoản" trên báo giá của bot mà 10 phút chưa thấy tiền (app chưa tự nhận): nhắn khách chờ admin, 1 lần ──
async function paidWaits(now = Date.now(), rows = null) {
  rows ||= await db(`user_vault?select=fb_user_id,quotes:data->quotes&data->quotes->>value=like.*saidPaidAt*`);
  let sent = 0;
  for (const r of rows || []) {
    const uid = String(r.fb_user_id || ''), due = (r.quotes?.value?.items || []).filter(q => q.state === 'quote' && Number(q.saidPaidAt) > 0 && !q.waitSentAt
      && now - Number(q.saidPaidAt) > 10 * 60e3 && now - Number(q.saidPaidAt) < 23 * 36e5 && /^\d+$/.test(String(q.pageKey || '')) && q.psid && /^[\w-]{1,80}$/.test(String(q.id)));
    if (!/^\d+$/.test(uid) || !due.length) continue;
    const marked = {};
    for (const q of due.slice(0, 20)) {
      const token = await pageToken(String(q.pageKey)); if (!token) continue;
      // Khoá 1 lần/báo giá: cron chạy chồng, hoặc app ghi đè kho bằng bản cũ (mất waitSentAt) thì cũng không nhắn khách lần 2.
      if (!(await db('app_config', { method: 'POST', prefer: 'resolution=ignore-duplicates,return=representation', body: { key: `pw:${q.id}`, value: String(now) } }))?.length) { marked[q.id] = now; continue; }
      const msg = `Dạ shop chưa thấy tiền về cho mã ${q.payCode} ạ 🙏 Admin đang kiểm tra lại và sẽ phản hồi mình sớm nhất. Mình kiểm tra giúp shop nội dung chuyển khoản đã ghi đúng mã ${q.payCode} chưa nhé.`;
      try {
        const res = await fb('/me/messages', token, { recipient: { id: q.psid }, messaging_type: 'RESPONSE', message: { text: msg, metadata: 'mabot' } });
        await db('messages', { method: 'POST', prefer: 'resolution=ignore-duplicates', body: { page_id: String(q.pageKey), psid: q.psid, from_page: true, by_bot: true, mid: res.message_id || null, text: msg, payload: { paidWait: true, mabot: true } } }).catch(() => {});
        sent++;
      } catch (e) { await db('logs', { method: 'POST', body: { page_id: String(q.pageKey), kind: 'error', detail: { where: 'paid_wait', message: e.message } } }).catch(() => {}); }
      marked[q.id] = now; // lỗi gửi (quá 24 giờ…) cũng không thử lại mỗi phút
    }
    if (Object.keys(marked).length) await editVault(uid, ['quotes'], d => {
      const v = d.quotes?.value; if (!v) return false;
      d.quotes = bump(d.quotes, now, { ...v, items: (v.items || []).map(q => marked[q.id] ? { ...q, waitSentAt: marked[q.id], updatedAt: now } : q) });
    });
  }
  return { paidWaits: sent };
}

// ── Các việc định kỳ dựa vào kho (báo giá, đơn) ──
// Cron chạy mỗi phút. Đọc cả phần báo giá + đơn mỗi lượt tốn dung lượng tải của Supabase (vượt hạn mức gói → mọi lời gọi trả 402),
// nên mỗi lượt chỉ đọc mốc "at" của từng phần. Kho không đổi và chưa tới giờ có việc (ghi ở app_config 'cron:<uid>') thì bỏ qua.
// Giờ sớm nhất cần xem lại phần báo giá: hẹn lên đơn, báo "chưa thấy tiền" sau 10 phút, nhắc khách chưa chuyển khoản.
function quotesNext(quotes, fu, now) {
  const gone = quotes?.value?.gone || {}, cfg = fu?.value || {}, wait = Math.min(20, Math.max(1, Number(cfg.hours) || 3)) * 36e5;
  const remind = cfg.enabled === true && String(cfg.text || '').trim();
  let next = NEVER; const by = t => { next = Math.min(next, t); };
  for (const q of quotes?.value?.items || []) {
    if (!q || gone[q.id]) continue;
    if (q.state === 'paid' && Number(q.scheduleAt) > 0) by(Number(q.scheduleAt));
    if (q.state !== 'quote') continue;
    if (Number(q.saidPaidAt) > 0 && !q.waitSentAt && now - Number(q.saidPaidAt) < 23 * 36e5) by(Number(q.saidPaidAt) + 10 * 60e3 + 1);
    // Đã tới giờ nhắc mà vẫn còn trong danh sách (đã nhắc, hoặc khách đang trao đổi): 30 phút xem lại một lần.
    if (remind && now - Number(q.at) <= 22 * 36e5) by(now - Number(q.at) < wait ? Number(q.at) + wait : now + 30 * 60e3);
  }
  return next;
}
async function cronVaults(now = Date.now(), watch = true) {
  const out = {}, add = r => { for (const [k, v] of Object.entries(r)) out[k] = typeof v === 'number' ? (out[k] || 0) + v : v; };
  const heads = (await db('user_vault?select=fb_user_id,q:data->quotes->at,f:data->followup->at,o:data->orders->at,s:data->svc->at,d:data->donenotify->at')) || [];
  const marks = new Map(((await db('app_config?key=like.cron:*&select=key,value')) || []).map(m => [m.key, m.value]));
  let scheduled = false;
  for (const h of heads) {
    const uid = String(h.fb_user_id || ''), key = `cron:${uid}`; if (!/^\d+$/.test(uid)) continue;
    const before = marks.get(key) || '{}'; let m = {}; try { m = JSON.parse(before) || {}; } catch {}
    if (h.q != null && (m.qv !== `${h.q}|${h.f}` || now >= m.qn)) try {
      const rows = (await db(`user_vault?fb_user_id=eq.${uid}&select=fb_user_id,quotes:data->quotes,fu:data->followup`)) || [], r = rows[0] || {};
      if (!scheduled && (r.quotes?.value?.items || []).some(q => q?.state === 'paid' && Number(q.scheduleAt) > 0 && Number(q.scheduleAt) <= now)) { scheduled = true; add(await scheduledOrders(now)); }
      add(await paidWaits(now, rows));
      if (r.fu?.value?.enabled === true) add(await followups(now, rows));
      m.qv = `${r.quotes?.at ?? null}|${r.fu?.at ?? null}`; m.qn = quotesNext(r.quotes, r.fu, now);
    } catch (e) { out.quoteError = e.message; }
    if (watch && h.o != null) try {
      let due = m.ov !== `${h.o}|${h.s}|${h.d}` || now >= m.on;
      if (!due && Object.keys(m.st || {}).length) {
        const s = (await db(`user_vault?fb_user_id=eq.${uid}&select=apiKey:data->svc->value->>apiKey,apiUrl:data->svc->value->>apiUrl`))?.[0];
        // Đơn đang chạy: chỉ hỏi Baostar trạng thái; có đơn đổi trạng thái mới đọc kho.
        const st = s?.apiKey ? await svcStatuses(s, Object.keys(m.st)).catch(() => ({})) : {};
        due = Object.entries(m.st).some(([id, was]) => st[id]?.status && !st[id].error && String(st[id].status) !== was);
      }
      if (!due && m.waits?.length) due = !!(await db(`conversations?page_id=in.(${[...new Set(m.waits.map(w => w[0]))].join(',')})&psid=in.(${[...new Set(m.waits.map(w => w[1]))].join(',')})&last_customer_at=gt.${new Date(m.oAt || 0).toISOString()}&select=psid&limit=1`))?.length;
      if (due) {
        const rows = (await db(`user_vault?fb_user_id=eq.${uid}&select=fb_user_id,svc:data->svc,orders:data->orders,dn:data->donenotify`)) || [], r = rows[0] || {};
        add(await orderWatch(now, rows));
        const p = r.plan || { at: null, next: NEVER, st: {}, waits: [] };
        Object.assign(m, { ov: `${p.at}|${r.svc?.at ?? null}|${r.dn?.at ?? null}`, on: p.next, st: p.st, waits: p.waits, oAt: now });
      }
    } catch (e) { out.orderWatchError = e.message; }
    const after = JSON.stringify(m);
    if (after !== before) await db('app_config?on_conflict=key', { method: 'POST', prefer: 'resolution=merge-duplicates', body: { key, value: after } }).catch(() => {});
  }
  return out;
}

async function bot({ userToken, pageId, enabled, psid, minutes }) {
  const ids = await userPages(userToken);
  if (pageId !== undefined && !ids.includes(String(pageId))) throw new Error('Không có quyền với Page này.');
  if (pageId !== undefined && typeof enabled === 'boolean') await db(`page_settings?page_id=eq.${pageId}`, { method: 'PATCH', body: { bot_enabled: enabled, updated_at: new Date().toISOString() } });
  if (pageId !== undefined && psid !== undefined) {
    if (!/^\d+$/.test(String(psid))) throw new Error('Khách không hợp lệ.');
    const until = Number(minutes) > 0 ? new Date(Date.now() + Math.min(Number(minutes), 7 * 1440) * 60e3).toISOString() : null;
    await db(`conversations?page_id=eq.${pageId}&psid=eq.${psid}`, { method: 'PATCH', body: { bot_paused_until: until } });
  }
  if (!ids.length) return { pages: [] };
  return { pages: await db(`page_settings?page_id=in.(${ids.join(',')})&select=page_id,bot_enabled`) };
}
// App Android: số liệu 7 ngày từ CSDL máy chủ bot (tin khách, khách, giờ đông khách) cho các Page của người dùng.
// Thêm cho biểu đồ: days = các ngày (giờ VN, cũ → mới); mỗi Page có daily {inbound, outbound, customers} theo ngày và hours riêng.
// ── Số liệu nhắn tin của một Page cho màn Thông tin chi tiết (app Android), 2 kỳ liền nhau (kỳ trước + kỳ này) ──
// Người liên hệ nhắn tin: khách khác nhau có nhắn trong ngày. Lượt bắt đầu cuộc trò chuyện: tin khách sau ≥ 24 giờ im lặng
// (hoặc tin đầu tiên). Đã phản hồi: cuộc trò chuyện đó có tin của Page (người hoặc bot) trong 24 giờ sau.
function msgInsightsOf(rows, start, n2) {
  const zeros = () => Array(n2).fill(0), contacts = Array.from({ length: n2 }, () => new Set());
  const started = zeros(), replied = zeros(), last = {}, open = {};
  for (const r of [...rows].sort((a, b) => Date.parse(a.created_at) - Date.parse(b.created_at))) {
    const t = Date.parse(r.created_at), d = Math.floor((t - start) / 864e5);
    if (r.from_page) {
      const o = open[r.psid];
      if (o && !o.done && t - o.t <= 864e5) { o.done = true; if (o.d >= 0) replied[o.d]++; }
      continue;
    }
    if (last[r.psid] === undefined || t - last[r.psid] >= 864e5) {
      open[r.psid] = { t, d: d >= 0 && d < n2 ? d : -1, done: false };
      if (d >= 0 && d < n2) started[d]++;
    }
    last[r.psid] = t;
    if (d >= 0 && d < n2) contacts[d].add(r.psid);
  }
  const half = n2 / 2, uniq = (a, b) => new Set(contacts.slice(a, b).flatMap(s => [...s])).size;
  return { contacts: contacts.map(s => s.size), started, replied, contactsPrev: uniq(0, half), contactsCur: uniq(half, n2) };
}

async function msg_insights({ userToken, pageId, days = 28 }) {
  const ids = await userPages(userToken);
  if (!ids.includes(String(pageId))) throw new Error('Không có quyền với Page này.');
  const nd = Math.min(Math.max(Number(days) || 28, 1), 30), n2 = nd * 2, VN = 7 * 36e5;
  const start = Math.floor((Date.now() + VN) / 864e5 - (n2 - 1)) * 864e5 - VN;
  // Đọc thêm 1 ngày trước kỳ để biết tin đầu kỳ có phải bắt đầu cuộc trò chuyện mới không.
  const since = new Date(start - 864e5).toISOString(), rows = [];
  for (let off = 0; off < 50000; off += 1000) {
    const part = (await db(`messages?page_id=eq.${pageId}&created_at=gte.${since}&select=psid,from_page,created_at&order=id.asc&limit=1000&offset=${off}`)) || [];
    rows.push(...part);
    if (part.length < 1000) break;
  }
  const days2 = Array.from({ length: n2 }, (_, i) => new Date(start + VN + i * 864e5).toISOString().slice(0, 10));
  return { days: days2, ...msgInsightsOf(rows, start, n2) };
}

async function stats({ userToken, days = 7 }) {
  const ids = await userPages(userToken);
  const nd = Math.min(Math.max(Number(days) || 7, 1), 30), VN = 7 * 36e5;
  // Tính từ 0h (giờ VN) của ngày đầu để tổng = cộng các cột ngày.
  const start = Math.floor((Date.now() + VN) / 864e5 - (nd - 1)) * 864e5 - VN;
  const dayKeys = Array.from({ length: nd }, (_, i) => new Date(start + VN + i * 864e5).toISOString().slice(0, 10));
  if (!ids.length) return { pages: {}, hours: Array(24).fill(0), days: dayKeys };
  const since = new Date(start).toISOString();
  // Supabase trả tối đa 1000 dòng mỗi lần → đọc từng trang 1000 dòng (tối đa 50 trang) cho đủ số liệu.
  const rows = [];
  for (let off = 0; off < 50000; off += 1000) {
    const part = (await db(`messages?page_id=in.(${ids.join(',')})&created_at=gte.${since}&select=page_id,psid,from_page,created_at&order=id.desc&limit=1000&offset=${off}`)) || [];
    rows.push(...part);
    if (part.length < 1000) break;
  }
  const zeros = () => Array(nd).fill(0);
  const pages = {}, hours = Array(24).fill(0);
  for (const r of rows) {
    const p = (pages[r.page_id] ||= { inbound: 0, outbound: 0, customers: new Set(), hours: Array(24).fill(0), daily: { inbound: zeros(), outbound: zeros(), customers: zeros() }, dayCust: Array.from({ length: nd }, () => new Set()) });
    const t = new Date(r.created_at).getTime(), d = Math.floor((t - start) / 864e5);
    if (d < 0 || d >= nd) continue;
    if (r.from_page) { p.outbound++; p.daily.outbound[d]++; continue; }
    const h = (new Date(t).getUTCHours() + 7) % 24;
    p.inbound++; p.daily.inbound[d]++; p.customers.add(r.psid); p.dayCust[d].add(r.psid); hours[h]++; p.hours[h]++;
  }
  for (const k in pages) {
    const p = pages[k];
    p.customers = p.customers.size;
    p.daily.customers = p.dayCust.map((s) => s.size);
    delete p.dayCust;
  }
  return { pages, hours, days: dayKeys };
}

// ── Threads + Instagram: tài khoản riêng của chủ app (không phải Page), đăng chữ / ảnh / video, hẹn giờ ──
// Đăng nhập OAuth của từng mạng (Secrets: THREADS_APP_ID/THREADS_APP_SECRET; Instagram dùng FB_APP_SECRET + IG_CONFIG_ID của cấu hình Unified login).
// Trang web gọi social_start → mở link đăng nhập → Meta gửi code về chính hàm này (GET) → đổi token 60 ngày, lưu social_accounts.
// Bài lưu ở social_posts; pg_cron (mỗi phút) tạo container, chờ Meta xử lý xong video rồi mới publish. Token tự gia hạn trước khi hết.
const FN_URL = 'https://kpzkokyndacmzuvyaxsc.supabase.co/functions/v1/fb-admin'; // phải trùng đúng Redirect URI khai ở app Meta
const DONE_URL = 'https://vanxharu.github.io/quan-ly-page/social-done.html';
const SOCIAL = {
  threads: { name: 'Threads', auth: 'https://threads.com/oauth/authorize', token: 'https://graph.threads.com/oauth/access_token', base: 'https://graph.threads.com', api: 'https://graph.threads.com/v1.0',
    scope: 'threads_basic,threads_content_publish,threads_manage_replies', id: 'THREADS_APP_ID', secret: 'THREADS_APP_SECRET', exchange: 'th_exchange_token', refresh: 'th_refresh_token', me: 'id,username', create: 'threads', publish: 'threads_publish', status: 'status,error_message', maxText: 500, maxItems: 20, maxComment: 500 },
  // Instagram: app mới chỉ còn "API setup with Unified login" (Facebook Login for Business có tài sản Instagram, token system-user không hết hạn).
  // Dùng app ID / FB_APP_SECRET của VNPAGE + cấu hình riêng IG_CONFIG_ID; gọi graph.facebook.com.
  instagram: { name: 'Instagram', unified: true, auth: 'https://www.facebook.com/dialog/oauth', token: `${GRAPH}/oauth/access_token`, api: GRAPH,
    config: 'IG_CONFIG_ID', create: 'media', publish: 'media_publish', status: 'status_code', maxText: 2200, maxItems: 10, maxComment: 2200 },
};
const socialOf = p => { const c = SOCIAL[p]; if (!c) throw new Error('Mạng không hỗ trợ: ' + p); return c; };
// Gọi Threads / Instagram Graph: POST gửi dạng form (đúng như tài liệu Meta), lỗi trả message của Meta.
async function sapi(url, params = {}, method = 'GET') {
  const body = new URLSearchParams(Object.entries(params).filter(([, v]) => v != null && v !== '').map(([k, v]) => [k, String(v)]));
  const r = await fetch(method === 'GET' ? `${url}${url.includes('?') ? '&' : '?'}${body}` : url, method === 'GET' ? {} : { method, body });
  const d = await r.json().catch(() => ({}));
  if (!r.ok || d.error) throw new Error(d.error?.error_user_msg || d.error?.message || d.error_message || `HTTP ${r.status}`);
  return d;
}
async function social_start({ userToken, provider }) {
  const uid = await fbUser(userToken), c = socialOf(provider);
  if (c.unified ? !env(c.config) : !env(c.id) || !env(c.secret)) throw new Error(`Chưa dán ${c.unified ? c.config : `${c.id} và ${c.secret}`} vào Secrets của Edge Functions.`);
  const state = crypto.randomUUID().replace(/-/g, '');
  await db('app_config', { method: 'POST', body: { key: `oauth:${state}`, value: JSON.stringify({ uid, provider, at: Date.now() }) } });
  const q = c.unified ? { client_id: APP_ID, config_id: env(c.config), redirect_uri: FN_URL, response_type: 'code', state } : { client_id: env(c.id), redirect_uri: FN_URL, scope: c.scope, response_type: 'code', state };
  return { url: `${c.auth}?${new URLSearchParams(q)}` };
}
// Meta chuyển trình duyệt về đây kèm code. Trang trên supabase.co không được trả HTML → chuyển tiếp sang trang báo kết quả trên GitHub Pages.
async function social_callback(q) {
  const back = (p, err) => new Response(null, { status: 302, headers: { Location: `${DONE_URL}?${new URLSearchParams(err ? { error: String(err).slice(0, 200), p: p || '' } : { ok: p })}` } });
  const state = q.get('state') || '';
  if (!/^[a-f0-9]{32}$/.test(state)) return back('', 'Thiếu mã phiên đăng nhập.');
  const row = (await db(`app_config?key=eq.oauth:${state}&select=value`))?.[0];
  await db(`app_config?key=eq.oauth:${state}`, { method: 'DELETE' }).catch(() => {}); // dùng một lần
  const s = row ? JSON.parse(row.value) : null;
  if (!s || Date.now() - s.at > 15 * 60e3) return back(s?.provider, 'Phiên đăng nhập đã hết hạn, bấm Kết nối lại trong app.');
  if (q.get('error')) return back(s.provider, q.get('error_description') || q.get('error'));
  try {
    const c = socialOf(s.provider), code = (q.get('code') || '').replace(/#_$/, '');
    let long, me;
    if (c.unified) {
      long = await sapi(c.token, { client_id: APP_ID, client_secret: env('FB_APP_SECRET'), redirect_uri: FN_URL, code });
      // shortcut: lấy tài khoản Instagram đầu tiên được gán; cần chọn tài khoản nếu sau này nối nhiều Instagram.
      me = (await sapi(`${c.api}/me/assigned_instagram_accounts`, { fields: 'id,username', access_token: long.access_token })).data?.[0];
      if (!me) throw new Error('Chưa chọn tài khoản Instagram nào khi đăng nhập. Bấm Kết nối lại và tích tài khoản Instagram.');
    } else {
      const short = await sapi(c.token, { client_id: env(c.id), client_secret: env(c.secret), grant_type: 'authorization_code', redirect_uri: FN_URL, code }, 'POST');
      long = await sapi(`${c.base}/access_token`, { grant_type: c.exchange, client_secret: env(c.secret), access_token: (short.data?.[0] || short).access_token });
      me = await sapi(`${c.api}/me`, { fields: c.me, access_token: long.access_token });
    }
    const exp = Number(long.expires_in) || (c.unified ? 0 : 60 * 86400); // token system-user (Unified login) không hết hạn → expires_at trống, không gia hạn
    await db('social_accounts?on_conflict=fb_user_id,provider', { method: 'POST', prefer: 'resolution=merge-duplicates', body: { fb_user_id: s.uid, provider: s.provider,
      account_id: String(me.user_id || me.id), username: me.username || '', token: long.access_token, expires_at: exp ? new Date(Date.now() + exp * 1000).toISOString() : null, updated_at: new Date().toISOString() } });
    return back(s.provider);
  } catch (e) { return back(s.provider, e.message); }
}
async function social_list({ userToken }) {
  const uid = await fbUser(userToken);
  const accounts = await db(`social_accounts?fb_user_id=eq.${uid}&select=provider,account_id,username,expires_at`);
  const posts = await db(`social_posts?fb_user_id=eq.${uid}&order=publish_at.desc&limit=60&select=id,provider,kind,text,media,publish_at,status,error,permalink,comments,comment_ids,comment_state,comment_error`);
  const fbComments = await db(`post_comments?fb_user_id=eq.${uid}&order=publish_at.desc&limit=30&select=id,page_id,post_id,comments,comment_ids,publish_at,status,error`);
  return { accounts: accounts || [], posts: posts || [], fbComments: fbComments || [] };
}
async function social_disconnect({ userToken, provider }) {
  const uid = await fbUser(userToken); socialOf(provider);
  await db(`social_accounts?fb_user_id=eq.${uid}&provider=eq.${provider}`, { method: 'DELETE' });
  return { ok: true };
}
// Meta tải ảnh / video từ link công khai: trang web xin link tải lên một lần (Supabase Storage, bucket "social"), tải thẳng file lên đó.
async function social_upload({ userToken, ext }) {
  const uid = await fbUser(userToken), e = String(ext || '').toLowerCase();
  if (!['jpg', 'jpeg', 'png', 'mp4', 'mov'].includes(e)) throw new Error('Chỉ nhận ảnh JPG/PNG hoặc video MP4/MOV.');
  const path = `${uid}/${Date.now()}-${crypto.randomUUID().slice(0, 8)}.${e}`, key = env('SUPABASE_SERVICE_ROLE_KEY');
  const r = await fetch(`${env('SUPABASE_URL')}/storage/v1/object/upload/sign/social/${path}`, { method: 'POST', headers: { apikey: key, Authorization: `Bearer ${key}` } });
  const d = await r.json().catch(() => ({}));
  if (!r.ok || !d.url) throw new Error('Chưa tạo được chỗ tải file (chạy lại server/schema.sql để có bucket social): ' + (d.message || r.status));
  return { path, token: new URL(d.url, 'http://x').searchParams.get('token'), url: `${env('SUPABASE_URL')}/storage/v1/object/public/social/${path}` };
}
// Bình luận tự đăng sau bài: mảng chữ, mỗi phần một bình luận (Threads: trả lời nối nhau thành chuỗi 1/2, 2/2…). Tối đa 5 phần.
const cleanComments = list => { const out = (Array.isArray(list) ? list : []).map(c => String(c || '').trim()).filter(Boolean); if (out.length > 5) throw new Error('Tối đa 5 bình luận nối tiếp mỗi bài.'); return out; };
// providers: ['threads','instagram']; media: [{url, type:'image'|'video'}]; kind (Instagram): 'feed' | 'story'; at trống = đăng ngay; comments: ['…'].
async function social_post({ userToken, providers, text = '', media = [], kind = 'feed', at, comments = [] }) {
  const uid = await fbUser(userToken), list = [...new Set(Array.isArray(providers) ? providers : [])];
  if (!list.length) throw new Error('Chọn Threads hoặc Instagram.');
  text = String(text || '').trim(); comments = cleanComments(comments);
  media = (Array.isArray(media) ? media : []).map(m => ({ url: String(m?.url || ''), type: m?.type === 'video' ? 'video' : 'image' }));
  if (media.some(m => !/^https:\/\//.test(m.url))) throw new Error('Ảnh / video phải là link https công khai.');
  const when = at ? Date.parse(at) : Date.now();
  if (!when) throw new Error('Giờ đăng không hợp lệ.');
  const have = new Set(((await db(`social_accounts?fb_user_id=eq.${uid}&select=provider`)) || []).map(a => a.provider));
  for (const p of list) {
    const c = socialOf(p);
    if (!have.has(p)) throw new Error(`Chưa kết nối ${c.name}.`);
    if (text.length > c.maxText) throw new Error(`${c.name} cho tối đa ${c.maxText} ký tự (bài đang có ${text.length}).`);
    if (media.length > c.maxItems) throw new Error(`${c.name} cho tối đa ${c.maxItems} ảnh / video mỗi bài.`);
    if (p === 'threads' && !text && !media.length) throw new Error('Bài Threads cần chữ hoặc ảnh / video.');
    if (p === 'instagram' && !media.length) throw new Error('Instagram bắt buộc có ảnh hoặc video.');
    if (p === 'instagram' && kind === 'story' && media.length !== 1) throw new Error('Story Instagram chỉ đăng 1 ảnh hoặc 1 video.');
    const long = comments.findIndex(t => t.length > c.maxComment);
    if (long >= 0) throw new Error(`${c.name}: bình luận ${long + 1} dài ${comments[long].length} ký tự, tối đa ${c.maxComment}.`);
  }
  const rows = await db('social_posts', { method: 'POST', prefer: 'return=representation', body: list.map(p => { const story = p === 'instagram' && kind === 'story', cm = story ? [] : comments; // Story không có bình luận
    return { fb_user_id: uid, provider: p, kind: story ? 'story' : 'feed', text, media, publish_at: new Date(when).toISOString(), comments: cm, comment_state: cm.length ? 'pending' : '' }; }) });
  if (when <= Date.now() + 30e3) for (const r of rows || []) await socialStep(r).catch(() => {}); // đăng ngay; video chưa xử lý xong thì cron đăng tiếp
  return { posts: (await db(`social_posts?id=in.(${(rows || []).map(r => r.id).join(',')})&select=id,provider,status,error,permalink,comment_state,comment_error`)) || [] };
}
async function social_cancel({ userToken, id }) {
  const uid = await fbUser(userToken);
  const done = await db(`social_posts?id=eq.${String(id).replace(/[^\w-]/g, '')}&fb_user_id=eq.${uid}&status=eq.pending`, { method: 'PATCH', prefer: 'return=representation', body: { status: 'cancelled', done_at: new Date().toISOString() } });
  if (!done?.length) throw new Error('Bài đã đăng, đang xử lý hoặc không còn.');
  return { ok: true };
}
// Một bước của một bài: tạo container (bài nhiều ảnh: tạo từng mục trước) → chờ Meta xử lý xong → publish.
// Trả trạng thái mới; lỗi ghi vào bài. Gọi lại an toàn: bước nào đã xong (lưu ở containers) thì bỏ qua.
async function socialStep(row) {
  const c = socialOf(row.provider), patch = b => db(`social_posts?id=eq.${row.id}`, { method: 'PATCH', body: b });
  const fail = async msg => { await patch({ status: 'error', error: String(msg).slice(0, 500), done_at: new Date().toISOString() }); return 'error'; };
  // Giữ khoá 2 phút: cron chạy chồng, hoặc "đăng ngay" trùng lượt cron, không đăng một bài 2 lần.
  const now = new Date().toISOString(), stale = new Date(Date.now() - 120e3).toISOString();
  const got = await db(`social_posts?id=eq.${row.id}&status=in.(pending,processing)&or=(step_at.is.null,step_at.lt.${stale})`, { method: 'PATCH', prefer: 'return=representation', body: { step_at: now } });
  if (!got?.length) return 'busy';
  row = got[0];
  try {
    const acc = (await db(`social_accounts?fb_user_id=eq.${row.fb_user_id}&provider=eq.${row.provider}&select=account_id,token`))?.[0];
    if (!acc) return fail(`Đã ngắt kết nối ${c.name}.`);
    const T = acc.token, A = `${c.api}/${acc.account_id}`, media = row.media || [], cont = { ...(row.containers || {}) }, ig = row.provider === 'instagram';
    const ready = async id => { const s = await sapi(`${c.api}/${id}`, { fields: c.status, access_token: T }); const st = s.status || s.status_code;
      if (st === 'ERROR' || st === 'EXPIRED') throw new Error(`${c.name} không xử lý được ảnh / video: ${s.error_message || st}`); return st === 'FINISHED' || st === 'PUBLISHED' ? st : ''; };
    const item = (m, child) => ig
      ? { [m.type === 'video' ? 'video_url' : 'image_url']: m.url, media_type: row.kind === 'story' ? 'STORIES' : child ? (m.type === 'video' ? 'VIDEO' : undefined) : (m.type === 'video' ? 'REELS' : undefined), is_carousel_item: child || undefined }
      : { [m.type === 'video' ? 'video_url' : 'image_url']: m.url, media_type: m.type === 'video' ? 'VIDEO' : 'IMAGE', is_carousel_item: child || undefined };
    const caption = ig ? (row.kind === 'story' ? {} : { caption: row.text }) : { text: row.text };
    if (!cont.parent) {
      if (media.length > 1) {
        if (!cont.children) { cont.children = []; for (const m of media) cont.children.push((await sapi(`${A}/${c.create}`, { ...item(m, true), access_token: T }, 'POST')).id); await patch({ containers: cont, status: 'processing' }); }
        for (const id of cont.children) if (!(await ready(id))) { await patch({ status: 'processing', step_at: null }); return 'processing'; }
        cont.parent = (await sapi(`${A}/${c.create}`, { media_type: 'CAROUSEL', children: cont.children.join(','), ...caption, access_token: T }, 'POST')).id;
      } else cont.parent = (await sapi(`${A}/${c.create}`, { ...(media[0] ? item(media[0], false) : { media_type: 'TEXT' }), ...caption, access_token: T }, 'POST')).id;
      await patch({ containers: cont, status: 'processing' });
    }
    const state = await ready(cont.parent);
    if (!state) { await patch({ step_at: null }); return 'processing'; }
    if (state === 'PUBLISHED') { // lượt trước đã đăng nhưng rớt mạng trước khi nhận mã bài: không đăng lần nữa
      await patch({ status: 'published', error: '', done_at: new Date().toISOString(), step_at: null, ...(row.comment_state === 'pending' ? { comment_state: 'error', comment_error: 'Bài đã lên nhưng mất kết nối nên chưa bình luận được, bạn tự bình luận giúp.' } : {}) });
      await socialCleanup(row); return 'published';
    }
    const pub = await sapi(`${A}/${c.publish}`, { creation_id: cont.parent, access_token: T }, 'POST');
    const link = await sapi(`${c.api}/${pub.id}`, { fields: 'permalink', access_token: T }).then(r => r.permalink || '', () => '');
    const done_at = new Date().toISOString();
    await patch({ status: 'published', remote_id: pub.id, permalink: link, error: '', done_at, step_at: null });
    await socialCleanup(row);
    if (row.comment_state === 'pending') await socialComments({ ...row, remote_id: pub.id, done_at, step_at: null }).catch(() => {});
    return 'published';
  } catch (e) {
    // Meta lỗi tạm: thử lại ở lượt cron sau (tối đa đến 30 phút sau giờ hẹn), quá thì báo lỗi.
    if (/unexpected|retry|temporar|timeout|try again|fetch|network|not (yet )?ready|is not available/i.test(e.message) && Date.now() - Date.parse(row.publish_at) < 30 * 60e3) {
      await patch({ status: row.containers?.parent || row.containers?.children ? 'processing' : 'pending', error: `Thử lại: ${e.message}`.slice(0, 500), step_at: null }); return 'retry';
    }
    return fail(e.message);
  }
}
// Bình luận sau khi bài lên: Threads trả lời nối tiếp (phần 2 trả lời phần 1…) thành chuỗi như tự viết; Instagram bình luận dưới bài.
// Lưu id từng phần đã đăng (comment_ids) nên gọi lại không đăng trùng. Lỗi tạm thì cron thử lại trong 30 phút; bài vẫn tính là đã đăng.
async function socialComments(row) {
  const c = socialOf(row.provider), patch = b => db(`social_posts?id=eq.${row.id}`, { method: 'PATCH', body: b });
  const stale = new Date(Date.now() - 120e3).toISOString();
  const got = await db(`social_posts?id=eq.${row.id}&comment_state=eq.pending&or=(step_at.is.null,step_at.lt.${stale})`, { method: 'PATCH', prefer: 'return=representation', body: { step_at: new Date().toISOString() } });
  if (!got?.length) return 'busy';
  row = got[0];
  const ids = [...(row.comment_ids || [])], cont = { ...(row.containers || {}) };
  try {
    const acc = (await db(`social_accounts?fb_user_id=eq.${row.fb_user_id}&provider=eq.${row.provider}&select=account_id,token`))?.[0];
    if (!acc) throw new Error(`Đã ngắt kết nối ${c.name}.`);
    const T = acc.token;
    for (let i = ids.length; i < (row.comments || []).length; i++) {
      if (row.provider === 'threads') {
        if (!cont.reply) { cont.reply = (await sapi(`${c.api}/${acc.account_id}/threads`, { media_type: 'TEXT', text: row.comments[i], reply_to_id: ids[i - 1] || row.remote_id, access_token: T }, 'POST')).id; await patch({ containers: cont }); }
        const s = await sapi(`${c.api}/${cont.reply}`, { fields: c.status, access_token: T });
        if (s.status === 'ERROR' || s.status === 'EXPIRED') throw new Error(`Threads không nhận bình luận ${i + 1}: ${s.error_message || s.status}`);
        if (s.status !== 'FINISHED' && s.status !== 'PUBLISHED') { await patch({ step_at: null }); return 'processing'; }
        ids.push((await sapi(`${c.api}/${acc.account_id}/threads_publish`, { creation_id: cont.reply, access_token: T }, 'POST')).id);
        delete cont.reply;
      } else ids.push((await sapi(`${c.api}/${row.remote_id}/comments`, { message: row.comments[i], access_token: T }, 'POST')).id);
      await patch({ comment_ids: ids, containers: cont });
    }
    await patch({ comment_state: 'done', comment_error: '', step_at: null });
    return 'done';
  } catch (e) {
    const temp = /unexpected|retry|temporar|timeout|try again|fetch|network|not (yet )?ready|is not available/i.test(e.message) && Date.now() - Date.parse(row.done_at || row.publish_at) < 30 * 60e3;
    const why = /permission|scope|\(#10\)|\(#200\)/i.test(e.message) ? ` (bấm Kết nối lại ${c.name} để cấp quyền bình luận)` : '';
    await patch({ comment_ids: ids, containers: cont, step_at: null, ...(temp ? { comment_error: `Thử lại: ${e.message}`.slice(0, 500) } : { comment_state: 'error', comment_error: (e.message + why).slice(0, 500) }) });
    return temp ? 'retry' : 'error';
  }
}
// Facebook: bài hẹn giờ do Facebook tự đăng, nên máy chủ giữ bình luận và đăng bằng token Page khi tới giờ (bảng post_comments).
// Page chưa nối máy chủ thì tự nối (bot tắt), như post_schedule.
async function fb_comment_later({ userToken, pageId, postId, at, comments }) {
  const uid = await fbUser(userToken), ids = await userPages(userToken), list = cleanComments(comments);
  if (!/^\d+$/.test(String(pageId)) || !ids.includes(String(pageId))) throw new Error('Không có quyền bình luận cho Page này.');
  // Mã bài dạng <page>_<bài> phải thuộc đúng Page; video hẹn giờ chỉ có mã số.
  if (!/^\d+(_\d+)?$/.test(String(postId)) || String(postId).includes('_') && !String(postId).startsWith(pageId + '_') || !Date.parse(at)) throw new Error('Thiếu mã bài hoặc giờ đăng.');
  if (!list.length) throw new Error('Chưa có bình luận.');
  if (list.some(t => t.length > 8000)) throw new Error('Bình luận Facebook tối đa 8000 ký tự.');
  if (!(await pageToken(pageId))) await connect({ userToken, pageIds: [String(pageId)], botOff: true });
  if (!(await pageToken(pageId))) throw new Error('Máy chủ chưa có quyền Page này để bình luận đúng giờ.');
  await db('post_comments', { method: 'POST', body: { fb_user_id: uid, page_id: String(pageId), post_id: String(postId), comments: list, publish_at: new Date(at).toISOString() } });
  return { ok: true };
}
async function fbCommentsDue(now = Date.now()) {
  const due = await db(`post_comments?status=eq.pending&publish_at=lte.${new Date(now).toISOString()}&order=publish_at.asc&limit=10&select=*`);
  let n = 0;
  for (const r of due || []) {
    const ids = [...(r.comment_ids || [])], patch = b => db(`post_comments?id=eq.${r.id}`, { method: 'PATCH', body: b });
    try {
      const tok = await pageToken(r.page_id); if (!tok) throw new Error('Máy chủ không còn token Page.');
      if (!ids.length) { // giờ hẹn có thể đã đổi sau khi giữ bình luận: chờ theo giờ mới, không bình luận vào bài còn ẩn
        const p = await fb(`/${r.post_id}?fields=is_published,scheduled_publish_time`, tok).catch(() => ({}));
        if (p.is_published === false) {
          const held = (await db(`scheduled_posts?post_id=eq.${r.post_id}&status=eq.pending&select=publish_at`))?.[0]?.publish_at;
          const at = held ? Date.parse(held) : Number(p.scheduled_publish_time) * 1000 || 0;
          if (at > now) { await patch({ publish_at: new Date(at).toISOString(), error: '' }); continue; }
          throw new Error('Bài chưa lên Facebook.');
        }
      }
      for (let i = ids.length; i < r.comments.length; i++) { ids.push((await fb(`/${r.post_id}/comments`, tok, { message: r.comments[i] })).id); await patch({ comment_ids: ids }); }
      await patch({ status: 'done', error: '', done_at: new Date(now).toISOString() }); n++;
    } catch (e) {
      // Facebook đăng bài hẹn trễ vài phút: chưa thấy bài thì thử lại mỗi phút, quá 30 phút sau giờ hẹn mới báo lỗi.
      const late = now - Date.parse(r.publish_at) > 30 * 60e3;
      await patch(late ? { status: 'error', error: e.message.slice(0, 500), done_at: new Date(now).toISOString() } : { error: `Thử lại: ${e.message}`.slice(0, 500) });
    }
  }
  return n;
}
// Đăng xong thì xoá file đã tải lên bucket social (Meta đã giữ bản riêng), đỡ tốn dung lượng gói Supabase.
async function socialCleanup(row) {
  const pre = `${env('SUPABASE_URL')}/storage/v1/object/public/social/`, paths = (row.media || []).map(m => m.url).filter(u => u.startsWith(pre)).map(u => u.slice(pre.length));
  const others = paths.length ? await db(`social_posts?id=neq.${row.id}&status=in.(pending,processing)&select=media`) : [];
  const keep = new Set((others || []).flatMap(o => (o.media || []).map(m => m.url))); // bài cùng ảnh đăng lên mạng kia chưa xong thì giữ
  const del = paths.filter(p => !keep.has(pre + p)); if (!del.length) return;
  const key = env('SUPABASE_SERVICE_ROLE_KEY');
  await fetch(`${env('SUPABASE_URL')}/storage/v1/object/social`, { method: 'DELETE', headers: { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ prefixes: del }) }).catch(() => {});
}
// pg_cron mỗi phút: bài tới giờ + bài đang chờ Meta xử lý video; token còn dưới 30 ngày thì gia hạn (Meta chỉ cho gia hạn token đã quá 24 giờ).
async function socialCron(now = Date.now()) {
  const due = await db(`social_posts?or=(and(status.eq.pending,publish_at.lte.${new Date(now).toISOString()}),status.eq.processing)&order=publish_at.asc&limit=10&select=*`);
  const out = { social: 0 };
  for (const r of due || []) { if ((await socialStep(r)) === 'published') out.social++; }
  const talk = await db(`social_posts?status=eq.published&comment_state=eq.pending&order=done_at.asc&limit=10&select=*`);
  for (const r of talk || []) await socialComments(r);
  out.fbComments = await fbCommentsDue(now);
  const old = await db(`social_accounts?expires_at=lt.${new Date(now + 30 * 86400e3).toISOString()}&updated_at=lt.${new Date(now - 86400e3).toISOString()}&limit=5&select=fb_user_id,provider,token`);
  for (const a of old || []) {
    try {
      const c = socialOf(a.provider), r = await sapi(`${c.base}/refresh_access_token`, { grant_type: c.refresh, access_token: a.token });
      await db(`social_accounts?fb_user_id=eq.${a.fb_user_id}&provider=eq.${a.provider}`, { method: 'PATCH', body: { token: r.access_token, expires_at: new Date(now + (Number(r.expires_in) || 60 * 86400) * 1000).toISOString(), updated_at: new Date(now).toISOString() } });
    } catch (e) { await db(`social_accounts?fb_user_id=eq.${a.fb_user_id}&provider=eq.${a.provider}`, { method: 'PATCH', body: { updated_at: new Date(now).toISOString() } }).catch(() => {}); } // lỗi thì thử lại sau 1 ngày
  }
  return out;
}

async function serve(req) {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (req.method === 'GET') { const q = new URL(req.url).searchParams; if (q.has('state')) return social_callback(q); }
  // Lịch đăng bài (pg_cron): khoá bí mật lưu trong bảng app_config, chỉ máy chủ đọc được.
  const cronKey = req.headers.get('x-cron-key');
  if (cronKey) {
    const want = (await db('app_config?key=eq.cron_key&select=value'))?.[0]?.value;
    if (!want || cronKey !== want) return json({ error: 'Sai khoá.' }, 401);
    try {
      const out = await publish_due();
      Object.assign(out, await socialCron().catch(e => ({ socialError: e.message })));
      Object.assign(out, await cronVaults(Date.now(), new Date().getUTCMinutes() % 3 === 0).catch(e => ({ vaultError: e.message })));
      await sendPics();
      return json(out);
    } catch (e) { return json({ error: e.message }, 500); }
  }
  // Kho theo tài khoản Facebook: tự xác minh bằng token Facebook, không cần đăng nhập máy chủ.
  if (req.method === 'POST') {
    const peek = await req.clone().json().catch(() => ({}));
    if (peek.action === 'vault_get' || peek.action === 'vault_set') {
      try { return json(await (peek.action === 'vault_get' ? vault_get : vault_set)(peek)); } catch (e) { return json({ error: e.message }, 400); }
    }
    const appFn = { ai_keys, push_register, inbox, comments, auto_log, bot, stats, msg_insights, bot_settings, diag, flows, run_flow, post_schedule, social_start, social_list, social_disconnect, social_upload, social_post, social_cancel, fb_comment_later }[peek.action];
    if (appFn) { try { return json(await appFn(peek)); } catch (e) { return json({ error: e.message }, 400); } }
    if (peek.action === 'long_token') { try { return json(await long_token(peek)); } catch (e) { return json({ error: e.message }, 400); } }
  }
  // Chỉ tài khoản đã đăng nhập (chủ / nhân viên) mới gọi được.
  const user = await fetch(`${env('SUPABASE_URL')}/auth/v1/user`, { headers: { apikey: env('SUPABASE_ANON_KEY') || env('SUPABASE_SERVICE_ROLE_KEY'), Authorization: req.headers.get('authorization') || '' } });
  if (!user.ok) return json({ error: 'Chưa đăng nhập máy chủ.' }, 401);
  try {
    const body = await req.json().catch(() => ({}));
    const fn = { connect, profile, status, schedule_post }[body.action];
    if (!fn) return json({ error: 'Thiếu action.' }, 400);
    return json(await fn(body));
  } catch (e) { return json({ error: e.message }, 400); }
}
if (globalThis.Deno) Deno.serve(serve);
if (typeof module !== 'undefined') module.exports = { ai_keys, msgInsightsOf, comments, auto_log, post_schedule, publish_due, pushScheduleError, flows, run_flow, paidWaits, long_token, refreshPageTokens, followups, fillFollowup, orderWatch, sendPics, drawPlaced, cronVaults, quotesNext, doneMessage, statusPatch, scheduledOrders, orderTarget, placedText, svcName, editVault, splitText, serve, social_start, social_callback, social_post, social_cancel, socialStep, socialCron, socialComments, fb_comment_later, fbCommentsDue };
