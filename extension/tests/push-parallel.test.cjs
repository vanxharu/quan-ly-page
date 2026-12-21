// Bot trả lời khách không phải chờ gửi thông báo điện thoại (FCM chậm); handle() vẫn chờ thông báo gửi xong.
const assert=require('assert'),crypto=require('crypto');
(async()=>{
  const {privateKey}=crypto.generateKeyPairSync('rsa',{modulusLength:2048});
  process.env.SUPABASE_URL='db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';
  process.env.FCM_SERVICE_ACCOUNT=JSON.stringify({project_id:'proj',client_email:'a@b',private_key:privateKey.export({type:'pkcs8',format:'pem'})});
  const req=[];let replyBeforePush=null,pushDone=false;
  const isReply=r=>r.method==='POST'&&/graph\.facebook\.com\/[^?]*\/123\/messages/.test(r.url)&&String(r.body).includes('"text"');
  global.fetch=async(url,o={})=>{url=String(url);const method=o.method||'GET';req.push({url,method,body:o.body});
    let out=[];
    if(url.includes('oauth2.googleapis.com'))out={access_token:'gat',expires_in:3600};
    else if(url.includes('fcm.googleapis.com')){await new Promise(r=>setTimeout(r,150));replyBeforePush=req.some(isReply);pushDone=true;out={name:'x'};}
    else if(url.includes('/rest/v1/push_devices')&&method==='GET')out=[{token:'d:a'},{token:'d:b'}];
    else if(url.includes('/rest/v1/pages'))out=[{name:'Shop A'}];
    else if(url.includes('/rest/v1/page_tokens'))out=[{token:'PT'}];
    else if(url.includes('/rest/v1/page_settings'))out=[{page_id:'123',bot_enabled:true,greeting:'Chào {{user_first_name}}'}];
    else if(url.includes('/rest/v1/conversations')&&method==='GET')out=[{page_id:'123',psid:'U9',name:'Lan',pic:'p',unread:0}];
    else if(url.includes('graph.facebook.com'))out={message_id:'mid.1'};
    return {ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out};
  };
  const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const wh=require('../../server/fb-webhook.ts');require.extensions['.ts']=ext;
  await wh.handle({object:'page',entry:[{id:'123',messaging:[{sender:{id:'U9'},recipient:{id:'123'},postback:{title:'Bắt đầu',payload:'GET_STARTED'}}]}]});
  assert.ok(pushDone,'handle waits for the push to finish');
  assert.equal(replyBeforePush,true,'bot greeting sent while the push was still in flight');
  assert.equal(req.filter(r=>r.url.includes('fcm.googleapis.com')).length,2,'one push per device');
  console.log('push-parallel ok');
})().catch(e=>{console.error(e);process.exit(1);});
