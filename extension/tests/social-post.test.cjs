// Threads / Instagram: kết nối OAuth (state dùng một lần), kiểm tra bài trước khi lưu, đăng theo bước container → chờ xử lý → publish, khoá chống đăng 2 lần.
const assert=require('assert');
(async()=>{
  Object.assign(process.env,{SUPABASE_URL:'https://db.test',SUPABASE_SERVICE_ROLE_KEY:'k',FB_APP_SECRET:'s',THREADS_APP_ID:'th1',THREADS_APP_SECRET:'ths',IG_CONFIG_ID:'cfg1'});
  const APP_ID=require('fs').readFileSync(__dirname+'/../../server/fb-admin.ts','utf8').match(/APP_ID\s*=\s*'(\d+)'/)[1];
  let fbState={},held=null;const cfg=new Map(),accounts=new Map(),posts=new Map(),fbc=new Map(),meta=[];let fbFail=0;let status='FINISHED',seq=0;
  const res=(out,ok=true)=>({ok,status:ok?200:400,text:async()=>JSON.stringify(out),json:async()=>out});
  const q=url=>new URL(url).searchParams;
  global.fetch=async(url,o={})=>{url=String(url);const m=o.method||'GET',body=o.body&&typeof o.body==='string'?JSON.parse(o.body):null;
    if(url.includes('debug_token'))return res({data:{is_valid:true,app_id:APP_ID,user_id:'77'}});
    if(url.includes('graph.facebook.com')&&url.includes('/me/accounts'))return res({data:[{id:'500'}]});
    if(url.includes('graph.facebook.com')&&/\/\d+_\d+\/comments/.test(url)){meta.push(['FB',url.split('?')[0],body]);if(fbFail){fbFail--;return res({error:{message:'Unsupported post request. Object does not exist'}});}return res({id:'fbc'+meta.length});}
    if(url.includes('graph.facebook.com')&&url.includes('fields=is_published'))return res(fbState);
    if(url.includes('/rest/v1/scheduled_posts'))return res(held?[{publish_at:held}]:[]);
    if(url.includes('/rest/v1/page_tokens'))return res([{token:'PT'}]);
    if(url.includes('/rest/v1/push_devices'))return res([]);
    if(url.includes('/rest/v1/post_comments')){
      if(m==='POST'){const r={id:'f'+(++seq),status:'pending',comment_ids:[],error:'',...body};fbc.set(r.id,r);return res(null);}
      if(m==='PATCH'){const id=(url.match(/id=eq\.(\w+)/)||[])[1];Object.assign(fbc.get(id),body);return res(null);}
      return res([...fbc.values()].filter(r=>r.status==='pending'&&Date.parse(r.publish_at)<=Date.now()));}
    if(url.includes('/rest/v1/app_config')){const k=(url.match(/key=eq\.([^&]+)/)||[])[1];
      if(m==='POST'){cfg.set(body.key,body.value);return res(null);} if(m==='DELETE'){cfg.delete(k);return res(null);} return res(cfg.has(k)?[{value:cfg.get(k)}]:[]);}
    if(url.includes('/rest/v1/social_accounts')){
      if(m==='POST'){accounts.set(body.provider,body);return res(null);}
      if(m==='GET'){const p=(url.match(/provider=eq\.(\w+)/)||[])[1];const all=[...accounts.values()].filter(a=>!p||a.provider===p);
        if(url.includes('expires_at=lt'))return res([]);return res(all);}
      return res(null);}
    if(url.includes('/rest/v1/social_posts')){
      if(m==='POST'){const rows=body.map(b=>({id:'p'+(++seq),status:'pending',containers:{},step_at:null,...b}));rows.forEach(r=>posts.set(r.id,r));return res(rows);}
      const id=(url.match(/id=eq\.(\w+)/)||[])[1],ids=(url.match(/id=in\.\(([^)]+)\)/)||[])[1];
      if(m==='PATCH'){const r=posts.get(id);if(!r)return res([]);
        if(url.includes('status=in.(pending,processing)')&&(!['pending','processing'].includes(r.status)||r.step_at&&Date.parse(r.step_at)>Date.now()-120e3))return res([]);
        if(url.includes('status=eq.pending')&&r.status!=='pending')return res([]);
        if(url.includes('comment_state=eq.pending')&&(r.comment_state!=='pending'||r.step_at&&Date.parse(r.step_at)>Date.now()-120e3))return res([]);
        Object.assign(r,body);return res([r]);}
      if(ids)return res(ids.split(',').map(i=>posts.get(i)));
      if(url.includes('comment_state=eq.pending'))return res([...posts.values()].filter(r=>r.status==='published'&&r.comment_state==='pending'));
      if(url.includes('status.eq.processing'))return res([...posts.values()].filter(r=>r.status==='processing'||r.status==='pending'&&Date.parse(r.publish_at)<=Date.now()));
      return res([]);}
    if(url.includes('/storage/v1/object/upload/sign/'))return res({url:'/object/upload/sign/social/x?token=tk'});
    if(url.includes('/storage/v1/object/social')&&m==='DELETE'){meta.push(['DELETE-STORAGE',body]);return res([]);}
    if(/graph\.threads\.com|graph\.facebook\.com/.test(url)){const p=m==='GET'?Object.fromEntries(q(url)):Object.fromEntries(new URLSearchParams(o.body));meta.push([m,url.split('?')[0],p]);
      if(url.includes('graph.facebook.com/')&&url.includes('/oauth/access_token'))return res({access_token:'suat',token_type:'bearer'});
      if(url.includes('/me/assigned_instagram_accounts'))return res({data:[{id:'IG9',username:'van'}]});
      if(url.includes('/oauth/access_token'))return res({access_token:'short',user_id:'9'});
      if(url.includes('/access_token'))return res({access_token:'long',expires_in:5184000});
      if(url.endsWith('/me')||url.includes('/me?'))return res(url.includes('instagram')?{user_id:'IG9',username:'van'}:{id:'TH9',username:'_vanxharu'});
      if(/\/(threads|media)$/.test(url.split('?')[0]))return res({id:'c'+meta.length});
      if(/_publish$/.test(url.split('?')[0]))return res({id:'pub'+meta.length});
      if(/\/comments$/.test(url.split('?')[0]))return res({id:'igc'+meta.length});
      if(p.fields==='permalink')return res({permalink:'https://x/p'});
      if(p.fields)return res(p.fields==='status_code'?{status_code:status}:{status});
    }
    return res([]);};
  const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const M=require('../../server/fb-admin.ts');require.extensions['.ts']=ext;

  // Kết nối: link đăng nhập mang state, callback đổi code → token 60 ngày, state chỉ dùng một lần.
  const {url}=await M.social_start({userToken:'u',provider:'threads'});const state=new URL(url).searchParams.get('state');
  assert.match(url,/^https:\/\/threads\.com\/oauth\/authorize\?client_id=th1&redirect_uri=https%3A%2F%2Fkpzkokyndacmzuvyaxsc/);
  let r=await M.social_callback(new URLSearchParams({state,code:'abc#_'}));
  assert.equal(r.status,302);assert.match(r.headers.get('Location'),/ok=threads/);
  assert.equal(accounts.get('threads').account_id,'TH9');assert.equal(accounts.get('threads').token,'long');
  r=await M.social_callback(new URLSearchParams({state,code:'abc'}));assert.match(r.headers.get('Location'),/error=/,'state used once');
  // Instagram (Unified login): hộp đăng nhập Facebook theo cấu hình IG_CONFIG_ID, đổi code bằng app ID + FB_APP_SECRET, token system-user không hết hạn.
  const igUrl=(await M.social_start({userToken:'u',provider:'instagram'})).url,s2=new URL(igUrl).searchParams.get('state');
  assert.match(igUrl,new RegExp(`^https://www\\.facebook\\.com/dialog/oauth\\?client_id=${APP_ID}&config_id=cfg1&redirect_uri=`));
  meta.length=0;r=await M.social_callback(new URLSearchParams({state:s2,code:'x'}));assert.match(r.headers.get('Location'),/ok=instagram/);
  assert.equal(accounts.get('instagram').account_id,'IG9');assert.equal(accounts.get('instagram').token,'suat');assert.equal(accounts.get('instagram').expires_at,null);
  const ex=meta.find(c=>String(c[1]).endsWith('/oauth/access_token'));assert.equal(ex[2].client_id,APP_ID);assert.equal(ex[2].client_secret,'s');

  // Kiểm tra trước khi lưu.
  await assert.rejects(M.social_post({userToken:'u',providers:['instagram'],text:'hi'}),/bắt buộc có ảnh/);
  await assert.rejects(M.social_post({userToken:'u',providers:['threads'],text:'x'.repeat(501)}),/500 ký tự/);
  await assert.rejects(M.social_post({userToken:'u',providers:['threads'],media:[{url:'http://a/b.jpg'}]}),/https/);

  // Đăng ngay chữ lên Threads: container TEXT → publish, có permalink.
  meta.length=0;let out=await M.social_post({userToken:'u',providers:['threads'],text:'Xin chào'});
  assert.equal(out.posts[0].status,'published');assert.equal(out.posts[0].permalink,'https://x/p');
  const create=meta.find(c=>String(c[1]).endsWith('/TH9/threads'));assert.equal(create[2].media_type,'TEXT');assert.equal(create[2].text,'Xin chào');

  // Instagram 2 ảnh + video: tạo mục, video chưa xử lý xong → chờ; lượt cron sau mới tạo CAROUSEL và publish, rồi xoá file trong bucket.
  status='IN_PROGRESS';meta.length=0;const pub='https://db.test/storage/v1/object/public/social/77/a.jpg';
  out=await M.social_post({userToken:'u',providers:['instagram'],text:'cap',media:[{url:pub,type:'image'},{url:'https://v/x.mp4',type:'video'}]});
  assert.equal(out.posts[0].status,'processing');const row=posts.get(out.posts[0].id);assert.equal(row.containers.children.length,2);assert.equal(row.step_at,null,'lock released while waiting');
  const kids=meta.filter(c=>String(c[1]).endsWith('/IG9/media'));assert.equal(kids[0][2].is_carousel_item,'true');assert.equal(kids[0][2].media_type,undefined);assert.equal(kids[1][2].media_type,'VIDEO');
  status='FINISHED';await M.socialCron();
  assert.equal(row.status,'published');const parent=meta.filter(c=>String(c[1]).endsWith('/IG9/media')).at(-1);assert.equal(parent[2].media_type,'CAROUSEL');assert.equal(parent[2].caption,'cap');
  assert.deepEqual(meta.find(c=>c[0]==='DELETE-STORAGE')[1],{prefixes:['77/a.jpg']});

  // Khoá: bài đang có lượt khác giữ thì không đăng lại; hẹn giờ thì chờ, huỷ được.
  out=await M.social_post({userToken:'u',providers:['threads'],text:'sau',at:new Date(Date.now()+3600e3).toISOString()});
  const later=posts.get(out.posts[0].id);assert.equal(later.status,'pending');
  later.step_at=new Date().toISOString();later.publish_at=new Date(Date.now()-1000).toISOString();assert.equal(await M.socialStep(later),'busy');
  later.step_at=null;later.publish_at=new Date(Date.now()+3600e3).toISOString();
  assert.deepEqual(await M.social_cancel({userToken:'u',id:later.id}),{ok:true});assert.equal(later.status,'cancelled');

  // Bình luận tự đăng: Threads trả lời nối tiếp thành chuỗi (phần 2 trả lời phần 1), Instagram bình luận dưới bài; Story không bình luận.
  await assert.rejects(M.social_post({userToken:'u',providers:['threads'],text:'a',comments:['x'.repeat(501)]}),/bình luận 1 dài 501/);
  await assert.rejects(M.social_post({userToken:'u',providers:['threads'],text:'a',comments:['1','2','3','4','5','6']}),/Tối đa 5/);
  status='FINISHED';meta.length=0;
  out=await M.social_post({userToken:'u',providers:['threads'],text:'Tặng đề N5 https://drive.google.com/x',comments:['Web luyện dịch https://momo.app',' ','Phần 3']});
  assert.equal(out.posts[0].status,'published');assert.equal(out.posts[0].comment_state,'done');
  const th=posts.get(out.posts[0].id);assert.deepEqual(th.comments,['Web luyện dịch https://momo.app','Phần 3'],'empty parts dropped');
  const replies=meta.filter(c=>String(c[1]).endsWith('/TH9/threads')&&c[2].reply_to_id);
  assert.equal(replies.length,2);assert.equal(replies[0][2].reply_to_id,th.remote_id,'part 1 replies to the post');assert.equal(replies[1][2].reply_to_id,th.comment_ids[0],'part 2 replies to part 1');
  assert.equal(replies[0][2].media_type,'TEXT');assert.equal(th.comment_ids.length,2);
  // Threads chưa xử lý xong trả lời: giữ chỗ, cron lượt sau đăng tiếp, không tạo trùng.
  status='IN_PROGRESS';meta.length=0;
  out=await M.social_post({userToken:'u',providers:['threads'],text:'b',comments:['c1']});
  const th2=posts.get(out.posts[0].id);assert.equal(th2.status,'processing');
  status='FINISHED';await M.socialCron();assert.equal(th2.status,'published');assert.equal(th2.comment_state,'done');
  assert.equal(meta.filter(c=>c[2]?.reply_to_id).length,1,'one reply container only');
  meta.length=0;
  out=await M.social_post({userToken:'u',providers:['instagram'],text:'cap',media:[{url:'https://x/a.jpg',type:'image'}],comments:['link ở đây']});
  const ig=posts.get(out.posts[0].id);assert.equal(ig.comment_state,'done');
  const igc=meta.find(c=>String(c[1]).endsWith(`/${ig.remote_id}/comments`));assert.equal(igc[2].message,'link ở đây');
  out=await M.social_post({userToken:'u',providers:['instagram'],kind:'story',media:[{url:'https://x/a.jpg',type:'image'}],comments:['x']});
  assert.equal(posts.get(out.posts[0].id).comment_state,'','story has no comments');

  // Facebook hẹn giờ: máy chủ giữ bình luận, tới giờ mới đăng; bài chưa lên thì thử lại, quá 30 phút báo lỗi.
  await assert.rejects(M.fb_comment_later({userToken:'u',pageId:'999',postId:'999_1',at:new Date().toISOString(),comments:['a']}),/quyền/);
  await assert.rejects(M.fb_comment_later({userToken:'u',pageId:'500',postId:'600_1',at:new Date().toISOString(),comments:['a']}),/mã bài/);
  await M.fb_comment_later({userToken:'u',pageId:'500',postId:'500_7',at:new Date(Date.now()+3600e3).toISOString(),comments:['c1','c2']});
  const f=[...fbc.values()][0];assert.equal(await M.fbCommentsDue(),0,'not due yet');
  f.publish_at=new Date(Date.now()-60e3).toISOString();fbFail=1;meta.length=0;
  await M.fbCommentsDue();assert.equal(f.status,'pending');assert.match(f.error,/Thử lại/);meta.length=0;
  assert.equal(await M.fbCommentsDue(),1);assert.equal(f.status,'done');assert.equal(f.comment_ids.length,2);
  assert.deepEqual(meta.filter(c=>c[0]==='FB').map(c=>c[2].message),['c1','c2']);
  await M.fb_comment_later({userToken:'u',pageId:'500',postId:'500_8',at:new Date(Date.now()-40*60e3).toISOString(),comments:['z']});
  fbFail=1;await M.fbCommentsDue();assert.equal([...fbc.values()][1].status,'error');
  // Đổi giờ bài hẹn sau khi giữ bình luận: chờ theo giờ mới, không bình luận vào bài còn ẩn.
  await M.fb_comment_later({userToken:'u',pageId:'500',postId:'500_9',at:new Date(Date.now()-40*60e3).toISOString(),comments:['m']});
  const mv=[...fbc.values()][2],next=Math.floor(Date.now()/1000)+7200;meta.length=0;
  fbState={is_published:false,scheduled_publish_time:next};await M.fbCommentsDue();
  assert.equal(mv.status,'pending');assert.equal(Date.parse(mv.publish_at),next*1000);assert.equal(meta.length,0,'no comment on a hidden post');
  mv.publish_at=new Date(Date.now()-60e3).toISOString();fbState={is_published:false};held=new Date(Date.now()+3600e3).toISOString();await M.fbCommentsDue();
  assert.equal(mv.publish_at,held,'server-held post: follow the server schedule');
  mv.publish_at=new Date(Date.now()-60e3).toISOString();fbState={is_published:true};held=null;assert.equal(await M.fbCommentsDue(),1);assert.equal(mv.status,'done');
  // Lượt trước đã đăng nhưng rớt mạng: thấy PUBLISHED thì ghi là đã đăng, không publish lần hai.
  status='IN_PROGRESS';out=await M.social_post({userToken:'u',providers:['threads'],text:'rớt mạng',comments:['x']});
  status='PUBLISHED';meta.length=0;await M.socialCron();const pp=posts.get(out.posts[0].id);
  assert.equal(pp.status,'published');assert.equal(pp.comment_state,'error');assert.ok(!meta.some(c=>/_publish$/.test(String(c[1]))),'never publishes twice');
  console.log('social-post ok');
})().catch(e=>{console.error(e);process.exit(1);});
