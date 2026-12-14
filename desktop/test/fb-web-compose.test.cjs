// Đăng qua facebook.com: đọc lại ngày / giờ trong hộp Lên lịch (nhiều kiểu hiển thị Việt / Anh, 12h / 24h).
const assert = require('assert/strict'), { dateMatches, timeOf, hour12 } = require('../fb-web-compose');
const at = new Date(2026, 11, 14, 21, 5); // 14/12/2026 21:05
for (const v of ['14/12/2026', '14 thg 12, 2026', '14 Tháng 12, 2026', '12/14/2026', 'Dec 14, 2026', '14 December 2026']) assert.equal(dateMatches(v, at), true, v);
for (const v of ['', '15/12/2026', '14/11/2026', '14/12/2025', 'Nov 14, 2026']) assert.equal(dateMatches(v, at), false, v);
assert.equal(timeOf('21:05'), 21 * 60 + 5); assert.equal(timeOf('9:05 CH'), 21 * 60 + 5); assert.equal(timeOf('9:05 PM'), 21 * 60 + 5);
assert.equal(timeOf('12:30 SA'), 30); assert.equal(timeOf('12:30 CH'), 12 * 60 + 30); assert.equal(timeOf('abc'), null);
assert.deepEqual(hour12(0), { h: 12, pm: false }); assert.deepEqual(hour12(12), { h: 12, pm: true }); assert.deepEqual(hour12(21), { h: 9, pm: true });
console.log('PASS: facebook.com schedule date/time parsing.');
