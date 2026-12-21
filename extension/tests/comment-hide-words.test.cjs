// Bình luận chứa từ cấm (Cài đặt bot › Từ cấm, app_config hidewords:<page>) thì máy chủ tự ẩn.
const assert=require('assert/strict');
const root=__dirname+'/../../';
(async()=>{
  process.env.SUPABASE_URL='https://db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='service';
  const hidden=[],liked=[];
  global.fetch=async(url,opt={})=>{
    const u=new URL(url),method=opt.method||'GET';
    if(u.hostname==='graph.facebook.com'){if(method==='POST'&&JSON.parse(opt.body||'{}').is_hidden)hidden.push(u.pathname.split('/').pop());if(u.pathname.endsWith('/likes'))liked.push(u.pathname.split('/').at(-2));return {json:async()=>({success:true})};}
    const table=u.pathname.split('/').pop();let out=[];
    if(table==='page_tokens')out=[{token:'pt'}];
    else if(table==='page_settings')out=[{bot_enabled:false,like_comments:true}];
    else if(table==='app_config'&&u.searchParams.get('key')==='eq.hidewords:P')out=[{value:'lừa đảo\nshop.xyz'}];
    return {ok:true,status:200,text:async()=>JSON.stringify(out),json:async()=>out};
  };
  const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];
  const wh=require(root+'server/fb-webhook.ts');require.extensions['.ts']=ext;
  const cmt=(id,message)=>wh.handle({object:'page',entry:[{id:'P',changes:[{field:'feed',value:{item:'comment',verb:'add',comment_id:id,post_id:'P_1',from:{id:'U',name:'Lan'},message}}]}]});
  await cmt('c1','Shop này LỪA ĐẢO nha mọi người');
  await cmt('c2','vào shop.xyz mua rẻ hơn');
  await cmt('c3','đẹp quá shop ơi');
  assert.deepEqual(hidden,['c1','c2'],'comments with banned words are hidden, others are not');
  assert.deepEqual(liked,['c3'],'hidden spam is not liked; normal comments still are');
  assert.equal(wh.hasBannedWord('lừa đảoo', ['lừa đảo']),false,'a word must stand alone');
  assert.equal(wh.hasBannedWord('lừa  đảo!', ['lừa đảo']),true,'extra spaces and punctuation still match');
  assert.equal(wh.hasBannedWord('Lừa đảo'.normalize('NFD'), ['lừa đảo']),true,'decomposed Vietnamese accents still match');
  console.log('PASS: comments containing a banned word are hidden by the server.');
})().catch(e=>{console.error(e);process.exitCode=1;});
