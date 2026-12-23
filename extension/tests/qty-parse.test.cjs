const assert = require('node:assert'), R = require('../../js/lib/inbox-rules.js');
const q = t => { const m = t.match(new RegExp(R.QTY + '\\s*(like|view)', 'i')); return m && R.parseQty(m[1], m[2], m[3]); };
for (const [t, n] of [['1.000 like', 1000], ['tăng 10,000 view', 10000], ['1.000.000 view', 1e6], ['2k like', 2000], ['1,5k like', 1500], ['1k5 like', 1500], ['1tr2 view', 1.2e6], ['500like', 500], ['1000 like', 1000], ['3 nghìn view', 3000]]) assert.equal(q(t), n, t);
const said = text => [{ isCustomer: true, text }];
assert.deepEqual(R.parseOrderHints(said('cho mình 1.000 like')).items.map(i => i.name), [(1000).toLocaleString('vi-VN') + ' like']);
// Dãy số trong link không phải số điện thoại; số thật vẫn nhận.
assert.equal(R.parseOrderHints(said('https://www.facebook.com/61550912345678')).phone, '');
assert.equal(R.parseOrderHints(said('sđt 0912 345 678')).phone, '0912345678');
console.log('qty-parse ok');
