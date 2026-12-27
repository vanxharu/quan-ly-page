// Bot: đọc số lượng "1k5" / "5 khách", link dính dấu câu, bài viết khách chia sẻ, {tên} trong câu trả lời từ khoá,
// tin Facebook gửi lại không trả lời lần hai, bình luận sửa thành link bị ẩn; hẹn giờ lên đơn không tạo trùng.
const assert=require('assert/strict');
process.env.SUPABASE_URL='https://db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';
const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];
const wh=require('../../server/fb-webhook.ts'),admin=require('../../server/fb-admin.ts');require.extensions['.ts']=ext;
const ok=out=>({ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out});
(async()=>{
  for(const [t,n] of [['1000',1000],['1.000',1000],['10.000like',10000],['1k',1000],['1,5k',1500],['1k5 nha',1500],['2 nghìn',2000],['1tr',1e6],['1tr2',1200000],['5 khách',5],['500 like',500],['1000.',1000],['alo',0]])assert.equal(wh.parseQty(t),n,t);
  assert.equal(wh.linkOf('đây (https://facebook.com/a/posts/1), nha'),'https://facebook.com/a/posts/1');
  assert.equal(wh.linkOf('https://youtu.be/x?v=1&t=2'),'https://youtu.be/x?v=1&t=2');
  assert.equal(wh.sharedLink({attachments:[{type:'fallback',payload:{url:'https://l.facebook.com/l.php?u=https%3A%2F%2Ftiktok.com%2F%40a&h=1'}}]}),'https://tiktok.com/@a');
  assert.equal(wh.sharedLink({attachments:[{type:'image',payload:{url:'https://cdn/x.jpg'}}]}),'','customer photo is not an order link');
  assert.equal(wh.ruleMessage({reply:'Chào {tên}'},{name:'Lan Anh',first:'Anh'}).text,'Chào Anh');

  const sent=[],hidden=[],seen=new Set();
  global.fetch=async(url,o={})=>{const u=new URL(url),t=u.pathname.split('/').pop(),m=o.method||'GET',b=o.body?JSON.parse(o.body):null;
    if(u.hostname==='graph.facebook.com'){if(b?.is_hidden)hidden.push(t);if(t==='messages')sent.push(b.message.text);return ok({message_id:'x'+sent.length});}
    if(t==='page_tokens')return ok([{token:'pt'}]);
    if(t==='page_settings')return ok([{bot_enabled:true,hide_link:true,like_comments:true}]);
    if(t==='conversations'&&m==='GET')return ok([{psid:'U',name:'Lan Anh',pic:'p',unread:0}]);
    if(t==='rules')return ok([{id:'r1',enabled:true,keywords:['giá'],reply:'Chào {tên}, giá 50k'}]);
    if(t==='messages'&&m==='POST'){if(b.mid&&seen.has(b.mid))return ok([]);seen.add(b.mid);return ok([{id:1}]);}
    return ok([]);};
  const say=()=>wh.handle({object:'page',entry:[{id:'P',messaging:[{sender:{id:'U'},recipient:{id:'P'},message:{mid:'same',text:'giá'}}]}]});
  await say();await say();
  assert.deepEqual(sent,['Chào Anh, giá 50k'],'keyword reply uses the name; a redelivered message is answered once');
  const cm=(verb,message)=>wh.handle({object:'page',entry:[{id:'P',changes:[{field:'feed',value:{item:'comment',verb,comment_id:'C1',post_id:'P_1',parent_id:'P_1',from:{id:'9',name:'A'},message}}]}]});
  await cm('edited','đẹp quá');assert.deepEqual(hidden,[]);
  await cm('edited','vào www.spam.com');assert.deepEqual(hidden,['C1'],'comment edited into a link is hidden');

  // Hẹn giờ lên đơn: chủ shop vừa bấm Tạo đơn (creatingAt mới) → máy chủ không tạo; mất kết nối lúc tạo → đánh dấu chưa rõ, không tạo lại.
  const now=Date.parse('2026-12-22T10:00:00Z'),q={id:'q1',state:'paid',scheduleAt:now-1e3,payCode:'DVAAAAAA',sell:1,lines:[{id:'l1',serviceId:'1',link:'https://a',qty:100,sell:1}]};
  const vault={svc:{value:{apiKey:'K'}},quotes:{at:1,value:{items:[{...q,creatingAt:now-5e3}],gone:{}}},orders:{at:1,value:{items:[]}}};let adds=0;const cfg=new Set();
  global.fetch=async(url,o={})=>{url=String(url);
    if(url.includes('baostar')){adds++;throw new TypeError('fetch failed');}
    if(url.includes('user_vault?select=fb_user_id'))return ok([{fb_user_id:'7',svc:vault.svc,orders:vault.orders,quotes:{value:{items:[q],gone:{}}}}]); // bản đọc lúc đầu lượt, đã cũ
    if(url.includes('user_vault?fb_user_id'))return ok([require('./vault-pick.cjs')(vault,url)]);
    if(url.includes('rpc/vault_patch')){Object.assign(vault,JSON.parse(o.body).p_parts);return ok(true);}
    if(url.includes('user_vault?on_conflict')){Object.assign(vault,JSON.parse(o.body).data);return ok(null);}
    if(url.endsWith('/app_config')){const k=JSON.parse(o.body).key;if(cfg.has(k))return ok([]);cfg.add(k);return ok([{key:k}]);}
    return ok([]);};
  await admin.scheduledOrders(now);assert.equal(adds,0,'app is creating this order right now');
  vault.quotes.value.items[0].creatingAt=0;
  await admin.scheduledOrders(now);assert.equal(adds,1);
  const left=vault.quotes.value.items[0];
  assert.equal(left.creatingAt,0);assert.equal(left.scheduleAt,0);assert.equal(left.lines[0].uncertain,now);assert.match(left.lastError,/Chưa rõ/);
  console.log('webhook-loop22 ok');
})().catch(e=>{console.error(e);process.exit(1);});
