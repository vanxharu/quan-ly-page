// Từ khoá: khách gõ 2 câu liền nhau đều khớp từ khoá thì bot chỉ trả lời câu đầu; cùng câu trả lời không gửi lại trong 10 phút;
// bấm nút (TEXT: từ menu / câu hỏi gợi ý) vẫn trả lời.
const assert=require('assert/strict');
const root=__dirname+'/../../';
(async()=>{
  process.env.SUPABASE_URL='https://db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='service';
  const logs=[];let sent=0;
  global.fetch=async(url,opt={})=>{
    const u=new URL(url),method=opt.method||'GET';
    if(u.hostname==='graph.facebook.com'){if(u.pathname.endsWith('/messages'))sent++;return {json:async()=>(u.pathname.endsWith('/messages')?{message_id:'m'}:{name:'Lan'})};}
    const table=u.pathname.split('/').pop();let out=[];
    if(table==='messages'&&method==='POST')out=[{id:1}];
    else if(table==='page_tokens')out=[{token:'pt'}];
    else if(table==='page_settings')out=[{bot_enabled:true}];
    else if(table==='conversations'&&method==='GET')out=[{page_id:'P',psid:'U',name:'Lan',unread:0}];
    else if(table==='rules'&&method==='GET')out=[{id:'r1',enabled:true,keywords:['giá'],reply:'Bảng giá'},{id:'r2',enabled:true,keywords:['bảo hành'],reply:'Bảo hành'}];
    else if(table==='logs'&&method==='POST'){const b=JSON.parse(opt.body);if(b.kind==='keyword')logs.push({created_at:new Date(b.at??Date.now()).toISOString(),detail:b.detail});}
    else if(table==='logs'&&method==='GET'&&u.searchParams.get('kind')==='eq.keyword')out=[...logs].reverse();
    return {ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out};
  };
  const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];
  const wh=require(root+'server/fb-webhook.ts');require.extensions['.ts']=ext;
  const say=(mid,text,qr)=>wh.handle({object:'page',entry:[{id:'P',messaging:[{sender:{id:'U'},recipient:{id:'P'},message:{mid,text,...(qr?{quick_reply:{payload:qr}}:{})}}]}]});
  await say('m1','cho hỏi giá');
  assert.equal(sent,1,'first keyword message is answered');
  await say('m2','giá bao nhiêu vậy bảo hành sao');
  await say('m3','bảo hành thế nào');
  assert.equal(sent,1,'messages typed right after are not answered again (no flood)');
  // 25 giây sau: hỏi chuyện khác vẫn được trả lời; hỏi lại đúng câu cũ trong 10 phút thì không.
  logs[0].created_at=new Date(Date.now()-25e3).toISOString();
  await say('m4','bảo hành thế nào');
  assert.equal(sent,2,'a different keyword after the burst window is answered');
  logs.forEach(l=>l.created_at=new Date(Date.now()-60e3).toISOString());
  await say('m5','giá?');
  assert.equal(sent,2,'the same answer is not repeated within 10 minutes');
  await say('m6','giá','TEXT:giá');
  assert.equal(sent,3,'tapping a button always answers');
  assert.equal(await wh.keywordRecent('P','U','r9',Date.now()+11*60e3),false,'after 10 minutes nothing blocks');
  console.log('PASS: keyword replies are not flooded when the customer types several matching lines; buttons still answer.');
})().catch(e=>{console.error(e);process.exitCode=1;});
