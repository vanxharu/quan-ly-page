// Kho chung: hai máy ghi cùng lúc / đồng hồ lệch nhau không mất đơn; tin dài chia phần cho Messenger.
const assert=require('assert');
(async()=>{
  process.env.SUPABASE_URL='db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';process.env.FB_APP_SECRET='s';
  let row={data:{orders:{at:1000,value:{items:[{id:'o1',at:1}],gone:{}}},svc:{at:900,value:{apiKey:'K'}}},updated_at:'t0'},n=0,intrude=null,fullReads=0;
  const res=out=>({ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out});
  global.fetch=async(url,o={})=>{url=String(url);
    if(url.includes('debug_token'))return res({data:{is_valid:true,app_id:'1062977306762250',user_id:'77'}});
    if(url.includes('user_vault')&&(o.method||'GET')==='GET'){if(/select=data(,|&|$)/.test(url))fullReads++;const out=[require('./vault-pick.cjs')(row.data,url,row.updated_at)];if(intrude){intrude();intrude=null;}return res(out);}
    if(url.includes('rpc/vault_patch')){const b=JSON.parse(o.body);if(b.p_at!==null&&b.p_at!==row.updated_at)return res(false);row={data:{...row.data,...b.p_parts},updated_at:'t'+ ++n};return res(true);}
    throw new Error('unexpected '+url);};
  const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const {serve,editVault,splitText}=require('../../server/fb-admin.ts');require.extensions['.ts']=ext;
  const set=parts=>serve(new Request('https://x',{method:'POST',body:JSON.stringify({action:'vault_set',userToken:'T',parts})})).then(r=>r.json());
  const ids=()=>row.data.orders.value.items.map(o=>o.id).sort().join();

  // Máy khác ghi xen giữa lúc đọc và lúc ghi: đọc lại rồi sửa lại, giữ đủ cả hai đơn.
  intrude=()=>{row.data.orders.value.items.push({id:'o2',at:2});row.updated_at='x1';};
  await editVault('77',['orders'],d=>{d.orders.value.items.push({id:'o3',at:3});});
  assert.equal(ids(),'o1,o2,o3');

  // PC gửi danh sách cũ (không kéo được bản mới), mốc giờ chậm hơn máy chủ: vẫn gộp, đơn của điện thoại còn nguyên, bản sửa sau thắng.
  await set({orders:{at:5,value:{items:[{id:'o1',at:1,updatedAt:9,note:'mới'},{id:'o4',at:4}],gone:{o3:8}}}});
  assert.equal(ids(),'o1,o2,o4');
  assert.equal(row.data.orders.value.items.find(o=>o.id==='o1').note,'mới');
  assert.ok(row.data.orders.at>1000,'newer stamp so every device downloads the merged list');
  await set({orders:{at:Date.now(),value:{items:[{id:'o3',at:3}],gone:{}}}});
  assert.equal(ids(),'o1,o2,o4','deleted order does not come back');
  // Phần không phải danh sách: bản cũ hơn không đè bản mới.
  await set({svc:{at:5,value:{apiKey:'cũ'}}});assert.equal(row.data.svc.value.apiKey,'K');

  // Tin mẫu: máy gửi chưa thấy mẫu máy kia vừa thêm thì gộp, mẫu đã xoá không quay lại; bản app cũ (thiếu gone) vẫn thay cả phần.
  const tp=()=>row.data.tpl.value.templates.map(t=>t.id).join();
  row.data.tpl={at:7,value:{templates:[{id:'a'},{id:'dt',updatedAt:9}],categories:[{id:'c'}],gone:{x:1}}};
  const t9=Date.now();let rt=await set({tpl:{at:t9,value:{templates:[{id:'a',content:'sửa'},{id:'pc'},{id:'x'}],gone:{}}}});
  assert.equal(tp(),'a,pc,dt');assert.equal(row.data.tpl.value.templates[0].content,'sửa');assert.equal(row.data.tpl.value.categories.length,1);assert.ok(rt.data.tpl.at>t9,'sender gets the merged part');
  await set({tpl:{at:row.data.tpl.at+5,value:{templates:[{id:'a'},{id:'dt'}],gone:{x:1,pc:t9}}}});assert.equal(tp(),'a,dt');
  await set({tpl:{at:row.data.tpl.at+5,value:{templates:[{id:'z'}]}}});assert.equal(tp(),'z');

  // Máy đã có bản sao (have): ghi kho không đọc cả kho, chỉ đọc phần đang ghi và mốc các phần khác; phần khác đổi thì trả về.
  fullReads=0;row.data.tpl={at:7,value:{img:'x'.repeat(1e5)}};
  const r=await serve(new Request('https://x',{method:'POST',body:JSON.stringify({action:'vault_set',userToken:'T',parts:{svc:{at:Date.now(),value:{apiKey:'mới'}}},have:{orders:row.data.orders.at,svc:900,tpl:1}})})).then(r=>r.json());
  assert.equal(fullReads,0,'no full vault read');assert.equal(row.data.svc.value.apiKey,'mới');assert.equal(r.data.tpl.at,7,'other changed part returned');assert.ok(!r.data.orders,'unchanged part not resent');

  // CSDL chưa chạy lại schema.sql (không có hàm vault_patch): vẫn ghi được, máy khác ghi xen vẫn không mất đơn.
  const real=global.fetch;let missing=0;
  global.fetch=async(url,o={})=>{url=String(url);
    if(url.includes('rpc/vault_patch')){missing++;return {ok:false,status:404,text:async()=>'{"code":"PGRST202","message":"Could not find the function public.vault_patch"}'};}
    if(url.includes('user_vault')&&o.method==='PATCH'){if(decodeURIComponent(url.split('updated_at=eq.')[1].split('&')[0])!==row.updated_at)return res([]);row={data:JSON.parse(o.body).data,updated_at:'t'+ ++n};return res([{fb_user_id:'77'}]);}
    return real(url,o);};
  const before=ids();intrude=()=>{row.data.orders.value.items.push({id:'x2',at:2});row.updated_at='x2';};
  await editVault('77',['orders'],d=>{d.orders.value.items.push({id:'x3',at:3});});
  assert.equal(ids(),before+',x2,x3');assert.equal(row.data.tpl.at,7,'other parts kept');assert.equal(missing,2);
  global.fetch=real;

  const long=Array.from({length:60},(_,i)=>`• Dịch vụ ${i} · https://facebook.com/${'9'.repeat(40)}`).join('\n'),parts=splitText(long);
  assert.ok(parts.length>1&&parts.every(p=>p.length<=2000));assert.equal(parts.join('\n'),long);
  console.log('vault-merge ok');
})().catch(e=>{console.error(e);process.exit(1);});
