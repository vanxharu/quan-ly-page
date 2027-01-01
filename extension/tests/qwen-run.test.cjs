// Qwen Chat trên Android (mobile/lib/gptweb.dart, qwenRun): đọc luồng trả lời, chế độ khách / đăng nhập, lỗi đăng nhập và hết lượt.
const fs=require('fs'),path=require('path');
const src=fs.readFileSync(path.join(__dirname,'../../mobile/lib/gptweb.dart'),'utf8'),a=src.indexOf("const qwenRun = r'''")+20,run=eval(src.slice(a,src.indexOf("''';",a)));
const assert = require('assert');
const sse = lines => ({ ok: true, status: 200, headers: { get: () => 'text/event-stream' }, body: { getReader() { const chunks = [Buffer.from(lines.map(l => 'data: ' + JSON.stringify(l)).join('\n\n') + '\n')]; return { read: async () => chunks.length ? { done: false, value: chunks.shift() } : { done: true } }; } } });
const jres = (o, status = 200) => ({ ok: status < 400, status, headers: { get: () => 'application/json' }, text: async () => JSON.stringify(o), json: async () => o });
function setup(stream, { token = '', chatResp } = {}) {
  const calls = [];
  global.location = { hostname: 'chat.qwen.ai' };
  global.localStorage = { getItem: () => token };
  global.window = {};
  global.fetch = async (u, o = {}) => { calls.push([u, o]); if (u === '/api/models') return jres({ data: [{ id: 'qwen-x' }] }); if (u === '/api/v2/chats/new') return chatResp || jres({ success: true, data: { id: 'c1' } });
    if (u.startsWith('/api/v2/chat/completions')) return stream; if (o.method === 'DELETE') return jres({}); throw Error('no ' + u); };
  return calls;
}
(async () => {
  let calls = setup(sse([{ 'response.created': {} }, { choices: [{ delta: { content: 'nghĩ', phase: 'think' } }] }, { choices: [{ delta: { content: 'Xin ', phase: 'answer' } }] }, { choices: [{ delta: { content: 'chào', phase: 'answer' } }] }]));
  assert.deepStrictEqual(await run('hi', 't2t'), { text: 'Xin chào' });
  const body = JSON.parse(calls[2][1].body); assert.strictEqual(body.chat_mode, 'guest'); assert.strictEqual(body.model, 'qwen-x'); assert.strictEqual(body.messages[0].content, 'hi');
  assert.ok(!calls[2][1].headers.authorization);
  assert.ok(calls[2][1].headers.version && /^[\x20-\x7E]+$/.test(calls[2][1].headers.timezone));
  await new Promise(r => setTimeout(r, 0)); assert.strictEqual(calls.at(-1)[1].method, 'DELETE');
  // logged in
  calls = setup(sse([{ choices: [{ delta: { content: 'ok' } }] }]), { token: 'T' });
  await run('a', 't2t'); assert.strictEqual(calls[1][1].headers.authorization, 'Bearer T'); assert.strictEqual(JSON.parse(calls[1][1].body).chat_mode, 'normal');
  // image: canvas unavailable in node -> falls back to url
  calls = setup(sse([{ choices: [{ delta: { content: 'https://cdn.qwenlm.ai/a.png?key=1', phase: 'image_gen' } }] }]));
  assert.deepStrictEqual(await run('vẽ', 't2i'), { url: 'https://cdn.qwenlm.ai/a.png?key=1' });
  assert.strictEqual(JSON.parse(calls[2][1].body).size, '4:3');
  assert.strictEqual(JSON.parse(calls[2][1].body).messages[0].size, '4:3');
  // login error
  setup(null, { chatResp: jres({ success: false, data: { code: 'Unauthorized', details: 'Please login first' } }, 401) });
  await assert.rejects(run('a', 't2t'), /^Error: QWEN_LOGIN/);
  // rate limit error inside stream
  setup(sse([{ success: false, data: { code: 'RateLimited', details: 'Bạn đã dùng hết lượt' } }]));
  await assert.rejects(run('a', 't2i'), /Qwen báo lỗi: Bạn đã dùng hết lượt/);
  console.log('ok');
  await more();
})().catch(e => { console.error(e); process.exit(1); });
async function more() {
  // model: ưu tiên model làm được việc này
  let calls = setup(sse([{ choices: [{ delta: { content: 'ok', phase: 'answer' } }] }]));
  global.fetch = (f => async (u, o) => u === '/api/models' ? jres({ data: [{ id: 'coder', info: { meta: { chat_type: ['t2t'] } } }, { id: 'draw', info: { meta: { chat_type: ['t2t', 't2i'] } } }] }) : f(u, o))(global.fetch);
  const s2 = sse([{ choices: [{ delta: { content: '![ảnh](https://cdn.qwenlm.ai/b.png?key=2)', phase: 'image_gen' } }] }]);
  calls = setup(s2); global.fetch = (f => async (u, o) => u === '/api/models' ? jres({ data: [{ id: 'coder', info: { meta: { chat_type: ['t2t'] } } }, { id: 'draw', info: { meta: { chat_type: ['t2t', 't2i'] } } }] }) : f(u, o))(global.fetch);
  assert.deepStrictEqual(await run('vẽ', 't2i'), { url: 'https://cdn.qwenlm.ai/b.png?key=2' }); // địa chỉ ảnh bọc trong Markdown
  assert.strictEqual(JSON.parse(calls.find(c => c[0] === '/api/v2/chats/new')[1].body).models[0], 'draw');
  // trả JSON báo lỗi (HTTP 200) thay cho luồng
  setup(jres({ success: false, data: { code: 'RateLimited', details: 'Hết lượt hôm nay' } }));
  await assert.rejects(run('a', 't2t'), /Qwen báo lỗi: Hết lượt hôm nay/);
  // khổ ảnh không nhận: gửi lại không kèm khổ
  let n = 0; calls = setup(null);
  global.fetch = (f => async (u, o) => u.startsWith('/api/v2/chat/completions') ? (calls.push([u, o]), n++ ? sse([{ choices: [{ delta: { content: 'https://cdn.qwenlm.ai/c.png', phase: 'image_gen' } }] }]) : jres({ success: false, data: { details: 'invalid size' } }, 400)) : f(u, o))(global.fetch);
  assert.deepStrictEqual(await run('vẽ', 't2i'), { url: 'https://cdn.qwenlm.ai/c.png' });
  const sent = calls.filter(c => c[0].startsWith('/api/v2/chat/completions')).map(c => JSON.parse(c[1].body).size);
  assert.deepStrictEqual(sent, ['4:3', undefined]);
  // luồng với content-type lạ vẫn đọc được; trả JSON không luồng (choices.message) cũng đọc được
  const odd = sse([{ choices: [{ delta: { content: 'chữ', phase: 'answer' } }] }]); odd.headers = { get: () => 'text/plain' };
  setup(odd); assert.deepStrictEqual(await run('a', 't2t'), { text: 'chữ' });
  setup(jres({ choices: [{ message: { content: 'một lần' } }] })); assert.deepStrictEqual(await run('a', 't2t'), { text: 'một lần' });
  // trang chống bot / trang lỗi HTML
  setup(jres({ ret: ['FAIL_SYS_USER_VALIDATE::Hệ thống bận'], data: { url: 'https://x/punish?x5secdata=1' } }));
  await assert.rejects(run('a', 't2t'), /Qwen đang chặn tạm/);
  setup(null, { chatResp: { ok: false, status: 502, headers: { get: () => 'text/html' }, text: async () => '<html><body>Bad gateway</body></html>' } });
  await assert.rejects(run('a', 't2t'), /^Error: Qwen báo lỗi: HTTP 502$/);
  setup(jres({ ret: ['RGV587_ERROR::SM::blocked'] }));
  await assert.rejects(run('a', 't2t'), /Qwen đang chặn tạm/);
  // khách hết lượt, Qwen mời đăng nhập: mở màn đăng nhập thay cho báo lỗi
  setup(sse([{ success: false, data: { code: 'Forbidden', details: 'Guest quota used up. Log in to continue.' } }]));
  await assert.rejects(run('a', 't2i'), /^Error: QWEN_LOGIN/);
  // luồng bị cắt giữa dòng, giữa chữ tiếng Việt nhiều byte, xuống dòng kiểu CRLF, không có dòng trống cuối
  const raw = Buffer.from(['data: ' + JSON.stringify({ choices: [{ delta: { content: 'Tiếng ', phase: 'answer' } }] }), 'data: ' + JSON.stringify({ choices: [{ delta: { content: 'Việt đủ dấu', phase: 'answer' } }] })].join('\r\n\r\n'));
  const pieces = []; for (let i = 0; i < raw.length; i += 7) pieces.push(raw.subarray(i, i + 7));
  setup({ ok: true, status: 200, headers: { get: () => 'text/event-stream' }, body: { getReader: () => ({ read: async () => pieces.length ? { done: false, value: pieces.shift() } : { done: true } }) } });
  assert.deepStrictEqual(await run('a', 't2t'), { text: 'Tiếng Việt đủ dấu' });
  setup(jres({ success: false, error: { code: 'X1' } }));
  await assert.rejects(run('a', 't2t'), /Qwen báo lỗi: \{"code":"X1"\}/);
  // luồng im lặng quá lâu: dừng, báo rõ đang chờ gì, không đứng mãi
  let stopped = false;
  global.window = {};
  calls = setup({ ok: true, status: 200, headers: { get: () => 'text/event-stream' }, body: { getReader: () => ({ read: () => new Promise(() => {}) }) } });
  const f0 = global.fetch; global.fetch = async (u, o) => { const r = await f0(u, o); if (o && o.signal) o.signal.addEventListener('abort', () => { stopped = true; }); return r; };
  await assert.rejects(run('vẽ', 't2i', { idle: 50, tick: 10 }), /Qwen không phản hồi sau 0 giây \(đang chờ ảnh, đã nhận 0 sự kiện\)/);
  assert.ok(stopped, 'huỷ yêu cầu khi hết hạn chờ');
  // máy chủ không trả lời khi tạo đoạn chat
  setup(null, { chatResp: new Promise(() => {}) });
  global.fetch = (f => async (u, o) => u === '/api/v2/chats/new' ? new Promise(() => {}) : f(u, o))(global.fetch);
  await assert.rejects(run('a', 't2t', { wait: 50 }), /Qwen không phản hồi sau 0 giây \(tạo đoạn chat\)/);
  // nhật ký từng bước
  global.window = {};
  setup(sse([{ 'response.created': { chat_id: 'c1' } }, { choices: [{ delta: { content: 'https://cdn.qwenlm.ai/d.png', phase: 'image_gen', status: 'typing' } }] }, { choices: [{ delta: { content: '', phase: 'image_gen', status: 'finished' } }] }]));
  await run('vẽ', 't2i');
  const log = global.window.__qlpQ.log.join('\n');
  for (const want of ['bắt đầu t2i', 'chế độ guest', 'chọn qwen-x', 'tạo đoạn chat: HTTP 200', 'gửi lời nhắc (khổ 4:3): HTTP 200', 'sự kiện #2 image_gen/typing', 'xong luồng: 3 sự kiện', 'có ảnh', 'app tự tải'])
    assert.ok(log.includes(want), 'nhật ký thiếu "' + want + '":\n' + log);
  // luồng chỉ có sự kiện đầu rồi im (như trên máy Văn): app tự hỏi đoạn chat và lấy ảnh ở đó
  const silent = () => { const first = [Buffer.from('data: ' + JSON.stringify({ 'response.created': { chat_id: 'c1' } }) + '\n\n')];
    return { ok: true, status: 200, headers: { get: () => 'text/event-stream' }, body: { getReader: () => ({ read: () => first.length ? Promise.resolve({ done: false, value: first.shift() }) : new Promise(() => {}) }) } }; };
  let asked = 0; calls = setup(silent());
  global.fetch = (f => async (u, o) => u === '/api/v2/chats/c1' && (!o.method || o.method === 'GET') ? (++asked < 2 ? jres({ data: { chat: { history: {} } } }) : { ok: true, status: 200, headers: { get: () => 'application/json' }, text: async () => '{"data":{"content":"https:\\/\\/x\\u0026","url":"https://cdn.qwenlm.ai/output/u/t2i/r/1.png?key=a\\u0026b=1"}}' }) : f(u, o))(global.fetch);
  assert.deepStrictEqual(await run('vẽ', 't2i', { tick: 10 }), { url: 'https://cdn.qwenlm.ai/output/u/t2i/r/1.png?key=a&b=1' });
  assert.ok(global.window.__qlpQ.log.join('\n').includes('lấy ảnh từ đoạn chat'));
  // Qwen giao việc vẽ kèm mã việc: hỏi trạng thái việc vẽ
  calls = setup(sse([{ 'response.created': {} }, { choices: [{ delta: { content: '', phase: 'image_gen', status: 'typing', extra: { wanx: { task_id: 'task-12345' } } } }] }]));
  let st = 0;
  global.fetch = (f => async (u, o) => u === '/api/v2/chats/c1' && (!o.method || o.method === 'GET') ? jres({ data: {} }) : u === '/api/v1/tasks/status/task-12345' ? jres(++st < 2 ? { data: { task_status: 'RUNNING' } } : { data: { task_status: 'SUCCEEDED', content: 'https://cdn.qwenlm.ai/output/u/t2i/r/2.png?key=z' } }) : f(u, o))(global.fetch);
  // luồng kết thúc mà chưa có ảnh nhưng có mã việc: vẫn chờ việc vẽ xong
  assert.deepStrictEqual(await run('vẽ', 't2i', { tick: 10 }), { url: 'https://cdn.qwenlm.ai/output/u/t2i/r/2.png?key=z' });
  assert.ok(global.window.__qlpQ.log.join('\n').includes('có mã việc vẽ task-12345'));
  // luồng đóng, không ảnh, không gì để chờ: báo lỗi sau hạn chờ chứ không treo
  setup(sse([{ choices: [{ delta: { content: 'Mình không vẽ được', phase: 'answer' } }] }]));
  global.fetch = (f => async (u, o) => u === '/api/v2/chats/c1' && (!o.method || o.method === 'GET') ? jres({ data: {} }) : f(u, o))(global.fetch);
  await assert.rejects(run('vẽ', 't2i', { tick: 10 }), /Mình không vẽ được/); // không chờ 3 phút
  console.log('ok 2');
}
