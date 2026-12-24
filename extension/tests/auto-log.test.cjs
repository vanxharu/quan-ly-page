// fb-admin "auto_log": tab Tự động đọc nhật ký việc máy chủ tự làm, chỉ Page của đúng tài khoản, chỉ các loại tự động.
const assert=require('assert');
(async()=>{
  process.env.SUPABASE_URL='db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';process.env.FB_APP_SECRET='s';
  const req=[];
  global.fetch=async(url,o={})=>{url=String(url);req.push(url);let out=[];
    if(url.includes('debug_token'))out={data:{is_valid:true,app_id:'1062977306762250',user_id:'77'}};
    else if(url.includes('/me/accounts'))out={data:[{id:'1'},{id:'2'}]};
    else if(url.includes('/rest/v1/push_devices'))out=[{page_ids:['1','2']}];
    else if(url.includes('/rest/v1/logs'))out=[{page_id:'1',kind:'keyword',detail:{rule:'giá',text:'giá sao'},created_at:'2026-12-21T01:00:00Z'}];
    return {ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out};};
  const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const {serve}=require('../../server/fb-admin.ts');require.extensions['.ts']=ext;
  const call=async b=>(await serve(new Request('https://x/',{method:'POST',body:JSON.stringify({action:'auto_log',userToken:'T',...b})}))).json();
  const r=await call({days:999});
  assert.equal(r.logs.length,1);assert.equal(r.logs[0].kind,'keyword');
  const q=req.find(u=>u.includes('/rest/v1/logs'));
  assert.match(q,/page_id=in\.\(1,2\)/,'only the user\'s Pages');
  assert.match(q,/kind=in\.\(keyword,comment,order,error\)/,'automation kinds only (no raw comment_in)');
  const since=Date.parse(decodeURIComponent(q.match(/created_at=gte\.([^&]+)/)[1]));
  assert.ok(Date.now()-since<=30*864e5+5e3,'at most 30 days');
  console.log('auto-log ok');
})().catch(e=>{console.error(e);process.exit(1);});
