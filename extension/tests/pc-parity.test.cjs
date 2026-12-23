// Tính năng mang từ app Android sang PC: khớp quy tắc bot, khớp nhãn, so kỳ, kế hoạch tuần, nhật ký hoạt động, bài máy chủ giữ lịch.
const fs = require('fs'), vm = require('vm'), assert = require('assert');
const read = f => fs.readFileSync(__dirname + '/../../js/' + f, 'utf8');
const same = (a, b) => assert.deepEqual(JSON.parse(JSON.stringify(a)), b);
const w = { URL, MetaAIProtocol: {} }; w.window = w; vm.runInNewContext(read('lib/pure.js'), w); const { Pure } = w;

const R = (id, o) => ({ id, enabled: true, priority: 0, match: 'contains', keywords: [], ...o });
const rules = [R('all'), R('gia', { priority: 1, keywords: ['giá'] }), R('gia-page', { priority: 1, keywords: ['Giá'], page_id: '1' }), R('ck', { priority: 6, keywords: ['đã  chuyển'] }), R('off', { priority: 9, enabled: false }), R('exact', { priority: 8, match: 'exact', keywords: ['alo'] })];
const hit = (t, at) => Pure.matchRule(rules, t, at).id;
assert.equal(hit('GIÁ sao', { pageId: '1' }), 'gia-page'); assert.equal(hit('giá sao', { pageId: '2' }), 'gia'); assert.equal(hit('mình đã chuyển, giá đúng chưa', {}), 'ck');
assert.equal(hit('alo shop', {}), 'all'); assert.equal(hit(' Alo ', {}), 'exact');

same(Pure.mergeLabels(['A'], ['b'], undefined), { labels: ['A', 'b'], gone: [], add: ['A'], remove: [] }); // lần đầu: gộp, không gỡ gì
same(Pure.mergeLabels(['A', 'B'], ['A'], ['A', 'B']), { labels: ['A'], gone: ['B'], add: [], remove: [] }); // gỡ trên Business Suite
same(Pure.mergeLabels(['A'], ['A', 'B'], ['A', 'B']), { labels: ['A'], gone: [], add: [], remove: ['B'] }); // gỡ trong app
same(Pure.mergeLabels(['VIP'], ['vip'], undefined), { labels: ['VIP'], gone: [], add: [], remove: [] }); // khác chữ hoa: cùng một nhãn

same(Pure.periodChange([1, 1, 2, 2], 2), { cur: 4, prev: 2, pct: 100 }); same(Pure.periodChange([10, 12, 15, 20], 2, true), { cur: 8, prev: 2, pct: 300 }); assert.equal(Pure.periodChange([5], 7).pct, null);

const from = new Date(2026, 11, 20), at = (d, hr = 9) => new Date(2026, 11, d, hr).getTime();
const plan = Object.fromEntries(Pure.weekPlan(from, { posts: [at(21), at(19)], ads: null, stories: [at(27, 0)], instagram: false, msg: { days: ['2026-12-19', '2026-12-20'], started: [9, 10], replied: [0, 9] }, visits: ['2026-12-23'] }).map(x => [x.id, x]));
assert.equal(plan.ad.ok, null); assert.equal(plan.post.ok, null); assert.match(plan.post.note, /Đã đăng 1 bài/); assert.equal(plan.story.ok, false); assert.equal(plan.ig.ok, false); assert.equal(plan.reply.ok, true); assert.equal(plan.visit.ok, true);

(async () => {
  const calls = [], App = { tab() {}, userToken: 'u', pageById: id => id === '1' ? { id: '1', access_token: 't' } : null, services: { dropAutoOwn: async id => calls.push('auto ' + id) },
    server: { call: async (a, b) => { calls.push(`${a} ${b.op}`); return { posts: [{ post_id: '1_5', page_id: '1', publish_at: '2026-12-24T00:00:00Z', status: 'error', error: 'hết hạn' }, { post_id: '9_1', page_id: '9' }] }; } } };
  const ctx = { App, FormData, window: {}, DB: { get: async (k, d) => d, set: async () => {} }, fmtTime: String, console, pool: (l, n, f) => Promise.all(l.map(f)), api: async (p, x, m) => { calls.push(`${m} ${p}`); return { message: 'nội dung' }; } };
  vm.runInNewContext(read('pagekit.js'), ctx);
  const [p, ...rest] = await App.serverPosts(); assert.equal(rest.length, 0, 'Page không quản lý thì bỏ'); assert.equal(p.failed, 'hết hạn'); assert.equal(p.message, 'nội dung'); assert.equal(p.scheduled_publish_time, Date.parse('2026-12-24T00:00:00Z') / 1000);
  calls.length = 0; await App.dropScheduled(p); assert.deepEqual(calls, ['post_schedule cancel', 'DELETE /1_5', 'auto 1_5'], 'bỏ lịch máy chủ trước rồi mới xoá bài');
  const kind = (path, params, method = 'POST') => App.activityOf(path, params, method, '1')?.[0] || null;
  assert.equal(kind('/55_6/comments', { message: 'a' }), 'reply'); assert.equal(kind('/1/messages', { recipient: { id: '3' } }), null, 'tin nhắn thường không ghi'); assert.equal(kind('/1/messages', { recipient: { comment_id: 'c' }, message: { text: 'x' } }), 'private');
  assert.equal(kind('/1_5', {}, 'DELETE'), 'delete'); assert.equal(kind('/L9/label', { user: '3' }, 'DELETE'), null); assert.equal(kind('/1/photos', { published: 'false' }), null, 'ảnh tải ẩn không phải bài'); assert.equal(kind('/1/photos', { published: false, scheduled_publish_time: 5 }), 'schedule');
  assert.equal(kind('/1/video_reels', { upload_phase: 'start' }), null); assert.equal(kind('/1/video_reels', { upload_phase: 'finish' }), 'post'); assert.equal(kind('/1_5', { message: 'm' }), 'edit'); assert.equal(kind('/c1', { is_hidden: false }), 'hide');
  console.log('pc-parity ok');
})().catch(e => { console.error(e); process.exit(1); });
