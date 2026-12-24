// App Android: hẹn bài có nút Gửi tin nhắn (bài ẩn từ mẫu quảng cáo) qua máy chủ, xác minh bằng token Facebook, chỉ Page của đúng tài khoản.
const assert=require('assert');
(async()=>{
  process.env.SUPABASE_URL='db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';process.env.FB_APP_SECRET='s';
  const rows=new Map(),calls=[];
  const res=out=>({ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out});
  global.fetch=async(url,o={})=>{url=String(url);const m=o.method||'GET';calls.push([m,url]);
    if(url.includes('/me/accounts'))return res({data:[{id:'1'},{id:'2'}]});
    if(url.includes('push_devices?fb_user_id=eq.77'))return res([{page_ids:['1','2']}]);
    if(url.includes('page_tokens?page_id=eq.1'))return res([{token:'pt1'}]);
    if(url.includes('page_tokens'))return res([]);
    if(url.endsWith('/rest/v1/scheduled_posts')&&m==='POST'){const b=JSON.parse(o.body);rows.set(b.post_id,b);return res([b]);}
    if(url.includes('scheduled_posts?page_id=in.(1,2)'))return res([...rows.values()]);
    const id=(url.match(/post_id=eq\.([\d_]+)/)||[])[1];
    if(id&&m==='GET')return res(rows.has(id)?[{page_id:rows.get(id).page_id}]:[]);
    if(id&&m==='PATCH'){Object.assign(rows.get(id),JSON.parse(o.body));return res(null);}
    if(id&&m==='DELETE'){rows.delete(id);return res(null);}
    return res([]);};
  const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const M=require('../../server/fb-admin.ts');require.extensions['.ts']=ext;
  // debug_token phải trả đúng app_id của app: đọc từ mã nguồn.
  const APP_ID=require('fs').readFileSync(__dirname+'/../../server/fb-admin.ts','utf8').match(/APP_ID\s*=\s*'(\d+)'/)[1];
  const f=global.fetch;global.fetch=async(url,o)=>String(url).includes('debug_token')?res({data:{is_valid:true,app_id:APP_ID,user_id:'77'}}):f(url,o);
  const at='2026-12-18T12:30:00.000Z';

  assert.deepEqual(await M.post_schedule({userToken:'u',op:'add',pageId:'1',postId:'1_99',at}),{ok:true});
  assert.equal(rows.get('1_99').publish_at,at);assert.equal(rows.get('1_99').status,'pending');
  await assert.rejects(M.post_schedule({userToken:'u',op:'add',pageId:'3',postId:'3_5',at}),/Không có quyền/);       // Page của người khác
  await assert.rejects(M.post_schedule({userToken:'u',op:'add',pageId:'1',postId:'2_5',at}),/Không có quyền/);       // bài không thuộc Page
  await assert.rejects(M.post_schedule({userToken:'u',op:'add',pageId:'2',postId:'2_5',at}),/chưa có quyền Page/);   // Page chưa nối được
  assert.equal((await M.post_schedule({userToken:'u',op:'list'})).posts.length,1);
  await M.post_schedule({userToken:'u',op:'update',postId:'1_99',at:'2026-12-19T01:00:00Z'});
  assert.equal(rows.get('1_99').publish_at,'2026-12-19T01:00:00.000Z');
  await M.post_schedule({userToken:'u',op:'cancel',postId:'1_99'});
  assert.equal(rows.get('1_99').status,'cancelled');                                                     // giữ dòng để đơn tự lên biết bài đã huỷ
  await assert.rejects(M.post_schedule({userToken:'u',op:'cancel',postId:'1_77'}),/Không tìm thấy/);
  console.log('post-schedule ok');
})().catch(e=>{console.error(e);process.exit(1);});
