// Bài mới Page tự đăng (kể cả qua Business Suite): webhook báo app Android (chỉ máy "d:") để hỏi có lên đơn Baostar không.
const assert=require('assert'),crypto=require('crypto');
(async()=>{
  const {privateKey}=crypto.generateKeyPairSync('rsa',{modulusLength:2048});
  process.env.SUPABASE_URL='db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';
  process.env.FCM_SERVICE_ACCOUNT=JSON.stringify({project_id:'proj',client_email:'a@b',private_key:privateKey.export({type:'pkcs8',format:'pem'})});
  const req=[];
  global.fetch=async(url,o={})=>{url=String(url);const method=o.method||'GET';req.push({url,method,body:o.body});
    let out=[];
    if(url.includes('oauth2.googleapis.com'))out={access_token:'gat',expires_in:3600};
    else if(url.includes('fcm.googleapis.com'))out={name:'x'};
    else if(url.includes('/rest/v1/push_devices')&&method==='GET')out=[{token:'old'},{token:'d:app2'}];
    else if(url.includes('/rest/v1/pages'))out=[{name:'Shop A'}];
    else if(url.includes('/rest/v1/page_tokens'))out=[{token:'PT'}];
    else if(url.includes('/rest/v1/page_settings'))out=[{page_id:'123',bot_enabled:false}];
    return {ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out};
  };
  const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const wh=require('../../server/fb-webhook.ts');require.extensions['.ts']=ext;
  const P=wh.isNewPagePost;
  assert.ok(P('123',{item:'status',verb:'add',post_id:'123_9',from:{id:'123'},published:1}));
  assert.ok(P('123',{item:'photo',verb:'add',post_id:'123_9',from:{id:'123'}}),'photo post, published missing');
  assert.ok(!P('123',{item:'status',verb:'edited',post_id:'123_9',from:{id:'123'}}),'edit is not a new post');
  assert.ok(!P('123',{item:'comment',verb:'add',post_id:'123_9',from:{id:'123'}}),'comment');
  assert.ok(!P('123',{item:'status',verb:'add',post_id:'123_9',from:{id:'777'}}),'visitor post');
  assert.ok(!P('123',{item:'status',verb:'add',post_id:'456_9',from:{id:'123'}}),'post of another Page');
  assert.ok(!P('123',{item:'status',verb:'add',post_id:'123_9',from:{id:'123'},published:0}),'unpublished');

  await wh.handle({object:'page',entry:[{id:'123',changes:[{field:'feed',value:{item:'status',verb:'add',post_id:'123_9',from:{id:'123'},published:1}}]}]});
  const sends=req.filter(r=>r.url.includes('messages:send')).map(r=>JSON.parse(r.body).message);
  assert.equal(sends.length,1,'only the new app ("d:") gets it');
  assert.equal(sends[0].token,'app2');assert.equal(sends[0].notification,undefined,'data only: app decides whether to ask');
  assert.deepEqual(sends[0].data,{type:'newPost',pageId:'123',postId:'123_9',pageName:'Shop A'});
  req.length=0;
  await wh.handle({object:'page',entry:[{id:'123',changes:[{field:'feed',value:{item:'comment',verb:'add',post_id:'123_9',comment_id:'c1',from:{id:'123'}}}]}]});
  assert.ok(!req.some(r=>r.url.includes('messages:send')),'own comment does not notify');
  console.log('new-post push ok');
})().catch(e=>{console.error(e);process.exit(1);});
