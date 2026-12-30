(() => {
  const $=id=>document.getElementById(id),panelId=crypto.randomUUID(),P=MetaAIProtocol,UI_VERSION='2.6.2';
  // Nhãn hiện bản tiện ích thật (manifest); UI_VERSION chỉ là mã khớp nội bộ giữa các phần, không đổi theo bản phát hành.
  const SHOWN_VERSION=chrome.runtime.getManifest?.().version||UI_VERSION;$('appVersion').textContent='v'+SHOWN_VERSION;
  $('postPrompt').textContent=P.POST_PROMPT;$('imagePrompt').textContent=P.IMAGE_PROMPT;
  let settingsKey='',updating=false,state={},catalogStamp=0,choices={},loadTimer,view='compose',transport='embedded',frameReady=false,frameLoaded=false,frameDelivered=false,pendingRun=null,frameTimer,runAckTimer,frameAck=false,frameClaimed=false,lastFrameInfo=null,versionMismatch=false,frameNavigationReady=false,bufferedReady=null,frameJobId='';
  const node=(tag,props={},...children)=>{const el=document.createElement(tag);Object.assign(el,props);el.append(...children.filter(x=>x!=null));return el;};
  const call=async(type,extra={})=>{const r=await chrome.runtime.sendMessage({type,...extra});if(!r?.ok)throw Error(r?.error||'Tiện ích chưa sẵn sàng.');return r;};
  const generating=()=>['opening','running'].includes(state.panelJob?.status)||state.externalRunning;
  const busy=()=>updating||generating();
  const ready=()=>state.panelJob?.posts?.filter(p=>!p.transferredAt&&(state.panelJob.completedKeys?.includes(p.key)||!['opening','running'].includes(state.panelJob.status)&&p.text?.trim()))||[];
  const count=()=>Math.max(1,Math.trunc(Number($('count').value))||1);
  const selected=()=>(state.pageCatalog?.pages||[]).filter(p=>choices[p.id]?.checked);
  const normalized=value=>String(value||'').normalize('NFD').replace(/[\u0300-\u036f]/g,'').replace(/[đĐ]/g,'d').toLowerCase();
  function notice(text,error=false){$('notice').hidden=!text;$('notice').textContent=text||'';$('notice').className=error?'error':'';}
  function avatar(page,small=false){const el=node('span',{className:'avatar'+(small?' small':''),textContent:(page.name||'Page').split(/\s+/).filter(Boolean).slice(0,2).map(w=>w[0]).join('').toUpperCase()});if(page.avatar){const img=node('img',{src:page.avatar,alt:'',loading:'lazy',referrerPolicy:'no-referrer',onerror:()=>img.remove()});el.append(img);}return el;}
  function applyTheme(){const theme=state.studioTheme||state.pageCatalog?.theme||'light';document.documentElement.dataset.theme=theme;if(frameReady&&frameLoaded)$('gptFrame').contentWindow.postMessage({source:'META_STUDIO_PANEL',type:'FRAME_THEME',theme},'https://chatgpt.com');$('themeToggle').textContent=theme==='dark'?'☼':'☾';$('themeToggle').title=theme==='dark'?'Chuyển sang sáng, đồng bộ với web':'Chuyển sang tối, đồng bộ với web';}
  function footer(){try{drawGaps();}catch{}$('updateExtension').disabled=!!busy();$('updateExtension').textContent=updating?'Đang cập nhật…':'Cập nhật';const n=ready().length,active=busy();$('generate').hidden=view!=='compose'||!!n;$('generate').disabled=!!active||!!n||versionMismatch;$('generate').textContent=updating?'Đang cập nhật…':active?'Đang tạo…':`✦ Tạo${selected().length?' '+selected().length*count():''} ${$('images').checked?'bài & ảnh':'bài viết'}`;$('transfer').hidden=view==='compose'&&!n;$('transfer').disabled=updating||!n||!!state.pendingTransfer;$('transfer').textContent=state.pendingTransfer?'Đang chờ web xác nhận…':n?`Đưa ${n} bản nháp sang web ↗`:'Chưa có bài sẵn sàng';$('cancel').hidden=!generating();$('transferHint').textContent=n?'Giữ đúng Page · Chuyển vào danh sách chờ duyệt':active?((state.panelJob?.transport||transport)==='embedded'?'Giữ bảng mở khi GPT đang tạo · Nháp tự lưu':'Đang xử lý · Không giới hạn thời gian chờ'):'Tạo từng bài + ảnh · Lưu trước khi tạo tiếp';}
  function scope(){$('historyHint').textContent='Ghi nhớ tối đa 8 bài gần đây mỗi Page · Từng bài và ảnh được lưu trước khi tạo tiếp.';$('selectedCount').textContent=`${selected().length} Page đã chọn`;$('scope').textContent=`${selected().length} Page × ${count()} bài = ${selected().length*count()} bài riêng. Tạo lần lượt từng bài và ảnh; tự lưu sau mỗi bài.`;footer();}
  // Page đang chọn trên app/website → tự tick đúng các Page đó ở Studio mỗi khi lựa chọn trên app đổi (không đổi giữa lúc đang tạo bài).
  let appSelection='';
  function followAppSelection(){const pages=state.pageCatalog?.pages||[],sig=pages.filter(p=>p.selected).map(p=>p.id).join();if(!sig||sig===appSelection||busy())return;appSelection=sig;for(const p of pages)choices[p.id]={...(choices[p.id]||{index:0}),checked:p.selected};remember().catch(()=>{});}
  async function remember(){await chrome.storage.local.set({studioChoices:choices});scope();}
  function drawPages(){
    const pages=state.pageCatalog?.pages||[],search=normalized($('pageSearch').value);
    $('catalogHint').textContent=pages.length?'':'Mở website và đăng nhập Page để đồng bộ Page và avatar.';
    const visible=pages.filter(p=>normalized(p.name+' '+p.id).includes(search));
    $('pages').replaceChildren(...visible.map(page=>{
      const choice=choices[page.id]||(choices[page.id]={checked:page.selected});
      const card=node('div',{className:'page'+(choice.checked?' selected':'')});
      const check=node('input',{type:'checkbox',checked:choice.checked,disabled:!!busy(),onchange:e=>{choice.checked=e.target.checked;card.className='page'+(choice.checked?' selected':'');remember().catch(e=>notice(e.message,true));}});
      const info=node('span',{className:'page-info'},node('strong',{textContent:page.name,title:page.name}),node('span',{textContent:'Page · …'+page.id.slice(-6)}));
      card.append(node('label',{className:'page-label'},avatar(page),info,check));const recent=P.recentPosts([...(state.marketingHistoryV1?.[page.id]||[]),...(page.recentPosts||[])]);if(recent.length)card.append(node('p',{className:'previous-post',textContent:'Tránh lặp: '+(recent[0].topicTitle||recent[0].text.slice(0,85)),title:recent[0].text}));return card;
    }));if(!visible.length&&pages.length)$('pages').append(node('p',{className:'hint',textContent:'Không tìm thấy Page phù hợp.'}));scope();
  }
  function switchView(target){
    view=target;$('settingsView').hidden=target!=='settings';document.querySelector('footer').hidden=target==='settings';for(const button of document.querySelectorAll('[data-target]'))button.setAttribute('aria-selected',String(button.dataset.target===target));
    $('composeView').hidden=target!=='compose';$('draftsView').hidden=target!=='drafts';
    $('gptView').hidden=target!=='gpt'&&!frameLoaded;$('gptView').classList.toggle('offscreen',target!=='gpt'&&frameLoaded);$('gptView').setAttribute('aria-hidden',String(target!=='gpt'));$('gptFrame').tabIndex=target==='gpt'?0:-1;
    $('workspace').classList.toggle('chat-active',target==='gpt');progressVisibility();footer();
    if(target==='gpt'&&transport==='embedded'&&!frameLoaded)mountFrame().catch(e=>{notice(e.message,true);$('frameWarning').hidden=false;});
  }
  function postRun(){if(!frameReady||!pendingRun||frameDelivered)return;frameDelivered=true;frameAck=false;frameClaimed=false;$('gptFrame').contentWindow.postMessage({source:'META_STUDIO_PANEL',type:'FRAME_RUN',job:pendingRun},'https://chatgpt.com');clearTimeout(runAckTimer);runAckTimer=setTimeout(()=>{if(!frameAck)notice('Khung GPT đã mở nhưng chưa xác nhận nhận lệnh. Bấm Tải báo lỗi để kiểm tra; chưa gửi lại yêu cầu.',true);},10000);}
  async function mountFrame(runJob=null){
    await call('PANEL_PREPARE_EMBED');if(frameLoaded&&!runJob)return;
    pendingRun=runJob;frameJobId=runJob?.id||'';frameNavigationReady=false;bufferedReady=null;frameDelivered=false;frameReady=false;frameLoaded=true;$('frameDot').classList.remove('ready');$('frameWarning').hidden=true;$('frameCover').hidden=false;$('frameStatus').textContent='Đang kết nối GPT…';
    const home=new URL(P.gptHomeURL(runJob?.input?.settings?.gptHome||state.studioSettings?.gptHome));if(runJob)home.searchParams.set('meta_studio_job',runJob.id);$('gptFrame').src=home.href;
    clearTimeout(frameTimer);frameTimer=setTimeout(()=>{if(!frameReady){$('frameStatus').textContent='Khung GPT chưa phản hồi';$('frameWarning').hidden=false;$('frameCover').hidden=true;}},15000);switchView(view);
  }
  function acceptFrameReady(message){
    if(pendingRun&&message.loadKey&&message.loadKey!==pendingRun.id)return;
    if(!frameNavigationReady){if(pendingRun&&message.loadKey===pendingRun.id)bufferedReady=message;return;}
    frameReady=true;clearTimeout(frameTimer);$('frameStatus').textContent=frameClaimed?'Đang theo dõi lượt tạo':frameAck?'GPT đã nhận lệnh':'Đã kết nối GPT';$('frameDot').classList.add('ready');$('frameCover').hidden=true;$('frameWarning').hidden=true;applyTheme();postRun();
  }
  $('gptFrame').onload=()=>{if(!frameLoaded)return;frameNavigationReady=true;if(bufferedReady){const ready=bufferedReady;bufferedReady=null;acceptFrameReady(ready);}};
  window.addEventListener('message',event=>{
    const message=event.data;if(event.origin!=='https://chatgpt.com'||event.source!==$('gptFrame').contentWindow||message?.source!=='META_STUDIO_GPT_FRAME')return;
    if(message.type==='FRAME_DIAGNOSTIC'){lastFrameInfo=message;return;}
    if(message.type==='FRAME_RUN_ACK'&&(message.jobId===frameJobId||message.jobId===pendingRun?.id||message.jobId===state.panelJob?.id)){frameAck=true;clearTimeout(runAckTimer);pendingRun=null;$('frameStatus').textContent='GPT đã nhận lệnh';return;}
    if(message.type==='FRAME_CLAIMED'&&(message.jobId===frameJobId||message.jobId===state.panelJob?.id)){frameClaimed=true;$('frameStatus').textContent='Đang theo dõi lượt tạo';return;}
    if(message.type==='FRAME_ERROR'&&(message.jobId===frameJobId||message.jobId===state.panelJob?.id||message.jobId===pendingRun?.id)){notice(message.error||'Không giao được lệnh cho GPT.',true);if(P.isLimit(message.error))console.info('META_GPT_LIMIT');call('PANEL_FRAME_ERROR',{jobId:message.jobId,error:message.error}).then(load).catch(()=>{});return;}
    if(message.type!=='FRAME_READY')return;
    acceptFrameReady(message);
  });
  async function transfer(keys){try{notice('Đang chuyển bản nháp sang web…');await call('PANEL_TRANSFER',{keys});notice('Đã mở web. Bản nháp được giữ tại đây đến khi web xác nhận.');await load();}catch(e){notice(e.message,true);}}
  const imageLoads=new Map();
  const loadDraftImage=async(img,key)=>{try{const cacheKey=state.panelJob.id+':'+key;let pending=imageLoads.get(cacheKey);if(!pending){pending=call('PANEL_IMAGE',{key}).then(r=>r.imageData);imageLoads.set(cacheKey,pending);if(imageLoads.size>24)imageLoads.delete(imageLoads.keys().next().value);}const data=await pending;if(data&&img.isConnected)img.src=data;}catch{img.alt='Chưa tải được ảnh nháp';}};
  const imageObserver=typeof IntersectionObserver==='function'?new IntersectionObserver(entries=>{for(const entry of entries)if(entry.isIntersecting){imageObserver.unobserve(entry.target);loadDraftImage(entry.target,entry.target.dataset.postImageKey);}}):null;
  // Giữ lại thẻ bản nháp không đổi (ảnh đã tải, mục đang mở, vị trí cuộn) thay vì vẽ lại cả danh sách mỗi lần tiến độ cập nhật → hết giật ảnh.
  const draftCards=new Map();
  function drawResults(){
    if(document.activeElement?.matches('textarea[data-key]'))return;
    const job=state.panelJob,posts=job?.posts||[];$('navCount').textContent=String(posts.length);$('draftCount').textContent=posts.length?`${job.completedKeys?.length||0}/${job.input.items.length} bài đã hoàn tất · Giữ đúng Page`:'Bài và ảnh được lưu ngay trong tiện ích.';$('empty').hidden=!!posts.length;$('resetDrafts').hidden=!posts.length&&!job;
    const els=posts.map((post,index)=>{
      const complete=job.completedKeys?.includes(post.key),canTransfer=complete||!['opening','running'].includes(job.status)&&!!post.text?.trim(),page=state.pageCatalog?.pages.find(p=>p.id===post.pageId)||{name:post.pageName};
      const sig=JSON.stringify([job.id,index,complete,canTransfer,!!busy(),post.transferredAt||0,post.text,post.topicTitle,post.pageName,page.picture||page.avatar||'',!!(post.imageData||post.hasImage),(post.imageData||'').length,post.imageError||'',(post.sources||[]).length]);
      const old=draftCards.get(post.key);if(old?.sig===sig)return old.el;
      const card=node('article',{className:'draft'});card.append(node('div',{className:'draft-header'},avatar(page,true),node('div',{},node('h2',{textContent:post.pageName}),node('p',{textContent:post.topicTitle||'Bài '+(index+1)}))));
      card.append(node('span',{className:'pill',textContent:post.transferredAt?'Đã chuyển sang web':complete?'Đã lưu · Sẵn sàng chuyển':busy()?'Đang hoàn thiện bài & ảnh':'Bản nháp chưa đủ ảnh'}),node('p',{className:'draft-preview',textContent:post.text}));
      const refs=P.sources(post.sources);if(refs.length)card.append(node('details',{className:'source-links'},node('summary',{textContent:'Nguồn Reddit · '+refs.length}),...refs.map(ref=>node('a',{href:ref.url,target:'_blank',rel:'noopener noreferrer',textContent:ref.title||ref.url}))));
      if(post.imageData||post.hasImage){const img=node('img',{className:'draft-image',alt:'Ảnh bài '+(index+1)});if(post.imageData)img.src=post.imageData;else{img.dataset.postImageKey=post.key;if(imageObserver)imageObserver.observe(img);else loadDraftImage(img,post.key);}card.append(img);}
      const text=node('textarea',{value:post.text,rows:6,readOnly:!!busy(),onchange:async e=>{try{await call('PANEL_EDIT',{key:post.key,text:e.target.value});}catch(err){notice(err.message,true);}},onblur:()=>setTimeout(()=>load().catch(()=>{}),100)});text.dataset.key=post.key;text.setAttribute('aria-label','Sửa bài '+(index+1));
      card.append(node('details',{},node('summary',{textContent:busy()?'Xem nội dung đầy đủ':'Chỉnh sửa nội dung'}),text));
      if(post.imageError)card.append(node('p',{className:'hint',textContent:'Ảnh: '+post.imageError}));
      card.append(node('button',{className:'secondary',disabled:!canTransfer,textContent:post.transferredAt?'Mở lại trên web ↗':'Đưa bài này sang web ↗',onclick:()=>transfer([post.key])}));
      if(old?.el.isConnected)old.el.replaceWith(card);draftCards.set(post.key,{sig,el:card});return card;
    });
    for(const k of [...draftCards.keys()])if(!posts.some(p=>p.key===k))draftCards.delete(k);
    const box=$('results'),now=[...box.children];if(now.length!==els.length||els.some((el,i)=>now[i]!==el))box.replaceChildren(...els);
  }
  function progressVisibility(){const active=generating(),job=state.panelJob;$('progressBox').hidden=(!job&&!state.externalRunning)||(!active&&(job?.status==='done'||!['gpt','drafts'].includes(view)));}
  async function load(){
    state=await call('PANEL_STATUS');drawSettings();versionMismatch=state.version!==UI_VERSION;if(versionMismatch)notice('Bộ nền đang chạy bản '+(state.version||'không rõ')+'. Bấm Tải lại tiện ích tại chrome://extensions rồi mở bảng lại; F5 website không cập nhật bộ nền.',true);applyTheme();if(catalogStamp!==state.pageCatalog?.updatedAt){catalogStamp=state.pageCatalog?.updatedAt;}followAppSelection();drawPages();
    const job=state.panelJob,active=generating(),locked=busy();['gptHome','customPostPrompt','customImagePrompt','useReddit','saveSettings','resetSettings'].forEach(id=>$(id).disabled=!!locked);if(job?.transport==='embedded'&&job.status==='running'&&job.frameClaimed){frameAck=true;frameClaimed=true;clearTimeout(runAckTimer);if(pendingRun?.id===job.id)pendingRun=null;$('frameStatus').textContent='Đang theo dõi lượt tạo';}document.querySelectorAll('#pages input,#pages select').forEach(el=>el.disabled=!!locked);$('selectAll').disabled=$('clearSelection').disabled=!!locked;
    $('gptMode').disabled=!!locked;$('reloadFrame').disabled=!!locked;progressVisibility();$('progressBox').dataset.state=job?.status||'';
    $('progressTitle').textContent=active?'Đang tạo nội dung':job?.status==='error'?'Lượt tạo trước cần kiểm tra':'Bản nháp đã lưu';const total=job?.input.items.length||1,complete=job?.completedKeys?.length||0;$('progress').value=Math.round(100*complete/total);$('loading').hidden=!active;$('progressCount').textContent=`${complete}/${job?.input.items.length||0}`;
    const label=state.externalRunning?'Có lượt đang chạy từ web. Bấm Dừng để chuyển sang Studio AI.':job?.error||job?.progress||'';$('progressText').textContent=label;$('progressText').title=label;
    const currentMode=active&&job?.transport&&job.transport!=='cloud'?job.transport:transport;$('gptMode').value=currentMode;$('frameWrap').hidden=currentMode==='tab';$('tabModeHint').hidden=currentMode!=='tab';drawResults();footer();
  }
  function fillSettings(config){
    $('gptHome').value=config.gptHome;$('customPostPrompt').value=config.postPrompt;$('customImagePrompt').value=config.imagePrompt;$('useReddit').checked=config.reddit;
  }
  function drawSettings(){
    const config=P.settings(state.studioSettings),key=JSON.stringify(config);
    if(key!==settingsKey){settingsKey=key;fillSettings(config);}
    const reddit=config.reddit&&!state.cloudText;$('composeIntro').textContent=state.cloudText?'Chọn Page. Cloudflare viết bài mới theo prompt bạn đã lưu trong Cài đặt.':reddit?'Chọn Page. AI tìm ý tưởng marketing từ Reddit và viết bài mới cho bạn.':'Chọn Page. AI viết bài mới theo prompt bạn đã lưu trong Cài đặt.';$('workflowSteps').textContent=(reddit?'Reddit → ':'')+'bài mới → ảnh → bản nháp';
    $('postPrompt').textContent=config.postPrompt;$('imagePrompt').textContent=config.imagePrompt;
    const ratio=config.imagePrompt.match(/\b(\d{1,2})\s*[:/x×*]\s*(\d{1,2})\b/);
    $('imageFormat').textContent=ratio?ratio[1]+':'+ratio[2]+' · '+(Number(ratio[1])>Number(ratio[2])?'Ảnh ngang':Number(ratio[1])===Number(ratio[2])?'Ảnh vuông':'Ảnh dọc'):'Ảnh theo prompt';
  }
  async function saveSettings(reset=false){
    if(busy())return;
    try{const config=reset?P.settings():P.settings({gptHome:$('gptHome').value,postPrompt:$('customPostPrompt').value,imagePrompt:$('customImagePrompt').value,reddit:$('useReddit').checked});
      const previous=P.settings(state.studioSettings).gptHome;await call('PANEL_SAVE_SETTINGS',{settings:config});state.studioSettings=config;settingsKey='';drawSettings();
      if(previous!==config.gptHome){frameLoaded=false;frameReady=false;$('gptFrame').src='about:blank';}
      notice('Đã lưu trang GPT và prompt. Áp dụng từ lượt tạo tiếp theo.');
    }catch(error){notice(error.message,true);}
  }
  $('saveSettings').onclick=()=>saveSettings();$('resetSettings').onclick=()=>saveSettings(true);
  const providers={gpt:'ChatGPT',cf:'Cloudflare',agnes:'Agnes',ms:'ModelScope'},modelOf={cf:'cloudModel',agnes:'agnesModel',ms:'msModel'},painterOf=id=>CloudImage.isAgnes(id)?'agnes':CloudImage.isModelScope(id)?'ms':'cf',modelBox=id=>modelOf[painterOf(id)];let provider='gpt';
  for(const [id,name,note] of CloudImage.IMAGE_MODELS)$(modelBox(id)).add(new Option(name+' · '+note.split(' · ')[1],id));
  const modelNote=()=>{for(const box of Object.values(modelOf))$(box+'Note').textContent=CloudImage.IMAGE_MODELS.find(m=>m[0]===$(box).value)?.[2]+'.';};$('cloudModel').onchange=$('agnesModel').onchange=$('msModel').onchange=modelNote;
  // Mở tab chỉ để xem cài đặt của hãng đó; hãng đang dùng chọn ở hai ô phía trên.
  function showProvider(id){
    provider=id;for(const key in providers){$('provider-'+key).hidden=key!==id;$('tab-'+key).setAttribute('aria-selected',String(key===id));}
    const jobs=[$('writer').value===id&&'viết bài',$('painter').value===id&&'vẽ ảnh'].filter(Boolean);$('providerUse').textContent=jobs.length?`${providers[id]} đang được chọn để ${jobs.join(' và ')}.`:`Đang không dùng ${providers[id]}.`;$('providerUse').className=jobs.length?'hint on':'hint';
  }
  const fixPainter=()=>{const cf=$('writer').value==='cf';$('painter').options[0].disabled=cf;if(cf&&$('painter').value==='gpt')$('painter').value='cf';}; // Cloudflare viết thì ảnh không qua ChatGPT được
  for(const key in providers)$('tab-'+key).onclick=()=>showProvider(key);
  $('writer').onchange=()=>{fixPainter();showProvider($('writer').value);};$('painter').onchange=()=>showProvider($('painter').value);
  const drawSync=c=>{$('cloudSync').textContent=!c.hasToken?'':c.synced?'✓ Đã chuyển mã cho app Android.':'Chưa chuyển được mã cho app Android'+(c.syncError?': '+c.syncError:'')+'. App máy tính tự gửi lại.';};
  async function drawCloud(){const c=await call('PANEL_CLOUD_GET');const model=c.model||CloudImage.IMAGE_MODELS[0][0];$(modelBox(model)).value=model;$('writer').value=c.on&&c.text?'cf':'gpt';$('painter').value=!c.on?'gpt':painterOf(model);fixPainter();showProvider($('painter').value);modelNote();$('cloudAccount').value=c.account;$('cloudToken').value='';drawSync(c);$('agnesKey').value='';$('agnesKey').placeholder=c.hasAgnes?'Đã lưu. Để trống nếu không đổi':'Dán mã API Agnes';$('msKey').value='';$('msKey').placeholder=c.hasModelScope?'Đã lưu. Để trống nếu không đổi':'Dán mã API ModelScope';$('cloudToken').placeholder=c.hasToken?'Đã lưu. Để trống nếu không đổi':'Dán mã API Cloudflare';}
  $('cloudSave').onclick=async()=>{
    const say=(text,error=false)=>{$('cloudStatus').textContent=text;$('cloudStatus').className=error?'hint error':'hint';},text=$('writer').value==='cf',painter=$('painter').value,on=painter!=='gpt';$('cloudSave').disabled=true;$('cloudSample').hidden=true;startLive();
    try{await saveSettings();await call('PANEL_CLOUD_SAVE',{config:{on,text,model:$(modelOf[painter]||'cloudModel').value,account:$('cloudAccount').value,token:$('cloudToken').value,agnes:$('agnesKey').value,modelscope:$('msKey').value}});await drawCloud();
      if(!on)say('Đã lưu. ChatGPT viết bài và vẽ ảnh.');
      else{let wrote='';if(text){say('Đã lưu. Đang viết thử…');wrote='Câu viết thử: '+await CloudImage.write(await cloudConf(),'Viết đúng một câu tiếng Việt dưới 15 từ mời khách ghé quán cà phê sáng nay. Chỉ trả về câu đó.')+' ';}
        say(wrote+'Đang tạo ảnh thử, có thể mất tới 2 phút…');$('cloudSample').src=await CloudImage.make(await cloudConf(),'Quán vắng khách vào buổi chiều\nChủ quán ngồi nhìn ra cửa, chưa biết làm sao để khách quen quay lại.',P.settings(state.studioSettings).imagePrompt,90000);$('cloudSample').hidden=false;say(wrote+'Dùng được. Từ lượt tạo sau, app làm theo cài đặt này.');}
    }catch(error){if(/Agnes/.test(error.message))showProvider('agnes');else if(/ModelScope/.test(error.message))showProvider('ms');else if(/Cloudflare|Account ID/.test(error.message))showProvider('cf');say(error.message,true);}finally{$('cloudSave').disabled=false;}
  };
  drawCloud().catch(()=>{});
  const make=(tag,text='',cls='')=>{const x=document.createElement(tag);x.textContent=text;x.className=cls;return x;},cloudRows=async()=>(await chrome.storage.local.get('cloudLogV1')).cloudLogV1||[];
  // Khung trực tiếp: mọi lần gửi từ lúc bắt đầu lượt này, mới nhất ở trên; dòng đang chờ đếm giây.
  let liveSince=0,liveTimer;
  const startLive=()=>{liveSince=Date.now();drawLive();};
  async function drawLive(){
    clearTimeout(liveTimer);const rows=liveSince?(await cloudRows()).filter(r=>r.at>=liveSince):[];$('cloudLive').hidden=!rows.length;if(!rows.length)return;
    const head=make('div','','selection-row'),hide=make('button','Đóng','text-btn'),log=make('button','Xem đầy đủ','text-btn'),actions=make('div');
    hide.onclick=()=>{liveSince=0;drawLive();};log.onclick=()=>{switchView('settings');$('cloudLogBox').open=true;$('cloudLogBox').scrollIntoView();};actions.append(log,hide);head.append(make('strong','App đang làm gì với AI'),actions);
    $('cloudLive').replaceChildren(head,...rows.map(r=>{
      const wait=r.ok===null,sec=((wait?Date.now()-r.at:r.ms)/1000).toFixed(wait?0:1),box=make('div','','live-step '+(wait?'wait':r.ok?'good':'bad'));
      box.append(make('strong',`${wait?'⏳':r.ok?'✓':'✗'} ${r.step} · ${r.model.split('/').pop()} · ${wait?'đang chờ ':''}${sec} giây`),make('p','Gửi: '+r.sentBrief));if(!wait)box.append(make('p',(r.ok?'Nhận: ':'Lỗi: ')+r.gotBrief));return box;
    }));
    if(rows.some(r=>r.ok===null&&Date.now()-r.at<200000))liveTimer=setTimeout(drawLive,1000);
  }
  chrome.storage.onChanged?.addListener((changes,area)=>{if(area==='local'&&changes.cloudImageV1&&changes.cloudImageV1.newValue?.synced!==changes.cloudImageV1.oldValue?.synced)call('PANEL_CLOUD_GET').then(drawSync,()=>{});if(area==='local'&&changes.cloudLogV1&&liveSince)drawLive();});
  async function drawLog(){
    const rows=await cloudRows();
    $('cloudLog').replaceChildren(...rows.map(r=>{
      const box=make('details','','extra'),failed=r.ok===false,head=make('summary',`${r.step||'Gửi Cloudflare'} · ${new Date(r.at).toLocaleString('vi-VN',{hour:'2-digit',minute:'2-digit',day:'2-digit',month:'2-digit'})}${failed?' · lỗi':''}`,failed?'error':'');
      head.append(make('span',`${r.model.split('/').pop()} · ${r.ms===undefined?'chưa có kết quả':(r.ms/1000).toFixed(1)+' giây'}`));
      for(const [name,text] of [['App gửi đi',r.sent],['AI trả về',r.got||'Chưa nhận được gì.']]){const copy=make('button','Chép','text-btn');copy.onclick=()=>navigator.clipboard.writeText(text).then(()=>copy.textContent='Đã chép',()=>notice('Không chép được, hãy bôi đen rồi chép tay.',true));const title=make('div','','selection-row');title.append(make('strong',name),copy);box.append(title,make('div',text,'log-text'));}
      box.prepend(head);return box;
    }));
    if(!rows.length)$('cloudLog').textContent='Chưa có lần gửi nào.';
  }
  $('cloudLogBox').ontoggle=()=>{if($('cloudLogBox').open)drawLog();};$('cloudLogClear').onclick=async()=>{await chrome.storage.local.remove('cloudLogV1');await drawLog();};
  const cloudConf=async()=>(await chrome.storage.local.get('cloudImageV1')).cloudImageV1;
  // Viết bài bằng Cloudflare: chạy ngay trong bảng này, từng bước vẫn lưu qua bộ nền như lượt ChatGPT.
  async function runCloud(job){
    const send=async(step,extra={})=>{const r=await call('CLOUD_JOB',{step,id:job.id,nonce:job.nonce,...extra});if(r.cancelled)throw Error('Đã dừng lượt tạo.');return r;};
    try{
      const conf=await cloudConf();await send('START');
      for(let input=job.input,index=0;input;){
        const item=input.items[0],name=`bài ${index+1}/${job.total} · ${item.pageName}`;conf.job=`Bài ${index+1}/${job.total} · `;let post;
        for(let attempt=0;!post;attempt++){
          await send('PROGRESS',{text:`Cloudflare đang viết ${name}…`});
          const text=await CloudImage.write(conf,P.prompt(input));
          if(!attempt&&P.tooSimilar(text,[...(item.recentPosts||[]).map(x=>x.text),...(item.otherPosts||[])]))continue; // gần giống bài cũ: viết lại một lần
          try{post=(await send('TEXT_RESULT',{key:item.key,text})).posts.find(p=>p.key===item.key);}catch(e){if(attempt)throw Error(/ChatGPT/.test(e.message)?'Cloudflare trả về bài sai định dạng, thử tạo lại.':e.message);}
        }
        if(input.images){
          await send('PROGRESS',{text:`Đang vẽ ảnh ${name}…`});
          try{await send('IMAGE_RESULT',{key:item.key,data:await CloudImage.make(conf,post.text,input.settings.imagePrompt,90000,input.settings.promo)});}
          catch(e){await send('IMAGE_RESULT',{key:item.key,error:e.message});throw e;}
        }
        await send('COMMIT_POST',{key:item.key});({input,index}=await send('NEXT_ITEM',{key:item.key}));
      }
      await send('DONE');
    }catch(e){await send('FAILED',{error:e.message}).catch(()=>{});}
    await load().catch(()=>{});
  }
  // plan: [[page, số bài]] — nút Tạo bài (Page đã chọn × Bài/Page) hoặc nút Tạo đủ bài cho ô trống (số ô trống của từng Page).
  const run=async(plan,auto=false,promo=null)=>{try{
    if(!plan.length)throw Error('Chọn ít nhất một Page.');
    const items=[];for(const [page,n] of plan)for(let i=0;i<n;i++)items.push({key:'post-'+crypto.randomUUID(),pageId:page.id,pageName:page.name});
    if(!items.length||items.length>500)throw Error('Số bài phải là số nguyên dương hợp lệ.');
    if(versionMismatch)throw Error('Cần tải lại toàn bộ tiện ích để nạp bộ nền 2.6.2.');
    $('generate').disabled=true;const result=await call('PANEL_GENERATE',{payload:{items,images:auto?autoImages:$('images').checked,promo},transport,panelId,auto});notice('');if(result.cloud){startLive();runCloud(result.runJob);switchView('drafts');await load();return;}if(transport==='embedded'){if(!result.runJob)throw Error('Bộ nền chưa trả lệnh cho khung nhúng. Cần tải lại tiện ích.');await mountFrame(result.runJob);}switchView('gpt');await load();
  }catch(e){notice(e.message,true);await load().catch(()=>{});}};
  $('generate').onclick=()=>{const pages=selected(),n=count();if(!Number.isSafeInteger(n)||!Number.isSafeInteger(pages.length*n))return notice('Số bài phải là số nguyên dương hợp lệ.',true);const promo=offer();if(promo)chrome.storage.local.set({studioPromoPercent:promo.percent});return run(pages.map(page=>[page,n]),false,promo);};
  // Loại bài: thường ngày hoặc khuyến mãi. Bấm một dịp đang tới là điền sẵn tên dịp và thời hạn.
  const offer=()=>$('postKind').value?{kind:$('postKind').value,occasion:$('promoOccasion').value,percent:$('promoPercent').value,until:$('promoUntil').value}:null;
  function drawPromo(){const kind=$('postKind').value;$('promoBox').hidden=!kind;$('promoOccasionField').hidden=kind!=='dip';}
  function usePromoDay(d){$('postKind').value='dip';$('promoOccasion').value=d.name;$('promoUntil').value=`đến hết ngày ${d.end.getDate()}/${d.end.getMonth()+1}`;drawPromo();}
  function drawPromoDays(){const days=P.promoNow(new Date());$('promoDays').hidden=!days.length;$('promoDays').replaceChildren('Sắp tới dịp: ',...days.flatMap(d=>[node('button',{type:'button',className:'text-btn',textContent:'🎁 '+d.name,onclick:()=>usePromoDay(d)}),' ']));}
  $('postKind').append(...P.PROMO_KINDS.map(([id,name])=>node('option',{value:id,textContent:'Khuyến mãi: '+name.toLowerCase()})));
  $('postKind').onchange=()=>{const [day]=P.promoNow(new Date());$('promoUntil').value='';if($('postKind').value==='dip'&&day&&!$('promoOccasion').value)usePromoDay(day);else drawPromo();};
  drawPromo();drawPromoDays();setInterval(drawPromoDays,3600000);chrome.storage.local.get('studioPromoPercent').then(p=>{if(p.studioPromoPercent)$('promoPercent').value=p.studioPromoPercent;});
  // Lịch đăng có ô trống (Dò bài thiếu): tạo đúng số bài còn thiếu cho từng Page; khi đưa sang web bài tự điền vào các ô đó.
  const gapPlan=()=>(state.pageCatalog?.pages||[]).filter(p=>p.gaps>0).map(p=>[p,p.gaps]);
  function drawGaps(){const plan=gapPlan(),total=plan.reduce((a,[,n])=>a+n,0),b=$('fillGaps');b.hidden=view!=='compose'||!total||!!busy()||!!ready().length;b.textContent=`📅 Tạo đủ bài cho ${total} ô trống`;b.title=plan.map(([p,n])=>`${p.name}: ${n}`).join('\n');}
  $('fillGaps').onclick=()=>run(gapPlan());
  $('cancel').onclick=async()=>{try{pendingRun=null;const id=state.panelJob?.id;await call('PANEL_CANCEL');if(frameReady&&id)$('gptFrame').contentWindow.postMessage({source:'META_STUDIO_PANEL',type:'FRAME_CANCEL',jobId:id},'https://chatgpt.com');await load();}catch(e){notice(e.message,true);}};
  $('transfer').onclick=()=>transfer(ready().map(p=>p.key));$('count').oninput=scope;$('images').onchange=footer;$('refresh').onclick=()=>load().catch(e=>notice(e.message,true));$('pageSearch').oninput=drawPages;
  $('selectAll').onclick=()=>{for(const p of state.pageCatalog?.pages||[])choices[p.id]={...(choices[p.id]||{index:0}),checked:true};drawPages();remember().catch(()=>{});};$('clearSelection').onclick=()=>{for(const choice of Object.values(choices))choice.checked=false;drawPages();remember().catch(()=>{});};
  for(const button of document.querySelectorAll('[data-target]')){button.onclick=()=>switchView(button.dataset.target);button.onkeydown=e=>{if(!['ArrowLeft','ArrowRight'].includes(e.key))return;e.preventDefault();const buttons=[...document.querySelectorAll('[data-target]')],index=buttons.indexOf(button),next=buttons[(index+(e.key==='ArrowRight'?1:2))%buttons.length];next.focus();switchView(next.dataset.target);};}
  // Làm mới bảng bản nháp sau khi đã đưa bài sang web (hoặc khi lượt tạo bị kẹt). Hỏi lại nếu còn bài chưa chuyển.
  $('resetDrafts').onclick=async()=>{try{const posts=state.panelJob?.posts||[],unsent=posts.filter(p=>!p.transferredAt&&p.text?.trim()).length,active=['opening','running'].includes(state.panelJob?.status);
    const ask=unsent?`Còn ${unsent} bài CHƯA chuyển sang web. Làm mới sẽ xoá luôn các bài này và không khôi phục được. Vẫn làm mới?`:active?'Lượt tạo đang chạy sẽ bị dừng và bản nháp được xoá khỏi tiện ích. Làm mới?':'Xoá các bản nháp đã chuyển sang web khỏi tiện ích để bắt đầu lượt mới?';
    if(!confirm(ask))return;const id=state.panelJob?.id;if(active){pendingRun=null;await call('PANEL_CANCEL');if(frameReady&&id)$('gptFrame').contentWindow.postMessage({source:'META_STUDIO_PANEL',type:'FRAME_CANCEL',jobId:id},'https://chatgpt.com');}
    await call('PANEL_RESET',{discard:true});notice('Đã làm mới. Chọn Page để tạo lượt mới.');await load();switchView('compose');}catch(e){notice(e.message,true);}};
  $('backCompose').onclick=()=>switchView('compose');$('openWeb').onclick=()=>call('PANEL_OPEN_WEB').catch(e=>notice(e.message,true));$('openGpt').onclick=()=>call('PANEL_OPEN_GPT').catch(e=>notice(e.message,true));
  $('reloadFrame').onclick=()=>{frameLoaded=false;mountFrame().catch(e=>notice(e.message,true));};
  $('fallbackTab').onclick=async()=>{try{if(busy()){await call('PANEL_SWITCH_TO_TAB');pendingRun=null;}transport='tab';await chrome.storage.local.set({studioTransport:transport});$('frameWarning').hidden=true;notice('Đang dùng tab GPT riêng. Bài và ảnh vẫn được lưu tại tiện ích.');await load();}catch(e){notice(e.message,true);}};
  $('gptMode').onchange=async e=>{if(busy()){e.target.value=state.panelJob.transport||transport;return;}transport=e.target.value==='tab'?'tab':'embedded';await chrome.storage.local.set({studioTransport:transport});await load();if(transport==='embedded'&&!frameLoaded)await mountFrame();};
  $('diagnose').onclick=async()=>{try{
    $('gptFrame').contentWindow?.postMessage({source:'META_STUDIO_PANEL',type:'FRAME_INSPECT'},'https://chatgpt.com');
    await new Promise(resolve=>setTimeout(resolve,400));const current=await call('PANEL_STATUS'),job=current.panelJob;
    const report={capturedAt:new Date().toISOString(),uiVersion:UI_VERSION,workerVersion:current.version,frame:{ready:frameReady,delivered:frameDelivered,acknowledged:frameAck,claimed:frameClaimed,navigationReady:frameNavigationReady,expectedJob:frameJobId,pending:!!pendingRun,lastInspection:lastFrameInfo},job:job?{id:job.id,status:job.status,error:job.error||'',progress:job.progress,transport:job.transport,postsReceived:job.posts?.length||0,imagesReceived:job.posts?.filter(p=>p.imageData||p.hasImage).length||0,binding:job.frameBindingInfo||null,diagnostic:job.diagnostic||null}:null};
    const url=URL.createObjectURL(new Blob([JSON.stringify(report,null,2)],{type:'application/json'})),link=node('a',{href:url,download:'meta-assistant-diagnostic.json'});document.body.append(link);link.click();link.remove();setTimeout(()=>URL.revokeObjectURL(url),1000);notice('Đã tải báo lỗi kết nối khung GPT.');
  }catch(e){notice(e.message,true);}};
  async function checkpointBeforeUpdate(){
    for(const textarea of document.querySelectorAll('textarea[data-key]')){const post=state.panelJob?.posts.find(p=>p.key===textarea.dataset.key);if(post&&textarea.value!==post.text)await call('PANEL_EDIT',{key:post.key,text:textarea.value});}
    const settings=P.settings({gptHome:$('gptHome').value,postPrompt:$('customPostPrompt').value,imagePrompt:$('customImagePrompt').value,reddit:$('useReddit').checked});
    if(JSON.stringify(settings)!==JSON.stringify(P.settings(state.studioSettings)))await call('PANEL_SAVE_SETTINGS',{settings});
    await chrome.storage.local.set({studioChoices:choices,studioTransport:transport,studioPostCount:count(),studioImages:$('images').checked});
  }
  // Trong app Windows (sidepanel.html?desktop=1): Studio AI cập nhật cùng app, ẩn nút cập nhật riêng của tiện ích.
  if(/[?&]desktop=1\b/.test(globalThis.location?.search||'')){$('updateExtension').hidden=true;$('updateExtension').title='Cập nhật cùng app Meta Assistant';}
  $('updateExtension').onclick=async()=>{
    if(busy())return;updating=true;footer();notice('Đang kiểm tra bản mới, sao lưu và cập nhật vào thư mục đang dùng…');
    try{await checkpointBeforeUpdate();const result=await call('PANEL_UPDATE',{uiVersion:UI_VERSION});
      const reloadRequired=result.reloadRequired===true||result.updated||result.version!==UI_VERSION||result.runningVersion&&result.runningVersion!==UI_VERSION;
      if(reloadRequired){notice('Đã có bản '+result.version+'. Đang nạp lại tiện ích; bản nháp được giữ nguyên…');setTimeout(()=>window.location.reload(),1200);}
      else{updating=false;$('appVersion').textContent='v'+SHOWN_VERSION;notice('Tiện ích và giao diện đang dùng bản mới nhất '+SHOWN_VERSION+'.');}
    }
    catch(error){updating=false;notice(error.message,true);if(/bộ cập nhật Windows|bộ kết nối/i.test(error.message))$('notice').append(node('a',{className:'updater-install',href:'https://vanxharu.github.io/quan-ly-page/meta-assistant-updater.zip',target:'_blank',rel:'noopener noreferrer',textContent:'Tải bộ kết nối Windows'}));}
    finally{footer();}
  };
  $('themeToggle').onclick=()=>call('PANEL_THEME',{theme:document.documentElement.dataset.theme==='dark'?'light':'dark'}).then(load).catch(e=>notice(e.message,true));
  chrome.storage.onChanged.addListener((_changes,area)=>{if(area==='local'){clearTimeout(loadTimer);loadTimer=setTimeout(()=>load().then(autoTick).catch(e=>notice(e.message,true)),100);}});
  // Lịch tự động của web: có yêu cầu (autoRequest) mà bảng rảnh → tạo bài cho các Page đó; lượt tự động xong → tự chuyển bản nháp sang web.
  let autoImages=true,autoBusy=false;
  async function autoTick(){
    if(autoBusy||updating)return;autoBusy=true;
    try{
      call('PANEL_AUTO_SEEN',{error:''}).catch(()=>{}); // báo web: bảng Studio đang mở và nghe lịch tự động
      const job=state.panelJob,pending=(await call('PANEL_AUTO_PEEK').catch(()=>({}))).pending;
      // Bản nháp đã xong mà chưa chuyển (của lượt tự động, hoặc bản nháp cũ khi lịch đang chờ) → đưa sang web trước (vào Lịch đăng · chờ duyệt).
      if((job?.auto||pending)&&!['opening','running'].includes(job?.status)&&ready().length&&!state.pendingTransfer){await transfer(ready().map(p=>p.key));return;}
      if(busy()||ready().length||state.pendingTransfer)return;
      const req=(await call('PANEL_AUTO_TAKE')).request;if(!req)return;
      const pages=(state.pageCatalog?.pages||[]).filter(p=>req.pageIds.includes(String(p.id)));if(!pages.length)return notice('Lịch tự động: Page chưa đồng bộ từ web.',true);
      autoImages=req.images!==false;notice(`🤖 Lịch tự động: tạo ${req.count} bài cho ${pages.length} Page…`);await run(pages.map(p=>[p,req.count]),true);
    }catch(e){notice('Lịch tự động: '+e.message,true);call('PANEL_AUTO_SEEN',{error:e.message}).catch(()=>{});}finally{autoBusy=false;}
  }
  chrome.runtime.onMessage.addListener((m,_sender,respond)=>{if(m?.channel==='STUDIO_DRAW'&&m.panelId===panelId){if(!liveSince)startLive();cloudConf().then(c=>CloudImage.make(c,m.text,m.imagePrompt,90000,m.promo)).then(data=>respond({data}),e=>respond({error:e.message}));return true;}if(m?.channel==='STUDIO_AUTO')load().then(autoTick).catch(()=>{});});
  setInterval(()=>load().then(autoTick).catch(()=>{}),15000);
  (async()=>{const prefs=await chrome.storage.local.get(['studioChoices','studioTransport','studioPostCount','studioImages']);if(prefs.studioPostCount)$('count').value=Math.max(1,Math.trunc(Number(prefs.studioPostCount))||1);if(typeof prefs.studioImages==='boolean')$('images').checked=prefs.studioImages;choices=prefs.studioChoices||{};transport=prefs.studioTransport==='tab'?'tab':'embedded';await call('PANEL_ATTACH',{panelId}).catch(()=>{});await load();switchView('compose');})().catch(e=>notice(e.message,true));
})();
