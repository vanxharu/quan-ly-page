// Ảnh gửi khách kiểu vé tàu: số tiền, số tài khoản, nội dung CK phải hiện đủ; chưa xong hết đơn thì không hiện 100%.
const fs=require('fs'),vm=require('vm'),assert=require('assert/strict');
const src=fs.readFileSync(__dirname+'/../../js/services.js','utf8').replace('App.services = {','App.image = invoiceImage; App.text = [shortText, invoiceText, nudgeText0]; App.copy = payCopy; App.warr = warrantyImage; App.theme = tkTheme; App.services = {');
global.window={};global.MetaAIProtocol={};require('../../js/lib/pure.js');
let drawn=[];
const pen=()=>new Proxy({font:''},{get:(t,k)=>k in t?t[k]:k==='measureText'?s=>({width:String(s).length*Number(/ (\d+)px/.exec(t.font)[1])*.6}):k==='createLinearGradient'?()=>({addColorStop(){}}):k==='fillText'?s=>drawn.push(String(s)):()=>{},set:(t,k,v)=>(t[k]=v,true)});
const ctx=vm.createContext({Path2D:class{},DB:{get:async(k,f)=>k==='shopOrdersV1'?[{id:'a',providerOrderId:'501'},{id:'b',warrantyFor:'a',providerOrderId:'900'}]:f,set:async()=>{}},App:{tab:()=>{},tabs:{},current:()=>'',pageById:()=>null,pageAvatarUrl:()=>''},Pure:window.Pure,window:{},setInterval:()=>{},setTimeout:()=>{},
  fetch:async()=>({ok:false}),money:v=>Math.round(v).toLocaleString('vi-VN')+'đ',fmtTime:()=>'05:52 23/12/2026',
  document:{fonts:{load:async()=>[]},createElement:()=>({getContext:pen,toDataURL:()=>'data:image/png;base64,'})},URL});
vm.runInContext(src,ctx);
const draw=async(o,kind,inv={})=>{drawn=[];const r=await ctx.App.image({customer:{name:'Lan'},payCode:'DV1234',...o},inv,kind);return{r,t:new Set(drawn)};};
(async()=>{
  const acc='19012345678901234567',q=await draw({displayName:'Follow',link:'https://facebook.com/a',qty:1000,sell:123456789,paidAmount:50000000},'quote',{bin:'970422',acc,holder:'NGUYEN VAN A'});
  for(const s of [acc,'NGUYEN VAN A','DV1234','Còn phải trả','73.456.789đ','123.456.789đ'])assert.ok(q.t.has(s),'quote shows '+s);
  assert.equal(q.r.qrMissing,true,'QR load failure is reported');
  assert.ok(!(await draw({displayName:'Follow',qty:1,sell:5000},'paid',{bin:'970422',acc})).t.has(acc),'no bank details once paid');
  // Tin riêng để khách nhấn giữ là chép đúng: chỉ khi còn phải thu tiền và đã có tài khoản.
  {const o={payCode:'DV1234',displayName:'Follow',qty:1,sell:5000,customer:{name:'Lan'}},inv={bin:'970422',acc:' 0123 '},[short,full]=ctx.App.text;
  assert.deepEqual([...ctx.App.copy(o,inv,'quote')],['0123','DV1234']);assert.equal(ctx.App.copy(o,inv,'paid').length,0);assert.equal(ctx.App.copy(o,{},'quote').length,0);
  for(const f of [short,full]){for(const s of ctx.App.copy(o,inv,'quote'))assert.ok(f(o,inv,'quote').includes(s));assert.match(f(o,inv,'quote'),/2 tin bên dưới/);assert.doesNotMatch(f(o,inv,'paid'),/2 tin bên dưới/);assert.doesNotMatch(f(o,{},'quote'),/2 tin bên dưới/);}}
  const ln=(remains,status)=>({displayName:'Like',qty:1000,order:{qty:1000,startCount:0,remains,status}});
  assert.ok((await draw({lines:[ln(0,'done'),ln(1,'shipping')]},'progress')).t.has('99%'),'not 100% while one order still runs');
  assert.ok((await draw({lines:[ln(0,'done'),ln(0,'done')]},'done')).t.has('Đã chạy đủ'));
  const pt=(await draw({lines:[ln(0,'done'),{...ln(400,'done'),order:{...ln(400,'done').order,svcStatus:'Partial'}},{...ln(9,'cancelled'),displayName:'Huỷ'}]},'done')).t;
  for(const s of ['80%','600 / 1.000','Một phần'])assert.ok(pt.has(s),'partial order shows real count '+s);
  assert.ok(!pt.has('100%')||!pt.has('Đã chạy đủ'));assert.ok(!pt.has('Huỷ'),'cancelled order is not drawn');
  // Gói VIP: không ghi "đơn đang chạy", không vẽ tiến độ 0%; hết hạn thì không hứa bài mới tự lên.
  {const v={displayName:'Vip like (Tăng like theo tháng)',qty:100,sell:300000,at:Date.now(),status:'new',svcStatus:'Pending',providerOrderId:'19',customer:{name:'Lan'}},[short,full,nudge]=ctx.App.text,img=async k=>[...(await draw(v,k)).t].join('|');
  for(const t of [short(v,{},'paid'),full(v,{},'paid'),full(v,{},'progress')]){assert.doesNotMatch(t,/đơn đang chạy/);assert.match(t,/bài mới sẽ tự lên/);}
  assert.match(await img('paid'),/đang được kích hoạt/);assert.doesNotMatch(await img('progress'),/0%|Chạy xong/);
  assert.match(nudge({kind:'ask'},v,100,0,'Vip like','').text,/100 like \/ bài mới/);
  assert.doesNotMatch(full({...v,svcStatus:'Completed',vipEnd:1},{},'progress'),/bài mới sẽ tự lên/);
  // Đơn từ app Android không lưu hạn: tính từ ngày tạo.
  assert.match(full({...v},{},'progress'),/Chờ kích hoạt · còn (28|29|30|31) ngày/);
  assert.match(short({...v,displayName:'Follow'},{},'paid'),/đơn đang chạy/);}
  const long='Tăng Tương Tác,Tăng Follow,Tăng Like Facebook TikTok Uy Tín';
  assert.ok([...(await draw({displayName:'Follow',qty:1,sell:5000,pageName:long},'quote')).t].join(' ').includes(long),'long Page name is not cut');
  const warr=async(items,kind)=>{drawn=[];await ctx.App.warr({at:1,name:'Lan',items},kind);return drawn;};
  const bu={link:'https://facebook.com/a',name:'Follow BH 30 ngày',qty:300,refill:[],bu:['b']},rf={...bu,qty:0,refill:['a'],bu:[]};
  const one=await warr([bu],'got');for(const s of ['Bảo hành','+300','#501','Đang bù'])assert.ok(one.includes(s),'warranty shows '+s);assert.ok(!one.join().includes('900'),'mã đơn cũ, không phải mã đơn bù');
  assert.ok((await warr([bu,rf],'got')).includes('2 link'));
  for(const k of ['auto','done'])assert.doesNotMatch((await warr([rf],k)).join('|'),/bảo hành|\bBH\b/i,'ảnh app tự gửi không nhắc bảo hành');
  // Nền, logo theo nền tảng; hình theo dịch vụ.
  const th=(...a)=>{const r=ctx.App.theme(a.map(([name,link])=>({name,link})));return [r.bg,r.logos.join(),r.icon].join(' ');};
  assert.equal(th(['Tim video','https://vt.tiktok.com/x']),'#010101 tiktok tim');
  assert.equal(th(['Facebook · Follow cá nhân · VIP','100012345']),'#1877F2 facebook follow','link chỉ là UID: xem tên dịch vụ');
  assert.equal(th(['View','https://youtu.be/a'],['Mắt live 60 phút','https://youtube.com/live/b']),'#E00000 youtube ');
  assert.equal(th(['Like','https://fb.com/a'],['Like','https://instagram.com/p/b']),'#1B2A5C facebook,instagram like');
  assert.equal(th(['Follow shop','https://shopee.vn/a']),'#DCE7FF  follow','nền tảng chưa có mẫu: vé xanh dương như trước');
  for(const [n,k] of [['Bình luận Like','cmt'],['Mắt live','live'],['Tim live','tim'],['View story','view'],['Thành viên nhóm','follow'],['Share','share']])assert.equal(ctx.App.theme([{name:n}]).icon,k,n);
  console.log('PASS: ticket image: money, account and transfer note whole, bank block only when payable, 100% only when all done.');
})().catch(e=>{console.error(e);process.exitCode=1;});
