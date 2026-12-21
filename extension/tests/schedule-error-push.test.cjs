// Máy chủ đăng bài hẹn lỗi → báo về điện thoại người quản lý Page (thông báo thường, cả máy đăng ký kiểu "d:").
const assert=require('assert/strict');
const {generateKeyPairSync}=require('crypto');
(async()=>{
  const {privateKey}=generateKeyPairSync('rsa',{modulusLength:2048,privateKeyEncoding:{type:'pkcs8',format:'pem'},publicKeyEncoding:{type:'spki',format:'pem'}});
  process.env.SUPABASE_URL='db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';
  process.env.FCM_SERVICE_ACCOUNT=JSON.stringify({project_id:'proj',client_email:'a@b',private_key:privateKey});
  const pushes=[],patches=[];
  const res=out=>({ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out});
  global.fetch=async(url,o={})=>{url=String(url);const m=o.method||'GET';
    if(url.includes('oauth2.googleapis.com'))return res({access_token:'tok',expires_in:3600});
    if(url.includes('fcm.googleapis.com')){pushes.push(JSON.parse(o.body).message);return res({});}
    if(url.includes('graph.facebook.com'))return {ok:false,status:400,json:async()=>({error:{message:'Bài không còn',code:100}}),text:async()=>'{"error":{"message":"Bài không còn","code":100}}'};
    if(url.includes('scheduled_posts?status=eq.pending'))return res([{post_id:'1_9',page_id:'1'}]);
    if(url.includes('scheduled_posts?post_id=eq.1_9')&&m==='PATCH'){patches.push(JSON.parse(o.body));return res(null);}
    if(url.includes('page_tokens'))return res([{token:'pt'}]);
    if(url.includes('push_devices?page_ids=cs.%7B1%7D'))return res([{token:'d:AAA'},{token:'BBB'}]);
    if(url.includes('pages?id=eq.1'))return res([{name:'Shop A'}]);
    return res([]);};
  const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const M=require('../../server/fb-admin.ts');require.extensions['.ts']=ext;
  await M.publish_due();
  assert.equal(patches[0].status,'error');
  assert.equal(pushes.length,2);
  assert.deepEqual(pushes.map(p=>p.token),['AAA','BBB']);
  assert.match(pushes[0].notification.title,/Bài hẹn chưa đăng được · Shop A/);
  assert.match(pushes[0].notification.body,/Bài không còn/);
  delete process.env.FCM_SERVICE_ACCOUNT;
  assert.equal(await M.pushScheduleError('1','x'),0,'no FCM secret: skip');
  console.log('PASS: failed scheduled posts notify the Page owner\'s phones.');
})().catch(e=>{console.error(e);process.exitCode=1;});
