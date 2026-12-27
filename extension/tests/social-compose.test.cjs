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
