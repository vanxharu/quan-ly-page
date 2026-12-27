// Đăng 3 nền tảng: mẫu prompt luôn kèm khung BÀI / BÌNH LUẬN n, và câu trả lời của AI tách đúng thành bài + các bình luận.
const fs=require('fs'),vm=require('vm'),assert=require('assert/strict');
const ctx={App:{tab(){}}};vm.createContext(ctx);vm.runInContext(fs.readFileSync(__dirname+'/../../js/social.js','utf8'),ctx);
const {fillPrompt,parseAI,PROMPTS}=ctx.App.social;
const p=fillPrompt(PROMPTS[0].text,{topic:'đề N5',link:'https://drive.google.com/x',nets:['threads','facebook'],parts:2});
assert.match(p,/về: đề N5/);assert.match(p,/https:\/\/drive\.google\.com\/x/);assert.match(p,/Threads, Facebook/);assert.match(p,/Viết 2 bình luận/);
assert.match(p,/BÀI:\n<nội dung bài>\nBÌNH LUẬN 1:\n<nội dung bình luận 1>\nBÌNH LUẬN 2:/);assert.doesNotMatch(p,/\{/,'all placeholders filled');
assert.doesNotMatch(fillPrompt('x {số bình luận}',{parts:0}),/BÌNH LUẬN/);
let r=parseAI('**BÀI:**\nTặng mn đề N5 nha\nhttps://drive.google.com/x\n\n### Bình luận 1:\nWeb luyện dịch\nhttps://momo.app\nBÌNH LUẬN 2: Phần ba');
assert.equal(r.post,'Tặng mn đề N5 nha\nhttps://drive.google.com/x');assert.deepEqual([...r.comments],['Web luyện dịch\nhttps://momo.app','Phần ba']);
r=parseAI('Bài đăng: một dòng\nBÌNH LUẬN:\n');assert.equal(r.post,'một dòng');assert.equal(r.comments.length,0,'empty comment dropped');
r=parseAI('Chỉ có chữ, không nhãn');assert.equal(r.post,'Chỉ có chữ, không nhãn');
r=parseAI('Đây là bài viết cho bạn:\nBÀI:\nNội dung');assert.equal(r.post,'Nội dung','lead-in line ignored');
console.log('social-compose ok');
// Ô ý tưởng: tách link, tự chọn kiểu bài.
{const {splitIdea,pickTemplate}=ctx.App.social,ids=['tang','ban','hoi'];
assert.deepEqual({...splitIdea('tặng đề N5 https://drive.google.com/x nha')},{link:'https://drive.google.com/x',topic:'tặng đề N5 nha'});
assert.deepEqual({...splitIdea('')},{link:'',topic:''});
assert.equal(pickTemplate('Áo thun cotton giá 99k',ids,'tang'),'ban');
assert.equal(pickTemplate('Mọi người học tiếng Nhật bằng app gì',ids,'tang'),'hoi');
assert.equal(pickTemplate('Học N5 mất bao lâu?',ids,'tang'),'hoi');
assert.equal(pickTemplate('Tài liệu N5 https://x.y',ids,'hoi'),'tang');
assert.equal(pickTemplate('Mẹo học kanji',ids,'hoi'),'hoi','no hint keeps default');
assert.equal(pickTemplate('bánh mì ngon',ids,'tang'),'tang','"bán" inside "bánh" is not a sale word');
assert.equal(pickTemplate('giá rẻ',['tang'],'tang'),'tang','missing template falls back');
console.log('social-idea ok');}
// Nhiều link: link 1 vào bài, link 2… vào từng bình luận (như mẫu chuỗi Threads).
{const {splitIdea,fillPrompt,PROMPTS}=ctx.App.social;
const i=splitIdea('tặng đề N5 https://a.vn/x và web luyện dịch https://b.vn/y');
assert.equal(i.link,'https://a.vn/x https://b.vn/y');assert.equal(i.topic,'tặng đề N5 và web luyện dịch');
const p=fillPrompt(PROMPTS[0].text,{topic:i.topic,link:i.link,parts:1});
assert.match(p,/link 1: https:\/\/a\.vn\/x; link 2: https:\/\/b\.vn\/y/);assert.match(p,/dòng riêng/);
console.log('social-links ok');}
