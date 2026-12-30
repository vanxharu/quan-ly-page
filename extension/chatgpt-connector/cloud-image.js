// Tạo ảnh và viết bài miễn phí bằng Cloudflare Workers AI (tài khoản Cloudflare của người dùng). Android: mobile/lib/cloudimage.dart, giữ giống nhau.
// Viết bài: Gemma, lỗi thì Llama. Ảnh: gửi thẳng cả bài viết kèm yêu cầu cho model ảnh, không chữ; AI viết bài đặt tiêu đề ngắn, app viết tiêu đề + số điện thoại lên ảnh để không sai dấu.
const CloudImage=(()=>{
  const P=typeof MetaAIProtocol!=='undefined'?MetaAIProtocol:require('./protocol.js');
  const WRITE_MODEL='@cf/google/gemma-4-26b-a4b-it',NO_WEB='\nBạn không truy cập được web: không nói đã đọc Reddit hay trang nào, không dẫn nguồn, không bịa số liệu; nếu có mục sources thì để danh sách rỗng.';
  const TEXT_MODEL='@cf/meta/llama-4-scout-17b-16e-instruct',W=1280,H=1024;
  // id, tên, ghi chú, rộng, cao, số bước (0 = mặc định). Giá 29/12/2026: developers.cloudflare.com/workers-ai/platform/pricing; 10.000 neuron miễn phí mỗi ngày, 0,011 USD / 1.000 neuron.
  const IMAGE_MODELS=[
    // Không đưa FLUX.2 Klein 4B vào lại: nhận cả bài thì nó chép bài lên ảnh thành chữ rối (thử 29/12/2026).
    ['@cf/black-forest-labs/flux-2-klein-9b', 'FLUX.2 Klein 9B', 'Vẽ đẹp, đọc được cả bài tiếng Việt · miễn phí khoảng 6 ảnh/ngày · mua thêm khoảng 400đ/ảnh', 1280, 1024, 0],
    ['@cf/leonardo/phoenix-1.0', 'Leonardo Phoenix', 'Bám sát mô tả · miễn phí khoảng 4 ảnh/ngày · mua thêm khoảng 700đ/ảnh', 1024, 832, 25],
    ['@cf/leonardo/lucid-origin', 'Leonardo Lucid Origin', 'Hợp ảnh quảng cáo · miễn phí khoảng 3 ảnh/ngày · mua thêm khoảng 800đ/ảnh', 1024, 832, 25],
    ['@cf/black-forest-labs/flux-2-dev', 'FLUX.2 Dev', 'Nhiều chi tiết, vẽ lâu nhất · miễn phí khoảng 3 ảnh/ngày · mua thêm khoảng 900đ/ảnh', 1024, 832, 20],
    // Agnes AI (wiki.agnes-ai.com/en/docs/pricing): đang 0đ, giá niêm yết 0,010-0,018 USD/ảnh, có thể thu tiền bất cứ lúc nào.
    ['agnes-image-2.5-flash', 'Agnes Image 2.5 Flash', 'Bản mới nhất của Agnes AI · đang miễn phí (dùng thử) · cần mã API Agnes, lỗi thì tự vẽ bằng Cloudflare', 1280, 1024, 0],
    ['agnes-image-2.1-flash', 'Agnes Image 2.1 Flash', 'Bản trước, hợp ảnh nhiều chi tiết · đang miễn phí (dùng thử) · cần mã API Agnes, lỗi thì tự vẽ bằng Cloudflare', 1280, 1024, 0],
    ['agnes-image-2.0-flash', 'Agnes Image 2.0 Flash', 'Bản cũ, ảnh nhỏ hơn · đang miễn phí (dùng thử) · cần mã API Agnes, lỗi thì tự vẽ bằng Cloudflare', 1280, 1024, 0],
    // ModelScope của Alibaba: 200 xu tặng mỗi ngày, 1 xu một ảnh (free-llm.com/provider/modelscope, 29/12/2026).
    ['Qwen/Qwen-Image-2512', 'Qwen Image 2512', 'Của Alibaba · miễn phí khoảng 200 ảnh/ngày · cần mã API ModelScope, lỗi thì tự vẽ bằng Cloudflare', 1472, 1104, 0],
    ['Qwen/Qwen-Image-2.1-Turbo', 'Qwen Image 2.1 Turbo', 'Bản mới hơn của Alibaba, có thể chưa mở qua API · miễn phí khoảng 200 ảnh/ngày · cần mã API ModelScope, lỗi thì tự vẽ bằng Cloudflare', 1472, 1104, 0],
    ['Tongyi-MAI/Z-Image', 'Z-Image', 'Của Alibaba, nhẹ hơn Qwen · miễn phí khoảng 200 ảnh/ngày · cần mã API ModelScope, lỗi thì tự vẽ bằng Cloudflare', 1280, 1024, 0],
    // Model hãng khác qua Cloudflare (developers.cloudflare.com/ai/models): trừ tiền nạp trước. Giá GPT và Nano Banana tính theo token nên chỉ là ước tính.
    ['meta/muse-image-2.0', 'Meta Muse Image 2', 'Rẻ nhất trong nhóm trả phí · trả phí khoảng 270đ/ảnh · cần nạp tiền vào Cloudflare trước', 1280, 1024, 0],
    // 1136x912 vừa dưới 1024x1024 điểm ảnh để Seedream tính giá mức 1K (0,016 USD), không phải 2K (0,028 USD).
    ['bytedance/seedream-5.5', 'Seedream 5.5', 'Của ByteDance (TikTok) · trả phí khoảng 420đ/ảnh · cần nạp tiền vào Cloudflare trước', 1136, 912, 0],
    ['klingai/kling-v4-image', 'Kling Image 4.0', 'Của Kuaishou, ảnh 2K · trả phí khoảng 1.650đ/ảnh · cần nạp tiền vào Cloudflare trước', 1280, 1024, 0],
    ['google/nano-banana-3', 'Google Nano Banana 3', 'AI tự viết chữ lên ảnh · trả phí khoảng 1.000đ/ảnh (ước tính) · cần nạp tiền vào Cloudflare trước', 1280, 1024, 0],
    ['openai/gpt-image-2.6-flare', 'GPT Image 2.6 Flare', 'AI tự viết chữ lên ảnh như ChatGPT · trả phí khoảng 1.100đ/ảnh (ước tính) · cần nạp tiền vào Cloudflare trước', 1280, 1024, 0],
    ['openai/gpt-image-2.6-sunburst', 'GPT Image 2.6 Sunburst', 'Bản GPT mạnh nhất, chất lượng cao · trả phí khoảng 1.300đ/ảnh (ước tính) · cần nạp tiền vào Cloudflare trước', 1280, 1024, 0],
  ];
  const imageModel=id=>IMAGE_MODELS.find(m=>m[0]===id)||IMAGE_MODELS[0];
  const DIRECT='\nChữ tiếng Việt trên ảnh phải đúng dấu.';
  // Viết yêu cầu theo hướng nên vẽ gì: thử 30/12/2026, dặn "không có bóng đèn, bong bóng chat" thì model vẽ đúng những thứ đó.
  const WHOLE_RULES='Yêu cầu:\n- Ý tưởng là một phép ẩn dụ bất ngờ: đồ vật quen thuộc ở tỉ lệ hoặc tình huống khác thường, nhìn vào hiểu ngay ý chính của bài.\n- Đúng cảm xúc của bài. Nếu cần có người thì đó là nhân vật hoạt hình 3D đang ở trong tình huống ẩn dụ ấy.\n- Bố cục: một phần ba phía trên khung là nền trơn một màu, để trống hoàn toàn. Toàn bộ hình khối và nhân vật nằm gọn trong hai phần ba phía dưới, cụm chính thật nổi bật và lệch phải.\n- Bảng màu tươi, tương phản mạnh, ánh sáng studio, chất liệu 3D tinh xảo như quảng cáo đoạt giải.\n- Ảnh thuần hình phủ kín khung, hoàn toàn không có chữ và số.',WHOLE_STYLE='\n- Phong cách theo lời dặn sau, bỏ qua phần nói về chữ và số điện thoại: ';
  const wholePost=(text,imagePrompt,promo)=>'Thiết kế phần hình của một áp phích quảng cáo sáng tạo cho bài viết bên dưới. Đọc cả bài, nắm ý chính, rồi nghĩ ra một ý tưởng hình ảnh độc đáo chỉ hợp với riêng bài này.\n'+WHOLE_RULES+(imagePrompt&&imagePrompt!==P.IMAGE_PROMPT?WHOLE_STYLE+String(imagePrompt).slice(0,1500):'')+(promo?'\n- '+P.promoImage(promo):'')+'\n\nBài viết:\n'+String(text).slice(0,3000)+'\n\n'+P.SAFE_IMAGE;
  const TITLE_ASK='Đặt tiêu đề để in thật to lên ảnh quảng cáo của bài viết bên dưới.\n- Từ 3 đến 7 từ tiếng Việt đúng dấu, đọc lướt là hiểu ý chính.\n- Có sức gợi: chạm đúng nỗi lo của người đọc hoặc nói ngược điều họ đang nghĩ. Viết câu mới, không chép câu mở đầu.\n- Đặt 1 đến 3 từ quan trọng nhất giữa hai dấu sao, ví dụ: Khách quen *đi đâu* hết?\nChỉ trả về đúng một dòng tiêu đề.\n\nBài viết:\n';
  const NEGATIVE='text, letters, numbers, watermark, logo, blurry, low quality, deformed hands, extra fingers';
  const isAgnes=model=>model.startsWith('agnes-'),isModelScope=model=>/^(Qwen|Tongyi-MAI)\//.test(model);
  const ready=c=>c?.on===true&&!!c.account&&!!c.token,writes=c=>ready(c)&&c.text===true;
  function config(value,old){
    const on=value?.on===true||value?.text===true; // viết bài bằng Cloudflare thì ảnh cũng vẽ bằng Cloudflare
    const account=String(value?.account||'').trim(),token=String(value?.token||'').trim()||(account===old?.account?old?.token:'')||'';
    if(on&&!/^[a-f0-9]{32}$/i.test(account))throw Error('Account ID Cloudflare gồm 32 ký tự (chữ a-f và số). Kiểm tra lại.');
    if(on&&!/^[\w-]{20,200}$/.test(token))throw Error('Chưa có mã API Cloudflare, hoặc mã dán bị thừa/thiếu ký tự.');
    const agnes=String(value?.agnes||'').trim()||old?.agnes||'',model=imageModel(value?.model)[0];
    if(on&&isAgnes(model)&&!/^[\x21-\x7e]{10,300}$/.test(agnes))throw Error('Model Agnes cần mã API Agnes. Dán mã, hoặc chọn model khác.');
    const modelscope=String(value?.modelscope||'').trim()||old?.modelscope||'';
    if(on&&isModelScope(model)&&!/^[\x21-\x7e]{10,300}$/.test(modelscope))throw Error('Model này cần mã API ModelScope. Dán mã, hoặc chọn model khác.');
    const kept=old?.synced&&account===old.account&&token===old.token&&agnes===(old.agnes||'')&&modelscope===(old.modelscope||''); // mã không đổi thì khỏi gửi lại cho app Android
    return {on,text:value?.text===true,account,token,model,agnes,modelscope,...(kept?{synced:old.synced}:{})};
  }
  function errorText(status,body){
    const e=body?.errors?.[0]||{},code=Number(e.code)||0;
    if(code===3036)return 'Cloudflare hết lượt miễn phí hôm nay. Có lượt mới lúc 7 giờ sáng (giờ Việt Nam).';
    if(status===402||[2021,2049,2052].includes(code))return 'Model này cần nạp tiền trước vào Cloudflare (trang AI Gateway, mục Credits). Nạp xong thử lại, hoặc chọn model miễn phí.';
    if(status===401||status===403&&code!==5035||[9109,10000,10001].includes(code))return 'Cloudflare không nhận mã API hoặc Account ID. Kiểm tra lại trong cài đặt (mã cần quyền Workers AI).';
    if(status===429)return 'Cloudflare đang quá tải, thử lại sau ít phút.';
    return 'Cloudflare báo lỗi: '+String(e.message||'HTTP '+status).slice(0,200);
  }
  // Mặc định 28 giây vì bộ nền bị Chrome dừng khi chờ quá 30 giây; viết bài chạy trong bảng Studio nên chờ lâu hơn được.
  // Nhật ký gửi / nhận, xem ở Cài đặt. Mã API nằm ở header nên không bao giờ được ghi. Android: mobile/lib/cflog.dart.
  // Che ảnh bằng replacer, không dùng RegExp: chuỗi ảnh vài MB làm RegExp tràn ngăn xếp (ảnh 2K của Agnes).
  const noImages=(_,x)=>typeof x==='string'&&(x.startsWith('data:image/')||x.length>=2000&&!/\s/.test(x.slice(0,200)))?`[ảnh ${Math.floor(x.length*3/4096)} KB]`:x;
  const logText=v=>{const t=(typeof v==='string'?noImages('',v):JSON.stringify(v,noImages,2)||'').replace(/\\n/g,'\n').replace(/\\"/g,'"');return t.length>12000?t.slice(0,12000)+'\n… (cắt bớt)':t;};
  const brief=v=>String(v?.messages?.at(-1)?.content||v?.input?.prompt||v?.prompt||v?.result?.response||v?.result?.choices?.[0]?.message?.content||v?.errors?.[0]?.message||v?.error?.message||(v?.result?.image||v?.data?.[0]?'Ảnh':'')||(typeof v==='string'?v:'')).replace(/\s+/g,' ').trim().slice(0,160);
  // Ghi ngay khi gửi (ok = null: đang chờ) để bảng Studio hiện trực tiếp, có kết quả thì ghi đè đúng dòng đó.
  async function addLog(step,model,body){
    const at=Date.now(),id=at+'-'+Math.random(),put=async row=>{try{const old=(await chrome.storage.local.get('cloudLogV1')).cloudLogV1||[];await chrome.storage.local.set({cloudLogV1:row.ok===null?[row,...old].slice(0,20):old.map(x=>x.id===id?row:x)});}catch{/* ghi nhật ký hỏng thì việc viết bài, vẽ ảnh vẫn chạy */}};
    const sent=typeof body!=='string'?Object.fromEntries(body):body.startsWith('{')?JSON.parse(body):body,row={id,at,step,model:model||sent.model,sent:logText(sent),sentBrief:brief(sent),ok:null};
    await put(row);return (got,ok=false)=>{let text,short;try{text=logText(got);short=brief(got);}catch(e){text=short='Không ghi được nội dung: '+e.message;}return put({...row,ok,ms:Date.now()-at,got:text,gotBrief:short});};
  }
  async function run(c,model,init,ms=28000,step=''){
    for(let attempt=0;;attempt++){
      const request=init(),done=await addLog((c.job||'')+step+(attempt?` (thử lại lần ${attempt})`:''),model,request.body);let r;
      try{r=await fetch(`https://api.cloudflare.com/client/v4/accounts/${c.account}/ai/run${model&&'/'+model}`,{method:'POST',...request,headers:{Authorization:'Bearer '+c.token,...request.headers},signal:AbortSignal.timeout(ms)});}
      catch(e){const why=e?.name==='TimeoutError'?`Cloudflare quá ${ms/1000} giây không trả lời, thử lại.`:'Không kết nối được Cloudflare. Kiểm tra mạng rồi thử lại.';await done(why);throw Error(why);}
      if(r.ok&&/^image\//.test(r.headers?.get('content-type')||'')){const bytes=new Uint8Array(await r.arrayBuffer());await done(`Ảnh ${Math.floor(bytes.length/1024)} KB`,true);return {bytes};} // Phoenix trả thẳng tệp ảnh
      const body=await r.json().catch(()=>null),ok=r.ok&&body?.success!==false;
      await done(ok?body:`HTTP ${r.status} ${brief(body)}\n${JSON.stringify(body,null,2)}`,ok);
      if(ok)return body?.result??body;
      if(r.status===429&&Number(body?.errors?.[0]?.code)!==3036&&attempt<2){await new Promise(ok=>setTimeout(ok,2000*(attempt+1)));continue;}
      throw Error(errorText(r.status,body));
    }
  }
  async function chat(c,model,body,ms,step){
    const j=await run(c,model,()=>({headers:{'Content-Type':'application/json'},body:JSON.stringify(body)}),ms,step),choice=j?.choices?.[0];
    const text=String(j?.response??choice?.message?.content??'').replace(/<think>[\s\S]*?<\/think>/g,'').trim();
    if(!text||choice?.finish_reason==='length')throw Error('Cloudflare chưa viết xong, thử lại.');
    return text;
  }
  async function ask(c,messages,tokens,ms,step){
    try{return await chat(c,WRITE_MODEL,{messages,max_completion_tokens:tokens,temperature:.8,chat_template_kwargs:{enable_thinking:false}},ms,step);}
    catch(e){if(/hết lượt|không nhận mã/.test(e.message))throw e;return chat(c,TEXT_MODEL,{messages,max_tokens:tokens,temperature:.8},ms,step+' (model dự phòng)');}
  }
  const write=(c,prompt)=>ask(c,[{role:'user',content:prompt+NO_WEB}],4096,90000,'Viết bài');
  // Dòng đầu có chữ của bài, bỏ Markdown, hashtag và biểu tượng; dài quá thì cắt ở ranh giới từ. Chỉ dùng khi AI không đặt được tiêu đề.
  function headline(text){
    for(const line of String(text||'').split('\n')){
      const t=line.replace(/#[\p{L}\p{N}_]+/gu,'').replace(/[\p{Extended_Pictographic}\u{1F3FB}-\u{1F3FF}\u{1F1E6}-\u{1F1FF}\u200D\uFE0F*_#`]/gu,'').replace(/\s+/g,' ').trim();
      if(!/\p{L}/u.test(t))continue;
      if(t.length<=60)return t;
      const first=t.match(/^.{12,60}?[.!?…,:](?=\s)/u);if(first)return first[0].replace(/[,:]$/,'');
      return t.slice(0,60).replace(/\s+\S*$/,'')+'…';
    }
    return '';
  }
  // Dòng tiêu đề AI trả về; '' là không dùng được (dài quá, không có chữ).
  function titleOf(answer){
    const t=(String(answer).split('\n').find(l=>/\p{L}/u.test(l))||'').trim().replace(/^\*\*(.*)\*\*$/,'$1').replace(/^\s*(tiêu đề|headline)\s*:\s*/iu,'').replace(/["“”#_`]|\p{Extended_Pictographic}/gu,'').replace(/\*+/g,'*').replace(/\s+/g,' ').trim();
    const plain=t.replace(/\*/g,'');return plain.length>60?'':t.split('*').length%2?t:plain; // dấu sao lẻ thì bỏ hết
  }
  const makeTitle=(c,text)=>ask(c,[{role:'user',content:TITLE_ASK+String(text).slice(0,3000)+'\n\n'+P.SAFE_POST}],200,14000,'Đặt tiêu đề trên ảnh').then(titleOf).catch(()=>'').then(t=>t||headline(text));
  const phone=prompt=>(String(prompt||'').match(/(?<!\d)0\d{9}(?!\d)/)||[''])[0];
  // Chữ của tiêu đề kèm cờ nhấn mạnh (nằm giữa hai dấu sao); cụm nhấn mạnh đi liền một khối cùng dấu câu, dài quá thì thôi nhấn.
  const titleWords=title=>title.replace(/\*([^*]+)\*([.,!?…:;]+)/g,'*$1$2*').split('*').flatMap((part,i)=>{const hot=i%2===1&&part.length<=22;return (hot?[part.trim()]:part.split(' ')).filter(Boolean).map(text=>({text,hot}));});
  function wrap(words,space,max){const lines=[];let x=0;for(const w of words){if(!lines.length||x+w.width>max){lines.push([]);x=0;}lines.at(-1).push({...w,x});x+=w.width+space;}return lines;}
  // Tiêu đề to phía trên, nền lấy đúng màu của ảnh nên chữ liền với hình; từ quan trọng có khối màu; số điện thoại là một nhãn nhỏ góc dưới.
  function caption(ctx,title,tel){
    const pad=64,font=size=>`800 ${size}px "Segoe UI",Arial,sans-serif`;ctx.textBaseline='middle';
    if(title){
      let size=104,lines,space;
      for(;;size-=8){ctx.font=font(size);space=ctx.measureText(' ').width;lines=wrap(titleWords(title).map(w=>({...w,width:ctx.measureText(w.text).width})),space,W-pad*2);if(lines.length<=2&&lines.flat().every(w=>w.width<=W-pad*2)||size<=56)break;}
      const step=size*1.3,end=Math.round(pad+lines.length*step),px=ctx.getImageData(0,0,W,end).data,sum=[0,0,0];let n=0;
      for(let i=0;i<px.length;i+=4*97){for(const k of [0,1,2])sum[k]+=px[i+k];n++;}
      const [r,g,b]=sum.map(v=>Math.round(v/n)),light=r*.3+g*.59+b*.11>140,yellow=r>190&&g>150&&b<130,shade=ctx.createLinearGradient(0,0,0,end+70);
      shade.addColorStop(0,`rgba(${r},${g},${b},.75)`);shade.addColorStop(.65,`rgba(${r},${g},${b},.6)`);shade.addColorStop(1,`rgba(${r},${g},${b},0)`);ctx.fillStyle=shade;ctx.fillRect(0,0,W,end+70);
      const at=i=>pad*.75+step*i+step/2;
      ctx.fillStyle=yellow?'#d81e3a':'#ffd23f';lines.forEach((l,i)=>l.forEach(w=>{if(w.hot)ctx.fillRect(w.x+pad-size*.12,at(i)-size*.58,w.width+size*.24,size*1.16);}));
      lines.forEach((l,i)=>l.forEach(w=>{ctx.fillStyle=w.hot?(yellow?'#fff':'#0b1530'):light?'#0b1530':'#fff';ctx.fillText(w.text,w.x+pad,at(i));}));
    }
    if(tel){ctx.font=font(40);const t='☎ '+tel,w=ctx.measureText(t).width;ctx.fillStyle='#0b1530';ctx.fillRect(pad,H-pad-72,w+56,72);ctx.fillStyle='#fff';ctx.fillText(t,pad+28,H-pad-35);}
  }
  async function render(bytes,title,tel){
    const bitmap=await createImageBitmap(new Blob([bytes])),canvas=new OffscreenCanvas(W,H),ctx=canvas.getContext('2d');
    const k=Math.max(W/bitmap.width,H/bitmap.height),w=bitmap.width*k,h=bitmap.height*k;ctx.drawImage(bitmap,(W-w)/2,(H-h)/2,w,h);bitmap.close(); // khác tỉ lệ thì cắt bớt mép, không kéo méo
    caption(ctx,title,tel);
    for(const quality of [.92,.86,.8,.72,.6,.45]){
      const out=new Uint8Array(await (await canvas.convertToBlob({type:'image/jpeg',quality})).arrayBuffer());
      if(out.length>440000)continue; // web chỉ nhận ảnh tới 600.000 ký tự base64
      let s='';for(let i=0;i<out.length;i+=32768)s+=String.fromCharCode(...out.subarray(i,i+32768));
      return 'data:image/jpeg;base64,'+btoa(s);
    }
    throw Error('Ảnh Cloudflare quá lớn để lưu, thử tạo lại.');
  }
  async function bytesOf(image,job=''){
    if(!/^https:/.test(image))return Uint8Array.from(atob(image.replace(/^data:[^,]*,/,'')),x=>x.charCodeAt(0));
    const done=await addLog(job+'Tải ảnh về',new URL(image).hostname,image);
    try{const r=await fetch(image,{signal:AbortSignal.timeout(25000)});if(!r.ok)throw Error();const bytes=new Uint8Array(await r.arrayBuffer());await done(`Ảnh ${Math.floor(bytes.length/1024)} KB`,true);return bytes;}
    catch{await done('Không tải được ảnh.');throw Error('Ảnh đã vẽ xong nhưng không tải về được từ '+new URL(image).hostname+'. Chụp dòng này gửi người làm app.');}
  }
  // Agnes gọi thẳng máy chủ của hãng bằng mã riêng; gửi cả bài viết kèm yêu cầu.
  async function agnes(c,model,prompt,ms){
    const body=JSON.stringify({model,prompt,...(model.includes('-2.0-')?{size:'1024x768'}:{size:'2K',ratio:'4:3'}),return_base64:true}),done=await addLog((c.job||'')+'Vẽ ảnh bằng Agnes',model,body);let r,j;
    try{r=await fetch('https://apihub.agnes-ai.com/v1/images/generations',{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+c.agnes},body,signal:AbortSignal.timeout(ms)});j=await r.json().catch(()=>null);}
    catch(e){await done(e?.name==='TimeoutError'?`Agnes quá ${ms/1000} giây không trả lời.`:'Không kết nối được Agnes.');throw e;}
    const image=j?.data?.[0]?.b64_json||j?.data?.[0]?.url,ok=r.ok&&!!image;
    await done(ok?j:`HTTP ${r.status} ${brief(j)}\n${JSON.stringify(j,null,2)}`,ok);
    if(r.status===401)throw Object.assign(Error('Agnes không nhận mã API. Kiểm tra lại mã Agnes trong cài đặt.'),{badKey:true});
    if(!ok)throw Error('Agnes lỗi HTTP '+r.status);
    return image;
  }
  // ModelScope: gửi yêu cầu, nhận mã việc rồi hỏi lại mỗi 3 giây tới khi có ảnh. Mã tạo ở trang quốc tế (.ai) hay trang Trung Quốc (.cn) đều thử.
  async function modelscope(c,model,prompt,width,height,ms){
    const body=JSON.stringify({model,prompt,size:`${width}x${height}`}),end=Date.now()+ms,done=await addLog((c.job||'')+'Vẽ ảnh bằng ModelScope',model,body);let host,r,j;
    const call=async(path,init)=>{r=await fetch(`https://api-inference.modelscope.${host}/v1/${path}`,{...init,headers:{'Content-Type':'application/json',Authorization:'Bearer '+c.modelscope,...init.headers},signal:AbortSignal.timeout(Math.max(1000,end-Date.now()))});j=await r.json().catch(()=>null);};
    try{
      for(host of ['ai','cn']){await call('images/generations',{method:'POST',body,headers:{'X-ModelScope-Async-Mode':'true'}});if(r.status!==401)break;}
      const id=r.ok&&j?.task_id;
      while(id&&!['SUCCEED','FAILED'].includes(j?.task_status)&&Date.now()+3000<end){await new Promise(ok=>setTimeout(ok,3000));await call('tasks/'+encodeURIComponent(id),{headers:{'X-ModelScope-Task-Type':'image_generation'}});}
    }catch(e){await done(e?.name==='TimeoutError'?`ModelScope quá ${ms/1000} giây chưa vẽ xong.`:'Không kết nối được ModelScope.');throw e;}
    const image=j?.task_status==='SUCCEED'&&j.output_images?.[0],why=j?.errors?.message||j?.error?.message||j?.message||'';
    await done(image?j:`HTTP ${r.status} ${String(why).slice(0,200)}\n${JSON.stringify(j,null,2)}`,!!image);
    if(r.status===401)throw Object.assign(Error('ModelScope không nhận mã API. Kiểm tra lại mã và việc liên kết tài khoản Alibaba Cloud.'+(why?' ModelScope báo: '+String(why).slice(0,200):'')),{badKey:true});
    if(!image)throw Error('ModelScope không vẽ được ảnh.');
    return image.replace(/^http:/,'https:');
  }
  // GPT và Nano Banana viết đúng chữ tiếng Việt nên nhận nguyên prompt ảnh như ChatGPT; model khác vẽ không chữ, app viết chữ lên.
  function partner(model,prompt,width,height){
    const input=model.startsWith('bytedance/')?{prompt,size:`${width}x${height}`,output_format:'jpeg',background:'opaque',watermark:false}:model.startsWith('klingai/')?{prompt,aspect_ratio:'4:3',resolution:'2k',n:1}:model.startsWith('google/')?{prompt,aspect_ratio:'5:4',resolution:'1K',output_format:'jpg'}:{prompt,size:`${width}x${height}`,output_format:'jpeg',...(model.startsWith('openai/')?{quality:model.endsWith('sunburst')?'high':'medium'}:{n:1})};
    return {headers:{'Content-Type':'application/json'},body:JSON.stringify({model,input})};
  }
  async function make(c,text,imagePrompt,ms,promo){
    let [model,,,width,height,steps]=imageModel(c.model);const own=isAgnes(model)?'Agnes':isModelScope(model)?'ModelScope':'',paid=!own&&!model.startsWith('@cf/'),direct=/^(openai|google)\//.test(model);
    const prompt=direct?P.imagePrompt({text:String(text)},{imagePrompt,promo})+DIRECT:wholePost(text,imagePrompt,promo);
    const title=direct?'':promo?P.promoTitle(promo):makeTitle(c,text); // chạy song song với lúc vẽ
    if(own){
      // Hết lượt, nghẽn hay mất mạng: vẽ bằng model Cloudflare đầu danh sách. Mã sai thì báo để sửa.
      let image;try{const wait=ms?180000:28000;image=await (own==='Agnes'?agnes(c,model,prompt,wait):modelscope(c,model,prompt,width,height,wait));return await render(await bytesOf(image,c.job),await title,phone(imagePrompt));}
      catch(e){if(e.badKey)throw e;if(image)await (await addLog((c.job||'')+`Mở ảnh ${own} trả về`,model,image))('Không mở được ảnh: '+(e.message||e));}
      [model,,,width,height,steps]=IMAGE_MODELS[0];
    }
    const drawn=await run(c,paid?'':model,()=>{
      if(paid)return partner(model,prompt,width,height);
      if(model.startsWith('@cf/leonardo/'))return {headers:{'Content-Type':'application/json'},body:JSON.stringify({prompt,width,height,num_steps:steps,...(model.includes('phoenix')&&{negative_prompt:NEGATIVE})})};
      const f=new FormData();f.append('prompt',prompt);f.append('width',String(width));f.append('height',String(height));if(steps)f.append('steps',String(steps));return {body:f};
    },ms&&paid?180000:ms,own?own+' lỗi, vẽ bằng Cloudflare':'Vẽ ảnh');
    const image=drawn?.image||drawn?.images?.[0]; // Seedream chỉ trả về danh sách images
    if(!drawn?.bytes&&(typeof image!=='string'||!image))throw Error('Cloudflare không trả về ảnh, thử lại.');
    return render(drawn.bytes||await bytesOf(image,c.job),await title,direct?'':phone(imagePrompt));
  }
  return {isAgnes,isModelScope,ready,writes,config,make,write,errorText,headline,titleOf,titleWords,phone,wrap,wholePost,WHOLE_RULES,WHOLE_STYLE,TITLE_ASK,NO_WEB,TEXT_MODEL,IMAGE_MODELS,NEGATIVE,DIRECT,WRITE_MODEL};
})();
if(typeof module!=='undefined')module.exports=CloudImage;
