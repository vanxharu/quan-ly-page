// Máy chủ theo dõi đơn dịch vụ qua API và tự báo khách khi hoàn thành: 1 lần/đơn, gộp báo giá nhiều dịch vụ,
// chờ 8 phút cho PC, quá 24 giờ thì chờ khách nhắn lại, không nhắn đơn xong trước khi bật tính năng.
const assert=require('assert');
(async()=>{
  process.env.SUPABASE_URL='db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';process.env.FB_APP_SECRET='s';
  const M=60e3,H=36e5,now=Date.parse('2026-12-15T10:00:00Z'),cfg=new Map([['od-start:77',String(now-2*H)]]),sent=[],smm=[];let writes=[];
  const base={source:'service',pageKey:'1',psid:'9',customer:{name:'Nguyễn Lan'},items:[{qty:1000,cost:10}]};
  let orders={at:1,value:{gone:{},items:[
    {...base,id:'o1',at:now-H,providerOrderId:'101',svcStatus:'In progress',status:'shipping',displayName:'Like bài viết',qty:1000,link:'https://fb.com/p/1',startCount:50},
    {...base,id:'o2',at:now-H,providerOrderId:'102',svcStatus:'Pending',status:'new',payCode:'AB12',groupSize:2,displayName:'Tim'},
    {...base,id:'o3',at:now-H,providerOrderId:'103',svcStatus:'In progress',status:'shipping',payCode:'AB12',groupSize:2,displayName:'View'},
    {...base,id:'o4',at:now-5*H,providerOrderId:'104',svcStatus:'Completed',status:'done',completedAt:now-3*H,displayName:'Cũ'},        // xong trước khi bật
    {...base,id:'o5',at:now-H,providerOrderId:'105',svcStatus:'Completed',status:'done',completedAt:now-30*M,psid:'8',displayName:'Sub'}, // khách im > 24h
    {...base,id:'o6',at:now-H,providerOrderId:'106',svcStatus:'Completed',status:'done',completedAt:now-30*M,doneSentAt:now-20*M},       // PC đã báo
  ]}};
  let status={101:{status:'Completed',start_count:50,remains:0,charge:9000},102:{status:'Completed',remains:0},103:{status:'In progress',remains:10}};
  const res=out=>({ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out});
  global.fetch=async(url,o={})=>{url=String(url);
    if(url.includes('baostar')){const b=JSON.parse(o.body);smm.push(b);assert.equal(b.key,'K');return res({success:true,data:b.order?status[b.order]:Object.fromEntries(b.orders.split(',').map(id=>[id,status[id]]))});}
    if(url.includes('/me/messages')){sent.push(JSON.parse(o.body));return res({message_id:'m.'+sent.length});}
    if(url.includes('user_vault?select=fb_user_id'))return res([{fb_user_id:'77',svc:{value:{apiKey:'K',apiUrl:'https://smm.baostar.net/api/v2'}},orders,dn:null}]);
    if(url.includes('user_vault?fb_user_id=eq.77'))return res([require('./vault-pick.cjs')({orders,tpl:{at:5}},url)]);
    if(url.includes('rpc/vault_patch')){const d=JSON.parse(o.body).p_parts;writes.push(d);orders=d.orders;return res(true);}
    if(url.includes('user_vault?on_conflict')){const d=JSON.parse(o.body).data;writes.push(d);orders=d.orders;return res(null);}
    if(url.includes('app_config?key=eq.')){const k=decodeURIComponent(url.split('key=eq.')[1].split('&')[0]);if(o.method==='DELETE'){cfg.delete(k);return res(null);}return res(cfg.has(k)?[{value:cfg.get(k)}]:[]);}
    if(url.endsWith('/rest/v1/app_config')){const b=JSON.parse(o.body);if(cfg.has(b.key))return res([]);cfg.set(b.key,b.value);return res([b]);}
    if(url.includes('conversations?page_id=eq.1&psid=eq.9'))return res([{psid:'9',name:'Nguyễn Lan',last_customer_at:new Date(now-2*H).toISOString()}]);
    if(url.includes('conversations?page_id=eq.1&psid=eq.8'))return res([{psid:'8',name:'Hùng',last_customer_at:new Date(now-30*H).toISOString()}]);
    if(url.includes('page_tokens'))return res([{token:'pt'}]);
    return res([]);};
  const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const {orderWatch,doneMessage,svcName}=require('../../server/fb-admin.ts');require.extensions['.ts']=ext;
  const by=id=>orders.value.items.find(o=>o.id===id);

  // Lượt 1: cập nhật trạng thái; o1 vừa xong → chưa báo (chờ 8 phút cho PC); o5 quá 24h → chờ.
  let r=await orderWatch(now);
  assert.equal(smm.length,1,'one batched status call');assert.equal(smm[0].orders,'101,102,103');
  assert.equal(by('o1').status,'done');assert.equal(by('o1').completedAt,now);assert.equal(by('o1').charge,9000);
  assert.equal(by('o2').svcStatus,'Completed');assert.equal(by('o3').status,'shipping');
  assert.equal(sent.length,0);assert.equal(r.waiting,1);assert.ok(by('o5').doneWaitAt);
  assert.ok(by('o1').updatedAt===now,'updatedAt stamped so clients take the server copy');
  assert.deepEqual(Object.keys(writes.at(-1)),['orders'],'only the orders part is written, other vault parts untouched');

  // Lượt 2 sau 10 phút: o1 được báo đúng 1 lần; nhóm AB12 chưa xong hết → chưa báo.
  r=await orderWatch(now+10*M);
  assert.equal(sent.length,1);assert.equal(sent[0].recipient.id,'9');assert.equal(sent[0].messaging_type,'RESPONSE');assert.equal(sent[0].message.metadata,'mabot');
  assert.match(sent[0].message.text,/Like bài viết của mình đã HOÀN THÀNH ✅\n• Link: https:\/\/fb.com\/p\/1\n• Đã tăng: 1\.000 \(từ 50 → 1\.050\)/);
  assert.ok(by('o1').doneSentAt);assert.ok(!by('o4').doneSentAt,'old completed orders are not messaged');assert.ok(!by('o6').doneSentAt||by('o6').doneSentAt===now-20*M);

  // Nhóm xong hết → 1 tin liệt kê 2 dịch vụ.
  status[103]={status:'Completed',remains:0};
  await orderWatch(now+11*M);assert.equal(sent.length,1,'group just finished: waits 8 minutes');
  await orderWatch(now+20*M);
  assert.equal(sent.length,2);assert.match(sent[1].message.text,/HOÀN THÀNH hết rồi[\s\S]*• Tim · \+1\.000[\s\S]*• View · \+1\.000/);
  assert.ok(by('o2').doneSentAt&&by('o3').doneSentAt);
  await orderWatch(now+30*M);assert.equal(sent.length,2,'never twice');

  // Tin riêng.
  assert.equal(doneMessage([{status:'done',displayName:'Follow',qty:200,payCode:'X1'}],'Chào {tên}, {mã}:\n{đơn}','Trần Minh'),'Chào Minh, X1:\n• Follow · +200');
  // Không lộ tên máy chủ Baostar với khách.
  const raw='Facebook like VN | Chọn cảm xúc like,love,care,wow,haha | Tài nguyên page | KBH( like )';
  assert.equal(svcName({displayName:raw,serviceName:raw}),'Like bài viết Facebook 👍');
  assert.equal(svcName({displayName:'Facebook-Tăng like bài viết (love)',serviceName:'S46 - Facebook like TÂY( love )'}),'Tăng like bài viết ❤️');
  assert.equal(svcName({displayName:'S12 Follow TikTok nhanh',serviceName:'S12 Follow TikTok nhanh'}),'Theo dõi TikTok');
  assert.equal(svcName({displayName:'Gói 1K like',serviceName:'S1 | like'}),'Gói 1K like');
  console.log('order-watch ok');
})().catch(e=>{console.error(e);process.exit(1);});
