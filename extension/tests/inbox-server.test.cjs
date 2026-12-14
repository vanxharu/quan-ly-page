// fb-admin "inbox": app Android đọc hội thoại từ CSDL, chỉ Page của đúng tài khoản Facebook (xác minh token).
const assert=require('assert');
(async()=>{
  process.env.SUPABASE_URL='db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';process.env.FB_APP_SECRET='s';
  const req=[];
  global.fetch=async(url,o={})=>{url=String(url);req.push(url);let out=[];
    if(url.includes('debug_token'))out={data:{is_valid:true,app_id:'1062977306762250',user_id:'77'}};
    else if(url.includes('/rest/v1/push_devices'))out=[{page_ids:['1','2']},{page_ids:['2']}];
    else if(url.includes('/rest/v1/conversations'))out=[{page_id:'1',psid:'9',name:'Lan'}];
    else if(url.includes('/rest/v1/messages'))out=[{from_page:false,text:'hi'}];
    return {ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out};};
  const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const {serve}=require('../../server/fb-admin.ts');require.extensions['.ts']=ext;
  const call=async b=>(await serve(new Request('https://x/',{method:'POST',body:JSON.stringify({action:'inbox',userToken:'T',...b})}))).json();
  const a=await call({});
  assert.deepEqual(a.conversations,[{page_id:'1',psid:'9',name:'Lan'}]);
  assert.match(req.find(u=>u.includes('/rest/v1/conversations')),/page_id=in\.\(1,2\)/,'only the user\'s Pages, deduplicated');
  assert.ok(req.some(u=>u.includes('push_devices?fb_user_id=eq.77')));
  assert.deepEqual((await call({pageId:'2',psid:'9'})).messages,[{from_page:false,text:'hi'}]);
  assert.match((await call({pageId:'3',psid:'9'})).error,/Không có quyền/,'other Page refused');
  assert.match((await call({pageId:'1',psid:'9)'})).error,/Không có quyền/,'bad psid refused');
  console.log('inbox-server ok');
})().catch(e=>{console.error(e);process.exit(1);});
