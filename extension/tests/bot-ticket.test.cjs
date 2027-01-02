// Ảnh vé bot tự gửi (server/ticket.ts): vẽ được PNG thật, ảnh lỗi thì khách vẫn có QR trơn / tin chữ, màu và hình giống bản PC.
// TICKET_OUT=<thư mục> để ghi ảnh ra xem.
const assert=require('assert/strict'),fs=require('fs'),path=require('path'),root=path.join(__dirname,'../..');
process.env.SUPABASE_URL='https://db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';
const QR=process.env.TICKET_QR?fs.readFileSync(process.env.TICKET_QR):Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==','base64');
const FACE=process.env.TICKET_FACE?fs.readFileSync(process.env.TICKET_FACE):QR;let face=true,faces=[];
let site=true,uploads=[],sent=[],logs=[],qrUrl='';
const now=Date.now(),cfg=new Map([['od-start:77',String(now-36e5)]]);
const conv={page_id:'1',psid:'9',name:'Lan 𝓐𝓷𝓱 🌸',last_customer_at:new Date(now).toISOString(),flow:null};
const base={source:'service',pageKey:'1',psid:'9',pageName:'Shop',at:now-9e5,completedAt:now-9e5,status:'done'};
let vault={svc:{at:1,value:{apiKey:'',invoice:{bin:'970416',acc:'83301',holder:'NGUYEN HUU VAN',note:'Bảo hành 30 ngày'},packages:[{id:'a',name:'Facebook · Like bài viết',kind:'fixed',qty:1000,price:70000,serviceId:1}]}},quotes:{at:1,value:{items:[],gone:{}}},
  orders:{at:1,value:{gone:{},items:[{...base,id:'o1',providerOrderId:'501',svcStatus:'Completed',displayName:'Follow',link:'https://facebook.com/a',qty:1000,startCount:5}]}}};
global.fetch=async(url,o={})=>{url=String(url);const m=o.method||'GET',ok=x=>({ok:true,status:200,text:async()=>JSON.stringify(x),json:async()=>x}),bin=b=>({ok:true,status:200,arrayBuffer:async()=>new Uint8Array(b).buffer});
  if(url.startsWith('https://vanxharu.github.io/quan-ly-page/'))return site?bin(fs.readFileSync(path.join(root,url.split('/quan-ly-page/')[1]))):{ok:false,status:404};
  if(url.includes('vietqr')){qrUrl=url;return bin(QR);}
  if(/\/picture\?/.test(url)){faces.push(url);if(!face)throw Error('mất mạng');return bin(FACE);}
  if(url.includes('graph.facebook.com')){if(o.body instanceof FormData){const f=o.body.get('filedata');uploads.push({url,to:o.body.get('recipient'),message:JSON.parse(o.body.get('message')),png:Buffer.from(await f.arrayBuffer())});return ok({attachment_id:'T1',message_id:'x'});}
    if(url.includes('messages')&&o.body)sent.push(JSON.parse(o.body).message);return ok({message_id:'m'});}
  const t=new URL(url).pathname.split('/').pop(),q=new URL(url).searchParams;
  if(t==='logs'){logs.push(JSON.parse(o.body));return ok(null);}
  if(t==='page_tokens')return ok([{token:'pt'}]);if(t==='page_settings')return ok([{bot_enabled:true}]);if(t==='push_devices')return ok([{fb_user_id:'77'}]);
  if(t==='pages')return ok([{name:'Shop Tương Tác',picture:''}]);
  if(t==='conversations'){if(m==='GET')return ok([conv]);if(m==='PATCH')Object.assign(conv,JSON.parse(o.body));return ok([]);}
  if(t==='app_config'){if(m==='POST'){const b=JSON.parse(o.body);if(cfg.has(b.key))return ok([]);cfg.set(b.key,b.value);return ok([b]);}const k=(q.get('key')||'').slice(3);return ok(cfg.has(k)?[{value:cfg.get(k)}]:[]);}
  if(t==='vault_patch'){Object.assign(vault,JSON.parse(o.body).p_parts);return ok(true);}
  if(t==='user_vault'){if(m!=='GET'){Object.assign(vault,JSON.parse(o.body).data);return ok([]);}const sel=q.get('select');if(sel.startsWith('data,')||sel==='data')return ok([{data:structuredClone(vault)}]);
    const row={fb_user_id:'77'};for(const p of sel.split(',')){const k=p.split(':')[0];if(vault[k])row[k]=structuredClone(vault[k]);}return ok([row]);}
  return ok([]);};
const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];
const wh=require('../../server/fb-webhook.ts'),ad=require('../../server/fb-admin.ts');require.extensions['.ts']=ext;
const isPng=b=>{assert.equal(b.toString('latin1',1,4),'PNG');assert.equal(b.readUInt32BE(16),1080);return b;};
const out=(n,b)=>process.env.TICKET_OUT&&fs.writeFileSync(path.join(process.env.TICKET_OUT,n+'.png'),b);
const quote=async()=>{sent=[];uploads=[];logs=[];conv.flow={order:{cart:[{pkg:'a',name:'Like bài viết',link:'https://facebook.com/a',qty:1000,sell:70000}]}};
  await wh.handle({object:'page',entry:[{id:'1',messaging:[{sender:{id:'9'},recipient:{id:'1'},postback:{payload:'ORDER:quote',title:'x'}}]}]});};
(async()=>{
  // Phông tải không được: gửi ảnh QR trơn như trước, có ghi nhật ký.
  site=false;await quote();assert.match(sent[1].attachment.payload.url,/compact2\.png/);assert.equal(logs[0].detail.where,'quote_image');
  site=true;await quote();
  assert.deepEqual(sent.map(m=>m.attachment?.payload.attachment_id||m.attachment?.type||'text'),['template','T1','template'],'chữ có nút copy, ảnh vé, nút');
  assert.match(qrUrl,/amount=70000&addInfo=DV\w{6}&/,'QR đúng số tiền và mã');
  isPng(uploads[0].png);out('bao-gia',uploads[0].png);
  assert.match(faces.at(-1),/\/1\/picture\?width=200&access_token=pt$/,'ảnh đại diện đúng Page');
  // Không tải được ảnh đại diện: vẫn có vé (chữ cái đầu của tên Page).
  face=false;await quote();assert.equal(sent[1].attachment.payload.attachment_id,'T1');isPng(uploads[0].png);out('khong-avatar',uploads[0].png);face=true;
  // Đơn xong: tin chữ trước, ảnh sau; mỗi khách một ảnh.
  sent=[];uploads=[];logs=[];const r=await ad.orderWatch(now);assert.equal(r.notified,1);assert.match(sent[0].text,/HOÀN THÀNH/);assert.equal(uploads.length,0,'ảnh vẽ sau cùng');await ad.sendPics();
  assert.equal(uploads.length,2,'ảnh hoàn thành rồi ảnh cảm ơn');assert.equal(uploads[0].to,'{"id":"9"}');assert.equal(uploads[1].to,'{"id":"9"}');assert.equal(uploads[0].message.metadata,'mabot','bot nhận ra tin của mình, không tự tạm dừng');isPng(uploads[0].png);isPng(uploads[1].png);out('hoan-thanh',uploads[0].png);out('cam-on',uploads[1].png);
  // Ảnh lỗi: khách vẫn có tin chữ, không nhắn lại. Quá 3 khách: còn lại báo ở lượt sau.
  const f=global.fetch;global.fetch=async(u,o)=>o?.body instanceof FormData?{json:async()=>({error:{message:'x'}})}:f(u,o);
  vault.orders.value.items=[1,2,3,4].map(i=>({...base,id:'p'+i,providerOrderId:'60'+i,svcStatus:'Completed',displayName:'Like',qty:10}));
  sent=[];logs=[];assert.equal((await ad.orderWatch(now)).notified,3);await ad.sendPics();assert.equal(logs.filter(l=>l.detail.where==='ticket_image').length,3);
  assert.equal((await ad.orderWatch(now)).notified,1);assert.equal(sent.length,4);logs=[];await ad.sendPics();assert.equal(logs.filter(l=>l.detail.where==='ticket_image').length,2,'lượt vắng: ảnh hoàn thành + ảnh cảm ơn');global.fetch=f;
  // Cả 8 mẫu ảnh cảm ơn vẽ được, kể cả không có đơn / tên lạ; mã giới thiệu bỏ dấu.
  {const {thanksTicket,refCode}=await import('../../server/ticket.ts');assert.equal(refCode('Tuấn Khoa Nguyễn'),'TUANKHOA');assert.equal(refCode('Đạt'),'DAT');assert.equal(refCode('🌸'),'BANBE');
    const t={shop:'Tăng Tương Tác,Tăng Follow,Tăng Like FanPage giá Rẻ',who:'Tuan Khoa Nguyen',last:{name:'Tăng like bài viết',link:'https://facebook.com/1/posts/2',qty:300,id:'19249459'},n:3,qty:900,paid:60000,since:now};
    for(let i=0;i<8;i++){out('cam-on-'+(i+1),isPng(Buffer.from(await thanksTicket(t,i))));isPng(Buffer.from(await thanksTicket({shop:'',who:'Lan 𝓐𝓷𝓱 🌸'},i)));}}
  // Đơn hẹn giờ vừa lên: ảnh "Đã nhận tiền", không hiện tài khoản, không tải QR.
  qrUrl='';const placed=await ad.drawPlaced({pageName:'Shop',customer:{name:'Lan'},sell:70000,paidAmount:70000},[{displayName:'Follow',link:'https://tiktok.com/@a',providerOrderId:'77',items:[{qty:1000,price:70}]}],now)(await import('../../server/ticket.ts'));
  isPng(Buffer.from(placed));assert.equal(qrUrl,'');out('da-nhan',placed);
  const vip=await ad.drawPlaced({pageName:'Shop',customer:{name:'Lan'},sell:300000},[{displayName:'Vip like (Tăng like theo tháng)',link:'https://www.facebook.com/61550495772603',providerOrderId:'77',items:[{qty:100,price:3000}]}],now)(await import('../../server/ticket.ts'));isPng(Buffer.from(vip));out('vip',vip);
  // Các bảng chép phải giống hệt js/services.js.
  const T=fs.readFileSync(root+'/server/ticket.ts','utf8'),S=fs.readFileSync(root+'/js/services.js','utf8').replace(/^  /gm,'');
  for(const l of T.split('// ── chép y nguyên')[1].split('// ── hết đoạn chép')[0].split('\n').slice(1))assert.ok(S.includes(l),'khác js/services.js: '+l.slice(0,80));
  if(process.env.TICKET_OUT){const {quoteTicket,doneTicket}=await import('../../server/ticket.ts');
    const F='https://www.facebook.com/lan.nguyen',K='https://www.tiktok.com/@lan.nguyen/video/73',I='https://www.instagram.com/p/Cx12ab',Y='https://www.youtube.com/watch?v=Lan12',l=(displayName,link,qty,sell)=>({displayName,link,qty,sell}),inv=vault.svc.value.invoice;
    out('nhieu',await quoteTicket({payCode:'DVQWERTY',sell:22000000,expiresAt:now,customer:{name:'Lan <b>&'},pageName:'Shop Tăng Tương Tác Facebook TikTok',lines:[l('Follow cá nhân VIP',F,1000,70000),l('View video TikTok người dùng thật rất dài để thử xuống dòng',K,5000,50000),l('View',Y,1000,100000),l('Bình luận',I,10,5000)]},{...inv,holder:'NGUYEN THI HOANG PHUONG THAO VY'},'Ghi đúng nội dung chuyển khoản'));
    out('shopee',await quoteTicket({payCode:'DVQWERTY',sell:70000,expiresAt:now,lines:[l('Follow shop','https://shopee.vn/abc',1000,70000)]},{}));
    const d=(name,link,got=500,start=86)=>({name,link,qty:500,got,start,id:'501',at:now});
    out('ig',await doneTicket({shop:'Shop',who:'Lan',orders:[d('Follow',I)]}));out('tt',await doneTicket({shop:'Shop',who:'Lan',orders:[d('Tim video ❤️',K,320)]}));out('yt',await doneTicket({shop:'Shop',who:'Lan',orders:[d('View',Y,500,null)]}));
    out('mix',await doneTicket({shop:'Shop',who:'Lan',orders:[d('Follow',F),d('Tim video',K,320)]}));}
  console.log('PASS: bot ticket image');
})().catch(e=>{console.error(e);process.exitCode=1;});
