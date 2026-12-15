// Đăng nhập lại (long_token) phải ghi token Page mới cho Page máy chủ đã có: token cũ bị Facebook huỷ khi đổi mật khẩu.
const assert=require('assert');
(async()=>{
  process.env.SUPABASE_URL='db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';process.env.FB_APP_SECRET='s';
  const tokens={'1':'dead1','2':'same2'},patched=[];
  global.fetch=async(url,o={})=>{url=String(url);let out=[];
    if(url.includes('debug_token'))out={data:{is_valid:true,app_id:'1062977306762250',user_id:'77'}};
    else if(url.includes('oauth/access_token'))out={access_token:'LONG',expires_in:5184000};
    else if(url.includes('/me/accounts'))out={data:[{id:'1',access_token:'new1'},{id:'2',access_token:'same2'},{id:'3',access_token:'new3'}]};
    else if(url.includes('/rest/v1/page_tokens?page_id=in.'))out=Object.entries(tokens).map(([page_id,token])=>({page_id,token}));
    else if(url.includes('/rest/v1/page_tokens?page_id=eq.')&&o.method==='PATCH'){const id=url.split('eq.')[1];patched.push(id);tokens[id]=JSON.parse(o.body).token;}
    return {ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out};};
  const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const {long_token}=require('../../server/fb-admin.ts');require.extensions['.ts']=ext;
  const r=await long_token({userToken:'short'});
  assert.equal(r.token,'LONG');assert.equal(r.pages.length,3);
  assert.deepEqual(patched,['1'],'only the stale token is rewritten; unknown Page 3 is left to push_register/connect');
  assert.equal(tokens['1'],'new1');
  console.log('page token refresh ok');
})().catch(e=>{console.error(e);process.exit(1);});
