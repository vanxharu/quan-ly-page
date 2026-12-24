// PC: mất kết nối đúng lúc tạo đơn (hoặc điện thoại / máy chủ đã ghi "chưa rõ", hoặc app tắt giữa chừng) thì không tự tạo lại đơn lần hai;
// Baostar đã nhận mà máy chưa ghi được đơn thì bấm lại chỉ ghi, không tạo thêm.
const fs=require('fs'),vm=require('vm'),assert=require('assert/strict');
global.window={};global.MetaAIProtocol={};require('../../js/lib/pure.js');const Pure=window.Pure;
const db={},els=[],asked=[];let reply,yes=()=>true,failSet=0,adds=0;
const el=(tag,p={},...kids)=>{const e={tag,dataset:{},children:kids,style:{},classList:{add(){},remove(){},toggle(){}},append(...k){this.children.push(...k);},replaceChildren(...k){this.children=k;},querySelector:()=>null,querySelectorAll:()=>[],
  addEventListener(){},remove(){},showModal(){this.open=true;},close(){this.open=false;},...p};els.push(e);return e;};
const ctx=vm.createContext({h:el,$:()=>null,toast(){},local:{get:()=>null,set(){}},uid:p=>p+Math.random().toString(36).slice(2),money:n=>n+'đ',fmtTime:String,confirm:t=>{asked.push(t);return yes(t);},
  DB:{get:async(k,f)=>structuredClone(db[k]??f),set:async(k,v)=>{if(k==='shopOrdersV1'&&failSet){failSet--;throw Error('ổ đĩa đầy');}db[k]=structuredClone(v);}},
  App:{tab(){},tabs:{},current:()=>'',pages:[],listeners:{}},Pure,crypto,console,setInterval(){},setTimeout:f=>{setImmediate(f);return 0;},clearTimeout(){},
  document:{getElementById:()=>null,querySelector:()=>null,querySelectorAll:()=>[],createElement:el,body:el('body'),addEventListener(){}},addEventListener(){},
  window:{metaDesktop:{svcApi:async({body})=>{if(body.action==='add'){adds++;return reply(body);}return {status:200,json:body.action==='balance'?{balance:'9',currency:'USD'}:{}};}}},
  Date,JSON,Number,String,Object,Array,Math,URL,Error,Promise,Map,Set,RegExp,Intl,structuredClone});
vm.runInContext(fs.readFileSync(__dirname+'/../../js/services.js','utf8'),ctx);
process.on('unhandledRejection',()=>{}); // khung hoá đơn mở sau khi tạo xong cần canvas thật, không thử ở đây
const S=ctx.App.services.remote,ok=()=>({status:200,json:{order:900+adds}}),lost={error:'Không gọi được API dịch vụ: net::ERR_CONNECTION_RESET'};
const reset=(line={},q={})=>{adds=0;asked.length=0;yes=()=>true;db.svcSettingsV1={apiKey:'K'};db.shopOrdersV1=[];
  db.svcServicesV1={at:Date.now(),list:[{id:'7',name:'Follow',category:'Follow',rate:1,min:10,max:9999}]};
  db.svcQuotesV1=[{id:'q',payCode:'DV1',at:Date.now(),state:'paid',sell:100,paidAmount:100,customer:{},lines:[{id:'a',serviceId:'7',displayName:'Follow',link:'https://www.facebook.com/x',qty:100,sell:100,cost:10,...line}],...q}];};
const auto=()=>S.payAndCreate('q'),line=()=>db.svcQuotesV1[0]?.lines[0];
// Bấm tay nút "Tạo / Thử lại" của khung vừa mở.
const click=()=>els.filter(e=>e.tag==='button'&&/^(Tạo|Thử lại) \d+ đơn/.test(e.textContent||'')).at(-1).onclick();
(async()=>{
  reset();reply=()=>lost;let r=await auto();assert.equal(r.fail,1);assert.match(r.last,/Chưa rõ/);assert.ok(line().uncertain);assert.equal(adds,1);
  reply=ok;r=await auto();assert.deepEqual([r.ok,r.fail,r.total],[0,1,1],'tự tạo: bỏ qua, báo lỗi');assert.match(r.last,/Chưa rõ/);assert.equal(adds,1);
  yes=t=>!/Có thể đã tạo/.test(t);await click();assert.equal(adds,1,'chủ shop bấm Huỷ');
  yes=()=>true;await click();assert.equal(adds,2,'xem rồi, đồng ý');assert.equal(db.shopOrdersV1.length,1);assert.equal(db.svcQuotesV1.length,0);
  // Trả lời không báo lỗi mà thiếu mã đơn (máy chủ web lỗi 500): cũng là chưa rõ, bấm lại phải hỏi trước.
  for(const json of [{message:'Server Error'},{success:true,data:{}},{order:0},{order:'0'},{order:''},null]){reset();reply=()=>({status:500,json});await auto();assert.ok(line().uncertain,'thiếu mã đơn: '+JSON.stringify(json));reply=ok;await auto();assert.equal(adds,1,'tự tạo không thử lại');}
  yes=t=>!/Có thể đã tạo/.test(t);await click();assert.equal(adds,1);
  reset();reply=()=>({status:200,json:{success:true,data:{order_id:77}}});assert.equal((await auto()).ok,1);assert.equal(db.shopOrdersV1[0].providerOrderId,'77');reply=ok;
  reset({uncertain:5});r=await auto();assert.equal(adds,0,'cờ do điện thoại / máy chủ ghi');assert.equal(asked.length,0,'tự tạo không hiện hộp hỏi');
  reset({},{creatingAt:Date.now()-2e5});await auto();assert.equal(adds,0,'lần trước tắt giữa chừng');
  reset();reply=()=>({error:'Không gọi được API dịch vụ: net::ERR_INTERNET_DISCONNECTED'});await auto();assert.equal(line().uncertain,undefined,'không có mạng: chắc chắn chưa gửi');
  reply=ok;r=await auto();assert.equal(r.ok,1);
  reset();reply=()=>({status:200,json:{error:'Số dư không đủ'}});await auto();assert.equal(line().uncertain,undefined);reply=ok;assert.equal((await auto()).ok,1);
  reset();failSet=1;r=await auto();assert.equal(r.fail,1);assert.match(r.last,/đã tạo trên Baostar/);r=await auto();assert.equal(r.ok,1);assert.equal(adds,1,'thử lại chỉ ghi đơn');assert.equal(db.shopOrdersV1[0].providerOrderId,'901');
  // Máy chủ bị khoá, báo giá cũ: máy tính không tạo; máy chủ vừa mở lại: tự tạo thì dừng, bấm tay thì hỏi.
  reset();ctx.App.vault={orderGate:async()=>({block:'chỉ tạo trên điện thoại'})};r=await auto();assert.deepEqual([adds,r.fail,r.last],[0,1,'chỉ tạo trên điện thoại']);
  ctx.App.vault={orderGate:async()=>({ask:'điện thoại đã đồng bộ chưa'})};await auto();assert.equal(adds,0);assert.equal(asked.length,0);
  // Bấm tạo đơn thì kho đồng bộ và thấy điện thoại đã tạo rồi: không tạo nữa.
  reset();ctx.App.vault={orderGate:async()=>{db.svcQuotesV1=[];return null;}};r=await auto();assert.equal(adds,0);assert.match(r.last,/đã được tạo đơn/);
  reset();ctx.App.vault={orderGate:async()=>null};assert.equal((await auto()).ok,1);
  // Đơn bù bảo hành chưa rõ: đóng hộp mở lại vẫn nhớ, không tích sẵn, tạo lại phải hỏi; Baostar từ chối rõ ràng thì không ghi dấu.
  const bu=async(tick)=>{els.length=0;await ctx.App.services.warrantyDialog({key:'1|lan',name:'Lan'});
    els.find(e=>e.tag==='input'&&e.type==='checkbox'&&e.onchange&&!e['aria-label']).onchange({target:{checked:true}});
    if(tick)els.filter(e=>e['aria-label']==='Bù cho đơn #55').pop().onchange({target:{checked:true}});
    asked.length=0;await els.filter(e=>e.tag==='button'&&/^Bảo hành \d+ link/.test(e.textContent)).pop().onclick();};
  const old=()=>db.shopOrdersV1.find(o=>o.id==='o55');
  const cu=()=>{reset();db.shopOrdersV1=[{id:'o55',source:'service',at:Date.now()-9e8,status:'done',completedAt:Date.now()-8e8,svcStatus:'Completed',providerOrderId:'55',serviceId:'7',serviceName:'Follow',displayName:'Follow',link:'https://facebook.com/a',customerKey:'1|lan',items:[{name:'Follow',qty:100,price:1,cost:1}]}];};
  cu();reply=()=>lost;await bu();assert.equal(adds,1);assert.ok(old().buUnsure,'ghi dấu vào đơn cũ');
  reply=ok;await bu();assert.equal(adds,1,'mở lại hộp: không tích sẵn');
  yes=t=>!/Có thể đã tạo/.test(t);await bu(true);assert.equal(adds,1,'chủ shop bấm Huỷ');assert.match(asked[0],/#55/);
  yes=()=>true;await bu(true);assert.equal(adds,2);assert.equal(old().buUnsure,0);assert.equal(db.shopOrdersV1.filter(o=>o.warrantyFor==='o55').length,1);
  cu();reply=()=>({status:200,json:{error:'Số dư không đủ'}});await bu();assert.equal(old().buUnsure,0);
  // Bấm "Đã có đơn, bỏ cảnh báo": hết dấu, mở lại không tích sẵn.
  cu();reply=()=>lost;await bu();adds=0;reply=ok;await bu();await els.filter(e=>e.textContent==='Đã có đơn, bỏ cảnh báo').pop().onclick();
  assert.equal(old().buUnsure,0);assert.ok(old().buSeenAt);await bu();assert.equal(adds,0,'đã xác nhận có đơn: không bù sẵn lần nữa');
  // Điện thoại vừa tạo đơn bù khi hộp đang mở: đồng bộ trước khi tạo, thấy thì hỏi.
  cu();yes=t=>!/Có thể đã tạo/.test(t);ctx.App.vault={orderGate:async()=>null,fresh:async()=>{db.shopOrdersV1.push({id:'x',warrantyFor:'o55',at:Date.now(),providerOrderId:'88',items:[]});return true;}};
  await bu();assert.equal(adds,0);assert.match(asked[0],/#88/);
  cu();yes=()=>true;ctx.App.vault.fresh=async()=>false;await bu();assert.match(asked[0],/Chưa đồng bộ được/);assert.equal(adds,1);
  console.log('PASS: uncertain orders');process.exit();
})().catch(e=>{console.error(e);process.exit(1);});
