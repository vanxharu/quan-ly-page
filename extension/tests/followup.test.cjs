// Nhắc khách đã báo giá chưa chuyển khoản: chỉ 1 lần, chỉ khi khách im từ lúc báo giá và còn trong 24 giờ.
const assert=require('assert');
(async()=>{
  process.env.SUPABASE_URL='db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='k';process.env.FB_APP_SECRET='s';
  let stale=false;const H=36e5,now=Date.parse('2026-12-15T10:00:00Z'),marks=new Set(),sent=[],names=[];let tok2=false;
  const quotes={value:{items:[
    {id:'q1',state:'quote',at:now-4*H,pageKey:'1',psid:'9',payCode:'AB12',sell:150000,paidAmount:0,customer:{name:'Nguyễn Lan'}},
    {id:'q2',state:'quote',at:now-1*H,pageKey:'1',psid:'9',sell:1},           // chưa đủ giờ
    {id:'q3',state:'paid',at:now-4*H,pageKey:'1',psid:'9'},                  // đã trả
    {id:'q4',state:'quote',at:now-4*H,pageKey:'1',psid:'8',customer:{name:'Hùng'}}, // khách đã nhắn sau báo giá
    {id:'q5',state:'quote',at:now-4*H,pageKey:'2',customer:{name:'Mai_50%'}},     // không có psid, Page 2 chưa có token
  ],gone:{}}};
  global.fetch=async(url,o={})=>{url=String(url);let out=[];
    if(url.includes('/rest/v1/user_vault'))out=[{fb_user_id:'77',fu:{value:{enabled:true,hours:3,text:'Chào {tên}, báo giá {mã} còn {tiền}đ ạ'}},quotes}];
    else if(url.includes('app_config?key=eq.fu:'))out=!stale&&marks.has(url.split('fu:')[1].split('&')[0])?[{key:1}]:[];
    else if(url.endsWith('/rest/v1/app_config')&&o.method==='POST'){const k=JSON.parse(o.body).key.slice(3);out=marks.has(k)?[]:[{key:k}];marks.add(k);}
    else if(url.includes('conversations?page_id=eq.1&psid=eq.9'))out=[{psid:'9',name:'Nguyễn Lan',last_customer_at:new Date(now-5*H).toISOString()}];
    else if(url.includes('conversations?page_id=eq.1&psid=eq.8'))out=[{psid:'8',name:'Hùng',last_customer_at:new Date(now-1*H).toISOString()}];
    else if(url.includes('conversations?page_id=eq.2&name=ilike.')){names.push(url.split('ilike.')[1].split('&')[0]);out=[{psid:'5',name:'Mai_50%',last_customer_at:new Date(now-5*H).toISOString()}];}
    else if(url.includes('page_tokens'))out=url.includes('page_id=eq.2')&&!tok2?[]:[{token:'pt'}];
    else if(url.includes('graph.facebook.com')&&url.includes('/me/messages')){sent.push(JSON.parse(o.body));return {json:async()=>({message_id:'m.1'})};}
    return {ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out};};
  const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];const {followups}=require('../../server/fb-admin.ts');require.extensions['.ts']=ext;
  assert.deepEqual(await followups(now),{followups:1});
  assert.equal(sent.length,1);assert.equal(sent[0].recipient.id,'9');assert.equal(sent[0].message.metadata,'mabot','bot tag: does not pause the bot');
  assert.equal(sent[0].message.text,'Chào Lan, báo giá AB12 còn 150.000đ ạ');
  assert.deepEqual(await followups(now),{followups:0},'only once per quote');
  // 2 lượt cron chạy chồng (lượt sau đọc khoá trước khi lượt đầu ghi): khoá khi ghi vẫn chặn tin thứ 2.
  stale=true;assert.deepEqual(await followups(now),{followups:0},'claim blocks a concurrent run');assert.equal(sent.length,1);
  stale=false;assert.ok(!marks.has('q5'),'no page token: reminder not consumed');
  assert.equal(names[0],encodeURIComponent('Mai\\_50\\%'),'ilike name: % and _ escaped (exact match)');
  tok2=true;assert.deepEqual(await followups(now),{followups:1},'sent once the Page has a token');assert.equal(sent[1].recipient.id,'5');
  console.log('followup ok');
})().catch(e=>{console.error(e);process.exit(1);});
