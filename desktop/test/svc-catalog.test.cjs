// Danh mục web: nhóm VIP chỉ có ở menu trái (không có trong /bang-gia) vẫn được đọc; ô máy chủ tên khác vẫn nhận.
const assert = require('assert/strict'), { readCatalog, parseGroupPage } = require('../svc-catalog');
const pages = {
  '/bang-gia': '<a href="/dich-vu/facebook-like">Like</a>',
  '/dich-vu/facebook-like': '<a href="/dich-vu/facebook-like">Like</a><a href="/dich-vu/facebook-vip-like">Vip like</a><h4 class="mb-sm-0">Like</h4><input type="radio" name="service" value="1" data-name="Like VN" data-rate="20">',
  '/dich-vu/facebook-vip-like': '<h4 class="mb-sm-0">VIP LIKE</h4><input type="radio" name="server" data-id="6818" data-name="Facebook vip like | 5 bài / ngày" data-rate="1080" data-status="active"><input type="text" name="link">',
};
(async () => {
  const list = await readCatalog('https://x', async u => { const p = u.replace('https://x', ''); if (!(p in pages)) throw Error(404); return pages[p]; });
  assert.deepEqual(list.map(x => x.id).sort(), ['1', '6818']);
  const v = list.find(x => x.id === '6818'); assert.equal(v.platform, 'Facebook'); assert.equal(v.rate, 1080); assert.equal(v.group, 'VIP LIKE');
  assert.equal(parseGroupPage('<input name="link" value="x"><input name="qty" value="5">', '/dich-vu/a').length, 0, 'other inputs ignored');
  console.log('PASS: web catalog reads VIP groups from the side menu and differently named server inputs.');
})().catch(e => { console.error(e); process.exitCode = 1; });
