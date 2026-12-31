// Khách tự đặt đơn trong Messenger (nút "Đặt đơn" của kịch bản): chọn dịch vụ → gói VIP/thường → link → số lượng → báo giá + QR,
// báo giá lưu vào kho chung (app điện thoại tự nhận chuyển khoản). Kịch bản có thẻ trượt ngang + gửi tin mẫu.
const assert=require('assert/strict');
let rules=[];const ruleQs=[],sent=[],state={conv:{page_id:'P',psid:'U',name:'Lan Anh',pic:'x',unread:0,flow:null}},vault={
  svc:{at:1,value:{invoice:{bin:'970416',acc:'83301',holder:'NGUYEN HUU VAN'},packages:[
    {id:'a',name:'Facebook · Like bài viết VIP',kind:'unit',unitPrice:30,serviceId:11,min:100,max:50000},
    {id:'b',name:'Facebook · Like bài viết thường',kind:'unit',unitPrice:15,serviceId:12},
    {id:'c',name:'TikTok · Follow',kind:'fixed',qty:1000,price:90000,serviceId:13}]}},
  tpl:{at:1,value:{templates:[{shortcut:'/bgfb',content:'Chào {tên_khách}! Bảng giá FB:',imageData:'data:image/png;base64,iVBORw0KGgo='}]}},
  quotes:{at:1,value:{items:[],gone:{}}}};
const flowRow={id:'f1',name:'Bảng giá',steps:[{id:'s1',text:'Chọn nhé {{user_first_name}}',cards:[{title:'Facebook',image:'https://x/fb.jpg',buttons:[{title:'Xem bảng giá',next:'s2'},{title:'Đặt đơn',order:true,platform:'Facebook'}]}]},{id:'s2',tpl:'bgfb',buttons:[{title:'Đặt đơn',order:true}]}]};
process.env.SUPABASE_URL='https://db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';
global.fetch=async(url,opt={})=>{
  const u=new URL(url),method=opt.method||'GET',table=u.pathname.split('/').pop();
  const ok=out=>({ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out});
  if(u.hostname==='graph.facebook.com'){
    if(table==='message_attachments')return ok({attachment_id:'ATT1'});
    if(table==='messages'){sent.push(JSON.parse(opt.body).message);return ok({message_id:'m'+sent.length});}
    return ok({});
  }
  if(table==='page_tokens')return ok([{token:'pt'}]);
  if(table==='page_settings')return ok([{bot_enabled:true}]);
  if(table==='push_devices')return ok([{fb_user_id:'42'}]);
  if(table==='flows')return ok([flowRow]);
  if(table==='rules'){ruleQs.push(u.search);return ok(rules);}
  if(table==='messages'&&method==='POST')return ok([{id:1}]); // tin mới: PostgREST trả dòng vừa ghi
  if(table==='pages')return ok([{name:'Shop',picture:''}]);
  if(table==='conversations'){if(method==='GET')return ok([state.conv]);if(method==='PATCH')Object.assign(state.conv,JSON.parse(opt.body));return ok([]);}
  if(table==='vault_patch'){Object.assign(vault,JSON.parse(opt.body).p_parts);return ok(true);}
  if(table==='user_vault'){
    if(method==='GET'){const sel=u.searchParams.get('select');if(sel.startsWith('data,')&&!sel.includes(':'))return ok([{data:JSON.parse(JSON.stringify(vault))}]);
      const row={};for(const p of sel.split(','))row[p.split(':')[0]]=vault[p.split(':')[0]];return ok([row]);}
    Object.assign(vault,JSON.parse(opt.body).data);return ok([]);
  }
  return ok([]);
};
const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];
const wh=require('../../server/fb-webhook.ts');require.extensions['.ts']=ext;
const ev=m=>wh.handle({object:'page',entry:[{id:'P',messaging:[{sender:{id:'U'},recipient:{id:'P'},...m}]}]});
const post=p=>ev({postback:{payload:p,title:'x'}}),say=t=>ev({message:{mid:'c'+Math.random(),text:t}});
(async()=>{
  // Kịch bản: thẻ trượt ngang có ảnh, nút Đặt đơn theo nền tảng; bước gửi tin mẫu (chữ + ảnh tải lên Facebook).
  await post('FLOW:f1');
  assert.equal(sent.at(-2).text,'Chọn nhé Anh','{{user_first_name}} in flow text');
  const cards=sent.at(-1).attachment.payload;
  assert.equal(cards.template_type,'generic');
  assert.equal(cards.elements[0].image_url,'https://x/fb.jpg');
  assert.deepEqual(cards.elements[0].buttons.map(b=>b.payload),['STEP:f1:s2','ORDER:p:Facebook']);
  sent.length=0;await post('STEP:f1:s2');
  assert.equal(sent[0].text,'Chào Lan Anh! Bảng giá FB:','template text with customer name');
  assert.equal(sent[1].attachment.payload.attachment_id,'ATT1','template image uploaded once and sent by id');
  assert.equal(sent[2].attachment.payload.buttons[0].payload,'ORDER:');
  // Lần gửi sau: nhớ chữ + mã ảnh, không đọc lại cả phần tin mẫu (vài MB); sửa mẫu (mốc đổi) thì đọc lại.
  {const f=global.fetch,mem={},reads=[];global.fetch=async(url,o={})=>{const u=new URL(String(url)),t=u.pathname.split('/').pop(),r=x=>({ok:true,status:200,text:async()=>JSON.stringify(x),json:async()=>x});
      if(t==='app_config'){if(o.method==='POST'){const b=JSON.parse(o.body);mem[b.key]=b.value;return r([b]);}const k=u.searchParams.get('key').slice(3);return r(mem[k]?[{value:mem[k]}]:[]);}
      if(t==='user_vault'&&u.searchParams.get('select')==='at:data->tpl->at')return r([{at:vault.tpl.at}]);
      if(t==='user_vault'&&/tpl:data->tpl/.test(u.searchParams.get('select')))reads.push(1);
      return f(url,o);};
    await post('STEP:f1:s2');const n=reads.length;assert.ok(n>=1);sent.length=0;await post('STEP:f1:s2');
    assert.equal(reads.length,n,'template part not read again');assert.equal(sent[0].text,'Chào Lan Anh! Bảng giá FB:');assert.equal(sent[1].attachment.payload.attachment_id,'ATT1');
    const was=vault.tpl.value.templates[0].content;vault.tpl.at++;vault.tpl.value.templates[0].content='Giá mới';sent.length=0;await post('STEP:f1:s2');assert.equal(sent[0].text,'Giá mới');
    vault.tpl.value.templates[0].content=was;vault.tpl.at++;global.fetch=f;sent.length=0;}
  // Khách bấm "Gặp nhân viên": bot tạm im với khách này (mặc định 30 phút).
  await ev({postback:{payload:'STEP:f1:s2',title:'Gặp nhân viên'}});
  assert.ok(new Date(state.conv.bot_paused_until)-Date.now()>29*60e3);
  state.conv.bot_paused_until=null;
  // Đặt đơn: nền tảng → dịch vụ → VIP/thường
  sent.length=0;await post('ORDER:');
  assert.deepEqual(sent[0].quick_replies.map(q=>q.title),['Facebook','TikTok']);
  await post('ORDER:p:Facebook');
  assert.deepEqual(sent[1].quick_replies.map(q=>q.title),['Like bài viết']);
  await post('ORDER:g:a');
  assert.deepEqual(sent[2].attachment.payload.buttons.map(b=>b.title),['⭐ Gói VIP','Gói thường','❓ VIP khác gì?']);
  await post('ORDER:i:a');
  assert.match(sent[3].text,/Gói VIP:.*\n.*Gói thường:/);assert.equal(sent[4].attachment.payload.buttons.length,3);
  await post('ORDER:k:a');
  assert.equal(state.conv.flow.ask,'order');
  await say('ok bạn');
  assert.match(sent.at(-1).text,/chưa thấy link/);
  // Giữa chừng khách hỏi chuyện khác khớp từ khoá: thoát đặt đơn, trả lời từ khoá; bấm lại gói để tiếp tục.
  rules=[{id:'r1',enabled:true,keywords:['bảo hành'],match:'contains',reply:'BH nhé'}];
  await say('bảo hành sao bạn');
  assert.equal(sent.at(-1).text,'BH nhé');assert.equal(state.conv.flow,null);
  // Hoà ưu tiên: quy tắc tạo trước thắng, như ô "Thử từ khoá" trên app (app nạp rules theo created_at).
  assert.match(decodeURIComponent(ruleQs.at(-1)),/order=created_at\.asc/);
  rules=[];await post('ORDER:k:a');
  await say('làm giúp mình https://facebook.com/lan/posts/1 nha');
  assert.match(sent.at(-1).text,/bao nhiêu.*\n.*tối thiểu 100/);
  assert.deepEqual(sent.at(-1).quick_replies.map(q=>q.title),['100','500','1.000','5.000']);
  // Số lượng ngoài giới hạn máy chủ của gói: hỏi lại, không cho vào giỏ.
  await say('50');assert.match(sent.at(-1).text,/từ 100/);
  await say('60000');assert.match(sent.at(-1).text,/tối đa 50\.000/);
  // Đang chờ số lượng mà khách dán lại link: hỏi lại số lượng, không lấy chữ số trong link làm số lượng.
  await say('https://facebook.com/lan/posts/1');assert.match(sent.at(-1).text,/bao nhiêu/);
  await say('500');
  assert.match(sent.at(-1).attachment.payload.text,/Like bài viết VIP · SL 500 · 15\.000đ/);
  // Thêm link TikTok (gói cố định: không hỏi số lượng) rồi yêu cầu báo giá
  await post('ORDER:p:TikTok');await post('ORDER:g:c');
  await say('https://tiktok.com/@lan');
  assert.match(sent.at(-1).attachment.payload.text,/2\. Follow · SL 1\.000 · 90\.000đ/);
  sent.length=0;await post('ORDER:quote');
  const q=vault.quotes.value.items[0];
  assert.equal(q.state,'quote');assert.equal(q.sell,105000);assert.equal(q.source,'bot');assert.equal(q.psid,'U');assert.equal(q.pageKey,'P');
  assert.match(q.payCode,/^DV[A-Z2-9]{6}$/);
  assert.deepEqual(q.lines.map(l=>[l.serviceId,l.qty,l.sell,l.link]),[['11',500,15000,'https://facebook.com/lan/posts/1'],['13',1000,90000,'https://tiktok.com/@lan']]);
  const qp=sent[0].attachment.payload;assert.match(qp.text,new RegExp('STK 83301.*\\n.*BẮT BUỘC ghi đúng: '+q.payCode));
  assert.equal(qp.buttons.length,1);assert.equal(qp.buttons[0].webview_height_ratio,'tall');assert.ok(qp.buttons[0].title.length<=20);assert.match(qp.buttons[0].url,new RegExp('copy\\.html\\?b=ACB&n=.+&a=83301&m=105000&c='+q.payCode+'$'));
  assert.match(sent[1].attachment.payload.url,/img\.vietqr\.io\/image\/970416-83301-.*amount=105000&addInfo=DV/);
  assert.deepEqual(sent[2].attachment.payload.buttons.map(b=>b.payload),['ORDER:paid:'+q.id,'ORDER:cancel:'+q.id]);
  assert.ok(sent[2].attachment.payload.buttons.every(b=>b.title.length<=20),'button titles ≤ 20 chars (Messenger limit)');
  assert.equal(state.conv.flow,null);
  // Khách bấm đã chuyển khoản → ghi saidPaidAt (máy chủ nhắn chờ admin sau 10 phút nếu app chưa nhận tiền)
  sent.length=0;await post('ORDER:paid:'+q.id);
  assert.ok(vault.quotes.value.items[0].saidPaidAt>0);
  assert.match(sent[0].text,/tự chạy/);
  // Đã thu tiền rồi mà khách bấm lại / huỷ: không huỷ báo giá đã thu
  vault.quotes.value.items[0].state='paid';sent.length=0;await post('ORDER:cancel:'+q.id);
  assert.match(sent[0].text,/đã nhận tiền/);assert.equal(vault.quotes.value.items.length,1);
  // fb-admin: 10 phút sau chưa thấy tiền → nhắn chờ admin 1 lần
  const ad=(()=>{const e=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const m=require('../../server/fb-admin.ts');require.extensions['.ts']=e;return m;})();
  Object.assign(vault.quotes.value.items[0],{state:'quote',pageKey:'123',saidPaidAt:Date.now()-11*60e3});
  const pw=new Set();global.fetch=(f=>async(url,opt={})=>{const u=new URL(url);
    if(u.pathname.endsWith('/app_config')&&opt.method==='POST'){const k=JSON.parse(opt.body).key,out=pw.has(k)?[]:[{key:k}];pw.add(k);return {ok:true,status:200,text:async()=>JSON.stringify(out)};}
    if(u.pathname.endsWith('/user_vault')&&(opt.method||'GET')==='GET'&&u.searchParams.get('select').includes('quotes:'))return {ok:true,status:200,text:async()=>JSON.stringify([{fb_user_id:'42',quotes:vault.quotes,svc:vault.svc}])};return f(url,opt);})(global.fetch);
  sent.length=0;assert.deepEqual(await ad.paidWaits(),{paidWaits:1});
  assert.match(sent[0].text,/Admin đang kiểm tra/);
  assert.ok(vault.quotes.value.items[0].waitSentAt>0);
  assert.deepEqual(await ad.paidWaits(),{paidWaits:0},'only once');
  // App ghi đè kho bằng bản cũ (mất waitSentAt): khoá máy chủ vẫn không nhắn khách lần 2.
  delete vault.quotes.value.items[0].waitSentAt;sent.length=0;
  assert.deepEqual(await ad.paidWaits(),{paidWaits:0},'server claim, not only waitSentAt');assert.equal(sent.length,0);
  // Chữ lưu cho tin có nút / thẻ (app hiện thay vì "Tin có nút bấm"):
  assert.equal(wh.shownText({attachment:{type:'template',payload:{template_type:'generic',elements:[{title:'FB',buttons:[{title:'Xem'}]},{title:'TT'}]}}}),'🃏 FB\n[Xem]\n🃏 TT');
  assert.equal(wh.shownText({text:'Hi',quick_replies:[{title:'A'},{title:'B'}]}),'Hi\n[A] [B]');
  assert.equal(wh.echoText({attachments:[{type:'template',payload:{template_type:'button',text:'Báo giá',buttons:[{title:'Copy'}]}}]}),'Báo giá\n[Copy]');
  assert.equal(wh.echoText({attachments:[{type:'image',payload:{url:'x'}}]}),'[ảnh]');assert.equal(wh.echoText({text:'a'}),'a');assert.equal(wh.echoText({}),'');
  // Link dài: giỏ vẫn hiện tạm tính (≤ 640 ký tự), báo giá 10 dòng vẫn ≤ 2000 ký tự và còn mã chuyển khoản.
  const long='https://facebook.com/lan/posts/1?'+'x'.repeat(700);
  await post('ORDER:reset');await post('ORDER:k:a');await say(long);await say('500');
  const cartText=sent.at(-1).attachment.payload.text;
  assert.match(cartText,/Tạm tính: 15\.000đ/);assert.ok(cartText.length<=640);
  const qt=wh.quoteTextOf({sell:1,payCode:'DVABCDEF',lines:Array.from({length:10},()=>({displayName:'Like bài viết VIP',qty:1000,sell:30000,link:long}))},vault.svc.value.invoice);
  assert.ok(qt.length<=2000,'quote fits one Messenger text');assert.match(qt,/ghi đúng: DVABCDEF/);
  // Nhân viên trả lời tay giữa lúc bot chờ link: bỏ trạng thái đặt đơn (hết tạm dừng bot không đòi link mãi).
  await post('ORDER:k:a');assert.equal(state.conv.flow.ask,'order');
  await wh.handle({object:'page',entry:[{id:'P',messaging:[{sender:{id:'P'},recipient:{id:'U'},message:{is_echo:true,mid:'e1',text:'để mình xem nhé'}}]}]});
  assert.equal(state.conv.flow,null);
  // Khách bấm "Gặp nhân viên" lúc đang đặt đơn: cũng bỏ trạng thái chờ link.
  await post('ORDER:k:a');await ev({postback:{payload:'REPLY:Dạ chờ xíu',title:'Gặp nhân viên'}});
  assert.equal(state.conv.flow,null);state.conv.bot_paused_until=null;
  // Nút cũ trỏ tới bước đã xoá: chạy lại bước đầu, không im lặng.
  sent.length=0;await post('STEP:f1:da-xoa');
  assert.equal(sent.at(-1).attachment.payload.template_type,'generic');
  // Gói tối đa < 1.000: ví dụ số lượng không vượt tối đa.
  vault.svc.value.packages[0].max=500;await post('ORDER:k:a');await say(long);await say('5');
  assert.match(sent.at(-1).text,/vd 500\)/);
  // Bước gửi STK (kịch bản Hướng dẫn chuyển khoản) gửi kèm ảnh VietQR: có báo giá đang chờ → có sẵn số tiền + mã DV; chưa có → QR tài khoản.
  assert.equal(wh.wantsPayQr({text:'ACB · STK 83301'}),true);assert.equal(wh.wantsPayQr({text:'ACB · STK 83301',qr:false}),false);
  assert.equal(wh.wantsPayQr({text:'Cảm ơn ạ'}),false);assert.equal(wh.wantsPayQr({text:'x',qr:true}),true);
  const now=Date.now(),qs=[{id:'q1',state:'quote',psid:'U',sell:70000,payCode:'DVOLD111',at:now-5e3,expiresAt:now+1e6},
    {id:'q2',state:'quote',psid:'U',sell:90000,payCode:'DVNEW222',at:now,expiresAt:now+1e6},{id:'q3',state:'paid',psid:'U',sell:1,payCode:'DVPAID33',at:now+1},
    {id:'q4',state:'quote',psid:'U',sell:5,payCode:'DVEXP444',at:now+2,expiresAt:now-1},{id:'q5',state:'quote',psid:'X',sell:5,payCode:'DVOTH555',at:now+3}];
  assert.equal(wh.openQuoteOf(qs,'U').payCode,'DVNEW222');assert.equal(wh.openQuoteOf(qs,'Z'),null);
  flowRow.steps.push({id:'ck',text:'🏦 ACB · STK 83301',qr:true,buttons:[{title:'Đã chuyển rồi',next:'s2'}]});
  vault.quotes.value.items=[];state.conv.flow=null;sent.length=0;await post('STEP:f1:ck');
  const img=sent.filter(m=>m.attachment?.type==='image');
  assert.equal(img.length,1);assert.match(img[0].attachment.payload.url,/img\.vietqr\.io\/image\/970416-83301-compact2\.png\?accountName=NGUYEN/);
  assert.doesNotMatch(img[0].attachment.payload.url,/amount=/);
  vault.quotes.value.items=qs;sent.length=0;await post('STEP:f1:ck');
  const u2=sent.find(m=>m.attachment?.type==='image').attachment.payload.url;
  assert.match(u2,/amount=90000&addInfo=DVNEW222/);assert.ok(sent.some(m=>/DVNEW222 · 90\.000đ/.test(m.attachment?.payload.text||'')&&/a=83301&m=90000&c=DVNEW222/.test(m.attachment.payload.buttons[0].url)));
  // Chưa có tài khoản ngân hàng: không gửi ảnh hỏng.
  const inv=vault.svc.value.invoice;vault.svc.value.invoice={};sent.length=0;await post('STEP:f1:ck');
  assert.equal(sent.filter(m=>m.attachment?.type==='image').length,0);vault.svc.value.invoice=inv;
  console.log('bot-order ok');
})().catch(e=>{console.error(e);process.exit(1);});
