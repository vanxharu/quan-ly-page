// Threads / Instagram: kết nối OAuth (state dùng một lần), kiểm tra bài trước khi lưu, đăng theo bước container → chờ xử lý → publish, khoá chống đăng 2 lần.
const assert=require('assert');
(async()=>{
  Object.assign(process.env,{SUPABASE_URL:'https://db.test',SUPABASE_SERVICE_ROLE_KEY:'k',FB_APP_SECRET:'s',THREADS_APP_ID:'th1',THREADS_APP_SECRET:'ths',IG_APP_ID:'ig1',IG_APP_SECRET:'igs'});
  const APP_ID=require('fs').readFileSync(__dirname+'/../../server/fb-admin.ts','utf8').match(/APP_ID\s*=\s*'(\d+)'/)[1];
  const cfg=new Map(),accounts=new Map(),posts=new Map(),meta=[];let status='FINISHED',seq=0;
  const res=(out,ok=true)=>({ok,status:ok?200:400,text:async()=>JSON.stringify(out),json:async()=>out});
  const q=url=>new URL(url).searchParams;
  global.fetch=async(url,o={})=>{url=String(url);const m=o.method||'GET',body=o.body&&typeof o.body==='string'?JSON.parse(o.body):null;
    if(url.includes('debug_token'))return res({data:{is_valid:true,app_id:APP_ID,user_id:'77'}});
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
        Object.assign(r,body);return res([r]);}
      if(ids)return res(ids.split(',').map(i=>posts.get(i)));
      if(url.includes('status.eq.processing'))return res([...posts.values()].filter(r=>r.status==='processing'||r.status==='pending'&&Date.parse(r.publish_at)<=Date.now()));
      return res([]);}
    if(url.includes('/storage/v1/object/upload/sign/'))return res({url:'/object/upload/sign/social/x?token=tk'});
    if(url.includes('/storage/v1/object/social')&&m==='DELETE'){meta.push(['DELETE-STORAGE',body]);return res([]);}
    if(/graph\.threads\.com|graph\.instagram\.com|api\.instagram\.com/.test(url)){const p=m==='GET'?Object.fromEntries(q(url)):Object.fromEntries(new URLSearchParams(o.body));meta.push([m,url.split('?')[0],p]);
      if(url.includes('/oauth/access_token'))return res(url.includes('api.instagram')?{data:[{access_token:'short',user_id:'9'}]}:{access_token:'short',user_id:'9'});
      if(url.includes('/access_token'))return res({access_token:'long',expires_in:5184000});
      if(url.endsWith('/me')||url.includes('/me?'))return res(url.includes('instagram')?{user_id:'IG9',username:'van'}:{id:'TH9',username:'_vanxharu'});
      if(/\/(threads|media)$/.test(url.split('?')[0]))return res({id:'c'+meta.length});
      if(/_publish$/.test(url.split('?')[0]))return res({id:'pub1'});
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
  const s2=new URL((await M.social_start({userToken:'u',provider:'instagram'})).url).searchParams.get('state');
  await M.social_callback(new URLSearchParams({state:s2,code:'x'}));assert.equal(accounts.get('instagram').account_id,'IG9');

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
  console.log('social-post ok');
})().catch(e=>{console.error(e);process.exit(1);});
