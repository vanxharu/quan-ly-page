// Hộp "Lựa chọn lịch đăng" (facebook.com 12/2026): ô Ngày / Thời gian chỉ có nhãn chữ cạnh ô, không có aria-label.
const assert = require('assert/strict'), { chromium } = require('playwright'), { readScheduler } = require('../fb-web-compose');
(async () => {
  const b = await chromium.launch(), p = await b.newPage();
  await p.setContent(`<div role="dialog"><div><div><span>Ngày</span><input value="15 Tháng 12, 2026"></div></div>
    <div><div><span>Thời gian</span><input value="00:00"></div></div></div>`);
  const r = await p.evaluate(`(${readScheduler})()`);
  assert.equal(r.date, true); assert.equal(r.dateVal, '15 Tháng 12, 2026'); assert.equal(r.time, true); assert.equal(r.timeVal, '00:00');
  await b.close(); console.log('PASS: facebook.com schedule dialog labels.');
})().catch(e => { console.error(e); process.exit(1); });
