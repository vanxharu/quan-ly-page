// Bài AI viết không trùng nhau: lệnh kèm bài cũ của mọi Page + cách viết riêng; Cloudflare ra bài trùng thì viết lại một lần.
const fs=require('fs'),vm=require('vm'),assert=require('assert/strict'),base=__dirname+'/../chatgpt-connector/';
const P=require(base+'protocol.js'),dart=fs.readFileSync(__dirname+'/../../mobile/lib/gpt.dart','utf8');
for(const [js,name] of [['ASPECTS','postAspects'],['FORMS','postForms'],['OPENINGS','postOpenings']])
  assert.deepEqual([...dart.match(new RegExp('const '+name+' = \\[\\n([\\s\\S]*?)\\];'))[1].matchAll(/'(.*)'/g)].map(m=>m[1]),P[js]);
assert.ok(new Set(Array.from({length:30},P.vary)).size>20);
const a='Quán vắng khách buổi chiều thì chủ quán nên làm gì trước tiên để khách quen quay lại',b='Ba bước chụp ảnh món ăn bằng điện thoại dưới ánh sáng cửa sổ mà không cần đèn';
assert.ok(P.tooSimilar(a+' nhé mọi người',[b,a]));assert.ok(!P.tooSimilar(a,[b]));assert.ok(!P.tooSimilar('Chào bạn',['Chào bạn']));
(async()=>{
  // attachHistory thật của bộ nền: bài của Page khác vào otherPosts, bài của chính Page vào recentPosts.
  const src=fs.readFileSync(base+'background.js','utf8'),fn=src.slice(src.indexOf('async function attachHistory'),src.indexOf('async function rememberPosts'));
  const local={marketingHistoryV1:{p1:[{key:'k1',text:a,createdAt:1}],p2:[{key:'k2',text:b,createdAt:2}]}};
  const ctx=vm.createContext({P,StudioStorage:{local:{get:async()=>local}}});vm.runInContext(fn,ctx);
  const input={items:[{key:'new',pageId:'p1',pageName:'Page 1'}]};await ctx.attachHistory(input,null);
  assert.equal(input.items[0].recentPosts[0].text,a);assert.equal(input.items[0].otherPosts.join(),b);
  const prompt=P.prompt(input);assert.ok(prompt.includes(a)&&prompt.includes(b)&&prompt.includes('Cách viết riêng'));
  // runCloud thật của bảng: câu trả lời trùng bài cũ không được lưu, viết lại rồi mới lưu.
  const panel=fs.readFileSync(base+'sidepanel.js','utf8'),i=panel.indexOf('  async function runCloud'),run=panel.slice(i,panel.indexOf('\n  }\n',i)+4);
  for(const [answers,saved] of [[[b,'Bài mới hẳn'],['Bài mới hẳn']],[[b,b],[b]]]){
    const got=[],steps=[];let n=0;
    const c=vm.createContext({P,Error,cloudConf:async()=>({}),load:async()=>{},CloudImage:{write:async()=>answers[n++]},call:async(_,m)=>{steps.push(m.step);if(m.step==='TEXT_RESULT'){got.push(m.text);return {posts:[{key:m.key,text:m.text}]};}return m.step==='NEXT_ITEM'?{input:null,index:1}:{};}});
    vm.runInContext(run,c);await c.runCloud({id:'j',nonce:'n',total:1,input:{...input,images:false,settings:{}}});
    assert.deepEqual(got,saved);assert.equal(n,2);assert.equal(steps.at(-1),'DONE');
  }
  console.log('post-variety ok');
})().catch(e=>{console.error(e);process.exit(1);});
