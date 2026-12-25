// Định dạng ngày giờ dùng lại bộ định dạng (đỡ giật bảng dài) phải ra đúng chữ như toLocaleString trước đây.
const test = require('node:test'), assert = require('node:assert'), fs = require('fs'), path = require('path');
const src = fs.readFileSync(path.join(__dirname, '../../js/core.js'), 'utf8');
const { fmtTime, fmtShort, fmtHour } = new Function(src.slice(src.indexOf('const dateFmt ='), src.indexOf('const money =')) + 'return { fmtTime, fmtShort, fmtHour };')();
const HM = { hour: '2-digit', minute: '2-digit' }, DM = { ...HM, day: '2-digit', month: '2-digit' };

test('ngày giờ giống toLocaleString', () => {
  for (const t of [1766600000000, '2026-12-25T00:05:00+0000', '2026-01-02T17:59:00Z', 'hỏng']) {
    assert.equal(fmtShort(t), new Date(t).toLocaleString('vi-VN', DM));
    assert.equal(fmtTime(t), new Date(t).toLocaleString('vi-VN', { ...DM, year: 'numeric' }));
    assert.equal(fmtHour(t), new Date(t).toLocaleTimeString('vi-VN', HM));
  }
  assert.equal(fmtTime(1766600000), fmtTime(1766600000000)); // giây của Facebook
  assert.equal(fmtTime(0), ''); assert.equal(fmtShort(null), '');
});
