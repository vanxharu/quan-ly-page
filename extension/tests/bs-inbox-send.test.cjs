// Hộp thư đọc qua Business Suite: gửi lỗi thì lần gửi lại phải gửi thật; bot trong app không trả lời thay Page máy chủ đang lo.
const fs=require('fs'),vm=require('vm'),assert=require('assert/strict');
const read=f=>fs.readFileSync(__dirname+'/../../js/'+f,'utf8').replace(/\r/g,'');
const src=read('inbox.js'),cut=(a,b)=>{const i=src.indexOf(a),j=src.indexOf(b,i);assert.ok(i>=0&&j>i,a);return src.slice(i,j);};
(async()=>{
  const c={bs:true,key:'1|lan',uid:'5',page:{id:'1'},other:{id:'bs5',name:'Lan'}},S={conv:c,draftReady:true,image:''};
  const el={value:'',append(){},replaceChildren(){}};let reply={},sent=0;
  const ctx=vm.createContext({S,Date,String,Error,$:()=>el,h:()=>({remove(){}}),App:{inbox:{}},window:{metaDesktop:{sendThread:async()=>{sent++;return reply;}}},
    updateSendState(){},drawAttach(){},saveDraft:async()=>{},toBottom(){},drawBs(){},openBs:async()=>{},bsCache:new Map(),toast(){},confirm:()=>false});
  vm.runInContext(cut('  async function sendBs(','  const listInterval =')+cut('  App.inbox.compose = async','  // ── Báo tin mới khi trang'),ctx);
  const go=()=>ctx.App.inbox.compose({key:c.key,text:'Đơn xong'});
  reply={error:'Không mở được hội thoại trong Business Suite.'};assert.match(await go(),/Không mở được/);
  reply={ok:true};assert.equal(await go(),true);assert.equal(sent,2,'lần gửi lại phải gửi thật');
  await go();assert.equal(sent,2,'vừa gửi xong: không gửi trùng');
  S.lastSent=null;reply={error:'Đã bấm gửi nhưng chưa thấy tin'};await go();
  assert.match(await go(),/có thể đã tới khách/);assert.equal(sent,3,'chưa chắc đã đi: không gửi trùng, không báo thành công');

  for(const onServer of [true,false]){
    const out=[],rows={rules:[{id:1,kind:'message',keywords:['giá'],match:'contains',reply:'x',enabled:true}],flows:[],page_settings:[],pages:onServer?[{id:'1'}]:[]};
    const q=t=>{const o={select:()=>o,eq:()=>o,update:()=>o,insert:()=>o,then:(f,g)=>Promise.resolve(rows[t]||[]).then(f,g),catch:f=>Promise.resolve([]).catch(f)};return o;};
    const A={inbox:{bsChanged(){}},selected:()=>[{id:'1'}],splitText:t=>t?[t]:[],server:{user:{},livePages:new Set(),q:p=>p,sb:{from:q}}}; // livePages trống = kênh realtime vừa rớt
    const w={metaDesktop:{sendThread:async a=>{out.push(a.text);return {};}}};
    const x=vm.createContext({window:w,App:A,Pure:{noWarranty:t=>t,noWarrantyTitle:t=>t,matchRule:r=>r[0]},localStorage:{getItem:()=>null,setItem(){}},Date,JSON,Map,Set,setTimeout(){},setInterval:f=>f()&&0,clearInterval(){}});
    vm.runInContext(read('local-bot.js').replace('const hookTimer = setInterval','var hookTimer; hookTimer = setInterval'),x);
    A.inbox.bsChanged('1:5',{mid:'m1',text:'giá',ts:Date.now(),mine:false});await new Promise(r=>setTimeout(r,50));
    assert.equal(out.length,onServer?0:1,onServer?'máy chủ đang lo Page này: bot trong app im':'Page không nối máy chủ: bot trong app trả lời');
  }
  console.log('PASS: gửi lại sau lỗi, không trả lời đôi với máy chủ bot');
})().catch(e=>{console.error(e);process.exitCode=1;});
