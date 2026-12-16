// App gửi kịch bản cho khách từ màn hội thoại: fb-admin run_flow kiểm tra quyền Page, ký bằng FB_APP_SECRET rồi gọi fb-webhook;
// fb-webhook nhận đúng chữ ký thì chạy kịch bản cho khách đó, chữ ký sai thì từ chối.
const assert=require('assert/strict');
process.env.SUPABASE_URL='https://db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';process.env.FB_APP_SECRET='s3';
const sent=[];let hook=null,fbErr=null;
const flowRow={id:'11111111-1111-1111-1111-111111111111',name:'Chào',steps:[{id:'s1',text:'Xin chào {{user_first_name}}'},{id:'s2',text:'Bảng giá đây'}]};
global.fetch=async(url,opt={})=>{
  const u=new URL(url),table=u.pathname.split('/').pop();
  const ok=out=>({ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out});
  if(u.pathname==='/functions/v1/fb-webhook'){hook={raw:opt.body,sig:opt.headers['x-hub-signature-256']};return ok({});}
  if(u.hostname==='graph.facebook.com'){
    if(u.pathname.endsWith('/debug_token'))return ok({data:{is_valid:true,app_id:'1062977306762250',user_id:'42'}});
    if(table==='messages'){if(fbErr)return ok({error:{message:fbErr,code:10}});sent.push(JSON.parse(opt.body));return ok({message_id:'m'});}
    return ok({});
  }
  if(table==='push_devices')return ok([{page_ids:['P1']}]);
  if(table==='page_tokens')return ok([{token:'pt'}]);
  if(table==='page_settings')return ok([{bot_enabled:true}]);
  if(table==='flows')return ok([flowRow]);
  if(table==='conversations')return ok([{name:'Lan Anh'}]);
  return ok([]);
};
const load=f=>{const e=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const m=require(f);require.extensions['.ts']=e;return m;};
const ad=load('../../server/fb-admin.ts'),wh=load('../../server/fb-webhook.ts');
(async()=>{
  await assert.rejects(ad.run_flow({userToken:'t',pageId:'P2',psid:'9',flowId:flowRow.id}),/quyền/);
  await assert.rejects(ad.run_flow({userToken:'t',pageId:'P1',psid:'9',flowId:'x'}),/kịch bản/);
  hook=null;
  // pageId thật là số; userPages trả 'P1' trong giả lập nên kiểm tra chữ ký + chạy bằng pageId số riêng ở dưới.
  assert.deepEqual(await ad.run_flow({userToken:'t',pageId:'P1',psid:'9',flowId:flowRow.id}),{ok:true});
  assert.match(hook.sig,/^sha256=[0-9a-f]{64}$/);
  assert.equal(await wh.validSignature(hook.raw,hook.sig),true);
  const bad=await wh.serve(new Request('https://x/',{method:'POST',body:hook.raw,headers:{'x-hub-signature-256':'sha256='+'0'.repeat(64)}}));
  assert.equal(bad.status,401);
  // Webhook chạy kịch bản cho đúng khách.
  const raw=JSON.stringify({object:'run_flow',pageId:'123',psid:'9',flowId:flowRow.id});
  await wh.handle(JSON.parse(raw));
  assert.equal(sent.length,1);
  assert.equal(sent[0].recipient.id,'9');
  assert.match(JSON.stringify(sent[0].message),/Xin chào/);
  // Gửi một block con: chạy đúng bước đó.
  await wh.handle({object:'run_flow',pageId:'123',psid:'9',flowId:flowRow.id,stepId:'s2'});
  assert.match(JSON.stringify(sent[1].message),/Bảng giá đây/);
  await assert.rejects(ad.run_flow({userToken:'t',pageId:'P1',psid:'9',flowId:flowRow.id,stepId:'a b'}),/Bước/);
  await ad.run_flow({userToken:'t',pageId:'P1',psid:'9',flowId:flowRow.id,stepId:'s2'});
  assert.equal(JSON.parse(hook.raw).stepId,'s2');
  // Facebook từ chối (AI của Meta giữ hội thoại): webhook trả lỗi đồng bộ để app không báo "đã gửi".
  fbErr='(#10) This message is sent outside of allowed window.';
  const sign=async raw=>{const c=require('crypto');return 'sha256='+c.createHmac('sha256','s3').update(raw).digest('hex');};
  const res=await wh.serve(new Request('https://x/',{method:'POST',body:raw,headers:{'x-hub-signature-256':await sign(raw)}}));
  assert.deepEqual(await res.json(),{ok:false,error:fbErr});
  global.fetch=(f=>async(url,opt)=>new URL(url).pathname==='/functions/v1/fb-webhook'?{ok:true,status:200,json:async()=>({ok:false,error:fbErr})}:f(url,opt))(global.fetch);
  await assert.rejects(ad.run_flow({userToken:'t',pageId:'P1',psid:'9',flowId:flowRow.id}),/AI của Meta/);
  console.log('run-flow ok');
})().catch(e=>{console.error(e);process.exit(1);});
