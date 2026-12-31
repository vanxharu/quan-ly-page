// @ts-nocheck
// Supabase Edge Function "fb-webhook": Facebook gọi vào đây mỗi khi Page có tin nhắn / bình luận.
// Tắt "Verify JWT" cho hàm này (Facebook không gửi JWT); thay vào đó kiểm tra chữ ký X-Hub-Signature-256 bằng FB_APP_SECRET.
// Viết bằng JS thuần (TS hợp lệ), gọi CSDL qua REST bằng service role để chạy thử được trong Node.

const GRAPH = 'https://graph.facebook.com/v25.0';
const VERIFY_TOKEN = 'ma-c4fff574ff450b501732aa93'; // chuỗi xác minh nhập ở mục Webhooks của ứng dụng Meta
const BOT_TAG = 'mabot';                            // gắn vào tin bot gửi để phân biệt với tin nhân viên gõ tay
const PHONE = /(?<!\d)(?:\+?84|0)(?:[\s.-]?\d){9}\b/;
const LINK = /(https?:\/\/|www\.|\b[a-z0-9-]+\.(com|vn|net|org|me|shop|store|xyz|info)\b)/i;
const env = k => (globalThis.Deno ? Deno.env.get(k) : process.env[k]) || '';

// ── CSDL qua PostgREST ─────────────────────────────────────
async function db(path, { method = 'GET', body, prefer } = {}) {
  const key = env('SUPABASE_SERVICE_ROLE_KEY');
  const r = await fetch(`${env('SUPABASE_URL')}/rest/v1/${path}`, { method, body: body ? JSON.stringify(body) : undefined,
    headers: { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json', ...(prefer ? { Prefer: prefer } : {}) } });
  if (!r.ok) throw new Error(`db ${method} ${path.split('?')[0]}: ${r.status} ${await r.text()}`);
  const t = await r.text(); return t ? JSON.parse(t) : null;
}
const one = async path => (await db(path))?.[0] || null;
const log = (page_id, kind, detail) => db('logs', { method: 'POST', body: { page_id, kind, detail } }).catch(() => {});

// ── Graph API ──────────────────────────────────────────────
// Có Page Graph không trả profile_pic (dù trả tên): lấy ảnh qua /{psid}/picture.
async function picEdge(psid, token) {
  const r = await fb(`/${psid}/picture?type=large&redirect=0`, token, null).catch(() => ({}));
  return r?.data?.is_silhouette ? '' : r?.data?.url || '';
}

async function fb(path, token, body, method = body ? 'POST' : 'GET') {
  const url = new URL(GRAPH + path); url.searchParams.set('access_token', token);
  const r = await fetch(url, { method, headers: body ? { 'Content-Type': 'application/json' } : {}, body: body ? JSON.stringify(body) : undefined });
  const j = await r.json().catch(() => ({}));
  if (j.error) throw Object.assign(new Error(j.error.message), { code: j.error.code });
  return j;
}

// ── Phần thuần (có test) ───────────────────────────────────
const fold = s => String(s || '').toLowerCase().normalize('NFC').replace(/\s+/g, ' ').trim();
// Quy tắc khớp đầu tiên theo priority (cao trước), quy tắc riêng Page/bài trước quy tắc chung.
function matchRule(rules, text, { pageId, postId } = {}) {
  const t = fold(text);
  return rules.filter(r => r.enabled && (!r.page_id || r.page_id === pageId) && (!r.post_id || r.post_id === postId))
    .sort((a, b) => ((Number(b.priority) || 0) - (Number(a.priority) || 0)) || ((b.page_id ? 1 : 0) + (b.post_id ? 1 : 0) - (a.page_id ? 1 : 0) - (a.post_id ? 1 : 0)))
    .find(r => !r.keywords?.length || r.keywords.some(k => k && (r.match === 'exact' ? t === fold(k) : t.includes(fold(k))))) || null;
}
// Cắt theo ký tự thật (không tách đôi emoji): Messenger từ chối tiêu đề có nửa emoji.
const cut = (s, n) => Array.from(String(s)).slice(0, n).join('');
// {{user_first_name}} / {{user_full_name}}: kiểu biến của Messenger, kịch bản mẫu PC/app có thể dùng. Thiếu tên gọi thì lấy chữ cuối của họ tên.
// Thay bằng hàm (không phải chuỗi): tên khách có "$" không bị hiểu thành mẫu thay thế.
const fill = (text, data = {}) => String(text || '').replace(/\{\{user_(first|full)_name\}\}|\{(tên|tên_khách|name|sdt|phone|địa_chỉ|address)\}/g, (_, u, k) => {
  const first = data.first || String(data.name || '').split(' ').at(-1);
  if (u) return (u === 'first' ? first : data.name) || 'bạn';
  return ({ 'tên': first, 'tên_khách': data.name, name: data.name, sdt: data.phone, phone: data.phone, 'địa_chỉ': data.address, address: data.address })[k] || (k.startsWith('tên') || k === 'name' ? 'bạn' : '');
});
// Tin Messenger cho một bước kịch bản: ≤3 nút → mẫu nút (có link được); nhiều hơn → nút trả lời nhanh.
function stepMessage(flow, step, data) {
  // Bước không có chữ (chỉ thẻ / tin mẫu, vd nhắn riêng bình luận): gửi tên các thẻ hoặc 1 dòng ngắn, không gửi "…" trơn.
  const cards = (step.cards || []).filter(c => c.title).map(c => '• ' + c.title).join('\n');
  const text = (fill(step.text, data).trim() || cards || ((step.buttons || []).some(b => b.title) ? '👇 Mình chọn tiếp giúp shop nhé' : 'Shop nhắn riêng bạn nè, bạn trả lời tin này để xem chi tiết nhé ❤️'));
  const buttons = (step.buttons || []).filter(b => b.title);
  if (!buttons.length) return { text };
  const payload = b => btnPayload(flow, b);
  // Mẫu nút chỉ nhận 640 ký tự: chữ dài hơn (vd bảng giá) thì dùng nút trả lời nhanh, khách đọc đủ chữ thay vì bị cắt giữa chừng.
  if (buttons.length <= 3 && text.length <= 640) return { attachment: { type: 'template', payload: { template_type: 'button', text,
    buttons: buttons.map(b => b.url ? { type: 'web_url', url: b.url, title: cut(b.title, 20) } : { type: 'postback', title: cut(b.title, 20), payload: payload(b) }) } } };
  // Nút trả lời nhanh không mở được link: nút link ghi thành dòng chữ cuối tin; không có nút thường thì không gửi quick_replies rỗng.
  const links = buttons.filter(b => b.url).map(b => `👉 ${b.title}: ${b.url}`).join('\n');
  const qrs = buttons.filter(b => !b.url).slice(0, 13).map(b => ({ content_type: 'text', title: cut(b.title, 20), payload: payload(b) }));
  return { text: links ? text + '\n' + links : text, ...(qrs.length ? { quick_replies: qrs } : {}) };
}
const btnPayload = (flow, b) => b.order ? `ORDER:${b.platform ? 'p:' + b.platform : ''}` : b.next ? `STEP:${flow.id}:${b.next}` : b.flow ? `FLOW:${b.flow}` : `TEXT:${b.payload || b.title}`;
// Thẻ trượt ngang (mẫu generic): mỗi thẻ ảnh + tiêu đề + dòng phụ + tối đa 3 nút. Messenger cho tối đa 10 thẻ.
function cardsMessage(flow, step) {
  const elements = (step.cards || []).filter(c => c.title).slice(0, 10).map(c => {
    const buttons = (c.buttons || []).filter(b => b.title).slice(0, 3)
      .map(b => b.url ? { type: 'web_url', url: b.url, title: cut(b.title, 20) } : { type: 'postback', title: cut(b.title, 20), payload: btnPayload(flow, b) });
    return { title: cut(c.title, 80), ...(c.subtitle ? { subtitle: cut(c.subtitle, 80) } : {}), ...(/^https?:\/\//.test(c.image || '') ? { image_url: c.image } : {}), ...(buttons.length ? { buttons } : {}) };
  });
  // Không thẻ nào có tiêu đề: Messenger từ chối mẫu rỗng → người gọi gửi chữ của bước thay thế.
  if (!elements.length) return null;
  return { attachment: { type: 'template', payload: { template_type: 'generic', image_aspect_ratio: 'horizontal', elements } } };
}
// App Android cũ lưu câu trả lời vào mục menu 'text' (như khách gõ): chữ dài/nhiều từ là câu trả lời chứ không phải từ khoá.
const looksLikeAnswer = v => { const t = String(v || '').trim(); return (/\s/.test(t) && t.length > 20) || t.split(/\s+/).length > 3; };
// data có tên khách: thay {tên} / {tên_khách} như bước kịch bản (ô soạn trên PC ghi "Dùng được {tên}").
function ruleMessage(rule, data = {}) {
  const qr = (rule.quick_replies || []).filter(q => q.title).slice(0, 13).map(q => ({ content_type: 'text', title: cut(q.title, 20), payload: q.payload || `TEXT:${q.title}` }));
  return { text: fill(rule.reply, data), ...(qr.length ? { quick_replies: qr } : {}) };
}

// ── Gửi tin ────────────────────────────────────────────────
// Biểu tượng "đang soạn tin" (ba chấm) của Messenger trước mỗi tin bot, cho giống người gõ.
// shortcut: chỉ chạy trên Deno (máy chủ thật), test Node bỏ qua để không đếm thêm lời gọi /messages.
async function typing(ctx, message) {
  if (!globalThis.Deno) return;
  // Số giây Văn đặt trong Cài đặt bot (app_config typing:<page>; 0 = tắt), mặc định 2 giây.
  ctx.typingSec ??= Number((await one(`app_config?key=eq.typing:${ctx.pageId}&select=value`).catch(() => null))?.value ?? 2) || 0;
  if (!ctx.typingSec) return;
  await fb(`/${ctx.pageId}/messages`, ctx.token, { recipient: { id: ctx.psid }, sender_action: 'typing_on' }).catch(() => {});
  await new Promise(r => setTimeout(r, Math.min(ctx.typingSec, 10) * 1000));
}
// Chữ lưu cho tin bot (app hiện trong khung chat): tin có nút / thẻ ghi kèm tên nút, Facebook không trả phần này.
function shownText(message) {
  const p = message.attachment?.payload || {}, btns = b => (b || []).map(x => `[${x.title}]`).join(' ');
  if (p.template_type === 'generic') return (p.elements || []).map(e => `🃏 ${e.title}${e.buttons?.length ? '\n' + btns(e.buttons) : ''}`).join('\n');
  const text = message.text || p.text || '', more = btns(message.quick_replies || p.buttons);
  return [text, more].filter(Boolean).join('\n') || (message.attachment ? '[ảnh]' : '');
}
// Tin dài hơn 2000 ký tự bị Messenger từ chối: chia ở cuối dòng / dấu cách (bản sao splitText của fb-admin, hai hàm máy chủ đăng riêng).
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
const ASK_LINK = 'Dạ mình gửi shop link đơn (hoặc mã đơn) nhé, shop kiểm tra và báo lại mình ngay ạ 🙏';
// Mọi tin bot gửi đi (kịch bản, từ khoá, tin mẫu Văn tự viết…) đều qua đây. Payload của nút giữ nguyên để từ khoá vẫn khớp.
function cleanMessage(message) {
  const text = t => noWarranty(t) || ASK_LINK, btns = b => b.map(x => x.title ? { ...x, title: cut(noWarrantyTitle(x.title), 20) } : x);
  const out = { ...message }, p = message.attachment?.payload;
  if (out.text) out.text = text(out.text);
  if (out.quick_replies) out.quick_replies = btns(out.quick_replies);
  if (p?.template_type) out.attachment = { ...message.attachment, payload: { ...p, ...(p.text ? { text: text(p.text) } : {}), ...(p.buttons ? { buttons: btns(p.buttons) } : {}),
    ...(p.elements ? { elements: p.elements.map(({ subtitle, ...e }) => { const s = noWarranty(subtitle || ''); return { ...e, title: cut(noWarrantyTitle(e.title), 80), ...(s ? { subtitle: s } : {}), ...(e.buttons ? { buttons: btns(e.buttons) } : {}) }; }) } : {}) } };
  return out;
}
// Tin Page gửi từ nơi khác vọng lại: tin có nút (vd báo giá từ app) lưu đúng chữ, không ghi "[ảnh]".
const echoText = m => m.text || (m.attachments?.length ? shownText({ attachment: m.attachments[0] }) : '');
async function send(ctx, message) {
  message = cleanMessage(message);
  if (message.text?.length > 2000) { // nút trả lời nhanh đi với phần cuối
    const parts = splitText(message.text), text = parts.pop();
    for (const x of parts) await send(ctx, { text: x });
    return send(ctx, { ...message, text });
  }
  await typing(ctx, message);
  const res = await fb(`/${ctx.pageId}/messages`, ctx.token, { recipient: { id: ctx.psid }, messaging_type: 'RESPONSE', message: { ...message, metadata: BOT_TAG } });
  // Upsert theo mid: tin vọng lại (echo) có thể lưu trước, khi đó vẫn đánh dấu by_bot cho đúng tin bot gửi.
  await db('messages?on_conflict=mid', { method: 'POST', prefer: 'resolution=merge-duplicates', body: { page_id: ctx.pageId, psid: ctx.psid, from_page: true, by_bot: true, mid: res.message_id || null,
    text: shownText(message), payload: message } }).catch(() => {});
  return res;
}
const sendImage = (ctx, url) => url ? send(ctx, { attachment: { type: 'image', payload: { url, is_reusable: true } } }) : null;
const setFlow = (ctx, flow) => db(`conversations?page_id=eq.${ctx.pageId}&psid=eq.${ctx.psid}`, { method: 'PATCH', body: { flow } });

async function runStep(ctx, flowId, stepId, data = {}, hops = 0) {
  const flow = await one(`flows?id=eq.${flowId}&select=*`);
  // Nút cũ trỏ tới bước Văn đã xoá: chạy lại từ bước đầu thay vì im lặng (chỉ lần bấm đầu, không lặp khi tự chuyển bước).
  const step = flow?.steps?.find(s => s.id === stepId) || (!hops && flow?.steps?.[0]);
  if (!step || hops > 6) return setFlow(ctx, null);
  if (step.action === 'order') {
    await db('bot_orders', { method: 'POST', body: { page_id: ctx.pageId, psid: ctx.psid, name: data.name || ctx.name || '', phone: data.phone || '', address: data.address || '', note: data.note || '' } });
    await log(ctx.pageId, 'order', { psid: ctx.psid, ...data });
  }
  const d = { ...data, name: data.name || ctx.name, first: (data.name || ctx.name || '').split(' ').at(-1) };
  // Gửi nguyên tin mẫu của chủ shop (chữ + ảnh, vd /bgfb): sửa mẫu trên app là bot dùng bản mới.
  if (step.tpl && !(await sendTemplate(ctx, step.tpl, d))) await log(ctx.pageId, 'error', { where: 'flow', message: `Không thấy tin mẫu /${step.tpl}` });
  const cards = step.cards?.length ? cardsMessage(flow, step) : null, choices = step.buttons?.length || cards;
  if (cards) {
    if (step.text) await send(ctx, { text: fill(step.text, d) });
    await send(ctx, cards);
  } else if (step.text || step.buttons?.length) await send(ctx, stepMessage(flow, step, d));
  if (step.image) await sendImage(ctx, step.image);
  if (wantsPayQr(step)) await sendPayQr(ctx).catch(e => log(ctx.pageId, 'error', { where: 'pay_qr', message: e.message }));
  if (step.ask) return setFlow(ctx, { flow_id: flow.id, step: step.id, ask: step.ask, data });
  if (step.next && !choices) return runStep(ctx, flow.id, step.next, data, hops + 1);
  return setFlow(ctx, choices ? { flow_id: flow.id, step: step.id, data } : null);
}

// ── Kho của chủ Page (tin mẫu, gói bán, tài khoản ngân hàng, báo giá): user_vault theo tài khoản Facebook đã nối Page trên app ──
const ownerCache = new Map();
async function ownerOf(pageId) {
  const hit = ownerCache.get(pageId);
  if (hit && Date.now() - hit.at < TOKEN_TTL) return hit.uid;
  const uid = (await one(`push_devices?page_ids=cs.%7B${pageId}%7D&select=fb_user_id&order=updated_at.desc&limit=1`))?.fb_user_id || '';
  ownerCache.set(pageId, { uid, at: Date.now() });
  return uid;
}
async function vaultOf(uid, keys) {
  const row = /^\d+$/.test(uid) ? await one(`user_vault?fb_user_id=eq.${uid}&select=${keys.map(k => `${k}:data->${k}`).join(',')}`) : null;
  return Object.fromEntries(keys.map(k => [k, row?.[k]?.value || {}]));
}
// Sửa 1 báo giá trong phần 'quotes' (đọc lại bản mới nhất ngay trước khi ghi, như saveScheduled của fb-admin).
// Có máy khác ghi kho xen vào giữa lúc đọc và lúc ghi thì đọc lại rồi sửa lại (như editVault của fb-admin): không đè mất đơn vừa lưu.
async function vaultPatch(uid, parts, at) { // giống vaultPatch của fb-admin
  try { return (await db('rpc/vault_patch', { method: 'POST', body: { p_uid: String(uid), p_parts: parts, p_at: at } })) === true; }
  catch (e) { if (!/PGRST202/.test(e.message)) throw e; }
  // Chưa chạy lại server/schema.sql nên CSDL chưa có hàm vault_patch (PGRST202): đọc cả kho rồi ghi như trước, tốn dung lượng hơn nhưng không mất đơn.
  const row = await one(`user_vault?fb_user_id=eq.${uid}&select=data,updated_at`);
  if (!row || at && row.updated_at !== at) return false;
  return !!(await db(`user_vault?fb_user_id=eq.${uid}&updated_at=eq.${encodeURIComponent(row.updated_at)}&select=fb_user_id`, { method: 'PATCH', prefer: 'return=representation', body: { data: { ...row.data, ...parts }, updated_at: new Date().toISOString() } }))?.length;
}
async function saveQuote(uid, id, change) {
  for (let i = 0; ; i++) {
    // Chỉ đọc phần 'quotes' (cả kho vài MB vì ảnh tin mẫu, đọc cả kho mỗi lần làm vượt Egress gói Supabase miễn phí).
    const row = await one(`user_vault?fb_user_id=eq.${uid}&select=updated_at,quotes:data->quotes`);
    if (!row) return null;
    const d = { quotes: row.quotes }, now = Date.now(), qv = d.quotes?.value || { items: [], gone: {} };
    const items = qv.items || [], cur = items.find(x => x.id === id), next = typeof change === 'function' ? change(cur) : change;
    if (!next) return cur;
    const gone = next.gone ? { ...(qv.gone || {}), [id]: now } : qv.gone || {};
    const list = next.gone ? items.filter(x => x.id !== id) : cur ? items.map(x => x.id === id ? { ...x, ...next, updatedAt: now } : x) : [...items, { ...next, updatedAt: now }];
    d.quotes = { at: Math.max(now, Number(d.quotes?.at || 0) + 1), value: { ...qv, items: list, gone } };
    const saved = list.find(x => x.id === id) || null;
    // Ghi gộp đúng phần 'quotes' (hàm vault_patch trong schema.sql), kiểm mốc updated_at; sau 5 lần bị ghi xen thì ghi không kiểm mốc.
    if (await vaultPatch(uid, { quotes: d.quotes }, row.updated_at && i < 5 ? row.updated_at : null)) return saved;
    if (i >= 5) throw new Error('Chưa ghi được kho: nhiều máy đang ghi cùng lúc, thử lại sau ít giây.');
  }
}

// ── Tin mẫu: chữ + ảnh (ảnh là data URL trên app/PC → tải lên Facebook 1 lần, nhớ attachment_id theo Page) ──
const short = s => String(s || '').trim().replace(/^\//, '').toLowerCase();
const TPL_VARS = { 'tên_page': 'pageName', page_name: 'pageName', 'sản_phẩm': 'product', 'giá': 'price', sdt: 'phone', 'địa_chỉ': 'address', 'đơn_vị_ship': 'shipper', 'mã_vận_đơn': 'trackingCode', 'link_tra_cứu': 'trackingLink' };
// Phần tin mẫu có ảnh, nặng vài MB: lần đầu đọc cả phần rồi nhớ chữ + mã ảnh vào app_config 'tplc:<uid>:<phím tắt>', lần sau chỉ hỏi mốc "at".
const findTemplate = async (uid, key) => { const p = (await one(`user_vault?fb_user_id=eq.${uid}&select=tpl:data->tpl`))?.tpl; return { at: p?.at ?? null, t: (p?.value?.templates || []).find(x => short(x.shortcut) === key) }; };
async function templateOf(uid, key) {
  if (!/^\d+$/.test(uid)) return null;
  const at = (await one(`user_vault?fb_user_id=eq.${uid}&select=at:data->tpl->at`))?.at, ck = `tplc:${uid}:${key}`;
  const old = await one(`app_config?key=eq.${encodeURIComponent(ck)}&select=value`).catch(() => null);
  if (old && at != null) try { const c = JSON.parse(old.value); if (c.at === at) return c; } catch {}
  const { at: got, t } = await findTemplate(uid, key); if (!t) return null;
  const c = { at: got, key, content: String(t.content || ''), img: t.imageData ? /^https?:\/\//.test(t.imageData) ? t.imageData : await imgHash(t.imageData) : '' };
  if (got != null) await db('app_config', { method: 'POST', prefer: 'resolution=merge-duplicates', body: { key: ck, value: JSON.stringify(c) } }).catch(() => {});
  return c;
}
async function sendTplImage(ctx, uid, t) {
  if (/^https?:\/\//.test(t.img)) return sendImage(ctx, t.img);
  if (OLD_PRICE_IMG[t.img]) return sendImage(ctx, `https://vanxharu.github.io/quan-ly-page/img/bot/${OLD_PRICE_IMG[t.img]}.jpg`);
  const id = (await one(`app_config?key=eq.att:${ctx.pageId}:${t.img}&select=value`))?.value;
  if (id) return send(ctx, { attachment: { type: 'image', payload: { attachment_id: id } } });
  const data = (await findTemplate(uid, t.key)).t?.imageData; // Page này chưa có ảnh trên Facebook: đọc ảnh gốc để tải lên
  return data ? sendDataImage(ctx, data) : null;
}
async function sendTemplate(ctx, shortcut, data) {
  const uid = await ownerOf(ctx.pageId);
  const v = await vaultOf(uid, ['vars']), t = await templateOf(uid, short(shortcut));
  if (!t) return false;
  // Biến của chủ shop như app/PC (PC lưu theo tên tiếng Anh: {giá} → price…); {tên_khách} = tên khách.
  const text = fill(String(t.content || '').replace(/\{([^{}\s]+)\}/g, (m, k) => {
    const x = v.vars[TPL_VARS[k] || k];
    return ['tên', 'tên_khách', 'name'].includes(k) || x == null || x === '' ? m : String(x);
  }), data);
  if (text.trim()) await send(ctx, { text });
  if (t.img) await sendTplImage(ctx, uid, t).catch(e => log(ctx.pageId, 'error', { where: 'template_image', message: e.message }));
  return true;
}
// Ảnh bảng giá có sẵn in chữ "Bảo hành" (12 byte đầu SHA-256 của data URL) → bản không có chữ đó. Cùng bảng ở js/templates.js.
const OLD_PRICE_IMG = { '3ba3455f43cc4eb8b5071b3d': 'bang-gia-instagram', '31b40039c28fda8548a75e91': 'bang-gia-youtube' };
const imgHash = async s => [...new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s)))].slice(0, 12).map(b => b.toString(16).padStart(2, '0')).join('');
async function uploadImage(ctx, bytes, type) {
  const form = new FormData();
  form.append('access_token', ctx.token);
  form.append('message', JSON.stringify({ attachment: { type: 'image', payload: { is_reusable: true } } }));
  form.append('filedata', new Blob([bytes], { type }), 'image.' + (type.split('/')[1] || 'png').replace('jpeg', 'jpg'));
  const j = await (await fetch(`${GRAPH}/${ctx.pageId}/message_attachments`, { method: 'POST', body: form })).json();
  if (!j.attachment_id) throw new Error(j.error?.message || 'Facebook không nhận ảnh.');
  return String(j.attachment_id);
}
async function sendDataImage(ctx, dataUrl) {
  const m = /^data:(image\/[\w+.-]+);base64,(.+)$/s.exec(String(dataUrl));
  if (!m) return /^https?:\/\//.test(dataUrl) ? sendImage(ctx, dataUrl) : null;
  const hash = await imgHash(dataUrl);
  if (OLD_PRICE_IMG[hash]) return sendImage(ctx, `https://vanxharu.github.io/quan-ly-page/img/bot/${OLD_PRICE_IMG[hash]}.jpg`);
  const key = `att:${ctx.pageId}:${hash}`;
  let id = (await one(`app_config?key=eq.${key}&select=value`))?.value;
  if (!id) {
    id = await uploadImage(ctx, Uint8Array.from(atob(m[2]), c => c.charCodeAt(0)), m[1]);
    await db('app_config', { method: 'POST', prefer: 'resolution=merge-duplicates', body: { key, value: id } }).catch(() => {});
  }
  return send(ctx, { attachment: { type: 'image', payload: { attachment_id: id } } });
}

// ── Khách tự đặt đơn trong Messenger: nền tảng → dịch vụ → gói VIP/thường → link → số lượng → giỏ → báo giá + QR ──
// Gói bán = svc.packages của PC/app ({id, name "Nền tảng · Dịch vụ", kind unit|fixed, unitPrice | qty+price, serviceId}).
// Báo giá lưu vào kho chung như báo giá tạo tay (state 'quote', mã DV…), app điện thoại tự nhận chuyển khoản rồi chạy đơn.
const PLATS = [['Facebook', /facebook|\bfb\b|fanpage/i], ['TikTok', /tik ?tok/i], ['Instagram', /instagram|\big\b/i], ['YouTube', /youtube|\byt\b/i],
  ['Shopee', /shopee/i], ['Threads', /threads/i], ['Telegram', /telegram/i], ['X', /twitter|\bx\b/i], ['Google', /google|map/i]];
// Nền tảng lạ (Văn tự thêm trong Bảng giá bán, vd Shopee): lấy phần đầu tên gói "Shopee · …".
const platOf = p => (PLATS.find(([, re]) => re.test(`${p.platform || ''} ${p.name || ''}`)) || [String(p.name || '').split(' · ')[0].trim() || 'Khác'])[0];
// "Facebook · Like bài viết VIP" → ["Facebook · Like bài viết", "vip"]
function splitTier(name) {
  const n = String(name || '').trim(), m = /\s*[-(·|]?\s*\b(vip|thường|thuong|tiết kiệm|tiet kiem|giá rẻ)\b\s*\)?\s*/i.exec(n);
  return m ? [(n.slice(0, m.index) + ' ' + n.slice(m.index + m[0].length)).replace(/\s+/g, ' ').replace(/[\s·-]+$/, '').trim(), /vip/i.test(m[1]) ? 'vip' : 'thuong'] : [n, ''];
}
const TIER_INFO = '⭐ Gói VIP: tài khoản chất lượng cao, lên đều và tự nhiên, rất ít tụt.\n💰 Gói thường: giá rẻ hơn, chạy nhanh, có thể tụt một phần sau vài ngày.\n👉 Cần đẹp lâu dài, uy tín Page thì chọn VIP; cần số nhanh, tiết kiệm thì chọn thường ạ.';
// Gói chưa chọn máy chủ vẫn bán (Văn chọn máy chủ sau, app gắn máy chủ lúc tạo đơn).
const pkgOk = p => p?.id && (p.kind === 'fixed' ? Number(p.qty) > 0 && Number(p.price) > 0 : Number(p.unitPrice) > 0);
function orderMenu(packages, platform) {
  const pk = (packages || []).filter(pkgOk);
  if (!platform) return { platforms: [...new Set(pk.map(platOf))] };
  const groups = new Map();
  for (const p of pk.filter(p => platOf(p) === platform)) {
    const [base, tier] = splitTier(p.name), label = base.split(' · ').slice(1).join(' · ') || base;
    if (!groups.has(label)) groups.set(label, []);
    groups.get(label).push({ ...p, tier });
  }
  return { services: [...groups].map(([label, list]) => ({ label, list })) };
}
// Văn: giá theo đơn vị làm tròn LÊN bội 5.000đ cho từng dòng; tổng = cộng các dòng (gói cố định giữ giá Văn đặt).
const linePrice = (p, qty) => p.kind === 'fixed' ? Number(p.price) || 0 : Math.ceil((Number(p.unitPrice) || 0) * qty / 5000) * 5000;
const num = n => Number(n).toLocaleString('vi-VN').replace(/,/g, '.');
const vnd = n => Math.round(Number(n) || 0).toLocaleString('vi-VN').replace(/,/g, '.') + 'đ';
function parseQty(t) {
  // Đơn vị phải đứng riêng ("5 khách" không phải 5k); "1k5" = 1.500, "1tr2" = 1.200.000.
  const m = /(\d[\d.,]*)\s*(?:(k|nghìn|ngàn|tr|triệu)(\d)?(?![\p{L}\d]))?/iu.exec(String(t || ''));
  if (!m) return 0;
  const n = Number(m[1].replace(/[.,]+$/, '').replace(/[.,](?=\d{3}(?!\d))/g, '').replace(',', '.')) || 0;
  const unit = !m[2] ? 1 : /^tr/i.test(m[2]) ? 1e6 : 1000;
  return Math.round(n * unit + (m[3] ? Number(m[3]) * unit / 10 : 0));
}
const BANKS = { 970416: 'ACB', 970436: 'Vietcombank', 970422: 'MB', 970407: 'Techcombank', 970418: 'BIDV', 970415: 'VietinBank', 970423: 'TPBank',
  970432: 'VPBank', 970403: 'Sacombank', 970405: 'Agribank', 970441: 'VIB', 970437: 'HDBank', 970448: 'OCB', 970426: 'MSB' };
const qrOf = (inv, q) => inv?.bin && inv?.acc ? `https://img.vietqr.io/image/${inv.bin}-${encodeURIComponent(inv.acc)}-compact2.png?amount=${Math.round(q.sell)}&addInfo=${encodeURIComponent(q.payCode)}&accountName=${encodeURIComponent(inv.holder || '')}` : '';
// QR không số tiền (khách chưa có báo giá): quét là ra đúng STK + tên chủ tài khoản, khách tự nhập số tiền và mã DV.
const accQrOf = inv => inv?.bin && inv?.acc ? `https://img.vietqr.io/image/${inv.bin}-${encodeURIComponent(inv.acc)}-compact2.png${inv.holder ? '?accountName=' + encodeURIComponent(inv.holder) : ''}` : '';
// Bước kịch bản gửi STK (vd "Hướng dẫn chuyển khoản") kèm ảnh QR: đặt qr: true, hoặc chữ có "STK" / "số tài khoản" (qr: false để tắt).
const wantsPayQr = step => step.qr === true || (step.qr !== false && /\bSTK\b|số tài khoản/i.test(String(step.text || '')));
// Báo giá còn chờ chuyển khoản mới nhất của khách này (chưa hết hạn).
const openQuoteOf = (items, psid, now = Date.now()) => (items || [])
  .filter(q => q.state === 'quote' && String(q.psid || '') === String(psid) && Number(q.sell) > 0 && q.payCode && !(Number(q.expiresAt) < now))
  .sort((a, b) => Number(b.at || 0) - Number(a.at || 0))[0] || null;
async function sendPayQr(ctx) {
  const uid = await ownerOf(ctx.pageId), v = await vaultOf(uid, ['svc', 'quotes']), inv = v.svc.invoice || {};
  const q = openQuoteOf(v.quotes.items, ctx.psid), img = q ? qrOf(inv, q) : accQrOf(inv);
  if (!img) return log(ctx.pageId, 'error', { where: 'pay_qr', message: 'Chưa có tài khoản ngân hàng (Dịch vụ › Hoá đơn) nên bot không gửi được mã QR.' });
  if (q) await send(ctx, { attachment: { type: 'template', payload: { template_type: 'button', text: `🧾 Mã QR cho báo giá ${q.payCode} · ${vnd(q.sell)}: quét là có sẵn số tiền và nội dung ${q.payCode} ạ.`, buttons: copyBtn(inv, q) } } });
  return sendImage(ctx, img);
}
// Link trang copy.html: khách bấm là copy đúng số tài khoản, số tiền, nội dung CK (Messenger chỉ cho chép cả tin). '' = chưa có tài khoản.
// Cùng tham số với copyUrl ở js/services.js, mobile/lib/baostar.dart.
const copyUrl = (inv, q) => inv?.acc ? 'https://vanxharu.github.io/quan-ly-page/copy.html?' + new URLSearchParams({ b: BANKS[inv.bin] || '', n: inv.holder || '', a: String(inv.acc).trim(), m: String(Math.round(q.sell)), c: q.payCode }) : '';
const copyBtn = (inv, q) => inv?.acc ? [{ type: 'web_url', title: '📋 Copy STK + mã CK', url: copyUrl(inv, q), webview_height_ratio: 'tall', webview_share_button: 'hide' }] : []; // tall: trang trượt lên khoảng 3/4 màn hình, vẫn thấy khung chat
function quoteTextOf(q, inv) {
  const ls = q.lines || [];
  return [ls.length > 1 ? `🧾 Báo giá ${ls.length} dịch vụ:` : '🧾 Báo giá:',
    ...ls.map(l => `• ${l.displayName} · SL ${Number(l.qty).toLocaleString('vi-VN').replace(/,/g, '.')} · ${vnd(l.sell)}\n   ${cutLink(l.link)}`),
    `💰 Thành tiền: ${vnd(q.sell)}`,
    ...(inv?.acc ? [`🏦 ${BANKS[inv.bin] || 'Ngân hàng'} · STK ${inv.acc}${inv.holder ? ' · ' + inv.holder : ''}`] : []),
    `⚠️ Nội dung chuyển khoản BẮT BUỘC ghi đúng: ${q.payCode}`,
    'Chuyển đúng số tiền + đúng mã là đơn TỰ CHẠY ngay, không cần chờ shop ạ ❤️'].join('\n');
}
const PAY = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789', rnd = n => [...crypto.getRandomValues(new Uint8Array(n))].map(b => PAY[b % PAY.length]).join('');
const rid36 = p => `${p}_${Date.now().toString(36)}${rnd(6).toLowerCase()}`;
// Link hiện trong giỏ/báo giá cắt ngắn: Messenger giới hạn 640 ký tự (tin có nút) / 2000 ký tự (tin chữ), link dài làm mất tổng tiền, mã CK.
const cutLink = s => String(s || '').length > 60 ? String(s).slice(0, 59) + '…' : String(s || '');
// Dấu câu dính cuối link ("…/posts/1," hay "(…)") không thuộc link: để lại thì Baostar chạy sai link.
// Ưu tiên phần có https:// ("link:https://…" không được lấy cả chữ "link:").
const linkOf = t => (/https?:\/\/\S+/i.exec(String(t || '')) || LINK_RE.exec(String(t || '')))?.[0].replace(/[),.;:!?\]}>"'…]+$/, '') || '';
// Khách bấm Chia sẻ bài viết / video sang Messenger: tin không có chữ, link nằm trong tệp đính kèm (bỏ vỏ l.facebook.com).
function sharedLink(message) {
  const a = (message?.attachments || []).find(x => ['fallback', 'share', 'post', 'reel', 'ig_reel', 'video_share'].includes(x.type));
  const raw = String(a?.payload?.url || a?.url || '');
  try {
    const u = new URL(raw), inner = /^lm?\.facebook\.com$/.test(u.hostname) ? u.searchParams.get('u') : '';
    return /^https?:\/\//.test(inner || raw) ? inner || raw : '';
  } catch { return ''; }
}
const LINK_RE = /(https?:\/\/\S+|(?:www\.|m\.)?\S+\.(?:com|vn|net|me|be|gg|ly|co)\/\S*)/i;

async function orderData(ctx) {
  const uid = await ownerOf(ctx.pageId), v = await vaultOf(uid, ['svc']);
  return { uid, packages: v.svc.packages || [], invoice: v.svc.invoice || {} };
}
const qr = (title, payload) => ({ content_type: 'text', title: cut(title, 20), payload });
const setOrder = (ctx, order, ask = true) => setFlow(ctx, { ask: ask ? 'order' : undefined, order });
async function showCart(ctx, order) {
  const lines = order.cart.map((c, i) => `${i + 1}. ${c.name} · SL ${c.qty.toLocaleString('vi-VN').replace(/,/g, '.')} · ${vnd(c.sell)}\n   ${cutLink(c.link)}`);
  const total = order.cart.reduce((s, c) => s + c.sell, 0);
  await setOrder(ctx, order, false);
  return send(ctx, { attachment: { type: 'template', payload: { template_type: 'button', text: `📝 Đơn của mình · 💰 Tạm tính: ${vnd(total)}\n${lines.join('\n')}`.slice(0, 640),
    buttons: [{ type: 'postback', title: '✅ Yêu cầu báo giá', payload: 'ORDER:quote' }, { type: 'postback', title: '➕ Thêm link khác', payload: 'ORDER:' }, { type: 'postback', title: '🗑 Làm lại', payload: 'ORDER:reset' }] } } });
}
async function orderAction(ctx, conv, arg) {
  const { uid, packages, invoice } = await orderData(ctx);
  const order = { cart: [], ...(conv.flow?.order || {}) };
  if (!uid || !packages.some(pkgOk)) {
    await pushNewMessage(ctx.pageId, ctx.psid, ctx.name, '🛒 Khách muốn đặt đơn (shop chưa có gói bán để bot báo giá)').catch(() => {});
    return send(ctx, { text: 'Dạ mình gửi shop link + dịch vụ + số lượng cần tăng nhé, nhân viên báo giá ngay ạ ⏳' });
  }
  if (arg === 'reset') return orderAction(ctx, { flow: { order: { cart: [] } } }, '');
  if (arg === '' || arg.startsWith('p:')) {
    const plat = arg.slice(2), menu = orderMenu(packages, plat || null);
    if (!plat) {
      if (menu.platforms.length === 1) return orderAction(ctx, { flow: { order } }, 'p:' + menu.platforms[0]);
      await setOrder(ctx, order, false);
      return send(ctx, { text: 'Mình muốn tăng tương tác cho nền tảng nào ạ? 👇', quick_replies: menu.platforms.slice(0, 13).map(p => qr(p, 'ORDER:p:' + p)) });
    }
    if (!menu.services.length) return send(ctx, { text: `Dạ shop chưa mở bán dịch vụ ${plat} trên bot, mình nhắn shop dịch vụ cần nhé, nhân viên báo giá ngay ạ ⏳` });
    await setOrder(ctx, order, false);
    return send(ctx, { text: `Dịch vụ ${plat} mình cần là gì ạ? 👇`, quick_replies: menu.services.slice(0, 13).map(g => qr(g.label, 'ORDER:g:' + g.list[0].id)) });
  }
  // Khách bấm "VIP khác gì?": giải thích rồi hiện lại nút chọn gói.
  if (arg.startsWith('i:')) {
    await send(ctx, { text: TIER_INFO });
    return orderAction(ctx, conv, 'g:' + arg.slice(2));
  }
  if (arg.startsWith('g:')) {
    const p0 = packages.find(p => p.id === arg.slice(2)); if (!pkgOk(p0)) return orderAction(ctx, conv, '');
    const same = packages.filter(p => pkgOk(p) && platOf(p) === platOf(p0) && splitTier(p.name)[0] === splitTier(p0.name)[0]);
    if (same.length < 2) return orderAction(ctx, conv, 'k:' + p0.id);
    const price = p => p.kind === 'fixed' ? `${vnd(p.price)}/${Number(p.qty).toLocaleString('vi-VN').replace(/,/g, '.')}` : `${vnd(Number(p.unitPrice) * 1000)}/1000`;
    const tierName = p => ({ vip: '⭐ Gói VIP', thuong: 'Gói thường' })[splitTier(p.name)[1]] || p.name.split(' · ').pop();
    const sorted = same.sort((a, b) => (splitTier(b.name)[1] === 'vip') - (splitTier(a.name)[1] === 'vip')).slice(0, 3);
    await setOrder(ctx, order, false);
    return send(ctx, { attachment: { type: 'template', payload: { template_type: 'button',
      text: `${splitTier(p0.name)[0]}\n${sorted.map(p => `• ${tierName(p)}: ${price(p)}`).join('\n')}\n⭐ VIP: chất lượng cao, ít tụt. Mình chọn gói nhé 👇`.slice(0, 640),
      buttons: [...sorted.map(p => ({ type: 'postback', title: cut(tierName(p), 20), payload: 'ORDER:k:' + p.id })),
        ...(sorted.length < 3 ? [{ type: 'postback', title: '❓ VIP khác gì?', payload: 'ORDER:i:' + p0.id }] : [])] } } });
  }
  if (arg.startsWith('k:')) {
    const p = packages.find(x => x.id === arg.slice(2)); if (!pkgOk(p)) return orderAction(ctx, conv, '');
    await setOrder(ctx, { ...order, pkg: p.id, link: '' });
    return send(ctx, { text: `Mình gửi shop LINK cần tăng (${platOf(p)}: bài viết / trang / video…) nhé 🔗` });
  }
  if (arg === 'quote') return makeBotQuote(ctx, order, uid, invoice);
  if (arg.startsWith('paid:') || arg.startsWith('cancel:')) {
    const id = arg.split(':')[1], paid = arg.startsWith('paid:');
    if (!/^[\w-]{1,80}$/.test(id)) return;
    let q = null;
    await saveQuote(uid, id, cur => { q = cur; return !cur || cur.state !== 'quote' ? null : paid ? { saidPaidAt: Date.now() } : { gone: true }; });
    if (!q) return send(ctx, { text: 'Dạ báo giá này shop đã xử lý rồi ạ. Cần gì thêm mình cứ nhắn shop nhé ❤️' });
    if (q.state !== 'quote') return send(ctx, { text: `Dạ shop đã nhận tiền báo giá ${q.payCode} rồi ạ ✅ ${(q.lines?.length ? q.lines : [q]).every(l => /vip\s*(like|comment|cmt|bình luận)|theo tháng/i.test(`${l.displayName || ''} ${l.serviceName || ''}`)) ? 'Gói kích hoạt xong mình cứ đăng bài bình thường, bài mới sẽ tự lên ạ.' : 'Đơn đang chạy, xong shop báo mình liền.'}` });
    if (!paid) return send(ctx, { text: `Dạ shop đã huỷ báo giá ${q.payCode}. Mình cần đặt lại cứ bấm Đặt đơn nhé ❤️` });
    await pushNewMessage(ctx.pageId, ctx.psid, ctx.name, `💸 Khách báo đã chuyển khoản ${q.payCode} · ${vnd(q.sell)}`).catch(() => {});
    return send(ctx, { text: `Dạ shop đã nhận thông tin ✅ Tiền về đúng mã ${q.payCode} là đơn tự chạy ngay, mình đợi xíu nhé. Quá 10 phút chưa thấy tiền, admin sẽ kiểm tra và báo mình ạ 🙏` });
  }
}
// Khách gõ link / số lượng trong lúc đặt đơn.
async function orderInput(ctx, conv, text) {
  const order = { cart: [], ...(conv.flow?.order || {}) }, { packages } = await orderData(ctx);
  const p = packages.find(x => x.id === order.pkg);
  if (!pkgOk(p)) { await setFlow(ctx, null); return send(ctx, { text: 'Mình bấm Đặt đơn để chọn lại dịch vụ giúp shop nhé ❤️' }); }
  // Giới hạn số lượng của máy chủ Văn chọn cho gói (app lưu min/max khi chọn máy chủ): khách không đặt được số máy chủ không nhận.
  const min = Math.max(10, Number(p.min) || 0), max = Number(p.max) || 10e6;
  // Đang chờ số lượng mà khách dán link: là link mới (đổi link, hỏi lại số lượng), không lấy chữ số trong link làm số lượng.
  if (!order.link || LINK_RE.test(text)) {
    const link = linkOf(text);
    if (!link) return send(ctx, { text: 'Shop chưa thấy link 🙏 Mình dán đúng link (vd https://facebook.com/…) giúp shop nhé.' });
    order.link = link.startsWith('http') ? link : 'https://' + link;
    if (p.kind === 'fixed') return addToCart(ctx, order, p, Number(p.qty));
    // Khách gửi link kèm số lượng trong một tin ("https://… 1000 like"): không hỏi lại số lượng.
    const inText = parseQty(text.replace(LINK_RE, ' '));
    if (inText >= Math.max(min, 50) && inText <= max) return addToCart(ctx, order, p, inText);
    await setOrder(ctx, order);
    const picks = [100, 500, 1000, 5000].filter(n => n >= min && n <= max);
    return send(ctx, { text: `Mình cần tăng bao nhiêu ạ? (gõ số, vd ${picks[1] || picks[0] || min})\n💲 ${vnd(Number(p.unitPrice) * 1000)} / 1.000${min > 10 ? ` · tối thiểu ${num(min)}` : ''}`,
      ...(picks.length ? { quick_replies: picks.map(n => qr(num(n), `TEXT:${n}`)) } : {}) });
  }
  const qty = parseQty(text);
  if (qty < min || qty > max) return send(ctx, { text: qty > max ? `Gói này tối đa ${num(max)} một đơn ạ, mình gõ số nhỏ hơn giúp shop nhé.` : `Mình gõ số lượng giúp shop nhé (từ ${num(min)}, vd ${num(Math.min(max, Math.max(min, 1000)))}).` });
  return addToCart(ctx, order, p, qty);
}
async function addToCart(ctx, order, p, qty) {
  const [base, tier] = splitTier(p.name), name = (base.split(' · ').slice(1).join(' · ') || base) + (tier === 'vip' ? ' VIP' : '');
  const cart = [...(order.cart || []), { pkg: p.id, name, link: order.link, qty, sell: linePrice(p, qty) }].slice(-10);
  return showCart(ctx, { cart });
}
async function makeBotQuote(ctx, order, uid, invoice) {
  if (!order.cart?.length) return orderAction(ctx, { flow: { order } }, '');
  const { packages } = await orderData(ctx), now = Date.now();
  const lines = order.cart.map(c => { const p = packages.find(x => x.id === c.pkg) || {};
    return { id: rid36('ln'), serviceId: String(p.serviceId || ''), serviceName: p.name || c.name, displayName: c.name, packageId: c.pkg, qty: c.qty, sell: c.sell, cost: 0, link: c.link, comments: '' }; });
  if (order.cart.some(c => !packages.some(x => x.id === c.pkg))) { await setFlow(ctx, null); return send(ctx, { text: 'Dạ gói này vừa đổi, mình bấm Đặt đơn để chọn lại giúp shop nhé 🙏' }); }
  const page = await one(`pages?id=eq.${ctx.pageId}&select=name,picture`).catch(() => null), sum = k => lines.reduce((s, l) => s + Number(l[k] || 0), 0);
  const q = { id: rid36('quo'), payCode: 'DV' + rnd(6), at: now, expiresAt: now + 24 * 3600e3, state: 'quote', paidAmount: 0, source: 'bot', lines,
    link: lines[0].link, qty: sum('qty'), sell: sum('sell'), cost: 0, comments: '', displayName: lines.length === 1 ? lines[0].displayName : `${lines.length} dịch vụ: ${[...new Set(lines.map(l => l.displayName))].join(', ')}`.slice(0, 120),
    packageId: lines[0].packageId, serviceId: lines[0].serviceId, serviceName: lines[0].serviceName,
    customerKey: `${ctx.pageId}|${String(ctx.name || '').toLowerCase().replace(/\s+/g, ' ').trim()}`, pageKey: ctx.pageId, pageName: page?.name || '', pageAvatar: page?.picture || '',
    customer: { name: ctx.name || '' }, psid: ctx.psid };
  await saveQuote(uid, q.id, q);
  await setFlow(ctx, null);
  // Nút copy ngay dưới tin báo giá; tin có nút tối đa 640 ký tự, báo giá dài hơn thì nút nằm ở tin "Đã chuyển khoản" bên dưới.
  const text = quoteTextOf(q, invoice), copy = copyBtn(invoice, q), inQuote = copy.length && text.length <= 640;
  await send(ctx, inQuote ? { attachment: { type: 'template', payload: { template_type: 'button', text, buttons: copy } } } : { text });
  // Ảnh vé (cùng mẫu PC/app); vẽ hoặc tải lên lỗi thì gửi ảnh QR trơn để khách vẫn chuyển khoản được.
  const pic = await (async () => { const { quoteTicket, pageFace } = await import('./ticket.ts');
    return uploadImage(ctx, await quoteTicket({ ...q, face: await pageFace(ctx.pageId, ctx.token), lines: lines.map(l => ({ ...l, displayName: noWarranty(l.displayName) || 'Dịch vụ' })) }, invoice, noWarranty(invoice.note || '')), 'image/png');
  })().catch(e => { log(ctx.pageId, 'error', { where: 'quote_image', message: e.message }); return ''; });
  if (pic) await send(ctx, { attachment: { type: 'image', payload: { attachment_id: pic } } });
  else { const img = qrOf(invoice, q); if (img) await sendImage(ctx, img); }
  await pushNewMessage(ctx.pageId, ctx.psid, ctx.name, `🧾 Bot đã báo giá ${q.payCode} · ${vnd(q.sell)} (${q.displayName})${invoice?.bin && invoice?.acc ? '' : ' ⚠️ Khách chưa nhận được mã QR: chưa có tài khoản ngân hàng, nhập trên máy tính ở Dịch vụ › Cài đặt › Hoá đơn gửi khách'}`).catch(() => {});
  return send(ctx, { attachment: { type: 'template', payload: { template_type: 'button', text: 'Chuyển khoản xong mình bấm nút dưới giúp shop nhé 👇',
    buttons: [...(inQuote ? [] : copy), { type: 'postback', title: '✅ Đã chuyển khoản', payload: `ORDER:paid:${q.id}` }, { type: 'postback', title: '❌ Huỷ báo giá', payload: `ORDER:cancel:${q.id}` }] } } });
}

// ── Tin nhắn ───────────────────────────────────────────────
// ── Thông báo về app Android (Firebase Cloud Messaging). Cần secret FCM_SERVICE_ACCOUNT = nội dung tệp JSON khoá dịch vụ Firebase.
// Chưa có secret → bỏ qua, bot vẫn chạy như cũ.
const b64url = buf => btoa(String.fromCharCode(...new Uint8Array(buf))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
let fcmAuth = null;
async function fcmToken(sa) {
  if (fcmAuth && fcmAuth.exp > Date.now() + 60e3) return fcmAuth.token;
  const now = Math.floor(Date.now() / 1000), enc = o => b64url(new TextEncoder().encode(JSON.stringify(o)));
  const head = `${enc({ alg: 'RS256', typ: 'JWT' })}.${enc({ iss: sa.client_email, scope: 'https://www.googleapis.com/auth/firebase.messaging', aud: 'https://oauth2.googleapis.com/token', iat: now, exp: now + 3600 })}`;
  const der = Uint8Array.from(atob(sa.private_key.replace(/-----[^-]+-----|\s/g, '')), c => c.charCodeAt(0));
  const key = await crypto.subtle.importKey('pkcs8', der, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['sign']);
  const jwt = `${head}.${b64url(await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, new TextEncoder().encode(head)))}`;
  const r = await (await fetch('https://oauth2.googleapis.com/token', { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: `grant_type=urn:ietf:params:oauth:grant-type:jwt-bearer&assertion=${jwt}` })).json();
  if (!r.access_token) throw new Error('FCM: ' + (r.error_description || r.error || 'không lấy được token'));
  fcmAuth = { token: r.access_token, exp: Date.now() + (r.expires_in || 3600) * 1000 };
  return fcmAuth.token;
}
async function pushNewMessage(pageId, psid, name, text, pic = '') {
  const raw = env('FCM_SERVICE_ACCOUNT'); if (!raw) return;
  // Đọc song song (máy nhận, tên Page): thông báo tới điện thoại sớm hơn.
  const pageQ = one(`pages?id=eq.${pageId}&select=name`).catch(() => null);
  const devices = await db(`push_devices?page_ids=cs.%7B${pageId}%7D&select=token`);
  if (!devices?.length) return;
  const sa = JSON.parse(raw), [auth, page] = await Promise.all([fcmToken(sa), pageQ]);
  const title = `${name || 'Khách'} · ${page?.name || 'Page'}`;
  const data = { pageId: String(pageId), psid: String(psid), name: String(name || ''), pic: String(pic || ''), text: String(text || '').slice(0, 1000), at: new Date().toISOString(), title, pageName: String(page?.name || '') };
  // FCM từ chối tin quá 4096 byte (chữ có dấu 2–3 byte, link ảnh dài): bỏ ảnh rồi cắt bớt chữ, thông báo vẫn tới máy.
  const big = () => new TextEncoder().encode(JSON.stringify(data)).length > 3000;
  if (big()) data.pic = '';
  while (big() && data.text) data.text = [...data.text].slice(0, -50).join('');
  // Mã "d:…": app mới tự hiện thông báo có ô Trả lời → chỉ gửi dữ liệu, ưu tiên cao. Mã thường: Android tự hiện thông báo như cũ.
  const msgFor = tok => tok.startsWith('d:')
    ? { token: tok.slice(2), data, android: { priority: 'HIGH', collapse_key: `${pageId}_${psid}` } }
    : { token: tok, notification: { title, body: String(text || '').slice(0, 200) }, data, android: { priority: 'HIGH', collapse_key: `${pageId}_${psid}`, notification: { channel_id: 'messages', sound: 'default', notification_priority: 'PRIORITY_HIGH' } } };
  await fcmSend(sa, auth, devices, msgFor);
}
async function fcmSend(sa, auth, devices, msgFor) {
  await Promise.all(devices.map(async d => {
    const r = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, { method: 'POST', headers: { Authorization: `Bearer ${auth}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ message: msgFor(d.token) }) });
    // Máy đã gỡ app / mã hết hạn → xoá để lần sau khỏi gửi. Lỗi 400 khác (vd tin quá lớn) không phải lỗi của máy: giữ mã, không thì máy mất thông báo.
    if (r.status === 404 || r.status === 400) { const e = await r.text(); if (/UNREGISTERED|registration token/i.test(e)) await db(`push_devices?token=eq.${encodeURIComponent(d.token)}`, { method: 'DELETE' }).catch(() => {}); }
  }));
}

// Bài mới Page tự đăng (Business Suite, app, Facebook): báo app Android để hỏi có lên đơn Baostar không.
// App tự lọc theo công tắc "Hỏi lên đơn bài mới" của từng Page, nên ở đây gửi mọi bài mới. Bài nhiều ảnh tới nhiều lần: app hiện đè 1 thông báo.
const NEW_POST_ITEMS = ['status', 'photo', 'video', 'post', 'share'];
const isNewPagePost = (pageId, v) => v.verb === 'add' && NEW_POST_ITEMS.includes(v.item) && /^\d+_\d+$/.test(String(v.post_id || ''))
  && String(v.post_id).startsWith(`${pageId}_`) && String(v.from?.id || pageId) === String(pageId) && Number(v.published ?? 1) !== 0;
async function pushNewPost(pageId, postId) {
  const raw = env('FCM_SERVICE_ACCOUNT'); if (!raw) return;
  // Chỉ máy có app mới (mã "d:"): app cũ không biết loại tin này, Android sẽ hiện thông báo trống.
  const devices = (await db(`push_devices?page_ids=cs.%7B${pageId}%7D&select=token`) || []).filter(d => String(d.token).startsWith('d:'));
  if (!devices.length) return;
  const sa = JSON.parse(raw), [auth, page] = await Promise.all([fcmToken(sa), one(`pages?id=eq.${pageId}&select=name`).catch(() => null)]);
  const data = { type: 'newPost', pageId: String(pageId), postId: String(postId), pageName: String(page?.name || '') };
  await fcmSend(sa, auth, devices, tok => ({ token: tok.slice(2), data, android: { priority: 'HIGH', collapse_key: `post_${postId}` } }));
}

// later: việc chạy song song (thông báo điện thoại) mà handle() chờ ở cuối, để bot trả lời khách không phải đợi.
async function onMessaging(pageId, token, settings, ev, noBot = false, later = []) {
  // Khách đã xem tin của Page (message_reads): chỉ lưu mốc thời gian, không chạy bot.
  if (ev.read?.watermark) {
    const psid = String(ev.sender?.id || ''), at = new Date(Number(ev.read.watermark));
    if (!psid || psid === pageId || Number.isNaN(at.getTime())) return;
    const iso = at.toISOString();
    // Chỉ tiến mốc lên, không lùi khi Facebook gửi sự kiện cũ muộn.
    const updated = await db(`conversations?page_id=eq.${pageId}&psid=eq.${psid}&or=(read_watermark.is.null,read_watermark.lt.%22${encodeURIComponent(iso)}%22)`, { method: 'PATCH', prefer: 'return=representation', body: { read_watermark: iso } });
    if (!updated?.length && !(await one(`conversations?page_id=eq.${pageId}&psid=eq.${psid}&select=psid`)))
      await db('conversations', { method: 'POST', prefer: 'resolution=ignore-duplicates', body: { page_id: pageId, psid, read_watermark: iso } });
    return;
  }
  // Tin của Page đã tới máy khách (message_deliveries): lưu mốc để app hiện "Đã nhận" như Messenger.
  if (ev.delivery?.watermark) {
    const psid = String(ev.sender?.id || ''), at = new Date(Number(ev.delivery.watermark));
    if (!psid || psid === pageId || Number.isNaN(at.getTime())) return;
    await db('app_config', { method: 'POST', prefer: 'resolution=merge-duplicates', body: { key: `dlv:${pageId}:${psid}`, value: at.toISOString() } }).catch(() => {});
    return;
  }
  if (ev.message?.is_echo) {
    const psid = ev.recipient.id;
    const said = echoText(ev.message);
    // Tin có thẻ bot (bot, gửi thử, gửi hàng loạt): vẫn lưu (send() đã lưu thì trùng mid, bỏ qua) nhưng không làm bot im lặng.
    // Không đặt by_bot (gửi hàng loạt không được tính là "bot đã trả lời" → vẫn có câu mặc định); đánh dấu trong payload.
    const tagged = ev.message.metadata === BOT_TAG;
    await db('messages', { method: 'POST', prefer: 'resolution=ignore-duplicates', body: { page_id: pageId, psid, from_page: true, mid: ev.message.mid, text: said, ...(tagged ? { payload: { mabot: true } } : {}) } }).catch(() => {});
    if (tagged) {
      await db(`conversations?page_id=eq.${pageId}&psid=eq.${psid}`, { method: 'PATCH', body: { last_text: said, last_at: new Date().toISOString() } }).catch(() => {});
      return;
    }
    // Nhân viên trả lời tay (Business Suite, trang web…): cho bot im lặng với khách này, bỏ câu hỏi kịch bản / đặt đơn đang chờ
    // (không thì hết giờ tạm dừng khách nhắn gì bot cũng đòi link).
    await db(`conversations?page_id=eq.${pageId}&psid=eq.${psid}`, { method: 'PATCH', body: { bot_paused_until: new Date(Date.now() + (settings.pause_minutes ?? 30) * 60e3).toISOString(), flow: null, unread: 0, last_text: said, last_at: new Date().toISOString() } });
    return;
  }
  // Chỉ tin nhắn và nút bấm: sự kiện khác (đã gửi, cảm xúc, referral…) không được tạo tin rỗng và tăng số chưa đọc.
  if (!ev.message && !ev.postback) return;
  const psid = ev.sender?.id; if (!psid || psid === pageId) return;
  const text = ev.message?.text || sharedLink(ev.message);
  const payload = ev.message?.quick_reply?.payload || ev.postback?.payload || '';
  const shown = ev.postback?.title || text || (ev.message?.attachments ? '[tệp đính kèm]' : '');
  let conv = await one(`conversations?page_id=eq.${pageId}&psid=eq.${psid}&select=*`);
  if (conv && (!conv.name || !conv.pic)) {
    // Hội thoại tạo trước từ sự kiện "đã xem": bổ sung tên/ảnh khi khách nhắn lần đầu.
    const prof = await fb(`/${psid}?fields=name,first_name,last_name,profile_pic`, token, null).catch(() => ({}));
    const name = prof.name || [prof.first_name, prof.last_name].filter(Boolean).join(' ') || conv.name || '';
    const pic = prof.profile_pic || (await picEdge(psid, token));
    if (name || pic) { conv = { ...conv, name, pic: pic || conv.pic || '' }; await db(`conversations?page_id=eq.${pageId}&psid=eq.${psid}`, { method: 'PATCH', body: { name, pic: conv.pic } }).catch(() => {}); }
  }
  if (!conv) {
    const prof = await fb(`/${psid}?fields=name,first_name,last_name,profile_pic`, token, null).catch(() => ({}));
    conv = { page_id: pageId, psid, name: prof.name || [prof.first_name, prof.last_name].filter(Boolean).join(' '), pic: prof.profile_pic || (await picEdge(psid, token)), unread: 0 };
    await db('conversations', { method: 'POST', prefer: 'resolution=ignore-duplicates', body: conv });
  }
  const now = new Date().toISOString();
  const mid = ev.message?.mid || null;
  const saved = await db('messages?on_conflict=mid', { method: 'POST', prefer: 'resolution=ignore-duplicates,return=representation', body: { page_id: pageId, psid, mid, text: shown, payload: payload ? { payload } : null } });
  // Facebook gửi lại đúng tin đã nhận (mid trùng): không đếm chưa đọc, không báo điện thoại, bot không trả lời lần hai.
  if (mid && Array.isArray(saved) && !saved.length) return;
  await db(`conversations?page_id=eq.${pageId}&psid=eq.${psid}`, { method: 'PATCH', body: { last_text: shown, last_at: now, last_customer_at: now, unread: (conv.unread || 0) + 1 } });
  later.push(pushNewMessage(pageId, psid, conv.name, shown, conv.pic).catch(e => log(pageId, 'error', { where: 'push', message: e.message })));

  if (noBot || !settings.bot_enabled) return;
  // Nhân viên vừa trả lời tay → bot im lặng; riêng nút bấm (menu, câu hỏi gợi ý, Bắt đầu, nút trả lời nhanh) là khách tự yêu cầu nên vẫn trả lời.
  // Trừ khi khách đang trả lời câu hỏi của bot (link / số lượng khi tự đặt đơn, câu hỏi kịch bản): khách bấm "Gặp nhân viên" rồi bấm
  // "Tự đặt đơn" thì bot đang tạm im, khách gõ link mà bot không nhận là kẹt. Nhân viên trả lời tay thì flow đã bị xoá nên vẫn im.
  if (!ev.postback && !ev.message?.quick_reply && !conv.flow?.ask && conv.bot_paused_until && new Date(conv.bot_paused_until) > new Date()) return;
  const ctx = { pageId, psid, token, name: conv.name };
  // Khách bấm nút "Gặp nhân viên" (menu, kịch bản, câu hỏi gợi ý): bot tạm im với khách này (số phút "tạm dừng" trong Cài đặt bot,
  // như khi nhân viên trả lời tay) để nhân viên nói chuyện; nút bấm khác vẫn chạy. Báo điện thoại để nhân viên vào trả lời.
  if (payload && /nhân viên/i.test(ev.postback?.title || text)) {
    await db(`conversations?page_id=eq.${pageId}&psid=eq.${psid}`, { method: 'PATCH', body: { bot_paused_until: new Date(Date.now() + (settings.pause_minutes ?? 30) * 60e3).toISOString(), flow: null } }).catch(() => {});
    await pushNewMessage(pageId, psid, conv.name, '🙋 Khách muốn gặp nhân viên', conv.pic).catch(() => {});
  }
  const who = { name: conv.name, first: (conv.name || '').split(' ').at(-1) };
  // 1) Nút bấm / Bắt đầu
  if (payload === 'GET_STARTED') {
    if (settings.welcome_flow_id) return runStep(ctx, settings.welcome_flow_id, null);
    // Chưa chọn kịch bản chào: gửi lời chào (thay {{user_first_name}} bằng tên khách) hoặc câu trả lời mặc định.
    const hi = fill(String(settings.greeting || settings.fallback_text || '').replace(/\{\{user_first_name\}\}/g, (conv.name || '').split(' ').at(-1) || '').replace(/\{\{user_full_name\}\}/g, conv.name || '').replace(/\{\{[a-z_]+\}\}/g, '').replace(/ {2,}/g, ' ').trim(), who);
    return hi ? send(ctx, { text: hi }) : null;
  }
  if (payload.startsWith('FLOW:')) {
    if (await one(`flows?id=eq.${payload.slice(5)}&select=id`)) return runStep(ctx, payload.slice(5), null);
    // Nút menu trỏ tới kịch bản đã xoá: gửi câu trả lời mặc định thay vì im lặng.
    return settings.fallback_text ? send(ctx, { text: fill(settings.fallback_text, who) }) : null;
  }
  if (payload.startsWith('ORDER:')) return orderAction(ctx, conv, payload.slice(6));
  // Mục menu trả lời chữ (vd "Gặp nhân viên"): kèm nút Tự đặt đơn để khách không phải chờ.
  if (payload.startsWith('REPLY:')) return send(ctx, { text: fill(payload.slice(6), who) || '…',
    quick_replies: [qr('🛒 Tự đặt đơn', 'ORDER:')] });
  if (payload.startsWith('STEP:')) { const [, fid, sid] = payload.split(':'); return runStep(ctx, fid, sid, conv.flow?.data || {}); }
  // 2) Đang chờ khách trả lời câu hỏi của kịch bản / đặt đơn (link, số lượng)
  const rules = await db(`rules?kind=eq.message&enabled=eq.true&select=*&order=created_at.asc`);
  const said = payload.startsWith('TEXT:') ? payload.slice(5) : text;
  if (conv.flow?.ask === 'order' && text) {
    // Đang chờ link / số lượng mà khách hỏi chuyện khác khớp từ khoá (vd "bảo hành", "stk"): thoát đặt đơn, trả lời theo từ khoá.
    const fits = LINK_RE.test(said) || (conv.flow.order?.link && parseQty(said) > 0);
    if (fits || !matchRule(rules.filter(r => r.keywords?.length), said, { pageId })) return orderInput(ctx, conv, said);
    await setFlow(ctx, null);
    conv.flow = null;
  }
  // Khách trả lời bằng ảnh (vd ảnh chụp đơn bị tụt ở kịch bản Bảo hành) cũng là câu trả lời, trừ câu hỏi số điện thoại và lúc đang tự đặt đơn (chờ link).
  const answer = text || (conv.flow?.ask && !['phone', 'order'].includes(conv.flow.ask) && ev.message?.attachments?.length ? shown : '');
  if (conv.flow?.ask && answer) {
    if (conv.flow.ask === 'phone' && !PHONE.test(text)) return send(ctx, { text: 'Số điện thoại chưa đúng, bạn nhập lại giúp shop nhé (VD: 0912345678).' });
    const data = { ...(conv.flow.data || {}), [conv.flow.ask]: conv.flow.ask === 'phone' ? text.match(PHONE)[0].replace(/[\s.-]/g, '') : answer.trim() };
    const flow = await one(`flows?id=eq.${conv.flow.flow_id}&select=*`);
    const step = flow?.steps?.find(s => s.id === conv.flow.step);
    // hops 1: bước "next" đã bị xoá thì kết thúc, không quay lại bước đầu ngay sau khi khách trả lời.
    return step?.next ? runStep(ctx, flow.id, step.next, data, 1) : setFlow(ctx, null);
  }
  // 3) Từ khoá
  const rule = matchRule(rules, said, { pageId });
  if (rule) {
    // Khách gõ nhiều câu liền nhau đều khớp từ khoá: chỉ trả lời câu đầu; cùng một câu trả lời không gửi lại trong 10 phút.
    // Bấm nút (menu, câu hỏi gợi ý, trả lời nhanh) là khách tự yêu cầu nên vẫn luôn trả lời.
    if (!payload && await keywordRecent(pageId, psid, rule.id)) return;
    await log(pageId, 'keyword', { psid, rid: rule.id, rule: rule.name || (rule.keywords || []).join(', '), text });
    await db('rpc/rule_hit', { method: 'POST', body: { rid: rule.id } }).catch(() => {});
    if (rule.flow_id) return runStep(ctx, rule.flow_id, null);
    if (rule.reply) await send(ctx, ruleMessage(rule, who));
    return sendImage(ctx, rule.image_url);
  }
  // Mục menu cũ do app Android lưu câu trả lời dưới dạng 'text': không khớp từ khoá nào → gửi đúng chữ đó.
  // Chỉ nút menu (postback) có chữ khác tên nút; câu hỏi gợi ý (tên = câu hỏi) và nút trả lời nhanh không được nhại lại.
  if (ev.postback && payload.startsWith('TEXT:') && said !== ev.postback.title && looksLikeAnswer(said)) return send(ctx, { text: fill(said, who) });
  // 4) Không khớp: câu trả lời mặc định, tối đa 1 lần / 12 giờ / khách.
  if (settings.fallback_text && said) {
    const recent = await one(`messages?page_id=eq.${pageId}&psid=eq.${psid}&by_bot=eq.true&created_at=gt.${new Date(Date.now() - 12 * 3600e3).toISOString()}&select=id&limit=1`);
    if (!recent) await send(ctx, { text: fill(settings.fallback_text, who) });
  }
}

// Chống trả lời dồn theo từ khoá: bot vừa trả lời từ khoá cho khách này trong KW_BURST, hoặc đã gửi đúng câu trả lời [rid]
// trong KW_SAME → true. Dựa vào Nhật ký 'keyword' (ghi trước khi gửi).
// shortcut: hai tin tới cùng lúc (cách nhau vài mili giây, hai lần gọi webhook song song) vẫn có thể cùng trả lời; cần khoá nguyên tử nếu còn gặp.
const KW_BURST = 20e3, KW_SAME = 10 * 60e3;
async function keywordRecent(pageId, psid, rid, now = Date.now()) {
  const rows = await db(`logs?page_id=eq.${pageId}&kind=eq.keyword&detail->>psid=eq.${encodeURIComponent(psid)}&created_at=gt.${new Date(now - KW_SAME).toISOString()}&select=created_at,detail&order=created_at.desc&limit=30`).catch(() => []);
  return (rows || []).some(r => now - Date.parse(r.created_at) < KW_BURST || String(r.detail?.rid ?? '') === String(rid));
}

// ── Bình luận ──────────────────────────────────────────────
// Lưu bình luận gốc của khách (logs kind=comment_in) để app Android thấy bình luận ở mọi bài, kể cả bài cũ ngoài 50 bài
// gần nhất mà app đọc thẳng từ Facebook. Sửa / ẩn / xoá trên Facebook thì cập nhật theo.
const COMMENT_ROW = cid => `logs?kind=eq.comment_in&detail->>id=eq.${encodeURIComponent(cid)}`;
async function storeComment(pageId, v) {
  const cid = String(v.comment_id || '');
  if (v.item !== 'comment' || !cid || String(v.from?.id || '') === pageId) return;
  const post = String(v.post_id || ''), parent = String(v.parent_id || post);
  if (parent !== post) return; // trả lời trong một bình luận: app chỉ liệt kê bình luận gốc
  if (v.verb === 'remove') return db(COMMENT_ROW(cid), { method: 'DELETE' });
  if (v.verb === 'add') {
    const at = Number(v.created_time) ? new Date(Number(v.created_time) * 1000).toISOString() : new Date().toISOString();
    if (await one(`${COMMENT_ROW(cid)}&select=id&limit=1`)) return; // Facebook gửi lại cùng sự kiện
    return db('logs', { method: 'POST', body: { page_id: pageId, kind: 'comment_in', detail: { id: cid, post, from_id: String(v.from?.id || ''), name: v.from?.name || '', text: v.message || '', at, hidden: false } } });
  }
  if (v.verb === 'edited' || v.verb === 'hide' || v.verb === 'unhide') {
    const row = await one(`${COMMENT_ROW(cid)}&select=id,detail&limit=1`);
    if (!row) return;
    const detail = { ...row.detail, ...(v.verb === 'edited' ? { text: v.message ?? row.detail.text } : { hidden: v.verb === 'hide' }) };
    return db(`logs?id=eq.${row.id}`, { method: 'PATCH', body: { detail } });
  }
}

// Khớp từ cấm không phân biệt hoa thường; từ chữ/số thì phải đứng riêng ("lừa" không khớp "lừaa"), cụm có ký tự khác thì khớp chuỗi con.
function hasBannedWord(text, words) {
  const t = String(text || '').normalize('NFC').toLowerCase();
  return words.some(w => {
    const k = String(w).normalize('NFC').trim().toLowerCase();
    if (!k) return false;
    if (!/^[\p{L}\p{N}\s]+$/u.test(k)) return t.includes(k);
    return new RegExp(`(^|[^\\p{L}\\p{N}])${k.replace(/\s+/g, '\\s+')}($|[^\\p{L}\\p{N}])`, 'u').test(t);
  });
}

// Từ cấm đọc lại tối đa mỗi phút một lần mỗi Page (Page đông bình luận không hỏi CSDL từng bình luận).
const wordsCache = new Map();
async function bannedWords(pageId) {
  const hit = wordsCache.get(pageId);
  if (hit && Date.now() - hit.at < 60e3) return hit.words;
  const row = await one(`app_config?key=eq.hidewords:${pageId}&select=value`).catch(() => undefined);
  if (row === undefined && hit) return hit.words; // CSDL lỗi: dùng danh sách cũ
  const words = String(row?.value || '').split('\n').filter(Boolean);
  wordsCache.set(pageId, { at: Date.now(), words });
  return words;
}

async function onComment(pageId, token, settings, v) {
  await storeComment(pageId, v).catch(e => log(pageId, 'error', { where: 'comment_store', message: e.message }));
  if (v.item !== 'comment' || !['add', 'edited'].includes(v.verb) || !v.comment_id || v.from?.id === pageId) return;
  const text = v.message || '', cid = v.comment_id, done = [];
  // Từ cấm do Văn đặt trong Cài đặt bot (app_config hidewords:<page>, mỗi dòng một từ).
  const words = await bannedWords(pageId);
  // Spam (link / từ cấm): ẩn rồi thôi, không thích và không để bot trả lời. Có SĐT vẫn là khách thật: ẩn nhưng vẫn trả lời.
  const spam = (settings.hide_link && LINK.test(text)) || hasBannedWord(text, words);
  if (spam || (settings.hide_phone && PHONE.test(text))) {
    await fb(`/${cid}`, token, { is_hidden: true }).then(() => done.push('ẩn')).catch(e => done.push('ẩn lỗi: ' + e.message));
  }
  if (spam) return log(pageId, 'comment', { post: v.post_id, name: v.from?.name, text, done });
  // Sửa bình luận (spam hay đăng câu thường rồi sửa thành link): chỉ xét ẩn, không thích / trả lời lại.
  if (v.verb === 'edited') return done.length ? log(pageId, 'comment', { post: v.post_id, name: v.from?.name, text, done }) : undefined;
  if (settings.like_comments) await fb(`/${cid}/likes`, token, {}).then(() => done.push('thích')).catch(() => {});
  if (settings.bot_enabled) {
    const rules = await db(`rules?kind=eq.comment&enabled=eq.true&or=(page_id.is.null,page_id.eq.${pageId})&select=*&order=created_at.asc`);
    const rule = matchRule(rules, text, { pageId, postId: v.post_id });
    // Mỗi người chỉ được bot trả lời 1 lần trên mỗi bài (khách bình luận nhiều lần không bị spam).
    const already = rule && await one(`logs?kind=eq.comment_reply&page_id=eq.${pageId}&detail->>post=eq.${v.post_id}&detail->>user=eq.${v.from?.id}&select=id&limit=1`);
    if (rule && !already) {
      await db('rpc/rule_hit', { method: 'POST', body: { rid: rule.id } }).catch(() => {});
      // Nhiều câu trả lời công khai (mỗi dòng một câu): chọn ngẫu nhiên, Facebook ít coi là spam hơn khi bot lặp y một câu.
      const variants = String(rule.public_reply || '').split('\n').map(x => x.trim()).filter(Boolean);
      const pub = noWarranty(variants[Math.floor(Math.random() * variants.length)]);
      if (pub) await fb(`/${cid}/comments`, token, { message: fill(pub, { name: v.from?.name, first: (v.from?.name || '').split(' ').at(-1) }) }).then(() => done.push('trả lời')).catch(e => done.push('trả lời lỗi: ' + e.message));
      // Nhắn riêng: Facebook cho 1 tin trong 7 ngày kể từ bình luận; khách trả lời thì mở khung 24 giờ bình thường.
      let msg = rule.reply ? ruleMessage(rule, { name: v.from?.name, first: (v.from?.name || '').split(' ').at(-1) }) : null;
      if (rule.flow_id) { const flow = await one(`flows?id=eq.${rule.flow_id}&select=*`); if (flow?.steps?.[0]) msg = stepMessage(flow, flow.steps[0], { name: v.from?.name }); }
      if (msg) msg = cleanMessage(msg);
      if (msg?.text) msg.text = msg.text.slice(0, 2000); // nhắn riêng bình luận chỉ được 1 tin
      if (msg) await fb(`/${pageId}/messages`, token, { recipient: { comment_id: cid }, message: { ...msg, metadata: BOT_TAG } }).then(() => done.push('nhắn riêng')).catch(e => done.push('nhắn riêng lỗi: ' + e.message));
      await log(pageId, 'comment_reply', { post: v.post_id, user: v.from?.id, name: v.from?.name, text, rule: rule.name });
    }
  }
  if (done.length) await log(pageId, 'comment', { post: v.post_id, name: v.from?.name, text, done });
}

// ── Điểm vào ───────────────────────────────────────────────
async function validSignature(raw, header) {
  const secret = env('FB_APP_SECRET');
  if (!secret || !header?.startsWith('sha256=')) return false;
  const key = await crypto.subtle.importKey('raw', new TextEncoder().encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const sig = [...new Uint8Array(await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(raw)))].map(b => b.toString(16).padStart(2, '0')).join('');
  const want = header.slice(7);
  return sig.length === want.length && [...sig].reduce((d, c, i) => d | (c.charCodeAt(0) ^ want.charCodeAt(i)), 0) === 0;
}
// Token lưu tạm 10 phút: kết nối lại Page (token mới) có hiệu lực ngay sau đó, không phải chờ hàm khởi động lại.
const tokenCache = new Map(), TOKEN_TTL = 10 * 60e3;
async function pageContext(pageId) {
  const hit = tokenCache.get(pageId);
  if (!hit || Date.now() - hit.at > TOKEN_TTL) tokenCache.set(pageId, { token: (await one(`page_tokens?page_id=eq.${pageId}&select=token`))?.token || '', at: Date.now() });
  const settings = (await one(`page_settings?page_id=eq.${pageId}&select=*`)) || { bot_enabled: false };
  return { token: tokenCache.get(pageId).token, settings };
}
// Token hết hạn / bị thu hồi (190): bỏ bản tạm để lần sau đọc lại token mới từ CSDL.
const dropTokenOn = pageId => e => { if (Number(e?.code) === 190) tokenCache.delete(String(pageId)); throw e; };
const standbyWarned = new Set();
// App gửi kịch bản cho 1 khách từ màn hội thoại (fb-admin run_flow ký bằng FB_APP_SECRET, đã kiểm tra quyền Page).
async function runFlowFor({ pageId, psid, flowId, stepId }) {
  if (!/^\d+$/.test(String(pageId)) || !/^\d+$/.test(String(psid))) return;
  const { token } = await pageContext(String(pageId));
  if (!token) return;
  if (!(await one(`flows?id=eq.${flowId}&select=id`))) throw new Error('Kịch bản không còn tồn tại.');
  const conv = await one(`conversations?page_id=eq.${pageId}&psid=eq.${psid}&select=name`);
  // Hội thoại đang do app khác giữ (vd AI của Meta): xin quyền trước, không được thì lỗi gửi tin báo về app.
  await fb(`/${pageId}/take_thread_control`, token, { recipient: { id: String(psid) }, metadata: BOT_TAG }).catch(() => {});
  // stepId: gửi một block con của kịch bản (app chọn); không có thì chạy từ bước đầu.
  return runStep({ pageId: String(pageId), psid: String(psid), token, name: conv?.name }, String(flowId), stepId ? String(stepId) : null);
}
async function handle(body) {
  if (body.object === 'run_flow') return runFlowFor(body);
  if (body.object !== 'page') return;
  const later = [];
  try { await handleEntries(body, later); } finally { await Promise.all(later); }
}
async function handleEntries(body, later) {
  for (const entry of body.entry || []) {
    const { token, settings } = await pageContext(String(entry.id));
    if (!token) { await log(entry.id, 'error', { message: 'Page chưa kết nối với máy chủ (thiếu token).' }); continue; }
    for (const ev of entry.messaging || []) await onMessaging(String(entry.id), token, settings, ev, false, later).catch(dropTokenOn(entry.id)).catch(e => log(entry.id, 'error', { where: 'message', message: e.message }));
    // App không phải ứng dụng nhận tin mặc định → Facebook chỉ gửi bản "standby". Thử lấy quyền hội thoại (Facebook cho phép khi
    // hội thoại đang rảnh); được thì xử lý như tin thường, không được thì ghi Nhật ký một lần.
    // Hội thoại đang do app khác giữ (vd AI của Meta trả lời): vẫn lưu tin + báo điện thoại; bot bật thì thử lấy quyền để tự trả lời.
    for (const ev of entry.standby || []) {
      if (ev.message?.is_echo) {
        // Câu trả lời của app kia (AI của Meta): lưu để app/trang web thấy, không làm bot im lặng.
        const psid = String(ev.recipient?.id || ''); if (!psid) continue;
        const said = echoText(ev.message);
        await db('messages', { method: 'POST', prefer: 'resolution=ignore-duplicates', body: { page_id: entry.id, psid, from_page: true, mid: ev.message.mid, text: said } }).catch(() => {});
        await db(`conversations?page_id=eq.${entry.id}&psid=eq.${psid}`, { method: 'PATCH', body: { last_text: said, last_at: new Date().toISOString() } }).catch(() => {});
        continue;
      }
      // Đã xem / đã nhận vẫn tới qua standby khi AI của Meta giữ hội thoại: lưu mốc như thường.
      if (ev.read || ev.delivery) { await onMessaging(String(entry.id), token, settings, ev, true).catch(() => {}); continue; }
      if (!(ev.message || ev.postback) || !ev.sender?.id) continue;
      const took = settings.bot_enabled && await fb(`/${entry.id}/take_thread_control`, token, { recipient: { id: ev.sender.id }, metadata: BOT_TAG }).then(() => true, () => false);
      await onMessaging(String(entry.id), token, settings, ev, !took, later).catch(dropTokenOn(entry.id)).catch(e => log(entry.id, 'error', { where: 'message', message: e.message }));
      if (!took && settings.bot_enabled && !standbyWarned.has(String(entry.id))) {
        standbyWarned.add(String(entry.id));
        await log(entry.id, 'error', { where: 'standby', message: 'Hội thoại đang do ứng dụng khác (vd AI của Meta) giữ nên bot không trả lời; tin vẫn được lưu và báo điện thoại. Muốn bot trả lời: đặt VNPAGE làm ứng dụng nhận tin mặc định ở facebook.com/settings?tab=msgr_conversation_routing.' });
      }
    }
    for (const ch of entry.changes || []) if (ch.field === 'feed' && isNewPagePost(String(entry.id), ch.value || {})) later.push(pushNewPost(String(entry.id), String(ch.value.post_id)).catch(e => log(entry.id, 'error', { where: 'push', message: e.message })));
    for (const ch of entry.changes || []) if (ch.field === 'feed') await onComment(String(entry.id), token, settings, ch.value || {}).catch(dropTokenOn(entry.id)).catch(e => log(entry.id, 'error', { where: 'comment', message: e.message }));
  }
}
async function serve(req) {
  const url = new URL(req.url);
  if (req.method === 'GET') {
    return url.searchParams.get('hub.mode') === 'subscribe' && url.searchParams.get('hub.verify_token') === VERIFY_TOKEN
      ? new Response(url.searchParams.get('hub.challenge') || '') : new Response('forbidden', { status: 403 });
  }
  const raw = await req.text();
  if (!await validSignature(raw, req.headers.get('x-hub-signature-256'))) return new Response('bad signature', { status: 401 });
  // App gửi kịch bản: chạy xong mới trả lời để app biết gửi được hay không (Facebook từ chối thì báo lỗi, không báo "đã gửi").
  if (raw.includes('"object":"run_flow"')) {
    try { await handle(JSON.parse(raw)); return new Response(JSON.stringify({ ok: true }), { headers: { 'content-type': 'application/json' } }); }
    catch (e) { return new Response(JSON.stringify({ ok: false, error: e.message }), { headers: { 'content-type': 'application/json' } }); }
  }
  // Trả lời Facebook ngay (giới hạn vài giây), xử lý tiếp ở nền.
  const work = handle(JSON.parse(raw)).catch(e => log(null, 'error', { message: e.message }));
  if (globalThis.EdgeRuntime?.waitUntil) globalThis.EdgeRuntime.waitUntil(work); else await work;
  return new Response('ok');
}
if (globalThis.Deno) Deno.serve(serve);
if (typeof module !== 'undefined') module.exports = { echoText, noWarranty, cleanMessage, serve, handle, isNewPagePost, keywordRecent, hasBannedWord, shownText, pushNewMessage, matchRule, ruleMessage, linkOf, sharedLink, stepMessage, cardsMessage, fill, orderMenu, linePrice, parseQty, quoteTextOf, splitTier, wantsPayQr, openQuoteOf, accQrOf, looksLikeAnswer, validSignature, VERIFY_TOKEN };
