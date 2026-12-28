// Vòng 23/12: quét bình luận chạy được, "Chạy ngay" bỏ qua giờ hẹn, Page đủ tin nhường Page khác, Telegram bật/tắt không ghi đè cài đặt;
// lên lịch đúng Page được chọn, bỏ bài vừa bị bỏ duyệt, không mất bài mới thêm; đơn Bán hàng không bị bản cũ ghi đè.
const fs=require('fs'),vm=require('vm'),assert=require('assert/strict');
const js=f=>fs.readFileSync(__dirname+'/../../js/'+f,'utf8').replace(/\r/g,'');
const store=db=>({get:async(k,f)=>structuredClone(db[k]??f),set:async(k,v)=>{db[k]=structuredClone(v);}});
async function auto(){
  const day=new Date().getDay(),late={on:true,days:[(day+3)%7],mode:'tpl',text:'chào',group:'all',min:0,max:'',limit:2,rand:true,from:'09:00',to:'21:00'};
  const db={autoPlanV1:{on:true,thread:99,remarket:{pageLimit:1,gapDays:7,rules:[{id:'r1',name:'L1',...late}]},post:{scan:true,scanAt:'00:00'},orders:{nudges:false,warranty:false},reply:{on:false},tg:{token:'t',chat:'5',control:true}}};
  const sent=[],said=[],old=new Date(Date.now()-10*864e5).toISOString();
  const conv=(id,p)=>({id,key:p+'|'+id,updated_time:old,fromCustomer:false,other:{name:id},page:{id:p,name:p}});
  const sentDay={date:'',n:{P1:1}},A={convs:()=>[conv('a','P1'),conv('b','P2')],stage:()=>({}),plat:()=>'',labels:()=>[],refresh:async()=>{},sentToday:async()=>sentDay,MASS_SENT:'m',fill:t=>t,send:async x=>{sent.push(x.id);}};
  const App={tab(){},current:()=>'',pages:[{id:'P1',name:'P1',access_token:'x'}],inbox:{auto:A},scannerPhones:t=>String(t).match(/0\d{9}/g)||[]};
  const ctx=vm.createContext({App,DB:store(db),console,structuredClone,Date,Math,Intl,local:{get:()=>'',set(){}},$:()=>null,document:{querySelector:()=>null},uid:p=>p+Math.random(),
    setTimeout:f=>setImmediate(f),clearTimeout(){},setInterval(){},addEventListener(){},toast(){},
    apiPaged:async path=>/comments/.test(path)?[{id:'c1',from:{id:'9',name:'K'},message:'gọi 0912345678',created_time:old}]:[{id:'p1',comments:{summary:{total_count:1}}}],
    metaDesktop:{sysIdle:async()=>999,tgApi:async({method,params})=>{if(method==='sendMessage')said.push(params);return {ok:true,result:{message_id:1}};}}});
  ctx.window=ctx;vm.runInContext(js('auto.js'),ctx);
  await App.auto.tick();
  assert.deepEqual(db.autoLeadsV1?.[0]?.phones,['0912345678'],'comment scan works and keeps the phone');
  assert.equal(sent.length,0,'not due today');
  db.autoStateV1={...db.autoStateV1};
  await App.auto.tgHandle({update_id:1,message:{message_id:3,chat:{id:5},text:'/tat',message_thread_id:7}},await App.auto.getCfg());
  assert.equal(db.autoPlanV1.on,false);assert.equal(db.autoPlanV1.thread,undefined,'topic id never saved into settings');assert.equal(said.at(-1).message_thread_id,7);
  // "Chạy ngay" đặt cờ trong bản trạng thái; mở app lại vẫn còn.
  db.autoPlanV1.on=true;db.autoStateV1={day:new Date().toDateString(),ran:{},now:{r1:1}};
  vm.runInContext(js('auto.js'),ctx);await App.auto.tick();
  assert.deepEqual(sent,['b'],'P1 is full today: goes to P2, ignoring the scheduled day');
  assert.deepEqual(db.autoPlanV1.remarket.rules[0].days,[(day+3)%7],'schedule itself untouched');
}
async function planner(){
  const src=js('planner.js'),section=src.slice(src.indexOf('  const metaCache = new Map();'),src.indexOf('  async function autoTime() {'));
  const now=Date.now(),text=n=>`Nội dung bài số ${n} khác hẳn các bài còn lại, đủ dài để không trùng ${n}`;
  const db={q:[{id:'a',status:'approved',pageKey:'1',at:now-1,text:text('một')},{id:'b',status:'approved',pageKey:'1',at:now+3*864e5,text:text('hai')},{id:'c',status:'approved',pageKey:'2',at:now+864e5,text:text('ba')}],s:{}},out=[];
  const w={MetaAIProtocol:{}};w.window=w;vm.createContext(w);vm.runInContext(js('lib/pure.js'),w);
  let hook=()=>{db.q.push({id:'new',status:'draft',pageKey:'1',text:'vừa thêm'});hook=()=>{};};
  const pg=id=>({id,name:'Page '+id,access_token:'t'}),DB=store(db);
  const ctx=vm.createContext({Pure:w.Pure,saved:async()=>{},QUEUE:'q',SETTINGS:'s',DB,pageOf:i=>pg(i.pageKey),inSel:i=>i.pageKey==='2',STATUS:{scheduled:['Đã hẹn'],posted:['x'],scheduling:['x']},
    getSettings:async()=>({windows:w.Pure.DEFAULT_WINDOWS,perDay:1,weekdays:[0,1,2,3,4,5,6],days:[],pages:{}}),cfgFor:s=>({windows:w.Pure.parseWindows(s.windows),perDay:s.perDay,weekdays:s.weekdays}),
    norm:v=>String(v||'').toLowerCase(),fmtTime:String,refresh(){},log(){},logLinks(){},$:()=>({replaceChildren(){}}),api:async()=>({data:[]}),ensureGolden:async()=>hook(),
    App:{pageById:pg,planner:{},plannerRunning:new Set(),publish:async(p,t)=>{out.push(p.id+':'+t);if(out.length===1)db.q.find(i=>i.id==='b').status='draft';return {id:'X'+out.length};}},
    patch:async(id,ch)=>{db.q=db.q.map(i=>i.id===id?{...i,...ch}:i);}});
  vm.runInContext(section+';this.all=scheduleAll;',ctx);
  await Promise.all([ctx.all(['1']),ctx.all(['1'])]);
  assert.deepEqual(out,['1:'+text('một')],'only the requested Page, once; b was un-approved meanwhile');
  assert.ok(db.q.some(i=>i.id==='new'),'a post added while waiting for Meta is kept');
  assert.equal(db.q.find(i=>i.id==='c').status,'approved');
}
async function sales(){
  const src=js('sales.js'),db={shopOrdersV1:[{id:'o',status:'new',paidAmount:50}]};
  const ctx=vm.createContext({DB:store(db),STORE:'shopOrdersV1'});
  vm.runInContext(src.slice(src.indexOf('  async function save(order)'),src.indexOf('  function editor('))+';this.save=save;',ctx);
  await ctx.save({id:'o',status:'done'});assert.deepEqual(db.shopOrdersV1,[{id:'o',status:'done',paidAmount:50}]);
}
async function longText(){
  const core=js('core.js'),sent=[];let failAt=9;
  const ctx=vm.createContext({App:{},api:async(p,b)=>{if(sent.length===failAt)throw Error('mạng');sent.push(b.message.text);},Error,Object,String});
  vm.runInContext(core.slice(core.indexOf('App.splitText ='),core.indexOf('App.recordTemplateUse'))+';this.raw=sendRaw;',ctx);
  const text='giá dịch vụ '.repeat(400).trim();
  await ctx.raw({id:'1'},'u',text);assert.equal(sent.length,3);assert.ok(sent.every(t=>t.length<=2000));assert.equal(sent.join(' '),text);
  sent.length=0;failAt=1;await assert.rejects(ctx.raw({id:'1'},'u',text),e=>e.partialTextSent&&!!e.unsentText&&!e.unsentText.includes(sent[0]));
}
(async()=>{await longText();await auto();await planner();await sales();console.log('PASS: loop 23 PC fixes');})().catch(e=>{console.error(e);process.exitCode=1;});
