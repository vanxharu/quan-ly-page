// Quyền trên máy chủ bot: app Meta mở cho mọi người đăng nhập, nên tài khoản lạ không được đụng kịch bản của chủ,
// và người bị gỡ khỏi Page mất quyền đọc tin dù danh sách Page lúc đăng ký thông báo vẫn còn.
const assert=require('assert/strict');
process.env.SUPABASE_URL='https://db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';process.env.FB_APP_SECRET='s3';
const F1='11111111-1111-1111-1111-111111111111',F2='22222222-2222-2222-2222-222222222222';
// Token = mã người dùng. 1: chủ (Page 100 nối đầu tiên); 2: người lạ (Page 200); 3: nhân viên đã bị gỡ khỏi Page 100.
const pagesOf={1:['100'],2:['200'],3:[],4:['300']};
let flows=[{id:F1,name:'Của chủ',steps:[{id:'s'}]}],conf=[],rules=[],down=false;const devices=[{fb_user_id:'3',page_ids:['100']},{fb_user_id:'1',page_ids:['100']}],writes=[];
global.fetch=async(url,opt={})=>{
  const u=new URL(url),q=k=>u.searchParams.get(k)||'',t=u.pathname.split('/').pop(),m=opt.method||'GET',body=opt.body?JSON.parse(opt.body):null;
  const ok=o=>({ok:true,status:200,text:async()=>JSON.stringify(o),json:async()=>o});
  if(u.hostname==='graph.facebook.com'){
    if(t==='debug_token')return ok({data:{is_valid:true,app_id:'1062977306762250',user_id:q('input_token').split('-')[0]}});
    if(t==='accounts')return ok(down?{error:{message:'rate'}}:{data:(pagesOf[q('access_token').split('-')[0]]||[]).map(id=>({id}))});
    return ok({});
  }
  if(m!=='GET')writes.push([m,t,u.search,body]);
  if(t==='push_devices'){const d=devices.filter(d=>'eq.'+d.fb_user_id===q('fb_user_id'));if(m==='PATCH')d.forEach(x=>Object.assign(x,body));return ok(d);}
  if(t==='pages')return ok([{id:'100'}]);
  if(t==='rules')return ok(rules.filter(r=>q('page_id').includes(r.page_id)));
  if(t==='app_config'){if(m==='POST')conf.push(body);return ok(conf.filter(c=>q('key')==='like.flowown:*'&&c.key.startsWith('flowown:')));}
  if(t==='flows'){
    if(m==='POST'){const f={...body,id:F2};flows.push(f);return ok([f]);}
    if(m==='DELETE')flows=flows.filter(f=>'eq.'+f.id!==q('id'));
    if(m==='PATCH')flows.filter(f=>'eq.'+f.id===q('id')).forEach(f=>Object.assign(f,body));
    return ok(m==='PATCH'?flows.filter(f=>'eq.'+f.id===q('id')):flows);
  }
  return ok([]);
};
const e=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const ad=require('../../server/fb-admin.ts');require.extensions['.ts']=e;
const names=async(t,x={})=>(await ad.flows({userToken:t,...x})).flows.map(f=>f.name),steps=[{id:'a'}];
const call=async b=>(await ad.serve(new Request('https://x/',{method:'POST',body:JSON.stringify(b)}))).json();
(async()=>{
  assert.deepEqual(await names('1'),['Của chủ']);
  assert.deepEqual(await names('2'),[],'người lạ không thấy kịch bản của chủ');
  assert.deepEqual((await call({action:'bot_settings',userToken:'2'})).flows,[]);
  assert.equal((await call({action:'bot_settings',userToken:'1'})).flows.length,1);
  writes.length=0;
  await assert.rejects(ad.flows({userToken:'2',remove:[F1]}),/không thuộc/);
  await assert.rejects(ad.flows({userToken:'2',save:[{id:F1,name:'phá',steps}]}),/không thuộc/);
  await assert.rejects(ad.run_flow({userToken:'2',pageId:'200',psid:'9',flowId:F1}),/không thuộc/);
  assert.equal(writes.length,0,'bị từ chối trước khi ghi gì');
  // Người lạ tạo kịch bản riêng: chỉ người đó thấy, chủ không thấy lẫn vào.
  assert.deepEqual(await names('2',{save:[{name:'Riêng',steps}]}),['Riêng']);
  assert.deepEqual(await names('1'),['Của chủ']);
  await names('2',{remove:[F2]});conf=[];
  // Tài khoản khác của chủ (không giữ Page đầu tiên) nhưng Page đang dùng kịch bản: vẫn sửa được.
  assert.deepEqual(await names('4'),[]);rules=[{page_id:'300',flow_id:F1}];
  assert.deepEqual(await names('4',{save:[{id:F1,name:'Sửa',steps}]}),['Sửa']);
  // Nhân viên bị gỡ khỏi Page: không đọc được tin, và không còn nhận thông báo đẩy của Page đó.
  assert.match((await call({action:'inbox',userToken:'3',pageId:'100',psid:'9'})).error,/Không có quyền/);
  assert.deepEqual(devices[0].page_ids,[]);
  // Facebook lỗi tạm: dùng danh sách đã lưu, chủ vẫn mở được hộp thư.
  down=true;assert.equal((await call({action:'inbox',userToken:'1-moi',pageId:'100',psid:'9'})).error,undefined);
  console.log('server-access: ok');
})().catch(e=>{console.error(e);process.exit(1);});
