// Menu & lời chào: xoá bằng tên viết hoa (không có GREETING), lỗi "chưa là ứng dụng chính" không làm hỏng phần còn lại,
// webhook báo rõ khi Facebook chỉ gửi bản standby.
const fs=require('fs'),vm=require('vm'),assert=require('assert/strict');
const bot=fs.readFileSync(__dirname+'/../../js/bot.js','utf8').replace(/\r/g,'');
const part=bot.slice(bot.indexOf('  const NOT_PRIMARY'),bot.indexOf('  // ── Menu & lời chào ──'));
const lib={URL,MetaAIProtocol:{}};lib.window=lib;vm.runInNewContext(fs.readFileSync(__dirname+'/../../js/lib/pure.js','utf8'),lib);
const App={};vm.runInNewContext(part,{App,Pure:lib.Pure,api:null,Error,RegExp});
const page={id:'P',access_token:'tok'};
function caller(fail){const calls=[];return {calls,call:async(path,params,method,token)=>{calls.push({path,params:JSON.parse(JSON.stringify(params)),method,token});if(fail&&method==='POST'&&params.persistent_menu)throw new Error(fail);return {result:'success'};}};}
(async()=>{
  let c=caller();let r=await App.applyMessengerProfile(page,{greeting:'',persistent_menu:[],ice_breakers:[]},c.call);
  assert.equal(c.calls[0].method,'POST');assert.equal(c.calls[0].params.greeting,undefined);
  assert.deepEqual(c.calls[1],{path:'/me/messenger_profile',params:{fields:['PERSISTENT_MENU','ICE_BREAKERS']},method:'DELETE',token:'tok'},'delete uses Facebook\'s uppercase names and never "greeting"');
  assert.ok(!JSON.stringify(c.calls).includes('"greeting"]'));assert.match(r.notes.join(' '),/giữ lời chào cũ/);
  const full={greeting:'Chào {{user_first_name}}',persistent_menu:[{title:'Cần tư vấn',type:'flow',value:'f1'}],ice_breakers:[{question:'Ship tỉnh?'}]};
  c=caller();r=await App.applyMessengerProfile(page,full,c.call);assert.equal(c.calls.length,1,'nothing to delete when all set');assert.equal(c.calls[0].params.persistent_menu[0].call_to_actions[0].payload,'FLOW:f1');assert.equal(r.menuBlocked,false);
  c=caller('(#100) Không thể đặt menu cố định vì bạn chưa đặt ứng dụng của mình làm ứng dụng chính/mặc định cho trang.');r=await App.applyMessengerProfile(page,full,c.call);
  assert.equal(c.calls.length,2,'retried once without the menu');assert.equal(c.calls[1].params.persistent_menu,undefined);assert.equal(c.calls[1].params.greeting[0].text,'Chào {{user_first_name}}');assert.ok(c.calls[1].params.ice_breakers);
  assert.ok(!c.calls.some(x=>x.method==='DELETE'),'the existing menu is not deleted just because it could not be updated');assert.equal(r.menuBlocked,true);assert.match(r.notes[0],/ứng dụng nhận tin chính/);
  c=caller('Invalid OAuth access token');await assert.rejects(App.applyMessengerProfile(page,full,c.call),/Invalid OAuth/,'other errors are reported, not swallowed');
  assert.match(bot,/App\.applyMessengerProfile\(live, row\)/,'menu save applies with the fresh login token');
  const admin=fs.readFileSync(__dirname+'/../../server/fb-admin.ts','utf8');
  assert.match(admin,/\['persistent_menu', 'PERSISTENT_MENU'\], \['ice_breakers', 'ICE_BREAKERS'\]/);assert.ok(!/\['greeting', 'persistent_menu', 'ice_breakers'\]/.test(admin),'server no longer sends lowercase greeting');
  // Webhook standby
  process.env.SUPABASE_URL='https://db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';const logs=[];
  global.fetch=async(url,opt={})=>{const u=new URL(url),t=u.pathname.split('/').pop();if(u.hostname==='graph.facebook.com')return {json:async()=>({error:{message:'(#10) take_thread_control not allowed'}})};if(t==='logs'){logs.push(JSON.parse(opt.body));}
    const out=t==='messages'&&opt.method==='POST'?[{id:1}]:t==='page_tokens'?[{token:'pt'}]:t==='page_settings'?[{bot_enabled:true}]:[];return {ok:true,text:async()=>JSON.stringify(out),json:async()=>out};};
  const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const wh=require('../../server/fb-webhook.ts');require.extensions['.ts']=ext;
  const ev={object:'page',entry:[{id:'P',standby:[{sender:{id:'U'},recipient:{id:'P'},message:{mid:'m',text:'giá'}}]}]};
  await wh.handle(ev);await wh.handle(ev);
  const warn=logs.filter(l=>l.detail?.where==='standby');assert.equal(warn.length,1,'standby warning logged once per Page, not per message');assert.match(warn[0].detail.message,/msgr_conversation_routing/);
  // Nút "Trả lời" (REPLY:) gửi đúng chữ, kể cả khi bot đang im lặng vì nhân viên vừa chat tay; tin khách gõ thì vẫn im lặng.
  const sent=[];global.fetch=async(url,opt={})=>{const u=new URL(url),t=u.pathname.split('/').pop();
    if(u.hostname==='graph.facebook.com'){if(t==='messages')sent.push(JSON.parse(opt.body));return {json:async()=>({message_id:'mid'})};}
    const out=t==='messages'&&opt.method==='POST'?[{id:1}]:t==='page_tokens'?[{token:'pt'}]:t==='page_settings'?[{bot_enabled:true}]:t==='conversations'&&opt.method==='GET'?[{psid:'U',name:'Lan Anh',unread:0,bot_paused_until:new Date(Date.now()+6e5).toISOString()}]:[];
    return {ok:true,text:async()=>JSON.stringify(out),json:async()=>out};};
  await wh.handle({object:'page',entry:[{id:'P',messaging:[{sender:{id:'U'},recipient:{id:'P'},postback:{title:'Giá',payload:'REPLY:Chào {tên}, giá 100k'}}]}]});
  assert.equal(sent.length,1);assert.equal(sent[0].message.text,'Chào Anh, giá 100k');assert.equal(sent[0].message.metadata,'mabot');
  await wh.handle({object:'page',entry:[{id:'P',messaging:[{sender:{id:'U'},recipient:{id:'P'},message:{mid:'m2',text:'giá'}}]}]});
  assert.equal(sent.length,1,'typed message still waits while staff pause is on');
  // Nút trả lời nhanh của kịch bản vẫn chạy khi bot đang im lặng.
  await wh.handle({object:'page',entry:[{id:'P',messaging:[{sender:{id:'U'},recipient:{id:'P'},message:{mid:'m3',text:'Đặt',quick_reply:{payload:'REPLY:Ok {tên}'}}}]}]});
  assert.equal(sent.length,2,'quick reply tap answered during pause');assert.equal(sent[1].message.text,'Ok Anh');
  // Mục menu 'text' (như khách gõ): khớp từ khoá → chạy quy tắc; không khớp mà là câu trả lời cũ của app → gửi đúng chữ; Bắt đầu không có kịch bản → lời chào.
  const patches=[],dbPosts=[];let rulesOut=[{id:'r1',enabled:true,keywords:['bảng giá'],reply:'Bảng giá: 50k'}],setOut={bot_enabled:true,greeting:'Chào {{user_first_name}}! {{page_name}}'};
  global.fetch=async(url,opt={})=>{const u=new URL(url),t=u.pathname.split('/').pop();
    if(u.hostname==='graph.facebook.com'){if(t==='messages')sent.push(JSON.parse(opt.body));return {json:async()=>({message_id:'mid'+sent.length})};}
    if(opt.method==='PATCH')patches.push([u.pathname+u.search,JSON.parse(opt.body)]);if(opt.method==='POST'&&t==='messages')dbPosts.push({...JSON.parse(opt.body),_q:u.search,_prefer:opt.headers?.Prefer});
    const out=t==='messages'&&opt.method==='POST'?[{id:1}]:t==='page_tokens'?[{token:'pt'}]:t==='page_settings'?[setOut]:t==='rules'?rulesOut:t==='conversations'&&opt.method==='GET'?[{psid:'U',name:'Lan Anh',unread:0}]:[];
    return {ok:true,text:async()=>JSON.stringify(out),json:async()=>out};};
  const tap=p=>wh.handle({object:'page',entry:[{id:'P',messaging:[{sender:{id:'U'},recipient:{id:'P'},postback:{title:'x',payload:p}}]}]});
  sent.length=0;await tap('TEXT:cho mình xin bảng giá');assert.equal(sent[0].message.text,'Bảng giá: 50k','PC "như khách gõ" phrase runs the keyword rule, not echoed back');
  sent.length=0;await tap('TEXT:Shop ship toàn quốc 2-3 ngày');assert.equal(sent[0].message.text,'Shop ship toàn quốc 2-3 ngày','old app answer stored as text is sent as the reply');
  sent.length=0;await tap('GET_STARTED');assert.equal(sent[0].message.text,'Chào Anh!','Get Started without a flow sends the greeting');
  // Câu hỏi gợi ý / nút trả lời nhanh không có câu trả lời: không nhại lại câu khách bấm, gửi câu mặc định.
  setOut={bot_enabled:true,fallback_text:'Shop sẽ trả lời ngay'};
  sent.length=0;await wh.handle({object:'page',entry:[{id:'P',messaging:[{sender:{id:'U'},recipient:{id:'P'},postback:{title:'Shop ở đâu vậy ạ?',payload:'TEXT:Shop ở đâu vậy ạ?'}}]}]});
  assert.equal(sent[0].message.text,'Shop sẽ trả lời ngay','ice breaker without an answer gets the fallback, not an echo');
  sent.length=0;await wh.handle({object:'page',entry:[{id:'P',messaging:[{sender:{id:'U'},recipient:{id:'P'},message:{mid:'q1',text:'Mình muốn đặt hàng',quick_reply:{payload:'TEXT:Mình muốn đặt hàng'}}}]}]});
  assert.equal(sent[0].message.text,'Shop sẽ trả lời ngay','quick reply TEXT: is not echoed back');
  setOut={bot_enabled:true,greeting:'Chào {{user_full_name}}!'};sent.length=0;await tap('GET_STARTED');assert.equal(sent[0].message.text,'Chào Lan Anh!','{{user_full_name}} keeps the full name');
  dbPosts.length=0;sent.length=0;await tap('REPLY:Ok');const botRow=dbPosts.find(m=>m.by_bot);
  assert.equal(botRow._q,'?on_conflict=mid');assert.equal(botRow._prefer,'resolution=merge-duplicates','bot row wins over an earlier echo with the same mid');
  setOut={bot_enabled:true,greeting:'Chào {{user_first_name}}! {{page_name}}'};
  setOut={bot_enabled:true,fallback_text:'Shop sẽ trả lời ngay'};sent.length=0;await tap('GET_STARTED');assert.equal(sent[0].message.text,'Shop sẽ trả lời ngay','no greeting → fallback text');
  // Tin gửi hàng loạt / gửi thử (gắn mabot): lưu tin, không cho bot im lặng; tin chỉ có ảnh của nhân viên → "[ảnh]".
  patches.length=0;dbPosts.length=0;
  await wh.handle({object:'page',entry:[{id:'P',messaging:[{sender:{id:'P'},recipient:{id:'U'},message:{mid:'e1',is_echo:true,text:'Khuyến mãi',metadata:'mabot'}}]}]});
  assert.equal(dbPosts[0].text,'Khuyến mãi');assert.equal(dbPosts[0].by_bot,undefined,'bulk/test echo is not by_bot (does not mute the 12h fallback)');assert.deepEqual(dbPosts[0].payload,{mabot:true});assert.ok(!patches.some(([,b])=>'bot_paused_until' in b),'bulk/test echo does not pause the bot');assert.equal(patches[0][1].last_text,'Khuyến mãi');
  await wh.handle({object:'page',entry:[{id:'P',messaging:[{sender:{id:'P'},recipient:{id:'U'},message:{mid:'e2',is_echo:true,attachments:[{type:'image'}]}}]}]});
  assert.equal(dbPosts[1].text,'[ảnh]');const staff=patches.find(([,b])=>'bot_paused_until' in b);assert.ok(staff,'staff echo still pauses');assert.equal(staff[1].last_text,'[ảnh]');
  console.log('PASS: Messenger profile deletes with uppercase fields (never greeting), menu blocked by non-primary app falls back without breaking greeting/ice breakers or deleting the old menu, other errors surface, fresh login token used, webhook warns once on standby-only delivery.');
})().catch(e=>{console.error(e);process.exitCode=1;});
