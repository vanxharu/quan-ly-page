// Máy chủ đăng bài hẹn: Facebook lỗi tạm thì thử lại 1 lần sau 3 phút, lỗi lần hai (hoặc lỗi hẳn) mới thành "error".
const assert=require('assert/strict');
(async()=>{
  process.env.SUPABASE_URL='db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';
  const rows=[{post_id:'1_1',page_id:'1',error:''},{post_id:'1_2',page_id:'1',error:''},{post_id:'1_3',page_id:'1',error:'Thử lại: x'}],patches={};
  const res=out=>({ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out});
  const fail=msg=>({ok:false,status:500,json:async()=>({error:{message:msg}}),text:async()=>''});
  global.fetch=async(url,o={})=>{url=String(url);const m=o.method||'GET';
    if(url.includes('graph.facebook.com/v'))return url.includes('/1_2?')?fail('(#100) Bài không còn'):fail('An unexpected error has occurred. Please retry your request later.');
    if(url.includes('scheduled_posts?status=eq.pending'))return res(rows);
    const id=(url.match(/post_id=eq\.([\d_]+)/)||[])[1];if(id&&m==='PATCH'){patches[id]=JSON.parse(o.body);return res(null);}
    if(url.includes('page_tokens'))return res([{token:'pt'}]);
    return res([]);};
  const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const M=require('../../server/fb-admin.ts');require.extensions['.ts']=ext;
  const t0=Date.now();await M.publish_due();
  assert.equal(patches['1_1'].status,'pending');assert.match(patches['1_1'].error,/^Thử lại: An unexpected/);
  assert.ok(Date.parse(patches['1_1'].publish_at)-t0>=170e3,'retry in ~3 min');
  assert.equal(patches['1_2'].status,'error','permanent error: no retry');
  assert.equal(patches['1_3'].status,'error','second failure: error');assert.match(patches['1_3'].error,/^An unexpected/);
  console.log('PASS: transient publish errors retry once.');
})().catch(e=>{console.error(e);process.exitCode=1;});
