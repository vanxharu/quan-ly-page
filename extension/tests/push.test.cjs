// Webhook báo tin khách mới về app Android qua FCM (máy đăng ký Page đó), xoá mã máy đã gỡ app.
const assert=require('assert'),crypto=require('crypto');
(async()=>{
  const {privateKey}=crypto.generateKeyPairSync('rsa',{modulusLength:2048});
  process.env.SUPABASE_URL='db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';
  process.env.FCM_SERVICE_ACCOUNT=JSON.stringify({project_id:'proj',client_email:'a@b',private_key:privateKey.export({type:'pkcs8',format:'pem'})});
  const req=[];
  global.fetch=async(url,o={})=>{url=String(url);const method=o.method||'GET';req.push({url,method,body:o.body});
    let out=[],status=200;
    if(url.includes('oauth2.googleapis.com'))out={access_token:'gat',expires_in:3600};
    else if(url.includes('fcm.googleapis.com')){const t=JSON.parse(o.body).message.token;if(t==='dead'){status=404;out={error:{status:'NOT_FOUND',details:[{errorCode:'UNREGISTERED'}]}};}else out={name:'x'};}
    else if(url.includes('/rest/v1/push_devices')&&method==='GET')out=[{token:'live'},{token:'dead'},{token:'d:app2'}];
    else if(url.includes('/rest/v1/messages')&&method==='POST')out=[{id:1}];
    else if(url.includes('/rest/v1/pages'))out=[{name:'Shop A'}];
    else if(url.includes('/rest/v1/page_tokens'))out=[{token:'PT'}];
    else if(url.includes('/rest/v1/page_settings'))out=[{page_id:'123',bot_enabled:false}];
    else if(url.includes('/rest/v1/conversations')&&method==='GET')out=[{page_id:'123',psid:'U9',name:'Lan',unread:0}];
    return {ok:status<300,status,text:async()=>JSON.stringify(out),json:async()=>out};
  };
  const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const wh=require('../../server/fb-webhook.ts');require.extensions['.ts']=ext;
  await wh.pushNewMessage('123','U9','Lan','Còn hàng không?');
  assert.match(req.find(r=>r.url.includes('push_devices')).url,/page_ids=cs\.%7B123%7D/,'only devices that manage this Page');
  const sends=req.filter(r=>r.url.includes('fcm.googleapis.com/v1/projects/proj/messages:send'));
  assert.equal(sends.length,3);
  const dm=JSON.parse(sends[2].body).message;
  assert.equal(dm.token,'app2','"d:" prefix stripped');assert.equal(dm.notification,undefined,'data-only so the app shows its own notification with Reply');assert.equal(dm.android.priority,'HIGH');assert.equal(dm.data.title,'Lan · Shop A');
  const m=JSON.parse(sends[0].body).message;
  assert.equal(m.notification.title,'Lan · Shop A');assert.equal(m.notification.body,'Còn hàng không?');assert.deepEqual({...m.data,at:''},{pageId:'123',psid:'U9',name:'Lan',pic:'',text:'Còn hàng không?',at:'',title:'Lan · Shop A',pageName:'Shop A'});assert.ok(Date.parse(m.data.at),'data carries the message so the app shows it without refetching');
  assert.ok(req.some(r=>r.method==='DELETE'&&r.url.includes('push_devices?token=eq.dead')),'unregistered token removed');
  assert.ok(!req.some(r=>r.method==='DELETE'&&r.url.includes('token=eq.live')));
  // Tin dài + link ảnh dài: gói gửi FCM dưới 4096 byte; FCM báo lỗi 400 không phải do mã máy thì không xoá máy.
  req.length=0;await wh.pushNewMessage('123','U9','Lan','ế'.repeat(1500),'https://x/'+'p'.repeat(900));
  const big=req.filter(r=>r.url.includes('messages:send'));
  assert.ok(big.length===3&&big.every(r=>Buffer.byteLength(JSON.stringify(JSON.parse(r.body).message))<4096),'payload under the FCM limit');
  // AI của Meta đang giữ hội thoại → Facebook chỉ gửi "standby": vẫn lưu tin + báo điện thoại, lưu cả câu AI trả lời.
  req.length=0;
  await wh.handle({object:'page',entry:[{id:'123',standby:[
    {sender:{id:'U9'},recipient:{id:'123'},message:{mid:'m1',text:'Giá sao shop?'}},
    {sender:{id:'123'},recipient:{id:'U9'},message:{mid:'m2',text:'Dạ giá 50k ạ',is_echo:true}}]}]});
  const pushed=req.filter(r=>r.url.includes('fcm.googleapis.com'));
  assert.ok(pushed.length>0&&JSON.parse(pushed[0].body).message.notification.body==='Giá sao shop?','standby customer message still notifies');
  const saved=req.filter(r=>r.method==='POST'&&/\/rest\/v1\/messages(\?|$)/.test(r.url)).map(r=>JSON.parse(r.body));
  assert.deepEqual(saved.map(m=>[m.text,!!m.from_page]),[['Giá sao shop?',false],['Dạ giá 50k ạ',true]],'customer + AI reply stored');
  assert.ok(!req.some(r=>r.url.includes('take_thread_control')),'bot off: never takes the thread from Meta AI');
  delete process.env.FCM_SERVICE_ACCOUNT;req.length=0;
  await wh.pushNewMessage('123','U9','Lan','x');
  assert.equal(req.length,0,'no secret → no push, no calls');
  console.log('push ok');
})().catch(e=>{console.error(e);process.exit(1);});
