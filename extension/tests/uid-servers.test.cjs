// Máy chủ cần UID: đổi link → UID (PC), Baostar đòi UID thì gửi lại 1 lần và nhớ máy chủ; máy chủ bot dùng l.uid / số trong link.
const fs=require('fs'),vm=require('vm'),assert=require('assert/strict');
global.window={};global.MetaAIProtocol={};require('../../js/lib/pure.js');const Pure=window.Pure;
const nick='https://www.facebook.com/lan.nguyen',UID='100012345678901';
const html=`<meta property="og:url" content="${nick}" />{"userID":"100099999999999"}{"userVanity":"lan.nguyen","userID":"${UID}"}`;
for(const [l,id] of [[UID,UID],['https://www.facebook.com/profile.php?id='+UID,UID],['https://www.facebook.com/11111111/posts/22222222','22222222'],
  ['https://www.facebook.com/permalink.php?story_fbid=pfbid02abc&id='+UID,''],[nick,''],['https://www.facebook.com/share/1234567/',''],['https://tiktok.com/@a/video/7312345678901',''],['rác','']])assert.equal(Pure.linkUid(l),id,l);
assert.equal(Pure.uidFromHtml(html,nick),UID);assert.equal(Pure.uidFromHtml(html,'https://www.facebook.com/share/1AbC/'),UID);
assert.equal(Pure.uidFromHtml('{"userID":"100099999999999"}',nick),'','không chắc của ai thì không lấy');
assert.ok(Pure.wantsUid('Follow (nhập UID)',''));assert.ok(Pure.wantsUid('Follow','<b>Lưu ý:</b> vui lòng nhập UID'));
assert.ok(!Pure.wantsUid('Follow','Nhập link hoặc UID đều được'));assert.ok(!Pure.wantsUid('Follow','<style>.uid{}</style>Tốc độ nhanh'));
const db={svcSettingsV1:{apiKey:'K',prices:{1:2}}},sent=[];let digits=true,fbHtml=html,msg='Vui lòng nhập UID';
const ctx=vm.createContext({DB:{get:async(k,f)=>structuredClone(db[k]??f),set:async(k,v)=>{db[k]=structuredClone(v);}},App:{tab:()=>{},tabs:{},current:()=>''},Pure,setInterval:()=>{},setTimeout:()=>0,clearTimeout:()=>{},document:{getElementById:()=>null},money:String,toast:()=>{},h:()=>({}),$:()=>null,
  window:{metaDesktop:{fbPublicHtml:async()=>({html:fbHtml}),svcApi:async({body})=>{sent.push(body);return{status:200,json:/^\d+$/.test(body.link)===digits?{order:5}:{success:false,message:msg}};}}},
  Date,JSON,Number,String,Object,Array,Math,URL,Error,Promise,Map,Set,structuredClone});
vm.runInContext(fs.readFileSync(__dirname+'/../../js/services.js','utf8'),ctx);
const add=ctx.App.services.addOrder,x={id:'7',name:'Follow'};
(async()=>{
  const share='https://www.facebook.com/share/1AbC/';
  digits=false;await add(x,nick,100,{uid:UID});assert.deepEqual(sent.map(b=>b.link),[nick],'máy chủ thường: gửi link, kể cả khi đã có UID');assert.equal(db.svcSettingsV1.uidServers,undefined);digits=true;
  sent.length=0;assert.equal((await add(x,share,100)).order,5);assert.deepEqual(sent.map(b=>b.link),[share,UID]);
  assert.deepEqual({...db.svcSettingsV1.uidServers},{7:true});assert.deepEqual({...db.svcSettingsV1.prices},{1:2});
  sent.length=0;await add(x,nick,100);assert.deepEqual(sent.map(b=>b.link),[UID],'lần sau gửi UID luôn');
  sent.length=0;await add(x,nick,100,{uid:'777777'});assert.deepEqual(sent.map(b=>b.link),['777777'],'UID app đã chốt');
  fbHtml='login';sent.length=0;await assert.rejects(add(x,'https://www.facebook.com/khac',1),/dán UID/);assert.equal(sent.length,0,'không gửi mò');
  msg='Số dư không đủ';sent.length=0;await assert.rejects(add({id:'9',name:'F'},'https://www.facebook.com/share/zz/',1),/Số dư/);assert.equal(sent.length,1,'lỗi khác không gửi lại');
  process.env.SUPABASE_URL='db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';process.env.FB_APP_SECRET='s';
  const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const {orderTarget}=require('../../server/fb-admin.ts');require.extensions['.ts']=ext;
  const svc={uidServers:{7:true}},L=o=>({serviceId:'7',serviceName:'F',link:nick,...o});
  assert.equal(orderTarget(svc,null,L({uid:UID})),UID);assert.equal(orderTarget({},null,L()),nick);assert.equal(orderTarget({},{uid:['7']},L({link:'https://www.facebook.com/11111111/posts/22222222'})),'22222222');
  assert.throws(()=>orderTarget(svc,null,L()),/cần UID/);
  const post='https://www.facebook.com/11111111/posts/22222222';
  assert.equal(orderTarget({},null,L({link:post,uid:UID})),post,'đơn hẹn giờ ở máy chủ thường: gửi link');assert.equal(orderTarget(svc,null,L({link:post})),'22222222');
  assert.throws(()=>orderTarget(svc,null,L({link:post+'?comment_id=33333333'})),/cần UID/,'link bình luận không lấy mã bài');assert.equal(Pure.linkUid(post+'?comment_id=33333333'),'');
  console.log('PASS: UID servers');
})().catch(e=>{console.error(e);process.exitCode=1;});
