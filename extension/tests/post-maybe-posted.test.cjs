// Bài ảnh + nút: rớt mạng đúng lúc bấm đăng / hẹn thì dừng lại báo kiểm tra; Meta từ chối rõ ràng thì mới chuyển sang facebook.com.
const fs=require('fs'),vm=require('vm'),assert=require('assert/strict');
const core=fs.readFileSync(__dirname+'/../../js/core.js','utf8'),code=core.slice(core.indexOf('App.messengerLink ='),core.indexOf('// ── Sáng / Tối'));
const App={userToken:'u',server:{user:{},call:async()=>{throw serverErr;}}};let publishErr,serverErr,web=0;
const api=async(path,params)=>{if(path==='/me/permissions')return {data:[{permission:'ads_management',status:'granted'}]};if(path==='/me/adaccounts')return {data:[{id:'act_1',account_status:1}]};
  if(path.endsWith('/adimages'))return {images:{a:{hash:'h'}}};if(path.endsWith('/adcreatives'))return {id:'cr'};if(path==='/cr')return {effective_object_story_id:'1_2'};throw publishErr;};
const ctx=vm.createContext({App,api,Blob,FormData,fetch,Date,Error,DB:{get:async()=>({})},local:{get:()=>null,set:()=>{}},toast(){},setTimeout:f=>setImmediate(f),metaDesktop:{composePost(){}}});
vm.runInContext(code,ctx);App.composeSteps=App.composeProgress=()=>{};App.composeOnFacebook=async()=>{web++;return {id:'web'};};
(async()=>{const page={id:'1',name:'P',access_token:'t'},img=new Blob(['x'],{type:'image/png'}),go=when=>App.publish(page,'x',img,when,{messageButton:true}),later=Math.floor(Date.now()/1000)+3600;
  publishErr=new TypeError('Failed to fetch');await assert.rejects(go(0),/trùng bài/);
  serverErr=Error('Failed to send a request to the Edge Function');await assert.rejects(go(later),/trùng bài/);assert.equal(web,0,'unknown outcome: never posted a second time');
  publishErr=Object.assign(Error('denied'),{code:200});await go(0);serverErr=Error('Page chưa kết nối máy chủ');await go(later);assert.equal(web,2,'clear refusal: falls back to facebook.com');
  console.log('PASS: photo + button post is never posted twice when the connection drops at the last step.');
})().catch(e=>{console.error(e);process.exitCode=1;});
