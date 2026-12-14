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
    else if(url.includes('/rest/v1/push_devices')&&method==='GET')out=[{token:'live'},{token:'dead'}];
    else if(url.includes('/rest/v1/pages'))out=[{name:'Shop A'}];
    return {ok:status<300,status,text:async()=>JSON.stringify(out),json:async()=>out};
  };
  const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const wh=require('../../server/fb-webhook.ts');require.extensions['.ts']=ext;
  await wh.pushNewMessage('123','U9','Lan','Còn hàng không?');
  assert.match(req.find(r=>r.url.includes('push_devices')).url,/page_ids=cs\.%7B123%7D/,'only devices that manage this Page');
  const sends=req.filter(r=>r.url.includes('fcm.googleapis.com/v1/projects/proj/messages:send'));
  assert.equal(sends.length,2);
  const m=JSON.parse(sends[0].body).message;
  assert.equal(m.notification.title,'Lan · Shop A');assert.equal(m.notification.body,'Còn hàng không?');assert.deepEqual({...m.data,at:''},{pageId:'123',psid:'U9',name:'Lan',pic:'',text:'Còn hàng không?',at:''});assert.ok(Date.parse(m.data.at),'data carries the message so the app shows it without refetching');
  assert.ok(req.some(r=>r.method==='DELETE'&&r.url.includes('push_devices?token=eq.dead')),'unregistered token removed');
  assert.ok(!req.some(r=>r.method==='DELETE'&&r.url.includes('token=eq.live')));
  delete process.env.FCM_SERVICE_ACCOUNT;req.length=0;
  await wh.pushNewMessage('123','U9','Lan','x');
  assert.equal(req.length,0,'no secret → no push, no calls');
  console.log('push ok');
})().catch(e=>{console.error(e);process.exit(1);});
