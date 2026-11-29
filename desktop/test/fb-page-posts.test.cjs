// Số Facebook và đọc bài từ HTML mẫu kiểu trang Facebook (chạy SCRAPE trong jsdom-less: chỉ kiểm hàm số + toPost).
const assert = require('assert/strict'), { fbNum, toPost } = require('../fb-page-posts');
assert.equal(fbNum('1.234'), 1234); assert.equal(fbNum('1,2K'), 1200); assert.equal(fbNum('3 N'), 3000); assert.equal(fbNum('2,5 Tr'), 2500000); assert.equal(fbNum('12'), 12); assert.equal(fbNum(''), null);
assert.equal(toPost({ reactions: 'Tất cả cảm xúc: 1,5K', comments: '23 bình luận', shares: '4 lượt chia sẻ' }).likes, 1500);
assert.equal(toPost({ reactions: 'All reactions: 87' }).likes, 87);
console.log('PASS: Facebook number parsing.');
