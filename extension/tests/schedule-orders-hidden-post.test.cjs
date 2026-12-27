// Đơn tự lên cho bài hẹn giờ: bài còn chờ đăng thì dời giờ lên đơn, bài đăng lỗi thì báo lỗi, không tạo đơn Baostar.
const assert=require('assert');
(async()=>{
  process.env.SUPABASE_URL='db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';process.env.FB_APP_SECRET='s';
  const M=60e3,now=Date.parse('2026-12-21T10:00:00Z'),cfg=new Map(),adds=[];
  const line=(link)=>({id:'l1',serviceId:'11',serviceName:'S',displayName:'Like',link,qty:100,sell:0,cost:1,comments:''});
  const base={state:'paid',auto:true,own:true,customerKey:'own',paidAmount:0,sell:0,scheduleAt:now-M};
  let quotes={at:1,value:{gone:{},items:[
    {...base,id:'a',lines:[line('https://www.facebook.com/1/posts/10')]}, // bài còn chờ đăng
    {...base,id:'b',lines:[line('https://www.facebook.com/1/posts/20')]}, // bài đăng lỗi
    {...base,id:'c',lines:[line('https://www.facebook.com/1/posts/30')]}, // bài đã đăng
    {...base,id:'d',lines:[line('https://www.facebook.com/1/posts/40')]}, // bài đã huỷ (xoá trong app)
    {...base,id:'e',lines:[line('https://www.facebook.com/1/posts/50')]}, // bỏ lịch vì bấm "Đăng ngay"
    {...base,id:'f',lines:[line('https://www.facebook.com/1/posts/60')]}, // PC hẹn bằng lịch Facebook (không có dòng scheduled_posts), chưa đăng
    {...base,id:'g',lines:[line('https://www.facebook.com/1/posts/70')]}, // như trên nhưng bài đã bị xoá
  ]}};
  let orders={at:1,value:{gone:{},items:[]}};
  const posts={'1_10':{status:'pending',publish_at:new Date(now+10*M).toISOString(),error:''},'1_20':{status:'error',publish_at:new Date(now-5*M).toISOString(),error:'Token hết hạn'},'1_50':{status:'cancelled',publish_at:new Date(now-5*M).toISOString(),error:''},'1_40':{status:'cancelled',publish_at:new Date(now-5*M).toISOString(),error:''},'1_30':{status:'published',publish_at:new Date(now-5*M).toISOString(),error:''}};
  const res=out=>({ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out});
  global.fetch=async(url,o={})=>{url=String(url);
    if(url.includes('baostar')){const b=JSON.parse(o.body);adds.push(b.link);return res({success:true,data:{order:7000+adds.length}});}
    if(url.includes('graph.facebook.com')){assert.match(url,/fields=is_published/);return res(url.includes('/1_60?')?{is_published:false,id:'1_60'}:url.includes('/1_30?')?{is_published:true,id:'1_30'}:url.includes('/1_50?')?{is_published:true,id:'1_50'}:{error:{message:'Unsupported get request',code:100}});}
    if(url.includes('page_tokens'))return res([{token:'pt'}]);
    const sp=url.match(/scheduled_posts\?post_id=eq\.(\w+)&/);if(sp)return res(posts[sp[1]]?[posts[sp[1]]]:[]);
    if(url.includes('user_vault?select=fb_user_id'))return res([{fb_user_id:'77',svc:{value:{apiKey:'K'}},quotes,orders}]);
    if(url.includes('user_vault?fb_user_id=eq.77'))return res([require('./vault-pick.cjs')({quotes,orders},url)]);
    if(url.includes('rpc/vault_patch')){const d=JSON.parse(o.body).p_parts;if(d.quotes)quotes=d.quotes;if(d.orders)orders=d.orders;return res(true);}
    if(url.includes('user_vault?on_conflict')){const d=JSON.parse(o.body).data;quotes=d.quotes;orders=d.orders;return res(null);}
    if(url.endsWith('/rest/v1/app_config')){const b=JSON.parse(o.body);if(cfg.has(b.key))return res([]);cfg.set(b.key,b.value);return res([b]);}
    return res([]);};
  const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const {scheduledOrders}=require('../../server/fb-admin.ts');require.extensions['.ts']=ext;
  const q=id=>quotes.value.items.find(x=>x.id===id);
  const r=await scheduledOrders(now);
  assert.deepEqual(adds,['https://www.facebook.com/1/posts/30','https://www.facebook.com/1/posts/50'],'only live posts get an order');
  assert.equal(r.scheduled,2);assert.equal(r.scheduleErrors,2);
  assert.ok(q('f').scheduleAt>now&&!q('f').lastError,'Facebook-scheduled post still hidden: wait');assert.equal(q('g').scheduleAt,0);assert.match(q('g').lastError,/chưa lên đơn/);
  assert.equal(q('a').scheduleAt,now+13*M,'pending post: order moved to publish time + 3 min');assert.ok(!q('a').lastError);
  assert.equal(q('b').scheduleAt,0);assert.match(q('b').lastError,/Bài hẹn chưa đăng được \(Token hết hạn\)/);
  assert.ok(!q('c'));assert.ok(!q('d')&&quotes.value.gone.d,'cancelled post: auto order dropped');
  // Bài a đăng xong, tới giờ mới thì lên đơn.
  posts['1_10'].status='done';
  await scheduledOrders(now+14*M);
  assert.deepEqual(adds.slice(2),['https://www.facebook.com/1/posts/10']);assert.ok(!q('a'));
  console.log('schedule-orders-hidden-post ok');
})().catch(e=>{console.error(e);process.exit(1);});
