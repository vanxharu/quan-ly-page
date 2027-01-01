// Tạo bài + ảnh bằng tài khoản ChatGPT đăng nhập ngay trong app (không cần khoá API).
// Mở chatgpt.com trong WebView (phiên đăng nhập được giữ như trình duyệt), dán lời nhắc, gửi, chờ ChatGPT viết xong rồi đọc chữ / tải ảnh.
// Cách làm giống bản PC (desktop/gpt-ask.js): cùng bộ chọn ô soạn, nút Gửi, tin trả lời và mã đánh dấu đầu/cuối câu trả lời.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'api.dart' show friendlyError;
import 'gpt.dart';
import 'gptaccounts.dart';
import 'theme.dart';

const chatgptUrl = 'https://chatgpt.com/?temporary-chat=true'; // chỉ viết bài: chat tạm thời (không lưu lịch sử)
const chatgptImageUrl = 'https://chatgpt.com/'; // có tạo ảnh: chat tạm thời không có công cụ tạo ảnh, phải dùng chat thường
const qwenUrl = 'https://chat.qwen.ai/';

/// Hỏi Qwen Chat ngay trong trang chat.qwen.ai (cùng phiên, cùng cookie): tạo đoạn chat, gửi lời nhắc, đọc luồng trả lời.
/// Không bấm giao diện như ChatGPT: gọi đúng các địa chỉ mà chính trang Qwen gọi, nên đổi giao diện không làm hỏng.
/// Chưa đăng nhập thì dùng chế độ khách của Qwen. kind: 't2t' viết chữ, 't2i' vẽ ảnh.
/// Trả về { text } hoặc { image: data URL JPEG ≤ ~600KB } hoặc { url } (không tải được ảnh trong trang: app tự tải).
/// Mỗi bước ghi một dòng vào window.__qlpQ.log: app đọc dần để hiện bước đang làm và đưa vào "Chép chẩn đoán".
/// Mọi lần gọi mạng đều có hạn chờ ([wait] ms), luồng trả lời im quá [idle] ms thì dừng: không bao giờ đứng im mãi.
const qwenRun = r'''(async (prompt, kind, { wait = 45000, idle = kind === 't2i' ? 180000 : 90000, tick = 8000 } = {}) => {
  const Q = window.__qlpQ || (window.__qlpQ = { log: [] }), t0 = Date.now();
  const note = s => { if (Q.log.length < 400) Q.log.push(((Date.now() - t0) / 1000).toFixed(1) + 's ' + String(s).replace(/\s+/g, ' ').slice(0, 220)); }; // không cắt bớt: app đọc theo số thứ tự dòng
  note('bắt đầu ' + kind + ', lời nhắc ' + prompt.length + ' chữ');
  if (location.hostname !== 'chat.qwen.ai') throw Error('Trang Qwen chưa mở xong');
  const id = () => crypto.randomUUID ? crypto.randomUUID() : '10000000-1000-4000-8000-100000000000'.replace(/[018]/g, c => (c ^ crypto.getRandomValues(new Uint8Array(1))[0] & 15 >> c / 4).toString(16)), // WebView cũ chưa có randomUUID
    now = Math.floor(Date.now() / 1000);
  const token = localStorage.getItem('token') || '', mode = token ? 'normal' : 'guest';
  // Giống đầu yêu cầu của chính trang Qwen (bản web 0.3.x, tháng 12/2026): thiếu version / timezone có thể bị từ chối.
  const head = extra => { const h = { 'content-type': 'application/json', accept: 'application/json', source: 'web', version: '0.3.19',
      timezone: new Date().toString().replace(/[^\x20-\x7E]/g, '').replace(/\s+/g, ' ').trim(), 'x-request-id': id(), ...extra };
    if (token) h.authorization = 'Bearer ' + token;
    try { const fm = window.__baxia__ && window.__baxia__.getFYModule; // mã chống bot của trang Qwen
      if (fm) { h['bx-ua'] = String(fm.getFYToken()); h['bx-umidtoken'] = String(fm.getUidToken()); if (fm.fyObj && fm.fyObj.ver) h['bx-v'] = String(fm.fyObj.ver); } } catch (_) {}
    return h; };
  const why = j => { const w = j && typeof j === 'object' ? (j.data && (j.data.details || j.data.message || j.data.code)) || (j.error && (j.error.message || j.error)) || j.message || j.msg || j.detail || j.code : '';
    return w && typeof w === 'object' ? JSON.stringify(w) : w; }; // lỗi dạng object: không hiện "[object Object]"
  const fail = (status, j, t) => { t = String(t || '');
    // Trang chống bot của Alibaba (kéo thanh trượt / xác minh): người dùng tự làm trên trang Qwen hiện bên dưới.
    if (/punish|x5sec|captcha|FAIL_SYS_USER_VALIDATE|RGV587|滑块|验证码/i.test(t + JSON.stringify(j || ''))) throw Error('Qwen đang chặn tạm vì nghi là máy tự động. Làm xác minh trên trang Qwen bên dưới nếu có, không thì đợi ít phút rồi bấm Thử lại (bấm liên tục dễ bị chặn lâu hơn).');
    const m = String(why(j) || (/^\s*</.test(t) ? '' : t) || 'HTTP ' + status).replace(/\s+/g, ' ').slice(0, 300); // trang lỗi HTML: chỉ báo mã lỗi
    throw Error((status === 401 || /log ?in|sign ?in|unauthori|登录|登入/i.test(m) ? 'QWEN_LOGIN ' : 'Qwen báo lỗi: ') + m); };
  const json = t => { try { return JSON.parse(t); } catch (_) { return null; } };
  const within = (p, ms, what) => { let t; return Promise.race([p, new Promise((_, no) => t = setTimeout(() => no(Error('Qwen không phản hồi sau ' + Math.round(ms / 1000) + ' giây (' + what + ')')), ms))]).finally(() => clearTimeout(t)); };
  // fetch có hạn chờ; hết hạn thì huỷ hẳn yêu cầu. r.stop() huỷ luồng đang đọc.
  const call = async (url, opt, what, ms = wait, quiet = false) => { const ac = new AbortController();
    try { const r = await within(fetch(url, { credentials: 'include', ...opt, signal: ac.signal }), ms, what); r.stop = () => ac.abort(); if (!quiet) note(what + ': HTTP ' + r.status + ' ' + (r.headers.get('content-type') || '')); return r; }
    catch (e) { ac.abort(); note(what + ' lỗi: ' + (e && e.message || e)); throw /Qwen không phản hồi/.test(e && e.message) ? e : Error('Lỗi mạng khi gọi Qwen (' + what + '): ' + (e && e.message || e)); } };
  const body = (r, what) => within(r.text(), wait, what);
  let model = '';
  note('chế độ ' + mode + ', mã chống bot ' + (window.__baxia__ && window.__baxia__.getFYModule ? 'có' : 'không có'));
  try { const l = (json(await body(await call('/api/models', { headers: head() }, 'danh sách model', 20000), 'danh sách model')) || {}).data || [];
    // Ưu tiên model ghi rõ làm được việc này (vẽ ảnh / viết chữ); không ghi thì lấy model đầu danh sách (model chính của Qwen).
    const can = m => JSON.stringify(((m.info || {}).meta || {}).chat_type || []).includes(kind);
    model = (l.find(can) || l[0] || {}).id || ''; note(l.length + ' model, chọn ' + model); } catch (_) {}
  model = model || 'qwen3.7-plus';
  let r = await call('/api/v2/chats/new', { method: 'POST', headers: head(),
    body: JSON.stringify({ chatId: '', title: 'Quản lý Page', models: [model], chat_mode: mode, chat_type: kind, timestamp: Date.now(), project_id: '' }) }, 'tạo đoạn chat');
  let t = await body(r, 'tạo đoạn chat'), j = json(t);
  const chat = j && j.data && j.data.id;
  if (!r.ok || !chat) { note('tạo đoạn chat không được: ' + t.slice(0, 200)); fail(r.status, j, t); }
  const drop = () => fetch('/api/v2/chats/' + chat, { method: 'DELETE', headers: head(), credentials: 'include' }).catch(() => {}); // không để lại trong lịch sử Qwen
  const msg = { fid: id(), parentId: null, childrenIds: [id()], role: 'user', content: prompt, user_action: 'chat', files: [], timestamp: now, models: [model], chat_type: kind,
    feature_config: { thinking_enabled: false, output_schema: 'phase', auto_thinking: false, thinking_mode: 'Disabled' }, extra: { meta: { subChatType: kind } }, sub_chat_type: kind, parent_id: null };
  const send = size => call('/api/v2/chat/completions?chat_id=' + chat, { method: 'POST', headers: head({ accept: 'text/event-stream' }),
    body: JSON.stringify({ stream: true, version: '2.1', incremental_output: true, chat_id: chat, chat_mode: mode, model, parent_id: null, messages: [{ ...msg, ...(size ? { size } : {}) }], timestamp: now, ...(size ? { size } : {}) }) }, 'gửi lời nhắc' + (size ? ' (khổ ' + size + ')' : ''), 90000); // khổ ảnh: Qwen đọc ở cả tin nhắn lẫn ngoài cùng
  r = await send(kind === 't2i' ? '4:3' : ''); // 4:3 gần khổ 5:4 của ảnh bài đăng nhất
  // Trả JSON thay cho luồng = báo lỗi (hết lượt, cần đăng nhập…). Lỗi vì khổ ảnh thì gửi lại không kèm khổ.
  const bad = async () => { if (r.ok && r.body && !/json/.test(r.headers.get('content-type') || '')) return null; const t = await body(r, 'đọc trả lời'); note('trả lời không phải luồng: ' + t.slice(0, 200)); return { t, j: json(t) }; };
  let b = await bad();
  if (b && kind === 't2i' && /size|ratio/i.test(b.t)) { r = await send(''); b = await bad(); }
  if (b && !(b.j && b.j.choices)) fail(r.status, b.j, b.t);
  const rd = b ? null : r.body.getReader(), dec = new TextDecoder();
  let buf = '', text = '', img = '', err = '', n = 0, was = '', bytes = 0, task = '', polls = 0;
  // Địa chỉ ảnh Qwen vẽ (…/t2i/…png?key=…), tìm trong chữ bất kỳ (sự kiện, đoạn chat, trạng thái việc vẽ).
  const look = t => { const u = String(t).replace(/\\u0026/g, '&').match(/https:\/\/[^"'\s\\)\]]+\/t2i\/[^"'\s\\)\]]+/); return u ? u[0] : ''; };
  const taskOf = t => { const m = String(t).match(/"task_?id"\s*:\s*"([\w-]{6,})"/i); return m ? m[1] : ''; };
  // Luồng im mà ảnh vẫn có thể đang vẽ (Qwen làm ngầm): cứ vài giây hỏi đoạn chat / việc vẽ xem ảnh xong chưa.
  const poll = async () => { polls++;
    try { const t = await body(await call('/api/v2/chats/' + chat, { headers: head() }, 'xem đoạn chat', 15000, polls > 1), 'xem đoạn chat'), u = look(t);
      if (polls === 1 || u) note('xem đoạn chat lần ' + polls + ': ' + (u ? 'có ảnh' : t.slice(0, 160)));
      if (u) return u;
      if (!task && (task = taskOf(t))) note('có mã việc vẽ ' + task);
      if (task) { const tt = await body(await call('/api/v1/tasks/status/' + task, { headers: head() }, 'trạng thái việc vẽ', 15000, polls > 2), 'trạng thái việc vẽ'), u2 = look(tt);
        if (polls <= 2 || u2) note('trạng thái việc vẽ: ' + (u2 ? 'có ảnh' : tt.slice(0, 160)));
        if (u2) return u2; }
    } catch (_) {} // lỗi đã ghi trong nhật ký; lần sau hỏi lại
    return ''; };
  const eat = line => { const raw = line.replace(/^data:\s*/, '').trim(), e = json(raw); if (!e) { if (raw && n < 3) note('dòng lạ: ' + raw.slice(0, 120)); return; }
    n++;
    if (kind === 't2i') { if (!task && (task = taskOf(raw))) note('có mã việc vẽ ' + task); if (!img && look(raw)) img = look(raw); }
    if (e.error || e.success === false) { err = String(why(e) || 'lỗi không rõ'); note('sự kiện #' + n + ' báo lỗi: ' + raw.slice(0, 200)); return; }
    const c = e.choices && e.choices[0], d = c && (c.delta || c.message);
    // Ghi sự kiện đầu, mỗi lần đổi giai đoạn và lúc xong, không ghi từng mẩu chữ.
    const tag = d ? (d.phase || '-') + '/' + (d.status || '-') : Object.keys(e).join(',');
    if (n <= 2 || tag !== was || (d && d.status === 'finished')) note('sự kiện #' + n + ' ' + tag + (d && d.phase === 'image_gen' || n <= 2 ? ': ' + raw.slice(0, 160) : ''));
    was = tag; if (!d) return;
    if (d.phase === 'image_gen') { const u = String(d.content || '').match(/https:\/\/[^\s)"'\]]+/); if (!img && u) img = u[0]; }
    else if (!d.phase || d.phase === 'answer') text += d.content || ''; };
  for (let pending = null, at = Date.now(); !b;) {
    pending = pending || rd.read();
    let tm; const x = await Promise.race([pending, new Promise(ok => tm = setTimeout(() => ok(null), kind === 't2i' ? tick : idle))]).finally(() => clearTimeout(tm));
    if (!x) { // chưa có dữ liệu mới
      if (kind === 't2i' && (img = await poll())) { r.stop(); note('lấy ảnh từ đoạn chat (luồng im)'); break; }
      if (Date.now() - at >= idle) { r.stop(); const e = Error('Qwen không phản hồi sau ' + Math.round(idle / 1000) + ' giây (đang chờ ' + (kind === 't2i' ? 'ảnh' : 'chữ') + ', đã nhận ' + n + ' sự kiện)'); note(e.message); throw e; }
      continue;
    }
    pending = null; at = Date.now();
    if (x.done) break; bytes += x.value.length; buf += dec.decode(x.value, { stream: true }); const lines = buf.split('\n'); buf = lines.pop(); lines.forEach(eat); }
  if (b) eat(b.t); else eat(buf);
  note('xong luồng: ' + n + ' sự kiện, ' + bytes + ' byte, ' + text.length + ' chữ' + (img ? ', có ảnh' : ', không có ảnh'));
  // Luồng đóng mà ảnh chưa có (Qwen vẽ ngầm, có khi kèm mã việc vẽ): hỏi tiếp tới hết hạn chờ. Qwen đã trả lời bằng chữ (từ chối…) thì thôi.
  for (const end = Date.now() + idle; kind === 't2i' && !img && !err && (task || !text.trim()) && Date.now() < end;) { await new Promise(ok => setTimeout(ok, tick)); if ((img = await poll())) note('lấy ảnh từ đoạn chat (sau khi luồng đóng)'); }
  if (kind !== 't2i') { drop(); if (text.trim()) return { text }; fail(200, null, err || 'Qwen không trả về bài viết'); }
  if (!img) { drop(); fail(200, null, err || text.trim() || 'Qwen không trả về ảnh'); }
  try { // tải ảnh ngay trong trang rồi nén JPEG như ảnh ChatGPT; không được (chặn CORS) thì đưa địa chỉ cho app tự tải
    const res = await call(img, { credentials: 'omit' }, 'tải ảnh trong trang', 30000); if (!res.ok) throw Error('HTTP ' + res.status);
    const bmp = await createImageBitmap(await within(res.blob(), 30000, 'tải ảnh trong trang')), k = Math.min(1, 1350 / Math.max(bmp.width, bmp.height));
    const c = document.createElement('canvas'); c.width = Math.max(1, Math.round(bmp.width * k)); c.height = Math.max(1, Math.round(bmp.height * k));
    c.getContext('2d').drawImage(bmp, 0, 0, c.width, c.height);
    let d = ''; for (const q of [.9, .84, .78, .7, .6]) { d = c.toDataURL('image/jpeg', q); if (d.length <= 600000) break; }
    drop(); note('đã nén ảnh ' + c.width + 'x' + c.height + ', ' + d.length + ' chữ'); return { image: d };
  } catch (e) { note('không tải được ảnh trong trang (' + (e && e.message || e) + '), app tự tải'); return { url: img }; } // chưa xoá đoạn chat: xoá có thể làm hỏng địa chỉ ảnh trước khi app tải
})''';

/// Trình duyệt Chrome Android thường (bỏ dấu "; wv" của WebView) để trang đăng nhập không chặn.
const _ua = 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

const _editor =
    '''[...document.querySelectorAll('#prompt-textarea,[data-testid="prompt-textarea"],div[contenteditable="true"].ProseMirror,textarea#mobile-composer-prompt,form textarea')].find(e => { const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0; })''';
/// Nút Gửi của ô soạn. ChatGPT dùng CHUNG một nút (#composer-submit-button) cho Gửi / Dừng / Giọng nói, chỉ đổi data-testid và nhãn:
/// phải loại nút Dừng, bấm nhầm là cắt ngang bài đang viết mà lệnh mới không được gửi.
const _send =
    '''(() => { const e = $_editor; if (!e) return null; let box = e.closest('form');
      for (let p = e.parentElement, i = 0; !box && p && i < 8; p = p.parentElement, i++) if (p.querySelector('button')) box = p;
      const name = b => (b.getAttribute('aria-label') || '') + ' ' + (b.dataset.testid || '');
      const ok = b => { const r = b.getBoundingClientRect(); return r.width > 0 && r.height > 0 && !/stop|dừng|ngừng|voice|speech|dictat|giọng|đọc chính tả/i.test(name(b)); };
      const pick = (root, sel) => root ? [...root.querySelectorAll(sel)].find(ok) : null;
      const known = '[data-testid="send-button"],[data-testid="fruitjuice-send-button"],#composer-submit-button,button[aria-label="Send prompt"],button[aria-label="Send message"],button[aria-label="Gửi lời nhắc"],button[aria-label="Gửi tin nhắn"]';
      return pick(box, known) || pick(document, known) || [...(box ? box.querySelectorAll('button') : [])].find(b => ok(b) && /^(send|gửi)/i.test((b.getAttribute('aria-label') || '').trim())) || pick(box, 'button[type=submit]') || null; })()''';

/// Nút Gửi bấm được chưa (ChatGPT có lúc chỉ đặt aria-disabled).
const _canSend = '''(b => !!b && !b.disabled && b.getAttribute('aria-disabled') !== 'true')''';

/// So ô soạn với lời nhắc, nới lỏng: bỏ khoảng trắng / ký tự ẩn, chuẩn hoá Unicode (NFC); ô soạn điện thoại có thể thêm bớt xuống dòng,
/// khoảng trắng. Không khớp nếu ô soạn có mã GHn KHÁC (bản nháp cũ của lần trước).
const _same =
    r'''((has, want, why, tok) => { const n = s => String(s || '').normalize('NFC').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ''), h = n(has), w = n(want);
  const wc = w.match(/gh\d{3,}/g) || [], codes = (h.match(/gh\d{3,}/g) || []).every(c => wc.includes(c)), ratio = w.length ? h.length / w.length : 0;
  const head = h.includes(w.slice(0, 20)), tail = h.includes(w.slice(-20));
  if (why) return 'dài ' + h.length + '/' + w.length + ' mã ' + codes + ' (ô ' + (h.match(/gh\d{3,}/g) || []).join(',') + ' / cần ' + wc.join(',') + ') đầu ' + head + ' cuối ' + tail;
  if (h === w) return true; if (!h) return false;
  // Có mã riêng của lần này (tok): ô soạn có mã đó, không có mã khác, đủ dài là đúng lời nhắc.
  if (tok && codes && h.includes(String(tok).toLowerCase()) && ratio >= 0.8 && ratio <= 1.25) return true;
  return codes && ratio >= 0.8 && ratio <= 1.25 && head && tail; })''';

/// Ghi [want] vào ô soạn, THAY toàn bộ chữ cũ (ChatGPT giữ bản nháp lời nhắc lần trước trong ô soạn).
/// WebView điện thoại có thể bỏ qua chọn hết + insertText, và ProseMirror khôi phục lại khi ghi thẳng innerHTML:
/// thử lần lượt (1) qua chính ProseMirror (view.dispatch), (2) chọn hết + xoá + insertText, (3) ghi thẳng. Trả về đã thay được chưa.
const _setEditor = r'''((e, want, ok) => {
  if (e.tagName === 'TEXTAREA') { Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set.call(e, want); e.dispatchEvent(new Event('input', { bubbles: true })); return ok(); }
  e.focus();
  try {
    const view = (e.pmViewDesc && e.pmViewDesc.view) || (e.editor && e.editor.view) || (e.cmView && e.cmView.view);
    if (view && view.state && view.dispatch) { const st = view.state; view.dispatch(want ? st.tr.insertText(want, 0, st.doc.content.size) : st.tr.delete(0, st.doc.content.size)); if (ok()) return true; }
  } catch (_) {}
  const all = () => { const r = document.createRange(); r.selectNodeContents(e); const sel = getSelection(); sel.removeAllRanges(); sel.addRange(r); };
  try { all(); document.execCommand('delete', false); if (want) { all(); document.execCommand('insertText', false, want); } if (ok()) return true; } catch (_) {}
  try { all(); e.dispatchEvent(new InputEvent('beforeinput', { inputType: 'deleteContentBackward', bubbles: true, cancelable: true })); } catch (_) {}
  e.innerHTML = want ? want.split('\n').map(l => '<p>' + (l.replace(/&/g, '&amp;').replace(/</g, '&lt;') || '<br>') + '</p>').join('') : '<p><br></p>';
  e.dispatchEvent(new InputEvent('input', { bubbles: true }));
  return ok(); })''';

const _assist = '''[...document.querySelectorAll('[data-message-author-role="assistant"],li[data-message-role="assistant"]')]''';
const _users = '''document.querySelectorAll('[data-message-author-role="user"],li[data-message-role="user"]').length''';
const _stop =
    '''document.querySelector('[data-testid="stop-button"],button[aria-label="Stop streaming"],button[aria-label="Stop generating"],button[aria-label="Dừng phát trực tuyến"],button[aria-label="Dừng tạo"]')''';
const _err = '''(document.querySelector('[class*="text-token-text-error"],[data-testid="error-message"]')?.innerText || '').slice(0, 200)''';

/// Tài khoản ChatGPT đã đăng nhập trong app (email/tên), lưu để hiện trong Cài đặt; '' = chưa đăng nhập.
Future<String> savedGptAccount() async => (await SharedPreferences.getInstance()).getString('gptAccount') ?? '';
Future<void> saveGptAccount(String a) async => (await SharedPreferences.getInstance()).setString('gptAccount', a);

/// Số lần đọc trang liền nhau (mỗi lần ~1 giây) không thấy gì mới thì coi là ChatGPT đứng. Còn nút Dừng (ChatGPT báo đang viết) thì chờ lâu hơn.
/// Đếm lần đọc chứ không đếm giờ: máy ngủ rồi mở lại không bị tính là đứng.
const gptIdleReads = 45, gptBusyIdleReads = 130;

/// Không gửi được lời nhắc, hoặc gửi rồi mà ChatGPT đứng im: màn ChatGPT tự mở lại trang và gửi lại một lần.
class GptSendFailed implements Exception {
  final String message;
  GptSendFailed(this.message);
  @override
  String toString() => message;
}

class LoginNeeded implements Exception {
  @override
  String toString() => 'Chưa đăng nhập ChatGPT';
}

/// Lấy câu trả lời giữa mã đầu [a] và mã cuối [b] (lần cuối xuất hiện), không có thì trả "".
/// Qwen hay trả lời kèm Markdown (**đậm**, # tiêu đề) dù lời nhắc đã dặn không dùng: Facebook hiện nguyên dấu, nên bỏ đi.
/// Hashtag (#ChữLiền) giữ nguyên: chỉ bỏ # đứng đầu dòng và có khoảng trắng theo sau.
String qwenClean(String s) => s.replaceAll('**', '').replaceAll('__', '').replaceAll(RegExp(r'^[ \t]*#{1,6}[ \t]+', multiLine: true), '').trim();

String between(String page, String a, String b) {
  final ia = page.lastIndexOf(a), ib = page.lastIndexOf(b);
  return ia >= 0 && ib > ia ? page.substring(ia + a.length, ib).trim() : '';
}

/// Bỏ mã đánh dấu còn sót và khối ``` khỏi bài ChatGPT trả về.
String cleanWebAnswer(String s) => cleanPostText(
  s
      .replaceAll(RegExp(r'[^\s\w]{0,3}[ \t]*/?[ \t]*GH\d+(?!\d)[ \t]*[^\s\w]{0,3}'), '')
      .replaceFirst(RegExp(r'^\s*(ChatGPT( đã)? nói|ChatGPT said)\s*:?\s*', caseSensitive: false), ''),
);

/// Mã đánh dấu số [n], viết bằng ngoặc bất kỳ (⟦⟧, [[ ]], 【】, 〚〛…): mã đầu "GHn", mã cuối "/GHn".
RegExp markOpen(int n) => RegExp('[^\\s\\w/]{0,3}[ \\t]*(?<!/[ \\t]{0,2})GH$n(?!\\d)[ \\t]*[^\\s\\w]{0,3}');
RegExp markClose(int n) => RegExp('[^\\s\\w]{0,3}[ \\t]*/[ \\t]*GH$n(?!\\d)[ \\t]*[^\\s\\w]{0,3}');

/// Bài đọc được có phải bài thật không: đủ dài và không lẫn chữ của lời nhắc (chặn gửi bài rỗng đi tạo ảnh).
bool looksLikePost(String t) => t.trim().length >= 40 && !t.contains(markerPhrase) && !t.contains('QUAN TRỌNG: dòng đầu tiên');

/// Đọc câu trả lời trong khối tin trả lời (đã chắc không chứa lời nhắc): từ mã đầu (nếu có) tới mã cuối cuối cùng.
String answerFromBlock(String block, int n) {
  final end = markClose(n).allMatches(block).lastOrNull;
  if (end == null) return '';
  final start = markOpen(n).allMatches(block).where((m) => m.end <= end.start).lastOrNull;
  return block.substring(start?.end ?? 0, end.start).trim();
}

/// Câu trong lời nhắc của app đứng ngay trước mã cuối: dùng để biết đâu là mã trong lời nhắc, đâu là mã trong câu trả lời.
const markerPhrase = 'dòng cuối cùng phải đúng là';

/// Đọc câu trả lời từ chữ của cả trang theo mã đánh dấu số [n] (không phụ thuộc giao diện ChatGPT).
/// Lời nhắc của app (có thể hiện nhiều lần trên trang) chứa mã đầu và mã cuối; chỉ tính mã cuối nằm SAU lần cuối lời nhắc xuất hiện.
/// ChatGPT có thể viết mã bằng ngoặc khác (⟦⟧, [[ ]], 【】). Chưa có mã cuối của câu trả lời (đang viết) → ''.
String answerFromPage(String page, int n) {
  final open = markOpen(n), close = markClose(n);
  final phrases = RegExp(RegExp.escape(markerPhrase)).allMatches(page).map((m) => m.start).toList();
  // Thử từng mã cuối từ dưới lên (trang có thể có bản sao lời nhắc nằm sau câu trả lời).
  for (final end in close.allMatches(page).toList().reversed) {
    final phrase = phrases.where((p) => p < end.start).lastOrNull;
    // Mã cuối ngay sau câu markerPhrase là mã trong lời nhắc, không phải câu trả lời.
    final promptClose = phrase == null ? null : close.allMatches(page, phrase).firstOrNull;
    if (promptClose != null && promptClose.start == end.start) continue;
    final promptEnd = promptClose?.end ?? 0;
    final start = open.allMatches(page).where((m) => m.start >= promptEnd && m.end <= end.start).lastOrNull;
    // Không thấy lời nhắc phía trên thì bắt buộc có cả mã đầu của câu trả lời.
    if (start == null && phrase == null) continue;
    final seg = page.substring(start?.end ?? promptEnd, end.start).replaceFirst(RegExp(r'^[.\s]+'), '').trim();
    if (seg.isNotEmpty && !seg.contains(markerPhrase)) return seg;
  }
  return '';
}

/// Điều khiển trang ChatGPT trong WebView bằng JavaScript.
class GptWeb {
  /// Chỉ cho kiểm thử: chạy JS giả thay WebView.
  final Future<dynamic> Function(String expr)? runner;
  final _pending = <int, Completer<dynamic>>{};
  var _id = 0;
  bool cancelled = false;

  GptWeb({this.runner});

  late final WebViewController c = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setUserAgent(_ua)
    ..setNavigationDelegate(
      NavigationDelegate(
        // Trang Qwen trên điện thoại có thể mời mở app Qwen (intent://, qwen://): chặn để trang không bị thay bằng trang lỗi.
        onNavigationRequest: (r) => !qwen || RegExp(r'^(https?|about|data|blob):').hasMatch(r.url) ? NavigationDecision.navigate : NavigationDecision.prevent,
      ),
    )
    ..addJavaScriptChannel(
      'QLP',
      onMessageReceived: (m) {
        try {
          final j = jsonDecode(m.message) as Map;
          final done = _pending.remove(j['id']);
          if (done == null || done.isCompleted) return;
          j['ok'] == true ? done.complete(j['v']) : done.completeError(Exception('${j['v']}'));
        } catch (_) {}
      },
    );

  bool _image = false;

  /// Dùng Qwen Chat (chat.qwen.ai) thay cho ChatGPT.
  bool qwen = false;
  String get name => qwen ? 'Qwen' : 'ChatGPT';

  /// Không điền lời nhắc qua địa chỉ trang (lần gửi trước đã lỗi): app tự nhập vào ô soạn.
  bool plain = false;
  Future<void> load({bool image = false}) {
    _image = image;
    return c.loadRequest(Uri.parse(qwen ? qwenUrl : image ? chatgptImageUrl : chatgptUrl));
  }

  /// Đóng màn: WebView chỉ được huỷ khi Dart dọn bộ nhớ (có thể rất lâu sau), trang ChatGPT cũ vẫn chạy ngầm và làm nặng
  /// tiến trình hiển thị dùng chung với trang mới. Chuyển sang trang trống để tắt nó ngay.
  void close() {
    cancelled = true;
    if (runner == null) c.loadRequest(Uri.parse('about:blank')).catchError((_) {});
  }

  /// Mở đoạn chat mới với lời nhắc điền sẵn qua địa chỉ (?q=): ChatGPT tự đặt lời nhắc vào ô soạn, thay cả bản nháp cũ
  /// (ô soạn trên điện thoại có thể giữ lời nhắc lần trước mà app không xoá được).
  Uri promptUrl(String prompt) =>
      Uri.parse(_image ? chatgptImageUrl : chatgptUrl)
          .replace(queryParameters: {...Uri.parse(_image ? chatgptImageUrl : chatgptUrl).queryParameters, 'q': prompt});

  /// Chạy một biểu thức JS (có thể async) trong trang, trả kết quả qua kênh QLP.
  Future<dynamic> js(String expr, {Duration timeout = const Duration(seconds: 8)}) async {
    if (runner != null) return runner!(expr);
    final id = ++_id, done = Completer<dynamic>();
    _pending[id] = done;
    try {
      // Trang bị treo thì chính runJavaScript cũng không bao giờ trả về: phải có hạn chờ, không thì app đứng mãi.
      await c.runJavaScript(
        '(async () => { try { const v = await ($expr); QLP.postMessage(JSON.stringify({ id: $id, ok: true, v: v === undefined ? null : v })); } '
        'catch (e) { QLP.postMessage(JSON.stringify({ id: $id, ok: false, v: String((e && e.message) || e) })); } })()',
      ).timeout(timeout);
      return await done.future.timeout(timeout);
    } finally {
      _pending.remove(id);
    }
  }

  Future<dynamic> _try(String expr, [dynamic fallback]) async {
    try {
      return await js(expr);
    } catch (e) {
      _log('JS lỗi (${expr.replaceAll(RegExp(r'\s+'), ' ').substring(0, min(50, expr.length))}…): ${'$e'.substring(0, min(200, '$e'.length))}');
      return fallback;
    }
  }

  /// Chẩn đoán: các lần đọc trang gần nhất (không có token / cookie), để người dùng chép gửi khi app đứng.
  final diag = <String>[];
  String diagPage = '';
  void _log(String s) {
    final now = DateTime.now().toIso8601String();
    diag.add('${now.substring(11, 19)} $s');
    if (diag.length > 40) diag.removeAt(0);
  }

  /// Bài người dùng tự chép (nút Sao chép của ChatGPT) rồi bấm "Dùng bài vừa chép": dùng ngay, không chờ đọc trang.
  String? manual;

  /// Thời gian chờ giữa các lần kiểm tra (kiểm thử đặt 0).
  double pace = 1;

  Future<void> _sleep(int ms) async {
    await Future.delayed(Duration(milliseconds: (ms * pace).round()));
    if (cancelled) throw Exception('Đã huỷ');
  }

  /// Tài khoản đang đăng nhập trên trang ChatGPT: email/tên, '' = chưa đăng nhập, null = chưa đọc được (đang tải / trang đăng nhập).
  Future<String?> account() async {
    if (qwen) {
      final r = await _try(r'''(async () => { if (location.hostname !== 'chat.qwen.ai') return null; const t = localStorage.getItem('token'); if (!t) return '';
        const res = await fetch('/api/v1/auths/', { headers: { authorization: 'Bearer ' + t }, credentials: 'include' }); if (!res.ok) return '';
        const j = await res.json().catch(() => ({})); return j.email || j.name || 'tài khoản Qwen'; })()''');
      return r is String ? r : null;
    }
    final r = await _try('''(async () => { if (location.hostname !== 'chatgpt.com') return null;
      const res = await fetch('/api/auth/session', { credentials: 'include' }); if (!res.ok) return null;
      const j = await res.json().catch(() => ({})); const u = j && j.user; return u ? (u.email || u.name || 'tài khoản ChatGPT') : ''; })()''');
    return r is String ? r : null;
  }

  /// App ở nền / tắt màn hình: trang ChatGPT thấy mình bị ẩn (visibilityState = hidden) có thể ngừng vẽ câu trả lời
  /// (requestAnimationFrame không chạy khi ẩn). Giả là trang vẫn hiện và cho requestAnimationFrame chạy bằng hẹn giờ khi bị ẩn.
  Future<void> keepVisible() => _try(r'''(() => { if (window.__qlpVis) return true; window.__qlpVis = true;
      const real = Object.getOwnPropertyDescriptor(Document.prototype, 'hidden');
      const isHidden = () => { try { return real.get.call(document); } catch (_) { return false; } };
      Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => 'visible' });
      Object.defineProperty(document, 'hidden', { configurable: true, get: () => false });
      for (const t of ['visibilitychange', 'webkitvisibilitychange', 'pagehide', 'freeze']) { window.addEventListener(t, e => e.stopImmediatePropagation(), true); document.addEventListener(t, e => e.stopImmediatePropagation(), true); }
      const raf = window.requestAnimationFrame.bind(window), caf = window.cancelAnimationFrame.bind(window), timers = new Map(); let n = 0;
      window.requestAnimationFrame = cb => { const id = ++n, r = raf(t => { if (timers.has(id)) { clearTimeout(timers.get(id)[1]); timers.delete(id); cb(t); } });
        timers.set(id, [r, setTimeout(() => { if (timers.has(id) && isHidden()) { caf(timers.get(id)[0]); timers.delete(id); cb(performance.now()); } }, 120)]); return id; };
      window.cancelAnimationFrame = id => { const x = timers.get(id); if (x) { caf(x[0]); clearTimeout(x[1]); timers.delete(id); } };
      return true; })()''');

  /// Chờ ô soạn ChatGPT sẵn sàng; chưa đăng nhập → [LoginNeeded].
  Future<void> ready(void Function(String) step) async {
    if (qwen) return _qwenReady(step);
    step('Đang mở ChatGPT…');
    await keepVisible();
    final end = DateTime.now().add(const Duration(seconds: 60));
    var dead = 0, blank = 0;
    while (DateTime.now().isBefore(end)) {
      final r = await _try('''(() => ({ ed: !!($_editor), len: (document.body ? document.body.innerText : '').trim().length, st: document.readyState, out: !!document.querySelector('[data-testid="login-button"],[data-testid="mobile-login-button"]') ||
        [...document.querySelectorAll('header a,header button,nav a,nav button')].some(b => /^(log in|đăng nhập)\$/i.test((b.innerText || '').trim()) && b.getBoundingClientRect().width > 0),
        auth: /\\/(auth|log-in|login)|auth\\.openai\\.com/.test(location.href) }))()''');
      if (r is Map) {
        if (r['out'] == true || r['auth'] == true) throw LoginNeeded();
        if (r['ed'] == true) return keepVisible();
        dead = 0;
        // Trang trắng / đen trơn: tải lại một lần, không chờ hết giờ.
        if (r['len'] == 0 && ++blank == 30 && runner == null) {
          _log('trang trống (${r['st']}), tải lại');
          await c.reload();
        }
      } else if (++dead >= 3) {
        throw GptSendFailed(_hung);
      }
      await _sleep(500);
    }
    throw Exception('ChatGPT chưa mở được (mạng chậm hoặc ChatGPT đang bắt xác minh). Xem trang ChatGPT ở trên rồi bấm Thử lại.');
  }

  Future<void> _qwenReady(void Function(String) step) async {
    step('Đang mở Qwen…');
    await keepVisible();
    final end = DateTime.now().add(const Duration(seconds: 60));
    var dead = 0, waited = 0;
    while (DateTime.now().isBefore(end)) {
      final r = await _try("({ host: location.hostname, st: document.readyState, bx: !!(window.__baxia__ && window.__baxia__.getFYModule) })");
      if (r is Map) {
        dead = 0;
        // Chờ thêm tối đa ~6 giây cho mã chống bot của trang sẵn sàng; không có vẫn thử gửi.
        if (r['host'] == 'chat.qwen.ai' && r['st'] == 'complete' && (r['bx'] == true || ++waited > 12)) return keepVisible();
      } else if (++dead >= 3) {
        throw GptSendFailed(_hung.replaceAll('ChatGPT', 'Qwen'));
      }
      await _sleep(500);
    }
    throw Exception('Qwen chưa mở được (mạng chậm hoặc bị chặn). Xem trang Qwen ở trên rồi bấm Thử lại.');
  }

  /// Gửi lời nhắc cho Qwen, trả về kết quả của [qwenRun]. Lỗi đăng nhập → [LoginNeeded].
  Future<Map> _qwenAsk(String prompt, String kind, void Function(String) step, Duration timeout) async {
    await ready(step);
    final head = kind == 't2i' ? 'Qwen đang vẽ ảnh (thường 30 giây – 2 phút)…' : 'Qwen đang viết bài…';
    step(head);
    try {
      // Chạy ngầm trong trang rồi đọc dần nhật ký: thấy được bước đang làm, và biết bước nào hỏng nếu Qwen đứng im.
      await js('(() => { const q = window.__qlpQ = { log: [] }; ($qwenRun)(${jsonEncode(prompt)}, ${jsonEncode(kind)}).then(v => { q.done = v; }, '
          'e => { q.err = String((e && e.message) || e); }); return true; })()');
      final end = DateTime.now().add(timeout);
      var seen = 0, dead = 0, last = '';
      while (DateTime.now().isBefore(end)) {
        await _sleep(1500);
        final r = await _try('(q => q ? { n: q.log.length, log: q.log.slice($seen), done: !!q.done, err: q.err || \'\' } : null)(window.__qlpQ)');
        if (r is! Map) {
          // Trang tải lại giữa chừng (mất việc đang chạy) hoặc trang treo.
          if (++dead >= 4) throw GptSendFailed('Trang Qwen không còn chạy việc vừa gửi (trang tải lại hoặc bị treo). Bấm Thử lại.');
          continue;
        }
        dead = 0;
        for (final l in (r['log'] as List? ?? const [])) {
          _log('Qwen $l');
          last = '$l';
        }
        seen = (r['n'] as num?)?.toInt() ?? seen;
        if (last.isNotEmpty) step('$head ${last.replaceFirst(RegExp(r'^[\d.]+s '), '').split(': ').first}'); // chi tiết thô chỉ để trong nhật ký
        if ('${r['err']}'.isNotEmpty) throw Exception('${r['err']}');
        if (r['done'] == true) {
          final v = await js('window.__qlpQ.done', timeout: const Duration(seconds: 60));
          if (v is! Map) throw Exception('Qwen không trả lời, thử lại.');
          return v;
        }
      }
      throw Exception('Qwen chưa xong sau ${timeout.inMinutes} phút (bước cuối: ${last.isEmpty ? 'chưa có' : last}). Bấm Chép chẩn đoán gửi Claude, hoặc bấm Thử lại.');
    } catch (e) {
      final m = '$e'.replaceFirst('Exception: ', '');
      _log('Qwen: ${m.substring(0, min(200, m.length))}');
      if (m.startsWith('QWEN_LOGIN')) throw LoginNeeded();
      rethrow;
    }
  }

  /// Chờ trang ChatGPT tải xong (chữ trên trang thôi thay đổi), tối đa ~8 giây: trang có thể đang mở lại đoạn chat cũ.
  Future<void> _settle() async {
    var last = -1, same = 0;
    for (var i = 0; i < 16 && same < 3; i++) {
      final len = await _try("(document.querySelector('main') || document.body).innerText.length", 0);
      same = len == last ? same + 1 : 0;
      last = len is int ? len : -1;
      await _sleep(500);
    }
  }

  /// Xoá ô soạn sau mỗi lần hỏi: không để lời nhắc cũ thành bản nháp cho lần sau (Tạo nhiều bài: bài 2 kẹt lời nhắc bài 1).
  Future<void> _clear() => _try('''(() => { const e = $_editor; if (!e || !(e.value ?? e.innerText ?? '').trim()) return;
      $_setEditor(e, '', () => !(e.value ?? e.innerText ?? '').trim()); })()''');

  /// Dán lời nhắc và bấm Gửi, kiểm tra đã gửi thật (trang ChatGPT có thể chưa nhận nút Gửi khi vừa tải).
  /// [token]: chuỗi chỉ có trong lời nhắc lần này (mã GHn): chỉ coi là đã gửi khi chuỗi đó hiện trên trang (ngoài ô soạn).
  /// Không dùng số tin / địa chỉ /c/ / nút Dừng: ChatGPT có thể tự mở lại đoạn chat cũ sau khi tải, làm các dấu hiệu đó đổi dù chưa gửi gì.
  Future<void> _submit(String prompt, void Function(String) step, {String? token, bool fresh = false}) async {
    // Đã ở trong một đoạn chat (/c/…: gửi tiếp lệnh tạo ảnh) thì địa chỉ không đổi khi gửi: không dùng địa chỉ để đoán đã gửi.
    final inChat = await _try(r"/\/(c|uc)\//.test(location.pathname)", false) == true;
    // Vừa mở trang (chưa ở đoạn chat nào): chờ trang tải xong mới lấy mốc. Đang ở đoạn chat (bài vừa viết xong): gửi lệnh tạo ảnh ngay.
    if (!inChat) await _settle();
    // ChatGPT còn đang viết dở (vd vài chữ cuối của bài vừa đọc xong): nút Dừng chiếm chỗ nút Gửi, chờ viết xong mới gửi được.
    var busy = await _try('/*busy*/ !!$_stop', false) == true;
    for (var i = 0; i < 40 && busy; i++) {
      await _sleep(500);
      busy = await _try('/*busy*/ !!$_stop', false) == true;
    }
    final users0 = await _try(_users, 0);
    step('Đang gửi lời nhắc cho ChatGPT…');
    final want = jsonEncode(prompt), tok = jsonEncode(token ?? '');
    // Đếm số lần đầu lời nhắc (40 ký tự đầu, bỏ khoảng trắng) hiện trên trang, không tính ô soạn: tăng lên = tin của mình đã hiện (đã gửi).
    // Không phụ thuộc giao diện ChatGPT (bản điện thoại không khớp bộ chọn tin người dùng / nút Dừng).
    // Chữ trong ô soạn kiểu TEXTAREA (giao diện 11/2026) không nằm trong innerText của trang: không được trừ.
    final count = '''(() => { const n = s => s.replace(/\\s+/g, ''), fp = ${token != null ? jsonEncode(token) : 'n($want).slice(0, 40)'}, e = $_editor, m = document.querySelector('main') || document.body;
        const cnt = s => { let c = 0, i = 0; while ((i = s.indexOf(fp, i)) >= 0) { c++; i += fp.length; } return c; };
        return cnt(n(m.innerText)) - (e && e.tagName !== 'TEXTAREA' && m.contains(e) ? cnt(n(e.innerText || '')) : 0); })()''';
    final shown0 = await _try('/*base*/ $count', 0);
    // [fresh]: mã vừa sinh ra cho lần này, chưa thể có sẵn trên trang. Mã đã hiện ngoài ô soạn = ChatGPT tự gửi lời nhắc điền qua địa chỉ
    // (?q=) trước khi app kịp lấy mốc: gửi thêm lần nữa sẽ trùng lệnh hoặc cắt ngang bài đang viết.
    final sentAlready = fresh ? '''($count > 0 && !String(($_editor || {}).value ?? ($_editor || {}).innerText ?? '').includes($tok))''' : 'false';
    final stopSign = busy ? 'false' : '!!$_stop'; // nút Dừng có sẵn từ trước khi gửi không phải dấu hiệu đã gửi
    // "typed" chỉ khi ô soạn chứa ĐÚNG lời nhắc của lần này. Ô soạn có chữ khác (bản nháp ChatGPT còn giữ từ lần trước) → "other": dán đè, không gửi nhầm.
    Future<String> state() async =>
        '${await _try('''(() => { if (${token != null ? 'false' : "$_users > ${users0 is num ? users0 : 0} || (${!inChat} && /\\/(c|uc)\\//.test(location.pathname)) || $stopSign"}
          || $count > ${shown0 is num ? shown0 : 0} || $sentAlready) return 'sent';
        const e = $_editor, has = e ? (e.value ?? e.innerText ?? '') : '';
        return !has.trim() ? 'empty' : $_same(has, $want, false, $tok) ? 'typed' : 'other'; })()''', 'empty')}';
    // [redo]: ô soạn có chữ nhưng nút Gửi vẫn mờ (trang chưa ghi nhận chữ): xoá rồi nhập lại từ đầu.
    Future<void> paste({bool redo = false}) => _try('''(() => { const e = $_editor; if (!e) return false; const want = $want, has = (e.value ?? e.innerText ?? '').trim();
        if (!$redo && $_same(has, want, false, $tok)) return true;
        if ($redo) $_setEditor(e, '', () => !(e.value ?? e.innerText ?? '').trim());
        return $_setEditor(e, want, () => $_same(e.value ?? e.innerText, want, false, $tok)); })()''');
    if (!inChat) await _sleep(1000);
    var why = 'ô soạn không nhận lời nhắc', redo = false;
    // Máy / mạng chậm: trang ChatGPT có thể mất vài chục giây mới nhận chữ và nút Gửi, nên thử đủ lâu (~1 phút).
    for (var i = 0; i < 12; i++) {
      final st = await state();
      if (st == 'sent') return;
      if (st != 'typed' || redo) await paste(redo: redo);
      redo = false;
      await _sleep(min(2400, (inChat && i == 0 ? 300 : 600) + i * 400));
      // Chỉ bấm Gửi khi ô soạn chứa ĐÚNG lời nhắc lần này: không gửi nhầm bản nháp cũ ChatGPT còn giữ.
      final st2 = await state();
      if (st2 == 'sent') return;
      if (st2 != 'typed') {
        why = 'ô soạn không nhận lời nhắc';
        final d = await _try('''(() => { const e = $_editor; if (!e) return 'không thấy ô soạn'; const has = e.value ?? e.innerText ?? '';
          return e.tagName + '#' + e.id + '.' + String(e.className).slice(0, 40) + ' dài=' + has.length + '/' + $want.length
            + ' so=' + $_same(has, $want, true) + ' đầu=' + JSON.stringify(has.slice(0, 80)) + ' cuối=' + JSON.stringify(has.slice(-80)); })()''');
        _log('ô soạn chưa nhận lời nhắc ($st2): $d');
        diagPage = '${await _try("(document.querySelector('main') || document.body).innerText.slice(-3000)", '')}';
        continue;
      }
      // Lần bấm thứ hai trở đi: phát đủ chuỗi sự kiện chạm như ngón tay, phòng khi trang không nhận click() đơn.
      Future<bool> click() async =>
          await _try('''(() => { const b = $_send; if (!$_canSend(b)) return false;
            if ($i % 2) for (const t of ['pointerdown', 'mousedown', 'pointerup', 'mouseup']) b.dispatchEvent(new (t.startsWith('pointer') ? PointerEvent : MouseEvent)(t, { bubbles: true, cancelable: true, button: 0 }));
            b.click(); return true; })()''', false) ==
          true;
      var clicked = await click();
      for (var t = 0; t < 8 && !clicked; t++) {
        await _sleep(400);
        clicked = await click();
      }
      if (!clicked) {
        redo = true;
        why = 'nút Gửi chưa bấm được';
        _log('nút Gửi chưa bấm được: ${await _try('''(() => { const b = $_send, e = $_editor, f = e && (e.closest('form') || e.parentElement?.parentElement);
          return (b ? 'có nút, mờ' : 'không thấy nút') + ' · ' + [...(f ? f.querySelectorAll('button') : [])].slice(0, 8).map(x => (x.dataset.testid || x.id || '') + '/' + (x.getAttribute('aria-label') || '') + (x.disabled ? '/mờ' : '')).join(' | '); })()''')}');
        continue;
      }
      why = 'nút Gửi không phản hồi';
      var emptied = 0;
      var s2 = '';
      for (var t = 0; t < (token == null ? 20 : 40); t++) {
        await _sleep(400);
        s2 = await state();
        if (s2 == 'sent') return;
        // Đã bấm Gửi và ô soạn chứa lời nhắc bị xoá trắng (ChatGPT xoá ô soạn khi gửi): coi là đã gửi, không dán + gửi lại (tránh gửi 2 lần).
        // Có mã riêng ([token]) thì chờ mã hiện trên trang: ô soạn trống còn có thể do ChatGPT mở lại đoạn chat cũ.
        if (token == null && s2 == 'empty' && ++emptied >= 2) return;
        if (t >= 6 && s2 == 'typed') break;
      }
      // Đã bấm Gửi, ô soạn trống mà chưa thấy mã: không gửi lại (tránh gửi 2 lần); [ask] tự gửi lại một lần nếu mã mãi không hiện.
      if (token != null && s2 == 'empty') {
        _log('đã bấm Gửi nhưng chưa thấy mã $token trên trang');
        return;
      }
      _log('đã bấm Gửi (lần ${i + 1}) nhưng ChatGPT chưa nhận ($s2)');
    }
    throw GptSendFailed('Không gửi được lời nhắc cho ChatGPT ($why). Xem trang ChatGPT ở trên rồi bấm Thử lại.');
  }

  /// Xoá bản nháp lời nhắc cũ ChatGPT lưu trong bộ nhớ trang (localStorage / sessionStorage): ChatGPT khôi phục bản nháp đó vào ô soạn
  /// khi mở trang, đè lên lời nhắc mới (Tạo nhiều bài: bài 2 kẹt lời nhắc bài 1 mà app không xoá được ô soạn). Chỉ xoá mục chứa lời nhắc của app.
  Future<void> _forgetDrafts() async {
    final k = await _try(r'''(() => { if (location.hostname !== 'chatgpt.com') return 0; let k = 0;
      for (const st of [localStorage, sessionStorage]) for (const key of Object.keys(st)) { try { const v = String(st.getItem(key) || '');
        if (/GH\d{3,}/.test(v) && v.includes('QUAN TR')) { st.removeItem(key); k++; } } catch (_) {} }
      return k; })()''', 0);
    if (k is num && k > 0) _log('xoá $k bản nháp lời nhắc cũ');
  }

  /// Ô soạn đang giữ bản nháp lời nhắc cũ GIỐNG HỆT lời nhắc lần này, chỉ khác mã GHn (Tạo nhiều bài cùng một kiểu lời nhắc):
  /// trả về mã cũ để dùng luôn bản nháp đó (gửi được ngay, không phải xoá ô soạn). Khác nội dung thì null.
  Future<int?> _draftCode(String prompt) async {
    final has = await _try('''(() => { const e = $_editor; return e ? String(e.value ?? e.innerText ?? '').normalize('NFC') : ''; })()''', '');
    if (has is! String || has.trim().isEmpty) return null;
    String norm(String t) => t.toLowerCase().replaceAll(RegExp(r'gh\d{3,}'), 'gh').replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
    final codes = RegExp(r'GH(\d{3,})', caseSensitive: false).allMatches(has).map((m) => m.group(1)!).toSet();
    if (codes.length != 1 || norm(has) != norm(prompt)) return null;
    return int.tryParse(codes.first);
  }

  static const _stuck = 'ChatGPT đứng im, không viết tiếp. Xem trang ChatGPT ở trên: có bài rồi thì bấm Sao chép dưới bài rồi Dùng bài vừa chép, không thì bấm Thử lại.';

  static const _hung = 'Trang ChatGPT bị treo, không phản hồi. Đóng hẳn app (vuốt khỏi danh sách ứng dụng gần đây) rồi mở lại.';

  /// Hỏi chữ: trả về câu trả lời của ChatGPT.
  /// Chỉ xong khi thấy mã cuối (dòng cuối câu trả lời): chưa thấy thì chưa làm bước tiếp (tạo ảnh).
  Future<String> ask(String prompt, void Function(String) step, {Duration timeout = const Duration(minutes: 6)}) async {
    if (qwen) return qwenClean('${(await _qwenAsk(prompt, 't2t', step, timeout))['text'] ?? ''}');
    await ready(step);
    var n = 1000 + Random.secure().nextInt(9000);
    manual = null;
    // Dòng mã đặt ĐẦU lời nhắc: ChatGPT điện thoại thu gọn lời nhắc dài ("Xem thêm"), mã ở cuối có thể không hiện để nhận ra đã gửi.
    String fullFor(int n) => 'QUAN TRỌNG: dòng đầu tiên của câu trả lời phải đúng là ⟦GH$n⟧ và $markerPhrase ⟦/GH$n⟧.\n\n$prompt';
    var full = fullFor(n);
    if (runner == null) {
      step('Đang mở đoạn chat mới…');
      await _forgetDrafts();
      // Địa chỉ quá dài (chữ có dấu dài gấp 6-9 lần khi mã hoá) thì máy chủ ChatGPT từ chối mở trang: mở trang trống, app tự nhập lời nhắc.
      final prefilled = promptUrl(full);
      await (plain || '$prefilled'.length > 6000 ? load(image: _image) : c.loadRequest(prefilled));
      await _sleep(2500);
      await ready(step);
    }
    // Không xoá được bản nháp cũ (ô soạn giữ lời nhắc bài trước): giống hệt lời nhắc lần này thì gửi luôn với mã cũ.
    final old = await _draftCode(full), code = n;
    if (old != null && old != n) {
      _log('ô soạn giữ bản nháp giống lời nhắc, dùng mã cũ GH$old thay GH$n');
      n = old;
      full = fullFor(n);
    }
    final a = '⟦GH$n⟧', b = '⟦/GH$n⟧';
    final before = await _try('$_assist.length', 0);
    try {
      await _submit(full, step, token: 'GH$n', fresh: n == code);
      step('ChatGPT đang viết bài…');
      var pageAnswer = '';
      var missing = 0, resent = false;
      var last = '', idle = 0, dead = 0;
      final end = DateTime.now().add(timeout);
      while (DateTime.now().isBefore(end)) {
        await _sleep(900);
        await keepVisible(); // trang có thể vừa tải lại
        final m = manual;
        if (m != null) {
          manual = null;
          return m;
        }
        if (++idle > gptBusyIdleReads) throw GptSendFailed(_stuck);
        final r = await _try('''(() => { const a = $_assist; const el = a.length > ${before is num ? before : 0} ? a[a.length - 1] : null;
          const body = el && (el.querySelector('[data-assistant-markdown-root],.markdown,[data-message-content]') || el);
          const done = el && el.hasAttribute('data-message-role') ? el.hasAttribute('data-message-complete') : true;
          return { t: body ? (body.innerText || body.textContent || '').trim() : '', busy: !done || !!$_stop, err: $_err,
            page: (document.querySelector('main') || document.body).innerText.slice(-20000), ans: (() => {
              // Tin trả lời chứa mã cuối: lấy khối lớn nhất quanh mã cuối mà không chứa lời nhắc (không phụ thuộc bộ chọn giao diện).
              // Trang có thể giữ thêm bản sao lời nhắc (ẩn) nằm SAU câu trả lời: thử từng mã cuối từ dưới lên, bỏ mã nằm trong lời nhắc.
              const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT), nodes = []; let x;
              while ((x = w.nextNode())) if (/\\/\\s*GH$n(?!\\d)/.test(x.nodeValue)) nodes.push(x);
              const bad = t => !t || t.includes(${jsonEncode(markerPhrase)}) || t.includes('QUAN TRỌNG: dòng đầu tiên');
              for (let i = nodes.length - 1; i >= 0; i--) {
                let el = nodes[i].parentElement; if (!el || bad(el.innerText)) continue;
                while (el.parentElement && el.parentElement !== document.body && !bad(el.parentElement.innerText)) el = el.parentElement;
                return el.innerText.slice(-12000);
              }
              return '';
              })() }; })()''');
        if (r is! Map) {
          _log('đọc trang: không có kết quả');
          if (++dead >= 3) throw GptSendFailed(_hung);
          continue;
        }
        dead = 0;
        // Chỉ đọc trong tin trả lời MỚI của ChatGPT: lời nhắc của mình cũng chứa hai mã đánh dấu, đọc cả trang sẽ lấy nhầm lời nhắc.
        final t = '${r['t'] ?? ''}';
        final seg = between(t, a, b);
        if (seg.isNotEmpty && r['busy'] != true) return seg;
        // Giao diện ChatGPT đổi (không tìm thấy tin trả lời / nút Dừng còn hiện): đọc theo mã cuối trên cả trang.
        // Mã cuối là dòng cuối câu trả lời: thấy nó 2 lần đọc liền (chữ không đổi) là xong.
        final ans = answerFromBlock('${r['ans'] ?? ''}', n);
        final page = '${r['page'] ?? ''}';
        if ('$t\n$page' != last) {
          last = '$t\n$page';
          idle = 0;
          // Lời nhắc dài che hết màn hình: cuộn tới chỗ đang viết để thấy ChatGPT vẫn chạy.
          if (t.isNotEmpty) await _try("$_assist.pop()?.scrollIntoView({ block: 'end' })");
        }
        final words = cleanWebAnswer(t).split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
        step(
          'ChatGPT đang viết bài…${idle >= 8
              ? ' chưa thấy chữ mới, đã chờ $idle giây'
              : words > 0
              ? ' được $words chữ'
              : ''}',
        );
        final fromPage = ans.isNotEmpty ? ans : answerFromPage(page, n);
        diagPage = page.length > 3000 ? page.substring(page.length - 3000) : page;
        _log(
          'mã GH$n: tin=${t.length} busy=${r['busy']} trang=${page.length} mãcuối=${markClose(n).allMatches(page).length} '
          'khối=${'${r['ans'] ?? ''}'.length} bài=${fromPage.length}',
        );
        // Mã của lần này không có trên trang (ChatGPT mở lại đoạn chat cũ / chưa nhận lời nhắc): gửi lại một lần, rồi báo lỗi rõ ràng thay vì chờ mãi.
        if (t.isEmpty && fromPage.isEmpty && !page.contains('GH$n') && ++missing >= 20) {
          if (resent) throw Exception('ChatGPT chưa nhận lời nhắc (trang đang mở đoạn chat khác). Xem trang ChatGPT ở trên rồi bấm Thử lại.');
          _log('không thấy mã GH$n trên trang, gửi lại lời nhắc');
          resent = true;
          missing = 0;
          await _submit(full, step, token: 'GH$n', fresh: n == code);
          step('ChatGPT đang viết bài…');
        } else if (page.contains('GH$n')) {
          missing = 0;
        }
        if (fromPage.isNotEmpty) {
          if (fromPage == pageAnswer) return fromPage;
          pageAnswer = fromPage;
        }
        // Tài khoản hết lượt nhắn: ChatGPT trả lời bằng thông báo giới hạn (không có mã) → báo để app chuyển tài khoản khác.
        if (r['busy'] != true && fromPage.isEmpty && !t.contains('GH$n')) {
          final why = [
            for (final x in [t, '${r['err'] ?? ''}'])
              if (isGptLimit(x)) x,
          ].firstOrNull;
          if (why != null) throw GptLimit(why);
        }
        if ('${r['err'] ?? ''}'.isNotEmpty && t.isEmpty && fromPage.isEmpty) throw Exception('ChatGPT báo lỗi: ${r['err']}');
        // Không trả lời, hoặc dừng giữa bài: mở lại gửi lại, không bắt chờ hết 6 phút.
        if (idle >= gptIdleReads && r['busy'] != true) throw GptSendFailed(_stuck);
      }
      throw Exception('Chưa thấy ChatGPT viết xong bài (thiếu mã kết thúc). Xem trang ChatGPT ở trên rồi bấm Thử lại.');
    } finally {
      await _clear();
      await _forgetDrafts();
    }
  }

  /// Tạo ảnh bằng công cụ tạo ảnh của ChatGPT: trả về JPEG (≤ ~600KB).
  Future<Uint8List> image(String prompt, void Function(String) step, {Duration timeout = const Duration(minutes: 5)}) async {
    if (qwen) {
      final r = await _qwenAsk(prompt, 't2i', step, timeout);
      final m = RegExp(r'^data:image/jpeg;base64,(.+)$').firstMatch('${r['image'] ?? ''}');
      if (m != null) return base64Decode(m.group(1)!);
      final url = Uri.tryParse('${r['url'] ?? ''}');
      if (url == null || url.scheme != 'https') throw Exception('Không đọc được ảnh Qwen vừa tạo');
      step('Đang tải ảnh về…');
      final res = await http.get(url).timeout(const Duration(seconds: 60));
      if (res.statusCode >= 400) throw Exception('Tải ảnh Qwen lỗi ${res.statusCode}');
      if (res.bodyBytes.length <= 600000 || res.bodyBytes.length > 8000000) return res.bodyBytes; // quá lớn thì không đẩy qua trang (WebView có thể treo)
      // Ảnh gốc của Qwen (PNG vài MB): nén JPEG trong trang như ảnh ChatGPT, ảnh từ data URL không bị chặn vẽ lên canvas.
      try {
        final d = await js(
          '''(async src => { const bmp = await createImageBitmap(await (await fetch(src)).blob()), k = Math.min(1, 1350 / Math.max(bmp.width, bmp.height));
          const c = document.createElement('canvas'); c.width = Math.max(1, Math.round(bmp.width * k)); c.height = Math.max(1, Math.round(bmp.height * k));
          c.getContext('2d').drawImage(bmp, 0, 0, c.width, c.height);
          for (const q of [.9, .84, .78, .7, .6]) { const d = c.toDataURL('image/jpeg', q); if (d.length <= 600000 || q === .6) return d; } })(${jsonEncode('data:image/png;base64,${base64Encode(res.bodyBytes)}')})''',
          timeout: const Duration(seconds: 60),
        );
        final j = RegExp(r'^data:image/jpeg;base64,(.+)$').firstMatch('$d');
        if (j != null) return base64Decode(j.group(1)!);
      } catch (_) {}
      return res.bodyBytes;
    }
    await ready(step);
    step('Đang bật công cụ tạo ảnh…');
    await js('''(async () => { const sleep = ms => new Promise(r => setTimeout(r, ms)), vis = e => { const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0; };
      const press = el => { for (const t of ['pointerdown', 'mousedown', 'pointerup', 'mouseup', 'click']) el.dispatchEvent(new (t.startsWith('pointer') ? PointerEvent : MouseEvent)(t, { bubbles: true, cancelable: true, button: 0, pointerType: 'mouse' })); };
      const on = () => [...document.querySelectorAll('button,[role="button"],span,div')].some(el => vis(el) && el.childElementCount <= 3 && /^(create image|tạo hình ảnh|tạo ảnh|image)\$/i.test((el.innerText || '').trim()) && el.closest('form,[data-testid*="composer"],#thread-bottom'));
      if (on()) return true;
      const plus = [...document.querySelectorAll('button')].find(b => vis(b) && (b.dataset.testid === 'composer-plus-btn' || /add files|thêm tệp|thêm ảnh|attach|upload|^\\+\$/i.test(b.getAttribute('aria-label') || b.innerText.trim())));
      if (!plus) return false; press(plus);
      for (let i = 0; i < 20; i++) { await sleep(150); const it = [...document.querySelectorAll('[role="menuitem"],[role="menuitemradio"],[role="option"]')].find(el => vis(el) && /^(create image|tạo hình ảnh|tạo ảnh)/i.test((el.innerText || '').trim()));
        if (it) { press(it); await sleep(400); return on(); } }
      document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); return false; })()''').catchError((_) => false);
    final base = await _try('[...document.images].map(i => i.currentSrc || i.src)', const []);
    const ok =
        '''(u => { try { const x = new URL(u); return (x.protocol === 'blob:' && x.origin === 'https://chatgpt.com') || (x.protocol === 'https:' && (x.hostname === 'chatgpt.com' || x.hostname.endsWith('.oaiusercontent.com'))); } catch { return false; } })''';
    try {
      await _submit(prompt, step);
      step('ChatGPT đang vẽ ảnh (thường 1–2 phút)…');
      final end = DateTime.now().add(timeout);
      var seen = '', dead = 0;
      var since = DateTime.now();
      while (DateTime.now().isBefore(end)) {
        await _sleep(1500);
        await keepVisible();
        // Chỉ lấy ảnh nằm SAU tin vừa gửi (lời nhắc tạo ảnh của bài này): ảnh cũ trong đoạn chat tải chậm (lazy) hoặc đổi
        // địa chỉ blob không bị lấy nhầm làm ảnh của bài này.
        final r = await _try('''(() => { const base = new Set(${jsonEncode(base)}), ok = $ok;
          const us = document.querySelectorAll('[data-message-author-role="user"]'), last = us[us.length - 1];
          const after = i => !last || !!(last.compareDocumentPosition(i) & Node.DOCUMENT_POSITION_FOLLOWING);
          const img = [...document.images].filter(i => i.naturalWidth >= 256 && i.naturalHeight >= 256 && ok(i.currentSrc || i.src) && !base.has(i.currentSrc || i.src) && after(i)
            && !/avatar|\\/icon/i.test(i.currentSrc || i.src) && !i.closest('[data-message-author-role="user"],li[data-message-role="user"]')).pop();
          const as = $_assist, la = as[as.length - 1], said = la && after(la) ? (la.innerText || '').slice(0, 900) : '';
          return { src: img ? (img.currentSrc || img.src) : '', busy: !!$_stop, err: $_err, said }; })()''');
        if (r is! Map) {
          if (++dead >= 3) throw GptSendFailed(_hung);
          continue;
        }
        dead = 0;
        final src = '${r['src'] ?? ''}';
        // Hết lượt tạo ảnh: ChatGPT trả lời bằng chữ báo giới hạn thay vì vẽ → báo để app chuyển tài khoản khác.
        if (src.isEmpty && r['busy'] != true) {
          final why = [
            for (final x in ['${r['said'] ?? ''}', '${r['err'] ?? ''}'])
              if (isGptLimit(x)) x,
          ].firstOrNull;
          if (why != null) throw GptLimit(why);
        }
        if ('${r['err'] ?? ''}'.isNotEmpty && src.isEmpty) throw Exception('ChatGPT báo lỗi: ${r['err']}');
        if (src.isNotEmpty && src != seen) {
          seen = src;
          since = DateTime.now();
          continue;
        }
        if (seen.isNotEmpty && r['busy'] != true && DateTime.now().difference(since).inSeconds > 6) {
          step('Đang tải ảnh về…');
          final data = await js(
            '''(async () => { const res = await fetch(${jsonEncode(seen)}, { credentials: 'include' }); if (!res.ok) throw Error('tải ảnh lỗi ' + res.status);
            const bmp = await createImageBitmap(await res.blob()), k = Math.min(1, 1350 / Math.max(bmp.width, bmp.height));
            const c = document.createElement('canvas'); c.width = Math.max(1, Math.round(bmp.width * k)); c.height = Math.max(1, Math.round(bmp.height * k));
            c.getContext('2d').drawImage(bmp, 0, 0, c.width, c.height);
            for (const q of [.9, .84, .78, .7, .6]) { const d = c.toDataURL('image/jpeg', q); if (d.length <= 600000 || q === .6) return d; } })()''',
            timeout: const Duration(seconds: 60),
          );
          final m = RegExp(r'^data:image/jpeg;base64,(.+)$').firstMatch('$data');
          if (m == null) throw Exception('Không đọc được ảnh ChatGPT vừa tạo');
          return base64Decode(m.group(1)!);
        }
      }
      throw Exception(seen.isNotEmpty ? 'Ảnh tạo chưa xong, thử lại.' : 'ChatGPT không tạo ảnh (có thể hết lượt tạo ảnh hôm nay).');
    } finally {
      await _clear();
    }
  }
}

/// Ước lượng tiến độ một bước chờ ChatGPT theo thời gian (0 → gần 1): tăng nhanh lúc đầu, chậm dần, không bao giờ tới 1.
/// [typical]: thời gian bước đó thường mất (vd viết bài ~30 giây, vẽ ảnh ~1 phút).
double easeWait(Duration t, Duration typical) => 1 - exp(-t.inMilliseconds / max(1, typical.inMilliseconds));

/// Thanh tiến trình tạo bài: chữ bước đang làm, phần trăm và thanh ngang.
class GenProgress extends StatelessWidget {
  final double value;
  final String label;
  const GenProgress({super.key, required this.value, this.label = ''});

  @override
  Widget build(BuildContext context) {
    final v = value.clamp(0.0, 1.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(label, style: const TextStyle(color: Bs.text2, fontSize: 13)),
            ),
            const SizedBox(width: 8),
            Text('${(v * 100).floor()}%', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(value: v, minHeight: 6),
        ),
      ],
    );
  }
}

/// Thanh tiến trình chạy theo thời gian (tạo bài bằng khoá API: không biết ChatGPT đã làm tới đâu): từ [from] tiến dần tới gần [to].
/// Đổi [key] mỗi bước để bắt đầu lại.
class TimedProgress extends StatefulWidget {
  final double from, to;
  final Duration typical;
  final String label;
  const TimedProgress({super.key, this.from = 0, this.to = 1, required this.typical, this.label = ''});
  @override
  State<TimedProgress> createState() => _TimedProgressState();
}

class _TimedProgressState extends State<TimedProgress> {
  final start = DateTime.now();
  Timer? tick;

  @override
  void initState() {
    super.initState();
    tick = Timer.periodic(const Duration(milliseconds: 400), (_) => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      GenProgress(value: widget.from + (widget.to - widget.from) * 0.95 * easeWait(DateTime.now().difference(start), widget.typical), label: widget.label);
}

/// Kết quả màn ChatGPT: bài viết và/hoặc ảnh.
class GptWebResult {
  final String? text;
  final Uint8List? image;
  const GptWebResult({this.text, this.image});
}

/// Màn hình ChatGPT: hiện trang chatgpt.com (đăng nhập ngay tại đây), tự viết bài [postPrompt] rồi/hoặc tạo ảnh cho bài.
/// [imageFor]: tạo ảnh cho bài này (null + [makeImage] = tạo ảnh cho bài vừa viết). Không truyền gì = chỉ mở để đăng nhập.
class GptWebScreen extends StatefulWidget {
  final String? postPrompt;
  final bool makeImage;
  final String? imageFor;
  final GptSettings settings;

  /// Tạo nhiều bài: bài thứ [batchIndex] (từ 0) trong [batchCount] bài, để hiện thêm thanh tiến trình tổng.
  final int batchIndex, batchCount;
  const GptWebScreen({super.key, required this.settings, this.postPrompt, this.makeImage = false, this.imageFor, this.batchIndex = 0, this.batchCount = 0});
  bool get loginOnly => postPrompt == null && !makeImage;
  @override
  State<GptWebScreen> createState() => _GptWebScreenState();
}

/// Dịch vụ nền (Android): giữ app chạy khi người dùng thoát ra ngoài lúc đang tạo bài / ảnh; lỗi thì bỏ qua.
class GptWebScreenBg {
  static const _native = MethodChannel('quanlypage/update');
  static Future<void> call(String method, [Map<String, String>? args]) async {
    try {
      await _native.invokeMethod(method, args);
    } catch (_) {}
  }

  static var _depth = 0, _last = '';

  /// Bật (hoặc đổi chữ thông báo). Gọi lồng nhau được (vd "Tạo nhiều bài" bọc cả vòng lặp, mỗi bài lại gọi): chỉ tắt ở lần [stop] cuối.
  static Future<void> start(String text, {bool nest = true}) {
    if (nest) _depth++;
    _last = text;
    return call('bgStart', {'text': text});
  }

  /// Đổi chữ thông báo đang hiện (không tính lồng).
  static Future<void> update(String text) => _depth > 0 && text != _last ? start(text, nest: false) : Future.value();

  /// [done]: báo "đã xong" bằng thông báo nếu lúc đó app đang ở ngoài ('' = không báo). Còn lớp ngoài thì chỉ giảm đếm, không tắt.
  static Future<void> stop(String done) {
    if (_depth > 0) _depth--;
    if (_depth > 0) return Future.value();
    _last = '';
    return call('bgStop', {'done': done});
  }
}

class _GptWebScreenState extends State<GptWebScreen> with WidgetsBindingObserver {
  final web = GptWeb();
  String step = '', error = '';
  bool login = false, running = false;
  String? text, account; // account: tài khoản đã đăng nhập (null = chưa kiểm tra xong)
  Timer? _watch;
  bool sameChat = true; // còn ở đoạn chat vừa viết bài (Thử lại mở chat mới thì không)
  String version = ''; // phiên bản app, hiện trên thanh tiêu đề để dễ kiểm tra đã cập nhật chưa

  // Tắt màn hình (nút nguồn) / ra ngoài app giữa chừng: máy có thể cho trang ChatGPT ngủ, lần tạo bị lỗi.
  // Lỗi xảy ra sau khi đã rời app thì tự thử lại một lần khi người dùng mở lại app (không bắt bấm Thử lại).
  bool _wentAway = false, _retryOnBack = false;
  int _autoRetries = 0;
  bool _resent = false; // đã tự mở lại trang và gửi lại sau lỗi gửi lệnh
  bool get _foreground => WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      if (running) _wentAway = true;
    } else if (_retryOnBack && !running && mounted) {
      _retryOnBack = false;
      retry();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    PackageInfo.fromPlatform().then((i) => mounted ? setState(() => version = i.version) : null).catchError((_) => null);
    web.qwen = widget.settings.qwen;
    // Bài + ảnh làm trong CÙNG một đoạn chat thường: viết bài xong mới gửi lệnh tạo ảnh ngay trong đoạn chat đó.
    web.load(image: widget.makeImage).then((_) => widget.loginOnly ? null : run());
    // Màn đăng nhập: cứ 2 giây đọc tài khoản đang đăng nhập để báo "Đã đăng nhập".
    if (widget.loginOnly) _watch = Timer.periodic(const Duration(seconds: 2), (_) => checkAccount());
  }

  Future<void> checkAccount() async {
    final a = await web.account();
    if (a == null || !mounted) return;
    final changed = a != account;
    if (changed) setState(() => account = a);
    if (web.qwen) return; // tài khoản Qwen không lẫn vào danh sách tài khoản ChatGPT
    await saveGptAccount(a);
    // Vừa đăng nhập (hoặc đổi) tài khoản: lưu bộ cookie để chuyển qua lại / tự chuyển khi hết hạn mức.
    if (changed && a.isNotEmpty) await rememberGptAccount(a);
  }

  int _switches = 0; // số lần đã tự chuyển tài khoản trong màn này (chặn vòng lặp khi mọi tài khoản đều hết hạn mức)

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _watch?.cancel();
    _tick?.cancel();
    web.close();
    super.dispose();
  }

  void say(String s) {
    if (!mounted) return;
    final head = s.split('…').first; // phần sau dấu … chỉ là chi tiết (số chữ, số giây chờ), vẫn là bước đó
    if (running) GptWebScreenBg.update('$head…');
    if (head != step.split('…').first) _stepAt = DateTime.now();
    setState(() => step = s);
  }

  // Thanh tiến trình: ước lượng theo bước đang làm và thời gian đã chờ ở bước đó (ChatGPT không cho biết đã viết tới đâu).
  String _phase = 'text'; // "text" đang viết bài | "image" đang tạo ảnh
  DateTime _stepAt = DateTime.now(), _runAt = DateTime.now();
  double _shown = 0; // không cho thanh chạy lùi
  Timer? _tick;

  double progress() {
    final t = DateTime.now().difference(_stepAt), s = step.toLowerCase();
    final double inPhase;
    if (_phase == 'image') {
      inPhase = s.contains('tải ảnh')
          ? 0.95
          : s.contains('vẽ ảnh')
          ? 0.15 + 0.78 * easeWait(t, const Duration(seconds: 60))
          : s.contains('gửi')
          ? 0.1
          : 0.05;
    } else {
      inPhase = s.contains('đang viết')
          ? 0.2 + 0.75 * easeWait(t, const Duration(seconds: 30))
          : s.contains('gửi')
          ? 0.15
          : s.contains('chat mới')
          ? 0.08
          : 0.03;
    }
    final both = widget.postPrompt != null && widget.makeImage;
    final v = !both ? inPhase : (_phase == 'image' ? 0.5 + inPhase / 2 : inPhase / 2);
    return _shown = max(_shown, v);
  }

  Future<void> run() async {
    if (running || !mounted) return; // web.load() xong sau khi đã đóng màn hình
    setState(() {
      running = true;
      login = false;
      error = '';
    });
    _wentAway = !_foreground;
    _retryOnBack = false;
    _phase = widget.postPrompt != null && text == null ? 'text' : 'image';
    _runAt = DateTime.now();
    _shown = 0;
    _stepAt = DateTime.now();
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) => mounted && running ? setState(() {}) : null);
    await GptWebScreenBg.start(step.isEmpty ? 'Đang tạo bài…' : step);
    var done = '';
    String? switchTo;
    var resend = false;
    try {
      if (widget.postPrompt != null && text == null) {
        final t = cleanWebAnswer(await web.ask(widget.postPrompt!, say));
        if (!looksLikePost(t)) {
          throw Exception('Chưa đọc được bài ${web.name} viết (bài trống hoặc lẫn lời nhắc). Xem trang ${web.name} ở trên rồi bấm Thử lại.');
        }
        text = t;
      }
      Uint8List? img;
      if (widget.makeImage) {
        _phase = 'image';
        _stepAt = DateTime.now();
        // Cùng đoạn chat với bài vừa viết (không mở chat mới).
        img = await web.image(imageMessage(widget.settings, text ?? widget.imageFor ?? '', followUp: widget.postPrompt != null && sameChat && !web.qwen), say);
      }
      await checkAccount().catchError((_) {});
      done = widget.makeImage && text != null && widget.postPrompt != null
          ? 'Đã tạo xong bài và ảnh. Bấm để mở app.'
          : widget.makeImage
          ? 'Đã tạo xong ảnh. Bấm để mở app.'
          : 'Đã viết xong bài. Bấm để mở app.';
      if (mounted) Navigator.pop(context, GptWebResult(text: text, image: img));
    } on GptLimit catch (e) {
      final cur = account ?? await savedGptAccount();
      final next = _switches < 3 ? await switchOnGptLimit().catchError((_) => null) : null;
      if (next != null) {
        _switches++;
        switchTo = next;
        say('Tài khoản ${cur.isEmpty ? 'ChatGPT' : cur} hết hạn mức, đang chuyển sang $next…');
      } else {
        if (mounted) {
          setState(
            () => error =
                'Tài khoản ChatGPT ${cur.isEmpty ? '' : '$cur '}hết hạn mức (${e.message.split('\n').first.trim()}). '
                'Không còn tài khoản nào khác chưa hết hạn mức: thêm tài khoản ở Đăng bài › ⚙ Cài đặt AI, hoặc thử lại sau.',
          );
        }
        done = 'Tài khoản ChatGPT hết hạn mức. Bấm để mở app.';
      }
    } on LoginNeeded {
      if (!web.qwen) await saveGptAccount('');
      // Màn hình đã đóng (dispose đã huỷ _watch): không tạo Timer mới chạy mãi sau khi đóng.
      if (mounted) {
        _watch ??= Timer.periodic(const Duration(seconds: 2), (_) => checkAccount());
        setState(() => login = true);
      }
      done = '${web.name} cần đăng nhập. Bấm để mở app.';
    } catch (e) {
      // Chưa gửi được, hoặc ChatGPT đứng im / treo: mở lại trang ChatGPT và gửi lại một lần, lần nữa vẫn lỗi mới báo.
      // Bài đã viết xong thì giữ, chỉ làm lại ảnh.
      resend = e is GptSendFailed && mounted && !web.cancelled && !_resent;
      final auto = !resend && _wentAway && _autoRetries < 1 && !web.cancelled;
      if (resend) {
        _resent = web.plain = true;
        say('ChatGPT chưa nhận lệnh hoặc đứng im, đang mở lại để gửi lại…');
      } else if (mounted && !web.cancelled) {
        setState(
          () => error = auto
              ? 'Màn hình tắt / app ra nền nên lần tạo bị gián đoạn. App sẽ tự thử lại khi bạn mở lại app…'
              : friendlyError(e).replaceFirst('Exception: ', ''),
        );
      }
      if (!web.cancelled && !resend) done = auto ? 'Tạo bài bị gián đoạn khi tắt màn hình. Bấm để mở app, app sẽ tự thử lại.' : 'Tạo bài bị lỗi. Bấm để mở app xem.';
      if (auto) {
        _autoRetries++;
        _retryOnBack = true;
      }
    } finally {
      _tick?.cancel();
      if (mounted) setState(() => running = false);
      await GptWebScreenBg.stop(done);
    }
    // Đã chuyển sang tài khoản khác (tài khoản cũ hết hạn mức): mở lại ChatGPT bằng tài khoản mới và làm tiếp.
    if (switchTo != null && mounted) {
      setState(() => account = switchTo);
      return retry();
    }
    if (resend && mounted) return retry();
    // Lỗi do rời app nhưng người dùng đã quay lại rồi: thử lại ngay.
    if (_retryOnBack && _foreground && mounted) {
      _retryOnBack = false;
      retry();
    }
  }

  /// Dự phòng khi app chưa nhận ra bài đã xong: người dùng bấm nút Sao chép dưới bài của ChatGPT rồi bấm nút này.
  Future<void> useCopied() async {
    final m = ScaffoldMessenger.of(context);
    final t = cleanWebAnswer((await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '');
    if (!mounted) return; // đã đóng màn hình trong lúc đọc bộ nhớ tạm
    if (!looksLikePost(t)) {
      m.showSnackBar(const SnackBar(content: Text('Chưa có bài trong bộ nhớ tạm: bấm nút Sao chép (2 ô vuông) ngay dưới bài của ChatGPT trước.')));
      return;
    }
    m.showSnackBar(const SnackBar(content: Text('Đã nhận bài vừa chép.')));
    if (running) {
      web.manual = t;
    } else {
      // Đã báo lỗi ở bước viết bài: dùng bài vừa chép rồi làm tiếp (tạo ảnh ngay trong đoạn chat đang mở).
      setState(() => text = t);
      run();
    }
  }

  /// Chép thông tin chẩn đoán (các lần app đọc trang ChatGPT) để gửi cho người sửa app.
  Future<void> copyDiag() async {
    final m = ScaffoldMessenger.of(context);
    final url = await web.c.currentUrl().catchError((_) => null);
    await Clipboard.setData(
      ClipboardData(
        text: jsonEncode({
          'banApp': version,
          'trang': url == null ? '' : Uri.parse(url).replace(query: '').toString(),
          'buoc': step,
          'loi': error,
          'nhatKy': web.diag,
          'chuCuoiTrang': web.diagPage,
        }),
      ),
    );
    m.showSnackBar(const SnackBar(content: Text('Đã chép chẩn đoán. Dán gửi cho Claude trong luồng chat.')));
  }

  Future<void> retry() async {
    sameChat = false;
    await web.load(image: widget.makeImage);
    await Future.delayed(const Duration(seconds: 2));
    run();
  }

  @override
  Widget build(BuildContext context) {
    final signed = account != null && account!.isNotEmpty;
    final banner = web.qwen && (widget.loginOnly || login)
        ? (signed
              ? '✓ Đã đăng nhập Qwen: $account. ${widget.loginOnly ? 'Bấm Xong để quay lại.' : 'Bấm Tiếp tục.'}'
              : login
              ? 'Qwen cần đăng nhập mới cho dùng tiếp. Đăng nhập bên dưới (nên dùng email; Google có thể chặn đăng nhập trong app), xong bấm Tiếp tục.'
              : 'Không đăng nhập vẫn dùng được Qwen ở chế độ khách. Đăng nhập (nên dùng email; Google có thể chặn đăng nhập trong app) nếu Qwen báo hết lượt.')
        : (widget.loginOnly || login) && signed
        ? '✓ Đã đăng nhập ChatGPT: $account. ${widget.loginOnly ? 'Bấm Xong để quay lại.' : 'Bấm Tiếp tục.'}'
        : widget.loginOnly
        ? 'Đăng nhập tài khoản ChatGPT bên dưới (email/mật khẩu, Microsoft hoặc Apple; Google có thể chặn đăng nhập trong app). '
              'Phiên đăng nhập được giữ trên máy, lần sau không cần đăng nhập lại.'
        : login
        ? 'Đăng nhập ChatGPT bên dưới (email/mật khẩu, Microsoft hoặc Apple; Google có thể chặn đăng nhập trong app). Xong bấm Tiếp tục.'
        : error.isNotEmpty
        ? error
        : step;
    final color = error.isNotEmpty
        ? Bs.redSoft
        : (widget.loginOnly || login)
        ? (signed ? Bs.greenSoft : Bs.amberSoft)
        : Bs.blueSoft;
    // Quay lại giữa chừng (vd. ảnh lỗi): vẫn mang bài đã viết về màn Đăng bài, không mất bài.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, text == null ? null : GptWebResult(text: text));
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text('${widget.loginOnly ? 'Đăng nhập ${web.name}' : web.name}${version.isEmpty ? '' : ' · bản $version'}'),
          actions: [
            if (widget.loginOnly)
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Xong'))
            else if (login || error.isNotEmpty)
              TextButton(onPressed: running
                    ? null
                    : login
                    ? run
                    : () {
                        _resent = false;
                        retry();
                      }, child: Text(login ? 'Tiếp tục' : 'Thử lại')),
          ],
        ),
        body: Column(
          children: [
            if (banner.isNotEmpty)
              Container(
                width: double.infinity,
                color: color,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    if (running) ...[const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)), const SizedBox(width: 10)],
                    Expanded(child: Text(banner, style: const TextStyle(fontSize: 13))),
                  ],
                ),
              ),
            if (running && !widget.loginOnly && !login)
              Builder(
                builder: (_) {
                  final p = progress(), n = widget.batchCount;
                  return Container(
                    color: Bs.surface,
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                    child: Column(
                      children: [
                        GenProgress(value: p, label: n > 1 ? 'Bài ${widget.batchIndex + 1}/$n' : 'Tiến trình'),
                        if (n > 1) ...[const SizedBox(height: 8), GenProgress(value: (widget.batchIndex + p) / n, label: 'Tổng $n bài')],
                      ],
                    ),
                  );
                },
              ),
            if (!widget.loginOnly && (running || error.isNotEmpty))
              Container(
                color: Bs.surface,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Wrap(
                  spacing: 4,
                  children: [
                    if (widget.postPrompt != null && text == null && !web.qwen) // chép tay chỉ cần khi app không đọc được trang ChatGPT
                      TextButton.icon(onPressed: useCopied, icon: const Icon(Icons.content_paste, size: 18), label: const Text('Dùng bài vừa chép')),
                    TextButton.icon(onPressed: copyDiag, icon: const Icon(Icons.bug_report_outlined, size: 18), label: const Text('Chép chẩn đoán')),
                  ],
                ),
              ),
            Expanded(
              child: Stack(
                children: [
                  WebViewWidget(controller: web.c),
                  // Qwen làm ngầm qua trang, lời nhắc không hiện trên trang: che trang đi cho khỏi tưởng app đứng im.
                  // Trang vẫn chạy bên dưới; lỗi hay cần đăng nhập thì trang hiện lại.
                  if (web.qwen && running && !login)
                    Positioned.fill(
                      child: ColoredBox(
                        color: Bs.surface,
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 12,
                              children: [
                                const Icon(Icons.auto_awesome, size: 40, color: Bs.blue),
                                Text('Qwen đang làm việc · ${DateTime.now().difference(_runAt).inSeconds} giây', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                                const Text(
                                  'App gửi lời nhắc thẳng cho Qwen nên lời nhắc không hiện trên trang Qwen. Vẽ ảnh thường mất 30 giây đến 2 phút, quá lâu app sẽ tự báo lỗi.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: Bs.text2, fontSize: 13),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
