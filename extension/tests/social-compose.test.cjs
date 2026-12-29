// Đăng 3 nền tảng: mẫu prompt luôn kèm khung BÀI / BÌNH LUẬN n, và câu trả lời của AI tách đúng thành bài + các bình luận.
const fs=require('fs'),vm=require('vm'),assert=require('assert/strict');
const ctx={App:{tab(){}}};vm.createContext(ctx);vm.runInContext(fs.readFileSync(__dirname+'/../chatgpt-connector/protocol.js','utf8'),ctx);vm.runInContext(fs.readFileSync(__dirname+'/../../js/social.js','utf8'),ctx);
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
assert.ok(fillPrompt('mẫu tự sửa',{nets:['threads']}).includes(vm.runInContext('MetaAIProtocol.SAFE_POST',ctx)));
console.log('social-compose ok');
// Viết riêng từng nơi: phong cách riêng + tách theo nhãn nơi; Instagram không còn địa chỉ link.
{const {parseNets,fillPrompt}=ctx.App.social,nets=['facebook','threads','instagram'],q=fillPrompt('x',{nets,parts:1});
for(const n of nets)assert.match(q,new RegExp('=== '+n.toUpperCase()+' ===\nBÀI:'));
assert.match(q,/link ở trang cá nhân/);assert.doesNotMatch(fillPrompt('x',{nets:['threads']}),/===/);
const o=parseNets('Đây nhé\n**=== FACEBOOK ===**\nBÀI:\nA\n#threads\nBÌNH LUẬN 1:\nhttps://a.vn\n### Threads:\nBÀI:\nB\nINSTAGRAM\nBÀI:\nC https://a.vn/x',nets);
assert.equal(o.facebook.post,'A\n#threads');assert.equal(o.facebook.comments[0],'https://a.vn');assert.equal(o.threads.post,'B');assert.equal(o.instagram.post,'C link ở trang cá nhân');
assert.equal(Object.keys(parseNets('BÀI:\nchung',nets)).length,0);assert.equal(parseNets('BÀI:\nmột',['threads']).threads.post,'một');
console.log('social-nets ok');}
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
// Đăng: xong hết rồi đăng lại đúng nội dung cũ thì phải đăng thật; Threads rớt mạng lúc gửi thì bỏ chọn, không gửi lại.
(async()=>{const els={},$=id=>els[id]||={value:'',checked:false,disabled:false,textContent:'',replaceChildren(){this.log=[];},append(x){(this.log||=[]).push(x.textContent);}};
let tab,published=0,srv=0,lost=false;
const c={URL,Blob,Date,Promise,Set,Array,Object,$,toast(){},h:(t,p)=>p||{},fmtTime:String,DB:{del:async()=>{},set:async()=>{},get:async()=>null},fileToDataUrl:async()=>'',api:async()=>({}),
  App:{withZaloLine:(t,link=true)=>`${t}|${link?'link':'số'}`,tab:(n,t)=>{tab=t;},userToken:'T',selected:()=>[{id:'1',name:'A',access_token:'x'}],publish:async()=>({id:'1_'+ ++published}),metaLink:()=>null,metaPostUrl:String,
    server:{call:async()=>{srv++;if(lost)throw new Error('Failed to send a request to the Edge Function');return{posts:[{provider:'threads',status:'published'}]};}}}};
vm.createContext(c);vm.runInContext(fs.readFileSync(__dirname+'/../../js/social.js','utf8'),c);
Object.assign(tab,{form(){},refresh(){},applyDefaults(){}});
const go=async()=>{$('soText').value='Chào buổi sáng';$('soOnfacebook').checked=$('soOnthreads').checked=true;await tab.send($('soGo'));};
await go();await go();assert.equal(published,2,'same text posted again after a full success');assert.equal(srv,2);
lost=true;await go();assert.equal($('soOnthreads').checked,false);assert.match($('soLog').log.join(),/có thể đã lên/);
$('soOnfacebook').checked=true;await tab.send($('soGo'));assert.equal(published,3,'Page already done is skipped on retry');assert.equal(srv,3);
// Bài riêng từng nơi: mỗi nơi nhận đúng bài + bình luận của mình.
lost=false;const calls=[],fb=[];
c.App.server.call=async(a,b)=>{calls.push(b);return{posts:b.providers.map(p=>({provider:p,status:'published'}))};};
c.App.publish=async(pg,text)=>{fb.push(text);return{id:'1_9'};};c.api=async(u,b)=>{fb.push(b.message);};
tab.drawComments=()=>{};
for(const n of ['facebook','threads','instagram'])$('soOn'+n).checked=true;$('soAuto').checked=true;
tab.fill('=== FACEBOOK ===\nBÀI:\nBài FB\nBÌNH LUẬN 1:\nhttps://a.vn\n=== THREADS ===\nBÀI:\nBài TH https://a.vn\nBÌNH LUẬN 1:\ncm TH\n=== INSTAGRAM ===\nBÀI:\nBài IG\nBÌNH LUẬN 1:\nxem https://a.vn');
assert.equal($('soText').value,'Bài FB');tab.stash();tab.load('threads');$('soText').value+=' sửa';
assert.match((await (async()=>{let m='';c.toast=x=>{m=x;};await tab.send($('soGo'));return m;})()),/Instagram bắt buộc có ảnh/);
assert.equal(calls.length,0,'nothing is sent when one place is not ready');
$('soOninstagram').checked=false;await tab.send($('soGo'));
assert.deepEqual(calls.map(x=>[x.providers.join(),x.text,x.comments.join()]),[['threads','Bài TH https://a.vn sửa|link','cm TH']]);assert.deepEqual(fb,['Bài FB','https://a.vn']);
$('soText').value='X';assert.equal(tab.netText('threads',['threads']),'X|link');assert.equal(tab.netText('instagram',['instagram']),'X|số');$('soKind').value='story';assert.equal(tab.netText('instagram',['instagram']),'X','story không có dòng Zalo');
console.log('social-send ok');})().catch(e=>{console.error(e);process.exit(1);});
