// Bài Facebook không gắn nút Gửi tin nhắn (tắt nút, nhiều ảnh, video, reel) luôn có đúng một dòng link m.me của Page ở cuối.
const fs=require('fs'),vm=require('vm'),assert=require('assert/strict');
const read=f=>fs.readFileSync(__dirname+'/../../js/'+f,'utf8'),core=read('core.js'),kit=read('pagekit.js');
const calls=[],App={VERSION:'v1',userToken:'u'},api=async(path,p)=>{calls.push([path,p]);return {id:'1_2',video_id:'9',full_picture:'x'};};
const ctx=vm.createContext({App,api,Blob,FormData,Date,Error,DB:{get:async()=>({})},local:{get:()=>null,set(){}},toast(){},setTimeout,fetch:async()=>({json:async()=>({success:true})})});
vm.runInContext(core.slice(core.indexOf('App.messengerLink ='),core.indexOf('// ── Sáng / Tối')),ctx);
vm.runInContext(kit.slice(kit.indexOf('App.publishClip ='),kit.indexOf('// ── Nhật ký hoạt động')),ctx);
(async()=>{
  const page={id:'123',name:'P',access_token:'t'},img=new Blob(['x'],{type:'image/png'}),vid=new Blob(['x'],{type:'video/mp4'});
  const last=()=>{const p=calls.at(-1)[1],g=k=>p instanceof FormData?p.get(k):p[k];return g('message')||g('caption')||g('description')||'';};
  const once=()=>assert.equal(last().split('m.me/123').length,2,`exactly one link: ${last()}`);
  for(const [media,opt] of [['',{}],[img,{}],[[img,img],{}],[[img,img],{messageButton:true}],[vid,{}],[vid,{messageButton:true}]]){await App.publish(page,'Bài',media,0,opt);once();assert.ok(last().startsWith('Bài\n\n'));}
  await App.publish(page,'Nhắn m.me/123 nhé','',0);assert.equal(last(),'Nhắn m.me/123 nhé');
  await App.publish(page,'Bài',img,Math.floor(Date.now()/1000)+3600);assert.ok(calls.some(([p,x])=>p==='/123/feed'&&x.scheduled_publish_time&&x.message.includes('m.me/123')));
  await App.publish(page,'Bài','',0,{messageButton:true});assert.equal(last(),'Bài');assert.equal(calls.at(-1)[1].call_to_action.type,'MESSAGE_PAGE');
  for(const k of ['reel','video']){await App.publishClip(page,vid,k,'Clip');once();}
  await App.publishClip(page,vid,'story');assert.equal(last(),'');
  // Chống đăng trùng: bài ngắn trong danh sách vẫn khớp bài trên Meta đã có thêm dòng link.
  const pl=read('planner.js'),c2=vm.createContext({App:{planner:{}},norm:t=>String(t||'').normalize('NFC').toLowerCase()});
  vm.runInContext(pl.slice(pl.indexOf('const textKey ='),pl.indexOf('App.planner.sameText')),c2);
  assert.ok(vm.runInContext('sameText',c2)('Sale nhẹ',App.withMessengerLine(page,'Sale nhẹ')));assert.ok(!vm.runInContext('sameText',c2)('Bài A',App.withMessengerLine(page,'Bài B')));
  console.log('PASS: posts without the button end with one m.me link.');
})().catch(e=>{console.error(e);process.exitCode=1;});
