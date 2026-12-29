/* Lịch đăng (giống post-schedule.js): hàng chờ bài nháp → xếp giờ tự động trong khung tương tác (Pure.planTimes) → duyệt →
 * "Lên lịch tất cả bài đã duyệt" hẹn thẳng trên Facebook qua Graph API (Facebook tự đăng, không cần mở máy).
 * Lưu: fbScheduleQueueV1 (hàng chờ), fbScheduleSettingsV1 (khung giờ, bài/ngày, ngày trong tuần, ngày đăng, cấu hình riêng từng Page). */
(() => {
  const QUEUE = 'fbScheduleQueueV1', SETTINGS = 'fbScheduleSettingsV1';
  const running = App.plannerRunning ||= new Set(); // bài đang lên lịch trong phiên này
  const STATUS = { draft: ['Chờ duyệt', 'pending'], approved: ['Đã duyệt', 'ok'], scheduling: ['Đang lên lịch…', 'pending'], scheduled: ['Đã hẹn trên FB', 'ok'],
    local: ['Chờ đăng (tiện ích)', 'pending'], posted: ['Đã đăng', 'ok'], missed: ['Lỡ giờ', 'err'], error: ['Lỗi', 'err'] };
  const defaults = () => ({ windows: Pure.DEFAULT_WINDOWS, perDay: 1, weekdays: [0, 1, 2, 3, 4, 5, 6], days: [], pages: {} });
  let scope = 'default', filterStatus = '';
  // Bài thuộc Page đang chọn (bài chưa rõ Page luôn hiện để chọn lại Page).
  const inSel = i => !App.planner.pageOf(i) || App.isSelected(App.planner.pageOf(i).id);
  App.planner = { STATUS, pageOf: item => App.pageById(item.pageKey) || App.pages.find(p => String(item.pageKey || '').includes(p.id)) || App.pages.find(p => norm(p.name) === norm(item.pageName)) };
  const pageOf = App.planner.pageOf;
  const getSettings = async () => ({ ...defaults(), ...(await DB.get(SETTINGS, {})) });
  // ── Giờ vàng ── Khung giờ tương tác cao nhất của chính Page: từ ~100 bài gần nhất, điểm mỗi bài = cảm xúc + 2×bình luận + 3×chia sẻ,
  // gom theo giờ đăng (giờ máy), làm mượt để giờ ít bài không lấn át, lấy 3 giờ cao nhất. Ít dữ liệu → giờ cao điểm phổ biến ở VN.
  const GOLDEN_FALLBACK = '11:30–13:00, 20:00–22:00';
  function goldenWindows(posts) {
    const rows = posts.map(p => ({ hour: new Date(p.created_time).getHours(), score: (p.reactions?.summary?.total_count || 0) + 2 * (p.comments?.summary?.total_count || 0) + 3 * (p.shares?.count || 0) }))
      .filter(r => Number.isFinite(r.hour));
    if (rows.length < 15) return null;
    const mean = rows.reduce((a, r) => a + r.score, 0) / rows.length, PRIOR = 3, by = new Map();
    for (const r of rows) { const b = by.get(r.hour) || { n: 0, sum: 0 }; b.n++; b.sum += r.score; by.set(r.hour, b); }
    const ranked = [...by].filter(([, b]) => b.n >= 2).map(([hour, b]) => ({ hour, score: (b.sum + PRIOR * mean) / (b.n + PRIOR) })).sort((a, b) => b.score - a.score);
    if (ranked.length < 2) return null;
    const hours = ranked.slice(0, 3).map(r => r.hour).sort((a, b) => a - b);
    return Pure.windowsLabel(hours.map(h => [h * 60, Math.min(1440, h * 60 + 60)]));
  }
  App.planner.goldenWindows = goldenWindows;
  // Đọc lại giờ vàng mỗi tuần cho các Page đang bật giờ vàng; lưu vào cài đặt (s.golden[pageId] = { at, windows, n }).
  async function ensureGolden(s, keys) {
    const want = keys.filter(k => (s.pages?.[k]?.goldenHours ?? s.goldenHours) && !(Date.now() - (s.golden?.[k]?.at || 0) < 7 * 864e5));
    if (!want.length) return;
    s.golden ||= {};
    for (const key of want) {
      const page = App.pageById(key);
      try {
        const posts = page ? await apiPaged(`/${key}/posts`, { fields: 'created_time,reactions.summary(total_count).limit(0),comments.summary(total_count).limit(0),shares', limit: 100 }, page.access_token, 1) : [];
        s.golden[key] = { at: Date.now(), windows: goldenWindows(posts) || '', n: posts.length };
      } catch { s.golden[key] = { at: Date.now() - 6 * 864e5, windows: '', n: 0 }; } // lỗi: thử lại sau 1 ngày
    }
    await DB.set(SETTINGS, { ...(await DB.get(SETTINGS, {})), golden: s.golden });
  }
  const cfgFor = (s, key) => {
    const src = s.pages?.[key] || s;
    const golden = src.goldenHours ?? s.goldenHours;
    return { windows: Pure.parseWindows(golden ? (s.golden?.[key]?.windows || GOLDEN_FALLBACK) : (src.windows ?? s.windows)), perDay: Math.min(5, Math.max(1, Number(src.perDay) || 1)),
      weekdays: Array.isArray(src.weekdays) ? src.weekdays : s.weekdays, ...(Array.isArray(src.days) && s.pages?.[key] ? { days: src.days } : {}) };
  };

  App.tab('planner', {
    mount(el) {
      el.append(
        h('div', { className: 'planner-ai-action' },
          h('button',{type:'button',id:'plCompose',className:'btn btn-ghost',textContent:'Soạn tay',onclick:()=>App.posting.open()}),
          h('button', { type: 'button', className: 'btn btn-primary', 'data-ai-sidepanel':'1',textContent: '✦ Mở Studio AI', onclick: e => App.ai.open({ mode: 'planner', trigger: e.currentTarget }) })),
        h('div',{id:'plComposer'}),
        h('div', { className: 'grid2' },
          h('div', { className: 'card', id: 'plCfg' }),
          h('div', { className: 'card', id: 'plDays' })),
        gapCard(),
        h('div', { className: 'card' },
          h('div', { className: 'toolbar' },
            h('select', { id: 'plStatus', style: 'width:auto', onchange: e => { filterStatus = e.target.value; this.refresh(); } },
              h('option', { value: '', textContent: 'Mọi trạng thái' }), ...Object.entries(STATUS).map(([k, [t]]) => h('option', { value: k, textContent: t }))),
            h('span', { className: 'grow' }),
            h('button', { className: 'btn btn-ghost', title: 'Lịch hẹn thật trên Meta của mọi Page đang chọn, gộp theo ngày', onclick: () => App.show('scheduled') }, '📅 Lịch hẹn tất cả Page'),
            h('button', { className: 'btn btn-ghost', title: 'So danh sách với các bài đã hẹn thật trên Meta (kể cả hẹn trong Business Suite) để tránh đăng trùng', onclick: () => { $('plLog').replaceChildren(); reconcile(); } }, 'Đối chiếu với Meta'),
            h('button', { className: 'btn btn-soft', onclick: () => autoTime() }, icon('i-cal'), 'Xếp giờ tự động'),
            h('button', { className: 'btn btn-ghost', onclick: () => approveAll() }, '✓ Duyệt tất cả (nháp + lỗi)'),
            h('button', { className: 'btn btn-danger', id: 'plDeleteAll', onclick: () => deleteAll() }, 'Xoá tất cả bài'),
            h('button', { className: 'btn btn-primary', id: 'plGo', onclick: () => scheduleAll(null, true) }, icon('i-send'), 'Lên lịch tất cả bài đã duyệt')),
          h('div', { className: 'log', id: 'plLog' }),
          h('div', { id: 'plList', className: 'section-gap' })));
      App.posting?.mount($('plComposer'));
    },
    async refresh() {
      if(!$('plCfg'))return; // Có thể nhận bài AI trước lần mở tab Lịch đăng.
      App.posting?.refresh();
      // Danh sách sắp vẽ lại khi bạn đang gõ dở một bài: lưu chữ trước, không để mất.
      const typing = document.activeElement; if (typing?.closest?.('#plList')) typing.blur();
      await saved();
      const s = await getSettings();
      let queue = await DB.get(QUEUE, []);
      // "Đang lên lịch…" còn lại từ lần trước (app đóng / tải lại giữa chừng): không còn chạy nữa → báo lỗi để bạn kiểm tra rồi lên lịch lại.
      if (queue.some(i => i.status === 'scheduling' && !running.has(i.id))) {
        queue = queue.map(i => i.status === 'scheduling' && !running.has(i.id) ? { ...i, status: 'error', error: 'Lần lên lịch trước bị ngắt (app đóng hoặc tải lại). Xem Business Suite › Lịch xem bài đã hẹn chưa; chưa có thì bấm Lên lịch lại.' } : i);
        await DB.set(QUEUE, queue);
      }
      // Bài đã hẹn trên FB mà qua giờ → coi như đã đăng.
      if (queue.some(i => i.status === 'scheduled' && i.at < Date.now())) {
        queue = queue.map(i => i.status === 'scheduled' && i.at < Date.now() ? { ...i, status: 'posted' } : i); await DB.set(QUEUE, queue);
      }
      App.planner.messageButtonDefault = !!s.messageButton;
      // Tự đối chiếu với lịch Meta khi mở tab (tối đa 2 phút/lần, im lặng nếu không có gì đổi).
      if (Date.now() - (App.planner.lastReconcile || 0) > 120e3) { App.planner.lastReconcile = Date.now(); reconcile({ quiet: true }).catch(() => {}); }
      if (scope !== 'default' && !App.isSelected(scope)) scope = 'default'; // Page đang chỉnh vừa bị bỏ chọn: ô chọn hiện Mặc định thì phải sửa đúng Mặc định
      drawCfg(s); drawDays(s);
      const list = queue.filter(i => inSel(i) && (!filterStatus || i.status === filterStatus))
        .sort((a, b) => (a.at || 0) - (b.at || 0));
      const groups = new Map();
      for (const i of list) { const k = i.at ? new Date(i.at).toLocaleDateString('vi-VN', { weekday: 'long', day: '2-digit', month: '2-digit' }) : 'Chưa xếp giờ'; (groups.get(k) || groups.set(k, []).get(k)).push(i); }
      $('plList').replaceChildren(...(list.length ? [...groups].flatMap(([day, items]) => [h('h4', { className: 'card-title', style: 'margin:14px 0 8px', textContent: `${day} (${items.length})` }), ...items.map(itemEl)])
        : [empty('Chưa có bài trong lịch. Bấm Tạo bài bằng AI, chọn Page và số bài để bắt đầu.')]));
    }
  });
  const refresh = () => App.tabs.planner.refresh();
  App.planner.revealDrafts=()=>{filterStatus='draft';if($('plStatus'))$('plStatus').value='draft';return refresh();};
  const log = (cls, t) => $('plLog').append(h('div', { className: 'status ' + cls, textContent: t }));
  // Các lần sửa nối đuôi nhau: gõ chữ xong bấm Duyệt ngay (2 lần đọc rồi ghi cả danh sách) không ghi đè mất chữ vừa gõ.
  let writes = Promise.resolve();
  const saved = () => writes.catch(() => {});
  function patch(id, change) {
    return writes = saved().then(async () => DB.set(QUEUE, (await DB.get(QUEUE, [])).map(i => i.id === id ? { ...i, ...change } : i)));
  }

  function choosePage(item, locked) {
    if(locked)return;
    document.querySelector('.planner-page-dialog')?.close();
    let saving=false;
    const current=pageOf(item),list=h('div',{className:'planner-page-options'}),error=h('p',{className:'status err',hidden:true,role:'alert'});
    const search=App.pageSearchField?App.pageSearchField({placeholder:'Tìm tên hoặc ID Page…','aria-label':'Tìm Fanpage'}):h('input',{type:'search',autocomplete:'off',placeholder:'Tìm tên hoặc ID Page…','aria-label':'Tìm Fanpage'});
    const key=value=>String(value||'').normalize('NFD').replace(/[\u0300-\u036f]/g,'').replace(/đ/g,'d').replace(/Đ/g,'D').toLowerCase();
    const dialog=h('dialog',{className:'planner-page-dialog','aria-label':'Chọn Fanpage nhận bài',onclose:()=>{
      dialog.remove();[...document.querySelectorAll('.planner-page-trigger')].find(button=>button.dataset.itemId===item.id)?.focus?.();
    }});
    const draw=()=>{
      const pages=App.pages.filter(page=>key(page.name+' '+page.id).includes(key(search.value)));
      list.replaceChildren(...pages.map(page=>h('button',{type:'button',className:'planner-page-option','aria-pressed':String(page.id===current?.id),disabled:saving,onclick:async()=>{
        if(saving)return;saving=true;search.disabled=true;list.querySelectorAll('button').forEach(button=>button.disabled=true);error.hidden=true;
        try{await patch(item.id,{pageKey:page.id,pageName:page.name});await refresh();dialog.close();}
        catch(e){saving=false;search.disabled=false;error.textContent='Chưa đổi được Page: '+e.message;error.hidden=false;draw();}
      }},App.avatar(page.name,App.pageAvatarUrl(page),38),
        h('span',{className:'planner-page-copy'},h('strong',{textContent:page.name}),h('small',{textContent:'ID '+page.id})),
        h('span',{className:'planner-page-check','aria-hidden':'true',textContent:page.id===current?.id?'✓':''}))),
        ...(pages.length?[]:[h('p',{className:'hint',textContent:'Không tìm thấy Page phù hợp.'})]));
    };
    search.oninput=draw;
    dialog.append(h('div',{className:'planner-page-dialog-head'},h('h3',{textContent:'Chọn Fanpage'}),h('button',{type:'button',className:'icon-btn','aria-label':'Đóng chọn Page',textContent:'×',onclick:()=>dialog.close()})),search,error,list);
    document.body.append(dialog);draw();dialog.showModal();search.focus?.();
  }

  function itemEl(i) {
    const page = pageOf(i), [label, tone] = STATUS[i.status] || [i.status, 'pending'];
    const locked = ['scheduled', 'posted', 'scheduling'].includes(i.status);
    return h('div', { className: 'qitem' },
      i.imageData ? h(i.imageData.startsWith('data:video/') ? 'video' : 'img', { className: 'thumb', src: i.imageData, alt: '', muted: true, style: 'width:64px;height:64px' }) : h('span'),
      h('div', {},
        h('div', { className: 'meta' },
          h('div', { className: 'planner-page-picker', title: page ? `${page.name} · ID ${page.id}` : i.pageName || 'Chọn Page nhận bài' },
            h('button',{type:'button',className:'planner-page-trigger',dataset:{itemId:i.id},'aria-label':'Page nhận bài: '+(page?.name||i.pageName||'Chưa chọn'),'aria-haspopup':'dialog',disabled:locked,onclick:()=>choosePage(i,locked)},
              App.avatar(page?.name||i.pageName||'Page',App.pageAvatarUrl(page),32),
              h('span',{className:'planner-page-copy'},h('strong',{textContent:page?.name||i.pageName||'Chọn Fanpage'}),h('small',{textContent:page?'ID '+page.id:'Page chưa kết nối · Chọn lại'})),
              h('span',{'aria-hidden':'true',textContent:'⌄'}))),
          h('input', { type: 'datetime-local', value: toLocalInput(i.at), disabled: locked, onchange: e => patch(i.id, { at: e.target.value ? new Date(e.target.value).getTime() : 0 }).then(refresh) }),
          h('span', { className: 'status ' + tone, textContent: i.aiGenerating?'Đang tạo ảnh…':label }),
          i.imageRequired&&!i.imageData?h('span',{className:'status err',textContent:'Thiếu ảnh · Chưa thể lên lịch'}):null,
          h('label', { className: 'row planner-msg-btn', style: 'gap:6px', title: i.imageData ? 'Bài có ảnh: tạo qua tài khoản quảng cáo (không tốn tiền) để giữ ảnh + nút; máy chủ bot đăng đúng giờ.' : 'Gắn nút Gửi tin nhắn (Messenger) dưới bài.' },
            h('input', { type: 'checkbox', checked: i.messageButton ?? !!App.planner?.messageButtonDefault, disabled: locked, onchange: e => patch(i.id, { messageButton: e.target.checked }) }), 'Nút Gửi tin nhắn'),
          i.error ? h('span', { className: 'hint', textContent: i.error }) : null),
        i.slot&&!String(i.text||'').trim()?h('p',{className:'status pending',textContent:'Ô trống (dò bài thiếu) · chờ Studio AI viết bài, hoặc tự gõ nội dung vào đây.'}):null,
        i.topicTitle?h('p',{className:'hint',textContent:'Chủ đề: '+i.topicTitle}):null,
        ...MetaAIProtocol.sources(i.sources).map(ref=>h('a',{className:'hint',href:ref.url,target:'_blank',rel:'noopener noreferrer',textContent:'Nguồn Reddit · '+(ref.title||'Xem bài gốc')})),
        h('textarea', { value: i.text || '', disabled: locked, onchange: e => patch(i.id, { text: e.target.value }) })),
      h('div', { className: 'acts' },
        !i.aiGenerating&&!(i.slot&&!String(i.text||'').trim())&&(!i.imageRequired||!!i.imageData)&&['draft', 'error', 'missed'].includes(i.status) ? h('button', { className: 'btn btn-soft btn-sm', textContent: '✓ Duyệt', onclick: () => patch(i.id, { status: 'approved', error: '' }).then(refresh) }) : null,
        i.status === 'approved' ? h('button', { className: 'btn btn-ghost btn-sm', textContent: 'Bỏ duyệt', onclick: () => patch(i.id, { status: 'draft' }).then(refresh) }) : null,
        i.status === 'approved' ? h('button', { className: 'btn btn-primary btn-sm', textContent: 'Lên lịch', onclick: async e => { const b = e.target; b.disabled = true; if (i.images?.length && wantsButton(i) && await askManyPhotos(1, 1) !== 'link') { b.disabled = false; return; } b.textContent = 'Đang lên lịch…'; return scheduleOne(i).then(refresh); } }) : null,
        i.status === 'scheduled' && page ? App.metaLink(App.metaScheduledUrl(page.id)) : null,
        i.status === 'posted' && i.fbPostId ? App.metaLink(App.metaPostUrl(i.fbPostId), 'Xem bài ↗') : null,
        h('button', { className: 'btn btn-danger btn-sm', textContent: 'Xoá', onclick: () => askDelete([i]) })));
  }

  // Sau khi hẹn: link mở lịch hẹn của từng Page trên Meta Business Suite để kiểm tra trực tiếp.
  function logLinks(pages) {
    const unique = [...new Map(pages.map(p => [p.id, p])).values()];
    if (unique.length) $('plLog').append(h('div', { className: 'row planner-meta-links' },
      h('button', { className: 'btn btn-soft btn-sm', textContent: '📅 Lịch hẹn của tất cả Page', onclick: () => App.show('scheduled') }),
      h('span', { className: 'hint', textContent: 'hoặc từng Page trên Meta:' }),
      ...unique.map(p => App.metaLink(App.metaScheduledUrl(p.id), p.name + ' ↗'))));
  }
  // ── Xoá bài ───────────────────────────────────────────────
  // Bài đã hẹn trên Facebook: cho chọn chỉ xoá khỏi danh sách (bài vẫn tự đăng) hay huỷ luôn trên Facebook.
  // Bài đã đăng không bao giờ bị xoá khỏi Facebook ở đây.
  function askDelete(items) {
    if (!items.length) return;
    document.querySelector('.planner-delete-dialog')?.close();
    const onFb = items.filter(i => i.status === 'scheduled' && i.fbPostId);
    // Hẹn qua Business Suite: app không có mã bài nên không huỷ được trên Facebook.
    const viaBs = items.filter(i => i.status === 'scheduled' && !i.fbPostId && i.viaBusinessSuite !== false && i.pageKey);
    let busy = false;
    const choice = h('div', { className: 'planner-delete-choice' },
      h('label', {}, h('input', { type: 'radio', name: 'plDelMode', value: 'fb', checked: true }), ` Huỷ luôn ${onFb.length} bài đã hẹn trên Facebook (bài sẽ không được đăng)`),
      h('label', {}, h('input', { type: 'radio', name: 'plDelMode', value: 'list' }), ' Chỉ xoá khỏi danh sách này (bài đã hẹn vẫn tự đăng trên Facebook)'));
    const error = h('p', { className: 'status err', hidden: true, role: 'alert' });
    const go = h('button', { type: 'button', className: 'btn btn-danger', textContent: `Xoá ${items.length} bài`, onclick: async () => {
      if (busy) return; busy = true; go.disabled = true; go.textContent = 'Đang xoá…';
      const cancelFb = onFb.length > 0 && dialog.querySelector('input[name=plDelMode]:checked')?.value === 'fb';
      const result = await deleteItems(items, cancelFb);
      busy = false; dialog.close();
      log(result.failed.length ? 'err' : 'ok', `Đã xoá ${result.removed} bài khỏi danh sách${cancelFb ? `, huỷ ${result.cancelled} bài hẹn trên Facebook` : ''}.${result.failed.length ? ' Chưa huỷ được: ' + result.failed.join('; ') + '. Các bài này vẫn giữ trong danh sách.' : ''}`);
      refresh();
    } });
    const dialog = h('dialog', { className: 'planner-page-dialog planner-delete-dialog', 'aria-label': 'Xoá bài', onclose: () => dialog.remove() },
      h('div', { className: 'planner-page-dialog-head' }, h('h3', { textContent: items.length > 1 ? `Xoá ${items.length} bài?` : 'Xoá bài này?' }),
        h('button', { type: 'button', className: 'icon-btn', 'aria-label': 'Đóng', textContent: '×', onclick: () => dialog.close() })),
      h('p', { className: 'hint', textContent: onFb.length ? `${onFb.length} bài đã được hẹn trên Facebook. Chọn cách xoá:` : viaBs.length ? '' : 'Bài chưa được hẹn trên Facebook, chỉ xoá khỏi danh sách.' }),
      viaBs.length ? h('p', { className: 'status err', textContent: `${viaBs.length} bài đã hẹn qua Business Suite (bài có ảnh + nút): xoá ở đây KHÔNG huỷ trên Facebook. Huỷ trong Business Suite › Lịch (Nội dung › Đã lên lịch).` }) : null,
      onFb.length ? choice : null, error,
      h('div', { className: 'row', style: 'justify-content:flex-end;margin-top:14px' }, h('button', { type: 'button', className: 'btn btn-ghost', textContent: 'Huỷ', onclick: () => dialog.close() }), go));
    document.body.append(dialog); dialog.showModal();
  }
  async function deleteItems(items, cancelFb) {
    const failed = [], keep = new Set(); let cancelled = 0;
    if (cancelFb) await pool(items.filter(i => i.status === 'scheduled' && i.fbPostId), 3, async i => {
      const page = pageOf(i);
      try { if (!page) throw Error('Page chưa kết nối'); await App.dropScheduled({ id: i.fbPostId, page, server: i.viaServer }); cancelled++; }
      catch (e) { failed.push(`${page?.name || i.pageName || 'Page'}: ${e.message}`); keep.add(i.id); }
    });
    const ids = new Set(items.map(i => i.id).filter(id => !keep.has(id)));
    await DB.set(QUEUE, (await DB.get(QUEUE, [])).filter(x => !ids.has(x.id)));
    return { removed: ids.size, cancelled, failed };
  }
  async function deleteAll() {
    const items = (await DB.get(QUEUE, [])).filter(i => inSel(i) && (!filterStatus || i.status === filterStatus) && i.status !== 'scheduling');
    if (!items.length) return log('err', 'Không có bài nào để xoá trong danh sách đang hiện.');
    askDelete(items);
  }
  App.planner.deleteItems = deleteItems;

  // ── Đối chiếu với lịch hẹn thật của Meta ───────────────────
  // Đọc bài đã hẹn của Page (Graph scheduled_posts, gồm cả bài hẹn qua Business Suite / tay) rồi so nội dung,
  // để không hẹn trùng bài đã có, và gắn mã bài cho bài hẹn qua Business Suite (huỷ được trên Facebook).
  const metaCache = new Map(); // pageId -> { at, list }
  async function metaScheduled(page, { fresh = false } = {}) {
    const hit = metaCache.get(page.id);
    if (hit && !fresh && Date.now() - hit.at < 60e3) return hit.list;
    const r = await apiPaged(`/${page.id}/scheduled_posts`, { fields: 'id,message,scheduled_publish_time', limit: 100 }, page.access_token); // hẹn hơn 100 bài: đọc hết, không thì xếp trùng giờ / trùng bài
    const list = r.map(p => ({ id: p.id, message: p.message || '', at: Number(p.scheduled_publish_time) * 1000 || 0 }));
    // Bài máy chủ bot giữ lịch (vd hẹn từ điện thoại) cũng chiếm giờ của Page: tính vào để không trùng giờ / trùng bài.
    for (const p of await App.serverPosts?.({ fresh }).catch(() => []) || []) if (p.page.id === page.id && !p.failed && !list.some(x => x.id === p.id)) list.push({ id: p.id, message: p.message || '', at: p.scheduled_publish_time * 1000, server: true });
    metaCache.set(page.id, { at: Date.now(), list });
    return list;
  }
  // Cùng nội dung: bỏ dòng link nhắn tin / Zalo app tự thêm (App.withMessengerLine; bài ngắn cũng phải khớp), bỏ link/khoảng trắng, so 160 ký tự đầu (hoặc một bài là phần đầu của bài kia, đủ dài để không nhầm).
  const textKey = t => norm(String(t || '').replace(/\s*(💬 Nhắn tin cho Page|📱 Zalo): \S+/gu, '')).replace(/https?:\/\/\S+/g, '').replace(/\s+/g, ' ').trim().slice(0, 160);
  const sameText = (a, b) => { const x = textKey(a), y = textKey(b); return !!x && !!y && (x === y || (Math.min(x.length, y.length) >= 40 && (x.startsWith(y) || y.startsWith(x)))); };
  App.planner.sameText = sameText;
  // Bài trong danh sách khớp bài nào trên Meta (chưa bị bài khác trong danh sách nhận).
  const matchOnMeta = (i, list, taken) => list.find(p => !taken.has(p.id) && sameText(p.message, i.text));

  // Bài Meta đã chiếm ngày của Page: bài đang hẹn trên Meta + bài đã đăng hôm nay, trừ bài đã có trong danh sách này
  // (cùng mã bài, hoặc cùng giờ ±2 phút). Dùng để giữ đúng số bài/ngày khi xếp giờ.
  async function metaBusy(page, queue) {
    const out = [];
    try { for (const p of await metaScheduled(page)) out.push({ id: p.id, at: p.at }); } catch {}
    try {
      const since = Math.floor(new Date().setHours(0, 0, 0, 0) / 1000);
      const r = await api(`/${page.id}/published_posts`, { fields: 'id,created_time', since, limit: 25 }, 'GET', page.access_token);
      for (const p of r.data || []) out.push({ id: p.id, at: Date.parse(p.created_time) });
    } catch {}
    const known = new Set(queue.map(i => i.fbPostId).filter(Boolean));
    const mine = queue.filter(i => pageOf(i)?.id === page.id && i.at && ['scheduled', 'posted', 'scheduling'].includes(i.status));
    return out.filter(p => p.at && !known.has(p.id) && !mine.some(i => Math.abs(i.at - p.at) < 120e3))
      .map(p => ({ id: 'meta:' + p.id, pageKey: page.id, at: p.at, status: 'scheduled', onMeta: true }));
  }

  // ── Dò bài thiếu ── Mỗi Page phải có đủ "Bài/ngày" mỗi ngày trong khoảng bạn chọn (đếm bài hẹn trên Meta, bài đã đăng hôm nay
  // và bài đã có giờ trong danh sách). Ngày thiếu → ô trống đúng Page/ngày/giờ (giờ vàng nếu bật); Studio AI viết bài điền vào các ô đó.
  async function gapScan(from, to) {
    const s = await getSettings(), queue = await DB.get(QUEUE, []), today = Pure.dayKeyOf(Date.now()), days = [];
    for (const t = new Date(from + 'T00:00'); Pure.dayKeyOf(t.getTime()) <= to && days.length < 62; t.setDate(t.getDate() + 1)) { const k = Pure.dayKeyOf(t.getTime()); if (k >= today) days.push(k); }
    const pages = App.selected();
    if (!days.length || !pages.length) return { days, plan: [] };
    await ensureGolden(s, pages.map(p => p.id));
    const busy = (await Promise.all(pages.map(p => metaBusy(p, queue)))).flat();
    const live = [...queue.filter(i => i.at && !['error', 'missed'].includes(i.status)).map(i => ({ ...i, pageKey: pageOf(i)?.id || i.pageKey })), ...busy];
    return { days, plan: Pure.planTimes(pages.map(p => ({ key: p.id, cfg: { ...cfgFor(s, p.id), days } })), days, live) };
  }
  App.planner.gapScan = gapScan;
  function gapCard() {
    const day = d => Pure.dayKeyOf(Date.now() + d * 864e5);
    const from = h('input', { type: 'date', value: day(1), min: day(0) }), to = h('input', { type: 'date', value: day(7), min: day(0) });
    const out = h('div', { className: 'section-gap' });
    const scan = async () => {
      if (to.value < from.value) return out.replaceChildren(h('div', { className: 'status err', textContent: 'Ngày kết thúc phải sau ngày bắt đầu.' }));
      out.replaceChildren(h('p', { className: 'hint', textContent: 'Đang dò lịch trên Meta và trong danh sách…' }));
      const { days, plan } = await gapScan(from.value, to.value);
      if (!days.length) return out.replaceChildren(h('p', { className: 'hint', textContent: 'Khoảng ngày đã qua: chỉ dò được từ hôm nay trở đi.' }));
      const ok = plan.filter(p => p.at), late = plan.filter(p => !p.at);
      if (!plan.length) return out.replaceChildren(h('div', { className: 'status ok', textContent: `Đủ bài: mọi Page đang chọn đã có bài mỗi ngày từ ${fmtDay(days[0])} đến ${fmtDay(days.at(-1))}.` }));
      const byPage = new Map(); for (const p of ok) (byPage.get(p.key) || byPage.set(p.key, []).get(p.key)).push(p);
      out.replaceChildren(
        h('div', { className: 'status pending', textContent: `Thiếu ${plan.length} bài trong ${days.length} ngày (${byPage.size} Page).${late.length ? ` ${late.length} chỗ hôm nay đã quá giờ đăng, bỏ qua.` : ''}` }),
        ...[...byPage].map(([key, slots]) => h('div', { className: 'row', style: 'margin-top:8px;flex-wrap:wrap;gap:6px' },
          h('strong', { textContent: (App.pageById(key)?.name || key) + ` · thiếu ${slots.length}:` }),
          ...slots.sort((a, b) => a.at - b.at).map(p => h('span', { className: 'chip', textContent: fmtTime(p.at) })))),
        ok.length ? h('button', { className: 'btn btn-primary', style: 'margin-top:12px', onclick: async e => {
          e.currentTarget.disabled = true;
          const queue = await DB.get(QUEUE, []);
          for (const p of ok) queue.push({ id: uid('fs'), pageKey: p.key, pageName: App.pageById(p.key)?.name || '', at: p.at, status: 'draft', slot: true, text: '', createdAt: Date.now(), source: 'gap-slot' });
          await DB.set(QUEUE, queue);
          App.ai?.syncCatalog?.();
          out.replaceChildren(h('div', { className: 'status ok' }, `Đã tạo ${ok.length} ô trống trong Lịch đăng. Mở Studio AI và bấm "📅 Tạo đủ bài cho ${ok.length} ô trống"; bài viết xong bấm "Đưa sang web" sẽ tự điền vào đúng ô.`,
            ' ', h('button', { className: 'btn btn-soft btn-sm', textContent: '✦ Mở Studio AI', onclick: ev => App.ai.open({ mode: 'planner', trigger: ev.currentTarget }) })));
          refresh();
        } }, `📅 Đưa vào soạn lịch (${ok.length} ô)`) : null);
    };
    return h('div', { className: 'card', id: 'plGaps' },
      h('div', { className: 'card-head' }, h('h3', { className: 'card-title', textContent: 'Dò bài thiếu' })),
      h('p', { className: 'hint', textContent: 'Mỗi Page phải có đủ "Bài/ngày" (ô Khung giờ & số bài) mỗi ngày. Tính cả bài hẹn trên Meta, bài đã đăng hôm nay và bài đã có giờ trong danh sách.' }),
      h('div', { className: 'row', style: 'flex-wrap:wrap;gap:10px;margin-top:8px' },
        h('label', { className: 'row', style: 'gap:6px' }, 'Từ', from), h('label', { className: 'row', style: 'gap:6px' }, 'đến', to),
        h('button', { className: 'btn btn-soft', onclick: () => scan().catch(e => out.replaceChildren(h('div', { className: 'status err', textContent: e.message }))) }, '🔎 Dò bài thiếu')),
      out);
  }
  const fmtDay = k => new Date(k + 'T00:00').toLocaleDateString('vi-VN', { weekday: 'short', day: '2-digit', month: '2-digit' });

  async function reconcile({ quiet = false } = {}) {
    const queue = await DB.get(QUEUE, []);
    const pages = [...new Map(queue.filter(inSel).map(pageOf).filter(Boolean).map(p => [p.id, p])).values()];
    if (!pages.length) return quiet ? null : log('err', 'Chưa có bài nào thuộc Page đang chọn.');
    const changes = new Map(), extra = [], failed = [];
    let linked = 0, gone = 0, moved = 0, unseen = 0, onMeta = 0, ok = 0;
    for (const page of pages) {
      let list; try { list = await metaScheduled(page, { fresh: !quiet }); } catch (e) { failed.push(`${page.name}: ${e.message}`); continue; }
      onMeta += list.length;
      const mine = queue.filter(i => pageOf(i)?.id === page.id);
      ok += mine.filter(i => i.status === 'scheduled' && i.fbPostId && list.some(p => p.id === i.fbPostId)).length;
      const taken = new Set(mine.map(i => i.fbPostId).filter(Boolean));
      for (const i of mine) {
        // Bản cũ báo nhầm "đã bị huỷ ngoài app" cho video (mã video, không phải mã bài) → trả lại trạng thái đã hẹn.
        if (i.status === 'error' && i.fbPostId && !/_/.test(i.fbPostId) && /^Không còn trong lịch hẹn/.test(i.error || '') && i.at > Date.now()) { changes.set(i.id, { status: 'scheduled', error: '' }); continue; }
        if (i.fbPostId && i.status === 'scheduled') {
          const onList = list.find(p => p.id === i.fbPostId);
          if (onList?.at && Math.abs(onList.at - i.at) > 60e3) { changes.set(i.id, { at: onList.at }); moved++; } // đổi giờ ở Business Suite / điện thoại
          // Bài đã hẹn (có mã) mà Meta không còn và chưa tới giờ: đã bị huỷ ngoài app.
          // Chỉ xét mã bài dạng "page_post": video trả mã video, bài có nút nhắn tin hẹn qua máy chủ bot không nằm trong lịch Meta → không phải bị huỷ.
          if (i.at > Date.now() + 60e3 && /_/.test(i.fbPostId) && !i.viaServer && !onList) { changes.set(i.id, { status: 'error', error: 'Không còn trong lịch hẹn của Meta (đã bị huỷ ngoài app). Duyệt lại nếu muốn hẹn lại.' }); gone++; }
          continue;
        }
        if (!['scheduled', 'approved', 'error', 'missed', 'draft'].includes(i.status) || i.fbPostId) continue;
        const hit = matchOnMeta(i, list, taken);
        if (!hit) { if (i.status === 'scheduled' && i.at > Date.now()) unseen++; continue; }
        taken.add(hit.id); linked++;
        changes.set(i.id, { status: 'scheduled', fbPostId: hit.id, at: hit.at || i.at, viaBusinessSuite: false, viaServer: !!hit.server, pageKey: page.id, pageName: page.name,
          error: i.status === 'scheduled' ? '' : 'Đã có trên lịch hẹn của Meta — không hẹn lại để tránh đăng trùng.' });
      }
      const n = list.filter(p => !taken.has(p.id)).length;
      if (n) extra.push({ page, n });
    }
    if (changes.size) await DB.set(QUEUE, (await DB.get(QUEUE, [])).map(i => changes.has(i.id) ? { ...i, ...changes.get(i.id) } : i));
    if (!quiet || changes.size) {
      if (changes.size || !quiet) log(failed.length ? 'err' : 'ok', `Đối chiếu Meta (${pages.length} Page): Meta đang có ${onMeta} bài hẹn · ${ok} bài trong danh sách đã khớp sẵn${linked ? ` · vừa gắn thêm ${linked} bài` : ''}${moved ? `, ${moved} bài đã đổi giờ ngoài app` : ''}${gone ? `, ${gone} bài đã bị huỷ ngoài app` : ''}${unseen ? `, ${unseen} bài hẹn qua Business Suite chưa thấy trên lịch Meta (mở Business Suite › Bài đã lên lịch để kiểm tra)` : ''}.${failed.length ? ' Chưa đọc được: ' + failed.join('; ') : ''}`);
      if (!quiet && extra.length) { log('pending', `Trên Meta còn bài hẹn không có trong danh sách này: ${extra.map(x => `${x.page.name} (${x.n})`).join(', ')}. Nhớ tránh trùng nội dung với các bài đó.`); logLinks(extra.map(x => x.page)); }
      if (changes.size) refresh();
    }
  }
  App.planner.reconcile = reconcile;

  // Bấm Lên lịch 2 lần, hoặc bấm trong lúc đang lên lịch hàng loạt: chỉ một lượt được chạy cho mỗi bài.
  async function scheduleOne(item) {
    if (busyItems.has(item.id)) return 'skip';
    busyItems.add(item.id);
    // Đọc lại bài: trong lúc chờ các bài trước, bạn có thể đã sửa, bỏ duyệt hoặc xoá.
    try { await saved(); const i = (await DB.get(QUEUE, [])).find(x => x.id === item.id); return i?.status === 'approved' ? await scheduleItem(i) : 'skip'; }
    finally { busyItems.delete(item.id); }
  }
  const busyItems = new Set();
  async function scheduleItem(i) {
    if(i.aiGenerating)return patch(i.id,{status:'draft',error:'Chờ AI tạo và lưu ảnh xong trước khi duyệt.'});
    if(i.imageRequired&&!i.imageData)return patch(i.id,{status:'error',error:'Bài này cần có ảnh nhưng chưa nhận được ảnh. Bổ sung hoặc chuyển lại bản nháp có ảnh trước khi lên lịch.'});
    const page = pageOf(i);
    if (!page) return patch(i.id, { status: 'error', error: 'Không tìm thấy Page. Chọn lại Page cho bài.' });
    if (!String(i.text || '').trim() && !i.imageData) return patch(i.id, { status: 'error', error: 'Bài trống (chưa có nội dung). Viết nội dung hoặc để Studio AI điền rồi duyệt lại.' });
    if (!i.at || i.at < Date.now() + 600e3) return patch(i.id, { status: 'error', error: 'Giờ đăng phải sau hiện tại ít nhất 10 phút.' });
    // Chống đăng trùng: bài cùng nội dung đã hẹn trên Meta, hoặc đã hẹn/đăng trong danh sách này cho cùng Page.
    const queue = await DB.get(QUEUE, []);
    const twin = queue.find(x => x.id !== i.id && ['scheduled', 'posted', 'scheduling'].includes(x.status) && pageOf(x)?.id === page.id && sameText(x.text, i.text));
    if (twin) { await patch(i.id, { status: 'error', error: `Trùng nội dung với bài ${STATUS[twin.status][0].toLowerCase()}${twin.at ? ' lúc ' + fmtTime(twin.at) : ''} trong danh sách — sửa nội dung nếu vẫn muốn đăng.` }); return 'dup'; }
    let onMeta = null;
    try { onMeta = await metaScheduled(page, { fresh: true }); } catch {} // không đọc được thì vẫn hẹn (đã báo trong nhật ký đối chiếu)
    const taken = new Set(queue.map(x => x.fbPostId).filter(Boolean));
    const hit = onMeta && matchOnMeta(i, onMeta, taken);
    if (hit) {
      await patch(i.id, { status: 'scheduled', fbPostId: hit.id, at: hit.at || i.at, viaBusinessSuite: false, viaServer: !!hit.server, pageKey: page.id, pageName: page.name, error: 'Đã có trên lịch hẹn của Meta — không hẹn lại để tránh đăng trùng.' });
      return 'dup';
    }
    await patch(i.id, { status: 'scheduling' });
    App.plannerRunning?.add(i.id);
    try {
      const res = await App.publish(page, i.text, i.images?.length ? [i.imageData, ...i.images] : i.imageData, Math.floor(i.at / 1000), { messageButton: wantsButton(i) });
      await patch(i.id, { status: 'scheduled', fbPostId: res.post_id || res.id, viaBusinessSuite: !!res.viaBusinessSuite, viaServer: !!res.viaServer, pageKey: page.id, pageName: page.name, error: '' });
      metaCache.delete(page.id);
      return true;
    } catch (e) { await patch(i.id, { status: 'error', error: e.message }); return false; }
    finally { App.plannerRunning?.delete(i.id); }
  }
  // Kế hoạch tự động gọi được khi tab Lịch đăng chưa mở (chưa có ô nhật ký #plLog).
  // pageIds: chỉ lên lịch bài của các Page này (Kế hoạch tự động chọn Page riêng, không theo Page đang chọn trên giao diện).
  // Thêm bài vào hàng chờ Lịch đăng (Kế hoạch tự động: AI viết bài mới mỗi ngày). Chưa có giờ → lúc lên lịch tự xếp vào giờ trống của Page.
  App.planner.addItems = async items => { const q = await DB.get(QUEUE, []); for (const it of items) q.push({ id: uid('fs'), at: 0, createdAt: Date.now(), ...it }); await DB.set(QUEUE, q); if (App.current() === 'planner') App.tabs.planner?.refresh?.(); };
  App.planner.scheduleAll = async pageIds => { if (!$('plLog')) document.body.append(h('div', { id: 'plLog', hidden: true })); await scheduleAll(pageIds); return [...$('plLog').children].map(e => e.textContent).join(' · '); };
  let batchOn = false;
  const wantsButton = i => i.messageButton ?? !!App.planner?.messageButtonDefault;
  // Bài nhiều ảnh không gắn được nút: hỏi một lần cho cả loạt. Trả 'link' / 'leave' / '' (huỷ cả loạt).
  const askManyPhotos = (n, total) => new Promise(done => {
    const btn = (cls, textContent, v) => h('button', { type: 'button', className: 'btn ' + cls, textContent, onclick: () => { done(v); dlg.close(); } });
    const dlg = App.dialog(`${n} bài nhiều ảnh không gắn được nút`,
      h('p', { textContent: `${total > 1 ? `Trong ${total} bài sắp hẹn có ${n} bài nhiều ảnh` : 'Bài này có nhiều ảnh và'} đang bật nút Gửi tin nhắn. Hẹn kèm link Messenger ở cuối bài, hay để lại chưa đăng?` }),
      h('div', { className: 'row', style: 'justify-content:flex-end' }, btn('btn-ghost', 'Huỷ', ''), btn('btn-ghost', 'Để lại chưa đăng', 'leave'), btn('btn-primary', 'Đăng kèm link', 'link')));
    dlg.addEventListener('close', () => done(''));
  });
  // ask: bấm trên máy thì hỏi; Telegram / Kế hoạch tự động không có ai bấm nên đăng kèm link.
  async function scheduleAll(pageIds, ask = false) {
    if (batchOn) return log('pending', 'Đang lên lịch một đợt khác, đợi xong rồi bấm lại.');
    batchOn = true; if ($('plGo')) $('plGo').disabled = true;
    try { await runBatch(pageIds, ask); } finally { batchOn = false; if ($('plGo')) $('plGo').disabled = false; }
  }
  async function runBatch(pageIds, ask) {
    $('plLog').replaceChildren();
    const only = Array.isArray(pageIds) && pageIds.length ? new Set(pageIds.map(String)) : null;
    const left = new Set(); // bài nhiều ảnh được chọn để lại, vẫn ở trạng thái đã duyệt
    const wanted = async () => (await DB.get(QUEUE, [])).filter(i => i.status === 'approved' && !left.has(i.id) && (only ? only.has(String(pageOf(i)?.id)) : inSel(i)));
    let list = await wanted();
    if (!list.length) return log('err', 'Không có bài đã duyệt.');
    const many = ask ? list.filter(i => i.images?.length && wantsButton(i)) : [];
    if (many.length) {
      const how = await askManyPhotos(many.length, list.length);
      if (!how) return log('pending', 'Đã huỷ, chưa hẹn bài nào.');
      if (how === 'leave') {
        for (const i of many) left.add(i.id);
        log('pending', `Để lại ${many.length} bài nhiều ảnh, chưa đăng.`);
        list = await wanted();
        if (!list.length) return;
      }
    }
    // Bài chưa có giờ, giờ đã qua / sắp tới dưới 10 phút, hoặc ngày đó Page đã đủ số bài/ngày (tính cả bài hẹn trên Meta
    // và bài đã đăng hôm nay): tự xếp sang giờ/ngày trống tiếp theo thay vì báo lỗi hay đăng dồn.
    const stale = new Set(list.filter(i => pageOf(i) && (!i.at || i.at < Date.now() + 11 * 60e3)).map(i => i.id));
    {
      const s = await getSettings(), queue = await DB.get(QUEUE, []);
      for (const page of [...new Map(list.map(pageOf).filter(Boolean).map(p => [p.id, p])).values()]) {
        const per = cfgFor(s, page.id).perDay, count = new Map(), add = at => count.set(Pure.dayKeyOf(at), (count.get(Pure.dayKeyOf(at)) || 0) + 1);
        for (const b of await metaBusy(page, queue)) add(b.at);
        for (const i of queue) if (pageOf(i)?.id === page.id && i.at && ['scheduled', 'posted', 'scheduling'].includes(i.status)) add(i.at);
        for (const i of list.filter(x => pageOf(x)?.id === page.id && !stale.has(x.id)).sort((a, b) => a.at - b.at)) {
          if ((count.get(Pure.dayKeyOf(i.at)) || 0) >= per) stale.add(i.id); else add(i.at);
        }
      }
    }
    if (stale.size) {
      const queue = await DB.get(QUEUE, []), items = queue.filter(i => stale.has(i.id));
      for (const i of items) i.at = 0;
      const { n } = await assignTimes(await getSettings(), queue, items);
      for (const i of items) if (!i.at) Object.assign(i, { status: 'error', error: 'Không còn ngày trống (mỗi ngày đã đủ bài trên Meta / trong danh sách) trong các ngày đăng đã chọn. Chọn thêm ngày đăng hoặc tăng số bài/ngày.' });
      await patchMany(items);
      log('pending', `${n} bài đã qua giờ hoặc trùng ngày đã có bài (trên Meta / trong danh sách) được xếp sang giờ trống tiếp theo${n < items.length ? `, ${items.length - n} bài không còn chỗ` : ''}.`);
      list = await wanted();
      if (!list.length) return refresh();
    }
    let ok = 0, dup = 0, skip = 0;
    App.batchProgress?.start(list.map(i => ({ id: i.id, page: pageOf(i) || { name: i.pageName || 'Page' }, at: i.at, label: `${(pageOf(i)?.name || i.pageName || 'Page').slice(0, 40)} · ${i.at ? fmtTime(i.at) : 'chưa có giờ'}` })));
    try { for (const i of list) {
      App.batchProgress?.set(i.id, 'run');
      const done = await scheduleOne(i); if (done === true) ok++; else if (done === 'dup') dup++; else if (done === 'skip') skip++;
      const after = (await DB.get(QUEUE, [])).find(x => x.id === i.id);
      App.batchProgress?.set(i.id, done === true ? 'ok' : 'fail', done === true ? '' : (done === 'skip' ? 'Bỏ qua: bài đã bị xoá, bỏ duyệt hoặc đã lên lịch' : after?.error || 'Lỗi').slice(0, 140));
    } } finally { App.batchProgress?.end(); }
    const total = list.length - skip;
    log(ok + dup === total ? 'ok' : 'err', `Đã hẹn ${ok}/${total} bài trên Facebook.${dup ? ` Bỏ qua ${dup} bài trùng nội dung (đã có trên Meta hoặc trong danh sách).` : ''}${skip ? ` Bỏ qua ${skip} bài đã xoá hoặc bỏ duyệt.` : ''}${ok + dup < total ? ' Bài lỗi ghi rõ lý do bên dưới.' : ''}`);
    if (ok) logLinks(list.map(i => pageOf(i)).filter(Boolean));
    refresh();
  }
  async function approveAll() {
    await saved();
    const queue = await DB.get(QUEUE, []);
    // Giống nút "✓ Duyệt" của từng bài: cả bài nháp, bài lỗi, bài lỡ giờ (duyệt lại sau khi sửa lỗi).
    let n = 0;
    await DB.set(QUEUE, queue.map(i => ['draft', 'error', 'missed'].includes(i.status) && !(i.slot && !String(i.text || '').trim()) && !i.aiGenerating && (!i.imageRequired||!!i.imageData) && inSel(i) ? (n++, { ...i, status: 'approved', error: '' }) : i));
    $('plLog').replaceChildren(); log(n ? 'ok' : 'err', n ? `Đã duyệt ${n} bài (nháp và bài lỗi). Bấm "Lên lịch tất cả bài đã duyệt" để hẹn.` : 'Không có bài nháp hay bài lỗi nào để duyệt.');
    refresh();
  }
  // Xếp giờ trống (theo khung giờ, số bài/ngày, ngày đăng) cho các bài chưa có giờ trong queue; sửa thẳng item.at.
  async function assignTimes(s, queue, waiting) {
    const byKey = new Map();
    for (const i of waiting) { const k = pageOf(i).id; (byKey.get(k) || byKey.set(k, []).get(k)).push(i); }
    await ensureGolden(s, [...byKey.keys()]);
    // Bỏ ngày đăng đã qua (không còn hiện trên lịch chọn) để không xếp 0 bài mà không rõ lý do.
    const days = Pure.activeDays(s.days);
    if ((s.days || []).some(d => !days.includes(d))) { s.days = (s.days || []).filter(d => days.includes(d)); await DB.set(SETTINGS, { ...(await DB.get(SETTINGS, {})), days: s.days }); }
    const busy = (await Promise.all([...byKey.keys()].map(k => App.pageById(k) ? metaBusy(App.pageById(k), queue) : []))).flat();
    const live = [...queue.filter(i => i.at).map(i => ({ ...i, pageKey: pageOf(i)?.id || i.pageKey })), ...busy];
    const plan = Pure.planTimes([...byKey.keys()].map(key => ({ key, cfg: cfgFor(s, key) })), days, live).filter(p => p.at).sort((a, b) => a.at - b.at);
    let n = 0;
    for (const slot of plan) { const item = byKey.get(slot.key)?.shift(); if (item) { item.at = slot.at; n++; } }
    return { n, byKey, days };
  }
  App.planner.assignTimes = assignTimes;
  // Ghi giờ vừa xếp vào danh sách mới nhất: lúc chờ Meta trả lời có thể đã có bài thêm / xoá, không ghi đè cả danh sách cũ.
  async function patchMany(items) {
    const by = new Map(items.map(({ id, at, status, error }) => [id, { at, status, error }]));
    await saved(); await DB.set(QUEUE, (await DB.get(QUEUE, [])).map(i => by.has(i.id) ? { ...i, ...by.get(i.id) } : i));
  }

  async function autoTime() {
    $('plLog').replaceChildren();
    const s = await getSettings();
    const queue = await DB.get(QUEUE, []);
    // Mọi bài chưa hẹn trên Facebook (nháp, đã duyệt, lỗi, lỡ giờ) của Page đang chọn; bài đã có giờ thì hỏi trước khi xếp lại.
    let waiting = queue.filter(i => ['draft', 'approved', 'error', 'missed'].includes(i.status) && !i.aiGenerating && !(i.slot && !String(i.text || '').trim()) && pageOf(i) && App.isSelected(pageOf(i).id));
    if (!waiting.length) return log('err', 'Không có bài nào chưa hẹn trên Facebook để xếp giờ.');
    const timed = waiting.filter(i => i.at);
    if (timed.length && !confirm(`${timed.length} bài đã có giờ đăng. Xếp lại giờ cho cả những bài này?\n\nOK: xếp lại tất cả · Huỷ: chỉ xếp bài chưa có giờ`)) waiting = waiting.filter(i => !i.at);
    if (!waiting.length) return log('err', 'Không có bài nào chưa có giờ.');
    for (const i of waiting) { i.at = 0; if (['error', 'missed'].includes(i.status)) Object.assign(i, { status: 'approved', error: '' }); }
    const all = [...waiting], { n, byKey, days } = await assignTimes(s, queue, waiting);
    await patchMany(all);
    const left = [...byKey.values()].reduce((a, l) => a + l.length, 0);
    // Nói rõ lý do cho từng Page chưa xếp được (thiếu ngày trong tuần, khung giờ trống…), không chỉ báo chung chung.
    const why = [...byKey.entries()].filter(([, l]) => l.length).map(([key]) => {
      const cfg = cfgFor(s, key), name = App.pageById(key)?.name || key;
      if (!cfg.windows.length) return `${name}: khung giờ trống`;
      if (!cfg.weekdays?.length) return `${name}: chưa chọn ngày nào trong tuần (T2–CN)`;
      if (!days.some(d => cfg.weekdays.includes(new Date(d + 'T00:00').getDay()))) return `${name}: các ngày đăng đã chọn không rơi vào ngày trong tuần của Page này`;
      return `${name}: đã kín ${cfg.perDay} bài/ngày trong các ngày đã chọn`;
    });
    const goldenNote = [...byKey.keys()].filter(k => s.pages?.[k]?.goldenHours ?? s.goldenHours).map(k => `${App.pageById(k)?.name || k}: ${s.golden?.[k]?.windows || GOLDEN_FALLBACK + ' (giờ phổ biến)'}`);
    log(left ? 'pending' : 'ok', `Đã xếp giờ ${n} bài.${goldenNote.length ? ` Giờ vàng — ${goldenNote.join('; ')}.` : ''}${left ? ` Còn ${left} bài chưa có chỗ — ${why.join('; ')}. Chọn thêm ngày đăng, ngày trong tuần hoặc tăng số bài/ngày.` : ''}`);
    refresh();
  }

  // ── Khung giờ & ngày đăng ──────────────────────────────────
  function drawCfg(s) {
    const src = scope === 'default' ? s : (s.pages[scope] || { windows: s.windows, perDay: s.perDay, weekdays: [...s.weekdays] });
    const save = async change => {
      const next = await getSettings();
      if (scope === 'default') Object.assign(next, change); else next.pages[scope] = { ...(next.pages[scope] || { windows: next.windows, perDay: next.perDay, weekdays: [...next.weekdays] }), ...change };
      await DB.set(SETTINGS, next); refresh();
    };
    $('plCfg').replaceChildren(
      h('div', { className: 'card-head' }, h('h3', { className: 'card-title', textContent: 'Khung giờ & số bài' }),
        h('select', { style: 'width:auto;max-width:200px', onchange: e => { scope = e.target.value; refresh(); } },
          h('option', { value: 'default', textContent: 'Mặc định mọi Page' }), ...App.selected().map(p => h('option', { value: p.id, textContent: (s.pages[p.id] ? '★ ' : '') + p.name, selected: p.id === scope })))),
      h('label', { className: 'row', style: 'gap:8px;margin-bottom:8px' }, h('input', { type: 'checkbox', checked: !!(src.goldenHours ?? s.goldenHours), onchange: e => save({ goldenHours: e.target.checked }) }),
        '⭐ Đăng vào giờ vàng (giờ Page có nhiều tương tác nhất)'),
      (src.goldenHours ?? s.goldenHours) ? h('p', { className: 'hint', style: 'margin:-4px 0 8px' }, (() => {
        const keys = scope === 'default' ? App.selected().map(p => p.id) : [scope];
        const known = keys.map(k => s.golden?.[k] ? `${App.pageById(k)?.name || k}: ${s.golden[k].windows || GOLDEN_FALLBACK + ' (ít bài, dùng giờ phổ biến)'}` : '').filter(Boolean);
        return `Tính từ ~100 bài gần nhất (cảm xúc + 2×bình luận + 3×chia sẻ theo giờ đăng), cập nhật mỗi tuần khi bấm Xếp giờ tự động.${known.length ? ' ' + known.join(' · ') : ''}`;
      })()) : null,
      h('label', { className: 'field' }, (src.goldenHours ?? s.goldenHours) ? 'Khung giờ tương tác (không dùng khi bật giờ vàng)' : 'Khung giờ tương tác', h('input', { type: 'text', value: src.windows ?? s.windows, placeholder: Pure.DEFAULT_WINDOWS, disabled: !!(src.goldenHours ?? s.goldenHours),
        onchange: e => save({ windows: Pure.windowsLabel(Pure.parseWindows(e.target.value)) || Pure.DEFAULT_WINDOWS }) })),
      h('div', { className: 'row', style: 'margin-top:10px' },
        h('label', { className: 'row', style: 'gap:6px' }, 'Bài/ngày', h('select', { style: 'width:auto', onchange: e => save({ perDay: Number(e.target.value) }) },
          ...[1, 2, 3, 4, 5].map(n => h('option', { value: n, textContent: n, selected: Number(src.perDay) === n })))),
        h('div', { className: 'days' }, ...Pure.WEEKDAYS.map(([d, t]) => h('button', { type: 'button', className: 'chip', textContent: t, 'aria-pressed': String((src.weekdays || []).includes(d)),
          onclick: () => save({ weekdays: (src.weekdays || []).includes(d) ? src.weekdays.filter(x => x !== d) : [...(src.weekdays || []), d] }) })))),
      scope !== 'default' && s.pages[scope] ? h('button', { className: 'btn btn-ghost btn-sm', style: 'margin-top:10px', textContent: 'Bỏ cấu hình riêng (dùng mặc định)', onclick: async () => {
        const next = await getSettings(); delete next.pages[scope]; await DB.set(SETTINGS, next); refresh();
      } }) : null,
      scope === 'default' ? h('label', { className: 'row', style: 'gap:8px;margin-top:10px' }, h('input', { type: 'checkbox', checked: !!s.messageButton, onchange: async e => { const next = await getSettings(); next.messageButton = e.target.checked; await DB.set(SETTINGS, next); refresh(); } }),
        'Mặc định thêm nút Gửi tin nhắn cho bài mới lên lịch') : null,
      h('p', { className: 'hint', textContent: 'Giờ đăng chọn ngẫu nhiên trong khung, bước 5 phút; cùng Page cách nhau ≥ 1 giờ, khác Page cách nhau ≥ 15 phút (giống tiện ích).' }));
  }
  function drawDays(s) {
    const next = Array.from({ length: 21 }, (_, d) => Pure.dayKeyOf(Date.now() + d * 864e5));
    const toggle = async day => { const n = await getSettings(); n.days = n.days.includes(day) ? n.days.filter(x => x !== day) : [...n.days, day].sort(); await DB.set(SETTINGS, n); refresh(); };
    $('plDays').replaceChildren(
      h('div', { className: 'card-head' }, h('h3', { className: 'card-title', textContent: 'Ngày đăng' }),
        h('button', { className: 'btn btn-ghost btn-sm', textContent: 'Bỏ chọn', onclick: async () => { const n = await getSettings(); n.days = []; await DB.set(SETTINGS, n); refresh(); } })),
      h('div', { className: 'days' }, ...next.map(day => { const d = new Date(day + 'T00:00'); return h('button', { type: 'button', className: 'chip', 'aria-pressed': String(s.days.includes(day)),
        textContent: `${['CN', 'T2', 'T3', 'T4', 'T5', 'T6', 'T7'][d.getDay()]} ${d.getDate()}/${d.getMonth() + 1}`, onclick: () => toggle(day) }); })),
      h('p', { className: 'hint', textContent: 'Không chọn ngày nào = xếp trong 14 ngày tới, theo ngày trong tuần của từng Page.' }));
  }
})();
