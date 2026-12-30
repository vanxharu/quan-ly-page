// Ảnh miễn phí bằng Cloudflare: đọc tiêu đề / số điện thoại, kiểm tra mã, gọi API, báo lỗi, và cả lượt tạo bài không gửi lệnh ảnh sang ChatGPT.
const assert=require('node:assert/strict'),path=require('node:path'),{execFileSync}=require('node:child_process');
const C=require('../chatgpt-connector/cloud-image.js'),P=require('../chatgpt-connector/protocol.js');
assert.equal(C.headline('🔥 #MẹoHay\n✨ **Ba cách giữ khách quen** 🎉 #KinhDoanh\nNội dung'),'Ba cách giữ khách quen');
assert.equal(C.headline('Đừng vội giảm giá khi quán vắng. '+'Hãy hỏi khách trước. '.repeat(6)),'Đừng vội giảm giá khi quán vắng.');
assert.ok(C.headline('chữ tiếng Việt '.repeat(20)).length<=61);assert.equal(C.headline('#mot #hai'),'');
assert.equal(C.phone(P.IMAGE_PROMPT),'0899779488');assert.equal(C.phone('mã 10899779488123'),'');
assert.deepEqual([C.titleOf('**Tiêu đề: Đăng đều *vẫn ế*?**'),C.titleOf('"Đăng đều **vẫn ế**"\nGiải thích'),C.titleOf('Đăng *đều'),C.titleOf('dài '.repeat(30)),C.titleOf('123')],['Đăng đều *vẫn ế*?','Đăng đều *vẫn ế*','Đăng đều','','']);
assert.deepEqual(C.wrap(C.titleWords('một *hai*, ba bốn').map(w=>({...w,width:w.text.length})),1,7).map(l=>l.map(w=>[w.text,w.hot,w.x])),[[['một',false,0]],[['hai,',true,0],['ba',false,5]],[['bốn',false,0]]]);
const account='a'.repeat(32),token='token_token_token_token',conf={on:true,text:false,account,token,model:C.IMAGE_MODELS[0][0],agnes:'',modelscope:''};
assert.deepEqual(C.config({on:true,account:' '+account+' ',token:''},conf),conf); // để trống mã = giữ mã cũ
assert.throws(()=>C.config({on:true,account:'b'.repeat(32),token:''},conf),/mã API/); // đổi tài khoản thì phải dán mã mới
assert.throws(()=>C.config({on:true,account:'../x',token}),/32 ký tự/);assert.equal(C.config({on:false},conf).on,false);
assert.equal(C.ready({...conf,on:false}),false);
(async()=>{
  const calls=[],json=(status,body)=>({ok:status<400,status,json:async()=>body});
  const wait=globalThis.setTimeout;globalThis.setTimeout=(fn,ms,...a)=>wait(fn,ms>=1000&&ms<=4000?0:ms,...a);
  const titles=[];let titleAnswer=()=>json(200,{result:{response:'Khách *đi đâu*?'}});
  globalThis.fetch=async(url,o)=>{if(typeof o.body==='string'&&o.body.includes('Đặt tiêu đề')){titles.push(JSON.parse(o.body).messages[0].content);return titleAnswer();}calls.push({url,o});return answers.shift();};
  let answers=[json(429,{errors:[{code:3040}]}),json(429,{errors:[{code:3036}]})];
  await assert.rejects(C.make(conf,'Bài',P.IMAGE_PROMPT),/7 giờ sáng/);
  assert.equal(calls.length,2);assert.ok(calls.every(c=>c.url.startsWith(`https://api.cloudflare.com/client/v4/accounts/${account}/ai/run/`)&&c.o.headers.Authorization==='Bearer '+token));
  assert.ok(calls.every(c=>c.url.endsWith(conf.model)));assert.ok(titles.length===1&&titles[0].includes('Bài')&&titles[0].endsWith(P.SAFE_POST));
  assert.equal(calls[1].o.body.get('prompt').replace(/\r/g,''),C.wholePost('Bài',P.IMAGE_PROMPT));assert.equal(calls[1].o.headers['Content-Type'],undefined); // trình duyệt tự đặt boundary
  answers=[json(403,{errors:[{code:10000,message:'Authentication error'}]})];await assert.rejects(C.make(conf,'Bài',''),/mã API hoặc Account ID/);
  // Model Leonardo nhận JSON; model lạ thì về model đầu.
  calls.length=0;answers=[json(429,{errors:[{code:3036}]})];await assert.rejects(C.make({...conf,model:'@cf/leonardo/phoenix-1.0'},'Bài',''),/7 giờ sáng/);
  const sent=JSON.parse(calls[0].o.body);assert.equal(sent.prompt,C.wholePost('Bài',''));assert.ok(calls[0].url.endsWith('phoenix-1.0'));assert.deepEqual([sent.width,sent.height,sent.num_steps,sent.negative_prompt],[1024,832,25,C.NEGATIVE]);
  assert.equal(C.config({...conf,model:'@cf/x/y'}).model,conf.model);
  // Model trả phí: GPT nhận thẳng prompt ảnh (kèm quy định), hết tiền thì nói rõ.
  calls.length=0;answers=[json(402,{errors:[{code:2052,message:'Insufficient'}]})];await assert.rejects(C.make({...conf,model:'openai/gpt-image-2.6-flare'},'Bài mẫu','Ảnh riêng'),/nạp tiền/);
  const gpt=JSON.parse(calls[0].o.body);assert.ok(!titles.some(t=>t.includes('Bài mẫu')));assert.ok(calls[0].url.endsWith('/ai/run'));assert.deepEqual([gpt.model,gpt.input.size,gpt.input.quality],['openai/gpt-image-2.6-flare','1280x1024','medium']);
  for(const x of [P.SAFE_IMAGE,'Bài mẫu','Ảnh riêng',C.DIRECT])assert.ok(gpt.input.prompt.includes(x));
  calls.length=0;answers=[json(200,{result:{image:'https://x.example/a.jpg'}}),{ok:false}];await assert.rejects(C.make({...conf,model:'meta/muse-image-2.0'},'Bài',''),/x\.example/);
  assert.deepEqual(JSON.parse(calls[0].o.body).input,{prompt:C.wholePost('Bài',''),size:'1280x1024',output_format:'jpeg',n:1});
  for(const [model,input] of [['bytedance/seedream-5.5',{size:'1136x912',output_format:'jpeg',background:'opaque',watermark:false}],['klingai/kling-v4-image',{aspect_ratio:'4:3',resolution:'2k',n:1}]]){
    calls.length=0;answers=[json(200,{result:{images:['https://y.example/a.jpg']}}),{ok:false}];await assert.rejects(C.make({...conf,model},'Bài',''),/y\.example/);
    assert.deepEqual(JSON.parse(calls[0].o.body),{model,input:{prompt:C.wholePost('Bài',''),...input}});
  }
  // Agnes: mã riêng, nhận cả bài viết; lỗi thì về Cloudflare, sai mã thì báo.
  const ag=C.config({...conf,model:'agnes-image-2.5-flash',agnes:'agnes_key_123456'});assert.equal(C.config({...ag,agnes:''},ag).agnes,ag.agnes);assert.throws(()=>C.config({...ag,agnes:''}),/mã API Agnes/);
  calls.length=0;answers=[json(429,{error:{message:'busy'}}),json(429,{errors:[{code:3036}]})];await assert.rejects(C.make(ag,'Bài',''),/7 giờ sáng/);
  assert.equal(calls[0].url,'https://apihub.agnes-ai.com/v1/images/generations');assert.equal(calls[0].o.headers.Authorization,'Bearer agnes_key_123456');
  assert.deepEqual(JSON.parse(calls[0].o.body),{model:'agnes-image-2.5-flash',prompt:C.wholePost('Bài',''),size:'2K',ratio:'4:3',return_base64:true});assert.ok(calls[1].url.endsWith(C.IMAGE_MODELS[0][0])&&calls[1].o.headers.Authorization==='Bearer '+token);
  answers=[json(401,{})];await assert.rejects(C.make(ag,'Bài',''),/Agnes không nhận mã/);
  // ModelScope: mã sai ở trang quốc tế thì thử trang Trung Quốc, hỏi lại tới khi vẽ xong; hỏng thì vẽ bằng Cloudflare, sai mã thì báo kèm lý do.
  const ms=C.config({...conf,model:'Qwen/Qwen-Image-2512',modelscope:'ms-key-1234567'});assert.throws(()=>C.config({...ms,modelscope:''}),/mã API ModelScope/);
  calls.length=0;answers=[json(401,{}),json(200,{task_id:'t/1'}),json(200,{task_status:'PENDING'}),json(200,{task_status:'SUCCEED',output_images:['http://z.example/a.png']}),{ok:false},json(429,{errors:[{code:3036}]})];
  await assert.rejects(C.make(ms,'Bài',''),/7 giờ sáng/);
  assert.deepEqual(calls.slice(0,5).map(x=>x.url),['https://api-inference.modelscope.ai/v1/images/generations','https://api-inference.modelscope.cn/v1/images/generations','https://api-inference.modelscope.cn/v1/tasks/t%2F1','https://api-inference.modelscope.cn/v1/tasks/t%2F1','https://z.example/a.png']);
  assert.deepEqual(JSON.parse(calls[1].o.body),{model:'Qwen/Qwen-Image-2512',prompt:C.wholePost('Bài',''),size:'1472x1104'});assert.ok(calls.slice(0,4).every(x=>x.o.headers.Authorization==='Bearer ms-key-1234567')&&!calls[4].o.headers);
  answers=[json(401,{errors:{message:'bind Alibaba Cloud'}}),json(401,{errors:{message:'bind Alibaba Cloud'}})];await assert.rejects(C.make(ms,'Bài',''),/ModelScope không nhận mã.*bind Alibaba/);
  calls.length=0;answers=[json(200,{task_id:'t'}),json(200,{task_status:'FAILED'}),json(429,{errors:[{code:3036}]})];await assert.rejects(C.make(ms,'Bài',''),/7 giờ sáng/);assert.ok(calls[2].url.endsWith(C.IMAGE_MODELS[0][0]));
  // Nhật ký có nội dung gửi và nhận, ảnh thay bằng dung lượng, không có mã API.
  const saved={};globalThis.chrome={storage:{local:{get:async k=>({[k]:saved[k]}),set:async o=>{(saved.states??=[]).push(o.cloudLogV1[0].ok);Object.assign(saved,o);}}}};
  answers=[json(200,{result:{response:'Dòng một\nDòng hai',image:'A'.repeat(4096)}})];await C.write(conf,'Lời nhắc riêng');
  const [row]=saved.cloudLogV1;assert.ok(row.ok&&row.step==='Viết bài'&&row.sentBrief.startsWith('Lời nhắc riêng')&&row.gotBrief==='Dòng một Dòng hai'&&saved.cloudLogV1.length===1&&row.sent.includes('Lời nhắc riêng')&&row.got.includes('Dòng một\nDòng hai')&&row.got.includes('[ảnh 3 KB]')&&!JSON.stringify(row).includes(token));assert.deepEqual(saved.states,[null,true]);{saved.cloudLogV1=[];const heavy=require('node:crypto').randomBytes(6<<20).toString('base64');answers=[json(200,{data:[{b64_json:heavy}]}),json(429,{errors:[{code:3036}]})];await assert.rejects(C.make({...conf,model:'agnes-image-2.5-flash',agnes:'agnes_key_123456'},'Bài',''),/7 giờ sáng/); // Node không có canvas nên bước mở ảnh hỏng: phải có dòng lỗi
    const steps=saved.cloudLogV1.map(x=>[x.step,x.ok]);assert.deepEqual(steps.filter(x=>x[0]!=='Đặt tiêu đề trên ảnh').slice(-2),[['Mở ảnh Agnes trả về',false],['Vẽ ảnh bằng Agnes',true]]);assert.match(saved.cloudLogV1.at(-1).got+saved.cloudLogV1.at(-2).got,/\[ảnh \d+ KB\]/);}delete globalThis.chrome; // hiện ngay lúc gửi, rồi mới có kết quả
  // Viết bài: Gemma cắt giữa chừng thì Llama viết lại; luôn dặn không bịa nguồn.
  calls.length=0;answers=[json(200,{success:true,result:{choices:[{message:{content:'Bài dở'},finish_reason:'length'}]}}),json(200,{success:true,result:{response:'Bài đủ'}})];
  assert.equal(await C.write(conf,'Viết bài'),'Bài đủ');
  assert.ok(calls[0].url.endsWith(C.WRITE_MODEL)&&calls[1].url.endsWith(C.TEXT_MODEL));assert.ok(JSON.parse(calls[0].o.body).messages[0].content.endsWith(C.NO_WEB));
  answers=[json(200,{success:true,result:{choices:[{message:{content:'<think>nháp</think>Bài hay'},finish_reason:'stop'}]}})];assert.equal(await C.write(conf,'x'),'Bài hay');
  assert.equal(C.config({text:true,account,token}).on,true);assert.ok(C.writes({...conf,text:true})&&!C.writes(conf)); // viết bằng Cloudflare thì ảnh cũng Cloudflare
  execFileSync(process.execPath,[path.join(__dirname,'new-chat.test.cjs'),'cloud'],{stdio:'inherit'});
  console.log('cloud-image ok');
})().catch(e=>{console.error(e);process.exit(1);});
