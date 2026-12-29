// Mã API AI điền trên máy tính: máy chủ lưu bản mã hoá theo uid Facebook, người khác không đọc được; tiện ích chỉ gửi khi mã đổi.
const assert=require('node:assert/strict'),{webcrypto}=require('node:crypto');globalThis.crypto??=webcrypto;
process.env.SUPABASE_URL='http://db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';process.env.FB_APP_SECRET='s';
const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const S=require('../../server/fb-admin.ts');require.extensions['.ts']=ext;
const C=require('../chatgpt-connector/cloud-image.js'),cfg=new Map();
globalThis.fetch=async(url,o={})=>{const u=new URL(String(url)),res=x=>({ok:true,status:200,text:async()=>JSON.stringify(x),json:async()=>x});
  if(u.pathname.endsWith('debug_token')){const t=u.searchParams.get('input_token');return res({data:{is_valid:t!=='bad',app_id:'1062977306762250',user_id:t==='A'?'11':'22'}});}
  if(o.method==='POST'){const b=JSON.parse(o.body);assert.match(o.headers.Prefer,/merge-duplicates/);cfg.set(b.key,b.value);return res(null);}
  const k=u.searchParams.get('key').slice(3);return res(cfg.has(k)?[{value:cfg.get(k)}]:[]);};
(async()=>{
  const value={account:'a'.repeat(32),token:'token_token_token_token',agnes:'agnes_key_123456',x:'lạ'};
  assert.deepEqual(await S.ai_keys({userToken:'A'}),{at:0});
  const {at}=await S.ai_keys({userToken:'A',value}),row=cfg.get('aikeys:11');
  assert.ok(at&&!row.includes(value.token)&&!row.includes(value.agnes)&&!row.includes(value.account));
  const {x,...want}=value;assert.deepEqual(await S.ai_keys({userToken:'A',have:0}),{at,value:want});assert.deepEqual(await S.ai_keys({userToken:'A',have:at}),{at});
  assert.deepEqual(await S.ai_keys({userToken:'B'}),{at:0});cfg.set('aikeys:22',row);await assert.rejects(S.ai_keys({userToken:'B'})); // chép dòng sang uid khác cũng không giải được
  await assert.rejects(S.ai_keys({userToken:'bad'}),/không hợp lệ/);await assert.rejects(S.ai_keys({userToken:'A',value:{account:'x'}}),/không đúng dạng/);
  const old={on:true,text:false,...want,model:C.IMAGE_MODELS[0][0],synced:'11'};
  assert.equal(C.config({...old,token:'',agnes:''},old).synced,'11');assert.equal(C.config({...old,agnes:'agnes_key_moi_1'},old).synced,undefined);
  console.log('ai-keys ok');
})().catch(e=>{console.error(e);process.exit(1);});
