const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm'),assert=require('node:assert/strict'),{parseHTML}=require('linkedom');
const repo=path.join(__dirname,'../..'),P=require('../chatgpt-connector/protocol.js'),core=fs.readFileSync(path.join(repo,'js/core.js'),'utf8');
const localInput=at=>new Date(at-new Date(at).getTimezoneOffset()*60000).toISOString().slice(0,16);
const flush=()=>new Promise(resolve=>setImmediate(resolve));
function setup(draft={},lateDraft=null){
  const {document}=parseHTML('<html><body><main id="root"></main></body></html>');
  const create=document.createElement.bind(document);document.createElement=tag=>{
    const el=create(tag);if(tag==='input')Object.defineProperty(el,'files',{value:[],writable:true});
    if(tag==='select')Object.defineProperty(el,'value',{get(){return [...el.querySelectorAll('option')].find(o=>o.selected)?.value||el.querySelector('option')?.value||'';},set(value){for(const o of el.querySelectorAll('option'))o.selected=o.value===value;}});
    return el;
  };
  const pages=[{id:'p1',name:'Page One'},{id:'p2',name:'Page Two'}];let selected=pages,id=0;
  const data={postDraftV1:structuredClone(draft),fbScheduleQueueV1:[]},published=[];
  const App={pages,tabs:{},zaloField:()=>null,withZaloLine:t=>t,selected:()=>selected,pageById:id=>pages.find(p=>p.id===id),isSelected:id=>selected.some(p=>p.id===id),setSelected:ids=>{selected=pages.filter(p=>ids.includes(p.id));},show:route=>{assert.equal(route,'planner');},tab:(id,tab)=>App.tabs[id]=tab,ai:{open(){}},publish:async(...args)=>{published.push(args);return {id:'mock-post'};}};
  const ctx=vm.createContext({App,document,window:{},local:{get:()=>'',set(){}},Date,MetaAIProtocol:P,norm:s=>String(s||'').toLowerCase(),initials:name=>(name||'?').slice(0,2),toLocalInput:at=>at?new Date(at).toISOString().slice(0,16):'',fmtTime:at=>String(at),uid:prefix=>prefix+'-'+(++id),toast(){},icon:()=>document.createElement('span'),empty:()=>document.createElement('span'),fileToDataUrl:async file=>file.data,DB:{get:async(key,fallback)=>key==='postDraftV1'&&lateDraft?lateDraft:structuredClone(data[key]??fallback),set:async(key,value)=>{data[key]=structuredClone(value);}}});
  vm.runInContext(core.slice(core.indexOf('App.NAV ='),core.indexOf('// ── Tiện ích DOM')),ctx);
  vm.runInContext(core.slice(core.indexOf('const $ ='),core.indexOf('// replaceChildren/append')),ctx);
  vm.runInContext(core.slice(core.indexOf('App.pageAvatarUrl ='),core.indexOf('// Ảnh khách Messenger')),ctx);
  App.metaLink=()=>'';App.metaPostUrl=App.metaScheduledUrl=()=>'';App.maybePosted=e=>/Failed to fetch/.test(e.message);
  App.pageTag=page=>ctx.h('span',{textContent:page.name});
  vm.runInContext(fs.readFileSync(path.join(repo,'js/lib/pure.js'),'utf8'),ctx);ctx.Pure=ctx.window.Pure;
  vm.runInContext(fs.readFileSync(path.join(repo,'js/posting.js'),'utf8'),ctx);
  vm.runInContext(fs.readFileSync(path.join(repo,'js/planner.js'),'utf8'),ctx);
  App.tabs.planner.mount(document.getElementById('root'));
  return {App,ctx,document,data,published,pages,$:id=>document.getElementById(id)};
}
(async()=>{
  const at=localInput(Date.now()+7200000),image='data:image/png;base64,YQ==';
  const a=setup({text:'Legacy draft',image,at,pageId:'p1'});await flush();
  assert.equal(a.App.tabs.post,undefined);assert.ok(!a.App.NAV.publishing[1].some(([id])=>id==='post'));
  assert.equal(a.$('poText').value,'Legacy draft');assert.equal(a.$('poPreview').querySelector('img').src,image);assert.equal(a.$('poComposer').hidden,true);assert.equal(a.$('plCompose').textContent,'Tiếp tục bản nháp');
  a.App.setSelected(['p2']);a.App.posting.open();assert.equal(a.$('poComposer').hidden,false);assert.ok(a.$('poTitle').textContent.includes('Page One'));
  await a.$('poToQueue').onclick();assert.equal(a.data.fbScheduleQueueV1.length,1);assert.equal(a.data.fbScheduleQueueV1[0].pageKey,'p1');assert.equal(a.data.fbScheduleQueueV1[0].imageData,image);await flush();assert.equal(a.data.postDraftV1.text,'','lưu duyệt xong thì xoá nháp, không gửi lại lần hai');assert.equal(a.published.length,0,'saving drafts never publishes');
  await a.App.posting.applyAI({pageId:'p1',text:'Legacy draft',imageData:image});a.$('poAt').value=at;
  await a.$('poGo').onclick();assert.equal(a.published.length,1,a.$('poLog').textContent);assert.equal(a.published[0][0].id,'p1');assert.equal(a.published[0][2],image);assert.equal(a.published[0][3],Math.floor(new Date(at).getTime()/1000));
  await flush();assert.equal(a.$('poText').value,'','đăng xong thì xoá nháp');
  a.$('poText').value='Bài khác';a.$('poAt').value=localInput(Date.now()+60000);await a.$('poGo').onclick();assert.equal(a.published.length,1,a.$('poLog').textContent);assert.ok(a.$('poLog').textContent.includes('10 phút'));
  await a.App.posting.applyAI({pageId:'p2',text:'Assigned AI post',imageData:image});assert.equal(a.data.postDraftV1.pageId,'p2');assert.equal(a.data.postDraftV1.text,'Assigned AI post');
  const b=setup();await flush();b.App.posting.open();b.$('poText').value='Manual draft for both Pages';await b.$('poText').oninput();
  let resolveImage;b.ctx.fileToDataUrl=()=>new Promise(resolve=>{resolveImage=resolve;});b.$('poImage').files=[{name:'photo.png'}];b.$('poImage').onchange();
  const saving=b.$('poToQueue').onclick();await b.$('poToQueue').onclick();assert.equal(b.data.fbScheduleQueueV1.length,0);resolveImage(image);await saving;await flush();
  assert.equal(b.data.fbScheduleQueueV1.length,2);assert.ok(b.data.fbScheduleQueueV1.every(post=>post.imageData===image&&post.status==='draft'));assert.equal(b.data.postDraftV1.image,'');assert.equal(b.published.length,0);
  b.App.setSelected(['p1','p2']);b.$('poText').value='Manual draft for both Pages';await b.$('poText').oninput();
  let resumePublish;const blocked=new Promise(resolve=>{resumePublish=resolve;});b.App.publish=async(...args)=>{b.published.push(args);if(b.published.length===1)await blocked;return {id:'mock'};};
  const publishing=b.$('poGo').onclick();await b.$('poGo').onclick();await flush();b.App.setSelected(['p1']);resumePublish();await publishing;
  assert.deepEqual(b.published.map(args=>args[0].id),['p1','p2']);assert.ok(b.published.every(args=>args[3]===0),'empty time publishes now');
  // Lỗi một Page rồi mở lại app: Page đã lên không bị đăng lần hai; Page rớt mạng thì hỏi trước khi gửi lại.
  const d=setup({text:'Bài hai Page'});await flush();d.App.posting.open();
  d.App.publish=async page=>{d.published.push(page.id);if(page.id==='p2')throw Error('Failed to fetch');return {id:'x'};};
  await d.$('poGo').onclick();await flush();assert.deepEqual(d.published,['p1','p2']);assert.equal(d.$('poText').value,'Bài hai Page');
  const e=setup(d.data.postDraftV1);await flush();e.App.posting.open();e.App.publish=async page=>{e.published.push(page.id);return {id:'x'};};let asked=0;e.ctx.confirm=()=>{asked++;return asked>1;};
  await e.$('poGo').onclick();assert.deepEqual(e.published,[],'chưa đồng ý thì không gửi lại');await e.$('poGo').onclick();assert.deepEqual(e.published,['p2']);assert.equal(asked,2);
  // Bài nhiều ảnh bật nút: bài lẻ hỏi cách đăng, cả loạt hỏi một lần; không trả lời thì không đăng gì.
  const f=setup({text:'Nhiều ảnh',image,images:[image],pageId:'p1',messageButton:true});await flush();f.App.posting.open();let asks=0,answer='';
  f.App.dialog=(title,...body)=>{asks++;const el=f.ctx.h('div',{},...body),on=[];el.addEventListener=(_,fn)=>on.push(fn);el.close=()=>on.forEach(fn=>fn());setImmediate(()=>answer?[...el.querySelectorAll('button')].find(b=>b.textContent===answer).onclick():el.close());return el;};
  await f.$('poGo').onclick();assert.equal(asks,1);assert.equal(f.published.length,0);
  answer='Qua Business Suite';f.ctx.navigator={clipboard:{writeText:async()=>{}}};await f.$('poGo').onclick();assert.equal(f.published.length,0);assert.ok(f.$('poLog').textContent.includes('Chưa đăng bài nào'));
  answer='Đăng thẳng kèm link';await f.$('poGo').onclick();assert.equal(f.published.length,1,f.$('poLog').textContent);
  const soon=Date.now()+864e5,row=(id,o)=>({id,pageKey:'p1',text:'Bài '+id,imageData:image,status:'approved',at:soon,messageButton:true,...o}),load=()=>{f.data.fbScheduleQueueV1=[row('many',{images:[image]}),row('one',{at:soon+9e6})];f.published.length=0;asks=0;};
  const ran=()=>f.published.map(a=>a[1]);
  load();answer='';await f.$('plGo').onclick();assert.equal(asks,1);assert.deepEqual(ran(),[]);
  load();answer='Để lại chưa đăng';await f.$('plGo').onclick();assert.equal(asks,1);assert.deepEqual(ran(),['Bài one'],f.$('plLog').textContent);assert.equal(f.data.fbScheduleQueueV1.find(x=>x.id==='many').status,'approved');
  load();answer='Đăng kèm link';await f.$('plGo').onclick();assert.equal(asks,1);assert.deepEqual(ran().sort(),['Bài many','Bài one'],f.$('plLog').textContent);
  load();await f.App.planner.scheduleAll();assert.equal(asks,0,'Telegram / tự động không hỏi');assert.equal(ran().length,2);
  let restore;const late=new Promise(resolve=>{restore=resolve;});const c=setup({},late);c.$('poText').value='Typing before old restore';await c.$('poText').oninput();restore({text:'Old value',image});await flush();assert.equal(c.$('poText').value,'Typing before old restore');
  console.log('PASS: manual composer merged into planner; old draft/image/time/Page restored; page assignment preserved across filters; drafts do not publish; delayed image saved for both Pages; no duplicate sends; publishing uses target snapshot; scheduling lead time checked; late restore preserves new edits.');
})().catch(error=>{console.error(error);process.exitCode=1;});
