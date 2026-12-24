// App gửi kịch bản cho khách từ màn hội thoại: fb-admin run_flow kiểm tra quyền Page, ký bằng FB_APP_SECRET rồi gọi fb-webhook;
// fb-webhook nhận đúng chữ ký thì chạy kịch bản cho khách đó, chữ ký sai thì từ chối.
const assert=require('assert/strict');
process.env.SUPABASE_URL='https://db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';process.env.FB_APP_SECRET='s3';
const sent=[];let hook=null,fbErr=null,settings={bot_enabled:true};
const flowRow={id:'11111111-1111-1111-1111-111111111111',name:'Chào',steps:[{id:'s1',text:'Xin chào {{user_first_name}}'},{id:'s2',text:'Bảng giá đây'}]};
global.fetch=async(url,opt={})=>{
  const u=new URL(url),table=u.pathname.split('/').pop();
  const ok=out=>({ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out});
  if(u.pathname==='/functions/v1/fb-webhook'){hook={raw:opt.body,sig:opt.headers['x-hub-signature-256']};return ok({});}
  if(u.hostname==='graph.facebook.com'){
    if(u.pathname.endsWith('/debug_token'))return ok({data:{is_valid:true,app_id:'1062977306762250',user_id:'42'}});
    if(table==='accounts')return ok({data:[{id:'P1'}]});
    if(table==='messages'){if(fbErr)return ok({error:{message:fbErr,code:10}});sent.push(JSON.parse(opt.body));return ok({message_id:'m'});}
    return ok({});
  }
  if(table==='push_devices')return ok([{page_ids:['P1']}]);
  if(table==='page_tokens')return ok([{token:'pt'}]);
  if(table==='page_settings')return ok([settings]);
  if(table==='pages')return ok([{id:'P1'}]);
  if(table==='flows')return ok([null,'eq.'+flowRow.id].includes(u.searchParams.get('id'))?[flowRow]:[]);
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
  assert.match(JSON.stringify(sent[0].message),/Xin chào Anh/,'{{user_first_name}} thay bằng tên khách');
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
  // Kịch bản đã xoá: app nhận lỗi rõ ràng, không báo "đã gửi".
  fbErr=null;const gone=JSON.stringify({object:'run_flow',pageId:'123',psid:'9',flowId:'22222222-2222-2222-2222-222222222222'});
  const r2=await wh.serve(new Request('https://x/',{method:'POST',body:gone,headers:{'x-hub-signature-256':await sign(gone)}}));
  assert.deepEqual(await r2.json(),{ok:false,error:'Kịch bản không còn tồn tại.'});
  // Khách bấm nút menu FLOW: tới kịch bản đã xoá: nhận câu trả lời mặc định thay vì im lặng.
  settings={bot_enabled:true,fallback_text:'Shop sẽ trả lời ngay ạ'};sent.length=0;
  await wh.handle({object:'page',entry:[{id:'123',messaging:[{sender:{id:'9'},recipient:{id:'123'},postback:{payload:'FLOW:22222222-2222-2222-2222-222222222222',title:'Bảng giá'}}]}]});
  assert.equal(sent.at(-1)?.message.text,'Shop sẽ trả lời ngay ạ');
  settings.fallback_text='Chào {tên}, shop trả lời ngay ạ';sent.length=0;
  await wh.handle({object:'page',entry:[{id:'123',messaging:[{sender:{id:'9'},recipient:{id:'123'},postback:{payload:'GET_STARTED',title:'Bắt đầu'}}]}]});
  assert.equal(sent.at(-1).message.text,'Chào Anh, shop trả lời ngay ạ');
  // Bảng giá dài: > 640 ký tự kèm nút thì vẫn đủ chữ + nút trả lời nhanh; > 2000 ký tự thì chia nhiều tin, nút ở tin cuối.
  const row=k=>`• Gói ${k}: ${k}000 like giá ${k}0.000đ`,list=k=>Array.from({length:k},(_,i)=>row(i+1)).join('\n'),step=k=>({id:'s9',text:list(k),buttons:[{title:'Đặt đơn',next:'s1'}]});
  for(const [k,parts] of [[10,1],[30,1],[120,3]]){flowRow.steps[2]=step(k);sent.length=0;await wh.handle({object:'run_flow',pageId:'123',psid:'9',flowId:flowRow.id,stepId:'s9'});
    const ms=sent.map(x=>x.message),text=m=>m.text||m.attachment.payload.text;assert.equal(ms.length,parts,k+' dòng');assert.equal(ms.map(text).join('\n'),list(k),'không mất chữ');
    assert.ok(ms.every(m=>(m.text||'').length<=2000&&(m.attachment?.payload.text||'').length<=640));assert.equal(!!ms.at(-1).attachment,k===10);if(k>10)assert.equal(ms.at(-1).quick_replies[0].title,'Đặt đơn');}
  // >3 nút: trả lời nhanh cho nút thường, nút link thành dòng chữ; toàn nút link thì không gửi quick_replies rỗng.
  const f={id:'F'},u=t=>({title:t,url:'https://x/'+t}),n=t=>({title:t,next:'s2'});
  const m1=wh.stepMessage(f,{text:'Chọn',buttons:[n('A'),n('B'),n('C'),u('Web')]},{});
  assert.deepEqual(m1.quick_replies.map(q=>q.title),['A','B','C']);assert.match(m1.text,/Web: https:\/\/x\/Web/);
  const m2=wh.stepMessage(f,{text:'Chọn',buttons:[u('a'),u('b'),u('c'),u('d')]},{});
  assert.equal(m2.quick_replies,undefined);assert.match(m2.text,/d: https:\/\/x\/d/);
  // Cắt tiêu đề nút 20 ký tự không tách đôi emoji.
  const t=wh.stepMessage(f,{text:'x',buttons:[n('1234567890123456789😀')]},{}).attachment.payload.buttons[0].title;
  assert.equal(t,'1234567890123456789😀');assert.equal(wh.stepMessage(f,{text:'x',buttons:[n('12345678901234567890😀')]},{}).attachment.payload.buttons[0].title,'12345678901234567890');
  // Thẻ: không thẻ có tiêu đề → null (bot gửi chữ thay); ảnh không phải link http bị bỏ.
  assert.equal(wh.cardsMessage(f,{cards:[{subtitle:'x'}]}),null);
  assert.deepEqual(wh.cardsMessage(f,{cards:[{title:'T',image:'blob:abc'}]}).attachment.payload.elements,[{title:'T'}]);
  assert.equal(wh.fill('Chào {{user_full_name}}',{name:'Lan Anh'}),'Chào Lan Anh');
  // Chỉ có họ tên (nhắn riêng bình luận): {tên} / {{user_first_name}} lấy chữ cuối; tên có "$" giữ nguyên.
  assert.equal(wh.fill('{tên} {{user_first_name}} {tên_khách}',{name:'Lan Anh'}),'Anh Anh Lan Anh');
  assert.equal(wh.fill('Chào {{user_full_name}} {name}',{name:'A $& $1'}),'Chào A $& $1 A $& $1');
  assert.equal(wh.fill('Chào {tên}',{}),'Chào bạn');
  // Bước chỉ có thẻ / tin mẫu (nhắn riêng bình luận gửi bằng stepMessage): không gửi "…" trơn.
  assert.equal(wh.stepMessage(f,{cards:[{title:'Gói A'},{title:'Gói B'},{subtitle:'x'}]},{}).text,'• Gói A\n• Gói B');
  const bare=wh.stepMessage(f,{tpl:'bgfb'},{}).text;assert.ok(bare.length>5&&bare!=='…');
  console.log('run-flow ok');
})().catch(e=>{console.error(e);process.exit(1);});
