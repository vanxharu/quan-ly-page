// fb-admin "inbox": app Android đọc hội thoại từ CSDL, chỉ Page của đúng tài khoản Facebook (xác minh token).
const assert=require('assert');
// Tin mẫu luôn là hôm qua (thống kê chỉ đọc 7 ngày gần nhất), để test không hỏng theo ngày chạy.
const D=new Date(Date.now()-864e5).toISOString().slice(0,10);
(async()=>{
  process.env.SUPABASE_URL='db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';process.env.FB_APP_SECRET='s';
  const req=[],bodies={};
  global.fetch=async(url,o={})=>{url=String(url);req.push(url);if(o.body)bodies[url]=JSON.parse(o.body);let out=[];
    if(url.includes('debug_token'))out={data:{is_valid:true,app_id:'1062977306762250',user_id:'77'}};
    else if(url.includes('/me/accounts'))out={data:[{id:'1'},{id:'2'}]};
    else if(url.includes('/rest/v1/push_devices'))out=[{page_ids:['1','2']},{page_ids:['2']}];
    else if(url.includes('/rest/v1/conversations'))out=[{page_id:'1',psid:'9',name:'Lan',read_watermark:'2026-12-14T05:00:00Z'}];
    else if(url.includes('/rest/v1/messages')&&url.includes('created_at=gte'))out=[{page_id:'1',psid:'9',from_page:false,created_at:`${D}T02:10:00Z`},{page_id:'1',psid:'9',from_page:false,created_at:`${D}T02:20:00Z`},{page_id:'1',psid:'8',from_page:true,created_at:`${D}T03:00:00Z`}];
    else if(url.includes('/rest/v1/messages'))out=[{from_page:false,text:'hi'}];
    else if(url.includes('/rest/v1/page_settings'))out=[{page_id:'1',bot_enabled:false}];
    return {ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out};};
  const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const {serve}=require('../../server/fb-admin.ts');require.extensions['.ts']=ext;
  const call=async b=>(await serve(new Request('https://x/',{method:'POST',body:JSON.stringify({action:'inbox',userToken:'T',...b})}))).json();
  const a=await call({});
  assert.deepEqual(a.conversations,[{page_id:'1',psid:'9',name:'Lan',read_watermark:'2026-12-14T05:00:00Z'}]);
  assert.match(req.find(u=>u.includes('/rest/v1/conversations')),/page_id=in\.\(1,2\)/,'only the user\'s Pages, deduplicated');
  assert.ok(req.some(u=>u.includes('push_devices?fb_user_id=eq.77')));
  const one=await call({pageId:'2',psid:'9'});
  assert.deepEqual(one.messages,[{from_page:false,text:'hi'}]);
  assert.equal(one.readAt,'2026-12-14T05:00:00Z','seen mark returned');
  assert.match((await call({pageId:'3',psid:'9'})).error,/Không có quyền/,'other Page refused');
  assert.match((await call({pageId:'1',psid:'9)'})).error,/Không có quyền/,'bad psid refused');
  const writes=[];const f0=global.fetch;global.fetch=async(u,o={})=>{if(o.method==='PATCH')writes.push([String(u),JSON.parse(o.body)]);return f0(u,o);};
  assert.deepEqual((await call({action:'bot',pageId:'1',enabled:false})).pages,[{page_id:'1',bot_enabled:false}]);
  assert.ok(writes.some(([u,b])=>u.includes('page_settings?page_id=eq.1')&&b.bot_enabled===false));
  await call({action:'bot',pageId:'1',psid:'9',minutes:60});
  const pause=writes.find(([u])=>u.includes('conversations?page_id=eq.1&psid=eq.9'))[1].bot_paused_until;
  assert.ok(Date.parse(pause)>Date.now()+59*60e3,'pause one hour');
  await call({action:'bot',pageId:'1',psid:'9',minutes:0});
  assert.equal(writes.at(-1)[1].bot_paused_until,null,'resume');
  await call({action:'bot_settings',pageId:'1',set:{fallback_text:'Chào bạn',evil:1},rules:{upsert:[{name:'giá',keywords:['giá'],reply:'50k',page_id:'9'}],remove:['x;drop']}});
  const sr=req.filter(u=>u.includes('page_settings?on_conflict')||u.endsWith('/rest/v1/rules'));
  assert.equal(sr.length,2,'settings upsert + new rule');
  const sb=bodies[sr[0]],rb=bodies[sr[1]];
  assert.equal(sb.fallback_text,'Chào bạn');assert.equal(sb.evil,undefined,'unknown column dropped');assert.equal(sb.page_id,'1');
  assert.equal(rb.page_id,'1','rule stays on the checked Page');assert.equal(rb.kind,'message');
  assert.match((await call({action:'bot_settings',pageId:'5',set:{bot_enabled:false}})).error,/Không có quyền/);
  assert.match((await call({action:'bot',pageId:'5',enabled:true})).error,/Không có quyền/);
  const st=await call({action:'stats'});
  const p1=st.pages['1'];assert.deepEqual({inbound:p1.inbound,outbound:p1.outbound,customers:p1.customers},{inbound:2,outbound:1,customers:1});
  assert.equal(st.hours[9],2,'02:xx UTC counts as 9h Vietnam time');assert.ok(req.some(u=>u.includes('limit=1000&offset=0')),'stats read in 1000-row pages (Supabase max rows)');
  assert.equal(req.filter(u=>u.includes('debug_token')).length,1,'Facebook token checked once, then cached (polling must not burn the Graph limit)');
  assert.ok(req.some(u=>u.includes('conversations?page_id=eq.2&psid=eq.9&unread=gt.0')),'opening a chat clears unread');
  // Lưu + áp menu: mục "Trả lời" gửi REPLY:, link sai bị bỏ riêng, lỗi Facebook vẫn báo là đã lưu.
  let prof=null,fbFail=false;const f1=global.fetch;global.fetch=async(u,o={})=>{u=String(u);
    if(u.includes('/rest/v1/page_tokens'))return {ok:true,text:async()=>JSON.stringify([{token:'pt'}])};
    if(u.includes('page_settings?page_id=eq.1&select=*'))return {ok:true,text:async()=>JSON.stringify([{page_id:'1',persistent_menu:[{title:'Giá',type:'reply',value:'Giá 100k'},{title:'Từ khoá',type:'text',value:'giá'},{title:'Ship',type:'text',value:'Shop ship toàn quốc 2-3 ngày'},{title:'Web',type:'url',value:'shop.vn'}],ice_breakers:[{question:'Ship?',text:'Có ship toàn quốc'},{question:'Còn hàng?'}]}])};
    if(u.includes('messenger_profile')){if(fbFail)return {json:async()=>({error:{message:'(#613) rate limit'}})};if(o.method==='POST')prof=JSON.parse(o.body);return {json:async()=>({result:'success'})};}
    return f1(u,o);};
  let r=await call({action:'bot_settings',pageId:'1',set:{greeting:'Chào'},apply:true});
  const acts=prof.persistent_menu[0].call_to_actions;
  assert.deepEqual(acts.map(a=>a.payload||a.url),['REPLY:Giá 100k','TEXT:giá','TEXT:Shop ship toàn quốc 2-3 ngày'],'reply item sends its text, text items always TEXT: (PC "như khách gõ"; webhook answers old-app answers), bad link skipped');
  assert.deepEqual(prof.ice_breakers[0].call_to_actions.map(a=>a.payload),['REPLY:Có ship toàn quốc','TEXT:Còn hàng?']);
  assert.equal(r.applied.skipped,1);assert.deepEqual(r.applied.live,{menu:3,ice:2});
  fbFail=true;r=await call({action:'bot_settings',pageId:'1',set:{greeting:'Chào'},apply:true});
  assert.equal(r.error,undefined,'saved settings are not reported as a failure');assert.equal(r.applied.ok,false);assert.match(r.applied.error,/613/);
  // Chép từ khoá sang Page khác giữ kịch bản / ảnh / nút trả lời nhanh.
  req.length=0;await call({action:'bot_settings',pageId:'1',rules:{upsert:[{name:'giá',keywords:['giá'],reply:'',flow_id:'f',image_url:'i',quick_replies:[{title:'A'}]}]}});
  const nr=bodies[req.filter(u=>u.endsWith('/rest/v1/rules')).at(-1)];assert.deepEqual([nr.flow_id,nr.image_url,nr.quick_replies],['f','i',[{title:'A'}]]);
  // Mục 'text' do app cũ lưu câu trả lời (webhook): chữ dài/nhiều từ là câu trả lời, từ khoá ngắn thì không.
  const {looksLikeAnswer}=(()=>{const e=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];try{return require('../../server/fb-webhook.ts');}finally{require.extensions['.ts']=e;}})();
  for(const v of ['giá','bảng giá','ship cod hcm',''])assert.equal(looksLikeAnswer(v),false,v);
  for(const v of ['Có ship toàn quốc ạ','Giá100k/bộ nha bạn ơi'])assert.equal(looksLikeAnswer(v),true,v);
  // Kho: app gửi have={phần: at} → chỉ nhận phần đã đổi (khỏi tải lại ảnh tin mẫu).
  // Hỏi định kỳ: chỉ hội thoại có tin mới; không có tin mới hơn tin cuối thì trả rỗng.
  req.length=0;await call({since:'2026-12-14T05:00:00Z'});assert.ok(req.some(u=>u.includes('last_at=gte.2026-12-14T05:00:00.000Z')));
  req.length=0;await call({since:'x&y'});assert.ok(!req.some(u=>u.includes('last_at=gte')),'bad since ignored');
  {const f=global.fetch;global.fetch=async(u,o={})=>String(u).includes('/rest/v1/messages')?{ok:true,text:async()=>JSON.stringify([{text:'hi',created_at:'2026-12-14T05:00:00.123456+00:00'}])}:f(u,o);
    assert.deepEqual(await call({pageId:'1',psid:'9',last:'2026-12-14T05:00:00.123456Z'}),{messages:[],same:true});
    assert.equal((await call({pageId:'1',psid:'9',last:'2026-12-14T04:00:00Z'})).messages.length,1);global.fetch=f;}
  const vq=[],f2=global.fetch;global.fetch=async(u,o={})=>String(u).includes('/rest/v1/user_vault')?{ok:true,text:async()=>{vq.push(String(u));return JSON.stringify([u.includes('->at')?{updated_at:'t',tpl:5,crm:9}:u.includes('crm:data->crm')?{crm:{at:9,value:{}}}:{data:{tpl:{at:5,value:{big:1}},crm:{at:9,value:{}}}}]);}}:f2(u,o);
  assert.deepEqual(Object.keys((await call({action:'vault_get'})).data),['tpl','crm'],'no have: everything');
  assert.deepEqual(Object.keys((await call({action:'vault_get',have:{tpl:5,crm:8}})).data),['crm'],'only changed parts');
  assert.ok(!vq.slice(1).some(u=>/tpl:data->tpl(,|$)/.test(u)),'unchanged part is not even read from the database');
  vq.length=0;assert.deepEqual((await call({action:'vault_get',have:{tpl:5,crm:9}})).data,{});assert.equal(vq.length,1,'nothing changed: marks only');
  global.fetch=f2;
  // Page app tự nối (bot tắt) không được tự ẩn/thích bình luận (cột mặc định bật).
  const ps=[];global.fetch=async(u,o={})=>{u=String(u);let out=[];
    if(u.includes('/me/accounts'))out={data:[{id:'4',name:'P4',access_token:'pt4'}]};else if(u.includes('oauth/access_token'))out={access_token:'L'};
    else if(u.includes('/rest/v1/page_tokens')&&!o.method)out=[];else if(u.includes('/rest/v1/page_settings')&&o.method==='POST')ps.push(JSON.parse(o.body));
    else if(u.includes('debug_token'))out={data:{is_valid:true,app_id:'1062977306762250',user_id:'77'}};else if(u.includes('subscribed_apps'))out={success:true};
    return {ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out};};
  await call({action:'push_register',userToken:'T2',fcmToken:'x'.repeat(30)});
  assert.deepEqual(ps,[{page_id:'4',bot_enabled:false,hide_phone:false,hide_link:false,like_comments:false}],'auto-connected Page: no comment automation');
  global.fetch=f2;
  // Page app đã tự nối trước đây (dòng cài đặt tạo cùng lúc với Page, chưa ai sửa) → tắt ẩn/thích một lần; Page Văn đã sửa thì giữ.
  const patched=[];global.fetch=async(u,o={})=>{u=String(u);let out=[];
    if(u.includes('debug_token'))out={data:{is_valid:true,app_id:'1062977306762250',user_id:'77'}};else if(u.includes('/me/accounts'))out={data:[{id:'5'},{id:'6'}]};
    else if(u.includes('/rest/v1/page_tokens'))out=[{token:'pt'}];else if(u.includes('subscribed_apps'))out={success:true};
    else if(u.includes('/rest/v1/pages?'))out=[{id:'5',connected_at:'2026-01-01T00:00:00Z'},{id:'6',connected_at:'2026-01-01T00:00:00Z'}];
    else if(u.includes('/rest/v1/page_settings')&&o.method==='PATCH')patched.push([u,JSON.parse(o.body)]);
    else if(u.includes('/rest/v1/page_settings'))out=[{page_id:'5',bot_enabled:false,hide_phone:true,hide_link:true,like_comments:true,pause_minutes:30,fallback_text:'',greeting:'',persistent_menu:[],ice_breakers:[],updated_at:'2026-01-01T00:00:00.2Z'},
      {page_id:'6',bot_enabled:false,hide_phone:true,hide_link:false,like_comments:false,pause_minutes:30,fallback_text:'',greeting:'',persistent_menu:[],ice_breakers:[],updated_at:'2026-03-01T00:00:00Z'}];
    return {ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out};};
  await call({action:'push_register',userToken:'T3',fcmToken:'y'.repeat(30)});
  assert.deepEqual(patched,[['db.test/rest/v1/page_settings?page_id=in.(5)',{hide_phone:false,hide_link:false,like_comments:false}]],'only the untouched auto-connected row');
  global.fetch=f2;
  // Ứng dụng Meta chưa bật trường đã nhận / standby → push_register tự bật thêm (giữ trường cũ, cùng địa chỉ nhận), một lần.
  const subs=[];global.fetch=async(u,o={})=>{u=String(u);let out=[];
    if(u.includes('debug_token'))out={data:{is_valid:true,app_id:'1062977306762250',user_id:'77'}};else if(u.includes('/me/accounts'))out={data:[]};
    else if(u.includes('/1062977306762250/subscriptions')){if(o.method==='POST')subs.push(JSON.parse(o.body));else out={data:[{object:'page',callback_url:'https://h/fb-webhook',fields:[{name:'messages'},{name:'message_reads'},{name:'feed'}]}]};}
    return {ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out};};
  await call({action:'push_register',userToken:'T4',fcmToken:'z'.repeat(30)});
  await call({action:'push_register',userToken:'T4',fcmToken:'z'.repeat(30)});
  assert.equal(subs.length,1,'app fields fixed once');
  assert.equal(subs[0].callback_url,'https://h/fb-webhook');
  assert.deepEqual(subs[0].fields.split(','),['messages','message_reads','feed','messaging_postbacks','message_echoes','message_deliveries','standby']);
  // Facebook từ chối bật trường: đăng ký thông báo vẫn thành công và không gửi lại mỗi lần (bản hàm mới, chưa bật lần nào).
  const path=require.resolve('../../server/fb-admin.ts');delete require.cache[path];
  const fresh=(()=>{const e=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];try{return require(path);}finally{require.extensions['.ts']=e;}})();
  const f3=global.fetch;global.fetch=async(u,o={})=>{if(String(u).includes('/1062977306762250/subscriptions')&&o.method==='POST'){subs.push(1);const out={error:{message:'Invalid field standby'}};return {ok:true,status:200,json:async()=>out};}return f3(u,o);};
  subs.length=0;
  for(const t of ['T5','T6'])assert.equal((await (await fresh.serve(new Request('https://x/',{method:'POST',body:JSON.stringify({action:'push_register',userToken:t,fcmToken:'w'.repeat(30)})}))).json()).ok,true,'push ok when Graph refuses');
  assert.equal(subs.length,1,'refused app-field POST not retried every call');
  global.fetch=f2;
  console.log('inbox-server ok');
})().catch(e=>{console.error(e);process.exit(1);});
