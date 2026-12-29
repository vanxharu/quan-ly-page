// ChatGPT free đầy ngữ cảnh sau ~5 bài: mỗi bài mở chat mới; gặp "Context window full" thì bấm New chat của hộp thoại rồi gửi lại đúng bước đó.
// Chạy với tham số "cloud" (từ cloud-image.test.cjs): ảnh lấy từ Cloudflare, ChatGPT chỉ nhận lệnh viết bài.
const cloud=process.argv[2]==='cloud';
const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm'),assert=require('node:assert/strict');
const {parseHTML}=require('linkedom');
const base=path.join(__dirname,'../chatgpt-connector'),P=require(path.join(base,'protocol.js'));
const {window,document}=parseHTML('<html><body><main id="output"></main><div id="prompt-textarea" contenteditable="true"></div><button data-testid="send-button" aria-label="Send prompt"></button><a data-testid="create-new-chat-button" aria-label="New chat"></a></body></html>');
const editor=document.getElementById('prompt-textarea'),send=document.querySelector('button'),newChat=document.querySelector('a'),output=document.getElementById('output');
editor.getClientRects=send.getClientRects=newChat.getClientRects=()=>[1];editor.focus=()=>{};
document.execCommand=(_,__,text)=>{editor.textContent=text;};
let stored,listener,clock=1000,resolveDone,turn=0,fullShown=false;
let ignoredClick=false;
send.addEventListener('click',()=>send.click());
const done=new Promise(r=>{resolveDone=r;}),clicks=[];
const chrome={
  storage:{session:{get:async()=>({job:structuredClone(stored)}),set:async({job})=>{stored=structuredClone(job);}},local:{set:async v=>{if(['done','error'].includes(v.panelJob?.status))resolveDone();},get:async()=>({})}},
  tabs:{onRemoved:{addListener(){}}},
  runtime:{getURL:f=>'chrome-extension://studio-test/'+f,onMessage:{addListener(fn){listener=fn;}},sendMessage:m=>new Promise(r=>listener(m,{url:'https://chatgpt.com/',frameId:3},r))}
};
const bg=vm.createContext({chrome,URL,crypto:require('node:crypto').webcrypto,importScripts:(...files)=>files.forEach(f=>vm.runInContext(fs.readFileSync(path.join(base,f),'utf8'),bg))});
vm.runInContext(fs.readFileSync(path.join(base,'background.js'),'utf8'),bg);
if(cloud)vm.runInContext("CloudImage.make=async(c,text)=>{if(!text.startsWith('Bài '))throw Error('sai bài');return 'data:image/jpeg;base64,YQ==';}",bg);
const items=['one','two','three'].map((key,i)=>({key,pageId:'p'+i,pageName:'Page '+i,brief:'x'}));
stored={id:'ai-new-chat',nonce:'nonce',status:'opening',mode:'panel',transport:'embedded',completedKeys:[],posts:[],input:{workflow:P.WORKFLOW,items,images:true,cloudImage:cloud}};
const clear=()=>{output.innerHTML='';editor.textContent='';};
newChat.click=()=>{clicks.push('new-chat');clear();};
send.click=()=>{
  const prompt=editor.textContent,key=stored.input.items[stored.currentIndex||0].key,image=prompt.includes('Hãy TẠO MỘT ẢNH');
  if(key==='three'&&!image&&!fullShown){ // ChatGPT chặn gửi, prompt vẫn nằm trong ô soạn.
    fullShown=true;clicks.push('context-full');
    const dialog=document.createElement('div'),text=document.createElement('p'),button=document.createElement('button');
    text.textContent='Context window full';button.textContent='New chat';button.getClientRects=()=>[1];
    button.click=()=>{clicks.push('dialog-new-chat');dialog.remove();clear();};
    dialog.append(text,button);document.body.append(dialog);return;
  }
  // Cú bấm đầu của bài two không ăn (trang chưa kịp nhận nút Gửi): prompt còn trong ô soạn, tiện ích phải tự bấm lại.
  if(key==='two'&&!image&&!ignoredClick){ignoredClick=true;return;}
  clicks.push((image?'image:':'text:')+key);editor.textContent='';
  const n=++turn,user=document.createElement('div'),assistant=document.createElement('div');
  user.setAttribute('data-content-search-unit-key','turn-'+n+':user');user.textContent=prompt;
  assistant.setAttribute('data-content-search-unit-key','turn-'+n+':assistant');output.append(user,assistant);
  if(image){const img=document.createElement('img');img.src='https://chatgpt.com/backend-api/estuary/content?id='+key;Object.defineProperties(img,{naturalWidth:{value:1080},naturalHeight:{value:1350}});assistant.append(img);}
  else{const body=document.createElement('div');body.className='markdown';body.textContent=JSON.stringify({posts:[{key,topicTitle:'Chủ đề '+key,text:'Bài '+key+'\n#ChuDe',sources:[{url:'https://www.reddit.com/r/marketing/comments/fx/'+key+'/'}]}]});assistant.append(body);}
};
let frameListener;
const parent={postMessage:m=>{if(m.type==='FRAME_READY')queueMicrotask(()=>frameListener({source:parent,origin:'null',data:{source:'META_STUDIO_PANEL',type:'FRAME_RUN',job:{id:stored.id,nonce:stored.nonce,status:'opening',input:{workflow:P.WORKFLOW,items:[items[0]],images:true,cloudImage:cloud},index:0,total:3}}}));}};
const ctx={window:{parent,addEventListener:(t,fn)=>{if(t==='message')frameListener=fn;}},document,location:{origin:'https://chatgpt.com',href:'https://chatgpt.com/?meta_studio_job='+stored.id,ancestorOrigins:['chrome-extension://studio-test'],pathname:'/c/test'},MetaAIProtocol:P,chrome,URL,Event:window.Event,InputEvent:window.Event,KeyboardEvent:window.Event,PointerEvent:window.Event,MouseEvent:window.Event,getComputedStyle:()=>({visibility:'visible'}),sessionStorage:{getItem(){},setItem(){}},Date:{now:()=>clock},setInterval(){},clearInterval(){},setTimeout(fn,ms){clock+=ms;if(clock>4e6)throw Error('flow did not finish');queueMicrotask(fn);}};
let source=fs.readFileSync(path.join(base,'chatgpt-agent.js'),'utf8');
const a=source.indexOf('  async function imageData('),b=source.indexOf('  async function run()',a);
source=source.slice(0,a)+"  async function imageData(){return 'data:image/jpeg;base64,YQ==';}\n"+source.slice(b);
vm.runInNewContext(source,ctx);
const timer=setTimeout(()=>{console.error('FAIL: not finished',clicks,stored.progress);process.exit(1);},15000);
done.then(()=>{clearTimeout(timer);
  assert.equal(stored.status,'done',stored.error);
  assert.deepEqual(clicks,['text:one','image:one','new-chat','text:two','image:two','new-chat','context-full','dialog-new-chat','text:three','image:three'].filter(c=>!cloud||!c.startsWith('image:')));
  assert.ok(stored.posts.every(p=>p.imageData));
  assert.equal(stored.completedKeys.length,3);
  console.log('PASS: new chat before each next post; Context window full -> dialog New chat -> same step resent once; 3/3 posts saved.');
}).catch(e=>{clearTimeout(timer);console.error(e);process.exit(1);});
