// Hẹn giờ lên đơn: tới giờ máy chủ tạo đơn Baostar cho báo giá đã thu tiền, ghi đơn, bỏ báo giá, báo khách; chưa tới giờ / đã chạy thì không tạo lại.
const assert=require('assert');
(async()=>{
  process.env.SUPABASE_URL='db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';process.env.FB_APP_SECRET='s';
  const M=60e3,H=36e5,now=Date.parse('2026-12-15T10:00:00Z'),cfg=new Map(),sent=[],adds=[];
  const line=(id,svc,link,qty,sell)=>({id,serviceId:svc,serviceName:'S'+svc,displayName:'Dịch vụ '+svc,link,qty,sell,cost:qty/100,comments:''});
  const base={state:'paid',paidAmount:300,paidAt:now-H,sell:300,pageKey:'1',psid:'9',customer:{name:'Lan'},customerKey:'1|lan'};
  let quotes={at:1,value:{gone:{},items:[
    {...base,id:'q1',payCode:'AB12',scheduleAt:now-M,lines:[line('l1','11','https://fb.com/p/1',1000,100),line('l2','12','https://fb.com/p/1',500,200)]},
    {...base,id:'q2',payCode:'CD34',scheduleAt:now+H,lines:[line('l1','11','https://fb.com/p/2',1000,100)]},            // chưa tới giờ
    {...base,id:'q3',payCode:'EF56',scheduleAt:now-M,state:'quote',lines:[line('l1','11','https://fb.com/p/3',1000,100)]}, // chưa trả tiền
    {...base,id:'q4',payCode:'GH78',scheduleAt:now-M,lines:[line('l1','99','https://fb.com/p/4',1000,100)]},             // API báo lỗi
  ]}};
  let orders={at:1,value:{gone:{},items:[]}};
  const res=out=>({ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out});
  global.fetch=async(url,o={})=>{url=String(url);
    if(url.includes('baostar')){const b=JSON.parse(o.body);assert.equal(b.key,'K');assert.equal(b.action,'add');adds.push(b);
      return res(b.service===98?{message:'Server Error'}:b.service===97?{order:'0'}:b.service===99?{error:'Máy chủ bảo trì'}:{success:true,data:{order:5000+adds.length}});}
    if(url.includes('/me/messages')){sent.push(JSON.parse(o.body));return res({message_id:'m'});}
    if(url.includes('user_vault?select=fb_user_id')){assert.match(url,/like\.\*scheduleAt\*/);return res([{fb_user_id:'77',svc:{value:{apiKey:'K',apiUrl:'https://smm.baostar.net/api/v2'}},quotes,orders}]);}
    if(url.includes('user_vault?fb_user_id=eq.77'))return res([require('./vault-pick.cjs')({quotes,orders,tpl:{at:5}},url)]);
    if(url.includes('rpc/vault_patch')){const d=JSON.parse(o.body).p_parts;assert.ok(!('tpl' in d),'other parts not rewritten');if(d.quotes)quotes=d.quotes;if(d.orders)orders=d.orders;return res(true);}
    if(url.includes('user_vault?on_conflict')){const d=JSON.parse(o.body).data;quotes=d.quotes;orders=d.orders;assert.deepEqual(d.tpl,{at:5});return res(null);}
    if(url.endsWith('/rest/v1/app_config')){const b=JSON.parse(o.body);if(cfg.has(b.key))return res([]);cfg.set(b.key,b.value);return res([b]);}
    if(url.includes('app_config?key=eq.')){const k=decodeURIComponent(url.split('key=eq.')[1].split('&')[0]);return res(cfg.has(k)?[{value:cfg.get(k)}]:[]);}
    if(url.includes('conversations?page_id=eq.1&psid=eq.9'))return res([{psid:'9',last_customer_at:new Date(now-2*H).toISOString()}]);
    if(url.includes('page_tokens'))return res([{token:'pt'}]);
    return res([]);};
  const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const adm=require('../../server/fb-admin.ts'),{scheduledOrders}=adm;require.extensions['.ts']=ext;
  // Gói VIP: ghi số like mỗi bài mới, không hẹn "chạy xong shop báo"; lẫn đơn thường thì đơn thường vẫn hẹn.
  {const {placedText}=adm,v={displayName:'Vip like (Tăng like theo tháng)',link:'https://fb.com/1',providerOrderId:'11',items:[{qty:100}]},n={...v,displayName:'Follow',providerOrderId:'12'};
  const one=placedText({sell:1},[v]),mix=placedText({sell:1},[v,n]);
  assert.match(one,/Vip like · 100 like \/ bài mới · đơn #11/);assert.match(one,/bài mới sẽ tự lên/);assert.doesNotMatch(one,/hạy xong|vài phút/);
  assert.match(placedText({sell:1},[{...v,serviceName:'Facebook vip like Tài nguyên Page 👍❤️🤗 | 5 bài / ngày | VN( 1 tháng )'}]),/100 like \/ bài mới · tối đa 5 bài \/ ngày · 1 tháng · đơn #11/);
  assert.match(mix,/Follow · 100 · đơn #12/);assert.match(mix,/Chạy xong shop báo/);assert.match(mix,/Riêng gói VIP/);}
  const q=id=>quotes.value.items.find(x=>x.id===id);

  let r=await scheduledOrders(now);
  assert.equal(r.scheduled,1);assert.equal(r.scheduleErrors,1);
  assert.deepEqual(adds.map(a=>[a.service,a.link,a.quantity]),[[11,'https://fb.com/p/1',1000],[12,'https://fb.com/p/1',500],[99,'https://fb.com/p/4',1000]]);
  const os=orders.value.items;assert.equal(os.length,2);
  assert.deepEqual(os.map(o=>[o.providerOrderId,o.payCode,o.quoteLineId,o.groupSize,o.paidAmount,o.status,o.source]),[['5001','AB12','l1',2,100,'new','service'],['5002','AB12','l2',2,200,'new','service']]);
  assert.equal(os[0].items[0].qty,1000);assert.equal(os[0].customer.name,'Lan');assert.equal(os[0].psid,'9');
  assert.ok(!q('q1')&&quotes.value.gone.q1,'placed quote removed');
  assert.ok(q('q2')&&q('q3'),'not due / not paid untouched');
  assert.equal(q('q4').scheduleAt,0);assert.match(q('q4').lastError,/Máy chủ bảo trì/);assert.equal(q('q4').state,'paid');assert.equal(q('q4').updatedAt,now);
  assert.equal(sent.length,1);assert.equal(sent[0].message.text,'Dạ shop đã lên đơn cho mình đúng giờ hẹn rồi ạ ✅\n• Dịch vụ 11 · 1.000 · đơn #5001\n• Dịch vụ 12 · 500 · đơn #5002\n🔗 https://fb.com/p/1\n💰 Đã nhận: 300đ (mã AB12)\n⏳ Đơn đang chạy, thường bắt đầu sau vài phút. Chạy xong shop báo mình nhé ❤️');assert.equal(sent[0].message.metadata,'mabot');

  // Lượt sau: không tạo lại gì.
  r=await scheduledOrders(now+M);assert.equal(adds.length,3);assert.equal(r.scheduled,0);
  // Tới giờ q2.
  r=await scheduledOrders(now+H+M);assert.equal(r.scheduled,1);assert.equal(adds.length,4);assert.ok(!q('q2'));
  // Lượt trước nhận lần hẹn rồi đứt giữa chừng (có khoá, báo giá vẫn hẹn): 3 phút sau trả về "chưa rõ", không tự tạo lại, không kẹt.
  const at5=now+2*H;quotes.value.items.push({...base,id:'q5',payCode:'KL90',scheduleAt:at5,lines:[line('l1','11','https://fb.com/p/5',1000,100)]});cfg.set('sch:q5:'+at5,String(at5));
  await scheduledOrders(at5+M);assert.equal(q('q5').scheduleAt,at5);
  q('q5').creatingAt=0;r=await scheduledOrders(at5+5*M);assert.equal(adds.length,4);assert.equal(r.scheduleErrors,1);
  assert.equal(q('q5').scheduleAt,0);assert.equal(q('q5').creatingAt,0);assert.ok(q('q5').lines[0].uncertain);assert.match(q('q5').lastError,/Chưa rõ/);
  // Máy chủ bị khoá qua giờ hẹn (trễ quá 15 phút): không tự tạo, để chủ shop bấm tay; trễ ít thì vẫn tạo.
  const at6=now+5*H,mk=(id,scheduleAt)=>({...base,id,payCode:id,scheduleAt,lines:[line('l1','11','https://fb.com/p/'+id,1000,100)]});
  quotes.value.items.push(mk('q6',at6-20*M),mk('q7',at6-10*M));r=await scheduledOrders(at6);
  assert.equal(adds.length,5);assert.ok(!q('q7'));assert.equal(q('q6').scheduleAt,0);assert.equal(q('q6').state,'paid');assert.match(q('q6').lastError,/Mở app điện thoại/);
  // Baostar trả lời thiếu mã đơn, không báo lỗi rõ: ghi "chưa rõ", hẹn lại cũng không tự tạo lần hai.
  quotes.value.items.push({...mk('q8',at6),lines:[line('l1','98','https://fb.com/p/8',1000,100)]});await scheduledOrders(at6);assert.equal(adds.length,6);assert.ok(q('q8').lines[0].uncertain);assert.match(q('q8').lastError,/Chưa rõ/);
  q('q8').scheduleAt=at6+M;await scheduledOrders(at6+M);assert.equal(adds.length,6);
  quotes.value.items.push({...mk('q9',at6),lines:[line('l1','97','https://fb.com/p/9',1000,100)]});await scheduledOrders(at6);assert.ok(q('q9').lines[0].uncertain,'mã đơn "0" = chưa rõ');
  console.log('schedule-orders ok');
})().catch(e=>{console.error(e);process.exit(1);});
