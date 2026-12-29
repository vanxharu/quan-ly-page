// Ảnh miễn phí bằng Cloudflare: đọc tiêu đề / số điện thoại, kiểm tra mã, gọi API, báo lỗi, và cả lượt tạo bài không gửi lệnh ảnh sang ChatGPT.
const assert=require('node:assert/strict'),path=require('node:path'),{execFileSync}=require('node:child_process');
const C=require('../chatgpt-connector/cloud-image.js'),P=require('../chatgpt-connector/protocol.js');
assert.equal(C.headline('🔥 #MẹoHay\n✨ **Ba cách giữ khách quen** 🎉 #KinhDoanh\nNội dung'),'Ba cách giữ khách quen');
assert.equal(C.headline('Đừng vội giảm giá khi quán vắng. '+'Hãy hỏi khách trước. '.repeat(6)),'Đừng vội giảm giá khi quán vắng.');
assert.ok(C.headline('chữ tiếng Việt '.repeat(20)).length<=91);assert.equal(C.headline('#mot #hai'),'');
assert.equal(C.phone(P.IMAGE_PROMPT),'0899779488');assert.equal(C.phone('mã 10899779488123'),'');
assert.deepEqual(C.wrap(t=>t.length,'một hai ba bốn',7),['một hai','ba bốn']);
const account='a'.repeat(32),token='token_token_token_token',conf={on:true,text:false,account,token,model:C.IMAGE_MODELS[0][0]};
assert.deepEqual(C.config({on:true,account:' '+account+' ',token:''},conf),conf); // để trống mã = giữ mã cũ
assert.throws(()=>C.config({on:true,account:'b'.repeat(32),token:''},conf),/mã API/); // đổi tài khoản thì phải dán mã mới
assert.throws(()=>C.config({on:true,account:'../x',token}),/32 ký tự/);assert.equal(C.config({on:false},conf).on,false);
assert.equal(C.ready({...conf,on:false}),false);
(async()=>{
  const calls=[],json=(status,body)=>({ok:status<400,status,json:async()=>body});
  const wait=globalThis.setTimeout;globalThis.setTimeout=(fn,ms,...a)=>wait(fn,ms>=1000&&ms<=4000?0:ms,...a);
  globalThis.fetch=async(url,o)=>{calls.push({url,o});return answers.shift();};
  let answers=[json(429,{errors:[{code:3040}]}),json(200,{success:true,result:{response:'A clay shop.'}}),json(429,{errors:[{code:3036}]})];
  await assert.rejects(C.make(conf,'Bài',P.IMAGE_PROMPT),/7 giờ sáng/);
  assert.equal(calls.length,3);assert.ok(calls.every(c=>c.url.startsWith(`https://api.cloudflare.com/client/v4/accounts/${account}/ai/run/`)&&c.o.headers.Authorization==='Bearer '+token));
  assert.ok(calls[1].url.endsWith(C.WRITE_MODEL)&&calls[2].url.endsWith(conf.model));
  assert.equal(calls[2].o.body.get('prompt'),'A clay shop.'+C.NO_TEXT);assert.equal(calls[2].o.headers['Content-Type'],undefined); // trình duyệt tự đặt boundary
  answers=[json(403,{errors:[{code:10000,message:'Authentication error'}]})];await assert.rejects(C.make(conf,'Bài',''),/mã API hoặc Account ID/);
  // Model Leonardo nhận JSON; model lạ thì về model đầu.
  calls.length=0;answers=[json(200,{result:{response:'A shop.'}}),json(429,{errors:[{code:3036}]})];await assert.rejects(C.make({...conf,model:'@cf/leonardo/phoenix-1.0'},'Bài',''),/7 giờ sáng/);
  const sent=JSON.parse(calls[1].o.body);assert.ok(calls[1].url.endsWith('phoenix-1.0'));assert.deepEqual([sent.width,sent.height,sent.num_steps,sent.negative_prompt],[1024,832,25,C.NEGATIVE]);
  assert.equal(C.config({...conf,model:'@cf/x/y'}).model,conf.model);
  // Viết bài: Gemma cắt giữa chừng thì Llama viết lại; luôn dặn không bịa nguồn.
  calls.length=0;answers=[json(200,{success:true,result:{choices:[{message:{content:'Bài dở'},finish_reason:'length'}]}}),json(200,{success:true,result:{response:'Bài đủ'}})];
  assert.equal(await C.write(conf,'Viết bài'),'Bài đủ');
  assert.ok(calls[0].url.endsWith(C.WRITE_MODEL)&&calls[1].url.endsWith(C.TEXT_MODEL));assert.ok(JSON.parse(calls[0].o.body).messages[0].content.endsWith(C.NO_WEB));
  answers=[json(200,{success:true,result:{choices:[{message:{content:'<think>nháp</think>Bài hay'},finish_reason:'stop'}]}})];assert.equal(await C.write(conf,'x'),'Bài hay');
  assert.equal(C.config({text:true,account,token}).on,true);assert.ok(C.writes({...conf,text:true})&&!C.writes(conf)); // viết bằng Cloudflare thì ảnh cũng Cloudflare
  execFileSync(process.execPath,[path.join(__dirname,'new-chat.test.cjs'),'cloud'],{stdio:'inherit'});
  console.log('cloud-image ok');
})().catch(e=>{console.error(e);process.exit(1);});
