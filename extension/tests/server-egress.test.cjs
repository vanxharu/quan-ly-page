// Dung lượng đọc từ Supabase: cron và đồng bộ PC chỉ đọc cả kho khi có gì đổi, mà các việc tự động vẫn chạy đúng giờ.
const assert=require('assert'),fs=require('fs'),vm=require('vm'),{webcrypto}=require('crypto');
process.env.SUPABASE_URL='http://db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';process.env.FB_APP_SECRET='s';
const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];
const S=require('../../server/fb-admin.ts');require.extensions['.ts']=ext;
const M=60e3,H=36e5,t0=Date.parse('2026-12-20T00:00:00Z'),old=process.argv.includes('--do');
let vault,cfg,conv,sent,smm,bytes,full,status;
function reset(v){vault=v;cfg=new Map([['od-start:77',String(t0-9*H)]]);conv={'9':t0-H};sent=[];smm=0;bytes=0;full=0;status={};}
const pick=(row,sel)=>Object.fromEntries(sel.split(',').map(c=>{let [k,p]=c.includes(':')?c.split(/:(.*)/s):[c,c];
  let x=row;for(const s of p.split(/->>?/))x=x?.[s];return [k,x??null];}));
global.fetch=async(url,o={})=>{url=String(url);const res=(out,n=true)=>{const s=JSON.stringify(out);if(n)bytes+=s.length;return {ok:true,status:200,text:async()=>s,json:async()=>JSON.parse(s)};};
  if(url.includes('baostar')){smm++;const b=JSON.parse(o.body);return res(b.orders?Object.fromEntries(b.orders.split(',').map(i=>[i,status[i]])):status[b.order],false);}
  if(url.includes('graph.facebook'))
    {if(url.includes('messages'))sent.push(JSON.parse(o.body).message.text);return res({message_id:'m'+sent.length},false);}
  const u=new URL(url),q=u.searchParams,table=u.pathname.split('/').pop(),m=o.method||'GET',b=o.body?JSON.parse(o.body):null;
  if(table==='vault_patch'){Object.assign(vault,b.p_parts);return res(true);}
  if(table==='user_vault'){
    if(m==='PATCH'){vault=b.data;return res([{fb_user_id:'77'}]);}
    const sel=q.get('select');if(sel==='data,updated_at'){full++;return res([{data:vault,updated_at:'t'}]);}
    if(/(orders|quotes):data->(orders|quotes)(,|$)/.test(sel))full++;
    if(q.get('data->quotes->>value')&&!JSON.stringify(vault.quotes.value).includes(q.get('data->quotes->>value').slice(6,-1)))return res([]);
    return res([{...pick({data:vault,fb_user_id:'77'},sel)}]);}
  if(table==='app_config'){
    if(m==='POST'){if(!/merge/.test(o.headers.Prefer||'')&&cfg.has(b.key))return res([]);cfg.set(b.key,b.value);return res([b]);}
    if(m==='DELETE'){cfg.delete(q.get('key').slice(3));return res(null);}
    const k=q.get('key');return res(k.startsWith('like.')?[...cfg].filter(([x])=>x.startsWith(k.slice(5,-1))).map(([key,value])=>({key,value})):cfg.has(k.slice(3))?[{key:k.slice(3),value:cfg.get(k.slice(3))}]:[]);}
  if(table==='conversations'){const ps=q.get('psid').replace(/^(eq\.|in\.\()|\)$/g,''),at=conv[ps],gt=q.get('last_customer_at');
    return res(at&&(!gt||at>Date.parse(gt.slice(3)))?[{psid:ps,name:'Lan',last_customer_at:new Date(at).toISOString()}]:[]);}
  if(table==='page_tokens')return res([{token:'pt'}]);
  return res([]);};
const tick=async(now)=>{const min=Math.round(now/M);if(!old)return S.cronVaults(now,min%3===0);
  await S.scheduledOrders(now);await S.paidWaits(now);if(min%5===0)await S.followups(now);if(min%3===0)await S.orderWatch(now);};
const run=async(from,mins)=>{for(let i=0;i<mins;i++)await tick(from+i*M);};
const order=(id,x)=>({id,at:t0-H,source:'service',providerOrderId:id.slice(1),pageKey:'1',psid:'9',customer:{name:'Lan'},displayName:'Like',qty:100,items:[{qty:100,cost:1}],link:'https://facebook.com/x/posts/'+id,...x});
const quote=(id,x)=>({id,at:t0,state:'quote',pageKey:'1',psid:'9',payCode:'DV'+id,sell:1000,paidAmount:0,customer:{name:'Lan'},lines:[{id:'l1',serviceId:'5',qty:100,sell:1000,link:'https://x/y'}],...x});
const big=n=>({tpl:{at:1,value:{img:'x'.repeat(n)}},svc:{at:1,value:{apiKey:'K',packages:[]}},followup:{at:1,value:{enabled:true,hours:3,text:'Nhắc {mã}'}},donenotify:null});
(async()=>{
  // 1 ngày chạy: 400 đơn cũ, 1 đơn chạy cả ngày (số còn lại đổi mỗi lượt), 1 báo giá hẹn giờ xa.
  const day=async()=>{reset({...big(3e6),orders:{at:1,value:{gone:{},items:[...Array.from({length:400},(_,i)=>order('o'+(1000+i),{svcStatus:'Completed',status:'done',at:t0-40*24*H,completedAt:t0-39*24*H,doneSentAt:1})),order('o1',{svcStatus:'In progress',status:'shipping'})]}},
      quotes:{at:1,value:{gone:{},items:[quote('q9',{state:'paid',scheduleAt:t0+72*H})]}}});
    let left=1e6;for(let i=0;i<1440;i++){status[1]={status:'In progress',remains:left-=7};await tick(t0+i*M);}
    return {MB:Math.round(bytes/1e5)/10,full};};
  const d=await day();console.log(old?'cron cũ, 1 ngày giả lập:':'cron mới, 1 ngày giả lập:',JSON.stringify(d));
  if(old)return;
  assert.ok(d.MB<60&&d.full<60,'idle day stays small');assert.equal(vault.tpl.value.img.length,3e6);

  // Đơn vừa xong: khách được báo đúng 1 lần, trong vòng 8 phút chờ PC + một lượt cron.
  reset({...big(10),orders:{at:1,value:{gone:{},items:[order('o1',{svcStatus:'In progress',status:'shipping'})]}},quotes:{at:1,value:{gone:{},items:[]}}});
  status[1]={status:'In progress',remains:5};await run(t0,60);assert.equal(sent.length,0);
  status[1]={status:'Completed',remains:0};await run(t0+60*M,4);assert.equal(vault.orders.value.items[0].status,'done');
  await run(t0+64*M,11);assert.equal(sent.length,1);assert.match(sent[0],/HOÀN THÀNH/);await run(t0+75*M,120);assert.equal(sent.length,1);

  // Khách im quá 24 giờ: chờ; khách nhắn lại thì báo ngay lượt sau.
  reset({...big(10),orders:{at:1,value:{gone:{},items:[order('o1',{svcStatus:'Completed',status:'done',completedAt:t0-H})]}},quotes:{at:1,value:{gone:{},items:[]}}});
  conv['9']=t0-40*H;await run(t0,30);assert.equal(sent.length,0);assert.ok(full<=4,'waiting does not reload orders');
  conv['9']=t0+31*M;await run(t0+32*M,4);assert.equal(sent.length,1);

  // Đơn mới do app ghi thêm (mốc đổi) được theo dõi ngay.
  vault.orders={at:t0+40*M,value:{gone:{},items:[...vault.orders.value.items,order('o2',{at:t0+40*M,svcStatus:'Pending',status:'new'})]}};
  status[2]={status:'In progress',remains:1};await run(t0+40*M,4);assert.equal(vault.orders.value.items[1].svcStatus,'In progress');

  // Báo giá: nhắc sau đúng 3 giờ (1 lần), báo "chưa thấy tiền" sau 10 phút (1 lần), lên đơn đúng giờ hẹn.
  reset({...big(10),orders:{at:1,value:{gone:{},items:[]}},quotes:{at:1,value:{gone:{},items:[quote('q1')]}}});
  await run(t0,180);assert.equal(sent.length,0);await run(t0+180*M,3);assert.deepEqual(sent,['Nhắc DVq1']);await run(t0+183*M,300);assert.equal(sent.length,1);assert.ok(full<16);
  sent=[];const t1=t0+500*M;conv['9']=t1;vault.quotes={at:t1,value:{gone:{},items:[quote('q2',{at:t1,saidPaidAt:t1})]}};
  await run(t1,10);assert.equal(sent.length,0);await run(t1+10*M,3);assert.equal(sent.length,1);assert.match(sent[0],/chưa thấy tiền/);await run(t1+13*M,60);assert.equal(sent.length,1);
  sent=[];const t2=t0+600*M;status.undefined={order:555};vault.quotes={at:t2,value:{gone:{},items:[quote('q3',{at:t2,state:'paid',scheduleAt:t2+90*M})]}};
  await run(t2,90);assert.ok(vault.quotes.value.items.length);await run(t2+90*M,1);assert.equal(vault.quotes.value.items.length,0);assert.equal(vault.orders.value.items[0].providerOrderId,'555');

  // PC: đồng bộ lại khi không có gì đổi thì không tải lại kho và không ghi lại.
  const cloud={},calls=[],db={templates:[{id:'1',b:1,a:'x'.repeat(5000)}],shopOrdersV1:[{id:'o1',at:1,z:1,b:2}]},ls={};
  const sortKeys=v=>JSON.parse(JSON.stringify(v,(_k,x)=>x&&typeof x==='object'&&!Array.isArray(x)?Object.fromEntries(Object.entries(x).sort()):x)); // như jsonb
  const DB={get:async(k,f)=>structuredClone(db[k]??f),set:async(k,v)=>{db[k]=structuredClone(v);for(const f of ls[k]||[])await f(v);}};
  const invoke=async(_n,{body})=>{if(body.action==='vault_set')for(const[k,v]of Object.entries(body.parts))cloud[k]=sortKeys(v);
    const data=Object.fromEntries(Object.entries(cloud).filter(([k,v])=>body.have?.[k]!==v.at));calls.push([body.action,JSON.stringify(data).length]);return {data:{data:structuredClone(data)}};};
  const App={server:{sb:{functions:{invoke}}},userToken:'t',onLogin:[],on:(k,f)=>(ls[k]||=[]).push(f),current:()=>'',tabs:{}},timers=[];
  vm.runInContext(fs.readFileSync(__dirname+'/../../js/vault.js','utf8'),vm.createContext({DB,App,api:async()=>({id:'1',name:'V'}),toast(){},window:{},h:()=>({}),fmtTime:String,setTimeout:f=>timers.push(f),clearTimeout(){},setInterval(){},document:{hidden:false}}));
  await App.vault.syncNow();calls.length=0;await App.vault.syncNow();await App.vault.syncNow();
  assert.deepEqual(calls.map(c=>c[0]),Array(4).fill('vault_get'),'nothing changed: no write');assert.ok(calls.every(c=>c[1]<=2),'and no data sent back');
  await DB.set('shopOrdersV1',[...db.shopOrdersV1,{id:'o2',at:2}]);while(timers.length)await timers.shift()();
  assert.deepEqual(cloud.orders.value.items.map(x=>x.id),['o1','o2']);assert.ok(calls.slice(4).every(c=>c[1]<1000),'templates not resent');
  // Máy khác đổi: máy này vẫn nhận được.
  cloud.orders={at:cloud.orders.at+9,value:{gone:{},items:[...cloud.orders.value.items,{id:'o3',at:3}]}};await App.vault.syncNow();assert.equal(db.shopOrdersV1.length,3);
  console.log('server-egress ok');
})().catch(e=>{console.error(e);process.exit(1);});
