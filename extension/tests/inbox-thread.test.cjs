// Hộp thư đọc qua API: tô đậm chỉ khi khách chờ trả lời; khung chat nối đủ tin cũ + mới, không hụt ở giữa.
const fs=require('fs'),vm=require('vm'),assert=require('assert/strict');
const src=fs.readFileSync(__dirname+'/../../js/inbox.js','utf8').replace(/\r/g,'');
const cut=(a,b)=>{const i=src.indexOf(a),j=src.indexOf(b,i);assert.ok(i>=0&&j>i,a);return src.slice(i,j);};
const S={},appRead=new Map(),db={},calls=[];let reply;
const ctx=vm.createContext({S,appRead,Map,Set,Date,Math,Number,String,JSON,Promise,App:{crmKey:(p,n)=>p+'|'+n,graphTraffic:null},refreshPictureEvidence(){},setTimeout,
  local:{get:()=>null,set(){}},DB:{get:async(k,f)=>k in db?structuredClone(db[k]):f,set:async(k,v)=>{db[k]=structuredClone(v);}},api:async(p,q)=>{calls.push(q);return reply(q);}});
vm.runInContext(cut('  const normalizeConversation =','  App.inbox = { fetchConvs')+cut('  function addThread(','  // Nhãn dán: Facebook trả')+';Object.assign(this,{normalizeConversation,convsFor,addThread,threadMsgs,isBlank,shareOf});',ctx);
const at=n=>new Date(1.8e12+n*6e4).toISOString(),P={id:'1',access_token:'t'};
const conv=(id,n,from='9')=>({id,updated_time:at(n),unread_count:3,participants:{data:[{id:'9',name:'A'},{id:'1'}]},messages:{data:[{from:{id:from},created_time:at(n)}]}});
(async()=>{
  assert.equal(ctx.normalizeConversation(P,conv('a',1,'1')).unread_count,0,'tin cuối của Page: không tô đậm');
  assert.equal(ctx.normalizeConversation(P,conv('a',1)).unread_count,3);
  appRead.set('a',Date.parse(at(1)));
  assert.equal(ctx.normalizeConversation(P,conv('a',1)).unread_count,0,'đã mở trong app');
  assert.equal(ctx.normalizeConversation(P,conv('a',2)).unread_count,3,'khách nhắn thêm: tô đậm lại');

  // 60 hội thoại mới kể từ lần lưu trước: đọc tiếp tới phần đã lưu.
  const all=Array.from({length:70},(_,i)=>conv('c'+i,70-i));
  db['inboxConversationCacheV1:1']={at:1,data:all.slice(60)};
  reply=q=>{const i=Number(q.after||0),data=all.slice(i,i+q.limit),more=i+q.limit<all.length;return {data,paging:more?{next:'x',cursors:{after:String(i+q.limit)}}:{}};};
  assert.equal((await ctx.convsFor(P,{force:true})).length,70);assert.equal(calls.length,2);
  calls.length=0;await ctx.convsFor(P,{force:true});assert.equal(calls.length,1,'không có tin mới: chỉ một lần gọi');

  const c={id:'t'},page=(a,b,next)=>({data:Array.from({length:b-a},(_,i)=>({id:'m'+(a+i),message:'x',created_time:at(a+i)})),paging:next?{next}:{}});
  ctx.addThread(c,page(60,100,'n1'));ctx.addThread(c,page(20,60,'n2'),true);ctx.addThread(c,page(65,105,'n3'));
  assert.deepEqual([ctx.threadMsgs().length,ctx.threadMsgs()[0].id,S.thr.next],[85,'m20','n2'],'tin mới không làm mất tin cũ đã tải');
  ctx.addThread(c,page(0,20),true);assert.equal(S.thr.next,'');assert.equal(ctx.threadMsgs().length,105);
  ctx.addThread(c,page(200,240,'n4'));assert.deepEqual([ctx.threadMsgs().length,S.thr.next],[40,'n4'],'không nối được: bắt đầu lại');
  assert.equal(ctx.shareOf({shares:{data:[{link:'https://fb.com/p/1'}]}}),'https://fb.com/p/1');assert.ok(ctx.isBlank({message:''}));
  console.log('PASS: chưa đọc, đọc bù danh sách, nối tin cũ và mới');
})().catch(e=>{console.error(e);process.exitCode=1;});
