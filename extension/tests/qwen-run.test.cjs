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
  await new Promise(r => setTimeout(r, 0)); assert.strictEqual(calls.at(-1)[1].method, 'DELETE');
  // logged in
  calls = setup(sse([{ choices: [{ delta: { content: 'ok' } }] }]), { token: 'T' });
  await run('a', 't2t'); assert.strictEqual(calls[1][1].headers.authorization, 'Bearer T'); assert.strictEqual(JSON.parse(calls[1][1].body).chat_mode, 'normal');
  // image: canvas unavailable in node -> falls back to url
  calls = setup(sse([{ choices: [{ delta: { content: 'https://cdn.qwenlm.ai/a.png?key=1', phase: 'image_gen' } }] }]));
  assert.deepStrictEqual(await run('vẽ', 't2i'), { url: 'https://cdn.qwenlm.ai/a.png?key=1' });
  assert.strictEqual(JSON.parse(calls[2][1].body).size, '4:3');
  // login error
  setup(null, { chatResp: jres({ success: false, data: { code: 'Unauthorized', details: 'Please login first' } }, 401) });
  await assert.rejects(run('a', 't2t'), /^Error: QWEN_LOGIN/);
  // rate limit error inside stream
  setup(sse([{ success: false, data: { code: 'RateLimited', details: 'Bạn đã dùng hết lượt' } }]));
  await assert.rejects(run('a', 't2i'), /Qwen báo lỗi: Bạn đã dùng hết lượt/);
  console.log('ok');
})().catch(e => { console.error(e); process.exit(1); });
