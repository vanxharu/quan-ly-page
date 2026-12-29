/* Hộp thư (giống inbox-tab.js của tiện ích, nhưng đọc qua Graph API): một hoặc tất cả Page, lọc, thời gian khách chờ,
 * tự gắn nhãn theo lời khách (InboxRules), mẫu tin bằng nút "Mẫu" hoặc gõ "/", ảnh đính kèm, khung CRM, báo tin mới. */
(() => {
  const S = { filter: 'all', convs: [], conv: null, tpl: null, image: '', loading: 0, pics: new Map(), identities: new Map(), sending: false, more: new Map(), extra: new Map(), manual: {}, zconvs: [] };
  const draftKey = c => c?.other.id ? `inboxDraft:${c.page.id}|${c.other.id}` : '';
  function saveDraft(c = S.conv) {
    const key = draftKey(c);
    if (!key || !S.draftReady) return Promise.resolve();
    return DB.set(key, { text: $('ibText').value, image: S.image, updatedAt: Date.now() }).catch(() => {});
  }
  function updateSendState() {
    if ($('ibSend')) $('ibSend').disabled = S.sending || !S.conv?.other.id || !S.draftReady || (!($('ibText').value.trim()) && !S.image);
  }

  // Ảnh theo UID nhập tay: ưu tiên hơn ảnh Meta trả về. Link ảnh fbcdn hết hạn sau vài ngày nên lấy lại sau 2 ngày.
  DB.get(App.customerUidKey, {}).then(all => { S.manual = all || {}; for (const [key, v] of Object.entries(S.manual)) S.pics.set(key, v.url); }).catch(() => {});
  App.onLogin.push(async () => {
    const old = Object.entries(S.manual).filter(([, v]) => v.uid && !v.auto && Date.now() - (v.at || 0) > 2 * 864e5);
    for (const [key, v] of old) { S.manual[key] = { ...v, url: await App.uidPicture(v.uid), at: Date.now() }; S.pics.set(key, S.manual[key].url); }
    if (old.length) { await DB.set(App.customerUidKey, S.manual); paintPictures(); }
  });
  // App Windows: Graph chưa trả ảnh khách (VNPAGE chưa có Business Asset User Profile Access) → đọc ảnh + UID từ Business Suite (khung ẩn của app).
  // Graph đã trả ảnh (S.pics có sẵn) thì không mở Business Suite. Tự động chỉ khi Meta đang từ chối hồ sơ khách của Page
  // (VNPAGE đã có Business Asset User Profile Access); nút "Lấy avatar khách" vẫn chạy khi bạn bấm.
  // Chỉ chạy cho hội thoại bạn mở (và nút "Lấy avatar" cho danh sách), từng khách một.
  const autoPics = !!window.metaDesktop?.lookupProfile;
  let loginWarned = false;
  async function lookupFromMeta(c, { force = false } = {}) {
    const key = pictureKey(c), cur = S.manual[key];
    if (!autoPics || c.bs || !c.other.id || (cur && (!cur.auto || (!force && Date.now() - (cur.at || 0) < 2 * 864e5)))) return false;
    if (!cur && S.pics.get(key)) return false;
    if (!force && !(App.graphTraffic.profileDeniedUntil(String(c.page.id)) > Date.now())) return false;
    const r = await window.metaDesktop.lookupProfile({ pageId: String(c.page.id), psid: String(c.other.id), name: c.other.name || '' }).catch(e => ({ error: e.message }));
    if (r.error) {
      if (r.error === 'login' && !loginWarned) { loginWarned = true; toast('Mở menu "Hộp thư Meta" và đăng nhập Business Suite một lần để app tự lấy avatar khách.', 8000); }
      else if (!force) toast(`Chưa lấy được avatar ${c.other.name || ''} từ Business Suite (${r.error}). Menu Xem › "Lưu chẩn đoán Business Suite" rồi gửi file cho người hỗ trợ.`, 9000);
      return false;
    }
    if (!r.pic) return false;
    const all = await DB.get(App.customerUidKey, {});
    all[key] = S.manual[key] = { uid: r.uid || '', profileUrl: r.profileUrl || '', url: r.pic, at: Date.now(), auto: true };
    await DB.set(App.customerUidKey, all);
    S.pics.set(key, r.pic); paintPictures();
    if (S.conv && pictureKey(S.conv) === key) drawHead(S.conv);
    return true;
  }
  async function lookupList(btn) {
    const todo = S.convs.filter(c => !c.bs && !S.pics.get(pictureKey(c))).slice(0, 30);
    if (!todo.length) return toast('Danh sách đã có đủ avatar.');
    btn.disabled = true; let ok = 0;
    for (const [i, c] of todo.entries()) { btn.textContent = `Đang lấy ${i + 1}/${todo.length}…`; if (await lookupFromMeta(c, { force: true })) ok++; }
    btn.disabled = false; btn.textContent = 'Lấy avatar';
    toast(`Đã lấy avatar cho ${ok}/${todo.length} khách.`);
  }
  // Ô nhập ngay dưới tên khách (app Windows/Electron không hỗ trợ prompt()).
  function setCustomerUid(c) {
    const key = pictureKey(c);
    $('ibUidForm')?.remove();
    const input = h('input', { type: 'text', autocomplete: 'off', value: S.manual[key]?.uid || '', placeholder: 'UID số hoặc link facebook.com/profile.php?id=…', 'aria-label': 'UID Facebook của khách', style: 'flex:1;min-width:0' });
    const form = h('form', { id: 'ibUidForm', className: 'row', style: 'gap:6px;margin-top:8px;width:100%' }, input,
      h('button', { className: 'btn btn-primary btn-sm', textContent: 'Lưu' }),
      h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: 'Huỷ', onclick: () => form.remove() }));
    form.onsubmit = async e => { e.preventDefault(); form.querySelector('button').disabled = true; await saveCustomerUid(c, input.value); };
    $('ibTitle').append(form); input.focus(); input.select();
  }
  async function saveCustomerUid(c, text) {
    const key = pictureKey(c);
    const all = await DB.get(App.customerUidKey, {});
    if (!text.trim()) { delete all[key]; delete S.manual[key]; S.pics.delete(key); pictureChecked.delete(key); }
    else {
      const uid = App.parseFacebookUid(text);
      if (!uid) { $('ibUidForm')?.querySelector('button')?.removeAttribute('disabled'); return toast('Cần UID dạng số hoặc link có ?id=… (link dạng facebook.com/ten-rieng không đọc được UID).', 6000); }
      all[key] = S.manual[key] = { uid, url: await App.uidPicture(uid), at: Date.now() };
      S.pics.set(key, all[key].url);
    }
    await DB.set(App.customerUidKey, all);
    paintPictures(); drawHead(c);
    if (!text.trim()) queuePics([c]);
  }
  const settings = async () => InboxRules.withDefaults(await DB.get(InboxRules.SETTINGS_KEY));
  const normalizeConversation = (page, c) => {
    const other = c.participants?.data?.find(u => String(u.id) !== String(page.id)) || {};
    if(App.noteCustomerConversation?.(page,c,other))refreshPictureEvidence({page,other});
    const last = c.messages?.data?.[0];
    const fromCustomer = last ? String(last.from?.id) !== String(page.id) : true, lastAt = new Date(last?.created_time || c.updated_time).getTime();
    // Facebook giữ số chưa đọc cả khi bot / shop đã trả lời qua API, hoặc bạn đã mở khách trong app: chỉ tính khi tin cuối là của khách và chưa xem.
    const unread_count = fromCustomer && (appRead.get(c.id) || 0) < lastAt ? c.unread_count || 0 : 0;
    return { ...c, page, other, fromCustomer, unread_count, lastAt, key: App.crmKey(page.id, other.name) };
  };

  const CONV_FIELDS = 'id,updated_time,snippet,unread_count,participants,messages.limit(1){from,created_time}';
  const cacheKey = page => `inboxConversationCacheV1:${page.id}`;
  const fetchedKey = page => `inboxFetchedV1:${page.id}`;
  const REFRESH_LIMIT = 25, FIRST_LIMIT = 50, CACHE_MAX = 150, DIRTY_GAP = 10e3;
  const dirty = new Set();
  const toList = (page, data, after = '') => { const list = (data || []).map(c => normalizeConversation(page, c)); list.after = after; return list; };
  // Gọi Facebook lấy hội thoại. `after` là con trỏ phân trang (không chứa token), dùng cho "Tải thêm".
  async function fetchConvs(page, limit = FIRST_LIMIT, after = '', { low = false } = {}) {
    // Lỗi mã 1/2 ("unexpected error, retry later") của Facebook thường do lấy quá nhiều một lần: thử lại, mỗi lần ít hội thoại hơn.
    let res;
    for (const n of [...new Set([limit, 25, 10].filter(x => x <= limit))]) {
      try { res = await api(`/${page.id}/conversations`, { platform: 'messenger', limit: n, fields: CONV_FIELDS, ...(after ? { after } : {}) }, 'GET', page.access_token, { low }); break; }
      catch (e) { if (![1, 2].includes(Number(e.code)) || n === 10 || n === Math.min(limit, 10)) throw e; await new Promise(r => setTimeout(r, 1200)); }
    }
    const data = res.data || [], cursor = res.paging?.next ? res.paging?.cursors?.after || '' : '';
    // Bản lưu dùng chung mọi tab: gộp theo ID, chỉ dữ liệu hội thoại (không token, không URL phân trang).
    const cache = await DB.get(cacheKey(page), {}).catch(() => ({}));
    const merged = [...new Map([...data, ...(Array.isArray(cache.data) ? cache.data : [])].map(c => [c.id, c])).values()]
      .sort((a, b) => new Date(b.updated_time) - new Date(a.updated_time)).slice(0, CACHE_MAX);
    await DB.set(cacheKey(page), { at: Date.now(), data: merged, after: after ? cache.after || '' : cursor }).catch(() => {});
    return toList(page, data, cursor);
  }
  // Lấy hội thoại của một Page qua bản lưu chung: tab nào vừa gọi Facebook thì tab khác, Hộp thư và báo tin mới
  // dùng lại kết quả, không gọi trùng. Page có webhook báo tin mới (dirty) được tải lại ngay.
  async function convsFor(page, { maxAge = 60e3, force = false, low = true } = {}) {
    const now = Date.now(), last = Number(local.get(fetchedKey(page))) || 0;
    const cache = await DB.get(cacheKey(page), {}).catch(() => ({}));
    const hasCache = Array.isArray(cache.data) && cache.at;
    const wantFresh = force || !hasCache || now - last >= maxAge || (dirty.has(page.id) && now - last >= DIRTY_GAP);
    const blocked = (App.graphTraffic?.blockedUntil?.(page.id) || 0) > now;
    if (hasCache && (!wantFresh || blocked)) return Object.assign(toList(page, cache.data, cache.after || ''), { cached: true, blockedUntil: blocked ? App.graphTraffic.blockedUntil(page.id) : 0 });
    // Giữ chỗ trước khi gọi để tab khác cùng lúc không gọi trùng.
    local.set(fetchedKey(page), String(now));
    try {
      let got = await fetchConvs(page, hasCache ? REFRESH_LIMIT : FIRST_LIMIT, '', { low: low && hasCache });
      // Lâu không mở app, có hơn 25 hội thoại mới: đọc tiếp tới khi gặp phần đã lưu, không thì danh sách hụt một đoạn ở giữa.
      const known = hasCache ? Math.max(0, ...cache.data.map(c => Date.parse(c.updated_time) || 0)) : Infinity;
      for (let i = 0; i < 3 && got.after && Date.parse(got.at(-1)?.updated_time) > known; i++) got = await fetchConvs(page, FIRST_LIMIT, got.after, { low });
      dirty.delete(page.id);
    } catch (e) {
      if (!e.rateLimited && e.code !== 'BACKGROUND_PAUSED') local.set(fetchedKey(page), String(last));
      if (!hasCache) throw e;
      if (e.code !== 'BACKGROUND_PAUSED') throw Object.assign(e, { cache: toList(page, cache.data, cache.after || '') });
    }
    const fresh = await DB.get(cacheKey(page), {}).catch(() => ({}));
    return toList(page, fresh.data, fresh.after || '');
  }
  App.inbox = { fetchConvs, convsFor };
  // Mở hội thoại của một khách (từ Khách hàng, Tổng quan…): thêm Page đó vào danh sách đang chọn nếu chưa có.
  App.openConversation = (pageId, name) => {
    S.pending = name;
    if (App.pageById(pageId) && !App.isSelected(pageId)) App.setSelected([...App.selected().map(p => p.id), String(pageId)]);
    App.show('inbox');
  };

  App.tab('inbox', {
    mount(el) {
      const picker = App.templates.picker(t => pickTemplate(t));
      S.picker = picker;
      el.append(h('div', { className: 'split', dataset: { cview: 'chat' } },
        h('div', { className: 'card' },
          // Kiểu Teams: tiêu đề "Trò chuyện" + nút biểu tượng (Mẫu tin, Khách hàng, Gửi hàng loạt, tải lại).
          h('div', { className: 'tm-lhead' }, h('h2', { textContent: 'Trò chuyện' }),
            ...[['templates', 'i-tpl', 'Mẫu tin'], ['crm', 'i-user', 'Khách hàng'], ['bulk', 'i-send', 'Gửi hàng loạt']].map(([t, ic, label]) =>
              h('button', { type: 'button', className: 'icon-btn', title: label, 'aria-label': label, onclick: () => App.show(t) }, icon(ic))),
            h('button', { type: 'button', className: 'icon-btn', title: 'Tải lại hội thoại', 'aria-label': 'Tải lại hội thoại', onclick: () => load(false, { force: true }) }, icon('i-sync'))),
          h('div', { className: 'card-head inbox-search-row' },
            h('input', { type: 'search', id: 'ibSearch', 'aria-label': 'Tìm hội thoại', placeholder: 'Tìm khách hoặc nội dung tin…', oninput: later(() => drawList()) }),
            h('button', { className: 'icon-btn', title: 'Tải lại hội thoại', 'aria-label': 'Tải lại hội thoại', onclick: () => load(false, { force: true }) }, icon('i-sync'))),
          h('div', { className: 'ib-stages', id: 'ibStage', role: 'group', 'aria-label': 'Lọc khách theo giai đoạn chốt đơn' }),
          h('div', { className: 'ib-toolbar' },
            h('div', { className: 'chips', id: 'ibFilter' }, ...[['all', 'Tất cả'], ['unread', 'Chưa đọc'], ['unanswered', 'Chưa trả lời'], ['today', 'Hôm nay']].map(([f, t]) =>
              h('button', { className: 'chip', dataset: { f }, textContent: t, 'aria-pressed': String(f === S.filter), onclick: () => { S.filter = f; drawList(); } })),
              h('button', { type: 'button', className: 'tm-fold', title: 'Thêm bộ lọc (nền tảng, nhãn)', 'aria-label': 'Thêm bộ lọc', textContent: '▾', onclick: e => e.currentTarget.closest('.ib-toolbar').classList.toggle('open') })),
            h('div', { className: 'ib-plats', id: 'ibPlat', role: 'group', 'aria-label': 'Lọc theo nền tảng' }, ...['all', 'bs', 'zalo'].map(k =>
              h('button', { type: 'button', className: 'ib-plat', dataset: { p: k }, title: k === 'all' ? 'Mọi nền tảng' : 'Chỉ ' + PLAT[k].name, 'aria-pressed': String((S.plat || 'all') === k),
                onclick: () => { S.plat = k; local.set('inboxPlat', k); drawList(); } }, k === 'all' ? 'Tất cả' : platLogo(k, 16)))),
            h('select', { id: 'ibLabel', 'aria-label': 'Lọc theo nhãn', onchange: () => drawList() }),
            h('details', { className: 'ib-menu' },
              h('summary', { title: 'Thêm', 'aria-label': 'Thêm' }, '⋯'),
              h('div', { className: 'ib-menu-pop' },
                window.metaDesktop?.listThreads ? h('div', { className: 'ib-src', title: 'Nguồn đọc tin Messenger · Business Suite: đọc như hộp thư Meta, trả lời được cả tin quá 7 ngày. API: đọc và trả lời qua API.' },
                  h('span', {}, 'Nguồn tin'), ...['bs', 'api'].map(v => h('button', { type: 'button', className: 'ib-plat', 'aria-label': v === 'bs' ? 'Business Suite' : 'API', 'aria-pressed': String(v === 'bs' ? bsFirst() : !bsFirst()), title: v === 'bs' ? 'Đọc qua Business Suite' : 'Đọc qua API',
                    onclick: e => { if ((v === 'bs') === bsFirst()) return; local.set('inboxSourceV3', v); e.currentTarget.parentElement.querySelectorAll('button').forEach(b => b.setAttribute('aria-pressed', String(b === e.currentTarget))); S.convs = []; S.more.clear(); load(false, { force: true }); } }, v === 'bs' ? platLogo('bs', 18) : 'API'))) : null,
                window.metaDesktop?.openZalo ? h('button', { type: 'button', title: 'Mở Zalo Web (Zalo cá nhân) ở cột phải · Ctrl+Shift+Z', onclick: () => window.metaDesktop.openZalo() }, 'Mở Zalo') : null,
                window.metaDesktop?.resetZalo ? h('button', { type: 'button', title: 'Zalo Web treo "Đang đăng nhập…": xoá phiên Zalo trong app rồi quét QR lại', onclick: () => { if (confirm('Đăng nhập lại Zalo?\n\nApp xoá phiên Zalo Web trong app (không ảnh hưởng Zalo trên điện thoại), bạn quét mã QR lại.')) window.metaDesktop.resetZalo(true); } }, 'Đăng nhập lại Zalo') : null,
                window.metaDesktop?.lookupProfile ? h('button',{type:'button',textContent:'Lấy avatar khách',title:'Đọc avatar + UID khách từ Business Suite (từng khách, tối đa 30)',onclick:e=>lookupList(e.currentTarget)}) : null,
                h('button',{type:'button',textContent:'Báo lỗi ảnh',title:'Tải báo lỗi ảnh khách trên phiên hiện tại',onclick:downloadAvatarDiagnostic})))),
          h('div', { className: 'list', id: 'ibList' }),
          h('button', { type: 'button', className: 'ib-more', id: 'ibMore', hidden: true, textContent: 'Tải thêm hội thoại', onclick: loadMore })),
        h('div', { className: 'card' },
          h('div', { className: 'card-head' },
            // Cửa sổ hẹp: 1 màn hình — nút ← về danh sách khách; nút ⋯ mở / gập thanh CRM (Giai đoạn / Đơn / nhãn).
            h('button', { type: 'button', className: 'icon-btn ib-back', title: 'Về danh sách khách', 'aria-label': 'Về danh sách khách', textContent: '←', onclick: () => setPane('list') }),
            h('h3', { className: 'card-title', id: 'ibTitle', textContent: 'Chưa chọn hội thoại' }),
            // Kiểu Teams: Trò chuyện | Đơn & dịch vụ (thanh khách hàng: giai đoạn, nhãn, ghi chú, báo giá, đơn của khách).
            h('div', { className: 'tm-ctabs', id: 'ibCTabs', role: 'tablist', hidden: true },
              h('button', { type: 'button', role: 'tab', dataset: { v: 'chat' }, 'aria-selected': 'true', onclick: () => setCView('chat') }, 'Trò chuyện'),
              h('button', { type: 'button', role: 'tab', dataset: { v: 'crm' }, 'aria-selected': 'false', onclick: () => setCView('crm') }, 'Đơn & dịch vụ', h('span', { className: 'tm-ctab-n', id: 'ibCTabN', hidden: true }))),
            window.metaDesktop?.miniOpen ? h('button', { type: 'button', className: 'icon-btn ib-mini-btn', id: 'ibMiniBtn', hidden: true, title: 'Tách ra cửa sổ chat nhỏ (nổi trên mọi ứng dụng)', 'aria-label': 'Mở cửa sổ chat nhỏ', textContent: '⧉',
              onclick: () => { S.miniOn = true; window.metaDesktop.miniOpen(); pushMini(true); } }) : null,
            h('button', { type: 'button', className: 'icon-btn ib-crm-toggle', title: 'Giai đoạn · Đơn · Nhãn', 'aria-label': 'Hiện thanh khách hàng', textContent: '⋯', onclick: e => { const sp = e.currentTarget.closest('.split'); sp.classList.toggle('crm-open'); } }),
            h('span', { id: 'ibTools', className: 'row', style: 'gap:6px;flex-wrap:nowrap;margin-left:auto' }),
            h('button', { className: 'icon-btn', id: 'ibReload', hidden: true, 'aria-label': 'Đọc lại tin', title: 'Đọc lại tin của hội thoại', onclick: () => S.conv && (S.conv.bs ? openBs(S.conv, { silent: true }) : openConv(S.conv)) }, icon('i-sync'))),
          h('div', { className: 'thread-wrap' }, h('div', { className: 'thread', id: 'ibThread' }, empty('Chọn một hội thoại bên trái để xem tin nhắn.')),
            h('button', { type: 'button', className: 'ib-newmsg', id: 'ibNewMsg', hidden: true, textContent: '↓ Tin mới', onclick: () => toBottom(true) })),
          h('div', { id: 'ibCrm', className: 'crm', hidden: true }),
          h('div', { className: 'composer' },
            h('div', { className: 'ib-bulk ib-warr', id: 'ibWarr', hidden: true }),
            h('div', { className: 'ib-bulk ib-duk', id: 'ibDuk', hidden: true }),
            h('div', { className: 'ib-bulk ib-duk', id: 'ibLink', hidden: true }),
            h('div', { className: 'ib-bulk', id: 'ibBulk', hidden: true }),
            h('div', { id: 'ibOrder', hidden: true }),
            h('div', { className: 'popover', id: 'ibPicker', hidden: true }, picker.el),
            h('div', { className: 'attach', id: 'ibAttach', hidden: true }),
            h('div', { className: 'ib-reply', id: 'ibReply', hidden: true }),
            h('div', { id: 'ibWindow', className: 'status', hidden: true, style: 'margin-bottom:6px' }),
            h('div', { className: 'ib-ai', id: 'ibAi', hidden: true }),
            h('div', { className: 'composer-row' },
              h('button', { className: 'tpl-btn', id: 'ibTplBtn', title: 'Mẫu tin (gõ / trong ô nhập)', 'aria-label': 'Mẫu tin', onclick: () => togglePicker() }, icon('i-tpl')),
              h('label', { className: 'tpl-btn', title: 'Đính kèm ảnh', 'aria-label': 'Đính kèm ảnh' }, icon('i-clip'), h('input', { type: 'file', accept: 'image/*', hidden: true, onclick: e => { e.target.accept = S.conv?.api ? '*/*' : 'image/*'; }, onchange: async e => {
                const c = S.conv, f = e.target.files[0];
                // Zalo qua API: gửi thẳng video / tệp (PDF, Excel, Word, ZIP…); ảnh vẫn vào ô soạn như thường.
                if (f && c?.api && !/^image\//.test(f.type)) { e.target.value = ''; if (f.size > 50e6) return toast('Tệp quá 50 MB, Zalo không nhận.');
                  toast('Đang gửi ' + f.name + '…'); const r = await window.metaDesktop.sendThread({ pageId: 'zalo', uid: c.uid, file: await fileToDataUrl(f), fileName: f.name }).catch(x => ({ error: x.message }));
                  if (r?.error) toast(r.error, 6000); else if (S.conv === c) openBs(c, { silent: true }).catch(() => {}); return; }
                if (f) { const image = await fileToDataUrl(f); if (draftKey(S.conv) === draftKey(c)) { S.image = image; drawAttach(); saveDraft(); } }
                e.target.value = '';
              } })),
              App.services ? h('button', { type: 'button', className: 'tpl-btn ib-order-btn', id: 'ibOrderBtn', title: 'Tạo đơn dịch vụ cho khách này (mở khung bên trái, vẫn xem được tin nhắn)', disabled: true,
                onclick: () => { const c = S.conv; if (c) App.services.createDialog({ page: c.page, key: c.key, name: c.other.name || '', messages: S.messages, dock: true }); } }, icon('i-receipt')) : null,
              App.services ? h('button', { type: 'button', className: 'tpl-btn ib-order-btn', id: 'ibWarrBtn', title: 'Bảo hành đơn cũ của khách này (nhớ máy chủ, link, số lượng đã đặt)', 'aria-label': 'Bảo hành đơn cũ', disabled: true,
                onclick: () => { const c = S.conv; if (c) App.services.warrantyDialog({ page: c.page, key: c.key, name: c.other.name || '', messages: S.messages }); } }, icon('i-shield')) : null,
              h('button', { type: 'button', className: 'tpl-btn ib-ai-btn', id: 'ibAiBtn', title: 'Gợi ý trả lời bằng AI (ChatGPT trong app)', 'aria-label': 'Gợi ý trả lời bằng AI', onclick: () => aiSuggest() }, icon('i-spark')),
              h('textarea', { id: 'ibText', 'aria-label': 'Nội dung trả lời', placeholder: 'Nhập tin trả lời… (gõ / để chọn mẫu)', title: 'Enter gửi · Shift+Enter xuống dòng · / chọn mẫu · quá 24 giờ: tự gửi kèm thẻ Nhân viên trả lời (tới 7 ngày)', rows: 1, disabled: true, oninput: onType, onkeydown: onKey }),
              h('button', { className: 'send-btn', id: 'ibSend', disabled: true, 'aria-label': 'Gửi', onclick: send }, icon('i-send')))))));
      // Menu ⋯: bấm ra ngoài hoặc chọn một mục thì đóng.
      document.addEventListener('click', e => { const m = el.querySelector('.ib-menu'); if (m?.open && (!m.contains(e.target) || e.target.closest('.ib-menu-pop button'))) m.open = false; });
    },
    refresh() { load(S.convs.length > 0); }
  });
  App.onPageChange.push(() => { saveDraft(); S.conv = null; S.more.clear(); S.extra.clear(); resetThread(); });

  // Khoảng làm mới danh sách khi đang xem Hộp thư; Page đã nối webhook máy chủ thì thưa hơn (tin mới được báo ngay).
  // App Windows: mặc định đọc / gửi tin qua Business Suite (khung ẩn) như gõ tay trong hộp thư Meta, gửi được cả tin quá hạn mà API
  // không cho. Business Suite chưa đăng nhập thì dùng Graph API. Chọn "Nguồn tin › API" để không mở Business Suite ngầm
  // (ít nguy cơ checkpoint tài khoản cá nhân hơn). Mỗi Page đọc lại tối đa 1 lần/phút.
  const bsCache = new Map(), bsNotified = new Map();
  let bsLoginWarned = false;
  const bsFirst = () => !!window.metaDesktop?.listThreads && local.get('inboxSourceV3') !== 'api';
  // Giờ Business Suite ghi dạng chữ ("5 phút", "14:20", "Th 3", "12 thg 11") → mốc thời gian để xếp chung với Page khác.
  function bsTime(text, now = Date.now()) {
    const t = String(text || '').trim().toLowerCase();
    if (/^(vừa xong|now|just now)$/.test(t)) return now;
    if (/^(hôm qua|yesterday)$/.test(t)) return now - 864e5;
    { // thứ trong tuần: "Thứ 6", "Thứ Sáu", "Chủ nhật", "Fri"
      const wd = { hai: 1, ba: 2, 'tư': 3, 'năm': 4, 'sáu': 5, 'bảy': 6, mon: 1, tue: 2, wed: 3, thu: 4, fri: 5, sat: 6, sun: 0 };
      let want = null, w;
      if ((w = t.match(/^(?:thứ|th|t)\s?([2-7])$/))) want = w[1] - 1;
      else if ((w = t.match(/^thứ\s+(hai|ba|tư|năm|sáu|bảy)$/))) want = wd[w[1]];
      else if (/^(chủ nhật|cn)$/.test(t)) want = 0;
      else if ((w = t.match(/^(mon|tue|wed|thu|fri|sat|sun)[a-z]*$/))) want = wd[w[1]];
      if (want != null) { const d = new Date(now); d.setHours(12, 0, 0, 0); d.setDate(d.getDate() - (((d.getDay() - want) + 7) % 7 || 7)); return d.getTime(); }
    }
    { const mon = { jan: 1, feb: 2, mar: 3, apr: 4, may: 5, jun: 6, jul: 7, aug: 8, sep: 9, oct: 10, nov: 11, dec: 12 }, w = t.match(/^([a-z]{3})\s+(\d{1,2})(?:,\s*(\d{4}))?$/);
      if (w && mon[w[1]]) { const d = new Date(now); let at = new Date(w[3] ? +w[3] : d.getFullYear(), mon[w[1]] - 1, +w[2], 12).getTime(); if (!w[3] && at > now) at = new Date(d.getFullYear() - 1, mon[w[1]] - 1, +w[2], 12).getTime(); return at; } }
    let m = t.match(/^(\d+)\s*(giây|phút|giờ|ngày|tuần|tháng|năm|[smhdwy])$/);
    if (m) return now - m[1] * ({ 'giây': 1, s: 1, 'phút': 60, m: 60, 'giờ': 3600, h: 3600, 'ngày': 86400, d: 86400, 'tuần': 604800, w: 604800, 'tháng': 2592000, 'năm': 31536000, y: 31536000 }[m[2]]) * 1000;
    const d = new Date(now);
    if ((m = t.match(/^(\d{1,2}):(\d{2})\s*([ap]m)$/))) { const hh = (+m[1] % 12) + (m[3] === 'pm' ? 12 : 0); d.setHours(hh, +m[2], 0, 0); return d.getTime() > now ? d.getTime() - 864e5 : d.getTime(); }
    if ((m = t.match(/^(\d{1,2}):(\d{2})$/))) { d.setHours(+m[1], +m[2], 0, 0); return d.getTime() > now ? d.getTime() - 864e5 : d.getTime(); }
    if ((m = t.match(/^(?:th\s?([2-7])|(cn))$/))) { const want = m[2] ? 0 : m[1] - 1; d.setHours(12, 0, 0, 0); d.setDate(d.getDate() - (((d.getDay() - want) + 7) % 7 || 7)); return d.getTime(); }
    if ((m = t.match(/^(\d{1,2})(?:\s*(?:thg|tháng)\s*|\/)(\d{1,2})(?:(?:\/|,\s*)(\d{2,4}))?$/))) {
      const y = m[3] ? (m[3].length === 2 ? 2000 + +m[3] : +m[3]) : d.getFullYear();
      let at = new Date(y, m[2] - 1, +m[1], 12).getTime();
      if (!m[3] && at > now) at = new Date(y - 1, m[2] - 1, +m[1], 12).getTime();
      return at;
    }
    return null;
  }
  // Dòng danh sách Business Suite → hội thoại trong app.
  // Nhãn giai đoạn của Business Suite bị đọc nhầm thành tin cuối (vd "Đã chu..." = "Đã chuyển đổi"): bỏ, dùng tin cuối đã biết.
  const BS_CHIPS = ['hôm nay', 'hôm qua', 'today', 'yesterday', 'ai đang phản hồi', 'ai đã chuyển', 'trao đổi thêm', 'đã chuyển đổi', 'khách hàng mới', 'tiếp nhận', 'đủ tiêu chuẩn', 'không hoạt động', 'ordered', 'intake', 'qualified', 'converted'];
  const bsChip = t => { const s = String(t || '').trim().toLowerCase(), cut = s.replace(/\s*(…|\.{3})$/, '');
    return !!s && BS_CHIPS.some(c => c === s || (cut !== s && cut.length >= 2 && c.startsWith(cut))); };
  const lastSaid = id => { const m = (bsMsgCache.get(id)?.messages || []).filter(x => !x.sep && (x.text || x.pic)).pop(); return m ? (m.mine ? 'Bạn: ' : '') + (m.text || 'Đã gửi một ảnh.') : ''; };
  // ── Số tin chưa đọc (Business Suite) ──
  // Mất số khi: Page đã trả lời · bạn đã mở khách trong app (không có tin mới hơn) · Page đã đọc ở nơi khác (điện thoại, Business Suite, cột Meta).
  // Còn lại giữ số lớn nhất đã biết: đọc lại danh sách (khung ẩn có thể làm Business Suite coi là đã xem) không làm mất số.
  const appRead = new Map(Object.entries((() => { try { return JSON.parse(localStorage.getItem('bsAppRead') || '{}'); } catch { return {}; } })()));
  const markAppRead = (id, at) => { if (!id || !at || (appRead.get(id) || 0) >= at) return; appRead.set(id, at);
    if (appRead.size > 600) [...appRead.keys()].slice(0, appRead.size - 500).forEach(k => appRead.delete(k));
    try { localStorage.setItem('bsAppRead', JSON.stringify(Object.fromEntries(appRead))); } catch {} };
  function unreadOf(id, row, at) {
    if (/^(bạn|you)\s*:/i.test(row.snippet || '')) { unreadHold.delete(id); return 0; }
    if ((appRead.get(id) || 0) >= at - 1000 || (row.readAt && row.readAt >= at - 1000)) { unreadHold.delete(id); return 0; }
    const prev = S.convs.find(x => x.id === id), keep = prev && Math.abs((prev.lastAt || 0) - at) < 5000 ? prev.unread_count || 0 : 0;
    return Math.max(row.unread ? Math.max(1, Number(row.unread) || 1) : 0, unreadHold.get(id) || 0, keep);
  }
  App.inbox.bsRead = (id, at) => {
    const row = S.convs.find(x => x.id === 'bs:' + id); if (!row) return;
    row.readAt = at;
    if (at >= (row.lastAt || 0) - 1000 && row.unread_count) { row.unread_count = 0; unreadHold.delete(row.id); if (App.current() === 'inbox') drawList(); }
  };
  function bsConvs(p, rows, base = Date.now()) {
    let prev = base + 1000;
    for (const row of rows) if (bsChip(row.snippet)) { const id = `bs:${p.id}:${row.uid}`, old = S.convs.find(x => x.id === id)?.snippet;
      row.snippet = old && !bsChip(old) ? old : lastSaid(id); }
    return rows.map((row, i) => {
      // Dùng đúng mốc giờ của từng dòng (dòng ghim / hội thoại Meta AI ở đầu có thể cũ hơn các dòng dưới, không được kéo cả danh sách lùi theo).
      // Dòng không có giờ: ngay sau dòng trước. Cùng mốc (vd cùng "Thứ Sáu") thì trừ vài mili giây để giữ thứ tự của Business Suite.
      const t = row.at ? Number(row.at) : bsTime(row.time, base); // dữ liệu gốc có giờ chính xác
      let at = t != null ? t - i : prev - 1000;
      // Danh sách đọc từ màn hình (giờ gần đúng): tin cuối không đổi thì giữ mốc giờ cũ → dòng không đổi chỗ qua lại mỗi lần đọc lại.
      const was = !row.at && S.convs.find(x => x.id === `bs:${p.id}:${row.uid}`); if (was && was.lastAt && was.snippet === row.snippet) at = was.lastAt;
      prev = at;
      const c = { id: `bs:${p.id}:${row.uid}`, bs: true, uid: row.uid, page: p, other: { id: 'bs' + row.uid, name: row.name },
        snippet: row.snippet, timeText: row.time, updated_time: new Date(at).toISOString(),
        unread_count: unreadOf(`bs:${p.id}:${row.uid}`, row, at),
        // Nhãn CRM ghép theo Page + tên khách (giống hội thoại đọc qua API); tin cuối "Bạn: …" là Page đã trả lời.
        key: App.crmKey(p.id, row.name), lastAt: at, readAt: row.readAt || 0, fromCustomer: !/^(bạn|you)\s*:/i.test(row.snippet) };
      if (row.pic) S.pics.set(pictureKey(c), row.pic);
      return c;
    });
  }
  // Danh sách đã đọc lần trước (lưu máy, tối đa 3 ngày): hiện ngay khi mở Hộp thư, trong lúc khung ẩn đọc bản mới.
  async function bsSaved(p) {
    const hit = bsCache.get(p.id); if (hit) return hit.list;
    const d = await DB.get('bsList:' + p.id, null).catch(() => null);
    return d?.rows?.length && Date.now() - d.at < 3 * 864e5 ? bsConvs(p, d.rows, d.at) : [];
  }
  // Đọc trước tin của 5 khách mới nhất mỗi Page (chạy nền trong khung ẩn của Page đó): bấm vào khách là hiện tin ngay.
  // Chỉ đọc lại khách có tin cuối đổi. Xong thì mở lại hội thoại bạn đang xem (nếu cùng Page) để vẫn theo dõi trực tiếp.
  const prefetching = new Set(), pf = { todo: 0, done: 0, timer: 0 };
  // Thanh nhỏ trên danh sách: "Đang đọc trước tin 3/12…" → "✓ Đã đọc trước tin 12 khách" (tự ẩn sau 4 giây).
  function pfBar() {
    const list = $('ibList'); if (!list) return;
    let bar = $('ibPf');
    if (!bar) { bar = h('div', { id: 'ibPf', className: 'ib-pf' }, h('span'), h('i')); list.before(bar); }
    const say = (t, pct) => { bar.firstChild.textContent = t; bar.lastChild.style.width = pct + '%'; };
    clearTimeout(pf.timer);
    if (pf.done < pf.todo) { bar.style.opacity = '1'; bar.hidden = false; say(`Đang đọc trước ${pf.done}/${pf.todo}`, Math.round(pf.done / pf.todo * 100)); return; }
    if (!pf.todo) { bar.hidden = true; return; }
    bar.style.opacity = '1'; bar.hidden = false; say(`✓ Đã đọc trước ${pf.done} khách`, 100);
    pf.timer = setTimeout(() => { bar.style.opacity = '0'; pf.timer = setTimeout(() => { bar.hidden = true; pf.todo = pf.done = 0; }, 400); }, 4000);
  }
  // Khách vừa nhắn (tin mới từ dữ liệu gốc) → đọc trước hội thoại đó ngay ở nền, lúc bạn bấm vào là tin đã có sẵn.
  // Gộp các tin dồn dập trong 1,5 giây; khách đang mở thì đã tự cập nhật nên bỏ qua.
  const hotQ = new Map(); let hotT = 0, hotBusy = false;
  function prefetchHot(c) {
    if (!c?.bs || c.zalo || S.conv?.id === c.id || !window.metaDesktop?.readThread) return;
    hotQ.set(c.id, c); clearTimeout(hotT); hotT = setTimeout(runHot, 1500);
  }
  async function runHot() {
    if (hotBusy) { hotT = setTimeout(runHot, 1500); return; }
    hotBusy = true;
    try {
      while (hotQ.size) {
        const [id, c] = hotQ.entries().next().value; hotQ.delete(id);
        if (S.conv?.id === id) continue;
        const r = await window.metaDesktop.readThread({ pageId: String(c.page.id), uid: c.uid, bg: true }).catch(() => null);
        if (!r?.messages?.length) continue;
        const keep = { snippet: c.snippet, messages: r.messages.filter(m => !/^blob:/.test(m.pic || '')).slice(-60) };
        bsMsgCache.set(c.id, keep); DB.set('bsMsg:' + c.id, keep).catch(() => {});
        relabelFrom(c, r.messages).then(ok => { if (ok) App.crm.all().then(x => { S.crm = x; if (App.current() === 'inbox') drawList(); }); }).catch(() => {});
      }
    } finally { hotBusy = false; }
  }
  // Khớp lại nhãn tự gắn ("Hỏi giá"…) từ tin đã đọc của khách (tin Business Suite: mine = của shop).
  async function relabelFrom(c, messages) {
    const said = (messages || []).filter(m => !m.sep).map(m => ({ isCustomer: !m.mine, text: m.text || '' })), st = await settings();
    if (!st.autoTag || !said.some(m => m.isCustomer && m.text)) return false;
    await App.crm.syncAutoLabels(c.key, InboxRules.detectAutoLabels(said, st.rules), { pageId: c.page.id, pageName: c.page.name, name: c.other.name }, st.rules.map(x => x.label)).catch(() => {});
    return true;
  }
  // Mở Hộp thư: khớp lại nhãn cho các khách đã có tin lưu sẵn (gỡ nhãn gắn nhầm trước đây), không cần đọc lại.
  const relabeled = new Set();
  async function relabelCached(list) {
    let n = 0;
    for (const c of list.slice(0, 60)) {
      if (relabeled.has(c.id)) continue; relabeled.add(c.id);
      const old = bsMsgCache.get(c.id) || await DB.get('bsMsg:' + c.id, null).catch(() => null);
      if (old?.messages?.length && await relabelFrom(c, old.messages)) n++;
    }
    if (n) { S.crm = await App.crm.all(); if (App.current() === 'inbox') drawList(); }
  }
  async function bsPrefetch(p, list) {
    if (prefetching.has(p.id) || !window.metaDesktop?.readThread) return;
    prefetching.add(p.id);
    try {
      const top = [...list].sort((a, b) => new Date(b.updated_time) - new Date(a.updated_time)).slice(0, 5);
      let moved = false;
      const need = [];
      for (const c of top) {
        if (S.conv?.id === c.id) continue; // đang xem: tự cập nhật trực tiếp rồi
        const old = bsMsgCache.get(c.id) || await DB.get('bsMsg:' + c.id, null).catch(() => null);
        if (!(old?.snippet === c.snippet && old.messages?.length)) need.push(c);
      }
      if (!need.length) return;
      pf.todo += need.length; pfBar(); let relabel = false;
      for (const c of need) {
        const r = await window.metaDesktop.readThread({ pageId: String(p.id), uid: c.uid, bg: true }).catch(() => null);
        pf.done++; pfBar();
        if (!r?.messages?.length) continue;
        moved = true;
        const keep = { snippet: c.snippet, messages: r.messages.filter(m => !/^blob:/.test(m.pic || '')).slice(-60) };
        bsMsgCache.set(c.id, keep); DB.set('bsMsg:' + c.id, keep).catch(() => {});
        if (await relabelFrom(c, r.messages)) relabel = true; // đọc trước cũng khớp lại nhãn tự gắn
      }
      if (relabel) { S.crm = await App.crm.all(); if (App.current() === 'inbox') drawList(); }
      const cur = S.conv;
      if (moved && cur?.bs && cur.page.id === p.id) window.metaDesktop.readThread({ pageId: String(p.id), uid: cur.uid, bg: true }).catch(() => {});
    } finally { prefetching.delete(p.id); }
  }
  async function bsThreads(p, { force = false } = {}) {
    if (!window.metaDesktop?.listThreads) return null;
    const hit = bsCache.get(p.id);
    if (hit && !force && Date.now() - hit.at < 60e3) return hit.list;
    const r = await window.metaDesktop.listThreads({ pageId: String(p.id), max: S.bsMax || 15, full: force && (S.bsMax || 15) > 15 });
    if (r?.error === 'login') { if (bsLoginWarned) return null; bsLoginWarned = true; toast('Đăng nhập Business Suite trong cột Meta (menu "Hộp thư Meta") để app đọc và gửi tin bằng Meta. Trong lúc chờ, app dùng API.', 8000); return null; }
    if (r?.busy) { // khung đang mở hội thoại bạn chọn: giữ danh sách đã lưu (không nhảy sang API), 5 giây sau đọc lại
      setTimeout(() => App.inbox.bsListChanged(p.id), 5e3);
      const saved = await bsSaved(p); return saved.length ? saved : null; }
    if (r?.error) throw new Error(r.error); // báo lý do lên đầu danh sách thay vì lặng lẽ dùng danh sách API cũ
    if (!r?.rows?.length) return null;
    // Lần làm mới nhanh chỉ đọc phần đầu danh sách: ghép thêm các hội thoại cũ đã biết (không có trong phần vừa đọc).
    const old = await DB.get('bsList:' + p.id, null).catch(() => null), got = new Set(r.rows.map(x => x.uid));
    const keepOld = old?.rows?.length && Date.now() - old.at < 3 * 864e5 ? old.rows.filter(x => !got.has(x.uid)) : [];
    const now = Date.now(), fresh = bsConvs(p, r.rows, now);
    DB.set('bsList:' + p.id, { at: now, rows: [...r.rows, ...keepOld].slice(0, 80) }).catch(() => {});
    const list = [...fresh, ...bsConvs(p, keepOld, old?.at || now)];
    for (const c of fresh) c.src = r.source || 'dom'; // ls = dữ liệu gốc, dom = đọc màn hình
    // Báo tin mới (khách nhắn, chưa đọc) — lần đọc đầu tiên của Page chỉ ghi nhận, không báo.
    const st = await settings();
    const known = bsNotified.has(p.id);
    for (const c of list) {
      const sig = `${c.snippet}|${c.timeText}`;
      if (known && c.unread_count && bsNotified.get(c.id) !== sig && st.webNotify && !st.mutedPages?.includes(p.id) && InboxRules.notifyAllowed(st, p.id))
        App.notify(`💬 ${c.other.name} · ${p.name}`, c.snippet || 'Tin nhắn mới');
      bsNotified.set(c.id, sig);
    }
    bsNotified.set(p.id, true);
    bsCache.set(p.id, { at: Date.now(), list });
    setTimeout(() => { relabelCached(list).catch(() => {}); bsPrefetch(p, list).catch(() => {}); }, 500);
    return list;
  }
  // Hội thoại từ Business Suite: app đọc tin trong khung ẩn và hiện ngay trong khung chat; gửi tin cũng qua khung ẩn
  // (giống bạn gõ trong Business Suite), nên không vướng giới hạn của API.
  const bsMsgCache = new Map();
  // Tin Business Suite / Zalo → dạng chung { isCustomer, text, ts } (gợi ý AI, tạo đơn, bảo hành… dùng).
  const bsMsgs = list => (list || []).filter(m => !m.sep).map(m => ({ isCustomer: !m.mine, text: [m.text, m.share].filter(Boolean).join(' '), ts: m.ts || 0, pic: /^https?:/.test(m.pic || '') ? m.pic : '', ...(m.sticker || /^\[sticker\]$/i.test(String(m.text || '').trim()) ? { sticker: true } : {}) }));
  async function openBs(c, { silent = false, older = false, bg = false } = {}) {
    if (!silent) {
      App.services?.closeDock?.();
      saveDraft(); S.conv = c; resetThread(); drawHead(c);
      $('ibReload').hidden = false;
      // Hiện ngay bản đọc lần trước (nếu có) trong lúc khung ẩn mở hội thoại, rồi thay bằng bản mới.
      const cached = bsMsgCache.get(c.id) || await DB.get('bsMsg:' + c.id, null).catch(() => null);
      if (S.conv !== c) return;
      if (cached?.messages?.length) { drawBs(c, cached); S.messages = bsMsgs(cached.messages); $('ibThread').append(h('div', { className: 'hint', style: 'text-align:center;margin:6px 0', id: 'ibBsUpd', textContent: 'Đang cập nhật tin mới…' })); }
      else $('ibThread').replaceChildren(empty(c.zalo ? 'Đang đọc tin từ Zalo…' : 'Đang đọc tin từ Business Suite…'));
      S.lastRead = c.unread_count ? { id: c.id, n: c.unread_count } : null;
      c.unread_count = 0; unreadHold.delete(c.id); markAppRead(c.id, c.lastAt || Date.now()); drawList();
      const draft = await DB.get(draftKey(c), {}).catch(() => ({}));
      if (S.conv !== c) return;
      $('ibText').value = draft.text || ''; S.image = draft.image || ''; S.draftReady = true; $('ibText').disabled = false; drawAttach();
    } else S.conv = c;
    const r = await window.metaDesktop.readThread({ pageId: String(c.page.id), uid: c.uid, older, bg }).catch(e => ({ error: e.message }));
    if (S.conv !== c || r.skipped) return;
    if (r.error && silent && !older) return; // đọc ngầm lỗi: giữ nguyên khung chat
    if (r.error && c.zalo) return $('ibThread').replaceChildren(h('div', { className: 'status err' },
      r.error === 'login' ? 'Chưa đăng nhập Zalo trong app: mở cột Zalo (Ctrl+Shift+Z) và quét mã QR.' : r.error, ' ',
      h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: 'Mở cột Zalo ↗', onclick: () => window.metaDesktop.openZalo() })));
    // Lỗi mà đã có tin lưu sẵn: giữ tin trên màn hình, chỉ báo lỗi ở cuối.
    if (r.error) c.bsSig = '';
    const kept = r.error && $('ibThread').querySelector('.msgrow'); if (kept) $('ibBsUpd')?.remove();
    if (r.error) return $('ibThread')[kept ? 'append' : 'replaceChildren'](h('div', { className: 'status err' },
      r.error === 'login' ? 'Chưa đăng nhập Business Suite trong app (menu "Hộp thư Meta").' : `${r.error} Menu Xem › "Lưu chẩn đoán Business Suite" rồi gửi file "an" cho người hỗ trợ.`, ' ',
      h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: 'Tải lại', onclick: () => openBs(c).catch(() => {}) }),
      h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: 'Mở trong cột Meta ↗', onclick: () => window.metaDesktop.openThread({ pageId: String(c.page.id), uid: c.uid }) })));
    // Đọc lại ngầm mà không có gì mới: không vẽ lại (giữ chỗ cuộn, không nháy).
    const sig = JSON.stringify(r.messages || []);
    if (silent && !older && c.bsSig === sig) return;
    if (!older) { c.bsSig = sig; const keep = { snippet: c.snippet, messages: (r.messages || []).filter(m => !/^blob:/.test(m.pic || '')).slice(-60) }; bsMsgCache.set(c.id, keep); DB.set('bsMsg:' + c.id, keep).catch(() => {}); }
    drawBs(c, r, older ? { silent: true, keepTop: true } : { silent, older });
    S.messages = bsMsgs(r.messages);
    drawBulk();
    S.lastMsgs = (r.messages || []).filter(m => !m.sep).slice(-6).map(m => ({ mine: !!m.mine, text: m.text || '', pic: !!m.pic, ts: m.ts || 0 })); pushMini();
    // Tin cuối trong hội thoại khác dòng trên danh sách (danh sách chưa kịp cập nhật): sửa luôn dòng đó + đưa lên đầu nếu mới hơn.
    const lastMsg = (r.messages || []).filter(m => !m.sep && (m.text || m.pic)).pop();
    if (lastMsg && !older) {
      const snip = (lastMsg.mine ? 'Bạn: ' : '') + (lastMsg.text || 'Đã gửi một ảnh.');
      const row = S.convs.find(x => x.id === c.id);
      if (row && row.snippet !== snip) {
        row.snippet = c.snippet = snip; row.fromCustomer = c.fromCustomer = !lastMsg.mine;
        const at = lastMsg.ts || Date.now();
        if (at > new Date(row.updated_time).getTime()) { row.updated_time = c.updated_time = new Date(at).toISOString(); row.lastAt = c.lastAt = at; row.timeText = c.timeText = ''; }
        S.convs.sort((a, b) => new Date(b.updated_time) - new Date(a.updated_time)); drawList();
      }
    }
    clearIfSent(c, r.messages || []);
    // Đang xem khách này trong app: tin mới nhất coi như đã đọc (không hiện lại số chưa đọc).
    if (!older && lastMsg?.ts && S.conv === c && App.current() === 'inbox' && !document.hidden) markAppRead(c.id, lastMsg.ts);
    if (!older) await tagAndCrm(c, { render: !silent });
  }
  // Ô nhập vẫn còn nội dung đã thực sự gửi (vd lần gửi trước báo lỗi nhầm): thấy tin của Page trùng nội dung trong hội thoại thì dọn ô nhập.
  // So khớp bỏ dấu cách, emoji, ký tự đặc biệt (Business Suite hiện emoji dạng ảnh nên chữ đọc được thiếu emoji).
  const bare = t => String(t || '').normalize('NFC').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, '');
  function clearIfSent(c, msgs) {
    if (S.conv !== c || S.sending) return;
    const t = bare($('ibText').value); if (t.length < 12) return;
    const head = t.slice(0, 60), tail = t.slice(-40);
    const sent = msgs.filter(m => m.mine && m.text).slice(-5).some(m => { const b = bare(m.text); return b.includes(head) && b.includes(tail); });
    if (!sent) return;
    $('ibText').value = ''; S.image = ''; S.tpl = null; drawAttach(); saveDraft(); updateSendState();
    toast('Tin này đã có trong hội thoại: đã dọn ô nhập để tránh gửi lặp.', 5000);
  }
  // Chỉ vẽ 10 tin mới nhất; cuộn lên đầu khung chat thì hiện thêm 10 tin (đã đọc sẵn), hết thì tải tin cũ hơn từ Business Suite.
  const BS_STEP = 10;
  // ── Ảnh trong tin: lưu ảnh đã xem trên máy (link ảnh của Facebook hết hạn sau vài ngày, mở lại không phải tải lại), bấm để xem lớn ──
  const picMem = new Map(), picBusy = new Set();
  // Khách có thể vừa chuyển khoản: gửi ảnh, hoặc nhắn "đã ck / đã chuyển / bill…" / gửi mã thanh toán DVxxxx → gợi ý Đã nhận tiền trên thanh đơn.
  const PAY_SAID = /(đã|da|mình|em|chị|anh)\s*(ck|chuyển|chuyen|gửi tiền|thanh toán|tt)\b|\bbill\b|\bck\s*(rồi|r|xong)\b|\bDV[A-Z0-9]{6}\b/i;
  S.payHint = new Map();
  const notePay = (key, why) => { if (!key) return; const had = S.payHint.get(key); S.payHint.set(key, { at: Date.now(), why }); if (!had || had.why !== why) drawOrder().catch(() => {}); };
  const picKey = u => 'pic:' + String(u || '').replace(/[?#].*$/, '').split('/').pop().slice(-90);
  const picSrc = u => picMem.get(picKey(u)) || u;
  async function cachePic(u) {
    if (!/^https:\/\//.test(u || '')) return null;
    const k = picKey(u); if (picMem.get(k)) return picMem.get(k); if (picBusy.has(k)) return null; picBusy.add(k);
    try {
      let d = await DB.get(k, null).catch(() => null);
      if (!d && window.metaDesktop?.svcImage) { const r = await window.metaDesktop.svcImage(u).catch(() => null); d = r?.dataUrl || null;
        if (d) { await DB.set(k, d).catch(() => {}); const idx = (await DB.get('picIndexV1', []).catch(() => [])).filter(x => x !== k); idx.push(k);
          for (const old of idx.splice(0, Math.max(0, idx.length - 200))) DB.del(old).catch(() => {}); DB.set('picIndexV1', idx).catch(() => {}); } }
      if (d) picMem.set(k, d);
      return d;
    } finally { picBusy.delete(k); }
  }
  const viewPic = src => { const box = h('div', { className: 'pic-view', onclick: () => box.remove() }, h('img', { src, alt: '' }), h('a', { href: src, download: 'anh.jpg', className: 'btn btn-ghost btn-sm', textContent: '⬇ Tải ảnh', onclick: e => e.stopPropagation() }));
    document.body.append(box); };
  const picEl = u => { const img = h('img', { src: /^https:/.test(u) ? picSrc(u) : u, alt: '', loading: 'lazy',
      onerror: async () => { if (img.dataset.retry) return; img.dataset.retry = '1'; const d = await cachePic(u); if (d) img.src = d; } });
    if (/^https:/.test(u) && !picMem.get(picKey(u))) cachePic(u).then(d => { if (d && img.src !== d) img.src = d; }).catch(() => {});
    // Ảnh nhỏ gọn trong khung chat; bấm để xem lớn.
    return h('button', { type: 'button', className: 'msg-pic', title: 'Bấm để xem ảnh lớn', onclick: () => viewPic(img.src) }, img, h('span', { className: 'msg-pic-zoom', textContent: '🔍' })); };
  // Tin mới nhất luôn ở cuối và luôn thấy được: mở hội thoại / gửi tin → cuộn xuống đáy; ảnh tải xong làm khung dài ra thì giữ ở đáy.
  // Đang kéo lên xem tin cũ mà có tin mới → hiện nút "↓ Tin mới" thay vì kéo bạn xuống.
  const nearBottom = t => t.scrollHeight - t.clientHeight - t.scrollTop < 80;
  function toBottom(force) { const t = $('ibThread'); if (!t) return; t.scrollTop = t.scrollHeight; if (force) S.stickUntil = Date.now() + 2500; const b = $('ibNewMsg'); if (b) b.hidden = true; }
  function watchThreadScroll() {
    const t = $('ibThread'); if (!t || t.__ga) return; t.__ga = true;
    t.addEventListener('load', () => { if (Date.now() < (S.stickUntil || 0) || S.atBottom) t.scrollTop = t.scrollHeight; }, true); // ảnh tải xong
    // Thanh gợi ý / cảnh báo 24 giờ hiện sau làm khung tin thấp đi: đang ở đáy thì giữ tin cuối trong tầm nhìn.
    new ResizeObserver(() => { if (S.atBottom) t.scrollTop = t.scrollHeight; }).observe(t);
    t.addEventListener('scroll', () => { S.atBottom = nearBottom(t); if (S.atBottom && $('ibNewMsg')) $('ibNewMsg').hidden = true; }, { passive: true });
  }
  // Ngay dưới link trong tin của khách: nút tạo đơn với đúng link đó (mở khung tạo đơn bên trái, link điền sẵn).
  // Kiểu Teams: link trong tin bấm mở được; ngay sau link của khách là 2 biểu tượng nhỏ: ô tích (tạo đơn hàng loạt) và 🧾 tạo đơn.
  function richText(c, text, customer) {
    if (!text) return null;
    const segs = App.services?.splitLinks ? App.services.splitLinks(text) : [text];
    if (segs.every(x => typeof x === 'string')) return text;
    return h('span', { className: 'msg-text' }, ...segs.map(sg => typeof sg === 'string' ? sg : h('span', { className: 'msg-url-wrap' },
      h('a', { className: 'msg-url', href: sg.link, target: '_blank', rel: 'noopener noreferrer', title: sg.link, textContent: sg.raw }),
      customer && App.services?.createDialog ? linkActs(c, sg.link) : null)));
  }
  function linkActs(c, l) {
    return h('span', { className: 'msg-url-acts' },
      App.services.bulkDialog ? h('label', { className: 'msg-link-tick', title: 'Chọn link này để tạo đơn hàng loạt' },
        h('input', { type: 'checkbox', dataset: { link: l }, checked: S.pickLinks.has(l), onchange: e => { if (e.target.checked) S.pickLinks.add(l); else S.pickLinks.delete(l); syncTicks(); drawBulk(); } })) : null,
      h('button', { type: 'button', className: 'msg-url-order', title: 'Tạo đơn với link này', 'aria-label': 'Tạo đơn với link này',
        onclick: e => { e.stopPropagation(); App.services.createDialog({ page: c.page, key: c.key, name: c.other.name || '', messages: S.messages, dock: true }, l); } }, icon('i-receipt')));
  }
  // Khách gửi nhiều link: thanh "Tạo đơn hàng loạt" trên ô soạn tin — các link bạn đã tích, không thì các link chưa lên đơn (từ 2 link).
  S.pickLinks = new Set();
  const syncTicks = () => document.querySelectorAll('#ibThread .msg-link-tick input').forEach(i => { i.checked = S.pickLinks.has(i.dataset.link); });
  // Khách báo tụt / đòi bảo hành và có đơn dịch vụ → thanh "🛡 Khách báo tụt" (bấm mới mở hộp Bảo hành).
  S.warrHide = new Set();
  // ── Dụ khách chốt đơn: lọc Chưa chốt / Phân vân / Chờ chuyển tiền + tin soạn sẵn (từng khách hoặc hàng loạt) ──
  const STAGES = ['open', 'done'], STAGE_CHIP = { open: 'Chưa chốt', done: 'Đã chốt' }, STAGE_TIP = { open: 'Chưa có đơn, hoặc có báo giá chưa chuyển tiền', done: 'Đã có đơn / đã chuyển tiền (không có báo giá nào đang chờ)' };
  const custTexts = msgs => (msgs || []).filter(m => !m.sep && (m.isCustomer || m.mine === false) && m.text).map(m => ({ text: m.text, ts: m.ts || 0 }));
  const stageTexts = new Map(); S.dukHide = new Set();
  // Đã chốt = có đơn (bất kỳ lúc nào) hoặc đã chuyển tiền, và không có báo giá nào đang chờ. Còn lại là Chưa chốt.
  // Phân vân (chỉ để chọn tin gợi ý) chỉ tính câu nói SAU lần mua gần nhất.
  function stageOf(c, texts, info) {
    const st = S.orderMap?.get(c.key), fresh = Date.now() - new Date(c.updated_time || 0) < 30 * 864e5;
    const last = info.lastBuy.get(c.key) || 0, bought = !!last || info.bought.has(c.key);
    const busy = st?.kind === 'paid' || st?.kind === 'run';
    // Không có giờ tin: đã từng mua thì không đoán phân vân (tránh lấy câu cũ trước khi mua).
    const hes = App.services.hesitation(texts.filter(t => t.ts ? t.ts > last : !bought));
    const quoted = st?.kind === 'pay', hesitant = !quoted && !busy && fresh && !!hes, done = !quoted && (busy || bought);
    // Hai nhóm lọc: Chưa chốt (chưa mua, hoặc có báo giá chờ chuyển tiền) / Đã chốt. quoted/hesitant chỉ để chọn tin gợi ý.
    return { quoted, q: st?.q, hesitant, price: !!hes?.price, said: hes?.text || '', hes: !!hes, open: !done, done, fresh };
  }
  async function computeStages() {
    if (!App.services?.salesInfo) return;
    S.stageBusy = true;
    try {
      if (!S.orderMap) S.orderMap = await App.services.orderStates().catch(() => null);
      const info = await App.services.salesInfo(), out = new Map();
      for (const c of S.convs) {
        const sig = (c.snippet || '') + '|' + c.updated_time; let hit = stageTexts.get(c.id);
        if (!hit || hit.sig !== sig) {
          const m = bsMsgCache.get(c.id) || await DB.get('bsMsg:' + c.id, null).catch(() => null);
          hit = { sig, texts: m?.messages?.length ? custTexts(m.messages) : c.fromCustomer && c.snippet ? [{ text: c.snippet, ts: c.lastAt || new Date(c.updated_time).getTime() || 0 }] : [] }; stageTexts.set(c.id, hit);
        }
        out.set(c.id, stageOf(c, S.conv?.id === c.id && S.messages?.length ? custTexts(S.messages) : hit.texts, info));
      }
      S.stages = out; S.salesInfo = info; S.stagesAt = Date.now(); S.stagesN = S.convs.length;
    } finally { S.stageBusy = false; }
  }
  function drawStages() {
    const box = $('ibStage'); if (!box) return;
    const pool = S.convs.filter(c => S.plat === 'all' || platOf(c) === S.plat);
    const n = k => pool.filter(c => S.stages?.get(c.id)?.[k]).length, on = STAGES.includes(S.filter) ? S.filter : '';
    box.replaceChildren(
      ...STAGES.map(k => h('button', { type: 'button', className: 'chip ib-stage ' + k, dataset: { f: k }, 'aria-pressed': String(on === k), title: STAGE_TIP[k],
        onclick: () => { S.filter = S.filter === k ? 'all' : k; drawList(); } }, STAGE_CHIP[k], S.stages ? h('span', { className: 'n', textContent: String(n(k)) }) : null)),
      h('button', { type: 'button', className: 'btn btn-soft btn-sm ib-stage-send', title: 'Nhắn hàng loạt: remarketing / AI trả lời khách đang chờ', 'aria-label': 'Nhắn hàng loạt', textContent: '📣', onclick: () => massDialog(on || (S.filter === 'unanswered' ? 'reply' : 'open')) }));
  }
  async function drawDuk() {
    const box = $('ibDuk'); if (!box) return;
    const c = S.conv; if (!c || !App.services?.dukTexts) { box.hidden = true; return; }
    if (!S.salesInfo) await computeStages().catch(() => {}); if (S.conv !== c) return;
    const sg = stageOf(c, custTexts(S.messages), S.salesInfo || { bought: new Set(), lastBuy: new Map() }); S.stages?.set(c.id, sg);
    // Khách vừa hỏi mà mình chưa trả lời: trả lời bình thường, chưa cần "dụ". Phân vân thì gợi ý ngay.
    const quiet = !c.fromCustomer && Date.now() - new Date(c.updated_time || 0) > 30 * 60e3;
    const stage = sg.hesitant || sg.quoted && sg.hes ? 'hesitant' : sg.quoted && quiet ? 'quoted' : sg.open && sg.fresh && quiet ? 'open' : '';
    const sig = c.id + '|' + stage + '|' + c.updated_time;
    if (!stage || S.dukHide.has(sig)) { box.hidden = true; return box.replaceChildren(); }
    const items = App.services.dukTexts(stage, { name: c.other.name, q: sg.q, price: sg.price });
    const bonus = h('input', { type: 'number', min: 1, max: 100, value: App.services.dukBonus(), title: 'Tặng thêm bao nhiêu % số lượng', 'aria-label': 'Tặng thêm %',
      onchange: e => { local.set('dukBonus', String(Math.max(1, Math.min(100, Number(e.target.value) || 10)))); drawDuk(); } });
    box.hidden = false;
    box.replaceChildren(h('span', { className: 'ib-bulk-ico', textContent: '💡' }),
      h('span', { className: 'ib-bulk-txt', title: sg.said ? 'Khách nói: ' + sg.said : '', textContent: App.services.STAGE_NAME[stage] }),
      ...items.map(it => h('button', { type: 'button', className: 'btn btn-soft btn-sm', title: it.text + '\n\n(Bấm để đưa vào ô nhập, sửa rồi gửi)', textContent: it.label,
        onclick: () => App.inbox.compose({ key: c.key, text: it.text, autoSend: false }).then(() => $('ibText').focus()) })),
      h('label', { className: 'ib-duk-bonus', title: 'Mức tặng thêm dùng trong tin' }, '🎁', bonus, '%'),
      h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: 'Ẩn', onclick: () => { S.dukHide.add(sig); box.hidden = true; } }));
  }
  // ── ✨ Gợi ý trả lời bằng AI: hỏi ChatGPT (tài khoản đăng nhập trong app) với bảng giá, đơn cũ của khách, thông tin shop, mẫu tin ──
  const AI_SHOP = 'aiShopV1';
  App.inbox.aiStep = t => { const el = $('ibAiStep'); if (el) el.textContent = t; };
  const noW = Pure.noWarranty; // tin tự động / AI soạn không nhắc bảo hành
  async function aiShop(inv = {}) { return { name: inv.shop || '', me: 'em', you: 'anh/chị', policy: '', notes: '', ...(await DB.get(AI_SHOP, {})) }; }
  async function aiShopDialog(after) {
    const inv = App.services ? (await App.services.aiContext('').catch(() => ({}))).invoice || {} : {}, v = await aiShop(inv);
    const f = k => h('input', { type: 'text', value: v[k] || '' }), ta = (k, ph) => h('textarea', { rows: 3, value: v[k] || '', placeholder: ph });
    const el = { name: f('name'), me: f('me'), you: f('you'), policy: ta('policy', 'VD: Lên đơn trong 5–30 phút; không cần mật khẩu'), notes: ta('notes', 'VD: Làm việc 8h–22h; khách quen giảm 5%; không nhận tăng cho trang vi phạm') };
    const all = App.templates ? (await App.templates.list().catch(() => [])).filter(t => t.content || t.imageData) : [], picked = new Set(v.priceTpls || []);
    const ptBox = h('div', { className: 'ib-ai-pt' }, ...(all.length ? all.map(t => h('label', { className: 'ib-ai-pt-i' },
      h('input', { type: 'checkbox', checked: picked.has(t.id), onchange: e => { e.target.checked ? picked.add(t.id) : picked.delete(t.id); } }),
      t.imageData ? h('img', { className: 'thumb', src: t.imageData, alt: '' }) : null, h('span', {}, h('strong', {}, t.title || 'Mẫu'), h('span', { className: 'hint' }, ' ' + String(t.content || '').slice(0, 80))))) : [h('div', { className: 'hint' }, 'Chưa có mẫu tin nào: tạo mẫu bảng giá (chữ + ảnh) ở mục Mẫu tin trước.')]));
    const dlg = h('dialog', { className: 'svc-dialog', onclose: () => dlg.remove() });
    dlg.append(h('div', { className: 'card-head' }, h('h3', { className: 'card-title', textContent: '✨ Thông tin shop cho AI' }), h('button', { type: 'button', className: 'icon-btn', 'aria-label': 'Đóng', textContent: '×', onclick: () => dlg.close() })),
      h('label', { className: 'field' }, 'Tên shop', el.name), h('div', { className: 'row', style: 'gap:10px' }, h('label', { className: 'field grow' }, 'Shop xưng là', el.me), h('label', { className: 'field grow' }, 'Gọi khách là', el.you)),
      h('label', { className: 'field' }, 'Chính sách (thời gian lên đơn, cách thanh toán…). AI không nhắc tới bảo hành, kể cả khi ghi ở đây', el.policy), h('label', { className: 'field' }, 'Lưu ý khác cho AI', el.notes),
      h('div', { className: 'field' }, '📎 Mẫu bảng giá AI được gửi kèm (AI tự chọn mẫu đúng dịch vụ khách hỏi)', ptBox),
      h('div', { className: 'hint' }, 'Số tài khoản lấy từ Dịch vụ › Cài đặt › Thông tin hoá đơn. Bảng giá lấy từ Gói bán của tôi.'),
      h('div', { className: 'row', style: 'justify-content:flex-end;gap:8px' }, h('button', { type: 'button', className: 'btn btn-primary', textContent: 'Lưu', onclick: async () => {
        await DB.set(AI_SHOP, { ...Object.fromEntries(Object.entries(el).map(([k, x]) => [k, x.value.trim()])), priceTpls: [...picked] }); toast('Đã lưu thông tin shop cho AI.'); dlg.close(); after?.(); } })));
    document.body.append(dlg); dlg.showModal();
  }
  // Mẫu bảng giá đã chọn trong ⚙ → mã b1, b2… cho AI chọn; gửi = chữ của mẫu (điền biến) + ảnh của mẫu.
  async function priceTpls(shop) { const ids = new Set(shop.priceTpls || []); if (!ids.size || !App.templates) return [];
    return Promise.all((await App.templates.list().catch(() => [])).filter(t => ids.has(t.id))
    .map(async (t, i) => ({ code: 'b' + (i + 1), t: { ...t, title: Pure.noWarrantyTitle(t.title), content: noW(t.content), imageData: await App.templates.autoImage(t.imageData) } }))); }
  const priceBlock = pts => pts.length ? ['## MẪU BẢNG GIÁ CÓ SẴN (shop gửi kèm cho khách)', ...pts.map(p => `[${p.code}] ${p.t.title || 'Mẫu'}: ${String(p.t.content || '').replace(/\s+/g, ' ').slice(0, 300)}${p.t.imageData ? ' (kèm ảnh bảng giá)' : ''}`),
    'Khi khách hỏi giá / muốn xem giá / chưa biết chọn gói của dịch vụ có mẫu ở trên: đặt "price" = mã mẫu hợp nhất với dịch vụ khách hỏi (vd "b1"); câu trả lời khi đó chỉ cần ngắn gọn kiểu "em gửi mình bảng giá ạ", không chép lại cả bảng giá. Không hợp thì "price": null.', ''] : [];
  const withPrice = (text, p, c) => p ? { text: [noW(text).trim(), App.resolveVars(p.t.content || '', { name: c.other.name || '', pageName: c.page?.name || '' }).trim()].filter(Boolean).join('\n\n'), image: p.t.imageData || '' } : { text: noW(text), image: '' };
  function aiPrompt({ shop, cx, tpls, msgs, name, bank, pts = [], note = '' }) {
    const cut = (t, n) => { t = String(t || '').replace(/\s+/g, ' ').trim(); return t.length > n ? t.slice(0, n) + '…' : t; };
    const conv = msgs.slice(-20).map(m => (m.isCustomer ? 'Khách: ' : 'Shop: ') + (cut(m.text, 400) || '[ảnh / tệp]')).join('\n');
    return [`Bạn là nhân viên chăm sóc khách của shop "${shop.name || 'shop'}", bán dịch vụ tăng tương tác mạng xã hội (like, follow, view, thành viên nhóm…). Shop xưng "${shop.me || 'em'}", gọi khách là "${shop.you || 'anh/chị'}". Viết tiếng Việt tự nhiên, thân thiện, ngắn như nhắn Messenger (1–3 câu, emoji vừa phải).`,
      'Nhiệm vụ: soạn 3 câu trả lời KHÁC NHAU về cách tiếp cận cho tin nhắn mới nhất của khách ở HỘI THOẠI bên dưới, nhằm giải đáp đúng và giúp khách chốt đơn.',
      'Quy tắc:', '- Chỉ báo giá đúng theo BẢNG GIÁ. Tiền = đơn giá × số lượng. Không bịa giá, gói, ưu đãi hay cam kết mà shop không có.',
      '- TUYỆT ĐỐI không nhắc tới bảo hành, bù khi tụt hay cam kết không tụt, kể cả khi khách hỏi hoặc tin cũ của shop có nhắc. Khách hỏi bảo hành hay báo đơn bị tụt: xin link đơn và nói nhân viên sẽ kiểm tra rồi trả lời.',
      '- Khách muốn mua mà chưa gửi link thì xin link. Số lượng dưới mức tối thiểu thì nói rõ mức tối thiểu.', '- Không nói mình là AI, không nhắc "bảng giá" hay mã gói trong ngoặc vuông.',
      '- Nếu tin cuối là của shop (khách chưa nhắn thêm), soạn tin nhắc khéo để khách trả lời.',
      'Chỉ trả về MỘT khối JSON, không viết thêm gì:', '{"replies":["câu 1","câu 2","câu 3"],"order":null,"price":null}',
      'Khi khách đã nói rõ muốn mua một dịch vụ, thay null bằng {"package_id":"mã trong ngoặc vuông ở BẢNG GIÁ","qty":số lượng,"links":["link khách gửi"]}.', '',
      '## THÔNG TIN SHOP', bank ? 'Chuyển khoản: ' + bank : '', noW(shop.policy) ? 'Chính sách: ' + noW(shop.policy) : '', noW(shop.notes) ? 'Lưu ý: ' + noW(shop.notes) : '', '',
      ...priceBlock(pts),
      '## BẢNG GIÁ', cx.prices.length ? cx.prices.slice(0, 50).map(l => cut(noW(l), 220)).join('\n') : '(chưa có gói bán: không báo giá cụ thể, mời khách gửi link để báo giá)', '',
      `## KHÁCH: ${name || 'Khách'}`, 'Đơn đã mua:', cx.orders.join('\n') || '(chưa mua lần nào)', 'Báo giá:', cx.pending.join('\n') || '(không có)', '',
      '## MẪU TIN CỦA SHOP (học giọng văn, không cần chép nguyên)', tpls.map(t => noW(t.content)).filter(Boolean).map(t => '- ' + cut(t, 220)).join('\n') || '(không có)', '',
      ...(note ? ['## GHI CHÚ QUAN TRỌNG CHO BẠN', note, ''] : []),
      '## HỘI THOẠI (cũ → mới)', conv].filter(x => x !== '').join('\n');
  }
  function aiParse(t) {
    const s = String(t || '').replace(/```(?:json)?/gi, ''), a = s.indexOf('{'), b = s.lastIndexOf('}');
    try { const j = JSON.parse(s.slice(a, b + 1)); return { replies: (j.replies || []).map(x => noW(x).trim()).filter(Boolean).slice(0, 3), order: j.order && j.order.package_id ? j.order : null, price: j.price ? String(j.price).trim() : null }; }
    catch { return { replies: s.split(/\n+/).map(x => x.replace(/^\s*(\d+[.)]|[-*•])\s*/, '').replace(/^"|"$/g, '').trim()).map(noW).filter(x => x.length > 3 && !/^json$|copy code|sao chép/i.test(x)).slice(0, 3), order: null }; }
  }
  async function aiSuggest() {
    const c = S.conv, box = $('ibAi'); if (!c || !box) return;
    if (!App.hasAI()) return toast('Gợi ý AI cần app Get Helps trên Windows (dùng ChatGPT đăng nhập trong app). Cập nhật app nếu chưa có.', 7000);
    if (S.aiBusy) return;
    S.aiBusy = true; S.aiFor = c.id; box.hidden = false;
    // Chọn AI ngay khi soạn (ChatGPT trong app / Gemini / Groq…): đổi là soạn lại bằng AI mới, lần sau nhớ lựa chọn.
    const pick = App.aiPicker(() => { S.aiBusy = false; aiSuggest(); });
    const head = (...x) => h('div', { className: 'ib-ai-head' }, h('strong', {}, '✨ Gợi ý AI'), pick, ...x,
      h('button', { type: 'button', className: 'icon-btn', title: 'Thông tin shop cho AI', 'aria-label': 'Thông tin shop cho AI', textContent: '⚙', onclick: () => aiShopDialog() }),
      h('button', { type: 'button', className: 'icon-btn', title: 'Đóng', 'aria-label': 'Đóng gợi ý', textContent: '×', onclick: () => { box.hidden = true; } }));
    box.replaceChildren(head(h('span', { className: 'hint', id: 'ibAiStep', textContent: 'Đang chuẩn bị…' })));
    try {
      const cx = App.services ? await App.services.aiContext(c.key).catch(() => ({ prices: [], orders: [], pending: [] })) : { prices: [], orders: [], pending: [] };
      const shop = await aiShop({ shop: c.page?.name || '', ...(cx.invoice?.shop ? cx.invoice : {}) }), pts = await priceTpls(shop), tpls = App.templates ? (await App.templates.list().catch(() => [])).filter(t => t.content).slice(0, 8) : [];
      let msgs = (S.messages || []).filter(m => m.text);
      if (!msgs.length) { const cached = bsMsgCache.get(c.id) || await DB.get('bsMsg:' + c.id, null).catch(() => null); msgs = bsMsgs(cached?.messages).filter(m => m.text); }
      if (!msgs.length) throw Error('Chưa đọc được tin nhắn của hội thoại này. Đợi tin tải xong (hết dòng "Đang cập nhật tin mới…") rồi bấm ✨ lại.');
      const ask = fresh => App.gptAsk({ fresh, onStep: t => S.conv === c && App.inbox.aiStep?.(t), prompt: aiPrompt({ shop, cx, tpls, msgs, name: c.other.name, bank: cx.bank, pts }) });
      let r = await ask(false);
      // Lỗi hoặc trả sai dạng: tự mở phiên ChatGPT mới và hỏi lại 1 lần.
      if (r?.error !== 'login' && (r?.error || !aiParse(r?.text).replies.length) && S.conv === c) { App.inbox.aiStep('↻ Lỗi, đang thử lại…'); r = await ask(true); }
      if (S.conv !== c) return;
      if (r?.error === 'login') { box.replaceChildren(head(), h('div', { className: 'status pending' }, 'Chưa đăng nhập ChatGPT trong app. ',
        h('button', { type: 'button', className: 'btn btn-soft btn-sm', textContent: 'Mở Studio AI để đăng nhập', onclick: () => window.metaDesktop.gptLogin?.() }), ' Đăng nhập xong bấm ✨ lại.')); return; }
      if (r?.error) throw Error(r.error);
      const { replies, order, price } = aiParse(r?.text);
      let pt = pts.find(p => p.code === price) || null;
      if (!replies.length) throw Error('AI không trả lời đúng dạng, bấm ✨ thử lại hoặc chọn AI khác.');
      const use = t => { const m = withPrice(t, pt, c); $('ibText').value = m.text; S.image = m.image; S.tpl = pt?.t || null; drawAttach(); saveDraft(); updateSendState(); $('ibText').focus(); };
      const ptNote = pt ? h('div', { className: 'ib-ai-ptnote' }, `📎 Kèm bảng giá: ${pt.t.title || 'mẫu'}${pt.t.imageData ? ' (có ảnh)' : ''} `, h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: 'Bỏ', onclick: e => { pt = null; e.target.parentNode.remove(); } })) : null;
      const orderBtn = order && App.services?.bulkDialog ? h('button', { type: 'button', className: 'btn btn-primary btn-sm', textContent: `🧾 Tạo báo giá${order.qty ? ' · ' + Number(order.qty).toLocaleString('vi-VN') : ''}`,
        title: 'Mở hộp tạo đơn, chọn sẵn gói + số lượng AI đọc được (bạn kiểm tra lại)',
        onclick: () => { const links = (order.links || []).filter(l => /^https?:\/\/|\.(com|vn|me)\//i.test(l)); App.services.bulkDialog({ page: c.page, key: c.key, name: c.other.name || '', messages: S.messages, hint: { pkgId: String(order.package_id), qty: order.qty, links } }, links); } }) : null;
      box.replaceChildren(head(h('span', { className: 'hint', textContent: (r.via ? '🧠 ' + r.via.replace('|', ' · ') + ' · ' : '') + 'Bấm một câu để đưa vào ô nhập, sửa rồi gửi' }), h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: '↻ Soạn lại', onclick: () => aiSuggest() })),
        ptNote, ...replies.map(t => h('button', { type: 'button', className: 'ib-ai-opt', textContent: t, onclick: () => use(t) })), orderBtn ? h('div', { className: 'ib-ai-order' }, orderBtn) : null);
    } catch (e) {
      if (S.conv === c) box.replaceChildren(head(), h('div', { className: 'status err' }, 'Chưa gợi ý được: ' + e.message));
    } finally { S.aiBusy = false; }
  }
  // Gửi hàng loạt cho nhóm đang lọc: mở lần lượt từng hội thoại, điền tin theo tên/báo giá của khách, gửi, nghỉ vài giây.
  // ── 📣 Nhắn hàng loạt: remarketing (Chưa chốt / Đã chốt) + AI trả lời khách đang chờ. Lọc → soạn (mẫu / AI) → duyệt → gửi có giới hạn ──
  const MASS_SENT = 'massSentV1', MASS_CFG = 'massCfgV1';
  const MASS_GOAL = {
    reply: 'Trả lời tin nhắn mới nhất của khách: giải đáp đúng câu hỏi, báo giá theo bảng giá nếu khách hỏi, xin link nếu khách muốn mua.',
    open: 'Nhắn lại khách chưa chốt đơn: nhắc khéo nhu cầu khách đã hỏi, trấn an khách yên tâm, mời chốt đơn hôm nay.',
    done: 'Hỏi thăm khách cũ về kết quả đơn trước, mời mua lại hoặc thử thêm dịch vụ phù hợp với trang của khách.',
    all: 'Hỏi thăm khách, giới thiệu ngắn dịch vụ phù hợp, mời khách nhắn khi cần.'
  };
  const MASS_TPL = {
    reply: 'Dạ em chào {ten} 😊 Em xin lỗi đã trả lời chậm ạ. Mình cần em hỗ trợ dịch vụ nào, gửi em link bài/trang là em báo giá liền nha.',
    open: 'Dạ {ten} ơi, mình còn cần tăng tương tác không ạ? Hôm nay mình chốt em tặng thêm {tang}% số lượng nha 🎁',
    done: 'Dạ em chào {ten} 😊 Đơn lần trước của mình chạy ổn không ạ? Bên em đang có nhiều gói mới, mình cần tăng thêm cứ nhắn em nha.',
    all: 'Dạ em chào {ten} 😊 Mình cần tăng like, follow hay tương tác cho trang nào cứ nhắn em nha, em tư vấn gói vừa túi tiền ạ.'
  };
  const sentToday = async () => { const d = new Date().toDateString(), v = await DB.get(MASS_SENT, {}); return v.date === d ? v : { date: d, n: {} }; };
  const convTexts = async c => {
    if (S.conv?.id === c.id && S.messages?.length) return S.messages;
    const m = bsMsgCache.get(c.id) || await DB.get('bsMsg:' + c.id, null).catch(() => null);
    if (m?.messages?.length) return bsMsgs(m.messages);
    return c.snippet ? [{ isCustomer: !!c.fromCustomer, text: c.snippet.replace(/^Bạn:\s*/, '') }] : [];
  };
  function massPrompt({ shop, bank, prices, mode, goal, tpl, items, pts = [] }) {
    const cut = (t, n) => { t = String(t || '').replace(/\s+/g, ' ').trim(); return t.length > n ? t.slice(0, n) + '…' : t; };
    const task = mode === 'rewrite'
      ? `Viết lại MẪU TIN sau cho từng khách, mỗi khách một cách nói khác nhau (đổi câu chữ, giữ nguyên ý, giá, ưu đãi), gọi đúng tên khách:\n"${tpl}"`
      : `Viết cho từng khách một tin nhắn riêng, hợp với hội thoại và lịch sử mua của người đó. Mục tiêu: ${goal}`;
    return [`Bạn là nhân viên chăm sóc khách của shop "${shop.name || 'shop'}" bán dịch vụ tăng tương tác mạng xã hội. Shop xưng "${shop.me || 'em'}", gọi khách là "${shop.you || 'anh/chị'}". Tiếng Việt tự nhiên, thân thiện, ngắn như nhắn Messenger (1–3 câu, emoji vừa phải).`,
      'Nhiệm vụ: ' + task,
      'Quy tắc: chỉ báo giá theo BẢNG GIÁ, không bịa giá / ưu đãi / cam kết; không nói mình là AI; không nhắc mã gói trong ngoặc vuông; mỗi tin khác nhau, không lặp y hệt.',
      'Quy tắc: TUYỆT ĐỐI không nhắc tới bảo hành, bù khi tụt hay cam kết không tụt, kể cả khi khách hỏi hoặc tin cũ của shop có nhắc. Khách hỏi bảo hành hay báo đơn bị tụt: xin link đơn và nói nhân viên sẽ kiểm tra rồi trả lời.',
      'Chỉ trả về MỘT khối JSON: {"msgs":[{"id":"mã khách","text":"tin nhắn","price":null}]} — đủ mỗi khách một tin, đúng mã khách.', '', ...priceBlock(pts),
      '## THÔNG TIN SHOP', bank ? 'Chuyển khoản: ' + bank : '', noW(shop.policy) ? 'Chính sách: ' + noW(shop.policy) : '', noW(shop.notes) ? 'Lưu ý: ' + noW(shop.notes) : '', '',
      '## BẢNG GIÁ', prices.length ? prices.slice(0, 40).map(l => cut(noW(l), 200)).join('\n') : '(chưa có: không báo giá cụ thể)', '',
      ...items.flatMap(it => [`## KHÁCH ${it.id}: ${it.name || 'Khách'}`, 'Đơn đã mua: ' + (it.orders.slice(0, 3).map(x => cut(x.replace(/^- /, ''), 120)).join(' | ') || 'chưa'),
        it.pending.length ? 'Báo giá chờ: ' + it.pending.map(x => cut(x.replace(/^- /, ''), 120)).join(' | ') : '',
        'Hội thoại gần đây:', it.msgs.slice(-8).map(m => (m.isCustomer ? 'Khách: ' : 'Shop: ') + (cut(m.text, 220) || '[ảnh]')).join('\n') || '(không có)', ''])].filter(x => x !== '').join('\n');
  }
  // Gửi thẳng cho khách, không mở hội thoại trên màn hình: đang làm việc khác không bị nhảy khách, không đụng ô nhập.
  async function sendQuiet(c, text, image) {
    if (c.bs) {
      const r = await window.metaDesktop.sendThread({ pageId: String(c.page.id), uid: c.uid, text, image: image ? await asDataUrl(image) : '' });
      if (r?.error) throw Error(r.error === 'login' ? (c.zalo ? 'Chưa đăng nhập Zalo trong app.' : 'Chưa đăng nhập Business Suite trong app.') : r.error);
      bsCache.delete(c.page.id);
    } else await App.sendMessage(c.page, c.other.id, text, image, { lastCustomerAt: c.lastCustomerAt }); // tin tự động: không gắn thẻ HUMAN_AGENT
    c.fromCustomer = false;
    if (S.conv?.id === c.id) (c.bs ? openBs(c, { silent: true }) : openConv(c, { silent: true })).catch(() => {});
  }
  let massBack = null; // đang chạy một lượt: mở lại hộp của lượt đó, không chạy 2 lượt song song
  async function massDialog(preset) {
    if (massBack) return massBack();
    const P = App.services, cfg = { limit: 50, dmin: 20, dmax: 40, ...(await DB.get(MASS_CFG, {})) };
    if (!S.stages) await computeStages().catch(() => {});
    const day = c => (Date.now() - new Date(c.updated_time || 0)) / 864e5;
    const pages = [...new Map(S.convs.map(c => [String(c.page?.id || platOf(c)), c.page?.name || (platOf(c) === 'zalo' ? 'Zalo' : 'Page')])).entries()];
    const labels = [...new Set(S.convs.flatMap(c => S.crm?.[c.key]?.labels || []))].sort((a, b) => a.localeCompare(b, 'vi'));
    const sel = (opts, v) => h('select', {}, ...opts.map(([k, t]) => h('option', { value: k, textContent: t, selected: k === v })));
    const fGroup = sel([['reply', '💬 Khách đang chờ trả lời'], ['open', 'Chưa chốt'], ['done', 'Đã chốt (khách cũ)'], ['all', 'Tất cả']], preset || 'open');
    const fPage = sel([['', 'Mọi Page'], ...pages], ''), fLabel = sel([['', 'Mọi nhãn'], ...labels.map(l => [l, l])], '');
    const num = (v, w = 56) => h('input', { type: 'number', min: 0, value: v, style: `width:${w}px` });
    const fMin = num(0), fMax = num(7), fMode = sel([['ai', '✨ AI viết riêng từng khách'], ['tpl', '1 mẫu chung + tên khách'], ['rewrite', '✨ Mẫu chung, AI viết lại cho khác nhau']], 'ai');
    const goal = h('textarea', { rows: 2 }), cLimit = num(cfg.limit, 64), cMin = num(cfg.dmin), cMax = num(cfg.dmax);
    const body = h('tbody'), prog = h('div', { className: 'svc-prog', hidden: true }), info = h('div', { className: 'hint' });
    const draftBtn = h('button', { type: 'button', className: 'btn btn-soft' }), go = h('button', { type: 'button', className: 'btn btn-primary' });
    let rows = [], busy = false, stop = false; const sentRows = new Map(); // khách đã gửi trong hộp này: đổi bộ lọc vẫn nhớ, không gửi lần nữa
    const textHint = () => { const m = fMode.value; goal.placeholder = m === 'ai' ? 'Mục tiêu / ý chính cho AI' : 'Mẫu tin: {ten} tên khách · {tang} % tặng · {ma} mã báo giá · {tien} số tiền · {dv} dịch vụ';
      goal.value = m === 'ai' ? MASS_GOAL[fGroup.value] : MASS_TPL[fGroup.value]; draftBtn.textContent = m === 'tpl' ? '📝 Điền mẫu cho các khách đã chọn' : '✨ AI soạn tin cho các khách đã chọn'; };
    const filter = () => {
      if (busy) return;
      const g = fGroup.value, a = Number(fMin.value) || 0, b = fMax.value === '' ? 1e9 : Number(fMax.value);
      rows = S.convs.filter(c => { const st = S.stages?.get(c.id) || {}, d = day(c);
        return (g === 'reply' ? c.fromCustomer : g === 'all' ? true : st[g]) && d >= a && d <= b + 1e-9
          && (!fPage.value || String(c.page?.id || platOf(c)) === fPage.value) && (!fLabel.value || (S.crm?.[c.key]?.labels || []).includes(fLabel.value)); })
        .slice(0, 300).map(c => sentRows.get(c.id) || { c, on: true, text: '', res: '' });
      draw();
    };
    const draw = () => {
      for (const el of [fGroup, fPage, fLabel, fMin, fMax]) el.disabled = busy;
      body.replaceChildren(...rows.map(r => h('tr', {}, h('td', {}, h('input', { type: 'checkbox', checked: r.on, disabled: busy, onchange: e => { r.on = e.target.checked; foot(); } })),
        h('td', { style: 'min-width:120px' }, r.c.other.name || 'Khách', h('div', { className: 'hint' }, (r.c.page?.name || (platOf(r.c) === 'zalo' ? 'Zalo' : '')) + ' · ' + (day(r.c) < 1 ? 'hôm nay' : Math.floor(day(r.c)) + ' ngày'))),
        h('td', { style: 'width:100%' }, h('textarea', { rows: 2, className: 'ib-mass-text', value: r.text, placeholder: '(chưa soạn)', disabled: busy, oninput: e => { r.text = e.target.value; foot(); } }),
          r.pt ? h('div', { className: 'ib-ai-ptnote' }, `📎 Kèm bảng giá: ${r.pt.t.title || 'mẫu'}${r.pt.t.imageData ? ' (có ảnh)' : ''} `, h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: 'Bỏ', disabled: busy, onclick: () => { r.pt = null; draw(); } })) : null),
        h('td', { className: r.res.startsWith('✓') ? 'hint pos' : r.res.startsWith('✗') ? 'hint neg' : 'hint', style: 'white-space:nowrap' }, r.res))));
      foot();
    };
    const foot = () => { const sel = rows.filter(r => r.on), ready = sel.filter(r => r.text.trim() && !r.res.startsWith('✓'));
      info.textContent = `${rows.length} khách khớp bộ lọc · đã chọn ${sel.length} · có tin ${ready.length}` + (rows.length >= 300 ? ' (hiện tối đa 300)' : '');
      draftBtn.disabled = busy || !sel.length; const auto = typeof autoChk !== 'undefined' && autoChk.checked, left = sel.filter(r => !r.res.startsWith('✓')).length;
      go.disabled = busy || !(auto ? left : ready.length); go.textContent = busy ? 'Đang chạy…' : auto ? `⚡ Soạn & gửi ${left} khách` : `📨 Gửi ${ready.length} tin`; };
    const wait = ms => new Promise(r => setTimeout(r, ms));
    // Một lượt soạn / gửi: hiện trên thanh tiến trình, đóng hộp vẫn chạy tiếp; bấm thanh để mở lại hộp.
    let task = null;
    const say = s => { prog.textContent = s; task?.say(s); };
    const reopen = () => { if (App.current() !== 'inbox') App.show('inbox'); if (dlg.open) return; document.body.append(dlg); dlg.showModal(); draw(); };
    const runTask = async (title, total, fn) => {
      busy = true; stop = false; massBack = reopen; prog.hidden = false; task = App.task('mass', title, total, { open: reopen, stop: () => { stop = true; } }); draw();
      try { await fn(); } catch (e) { say('✗ Dừng vì lỗi: ' + e.message); } finally { busy = false; massBack = null; task.end(prog.textContent); draw(); }
    };
    // AI soạn cho một nhóm khách (1 lần hỏi ChatGPT). Trả về false nếu phải dừng (chưa đăng nhập ChatGPT).
    let aiBase = null;
    const aiPart1 = async (part, fresh) => {
      if (!aiBase) { const base = await P.aiContext('').catch(() => ({ prices: [] })); const shop = await aiShop({ shop: part[0].c.page?.name || '', ...(base.invoice?.shop ? base.invoice : {}) }); aiBase = { base, shop, pts: await priceTpls(shop) }; }
      const { base, shop, pts } = aiBase, items = [];
      part.forEach(r => { r.res = '✨ AI đang soạn'; }); draw();
      for (const [k, r] of part.entries()) { const cx = await P.aiContext(r.c.key).catch(() => ({ orders: [], pending: [] }));
        items.push({ id: 'k' + (k + 1), name: r.c.other.name, orders: cx.orders || [], pending: cx.pending || [], msgs: await convTexts(r.c) }); }
      const res = await App.gptAsk({ fresh, prompt: massPrompt({ shop, bank: base.bank, prices: base.prices || [], mode: fMode.value, goal: goal.value, tpl: goal.value, items, pts }) });
      if (res?.error === 'login') { toast('Chưa đăng nhập ChatGPT trong app: mở Studio AI để đăng nhập.', 7000); window.metaDesktop.gptLogin?.(); part.forEach(r => { r.res = ''; }); draw(); return false; }
      let got = {};
      try { const t = String(res?.text || '').replace(/```(?:json)?/gi, ''), j = JSON.parse(t.slice(t.indexOf('{'), t.lastIndexOf('}') + 1)); for (const m of j.msgs || []) got[String(m.id)] = { text: String(m.text || '').trim(), price: m.price ? String(m.price).trim() : null }; } catch {}
      part.forEach((r, k) => { const g = got['k' + (k + 1)], t = g?.text; if (t) { r.text = fMode.value === 'rewrite' ? P.dukFill(t, { name: r.c.other.name, q: S.stages?.get(r.c.id)?.q }) : noW(t); r.pt = pts.find(p => p.code === g.price) || null; r.res = ''; } else r.res = '✗ AI chưa viết' + (res?.error ? ': ' + res.error : ''); });
      draw(); return true;
    };
    // Lỗi (ChatGPT lỗi / quá giờ / trả sai dạng / thiếu khách): mở phiên ChatGPT mới rồi soạn lại phần còn thiếu, tối đa 2 lần, rồi tự đi tiếp.
    const aiPart = async part => {
      for (let k = 0; k < 3; k++) {
        const left = part.filter(r => !r.text.trim()); if (!left.length || stop) return true;
        if (k) { left.forEach(r => { r.res = `↻ Lỗi, mở phiên ChatGPT mới (lần ${k + 1})…`; }); draw(); say(`↻ AI lỗi, đang mở phiên ChatGPT mới để soạn lại ${left.length} khách…`); }
        if (!await aiPart1(left, k > 0)) return false;
      }
      return true;
    };
    const fillTpl = r => { r.text = P.dukFill(goal.value, { name: r.c.other.name, q: S.stages?.get(r.c.id)?.q }); };
    const draft = async () => {
      const todo = rows.filter(r => r.on && !r.res.startsWith('✓')); if (!todo.length) return;
      if (fMode.value === 'tpl') { todo.forEach(fillTpl); return draw(); }
      if (!App.hasAI()) return toast('AI cần app Get Helps trên Windows (dùng ChatGPT đăng nhập trong app).', 6000);
      await runTask(`✨ Soạn tin cho ${todo.length} khách`, todo.length, async () => {
        for (let i = 0; i < todo.length && !stop; i += 5) {
          say(`✨ AI đang soạn ${Math.min(i + 5, todo.length)}/${todo.length}… (mỗi lượt 5 khách, 10–40 giây)`);
          const part = todo.slice(i, i + 5);
          if (!await aiPart(part)) { stop = true; break; }
          part.forEach(r => task.step(r.text.trim() ? 'ok' : 'fail'));
        }
        say(stop ? 'Đã dừng soạn.' : 'Soạn xong: đọc lại, sửa hoặc bỏ tích từng khách rồi bấm Gửi.');
      });
    };
    draftBtn.onclick = () => draft();
    const limits = async () => { const lim = Math.max(1, Number(cLimit.value) || 50), d1 = Math.max(3, Number(cMin.value) || 20), d2 = Math.max(d1, Number(cMax.value) || d1);
      await DB.set(MASS_CFG, { limit: lim, dmin: d1, dmax: d2, auto: autoChk.checked }); return { lim, d1, d2 }; };
    // Gửi 1 khách: 'sent' | 'limit' | 'err'
    const sendOne = async (r, lim) => {
      const pk = String(r.c.page?.id || platOf(r.c)), sent = await sentToday();
      if ((sent.n[pk] || 0) >= lim) { r.res = '⏸ Page đã đủ ' + lim + ' tin hôm nay'; draw(); return 'limit'; }
      r.res = '⏳ Đang gửi'; draw();
      try {
        const m = withPrice(r.text.trim(), r.pt, r.c); let miss = '';
        // Chữ đã tới khách mà ảnh lỗi: tính là đã gửi, bấm gửi lại không lặp chữ.
        await sendQuiet(r.c, m.text, m.image || '').catch(e => { if (e.unsentText || !e.partialTextSent && !/^Chữ đã gửi/.test(e.message)) throw e; miss = ' chữ, ảnh chưa gửi được'; });
        r.res = '✓ Đã gửi' + (miss || (r.pt ? ' + bảng giá' : '')); sentRows.set(r.c.id, r); sent.n[pk] = (sent.n[pk] || 0) + 1; await DB.set(MASS_SENT, sent); draw(); return 'sent';
      } catch (e) { if (e.unsentText) { r.text = e.unsentText; r.pt = null; } // tin dài: khách đã nhận phần đầu, gửi lại chỉ gửi phần còn thiếu
        r.res = '✗ ' + (e.message || e); draw(); return 'err'; }
    };
    const STEP = { sent: 'ok', limit: 'skip', err: 'fail' }, pause = async ms => { for (const end = Date.now() + ms; Date.now() < end && !stop;) await wait(200); };
    const send = async () => {
      const { lim, d1, d2 } = await limits();
      const todo = rows.filter(r => r.on && r.text.trim() && !r.res.startsWith('✓')); if (!todo.length) return;
      if (!confirm(`Gửi ${todo.length} tin? Mỗi tin cách nhau ${d1}–${d2} giây (khoảng ${Math.round(todo.length * (d1 + d2) / 2 / 60)} phút), tối đa ${lim} tin/Page/ngày.`)) return;
      await runTask(`📣 Nhắn ${todo.length} khách`, todo.length, async () => { let i = 0;
        for (const r of todo) {
          if (stop) break; i++; say(`Đang gửi ${i}/${todo.length}: ${r.c.other.name || 'Khách'}…`);
          const st = await sendOne(r, lim); task.step(STEP[st]);
          if (st !== 'limit' && i < todo.length) await pause((d1 + Math.random() * (d2 - d1)) * 1000);
        }
        say(stop ? 'Đã dừng.' : `Xong: ${rows.filter(r => r.res.startsWith('✓')).length} tin đã gửi.`);
      });
    };
    // Soạn xong gửi luôn: từng khách một: AI soạn (10–40 giây) → gửi ngay → khách tiếp theo.
    // Thời gian AI soạn chính là giãn cách giữa 2 tin (mỗi khách mỗi khác, tự nhiên). Dùng mẫu chung thì chờ theo ô "Chờ giữa 2 tin".
    const autoRun = async () => {
      const { lim, d1, d2 } = await limits(), ai = fMode.value !== 'tpl';
      const todo = rows.filter(r => r.on && !r.res.startsWith('✓')); if (!todo.length) return;
      if (ai && !App.hasAI()) return toast('AI cần app Get Helps trên Windows (dùng ChatGPT đăng nhập trong app).', 6000);
      if (!confirm(`Soạn và gửi luôn cho ${todo.length} khách, không duyệt từng tin?\n` + (ai ? 'Mỗi khách: AI soạn xong (khoảng 10–40 giây) là gửi ngay; thời gian soạn chính là giãn cách giữa 2 tin.' : `Mỗi tin cách nhau ${d1}–${d2} giây.`) + `\nTối đa ${lim} tin/Page/ngày.`)) return;
      let i = 0, n = 0;
      await runTask(`⚡ Soạn & nhắn ${todo.length} khách`, todo.length, async () => {
        for (const r of todo) {
          if (stop) break; i++;
          const pk = String(r.c.page?.id || platOf(r.c)), sent = await sentToday();
          if ((sent.n[pk] || 0) >= lim) { r.res = '⏸ Page đã đủ ' + lim + ' tin hôm nay'; draw(); task.step('skip'); continue; }
          say(`⚡ ${i}/${todo.length} · ${r.c.other.name || 'Khách'}: ${r.text.trim() ? 'đang gửi' : ai ? 'AI đang soạn' : 'đang gửi'}… (đã gửi ${n})`);
          const t0 = Date.now();
          if (!r.text.trim()) { if (ai) { if (!await aiPart([r])) { stop = true; break; } } else fillTpl(r); }
          if (stop) break; if (!r.text.trim()) { task.step('fail'); continue; }
          const st = await sendOne(r, lim); task.step(STEP[st]); if (st === 'sent') n++;
          // AI soạn quá nhanh (< 8 giây) thì đợi thêm cho đủ, tránh gửi dồn dập.
          if (i < todo.length) await pause(ai ? Math.max(0, 8000 - (Date.now() - t0)) + Math.random() * 3000 : (d1 + Math.random() * (d2 - d1)) * 1000);
        }
        say(stop ? `Đã dừng · đã gửi ${n} tin.` : `Xong: đã gửi ${n} tin.`);
      });
    };
    const autoChk = h('input', { type: 'checkbox', checked: !!cfg.auto, onchange: () => { delayBox.hidden = autoChk.checked && fMode.value !== 'tpl'; foot(); } });
    const autoLab = h('label', { className: 'ib-mass-auto', title: 'Mỗi khách: soạn xong là gửi ngay, không dừng lại để duyệt' }, autoChk, ' ⚡ Soạn xong gửi luôn (không cần duyệt)');
    go.onclick = () => autoChk.checked ? autoRun() : send();
    const master = h('input', { type: 'checkbox', checked: true, title: 'Chọn hết / bỏ hết', 'aria-label': 'Chọn hết', onchange: e => { rows.forEach(r => { if (!r.res.startsWith('✓')) r.on = e.target.checked; }); draw(); } });
    const dlg = h('dialog', { className: 'svc-dialog svc-bulk ib-mass', onclose: () => dlg.remove() });
    const lab = (t, el) => h('label', { className: 'ib-mass-f' }, h('span', {}, t), el);
    const delayBox = lab('Chờ giữa 2 tin (giây)', h('span', { className: 'row', style: 'gap:4px' }, cMin, '–', cMax)); delayBox.hidden = autoChk.checked && fMode.value !== 'tpl';
    [fGroup, fPage, fLabel, fMin, fMax].forEach(el => el.addEventListener('change', () => { if (el === fGroup) textHint(); filter(); }));
    [fMin, fMax].forEach(el => el.addEventListener('input', () => { clearTimeout(el._t); el._t = setTimeout(filter, 400); }));
    fMode.addEventListener('change', () => { textHint(); delayBox.hidden = autoChk.checked && fMode.value !== 'tpl'; foot(); });
    dlg.append(h('div', { className: 'card-head' }, h('h3', { className: 'card-title', textContent: '📣 Nhắn hàng loạt' }),
        h('button', { type: 'button', className: 'icon-btn', 'aria-label': 'Đóng', textContent: '×', onclick: () => dlg.close() })),
      h('div', { className: 'ib-mass-row' }, lab('Nhóm', fGroup), lab('Page', fPage), lab('Nhãn', fLabel), lab('Im lặng (ngày)', h('span', { className: 'row', style: 'gap:4px' }, fMin, '–', fMax))),
      h('div', { className: 'ib-mass-row' }, lab('Cách viết', fMode), h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: '⚙ Thông tin shop cho AI', onclick: () => aiShopDialog() })),
      goal, h('div', { className: 'row', style: 'gap:8px;align-items:center' }, draftBtn, info),
      h('div', { className: 'svc-bulk-scroll' }, h('table', { className: 'svc-tbl' }, h('thead', {}, h('tr', {}, h('th', {}, master), h('th', { className: 'hint', style: 'text-align:left' }, 'Khách'), h('th', { className: 'hint', style: 'text-align:left' }, 'Tin nhắn (sửa được)'), h('th', {}))), body)), prog,
      h('div', { className: 'ib-mass-row' }, lab('Tối đa / Page / ngày', cLimit), delayBox, autoLab,
        h('span', { className: 'grow' }), h('button', { type: 'button', className: 'btn btn-ghost', textContent: 'Dừng', onclick: () => { stop = true; } }), go),
      h('div', { className: 'hint' }, 'Meta hạn chế nhắn cho khách im lặng quá 24 giờ / 7 ngày; gửi quá nhiều tin giống nhau có thể bị khoá tính năng nhắn tin của Page. Đóng hộp này thì app vẫn gửi tiếp, xem ở thanh trên đầu.'));
    document.body.append(dlg); dlg.showModal(); textHint(); filter();
  }
  // ── Khách không gửi link (gửi ảnh chụp bài / "bài đầu luôn"): tìm bài trên trang khách, so ảnh, xin link ──
  const HAS_LINK = /https?:\/\/|(?:^|\s)(?:www\.)?(?:facebook|fb|tiktok|instagram|youtube|youtu)\.(?:com|be|me|watch)\//i;
  const POST_WORD = /bài (đầu|trên|mới nhất|mới đăng|vừa đăng|ghim|này|đó|kia|đăng)|như (ảnh|hình|trên)|ảnh (trên|này)|trang (của )?(mình|em|chị|anh)|bài của (mình|em|chị|anh)/i;
  const WANT = /like|lai\b|follow|theo dõi|\bfl\b|tim|tym|view|mắt|lượt xem|share|chia sẻ|cmt|bình luận|sub|mem|thành viên|tương tác|cảm xúc/i;
  function needLink(msgs) {
    const list = (msgs || []).filter(m => m.text || m.pic), recent = list.slice(-12), cust = recent.filter(m => m.isCustomer);
    if (!cust.length || recent.some(m => m.isCustomer && HAS_LINK.test(m.text || ''))) return null;
    const pics = cust.filter(m => m.pic).map(m => m.pic).slice(-3), said = cust.slice(-4).some(m => POST_WORD.test(m.text || ''));
    if (!pics.length && !said) return null;
    if (!list.slice(-24).some(m => m.isCustomer && WANT.test(m.text || ''))) return null;
    return { pics, first: cust.slice(-4).some(m => /bài (đầu|trên cùng|mới nhất|mới đăng|vừa đăng)|đầu (luôn|tiên)/i.test(m.text || '')) };
  }
  // Trang Facebook của khách: đã lưu (hồ sơ khách) → UID đọc từ Business Suite (mã liên hệ của khách) → chưa có.
  const savedProfile = c => { const m = S.manual?.[pictureKey(c)] || S.manual?.[c.key]; return m?.profileUrl || (m?.uid ? 'https://www.facebook.com/profile.php?id=' + m.uid : ''); };
  const profileOf = c => savedProfile(c) || (c.bs && /^\d{5,}$/.test(String(c.uid || '')) ? 'https://www.facebook.com/profile.php?id=' + c.uid : '');
  async function saveProfile(c, url) {
    const key = pictureKey(c), all = await DB.get(App.customerUidKey, {}), uid = (String(url).match(/profile\.php\?id=(\d+)/) || [])[1] || '';
    all[key] = S.manual[key] = { ...(S.manual[key] || {}), uid: uid || S.manual[key]?.uid || '', profileUrl: url, url: S.manual[key]?.url || S.pics.get(key) || '', at: Date.now(), auto: false };
    await DB.set(App.customerUidKey, all);
  }
  // Không có / sai trang: tìm theo tên trên Facebook, so ảnh đại diện → { url, sure } hoặc danh sách để chọn.
  const findPeople = c => window.metaDesktop?.fbFindPeople ? window.metaDesktop.fbFindPeople({ name: c.other.name || '', avatar: S.pics.get(pictureKey(c)) || '' }).catch(e => ({ error: e.message })) : Promise.resolve({ error: 'Cần app bản mới nhất.' });
  async function findPostAuto(c, msgs) { // cho Kế hoạch: { link, score } hoặc null
    const nl = needLink(msgs); if (!nl || !window.metaDesktop?.fbFindPosts) return { need: !!nl };
    let url = profileOf(c), r = url ? await window.metaDesktop.fbFindPosts({ url, pics: nl.pics, name: c.other.name || '', auto: true }).catch(() => null) : null;
    if (r?.safe) return { need: true }; // chế độ an toàn Facebook: không tự mở trang cá nhân khách
    if (!r?.posts?.length || r.nameMatch === false) { // chưa có / sai trang: tìm theo tên, chỉ dùng khi ảnh đại diện khớp chắc chắn
      const p = await findPeople(c); if (!(p?.best >= 0)) return { need: true };
      url = p.people[p.best].link; r = await window.metaDesktop.fbFindPosts({ url, pics: nl.pics, name: c.other.name || '' }).catch(() => null);
      if (!r?.posts?.length) return { need: true };
    }
    if (url !== savedProfile(c)) await saveProfile(c, url).catch(() => {});
    const i = r.best >= 0 ? r.best : nl.first && !nl.pics.length ? 0 : -1;
    return { need: true, link: i >= 0 ? r.posts[i].link : '', byImage: r.best >= 0 };
  }
  function drawLinkBar() {
    const box = $('ibLink'); if (!box) return; const c = S.conv, nl = c ? needLink(S.messages) : null;
    if (!nl || S.linkHide === c.id + '|' + c.updated_time) { box.hidden = true; return box.replaceChildren(); }
    box.hidden = false;
    box.replaceChildren(h('span', { className: 'ib-bulk-ico', textContent: '📷' }),
      h('span', { className: 'ib-bulk-txt', textContent: nl.pics.length ? 'Khách gửi ảnh, chưa gửi link bài' : 'Khách nói tới bài nhưng chưa gửi link' }),
      h('button', { type: 'button', className: 'btn btn-soft btn-sm', textContent: '🔎 Tìm bài trên trang khách', onclick: () => findPostDialog(c, nl) }),
      h('button', { type: 'button', className: 'btn btn-soft btn-sm', textContent: '✉ Xin link', title: 'Đưa tin xin link + hướng dẫn lấy link vào ô nhập', onclick: () => askLink(c) }),
      h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: 'Ẩn', onclick: () => { S.linkHide = c.id + '|' + c.updated_time; box.hidden = true; } }));
  }
  async function askLink(c) {
    const tpl = App.templates ? (await App.templates.list().catch(() => [])).find(t => /link/i.test(t.title || '') && /lấy|copy|sao chép|hướng dẫn/i.test((t.title || '') + (t.content || ''))) : null;
    const text = tpl ? App.resolveVars(tpl.content || '', { name: c.other.name || '', pageName: c.page?.name || '' })
      : 'Dạ mình gửi em link bài giúp em nha 🙏\nCách lấy link trên điện thoại: bấm nút "Chia sẻ" dưới bài (hoặc dấu ⋯ góc trên bài) → "Sao chép liên kết" → dán vào đây là được ạ.';
    App.inbox.compose({ key: c.key, text, image: tpl?.imageData || '', autoSend: false });
  }
  async function findPostDialog(c, nl) {
    if (!window.metaDesktop?.fbFindPosts) return toast('Tìm bài cần app Get Helps trên Windows (bản mới nhất).', 6000);
    const urlIn = h('input', { type: 'text', value: profileOf(c), placeholder: 'Link trang Facebook của khách (facebook.com/…)', style: 'flex:1;min-width:0' });
    const body = h('div', { className: 'ib-fp-list' }), st = h('div', { className: 'hint' });
    const dlg = h('dialog', { className: 'svc-dialog ib-fp', onclose: () => dlg.remove() });
    // Bước tìm người: theo tên + ảnh đại diện; chọn sẵn người có ảnh giống, bạn xác nhận.
    const people = async why => {
      st.textContent = (why ? why + ' ' : '') + `Đang tìm "${c.other.name || ''}" trên Facebook, so ảnh đại diện… (10–30 giây)`; body.replaceChildren(); btn.disabled = true;
      const p = await findPeople(c); btn.disabled = false;
      if (p?.error) { st.textContent = [why, '✗ ' + p.error, 'Cách nhanh: ở cột Hộp thư Meta bấm vào tên khách → "Xem trang cá nhân" → chép link → dán vào ô trên → 🔎 Tìm. (App đã lưu chẩn đoán vào Downloads/GetHelps-debug/tim-bai.json, gửi file này để được chỉnh.)'].filter(Boolean).join('\n'); urlIn.value = ''; urlIn.focus(); return; }
      st.textContent = p.best >= 0 ? '✓ Tìm thấy người có ảnh đại diện giống khách: bấm "Đúng người này" để xem bài.' : `Có ${p.people.length} người trùng tên: chọn đúng khách (so ảnh đại diện bên cạnh).`;
      const mine = S.pics.get(pictureKey(c));
      body.replaceChildren(...p.people.map((x, i) => h('div', { className: 'ib-fp-i ib-fp-person' + (i === p.best ? ' on' : '') },
        x.pic ? h('img', { src: x.pic, alt: '' }) : h('div', { className: 'ib-fp-noimg', textContent: '?' }), mine && i === 0 ? null : null,
        h('div', { className: 'ib-fp-meta' }, h('strong', { textContent: x.name + (i === p.best ? '  ✓ ảnh giống khách' : '') }), h('div', { className: 'hint', textContent: x.info || x.link }),
          x.dist != null ? h('div', { className: 'hint', textContent: `Độ khác ảnh đại diện: ${x.dist}/64` }) : null,
          h('div', { className: 'row', style: 'gap:6px' }, h('button', { type: 'button', className: i === p.best ? 'btn btn-primary btn-sm' : 'btn btn-soft btn-sm', textContent: 'Đúng người này', onclick: async () => { urlIn.value = x.link; await saveProfile(c, x.link); go(true); } }),
            h('a', { href: x.link, target: '_blank', rel: 'noopener', className: 'btn btn-ghost btn-sm', textContent: 'Mở' }))))),
        mine ? h('div', { className: 'hint row', style: 'gap:6px;align-items:center' }, 'Ảnh khách trong hộp thư:', h('img', { src: mine, className: 'ib-fp-av', alt: '' })) : null);
    };
    const go = async confirmed => {
      const url = urlIn.value.trim(); if (!url) return people('Chưa có link trang của khách.');
      st.textContent = `Đang mở trang khách và đọc bài mới nhất${nl.pics.length ? ', so với ảnh khách gửi' : ''}… (15–40 giây)`; body.replaceChildren(); btn.disabled = true;
      const r = await window.metaDesktop.fbFindPosts({ url, pics: nl.pics, name: c.other.name || '' }).catch(e => ({ error: e.message })); btn.disabled = false;
      if (r?.error) { if (confirmed !== true) return people('✗ ' + r.error); st.textContent = '✗ ' + r.error; return; }
      const odd = r.nameMatch === false; if (url !== savedProfile(c) && !odd) saveProfile(c, url).catch(() => {});
      const pick = r.best >= 0 ? r.best : nl.first ? 0 : -1;
      st.textContent = `${r.posts.length} bài mới nhất trên trang khách.` + (r.compared ? (r.best >= 0 ? ' ✓ Đã tìm thấy bài giống ảnh khách gửi.' : ' Chưa thấy bài nào giống hẳn ảnh khách gửi: bạn tự nhìn chọn.') : '') + (nl.first && r.best < 0 ? ' Khách nói "bài đầu": chọn sẵn bài đầu tiên.' : '');
      if (odd) st.textContent = `⚠ Trang này mang tên "${r.head || '?'}", có thể không phải ${c.other.name || 'khách'}. ` + st.textContent;
      body.replaceChildren(odd ? h('button', { type: 'button', className: 'btn btn-soft btn-sm', textContent: '🔎 Không phải khách → tìm theo tên + ảnh đại diện', onclick: () => people('') }) : null, ...r.posts.map((p, i) => h('div', { className: 'ib-fp-i' + (i === pick ? ' on' : '') },
        p.thumb ? h('img', { src: p.thumb, alt: '' }) : h('div', { className: 'hint', textContent: '(không có ảnh xem trước)' }),
        h('div', { className: 'ib-fp-meta' }, i === pick ? h('strong', { textContent: r.best === i ? '✓ Giống ảnh khách gửi nhất' : '★ Bài đầu tiên' }) : null,
          h('div', { className: 'hint', textContent: p.text || '(không có chữ)' }), p.dist != null ? h('div', { className: 'hint', textContent: `Độ khác ảnh: ${p.dist}/64` }) : null,
          h('div', { className: 'row', style: 'gap:6px' },
            h('button', { type: 'button', className: 'btn btn-primary btn-sm', textContent: 'Chọn bài này → tạo đơn', onclick: () => { dlg.close(); if (odd) saveProfile(c, url).catch(() => {}); App.services.bulkDialog({ page: c.page, key: c.key, name: c.other.name || '', messages: S.messages }, [p.link]); } }),
            h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: 'Hỏi khách bài này', title: 'Đưa tin "có phải bài này không" + link vào ô nhập', onclick: () => { dlg.close(); App.inbox.compose({ key: c.key, text: `Dạ có phải bài này không ạ?\n${p.link}`, autoSend: false }); } }),
            h('a', { href: p.link, target: '_blank', rel: 'noopener', className: 'btn btn-ghost btn-sm', textContent: 'Mở' }))))));
    };
    const btn = h('button', { type: 'button', className: 'btn btn-soft', textContent: '🔎 Tìm', onclick: () => go(true) });
    dlg.append(h('div', { className: 'card-head' }, h('h3', { className: 'card-title', textContent: '🔎 Tìm bài trên trang của ' + (c.other.name || 'khách') }), h('button', { type: 'button', className: 'icon-btn', 'aria-label': 'Đóng', textContent: '×', onclick: () => dlg.close() })),
      h('div', { className: 'row', style: 'gap:8px' }, urlIn, btn), nl.pics.length ? h('div', { className: 'row', style: 'gap:6px' }, h('span', { className: 'hint', textContent: 'Ảnh khách gửi:' }), ...nl.pics.map(u => h('img', { src: u, className: 'ib-fp-shot', alt: '' }))) : null, st, body);
    document.body.append(dlg); dlg.showModal(); go(false);
  }
  // ── Cho Kế hoạch tự động (js/auto.js): làm việc với Hộp thư không qua giao diện ──
  const autoWait = ms => new Promise(r => setTimeout(r, ms));
  async function autoOpen(c) {
    if (App.current() !== 'inbox') App.show('inbox');
    if (!App.inbox.openId(c.id)) throw Error('hội thoại không còn trong danh sách');
    for (let t = 0; t < 80 && !(S.conv?.id === c.id && S.draftReady); t++) await autoWait(250);
    if (!(S.conv?.id === c.id && S.draftReady)) throw Error('chưa mở được hội thoại');
  }
  // Hỏi ChatGPT; lỗi / trả sai dạng → mở phiên mới hỏi lại (tối đa 3 lần).
  async function autoAsk(prompt, ok) {
    let last = '';
    for (let k = 0; k < 3; k++) {
      const r = await App.gptAsk({ prompt, fresh: k > 0 });
      if (r?.error === 'login') throw Error('Chưa đăng nhập ChatGPT trong app');
      if (!r?.error && ok(r.text)) return r.text;
      last = r?.error || 'ChatGPT trả sai dạng';
    }
    throw Error('AI lỗi: ' + last);
  }
  App.inbox.auto = {
    async refresh() {
      if (App.pages.length && Date.now() - (S.lastListAt || 0) > 60e3) await load(true).catch(() => {});
      if (!S.stages || Date.now() - (S.stagesAt || 0) > 60e3) await computeStages().catch(() => {});
    },
    convs: () => S.convs, stage: c => S.stages?.get(c.id) || {}, labels: c => S.crm?.[c.key]?.labels || [], plat: c => platOf(c), busy: () => !!S.sending,
    texts: convTexts, open: autoOpen,
    // Đọc tin 1 khách KHÔNG mở hội thoại trên màn hình (Telegram chép tin sang chủ đề của khách).
    async peek(c) {
      if ((c.bs || c.zalo) && window.metaDesktop?.readThread && S.conv?.id !== c.id) {
        const r = await window.metaDesktop.readThread({ pageId: String(c.page.id), uid: c.uid, bg: true }).catch(() => null);
        if (r?.messages?.length) { const keep = { snippet: c.snippet, messages: r.messages.filter(m => !/^blob:/.test(m.pic || '')).slice(-60) };
          bsMsgCache.set(c.id, keep); DB.set('bsMsg:' + c.id, keep).catch(() => {}); return bsMsgs(keep.messages); }
      }
      return convTexts(c);
    },
    async send(c, text, image = '') { await autoOpen(c); const ok = await App.inbox.compose({ key: c.key, text, image, autoSend: true }); if (ok !== true) throw Error(ok); },
    async sendKey(key, text, image = '') { const c = S.convs.find(x => x.key === key); if (!c) throw Error('khách không còn trong danh sách hội thoại'); return this.send(c, text, image); },
    messagesOf: async c => { await autoOpen(c); for (let t = 0; t < 32 && !S.messages?.length; t++) await autoWait(250); await autoWait(1500); return S.conv?.id === c.id ? S.messages || [] : []; },
    // AI trả lời 1 khách (đang mở): câu đầu tiên AI soạn + bảng giá nếu AI chọn.
    async aiReply(c, msgs, note = '') {
      if (!App.hasAI()) throw Error('Cần app Get Helps trên Windows');
      const cx = await App.services.aiContext(c.key).catch(() => ({ prices: [], orders: [], pending: [] }));
      const shop = await aiShop({ shop: c.page?.name || '', ...(cx.invoice?.shop ? cx.invoice : {}) }), pts = await priceTpls(shop);
      const tpls = App.templates ? (await App.templates.list().catch(() => [])).filter(t => t.content).slice(0, 8) : [];
      const text = await autoAsk(aiPrompt({ shop, cx, tpls, msgs: msgs.filter(m => m.text || m.pic).map(m => m.text ? m : { ...m, text: '[gửi một ảnh]' }), name: c.other.name, bank: cx.bank, pts, note }), t => aiParse(t).replies.length > 0);
      const { replies, price } = aiParse(text), pt = pts.find(p => p.code === price) || null;
      return { ...withPrice(replies[0], pt, c), pt };
    },
    // AI soạn tin remarketing cho nhiều khách (mỗi lượt 5 khách) → Map(c.id → { text, image })
    async aiMass(list, { mode = 'ai', goal = '' } = {}, onStep) {
      if (!App.hasAI()) throw Error('Cần app Get Helps trên Windows');
      const P = App.services, base = await P.aiContext('').catch(() => ({ prices: [] }));
      const shop = await aiShop({ shop: list[0]?.page?.name || '', ...(base.invoice?.shop ? base.invoice : {}) }), pts = await priceTpls(shop), out = new Map();
      for (let i = 0; i < list.length; i += 5) {
        const part = list.slice(i, i + 5), items = []; onStep?.(`AI soạn ${Math.min(i + 5, list.length)}/${list.length}`);
        for (const [k, c] of part.entries()) { const cx = await P.aiContext(c.key).catch(() => ({ orders: [], pending: [] }));
          items.push({ id: 'k' + (k + 1), name: c.other.name, orders: cx.orders || [], pending: cx.pending || [], msgs: await convTexts(c) }); }
        const parse = t => { try { const x = String(t || '').replace(/```(?:json)?/gi, ''), j = JSON.parse(x.slice(x.indexOf('{'), x.lastIndexOf('}') + 1)); return Array.isArray(j.msgs) ? j.msgs : null; } catch { return null; } };
        let msgs = null; try { msgs = parse(await autoAsk(massPrompt({ shop, bank: base.bank, prices: base.prices || [], mode, goal, tpl: goal, items, pts }), t => !!parse(t))); } catch (e) { if (/đăng nhập/.test(e.message)) throw e; }
        part.forEach((c, k) => { const m = (msgs || []).find(x => String(x.id) === 'k' + (k + 1)); if (!m?.text) return;
          const t = mode === 'rewrite' ? P.dukFill(String(m.text), { name: c.other.name, q: S.stages?.get(c.id)?.q }) : String(m.text);
          out.set(c.id, withPrice(t, pts.find(p => p.code === m.price) || null, c)); });
      }
      return out;
    },
    needLink: (c, msgs) => needLink(msgs), findPost: (c, msgs) => findPostAuto(c, msgs),
    fill: (tpl, c) => App.services.dukFill(tpl, { name: c.other.name, q: S.stages?.get(c.id)?.q }),
    sentToday, MASS_SENT
  };
  async function drawWarr() {
    const box = $('ibWarr'); if (!box) return;
    const c = S.conv; if (!c || !App.services?.complaintInfo) { box.hidden = true; return; }
    const info = await App.services.complaintInfo(c.key, S.messages).catch(() => null);
    const drops = (await App.services.dropGroups?.(c.key).catch(() => []) || []).filter(g => g.drop); if (S.conv !== c) return;
    const sig = c.id + '|' + (info?.said || '') + '|' + drops.map(g => g.drop.at).join(',');
    if ((!info && !drops.length) || S.warrHide.has(sig)) { box.hidden = true; return box.replaceChildren(); }
    box.hidden = false;
    const ctx = { page: c.page, key: c.key, name: c.other.name || '', messages: S.messages }, okDrops = drops.filter(g => g.ok);
    box.replaceChildren(h('span', { className: 'ib-bulk-ico', textContent: drops.length ? '📉' : '🛡' }),
      h('span', { className: 'ib-bulk-txt', title: info?.said || '', textContent: drops.length
        ? `App phát hiện tụt ${drops.length} link (${drops.map(g => `thiếu ${g.drop.lost.toLocaleString('vi-VN')}`).join(', ')}) · ${okDrops.length} còn bảo hành`
        : `Khách báo tụt · ${info.ok}/${info.groups.length} link còn bảo hành` }),
      okDrops.length ? h('button', { type: 'button', className: 'btn btn-primary btn-sm', textContent: '🛡 Bảo hành + nhắn khách', title: 'Gửi refill Baostar (miễn phí) cho link tụt còn bảo hành, rồi nhắn khách', onclick: async e => { e.target.disabled = true; await App.services.quickWarranty(c.key, { groups: okDrops }); drawWarr().catch(() => {}); } })
        : h('button', { type: 'button', className: 'btn btn-primary btn-sm', textContent: 'Bảo hành', onclick: () => App.services.warrantyDialog(ctx) }),
      h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: '🔎 Kiểm tra / hỗ trợ', title: 'Xem trạng thái đơn trên Baostar, đo số thật, gửi hỗ trợ cho Baostar', onclick: () => App.services.checkDialog(ctx) }),
      h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: 'Ẩn', title: 'Ẩn thanh này (khách nhắn báo tụt lần sau sẽ hiện lại)', onclick: () => { S.warrHide.add(sig); box.hidden = true; } }));
  }
  async function drawBulk() {
    drawWarr().catch(() => {}); drawDuk().catch(() => {}); drawLinkBar();
    const box = $('ibBulk'); if (!box) return;
    const c = S.conv; if (!c || !App.services?.bulkDialog) { box.hidden = true; return; }
    const links = App.services.linksIn(S.messages || []); // mới nhất trước
    const done = await App.services.orderedLinks().catch(() => new Map()); if (S.conv !== c) return;
    const open = links.filter(l => !done.has(App.services.linkKey(l))), picked = [...S.pickLinks];
    if (!picked.length && open.length < 2) { box.hidden = true; return box.replaceChildren(); }
    const use = picked.length ? picked : open.slice().reverse(); // theo thứ tự khách gửi
    box.hidden = false;
    box.replaceChildren(h('span', { className: 'ib-bulk-ico', textContent: '🧾' }),
      h('span', { className: 'ib-bulk-txt', textContent: picked.length ? `Đã chọn ${picked.length} link` : `Khách gửi ${open.length} link chưa lên đơn` }),
      h('button', { type: 'button', className: 'btn btn-primary btn-sm', textContent: `Tạo đơn hàng loạt (${use.length})`,
        onclick: () => App.services.bulkDialog({ page: c.page, key: c.key, name: c.other.name || '', messages: S.messages }, use) }),
      picked.length ? h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: 'Bỏ chọn', onclick: () => { S.pickLinks.clear(); syncTicks(); drawBulk(); } })
        : h('span', { className: 'hint', textContent: 'hoặc tích từng link trong tin' }));
  }
  App.inbox.bulkDone = () => { S.pickLinks.clear(); syncTicks(); drawBulk(); };
  // Huỷ báo giá trên thanh trạng thái → mở lại hộp tạo đơn với đúng các link đó (1 link: hộp Tạo đơn thường).
  App.inbox.reopenBulk = links => { const c = S.conv; if (!c) return; const ctx = { page: c.page, key: c.key, name: c.other.name || '', messages: S.messages };
    if (links.length > 1) App.services.bulkDialog(ctx, links); else App.services.createDialog({ ...ctx, dock: true }, links[0]); };
  // ── Cảm xúc + trả lời trích dẫn (Business Suite và Zalo) ──
  const EMO = ['👍', '❤️', '😆', '😮', '😢', '😡'];
  const canAct = (c, m) => !!(c.bs && m.mid && window.metaDesktop?.reactThread);
  const shareEls = (c, share, mine) => !share ? [] : [
    h('a', { className: 'msg-share', href: share, target: '_blank', rel: 'noopener', title: share }, h('span', { textContent: '🔗 Bài chia sẻ' }), h('small', { textContent: share.replace(/^https?:\/\/(www\.|m\.)?/, '').slice(0, 46) })),
    !mine && App.services?.createDialog ? linkActs(c, App.services.linksIn([{ isCustomer: true, text: share }])[0] || share) : null];
  function msgBubble(c, m) {
    // Khách chia sẻ bài (thẻ chia sẻ, không có chữ link): hiện thẻ link + nút Tạo đơn như link thường.
    const share = m.share && !String(m.text || '').includes(m.share) ? m.share : '';
    const bub = h('div', { className: 'msg' + (m.mine ? ' me' : '') }, richText(c, m.text, !m.mine),
      ...shareEls(c, share, m.mine), m.pic ? picEl(m.pic) : null,
      m.re?.length ? h('div', { className: 'msg-re', title: m.re.map(x => (x.mine ? 'Bạn' : c.other.name) + ' ' + x.e).join(' · ') }, ...m.re.map(x => h('span', { className: x.mine ? 'mine' : '', textContent: x.e }))) : null);
    if (!canAct(c, m)) return bub;
    const acts = h('div', { className: 'msg-acts' },
      h('button', { type: 'button', title: 'Thả cảm xúc', textContent: '😊', onclick: e => { e.stopPropagation(); emoPop(c, m, e.currentTarget); } }),
      h('button', { type: 'button', title: 'Trả lời tin này', textContent: '↩', onclick: e => { e.stopPropagation(); setReply(c, m); } }));
    const wrap = h('div', { className: 'msg-wrap' + (m.mine ? ' me' : '') }, bub, acts);
    wrap.oncontextmenu = e => { e.preventDefault(); msgMenu(c, m, e.clientX, e.clientY); };
    return wrap;
  }
  const closePop = () => document.querySelectorAll('.ib-emo-pop, .ib-msg-menu').forEach(x => x.remove());
  document.addEventListener('click', e => { if (!e.target.closest?.('.ib-emo-pop, .ib-msg-menu')) closePop(); });
  document.addEventListener('keydown', e => { if (e.key === 'Escape') closePop(); });
  const emoRow = (c, m) => h('div', { className: 'ib-emo-row' }, ...EMO.map(e => h('button', { type: 'button', className: (m.re || []).some(x => x.mine && x.e === e) ? 'on' : '', title: e, textContent: e,
    onclick: ev => { ev.stopPropagation(); closePop(); reactTo(c, m, e); } })));
  function place(el, x, y) { document.body.append(el); const r = el.getBoundingClientRect(); el.style.left = Math.max(8, Math.min(x, innerWidth - r.width - 8)) + 'px'; el.style.top = Math.max(8, Math.min(y, innerHeight - r.height - 8)) + 'px'; }
  function emoPop(c, m, btn) { closePop(); const r = btn.getBoundingClientRect(); place(h('div', { className: 'ib-emo-pop' }, emoRow(c, m)), r.left - 90, r.top - 46); }
  function msgMenu(c, m, x, y) {
    closePop();
    const item = (t, fn) => h('button', { type: 'button', className: 'ib-mm-item', textContent: t, onclick: ev => { ev.stopPropagation(); closePop(); fn(); } });
    place(h('div', { className: 'ib-msg-menu' }, emoRow(c, m), item('↩ Trả lời', () => setReply(c, m)),
      m.text ? item('📋 Sao chép', () => navigator.clipboard.writeText(m.text).then(() => toast('Đã sao chép.'))) : null), x, y);
  }
  async function reactTo(c, m, e) {
    // Bấm lại đúng cảm xúc mình đã thả = bỏ (Business Suite); Zalo chỉ thả thêm được.
    const mineNow = (m.re || []).find(x => x.mine)?.e, emoji = mineNow === e && !c.zalo ? '' : e;
    const before = m.re; m.re = [...(m.re || []).filter(x => !x.mine), ...(emoji ? [{ e: emoji, mine: true }] : [])]; if (S.conv === c && c.bsLast) drawBs(c, c.bsLast, { silent: true });
    const r = await window.metaDesktop.reactThread({ pageId: String(c.page.id), uid: c.uid, mid: m.mid, ts: m.ts, emoji }).catch(err => ({ error: err.message }));
    if (r?.error) { m.re = before; if (S.conv === c && c.bsLast) drawBs(c, c.bsLast, { silent: true }); return toast(r.error, 15000); }
    if (S.conv === c && r?.messages?.length) drawBs(c, r, { silent: true });
  }
  function setReply(c, m) {
    S.reply = { id: c.id, mid: m.mid, text: m.text || (m.pic ? '[Ảnh]' : ''), mine: m.mine };
    drawReply(); $('ibText')?.focus();
  }
  function drawReply() {
    const box = $('ibReply'); if (!box) return;
    const r = S.reply && S.conv?.id === S.reply.id ? S.reply : null;
    box.hidden = !r;
    box.replaceChildren(...(r ? [h('span', { className: 'ib-reply-ico', textContent: '↩' }), h('div', { className: 'ib-reply-txt' }, h('b', { textContent: 'Trả lời ' + (r.mine ? 'chính bạn' : S.conv.other.name) }), h('span', { textContent: r.text.slice(0, 140) })),
      h('button', { type: 'button', className: 'icon-btn', title: 'Bỏ trả lời', textContent: '✕', onclick: () => { S.reply = null; drawReply(); } })] : []));
  }
  function drawBs(c, r, { silent = false, older = false, keepTop = false } = {}) {
    watchThreadScroll();
    const prevCount = c.bsShownCount || 0;
    const thread = $('ibThread'), atBottom = thread.scrollHeight - thread.clientHeight - thread.scrollTop < 70;
    const all = r.messages || [];
    { const tail = []; for (let i = all.length - 1; i >= 0 && tail.length < 8; i--) { const m = all[i]; if (m.sep) continue; if (m.mine) break; tail.push(m); }
      if (tail.some(m => m.pic)) notePay(c.key, 'pic'); else if (tail.some(m => PAY_SAID.test(m.text || ''))) notePay(c.key, 'text'); else if (S.payHint.has(c.key) && all.some(m => m.mine)) { S.payHint.delete(c.key); drawOrder().catch(() => {}); } }
    c.bsLast = r; if (r.rcpt) c.rcpt = r.rcpt; c.domRc = r.domRc || '';
    if (!silent && !older && !keepTop) c.bsShow = BS_STEP;
    let start = Math.max(0, all.length - (c.bsShow || BS_STEP));
    if (start > 0 && all[start - 1]?.sep) start--; // giữ mốc giờ đi kèm tin đầu
    const msgs = all.slice(start), hiddenOld = start;
    const prevH = thread.scrollHeight, prevTop = thread.scrollTop;
    thread.replaceChildren(
      h('div', { style: 'text-align:center;margin:4px 0' }, h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: hiddenOld ? `Xem tin cũ hơn (${hiddenOld})` : 'Tải tin cũ hơn', onclick: () => bsOlder(c) })),
      ...tmRows(c, msgs, (m, first) => h('div', { className: 'msgrow' + (m.mine ? ' me' : ''), dataset: m.mine ? { bsMe: '1', ts: String(m.ts || 0) } : { bsCus: '1' } },
          m.mine ? h('span', { className: 'rc-slot' }) : first ? messageAvatar(c, 32) : h('span', { className: 'tm-ava-gap' }),
          msgBubble(c, m)), m => m.mine, m => m.ts),
      msgs.length ? null : empty('Chưa đọc được tin nào.'));
    drawRcpt(c);
    // Hiện thêm tin cũ: giữ nguyên chỗ đang đọc (không nhảy).
    thread.scrollTop = keepTop ? thread.scrollHeight - prevH + prevTop : !silent || atBottom ? thread.scrollHeight : thread.scrollTop;
    if (!keepTop && (!silent || atBottom)) { S.stickUntil = Date.now() + (silent ? 1200 : 2500); S.atBottom = true; }
    const cnt = all.filter(m => !m.sep).length; c.bsShownCount = cnt;
    if (silent && !atBottom && !keepTop && cnt > prevCount && prevCount) { const b = $('ibNewMsg'); if (b) b.hidden = false; }
    thread.onscroll = () => { if (thread.scrollTop < 40 && S.conv === c && !c.bsOlderBusy && thread.scrollHeight > thread.clientHeight + 40) bsOlder(c, true); };
  }
  // Kiểu Teams: mốc ngày ở giữa, đầu mỗi cụm tin có tên khách + giờ (tin của mình: chỉ giờ, bên phải),
  // vạch "Tin nhắn đọc gần đây nhất" trước các tin khách nhắn mà bạn chưa đọc lúc mở hội thoại.
  const WD = ['Chủ Nhật', 'Thứ Hai', 'Thứ Ba', 'Thứ Tư', 'Thứ Năm', 'Thứ Sáu', 'Thứ Bảy'];
  function tmTime(ts) {
    if (!ts) return ''; const d = new Date(ts), now = new Date(), t = hm(ts);
    if (d.toDateString() === now.toDateString()) return t;
    if (d.toDateString() === new Date(now - 864e5).toDateString()) return 'Hôm qua ' + t;
    if (now - d < 6 * 864e5) return WD[d.getDay()] + ' ' + t;
    return `${d.getDate()}/${d.getMonth() + 1}${d.getFullYear() !== now.getFullYear() ? '/' + d.getFullYear() : ''} ${t}`;
  }
  function tmRows(c, msgs, row, mineOf, tsOf) {
    const out = [], lr = S.lastRead?.id === c.id ? S.lastRead.n : 0;
    let lrAt = -1; if (lr) { const tail = []; for (let j = msgs.length - 1; j >= 0; j--) { const x = msgs[j]; if (x.sep) continue; if (mineOf(x)) break; tail.push(j); } if (tail.length) lrAt = tail[Math.min(lr, tail.length) - 1]; }
    msgs.forEach((m, i) => {
      // Mốc ngày ở giữa chỉ ghi ngày ("Thứ Bảy", "Hôm nay"); giờ đã có ở dòng tên ngay dưới.
      if (m.sep) { const nx = msgs[i + 1]; return out.push(h('div', { className: 'tm-sep', textContent: nx && !nx.sep && tsOf(nx) ? m.sep.replace(/[,\s]*\d{1,2}:\d{2}(\s*(SA|CH|AM|PM))?$/i, '') || m.sep : m.sep })); }
      const prev = msgs[i - 1], mine = !!mineOf(m);
      let first = !prev || !!prev.sep || !!mineOf(prev) !== mine || (tsOf(m) && tsOf(prev) && tsOf(m) - tsOf(prev) > 10 * 60e3);
      if (i === lrAt) { out.push(h('div', { className: 'tm-lastread', textContent: 'Tin nhắn đọc gần đây nhất' })); first = true; }
      if (first) out.push(h('div', { className: 'tm-meta ' + (mine ? 'me' : 'cus') }, mine ? null : h('b', { textContent: c.other.name || 'Khách' }), h('span', { textContent: tmTime(tsOf(m)) })));
      out.push(row(m, first));
    });
    return out;
  }
  // Trạng thái tin của Page như Business Suite: ○ đang gửi · ✓ đã gửi · ● đã nhận · avatar khách = đã xem tới tin đó.
  // Chỉ hiện ở các tin cuối của Page (khách chưa nhắn lại); mốc lấy từ dữ liệu gốc (đã nhận / đã xem của khách).
  const hm = at => { const d = new Date(at); return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`; };
  function drawRcpt(c) {
    const thread = $('ibThread'); if (!thread?.querySelectorAll || S.conv !== c) return;
    thread.querySelectorAll('.rc-note').forEach(el => el.remove());
    const rows = [...thread.querySelectorAll('.msgrow[data-bs-me], .msgrow[data-bs-cus]')].filter(r => !r.classList.contains('ib-pending'));
    rows.forEach(r => r.querySelector(':scope > .rc-slot')?.replaceChildren());
    let k = rows.length; while (k > 0 && rows[k - 1].dataset.bsMe) k--;
    const tail = rows.slice(k); if (!tail.length) return;
    const rc = c.rcpt || {}, read = rc.read || 0, dlv = rc.dlv || 0, ts = r => Number(r.dataset.ts) || 0;
    const last = tail[tail.length - 1], lt = ts(last);
    // Tin không có giờ (đọc từ màn hình): so mốc với giờ tin cuối của hội thoại, hoặc dùng trạng thái Business Suite đang hiện.
    const lastAt = lt || (c.fromCustomer === false ? c.lastAt || Date.parse(c.updated_time) || 0 : 0);
    let seenRow = null; for (const r of tail) if (ts(r) && ts(r) <= read) seenRow = r;
    if (!seenRow && (!lt || c.zalo) && ((!lt && lastAt && read >= lastAt - 1000) || c.domRc === 'seen')) seenRow = last;
    const slot = r => r.querySelector(':scope > .rc-slot');
    let note;
    if (seenRow) {
      const url = S.pics.get(pictureKey(c)) || '';
      slot(seenRow).replaceChildren(h('span', { className: 'rc seen', title: read ? 'Đã xem lúc ' + hm(read) : 'Đã xem' }, App.avatar(c.other.name, url, 14)));
      if (seenRow === last) note = read ? 'Đã xem · ' + hm(read) : 'Đã xem';
    }
    if (seenRow !== last) {
      const got = (lastAt && lastAt <= dlv) || c.domRc === 'dlv';
      slot(last).replaceChildren(h('span', { className: 'rc ' + (got ? 'dlv' : 'sent'), title: got ? 'Khách đã nhận' : 'Đã gửi' }));
      note = got ? 'Đã nhận' : 'Đã gửi';
    }
    if (note) last.after(h('div', { className: 'rc-note', textContent: note }));
  }
  App.inbox.bsReceipt = (id, rc) => {
    if (!rc) return;
    const row = S.convs.find(x => x.id === 'bs:' + id); if (row) row.rcpt = rc;
    const c = S.conv; if (c?.bs && `${c.page.id}:${c.uid}` === id) { c.rcpt = rc; drawRcpt(c); }
  };
  async function bsOlder(c, auto = false) {
    const r = c.bsLast; if (!r || S.conv !== c) return;
    const shown = c.bsShow || BS_STEP, total = (r.messages || []).length;
    if (shown < total) { c.bsShow = shown + BS_STEP; drawBs(c, r, { silent: true, keepTop: true }); return; }
    if (auto && c.bsNoOlderAt && Date.now() - c.bsNoOlderAt < 15e3) return; // vừa tải mà không có thêm: đừng tải liên tục khi cuộn
    c.bsOlderBusy = true;
    try { c.bsShow = shown + BS_STEP; await openBs(c, { silent: true, older: true }); if ((c.bsLast?.messages || []).length <= total) c.bsNoOlderAt = Date.now(); }
    finally { c.bsOlderBusy = false; }
  }
  // Ảnh mẫu tin có thể là link: đổi sang data URL để đưa vào Business Suite từ bộ nhớ.
  const asDataUrl = async src => src.startsWith('data:') ? src : fetch(src).then(r => r.blob()).then(b => new Promise((ok, no) => { const f = new FileReader(); f.onload = () => ok(f.result); f.onerror = no; f.readAsDataURL(b); }));
  // Tự gắn nhãn theo lời khách + khung CRM; dùng chung cho hội thoại API và Business Suite (Business Suite không có PSID).
  // Thanh trạng thái đơn của khách đang mở (trên ô nhập tin) + chip 💳/🚀 trong danh sách khách.
  async function drawOrder() {
    if (!App.services?.orderStates) return;
    S.orderMap = await App.services.orderStates().catch(() => S.orderMap);
    const box = $('ibOrder'); if (!box) return;
    const bar = S.conv ? App.services.orderBar(S.orderMap?.get(S.conv.key), S.payHint?.get(S.conv.key)) : null;
    const key = S.conv?.key, nudge = key && App.services.nudgeCard ? await App.services.nudgeCard(key).catch(() => null) : null;
    if (S.conv?.key !== key) return;
    box.hidden = !bar && !nudge; box.replaceChildren(...[nudge, bar].filter(Boolean)); drawCTabs();
    if (App.current() === 'inbox') drawList();
  }
  App.inbox.orderChanged = () => { S.stagesAt = 0; drawOrder().catch(() => {}); drawBulk().catch(() => {}); };
  setInterval(() => { if (App.current() === 'inbox' && !document.hidden) drawOrder().catch(() => {}); }, 60e3);
  async function tagAndCrm(c, { render, synced }) {
    const st = await settings();
    if (S.conv !== c) return;
    const psid = c.bs ? S.crm?.[c.key]?.psid || '' : c.other.id;
    // Chỉ khớp lại khi đọc được tin của khách (đọc lỗi / chưa có tin khách thì giữ nguyên nhãn).
    if (st.autoTag && S.messages.some(m => m.isCustomer && m.text))
      await App.crm.syncAutoLabels(c.key, InboxRules.detectAutoLabels(S.messages, st.rules), { pageId: c.page.id, pageName: c.page.name, name: c.other.name, psid }, st.rules.map(r => r.label));
    S.crm = await App.crm.all();
    if (S.conv !== c) return;
    $('ibCrm').hidden = false;
    if (render) await App.crm.renderPanel($('ibCrm'), { page: c.page, psid, name: c.other.name || '', messages: S.messages, isCurrent: () => draftKey(S.conv) === draftKey(c) });
    if (render && App.services && S.conv === c) $('ibCrm').append(App.services.inboxBox({ page: c.page, key: c.key, name: c.other.name || '', messages: S.messages }));
    if (render && App.services?.customerPanel && S.conv === c) $('ibCrm').append(App.services.customerPanel({ page: c.page, key: c.key, name: c.other.name || '', messages: S.messages })); // quản lý đơn của khách ngay trong Hộp thư
    if (render) drawOrder();
    drawList();
    // Nhãn gắn / gỡ trên Business Suite hay điện thoại kéo về, nhãn trong app đẩy lên. Lỗi thì thôi, lần mở sau khớp lại.
    if (render && !synced && !c.zalo) App.crm.syncMeta(c.page, psid, c.key, { pageId: c.page.id, pageName: c.page.name, name: c.other.name, psid })
      .then(async changed => { if (!changed || S.conv !== c) return; S.crm = await App.crm.all(); await tagAndCrm(c, { render: true, synced: true }); }).catch(() => {});
  }
  // Nút trên đầu hội thoại (khách có mã Messenger): bot gửi kịch bản ngay cho khách này; chặn khách.
  function headTools(c) {
    const psid = c.bs ? S.crm?.[c.key]?.psid || '' : c.other.id; if (!/^\d+$/.test(psid)) return [];
    return [h('button', { type: 'button', className: 'th-btn', textContent: 'Gửi kịch bản', title: 'Bot gửi 1 kịch bản (hoặc 1 bước) cho khách này', onclick: () => sendFlow(c, psid) }),
      h('button', { type: 'button', className: 'th-btn', textContent: 'Chặn', title: 'Chặn khách này khỏi Page', onclick: async () => {
        if (!confirm(`Chặn ${c.other.name || 'khách này'} khỏi ${c.page.name}? Khách không nhắn tin và bình luận được nữa.`)) return;
        try { await App.blockPerson(c.page, { psid }); toast('Đã chặn khách.'); } catch (e) { toast('Chưa chặn được: ' + e.message, 6000); } } })];
  }
  async function sendFlow(c, psid) {
    let flows; try { flows = (await App.fbAdmin('flows')).flows || []; } catch (e) { return toast(e.message, 6000); }
    if (!flows.length) return toast('Chưa có kịch bản. Tạo ở Tự động › Kịch bản.');
    const flow = h('select', { onchange: () => steps() }, ...flows.map(f => h('option', { value: f.id, textContent: f.name }))), step = h('select');
    const steps = () => step.replaceChildren(h('option', { value: '', textContent: 'Cả kịch bản (từ đầu)' }), ...(flows.find(f => f.id === flow.value).steps || []).map(s => h('option', { value: s.id, textContent: `Chỉ bước ${s.id}: ${App.flowStepLabel(s)}`.slice(0, 90) })));
    steps();
    const go = h('button', { type: 'button', className: 'btn btn-primary', textContent: `Gửi cho ${c.other.name || 'khách'}`, onclick: async () => {
      go.disabled = true;
      try { await App.fbAdmin('run_flow', { pageId: c.page.id, psid, flowId: flow.value, ...(step.value ? { stepId: step.value } : {}) }); dlg.close(); toast('Bot đã gửi kịch bản.'); if (S.conv === c) (c.bs ? openBs(c, { silent: true }) : openConv(c)); }
      catch (e) { toast('Chưa gửi được: ' + e.message, 8000); go.disabled = false; } } });
    const dlg = App.dialog('Gửi kịch bản', h('label', { className: 'field' }, 'Kịch bản', flow), h('label', { className: 'field' }, 'Gửi phần nào', step), h('div', { className: 'row', style: 'justify-content:flex-end;margin-top:10px' }, go));
  }
  async function sendBs(c, text, sig) {
    const image = S.image, tpl = S.tpl, reply = S.reply?.id === c.id && text ? S.reply : null;
    S.sending = true; updateSendState();
    // Xoá ô nhập + hiện tin (chữ, ảnh) "Đang gửi…" ngay, không chờ Business Suite xác nhận; lỗi thì trả chữ / ảnh lại ô nhập.
    let pending = null;
    if ((text || image) && S.conv === c) {
      $('ibText').value = ''; S.tpl = null; S.image = ''; drawAttach(); saveDraft();
      if (reply) { S.reply = null; drawReply(); }
      pending = h('div', { className: 'msgrow me ib-pending' }, h('div', { className: 'msg me' }, reply ? h('div', { className: 'msg-quote', textContent: '↩ ' + reply.text.slice(0, 80) }) : null, text || null,
        image ? picEl(image) : null),
        h('span', { className: 'rc-slot' }, h('span', { className: 'rc sending', title: 'Đang gửi' })),
        h('span', { className: 'hint', textContent: image ? 'Đang gửi ảnh…' : 'Đang gửi…' }));
      $('ibThread').append(pending); toBottom(true);
    }
    try {
      const data = image ? await asDataUrl(image).catch(() => { throw new Error('Không đọc được ảnh đính kèm.'); }) : '';
      const r = await window.metaDesktop.sendThread({ pageId: String(c.page.id), uid: c.uid, text, image: data, ...(reply ? { replyTo: reply.mid } : {}) });
      if (r?.warn) toast(r.warn, 6000);
      // Chữ đã đi, chỉ thiếu ảnh: xoá chữ khỏi ô nhập (giữ ảnh) để bấm gửi lại không lặp tin.
      if (r.error && /^Chữ đã gửi/.test(r.error) && S.conv === c && $('ibText').value.trim() === text) { $('ibText').value = ''; await saveDraft(); updateSendState(); }
      if (r.error && /^Chữ đã gửi/.test(r.error) && pending) { pending.remove(); pending = null; if (S.conv === c && !S.image) { S.image = image; drawAttach(); saveDraft(); } }
      // Lỗi mà tin có thể đã đi (cả tin hoặc phần chữ): nhớ lại để không gửi trùng; lỗi chắc chắn chưa đi thì cho gửi lại ngay.
      const unsure = /^(Đã bấm gửi|Chữ đã gửi)/.test(r.error || '');
      if (!r.error || unsure) S.lastSent = { sig, at: Date.now(), unsure };
      if (r.error) throw new Error(r.error === 'login' ? (c.zalo ? 'Chưa đăng nhập Zalo trong app.' : 'Chưa đăng nhập Business Suite trong app.') : r.error);
      if (tpl) await App.recordTemplateUse(tpl, c.key);
      c.fromCustomer = false;
      if (S.conv === c) { if (!pending && $('ibText').value.trim() === text && S.image === image) { $('ibText').value = ''; S.image = ''; S.tpl = null; drawAttach(); await saveDraft(); }
        // Gửi thẳng (không mở hội thoại trong khung gửi) có thể không kèm danh sách tin → đọc lại để thấy tin vừa gửi.
        if (r.messages?.length) drawBs(c, r); else { pending?.remove(); pending = null; c.bsSig = ''; openBs(c, { silent: true }).catch(() => {}); } }
      pending?.remove();
      bsCache.delete(c.page.id);
    } catch (e) {
      S.sendError = e.message;
      if (pending) { pending.remove(); if (S.conv === c && !$('ibText').value.trim() && !S.image && !/^Đã bấm gửi/.test(e.message)) { $('ibText').value = text; S.tpl = tpl; S.image = image; drawAttach(); saveDraft(); } }
      // Có khi tin đã đi mà app chưa nhận ra: đọc lại hội thoại để bạn thấy ngay, rồi mới hiện lỗi.
      if (S.conv === c) { c.bsSig = ''; await openBs(c, { silent: true }).catch(() => {}); }
      if (S.conv === c) $('ibThread').append(h('div', { className: 'status err' }, e.message));
      else toast(`${c.other.name}: ${e.message}`, 7000);
    } finally { S.sending = false; updateSendState(); }
  }
  const listInterval = page => App.server?.livePages?.has?.(String(page.id)) ? 5 * 60e3 : App.selected().length > 5 ? 120e3 : 60e3;
  async function load(silent, { force = false } = {}) {
    const pages = App.selected();
    if (!pages.length) { // chưa tick Page: vẫn hiện tin Zalo (nếu đã đăng nhập Zalo trong app)
      S.convs = [...S.zconvs]; S.errors = []; await App.inbox.zaloLoad(!S.zconvs.length).catch(() => {});
      if (!S.convs.length) $('ibList').replaceChildren(empty('Chưa tick Page nào.')); else drawList(); return; }
    const scope = pages.map(p => p.id).join();
    if (S.listBusy && S.fetchScope === scope) return;
    const run = ++S.loading;
    S.listBusy = true; S.fetchScope = scope; S.lastListAt = Date.now();
    try {
    if (!silent) $('ibList').replaceChildren(empty(`Đang tải hội thoại của ${pages.length} Page…`));
    const errors = [], errorPages = [];
    const viaBs = bsFirst();
    // Business Suite đọc từng Page một (10–30 giây/Page): hiện ngay danh sách đã lưu, rồi mỗi Page đọc xong là cập nhật luôn.
    const partial = new Map();
    const paint = async () => {
      if (run !== S.loading) return;
      const all = pages.flatMap(p => partial.get(p.id) || S.convs.filter(c => c.page.id === p.id));
      S.convs = [...new Map([...S.extra.values(), ...all, ...S.zconvs].map(c => [c.id, c])).values()].sort((a, b) => new Date(b.updated_time) - new Date(a.updated_time)); App.auto?.tgKick?.(); // có tin mới: chép sang Telegram ngay
      await drawList();
    };
    if (viaBs) {
      const saved = await Promise.all(pages.map(p => bsSaved(p).catch(() => [])));
      if (run !== S.loading) return;
      pages.forEach((p, i) => { if (saved[i].length && !S.convs.some(c => c.page.id === p.id)) partial.set(p.id, saved[i]); });
      if (partial.size) { S.crm = await App.crm.all(); await paint(); partial.clear(); }
    }
    const lists = await pool(pages, viaBs ? 4 : 3, async p => (viaBs && await bsThreads(p, { force }).then(l => { if (l?.length) { partial.set(p.id, l); paint(); } return l; })
      .catch(async e => { errors.push(`${p.name}: Business Suite — ${e.message}`); const saved = await bsSaved(p).catch(() => []); return saved.length ? saved : null; })) || convsFor(p, { maxAge: force ? 0 : silent ? listInterval(p) : 30e3, force, low: silent }).catch(async e => {
      const why = `${p.name}: ${e.message}${e.code ? ` (mã ${e.code}${e.sub ? '/' + e.sub : ''})` : ''}`;
      const bs = viaBs ? null : await bsThreads(p).catch(() => null);
      if (bs?.length) { errors.push(`${why} → đang hiện ${bs.length} hội thoại đọc từ Business Suite (bấm để mở trong cột Meta).`); return bs; }
      errors.push(why); errorPages.push(p);
      if (e.cache) return e.cache;
      const previous = S.convs.filter(c => c.page.id === p.id);
      if (previous.length) return previous;
      const cache = await DB.get(cacheKey(p), {}).catch(() => ({}));
      return Date.now() - cache.at < 7 * 864e5 && Array.isArray(cache.data) ? toList(p, cache.data) : [];
    }));
    if (run !== S.loading) return;
    lists.forEach((list, i) => { if (list.blockedUntil > Date.now()) errors.push(`${pages[i].name}: Meta đang giới hạn Page này, đang hiện danh sách đã lưu. Tự tải lại sau ${new Date(list.blockedUntil).toLocaleTimeString('vi-VN', { hour: '2-digit', minute: '2-digit' })}.`); });
    S.failures = errors.length === pages.length ? (S.failures || 0) + 1 : 0;
    S.retryAt = S.failures ? Date.now() + Math.min(300e3, 30e3 * 2 ** (S.failures - 1)) : 0;
    lists.forEach((list, i) => { if (!S.more.has(pages[i].id) && typeof list.after === 'string') S.more.set(pages[i].id, { page: pages[i], after: list.after }); });
    S.convs = [...new Map([...S.extra.values(), ...lists.flat(), ...S.zconvs].map(c => [c.id, c])).values()].sort((a, b) => new Date(b.updated_time) - new Date(a.updated_time)); App.auto?.tgKick?.(); // có tin mới: chép sang Telegram ngay
    S.crm = await App.crm.all();

    S.errorPages = errorPages; S.errors = errors;
    // Hội thoại đang mở có tin mới → đọc lại luôn.
    const fresh = S.conv && S.convs.find(c => c.id === S.conv.id);
    if (fresh && (fresh.bs ? fresh.snippet !== S.conv.snippet : fresh.updated_time !== S.conv.updated_time)) { fresh.unread_count = 0; fresh.bs ? openBs(fresh, { silent: true }) : openConv(fresh, { silent: true }); }
    queuePics(S.convs);
    if (S.pending) { $('ibSearch').value = S.pending; const hit = S.convs.find(c => norm(c.other.name) === norm(S.pending)); S.pending = ''; if (hit) (hit.bs ? openBs(hit) : openConv(hit)).catch(() => {}); }
    drawList();
    App.inbox.zaloLoad(!S.zconvs.length).catch(() => {});
    } finally { if (run === S.loading) S.listBusy = false; }
  }
  async function loadMore() {
    if (S.moreBusy) return;
    // Còn khách đã tải nhưng đang ẩn: hiện thêm 15. Hết thì đọc thêm 15 khách mỗi Page từ Business Suite.
    if (S.hiddenMore > 0) { S.showN = (S.showN || 15) + 15; return drawList(); }
    if (bsFirst()) {
      S.moreBusy = true; $('ibMore').disabled = true; $('ibMore').textContent = 'Đang tải…';
      try { S.bsMax = (S.bsMax || 15) + 15; S.showN = (S.showN || 15) + 15; await load(true, { force: true }); }
      finally { S.moreBusy = false; $('ibMore').disabled = false; $('ibMore').textContent = 'Tải thêm hội thoại'; }
      return;
    }
    const scope = App.selected().map(p => p.id).join();
    S.moreBusy = true; $('ibMore').disabled = true; $('ibMore').textContent = 'Đang tải…';
    try {
      const batches = await pool([...S.more.values()].filter(x => x.after), 3, async ({ page, after }) => {
        try { return { page, list: await fetchConvs(page, 50, after) }; }
        catch (e) { toast(`${page.name}: ${e.message}`, 5000); return null; }
      });
      if (scope !== App.selected().map(p => p.id).join()) return;
      for (const result of batches.filter(Boolean)) {
        S.more.set(result.page.id, { page: result.page, after: result.list.after });
        for (const c of result.list) S.extra.set(c.id, c);
      }
      S.convs = [...new Map([...S.extra.values(), ...S.convs].map(c => [c.id, c])).values()].sort((a, b) => new Date(b.updated_time) - new Date(a.updated_time));
      queuePics(S.convs); await drawList();
    } finally { S.moreBusy = false; $('ibMore').disabled = false; $('ibMore').textContent = 'Tải thêm hội thoại'; }
  }
  function downloadAvatarDiagnostic(){
    const report=App.customerAvatarDiagnostic?.()||{capturedAt:new Date().toISOString(),items:[]};
    const redact=value=>{let text=String(value||'');for(const page of App.pages||[])if(page.access_token)text=text.split(page.access_token).join('[ẩn]');return text.replace(/https?:\/\/\S+/gi,'[link]').replace(/(?:access_token|authorization|cookie|token)\s*[:=]\s*[^\s,;]+/gi,'[ẩn]').replace(/EA[A-Za-z0-9_-]{20,}/g,'[ẩn]').slice(0,300);};
    if(report.transport?.error)report.transport={...report.transport,error:redact(report.transport.error)};
    report.visibleCustomers=S.convs.filter(c=>c.other?.id).slice(0,150).map(c=>({pageId:String(c.page.id),id:String(c.other.id),hasPhoto:S.pics.has(pictureKey(c)),identityError:redact(App.customerIdentityStatus?.get(pictureKey(c)))}));
    const url=URL.createObjectURL(new Blob([JSON.stringify(report,null,2)],{type:'application/json'}));
    const link=h('a',{href:url,download:'meta-assistant-avatar-diagnostic.json'});document.body.append(link);link.click();link.remove();setTimeout(()=>URL.revokeObjectURL(url),1000);
    toast('Đã tải báo lỗi ảnh khách.');
  }
  const pictureKey = c => c.page.id + ':' + c.other.id;
  // Mở đúng khách trong cột Meta. Business Suite chọn hội thoại theo UID Facebook, không theo PSID của Graph, nên dùng
  // UID đã lưu, không có thì tra theo tên trong Business Suite (khách trùng tên thì không đoán) rồi bấm vào khách.
  async function openInMeta(c) {
    if (!window.metaDesktop?.openThread) return App.openMetaInbox(App.businessInboxUrl(c.page.id));
    let uid = c.bs ? c.uid : S.manual?.[pictureKey(c)]?.uid;
    if (!uid && window.metaDesktop.lookupProfile) uid = (await window.metaDesktop.lookupProfile({ pageId: String(c.page.id), psid: String(c.other.id), name: c.other.name || '' }).catch(() => null))?.uid;
    if (uid && await window.metaDesktop.openThread({ pageId: String(c.page.id), uid: String(uid) }).catch(() => false)) return;
    toast(`Chưa tìm thấy ${c.other.name || 'khách'} trong danh sách Business Suite: tìm theo tên ở cột Meta.`, 6000);
  }
  const metaChatLink = (c, text) => { const a = App.metaLink(App.businessInboxUrl(c.page.id), text);
    a.onclick = e => { if (!window.metaDesktop) return; e.preventDefault(); openInMeta(c); }; return a; };

  const failedPictures = new Set(), pictureLoads = new Map(), pictureChecked = new Map();
  let picturePaintTimer;
  function paintPictures() {
    if (picturePaintTimer) return;
    picturePaintTimer = setTimeout(() => {
      picturePaintTimer = null;
      if (!$('ibList')) return;
      drawList().catch(() => {});
      if (S.conv) { drawHead(S.conv); refreshThreadAvatars(S.conv); if (typeof drawSeen === 'function') drawSeen(S.conv); }
    }, 50);
  }
  const queuePics = convs => { loadPics(convs).catch(() => {}); };
  async function loadPics(convs, force = false) {
    const byPage = new Map(), waiting = new Set(), tasks = [];
    for (const c of convs) {
      if (c.bs || !c.other.id || S.manual?.[pictureKey(c)]) continue;
      const key = pictureKey(c), pending = pictureLoads.get(key);
      if (pending) { waiting.add(pending); continue; }
      const ttl = S.pics.has(key) ? 5 * 60e3 : 60e3;
      if (!force && pictureChecked.has(key) && Date.now() - pictureChecked.get(key) < ttl) continue;
      if (!byPage.has(c.page.id)) byPage.set(c.page.id, { page: c.page, ids: new Set() });
      byPage.get(c.page.id).ids.add(c.other.id);
    }
    for (const { page, ids } of byPage.values()) {
      const update = (id, url) => {
        const key = page.id + ':' + id, before = S.pics.get(key) || '';
        if (S.manual?.[key]) return;
        if (url) S.pics.set(key, url); else S.pics.delete(key);
        pictureChecked.set(key, Date.now());
        if (before !== url) paintPictures();
      };
      // Đặt khoá trước khi gọi để danh sách, hội thoại và ảnh lỗi không tải trùng cùng khách.
      let start;
      const pending = new Promise(resolve => { start = resolve; }).then(async () => {
        const result = await App.customerPics(page, [...ids], { force, onResult: update, onIdentity: (id,profile) => {S.identities.set(page.id+':'+id,profile);paintPictures();} });
        for (const [id, url] of result) update(id, url);
      }).catch(() => { for (const id of ids) pictureChecked.set(page.id + ':' + id, Date.now()); })
        .finally(() => { for (const id of ids) pictureLoads.delete(page.id + ':' + id); });
      tasks.push(async () => { start(); await pending; });
      for (const id of ids) pictureLoads.set(page.id + ':' + id, pending);
      waiting.add(pending);
    }
    await Promise.all([pool(tasks, 3, task => task()), ...waiting]);
  }
  function refreshPictureEvidence(c) {
    const key=pictureKey(c);if(S.pics.has(key))return;
    pictureChecked.delete(key);
    // Dữ liệu mới đến khi lượt cũ còn chạy: thử lại ngay sau lượt đó, không mất tín hiệu.
    const pending=pictureLoads.get(key);
    if(pending)pending.finally(()=>{if(S.pics.has(key))return;pictureChecked.delete(key);queuePics([c]);});
  }
  function retryPicture(c, url) {
    if(url)App.noteCustomerAvatarImageError?.(c.page,c.other.id);
    const key = pictureKey(c) + ':' + url;
    if (!url || failedPictures.has(key) || S.manual?.[pictureKey(c)]) return;
    failedPictures.add(key); S.pics.delete(pictureKey(c)); pictureChecked.delete(pictureKey(c));
    loadPics([c], true).catch(() => {});
  }
  window.addEventListener('customer-avatars-ready',()=>{for(const c of S.convs)if(!S.pics.has(pictureKey(c)))pictureChecked.delete(pictureKey(c));if(App.current()==='inbox')queuePics(S.convs);});
  // Cập nhật riêng avatar khi ảnh về muộn; giữ nguyên tin nhắn, vị trí cuộn và ô soạn.
  function messageAvatar(c, size = 24) {
    const url = S.pics.get(pictureKey(c)) || '';
    const avatar = App.avatar(c.other.name, url, size, () => retryPicture(c, url));
    Object.assign(avatar.dataset, { customerAvatar: '1', pageId: c.page.id, psid: c.other.id, avatarUrl: url });
    return avatar;
  }
  function refreshThreadAvatars(c) {
    const url = S.pics.get(pictureKey(c)) || '';
    for (const avatar of $('ibThread').querySelectorAll('[data-customer-avatar]')) {
      if (avatar.dataset.pageId === c.page.id && avatar.dataset.psid === c.other.id && avatar.dataset.avatarUrl !== url) {
        avatar.replaceWith(messageAvatar(c));
      }
    }
  }
  // Logo nền tảng (file bạn gửi, đặt ở img/platforms/). Chưa có file → huy hiệu chữ cái đơn giản.
  // Tin Facebook Page (đọc qua Business Suite hay API) đều mang logo Business Suite; Zalo mang logo Zalo.
  const PLAT = { bs: { name: 'Business Suite', file: 'business-suite', ch: 'B', color: '#5b6b8c' }, zalo: { name: 'Zalo', file: 'zalo', ch: 'Z', color: '#2f80ed' } };
  const platOf = c => c?.platform === 'zalo' ? 'zalo' : 'bs';
  function platLogo(key, size = 16) {
    const p = PLAT[key] || PLAT.bs, box = h('span', { className: 'plat', title: p.name, style: `width:${size}px;height:${size}px` });
    const letter = () => box.replaceChildren(h('span', { className: 'plat-ch', style: `background:${p.color};font-size:${Math.round(size * .6)}px`, textContent: p.ch }));
    const exts = ['png', 'svg', 'webp'], img = h('img', { alt: p.name, src: `img/platforms/${p.file}.${exts[0]}`, draggable: false });
    let i = 0; img.onerror = () => { if (++i < exts.length) img.src = `img/platforms/${p.file}.${exts[i]}`; else letter(); };
    box.append(img); return box;
  }
  // Ảnh khách: logo nền tảng ở góc trái dưới, ảnh Page nhỏ ở góc phải dưới.
  const custAvatar = (c, size = 36) => {
    // Zalo không có ảnh Page: logo Zalo nằm ở chỗ chấm ảnh Page (giao diện Teams ẩn logo nền tảng góc trái).
    const pg = c.zalo ? platLogo('zalo', Math.round(size * .38)) : App.avatar(c.page.name, App.pageAvatarUrl(c.page), Math.round(size * .38));
    pg.classList.add('pg'); pg.title = c.zalo ? 'Zalo' : c.page.name;
    const pl = platLogo(platOf(c), Math.round(size * .44)); pl.classList.add('pl');
    return h('span', { className: 'avwrap' }, App.avatar(c.other.name, S.pics.get(pictureKey(c)), size, () => retryPicture(c, S.pics.get(pictureKey(c)))), c.zalo && !document.body.classList.contains('teams') ? null : pg, pl);
  };
  function setCView(v) {
    S.cview = v; const sp = document.querySelector('[data-panel=inbox] .split'); if (sp) sp.dataset.cview = v;
    $('ibCTabs')?.querySelectorAll('button').forEach(b => b.setAttribute('aria-selected', String(b.dataset.v === v)));
    if (v === 'chat') { const t = $('ibThread'); if (t && S.atBottom !== false) t.scrollTop = t.scrollHeight; }
    else if (S.conv) tagAndCrm(S.conv, { render: true }).catch(() => {}); // vẽ lại thanh khách hàng ở dạng mở rộng
  }
  function drawCTabs() { const n = $('ibCTabN'); if (!n) return; const st = S.conv && S.orderMap?.get(S.conv.key); n.hidden = !st?.chip; n.textContent = st?.chip || ''; }
  function drawHead(c) {
    if ($('ibCTabs')) $('ibCTabs').hidden = !c; drawCTabs();
    $('ibTools')?.replaceChildren(...(c ? headTools(c) : []));
    if ($('ibMiniBtn')) $('ibMiniBtn').hidden = !c;
    for (const id of ['ibOrderBtn', 'ibWarrBtn']) if ($(id)) $(id).disabled = !c;
    if (c.zalo) return $('ibTitle').replaceChildren(h('span', { className: 'thread-head' }, custAvatar(c, 32),
      h('span', { className: 'th-text' }, h('div', { className: 'card-title', textContent: c.other.name }),
        h('div', { className: 'th-meta' }, h('span', { className: 'th-page', textContent: 'Zalo cá nhân' }))),
      h('button', { type: 'button', className: 'th-btn', title: 'Mở cột Zalo (hội thoại này đang mở sẵn trong đó)', textContent: 'Zalo ↗', onclick: () => window.metaDesktop.openZalo() })));
    if (c.bs) return $('ibTitle').replaceChildren(h('span', { className: 'thread-head' }, custAvatar(c, 32),
      h('span', { className: 'th-text' }, h('div', { className: 'card-title', textContent: c.other.name }),
        h('div', { className: 'th-meta' }, h('span', { className: 'th-page', title: c.page.name, textContent: c.page.name }), h('span', { className: 'th-dot', textContent: '·' }),
          h('a', { href: 'https://www.facebook.com/profile.php?id=' + c.uid, target: '_blank', rel: 'noopener noreferrer', title: 'Mở trang cá nhân của khách', textContent: 'UID ' + c.uid }))),
      h('button', { type: 'button', className: 'th-btn', title: 'Mở hội thoại này trong cột Meta', textContent: 'Meta ↗', onclick: () => window.metaDesktop.openThread({ pageId: String(c.page.id), uid: c.uid }) })));
    const identity=S.identities.get(pictureKey(c));
    $('ibTitle').replaceChildren(h('span', { className: 'thread-head' }, custAvatar(c, 32),
      h('span', { style: 'min-width:0' }, h('div', { className: 'card-title', textContent: c.other.name || 'Khách' }), h('div', { className: 'hint', textContent: c.page.name }),
        !S.manual?.[pictureKey(c)]?.uid && S.manual?.[pictureKey(c)]?.profileUrl ? h('a',{className:'hint',href:S.manual[pictureKey(c)].profileUrl,target:'_blank',rel:'noopener noreferrer',textContent:'Trang cá nhân ↗'})
        : S.manual?.[pictureKey(c)]?.uid ? h('a',{className:'hint',href:'https://www.facebook.com/profile.php?id='+S.manual[pictureKey(c)].uid,target:'_blank',rel:'noopener noreferrer',textContent:'UID '+S.manual[pictureKey(c)].uid})
          : identity?h('a',{className:'hint',href:identity.profileUrl,target:'_blank',rel:'noopener noreferrer',textContent:'UID '+identity.uid}):null),
      h('button',{type:'button',className:'btn btn-ghost btn-sm',title:'Nhập UID Facebook của khách để hiện ảnh đại diện',textContent:S.manual?.[pictureKey(c)]?.uid?'Đổi UID':'Gắn UID',onclick:()=>setCustomerUid(c)}),
      metaChatLink(c, 'Hộp thư Meta ↗')));
  }
  // Ô lọc nhãn: chỉ nhãn đang có trong danh sách, kèm số khách; vẽ lại mỗi lần danh sách đổi (nhãn mới / nhãn gỡ hiện ngay).
  function drawLabelFilter() {
    const sel = $('ibLabel'); if (!sel) return;
    const cur = sel.value, count = new Map(), seen = new Set();
    for (const c of S.convs) { if (seen.has(c.key)) continue; seen.add(c.key); for (const l of S.crm?.[c.key]?.labels || []) count.set(l, (count.get(l) || 0) + 1); }
    const labels = [...count.keys()].sort((a, b) => count.get(b) - count.get(a) || a.localeCompare(b, 'vi'));
    const sig = JSON.stringify([cur, ...labels.map(l => [l, count.get(l)])]);
    if (sel.dataset.sig !== sig) {
      sel.replaceChildren(h('option', { value: '', textContent: labels.length ? 'Nhãn' : 'Chưa có nhãn' }),
        ...labels.map(l => h('option', { value: l, textContent: `${l} (${count.get(l)})`, selected: l === cur })));
      if (cur && !count.has(cur)) sel.value = ''; // nhãn đang lọc không còn khách nào
      sel.dataset.sig = JSON.stringify([sel.value, ...labels.map(l => [l, count.get(l)])]);
    }
    sel.classList.toggle('on', !!sel.value); sel.title = sel.value ? `Đang lọc nhãn: ${sel.value} (chọn "Nhãn" để bỏ lọc)` : 'Lọc theo nhãn';
  }
  // Vẽ lại danh sách khách không giật: dòng giữ nguyên nội dung thì dùng lại (ảnh không nháy); dòng đổi chỗ trượt mượt tới vị trí mới;
  // khách vừa có tin mới "nổi lên" đầu danh sách (nhấc nhẹ, đổ bóng, như Business Suite); khách mới hiện dần. Đổi bộ lọc / tìm kiếm thì không chạy hiệu ứng.
  let listView = null;
  function flipList(box, els, view) {
    const old = new Map(); for (const el of box.querySelectorAll(':scope > .item[data-cid]')) old.set(el.dataset.cid, { el, top: el.getBoundingClientRect().top });
    const calm = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;
    const animate = !calm && old.size > 0 && view === listView && !document.hidden && typeof box.animate === 'function'; listView = view;
    const top = box.scrollTop;
    const out = els.map(el => { const id = el.dataset?.cid, o = id && old.get(id);
      if (o && o.el.__sig === el.outerHTML) { o.el.onclick = el.onclick; return o.el; } // y hệt lần trước: dùng lại dòng cũ
      if (id) el.__sig = el.outerHTML; return el; });
    box.replaceChildren(...out); box.scrollTop = top;
    if (!animate) return;
    const view0 = box.getBoundingClientRect(), ease = 'cubic-bezier(.2,.8,.2,1)';
    for (const el of out) { const id = el.dataset?.cid; if (!id) continue;
      el.getAnimations().forEach(a => a.cancel());
      const o = old.get(id), r = el.getBoundingClientRect();
      if (!o) { if (r.top < view0.bottom && r.bottom > view0.top) el.animate([{ opacity: 0, transform: 'translateY(-10px)' }, { opacity: 1, transform: 'none' }], { duration: 280, easing: 'ease-out' }); continue; }
      const dy = o.top - r.top; if (Math.abs(dy) < 2) continue;
      if ((o.top > view0.bottom && r.top > view0.bottom) || (o.top + r.height < view0.top && r.bottom < view0.top)) continue; // trước và sau đều ngoài vùng nhìn thấy
      if (dy > r.height * 0.6) { // đi lên: khách vừa có tin mới → nổi lên trên các dòng khác
        el.style.position = 'relative'; el.style.zIndex = '3';
        const a = el.animate([{ transform: `translateY(${dy}px) scale(1)`, boxShadow: '0 0 0 rgba(0,0,0,0)', background: 'var(--primary-soft)' },
          { transform: `translateY(${dy * 0.45}px) scale(1.025)`, boxShadow: '0 12px 30px rgba(0,0,0,.45)', background: 'var(--primary-soft)', offset: 0.4 },
          { transform: 'translateY(0) scale(1)', boxShadow: '0 0 0 rgba(0,0,0,0)', background: 'var(--primary-soft)', offset: 0.85 }, { transform: 'none' }], { duration: 560, easing: ease });
        a.onfinish = a.oncancel = () => { el.style.position = ''; el.style.zIndex = ''; };
      } else el.animate([{ transform: `translateY(${dy}px)` }, { transform: 'none' }], { duration: 400, easing: ease });
    }
  }
  // Ghim khách + nhóm đang gập (lưu trên máy).
  const jsonSet = k => { try { return new Set(JSON.parse(local.get(k) || '[]')); } catch { return new Set(); } };
  const pinSet = () => jsonSet('inboxPins'), collapsedSet = () => jsonSet('inboxCollapsed');
  function togglePin(id) { const s = pinSet(); if (s.has(id)) s.delete(id); else s.add(id); local.set('inboxPins', JSON.stringify([...s].slice(-50))); drawList(); }
  function secHead(k, arr, col) {
    const page = k.startsWith('p:') ? App.pageById?.(k.slice(2)) : null, n = arr.filter(c => c.unread_count).length;
    const label = k === 'pin' ? 'Mục yêu thích' : k === 'all' ? 'Gần đây' : k === 'zalo' ? 'Zalo cá nhân' : page?.name || 'Page';
    return h('button', { type: 'button', className: 'tm-sec', 'aria-expanded': String(!col), dataset: { sec: k }, title: col ? 'Mở nhóm' : 'Gập nhóm',
      onclick: () => { const s = collapsedSet(); if (s.has(k)) s.delete(k); else s.add(k); local.set('inboxCollapsed', JSON.stringify([...s])); drawList(); } },
      h('span', { className: 'tm-chev' }), h('span', { className: 'tm-sec-t', textContent: label }), n ? h('span', { className: 'tm-sec-n', textContent: String(n) }) : null);
  }
  async function drawList() {
    const st = await settings();
    drawLabelFilter();
    const q = norm($('ibSearch').value), lab = $('ibLabel').value, today = new Date().toDateString();
    [...$('ibFilter').children].forEach(c => c.setAttribute('aria-pressed', String(c.dataset.f === S.filter)));
    S.plat ||= local.get('inboxPlat') || 'all'; if (!['all', 'bs', 'zalo'].includes(S.plat)) S.plat = 'all';
    if (!S.stageBusy && (Date.now() - (S.stagesAt || 0) > 20e3 || S.stagesN !== S.convs.length)) computeStages().then(() => App.current() === 'inbox' && drawList()).catch(() => {});
    drawStages();
    [...($('ibPlat')?.children || [])].forEach(b => b.setAttribute('aria-pressed', String(b.dataset.p === S.plat)));
    const list = S.convs.filter(c => (S.plat === 'all' || platOf(c) === S.plat) &&
      (S.filter !== 'unread' || c.unread_count) && (S.filter !== 'unanswered' || c.fromCustomer) &&
      (S.filter !== 'today' || new Date(c.updated_time).toDateString() === today) &&
      (!STAGES.includes(S.filter) || S.stages?.get(c.id)?.[S.filter]) &&
      (!lab || (S.crm?.[c.key]?.labels || []).includes(lab)) &&
      (!q || norm(`${c.other.name} ${c.snippet} ${(S.crm?.[c.key]?.labels || []).join(' ')}`).includes(q)));
    // Mở Hộp thư chỉ hiện 15 khách mới nhất (tìm kiếm thì hiện hết kết quả); bấm "Tải thêm hội thoại" để hiện thêm 15.
    const total = list.length;
    // Giới hạn 15 dòng tính riêng cho mỗi nền tảng: khách Zalo cũ hơn không bị tin Business Suite mới đẩy mất.
    // Kiểu Teams: nhóm Ghim ở trên, rồi mỗi Page một nhóm (gập / mở được); giới hạn 15 dòng tính riêng từng nhóm.
    const pins = pinSet(), secOf = c => pins.has(c.id) ? 'pin' : 'all'; // Không chia theo Page nữa: một danh sách chung, mới nhất ở trên.
    list.sort((a, b) => new Date(b.updated_time || 0) - new Date(a.updated_time || 0));
    if (!q) { const lim = S.showN || 15, cnt = {}; const keep = list.filter(c => { const p = secOf(c); if (p === 'pin') return true; cnt[p] = (cnt[p] || 0) + 1; return cnt[p] <= lim; }); list.length = 0; list.push(...keep); }
    S.hiddenMore = total - list.length;
    $('ibMore').hidden = !S.hiddenMore && ![...S.more.values()].some(x => x.after) && !bsFirst();
    const errors = S.errors?.length ? [h('details', { className: 'status err' },
      h('summary', { textContent: `${S.errors.length} Page chưa tải được tin mới.${S.convs.length ? ' Đang giữ danh sách đã tải.' : ''} Bấm xem chi tiết.` }),
      ...S.errors.map(e => h('div', { style: 'margin-top:8px', textContent: e })),
      // API lỗi: xem / trả lời tin của Page đó ngay trong Business Suite (cột Meta trong app, tab mới trên trình duyệt).
      ...(S.errorPages || []).map(p => h('div', { style: 'margin-top:6px' }, App.metaLink(`https://business.facebook.com/latest/inbox/all?asset_id=${p.id}`, `Mở hộp thư ${p.name.slice(0, 30)} trong Business Suite ↗`))))] : [];
    const itemEl = c => {
        const wait = c.fromCustomer ? (Date.now() - c.lastAt) / 60e3 : null;
        const labels = S.crm?.[c.key]?.labels || [];
        return h('div', { className: 'item' + (c.unread_count ? ' unread' : '') + (S.conv?.id === c.id ? ' active' : ''), dataset: { cid: c.id }, onclick: () => c.bs ? openBs(c) : openConv(c) },
          h('button', { type: 'button', className: 'tm-pin' + (pins.has(c.id) ? ' on' : ''), title: pins.has(c.id) ? 'Bỏ khỏi Mục yêu thích' : 'Thêm vào Mục yêu thích', 'aria-label': pins.has(c.id) ? 'Bỏ khỏi Mục yêu thích' : 'Thêm vào Mục yêu thích',
            textContent: pins.has(c.id) ? '★' : '☆', onclick: e => { e.stopPropagation(); togglePin(c.id); } }),
          custAvatar(c),
          h('div', { className: 'body' },
            h('div', { className: 'top' }, h('span', { className: 'name', textContent: c.other.name || 'Khách' }),
              c.unread_count ? h('span', { className: 'badge', title: `Khách đã nhắn ${c.unread_count} tin chưa đọc`, textContent: c.unread_count > 99 ? '99+' : c.unread_count }) : null,
              h('span', { className: 'time', textContent: c.timeText || (new Date(c.updated_time).toDateString() === today ? fmtHour(c.updated_time) : fmtShort(c.updated_time)) })),
            // Tin cuối + nhãn cùng một hàng (dòng nào cũng cao bằng nhau): tối đa 2 nhãn, còn lại gộp "+n".
            (() => {
              const chips = [S.orderMap?.has(c.key) ? h('span', { className: 'ord-chip ' + S.orderMap.get(c.key).kind, title: 'Đơn dịch vụ của khách', textContent: S.orderMap.get(c.key).chip }) : null,
                wait != null && wait < 7 * 1440 ? h('span', { className: 'wait' + (wait > st.waitMinutes ? ' late' : ''), title: 'Khách đang chờ trả lời', textContent: '⏳ ' + InboxRules.formatWait(wait) }) : null,
                ...labels.map(l => h('span', { className: 'lbl', title: 'Nhãn: ' + l, textContent: l }))].filter(Boolean);
              const more = chips.splice(2);
              return h('div', { className: 'snip-row' }, h('div', { className: 'snippet', textContent: c.snippet || '' }),
                chips.length ? h('div', { className: 'tags' }, ...chips, more.length ? h('span', { className: 'lbl more', title: more.map(x => x.textContent).join(' · '), textContent: '+' + more.length }) : null) : null);
            })()));
      };
    const groups = new Map(); for (const c of list) { const k = secOf(c); if (!groups.has(k)) groups.set(k, []); groups.get(k).push(c); }
    const order = ['pin', 'all', ...App.selected().map(p => 'p:' + p.id), 'zalo']; for (const k of groups.keys()) if (!order.includes(k)) order.push(k);
    const secs = order.filter(k => groups.has(k)), heads = secs.length > 1 || groups.has('pin'), shut = collapsedSet();
    const rowEls = (list.length ? secs.flatMap(k => { const arr = groups.get(k), col = heads && shut.has(k) && !q;
        return [heads ? secHead(k, arr, col) : null, ...(col ? [] : arr.map(itemEl))].filter(Boolean); }) : [empty(S.plat === 'zalo' && !S.convs.some(c => platOf(c) === 'zalo') ? (S.zErr === 'nonick' ? 'Chưa có nick Zalo nào: bấm ⋯ (góc trên) → 💬 Nick Zalo → ＋ Thêm nick, rồi quét mã QR bằng app Zalo trên điện thoại. App nhận / gửi tin Zalo qua API, không cần Zalo Web.' : S.zErr === 'login' ? 'Zalo Web đang ở trang đăng nhập: mở cột Zalo (Ctrl+Shift+Z) và quét mã QR. Quét xong danh sách tự hiện ở đây.' : S.zErr && S.zErr !== 'loading' ? 'Chưa đọc được Zalo: ' + S.zErr : S.zSince && Date.now() - S.zSince > 60e3 ? 'Zalo Web chưa mở xong sau 1 phút: bấm Ctrl+Shift+Z xem cột Zalo đang hiện gì (trang đăng nhập / quay vòng), chụp màn hình gửi người hỗ trợ.' : 'Đang mở Zalo Web để đọc tin… (lần đầu mất khoảng 10–20 giây)') : S.convs.length ? 'Không có hội thoại khớp bộ lọc.' : 'Chưa có tin nhắn.')]);
    flipList($('ibList'), [...errors, ...rowEls], `${S.filter}|${S.plat}|${lab}|${q}|${S.showN || 15}`);
    pushMini();
  }
  // ── Cửa sổ chat nhỏ (app Windows): trạng thái gửi sang cửa sổ nổi ──
  const smallPic = u => u && (/^https:/.test(u) || (/^data:image/.test(u) && u.length < 150e3)) ? u : '';
  App.inbox.miniState = () => {
    const c = S.conv, plat = c ? (platOf(c) === 'zalo' ? 'Zalo' : c.page?.name || 'Facebook') : '';
    const waiting = S.convs.filter(x => x.fromCustomer || x.unread_count || x.id === c?.id).sort((a, b) => (b.lastAt || 0) - (a.lastAt || 0)).slice(0, 10)
      .map(x => ({ id: x.id, name: x.other.name || 'Khách', pic: smallPic(S.pics.get(pictureKey(x))), unread: x.unread_count || 0, snippet: String(x.snippet || '').slice(0, 60) }));
    return { conv: c ? { id: c.id, name: c.other.name || 'Khách', plat: plat.slice(0, 24), pic: smallPic(S.pics.get(pictureKey(c))) } : null,
      msgs: c ? (S.lastMsgs || []).slice(-5) : [], waiting };
  };
  // Thanh trên (ô tìm kiếm) và thanh dọc (số chưa đọc) kiểu Teams.
  App.inbox.unreadTotal = () => S.convs.reduce((n, c) => n + (c.unread_count ? 1 : 0), 0);
  App.inbox.search = q => { q = norm(q); if (!q) return [];
    return S.convs.filter(c => norm(`${c.other.name} ${c.snippet} ${(S.crm?.[c.key]?.labels || []).join(' ')}`).includes(q)).slice(0, 8)
      .map(c => ({ id: c.id, name: c.other.name || 'Khách', page: platOf(c) === 'zalo' ? 'Zalo' : c.page?.name || '', pic: smallPic(S.pics.get(pictureKey(c))) })); };
  App.inbox.openId = id => { const c = S.convs.find(x => x.id === id); if (!c) return false; (c.bs ? openBs(c) : openConv(c)); return true; };
  App.inbox.miniClosed = () => { S.miniOn = false; };
  let miniT = 0;
  function pushMini(now = false) { if (!S.miniOn || !window.metaDesktop?.miniPush) return; clearTimeout(miniT);
    miniT = setTimeout(() => { try { window.metaDesktop.miniPush({ ...App.inbox.miniState(), scroll: now }); } catch {} }, now ? 0 : 250); }
  // Cửa sổ hẹp: chỉ hiện danh sách HOẶC hội thoại (như Messenger trên điện thoại).
  function setPane(p) { const sp = document.querySelector('[data-panel=inbox] .split'); if (!sp) return; sp.dataset.pane = p; if (p === 'list') sp.classList.remove('crm-open'); }
  App.inbox.setPane = setPane;
  function resetThread() {
    setPane(S.conv ? 'thread' : 'list'); S.lastMsgs = []; if ($('ibMiniBtn')) $('ibMiniBtn').hidden = !S.conv; pushMini(true); // đang mở khách (resetThread trước khi vẽ khách mới) → giữ màn hội thoại
    S.reply = null; drawReply(); closePop(); setCView('chat'); S.pickLinks.clear(); if ($('ibBulk')) $('ibBulk').hidden = true; if ($('ibWarr')) $('ibWarr').hidden = true; if ($('ibDuk')) $('ibDuk').hidden = true; if ($('ibLink')) $('ibLink').hidden = true; if ($('ibAi')) { $('ibAi').hidden = true; $('ibAi').replaceChildren(); } S.aiFor = ''; if ($('ibCTabs')) $('ibCTabs').hidden = !S.conv;
    S.draftReady = false; S.image = ''; S.tpl = null;
    if(!$('ibText'))return; // Đổi Page trước khi mở Hộp thư vẫn hợp lệ.
    $('ibText').value = ''; $('ibText').disabled = true; drawAttach();
    if ($('ibOrder')) $('ibOrder').hidden = true;
    for (const id of ['ibOrderBtn', 'ibWarrBtn']) if ($(id)) $(id).disabled = true;
    $('ibTitle').replaceChildren('Chưa chọn hội thoại'); $('ibTools')?.replaceChildren(); $('ibReload').hidden = true; $('ibSend').disabled = true; $('ibCrm').hidden = true;
    $('ibThread').replaceChildren(empty('Chọn một hội thoại bên trái để xem tin nhắn.'));
  }
  // Báo trước khung nhắn của hội thoại đang mở, để không phải gõ xong mới biết Meta từ chối.
  function drawWindow(c) {
    const box = $('ibWindow'); if (!box || S.conv !== c) return;
    const win = App.humanAgent.windowOf(c.lastCustomerAt);
    if (win === 'open' || win === 'unknown') { box.hidden = true; return box.replaceChildren(); }
    const left = Math.max(0, 7 - Math.floor((Date.now() - c.lastCustomerAt) / 864e5));
    const link = metaChatLink(c, 'Mở trong Business Suite ↗');
    box.hidden = false;
    if (win === 'closed') { box.className = 'status err'; return box.replaceChildren(App.humanAgent.CLOSED, ' ', link); }
    box.className = 'status pending';
    box.replaceChildren(App.humanAgent.denied()
      ? h('span', {}, `Quá 24 giờ (còn ${left} ngày để nhân viên trả lời). Ứng dụng chưa có quyền Human Agent nên Meta từ chối; trả lời trong Business Suite. `,
          h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: 'Thử lại', title: 'Đã được Meta duyệt Human Agent? Bấm để thử gửi lại kèm thẻ', onclick: () => { App.humanAgent.reset(); drawWindow(c); } }), ' ', link)
      : h('span', {}, `Khách nhắn đã quá 24 giờ. Tin bạn gõ sẽ gửi kèm thẻ Nhân viên trả lời (còn ${left} ngày). Chỉ dùng để hỗ trợ khách, không gửi quảng cáo/khuyến mãi. `, link));
  }
  // ── Tin của hội thoại đọc qua API: S.thr giữ mọi tin đã tải của khách đang mở (theo ID) + link trang cũ hơn ──
  const MSG_FIELDS = 'message,from,created_time,attachments{image_data,video_data,mime_type,name,file_url},shares{link}';
  function addThread(c, res, older = false) {
    const data = res.data || [], t = S.thr?.id === c.id ? S.thr : null;
    // Trang mới nhất không nối được với phần đã tải (quá 40 tin mới): bắt đầu lại, không để hụt một đoạn ở giữa.
    if (!t || (!older && !data.some(m => t.all.has(m.id)))) { S.thr = { id: c.id, all: new Map(data.map(m => [m.id, m])), next: res.paging?.next || '', bot: t?.bot || new Map(), asked: t?.asked || new Set() }; return; }
    for (const m of data) t.all.set(m.id, m);
    if (older) t.next = data.length ? res.paging?.next || '' : '';
  }
  // Sắp theo giờ gửi thay vì tin vào thứ tự Graph trả về.
  const threadMsgs = () => [...S.thr.all.values()].sort((a, b) => new Date(a.created_time) - new Date(b.created_time));
  const isBlank = m => !m.message && !m.attachments?.data?.length && !m.shares?.data?.some(x => x.link);
  const shareOf = m => { const l = m.shares?.data?.find(x => /^https?:/.test(x.link || ''))?.link || ''; return /https?:\/\//.test(m.message || '') ? '' : l; };
  // Nhãn dán: Facebook trả link ảnh trong shares.
  const isPicLink = u => /^https:\/\/[^/]*\bfbcdn\.net\/.*\.(png|jpe?g|gif|webp)(\?|$)/i.test(u);
  function drawThread(c, { silent = false, keepTop = false } = {}) {
    watchThreadScroll();
    const msgs = threadMsgs(), thr = S.thr, thread = $('ibThread'), oldTop = thread.scrollTop, oldH = thread.scrollHeight;
    const atBottom = oldH - thread.clientHeight - oldTop < 70;
    const me = m => m.from?.id === c.page.id, att = a => {
      const url = a.file_url || a.video_data?.url || '', name = `📎 ${a.name || (a.video_data ? 'Video' : 'Tệp đính kèm')}`;
      return a.image_data?.url ? picEl(a.image_data.url) : url ? h('a', { href: url, target: '_blank', rel: 'noopener', textContent: name }) : h('span', { textContent: name }); };
    thread.replaceChildren(thr.next ? h('div', { style: 'text-align:center;margin:4px 0' }, h('button', { type: 'button', className: 'btn btn-ghost btn-sm', id: 'ibOlder', textContent: 'Tải tin cũ hơn', onclick: () => loadOlder(c) })) : '',
      ...tmRows(c, msgs, (m, first) => { const share = shareOf(m); return h('div', { className: 'msgrow' + (me(m) ? ' me' : ''), dataset: { at: String(new Date(m.created_time).getTime() || 0), me: me(m) ? '1' : '' } },
        // Kiểu Teams: ảnh đại diện ở tin đầu của mỗi cụm tin liên tiếp cùng người gửi; tin của Page không cần ảnh.
        me(m) ? h('span', { className: 'rc-slot' }) : first ? messageAvatar(c, 32) : h('span', { className: 'tm-ava-gap' }),
        h('div', { className: 'msg' + (me(m) ? ' me' : ''), title: fmtTime(m.created_time) },
          richText(c, m.message || thr.bot.get(m.id), !me(m)),
          ...(m.attachments?.data || []).map(att),
          ...(isPicLink(share) ? m.attachments?.data?.length ? [] : [picEl(share)] : shareEls(c, share, me(m))),
          isBlank(m) && !thr.bot.get(m.id) ? '(nhãn dán / tin đặc biệt)' : null)); }, me, m => Date.parse(m.created_time) || 0));
    drawSeen(c);
    thread.scrollTop = keepTop ? thread.scrollHeight - oldH + oldTop : !silent || atBottom ? thread.scrollHeight : oldTop;
    if (keepTop) { S.stickUntil = 0; S.atBottom = false; } else if (!silent || atBottom) { S.stickUntil = Date.now() + (silent ? 1200 : 2500); S.atBottom = true; }
    thread.onscroll = () => { if (thread.scrollTop < 40 && S.conv?.id === c.id && S.thr?.next && !S.thr.failed && thread.scrollHeight > thread.clientHeight + 40) loadOlder(S.conv); };
    S.messages = msgs.map(m => ({ isCustomer: !me(m), text: [m.message, isPicLink(shareOf(m)) ? '' : shareOf(m)].filter(Boolean).join(' '), ts: new Date(m.created_time).getTime() || 0 })); drawBulk();
    S.lastMsgs = msgs.slice(-6).map(m => ({ mine: me(m), text: m.message || thr.bot.get(m.id) || '', pic: !!m.attachments, ts: Date.parse(m.created_time) || 0 })); pushMini();
  }
  async function loadOlder(c) {
    const t = S.thr; if (!t?.next || t.busy || t.id !== c.id) return;
    t.busy = true; const btn = $('ibOlder'); if (btn) { btn.disabled = true; btn.textContent = 'Đang tải…'; }
    try {
      const res = await api(t.next, {}, 'GET', c.page.access_token);
      if (S.thr !== t || S.conv?.id !== c.id) return;
      t.failed = false; addThread(c, res, true); drawThread(S.conv, { silent: true, keepTop: true });
      fillBotText(S.conv).catch(() => {});
    } catch (e) {
      t.failed = true; // cuộn không tự thử lại liên tục; bấm nút thì thử lại
      if (S.thr === t) { toast('Chưa tải được tin cũ: ' + e.message, 6000); const b = $('ibOlder'); if (b) { b.disabled = false; b.textContent = 'Tải tin cũ hơn'; } }
    } finally { t.busy = false; }
  }
  // Facebook không trả nội dung thẻ / tin có nút do bot gửi: lấy chữ máy chủ bot đã lưu cho tin của Page gần cùng lúc (≤ 2 phút), như app Android.
  async function fillBotText(c) {
    const t = S.thr, blank = threadMsgs().filter(m => m.from?.id === c.page.id && isBlank(m) && !t.asked.has(m.id));
    if (!blank.length || !c.other.id || !App.fbAdmin) return;
    blank.forEach(m => t.asked.add(m.id));
    const rows = (await App.fbAdmin('inbox', { pageId: String(c.page.id), psid: String(c.other.id) })).messages || [];
    const shown = new Set([...[...t.all.values()].map(m => m.message), ...t.bot.values()]), pool = rows.filter(r => r.from_page && r.text && !shown.has(r.text));
    for (const m of blank) {
      const gap = r => Math.abs(Date.parse(r.created_at) - Date.parse(m.created_time)), hit = pool.filter(r => gap(r) < 120e3).sort((a, b) => gap(a) - gap(b))[0];
      if (hit) { t.bot.set(m.id, hit.text); pool.splice(pool.indexOf(hit), 1); }
    }
    if (S.thr === t && S.conv?.id === c.id && blank.some(m => t.bot.has(m.id))) drawThread(S.conv, { silent: true });
  }
  async function openConv(c, { silent = false } = {}) {
    const switching = draftKey(S.conv) !== draftKey(c) || !S.draftReady;
    if (switching) { saveDraft(); App.services?.closeDock?.(); setCView('chat'); S.lastRead = c.unread_count ? { id: c.id, n: c.unread_count } : null; }
    c.unread_count = 0; markAppRead(c.id, c.lastAt);
    S.conv = c;
    drawHead(c);
    queuePics([c]);
    if (switching) lookupFromMeta(c);
    $('ibReload').hidden = false;
    if (switching) {
      S.draftReady = false; S.tpl = null; S.image = '';
      $('ibText').value = ''; $('ibText').disabled = true; drawAttach();
      $('ibCrm').hidden = true;
      $('ibThread').replaceChildren(empty('Đang tải tin nhắn…'));
      if ($('ibWindow')) { $('ibWindow').hidden = true; $('ibWindow').replaceChildren(); }
      const draft = await DB.get(draftKey(c), {}).catch(() => ({}));
      if (S.conv !== c) return;
      $('ibText').value = draft.text || ''; S.image = draft.image || '';
      S.draftReady = true; $('ibText').disabled = !c.other.id; drawAttach();
    }
    updateSendState();
    drawList();
    await guard($('ibThread'), async () => {
      const res = await api(`/${c.id}/messages`, { fields: MSG_FIELDS, limit: 40 }, 'GET', c.page.access_token)
        .catch(e => {
          if (S.conv !== c) return null;
          if (silent) {
            $('ibThreadError')?.remove();
            $('ibThread').append(h('div', { id: 'ibThreadError', className: 'status err', textContent: 'Chưa cập nhật được tin mới. Đang giữ lịch sử đã tải. ' + e.message }));
            return null;
          }
          throw e;
        });
      if (!res) return;
      if (S.conv !== c) return;
      addThread(c, res);
      const msgs = threadMsgs();
      // Giờ tin cuối của khách: quyết định khung nhắn (24 giờ / 7 ngày với thẻ Nhân viên trả lời / đã đóng).
      const lastCust = [...msgs].reverse().find(m => m.from?.id !== c.page.id);
      c.lastCustomerAt = lastCust ? new Date(lastCust.created_time).getTime() || 0 : 0;
      drawWindow(c);
      if(App.noteCustomerConversation?.(c.page,{...c,messages:{data:msgs}},c.other))refreshPictureEvidence(c);
      queuePics([c]);
      drawThread(c, { silent });
      loadSeen(c);
      fillBotText(c).catch(() => {}); // máy chủ bot không trả lời: giữ dòng "(nhãn dán / tin đặc biệt)"
      c.unread_count = 0; if (msgs.length) markAppRead(c.id, Date.parse(msgs.at(-1).created_time) || 0);
      // Tải tin mới không dựng lại biểu mẫu CRM đang nhập dở.
      await tagAndCrm(c, { render: !silent || switching });
    });
  }

  // ── Khách đã xem ──────────────────────────────────────────
  // Facebook chỉ báo "đã xem" qua webhook message_reads; máy chủ lưu mốc read_watermark vào Supabase.
  // Web đọc mốc đó (không gọi Facebook) và đặt avatar khách dưới tin cuối cùng của Page mà khách đã xem.
  const seenKey = c => c.page.id + ':' + c.other.id;
  const reads = new Map(), realtimeRows = new Map();
  async function loadSeen(c) {
    const sb = App.server?.sb;
    if (!sb || !App.server.user || !c.other.id) return;
    try {
      const { data, error } = await sb.from('conversations').select('read_watermark').eq('page_id', String(c.page.id)).eq('psid', String(c.other.id)).maybeSingle();
      if (error) return;
      const at = data?.read_watermark ? new Date(data.read_watermark).getTime() : 0;
      if (at && at !== reads.get(seenKey(c))) { reads.set(seenKey(c), at); if (S.conv && seenKey(S.conv) === seenKey(c)) drawSeen(c); }
    } catch {}
  }
  function drawSeen(c) {
    const thread = $('ibThread');
    if (!thread?.querySelectorAll) return;
    thread.querySelectorAll('.seen-row').forEach(el => el.remove());
    const at = reads.get(seenKey(c)) || 0;
    if (!at) return;
    const rows = [...thread.querySelectorAll('.msgrow[data-at]')];
    // Tin cuối của Page có thời điểm ≤ mốc đã xem; bỏ qua nếu khách đã nhắn lại sau đó (Messenger cũng không hiện).
    let target = -1;
    rows.forEach((row, i) => { if (row.dataset.me && Number(row.dataset.at) <= at) target = i; });
    if (target < 0 || rows.slice(target + 1).some(row => !row.dataset.me)) return;
    const url = S.pics.get(pictureKey(c)) || '';
    const avatar = App.avatar(c.other.name, url, 16, () => retryPicture(c, url));
    rows[target].after(h('div', { className: 'seen-row', title: 'Đã xem lúc ' + fmtTime(new Date(at).toISOString()) }, avatar));
  }
  // Máy chủ báo hội thoại thay đổi. Chỉ đổi mốc đã xem → cập nhật avatar, không tải lại danh sách từ Facebook.
  App.inbox.realtime = row => {
    if (!row?.page_id || !row?.psid) return;
    const key = row.page_id + ':' + row.psid, prev = realtimeRows.get(key);
    realtimeRows.set(key, { last_at: row.last_at, read: row.read_watermark });
    const at = row.read_watermark ? new Date(row.read_watermark).getTime() : 0;
    if (at && at > (reads.get(key) || 0)) { reads.set(key, at); if (S.conv && seenKey(S.conv) === key) drawSeen(S.conv); }
    if (prev && prev.last_at === row.last_at && prev.read !== row.read_watermark) return;
    App.inbox.changed(row.page_id);
  };

  // ── Soạn tin & mẫu ────────────────────────────────────────
  function togglePicker(force) {
    const open = force ?? $('ibPicker').hidden;
    $('ibPicker').hidden = !open;
    $('ibTplBtn').setAttribute('aria-expanded', String(open));
  }
  function pickTemplate(t) {
    S.tpl = t;
    $('ibText').value = App.resolveVars(t.content, { name: S.conv?.other.name || '', pageName: S.conv?.page.name || '' });
    S.image = t.imageData || '';
    drawAttach(); saveDraft(); togglePicker(false); $('ibText').focus();
  }
  // Chọn ảnh xong là cho khung ngầm gắn sẵn + tải ảnh lên Meta (Business Suite), bấm Gửi chỉ còn bấm nút.
  let primeT = 0;
  function primeImage() {
    clearTimeout(primeT); const c = S.conv, image = S.image;
    // Bỏ ảnh / đang gửi: không báo gì (lần gửi sau tự dọn ô nhập; báo "bỏ" lúc đang gửi sẽ xoá mất ảnh đã gắn sẵn).
    if (!image || S.sending || !c?.bs || c.zalo || !window.metaDesktop?.primeImage) return;
    primeT = setTimeout(async () => { if (S.conv !== c || S.image !== image) return;
      const data = image ? await asDataUrl(image).catch(() => '') : '';
      if (S.conv === c && S.image === image) window.metaDesktop.primeImage({ pageId: String(c.page.id), uid: c.uid, image: data }).catch(() => {}); }, 400);
  }
  function drawAttach() {
    primeImage();
    $('ibAttach').hidden = !S.image;
    $('ibAttach').replaceChildren(...(S.image ? [h('img', { className: 'thumb', src: S.image, alt: '' }), h('span', { className: 'hint', textContent: 'Ảnh gửi sau chữ' }),
      h('button', { className: 'btn btn-ghost btn-sm', textContent: 'Bỏ ảnh', onclick: () => { S.image = ''; drawAttach(); saveDraft(); } })] : []));
    updateSendState();
  }
  function onType(e) {
    const v = e.target.value;
    if (v.startsWith('/') && !v.includes('\n')) { togglePicker(true); S.picker.filter(v); }
    else if (!$('ibPicker').hidden && !v) togglePicker(false);
    if (!v) S.tpl = null;
    saveDraft(); updateSendState();
  }
  async function onKey(e) {
    if (e.key !== 'Enter' || e.shiftKey || e.isComposing || e.keyCode === 229) return;
    e.preventDefault();
    const v = $('ibText').value;
    if (v.startsWith('/') && !$('ibPicker').hidden) { const t = await S.picker.first(); if (t) pickTemplate(t); return; }
    send();
  }
  // Tab khác (vd Dịch vụ › gửi đơn cho khách) gửi tin + ảnh vào đúng hội thoại đang mở; khác khách thì không gửi.
  App.inbox.compose = async ({ key, text = '', image = '', autoSend = true }) => {
    const c = S.conv;
    if (!c || !key || c.key !== key) return 'Hội thoại của khách không còn mở trong Hộp thư.';
    if (!S.draftReady || S.sending) return 'Hộp thư đang bận gửi tin khác, thử lại sau vài giây.';
    $('ibText').value = text; S.image = image; S.tpl = null; drawAttach(); await saveDraft(); updateSendState();
    if (!autoSend) return true;
    S.sendError = '';
    // Tin tự động (AI tự trả lời, remarketing, nhắn hàng loạt, Telegram): không gắn thẻ HUMAN_AGENT (Meta chỉ cho tin người gõ tay).
    S.autoSending = true;
    try { await send(); } finally { S.autoSending = false; }
    // send() tự bắt lỗi và chỉ xoá ô nhập khi gửi thành công → còn chữ/ảnh nghĩa là chưa gửi được.
    // Ô nhập giờ trống ngay khi bấm gửi → xét lỗi gửi trước, ô nhập trống chỉ là dấu hiệu phụ.
    if (!S.sendError && S.conv === c && !$('ibText').value.trim() && !S.image) return true;
    return S.sendError || 'Chưa gửi được (nội dung vẫn nằm trong ô nhập của Hộp thư).';
  };
  App.inbox.openKey = () => S.conv?.key || '';
  async function send() {
    const c = S.conv, text = $('ibText').value.trim();
    if (S.sending || !S.draftReady || !c?.other.id || (!text && !S.image)) return;
    const image = S.image, tpl = S.tpl;
    // Cùng nội dung vừa gửi cho khách này < 60 giây: gõ tay thì hỏi lại, tự động thì bỏ qua (chặn gửi 2 lần).
    const sig = c.key + '|' + text + '|' + String(image || '').length;
    const again = S.lastSent?.sig === sig && Date.now() - S.lastSent.at < 60e3;
    if (again && S.lastSent.unsure && S.autoSending) { S.sendError = 'Tin vừa rồi có thể đã tới khách. Xem lại hội thoại, chưa có thì 1 phút sau gửi lại.'; return; }
    if (again && (S.autoSending || !confirm(S.lastSent.unsure ? 'Tin này có thể đã tới khách. Vẫn gửi lại?' : 'Tin này vừa gửi cho khách xong. Gửi thêm lần nữa?'))) { if (S.autoSending) { $('ibText').value = ''; S.image = ''; drawAttach(); } return; }
    if (c.bs) return sendBs(c, text, sig);
    S.sending = true; updateSendState();
    try {
      const sent = await App.sendMessage(c.page, c.other.id, text, image, { humanAgent: !S.autoSending, lastCustomerAt: c.lastCustomerAt });
      S.lastSent = { sig, at: Date.now() };
      if (sent?.humanAgent) toast('Đã gửi kèm thẻ Nhân viên trả lời (khách nhắn đã quá 24 giờ).', 5000);
      // Chỉ xoá đúng bản nháp vừa gửi, không xoá nội dung mới hoặc hội thoại khác.
      const current = S.conv && draftKey(S.conv) === draftKey(c);
      const unchanged = current && $('ibText').value.trim() === text && S.image === image;
      if (unchanged) { $('ibText').value = ''; S.image = ''; S.tpl = null; drawAttach(); await saveDraft(); }
      else if (!current) {
        const draft = await DB.get(draftKey(c), {});
        if ((draft.text || '').trim() === text && (draft.image || '') === image) await DB.set(draftKey(c), { text: '', image: '', updatedAt: Date.now() });
      }
      if (tpl) await App.recordTemplateUse(tpl, c.key);
      c.fromCustomer = false;
      if (S.conv && draftKey(S.conv) === draftKey(c)) await openConv(S.conv, { silent: true });
    } catch (e) {
      if (e.partialTextSent) {
        if (S.conv && draftKey(S.conv) === draftKey(c) && $('ibText').value.trim() === text) { $('ibText').value = e.unsentText || ''; await saveDraft(); }
        else if (!S.conv || draftKey(S.conv) !== draftKey(c)) {
          const draft = await DB.get(draftKey(c), {});
          if ((draft.text || '').trim() === text) await DB.set(draftKey(c), { ...draft, text: e.unsentText || '' });
        }
      }
      const message = S.sendError = (e.unsentText ? 'Khách đã nhận phần đầu của tin dài, phần chưa gửi còn trong ô nhập. ' : e.partialTextSent ? 'Chữ đã gửi, nhưng ảnh chưa gửi được. Gửi lại ảnh để tránh lặp nội dung. ' : '') + (e.window ? e.message : e.sub === 2018278 ? 'Đã quá 24 giờ kể từ tin cuối của khách, Meta không cho Page nhắn tiếp.' : e.message) + (e.code ? ` (mã ${e.code}${e.sub ? '/' + e.sub : ''})` : '');
      if (S.conv && draftKey(S.conv) === draftKey(c)) {
        $('ibThread').append(h('div', { className: 'status err' }, message,
          e.window || Number(e.sub) === 2018300 ? h('div', { style: 'margin-top:6px' }, metaChatLink(c, 'Mở hội thoại trong Business Suite ↗')) : null));
        // App Windows: API bị chặn (quá hạn / app khác giữ hội thoại) → mở luôn hộp thư Meta của Page đó ở cột bên.
        if (window.metaDesktop && (e.window || Number(e.sub) === 2018300)) openInMeta(c);
        if (e.window) drawWindow(c);
      } else toast(`${c.other.name || 'Khách'}: ${message}`, 7000);
    } finally { S.sending = false; updateSendState(); }
  }

  // ── Báo tin mới khi trang đang mở (Cài đặt › Hộp thư) ─────
  // Một bộ hẹn giờ duy nhất cho cả danh sách và báo tin mới. Hội thoại đang mở chỉ đọc lại khi danh sách báo có tin mới
  // (updated_time đổi), không đọc lại định kỳ. Mọi tab dùng chung bản lưu nên mở nhiều tab không nhân số lần gọi.
  const NOTIFIED = 'inboxNotifiedV1';
  const seen = new Map(); let first = true, lastPoll = 0, ticking = false;
  const pollEvery = (st, pages) => {
    const base = Math.max(2, Number(st.pollMinutes) || 2) * 60e3;
    const live = App.server?.livePages;
    return pages.length && live?.size && pages.every(p => live.has(String(p.id))) ? Math.max(base, 10 * 60e3) : base;
  };
  async function poll(st, only) {
    if (Date.now() < (S.retryAt || 0)) return;
    st ||= await settings();
    if (!st.webNotify) return;
    const pages = (only || App.pages).filter(p => !st.mutedPages.includes(p.id) && (App.graphTraffic?.blockedUntil?.(p.id) || 0) <= Date.now());
    let notified = {}; try { notified = JSON.parse(local.get(NOTIFIED) || '{}'); } catch {}
    let unread = 0;
    await pool(pages, 3, async p => {
      const convs = (bsFirst() && App.isSelected(p.id) && await bsThreads(p).catch(() => null)) || await convsFor(p, { maxAge: Math.max(30e3, pollEvery(st, App.pages) - 10e3), low: true }).catch(e => e.cache || []);
      for (const c of convs) {
        unread += c.unread_count ? 1 : 0;
        const prev = seen.get(c.id);
        // notified dùng chung các tab: một tin chỉ báo một lần dù mở nhiều tab.
        if (!first && c.unread_count && c.fromCustomer && prev !== c.updated_time && notified[c.id] !== c.updated_time && InboxRules.notifyAllowed(st, p.id)) {
          notified[c.id] = c.updated_time;
          App.notify(`💬 ${c.other.name || 'Khách'} · ${p.name}`, c.snippet || 'Tin nhắn mới');
        }
        seen.set(c.id, c.updated_time);
      }
    });
    const ids = Object.keys(notified); if (ids.length > 500) for (const id of ids.slice(0, ids.length - 500)) delete notified[id];
    local.set(NOTIFIED, JSON.stringify(notified));
    if (!only) { first = false; document.title = unread ? `(${unread}) Meta Assistant` : 'Meta Assistant'; }
  }
  async function tick() {
    if (!App.pages.length || ticking) return;
    ticking = true;
    try {
      const st = await settings();
      if (App.current() === 'inbox' && !document.hidden && Date.now() >= Math.max(S.retryAt || 0, App.graphTraffic?.until?.() || 0)) {
        queuePics(S.conv ? [S.conv, ...S.convs] : S.convs);
        const pages = App.selected();
        if (pages.length && Date.now() - (S.lastListAt || 0) >= Math.min(...pages.map(listInterval))) await load(true);
      }
      if (Date.now() - lastPoll >= pollEvery(st, App.pages) && Date.now() >= (App.graphTraffic?.until?.() || 0)) { lastPoll = Date.now(); await poll(st); }
    } finally { ticking = false; }
  }
  // Máy chủ (webhook) báo Page có tin mới: tải lại đúng Page đó, không đợi chu kỳ.
  let changedTimer = 0; const changedPages = new Set();
  App.inbox.changed = pageId => {
    if (!pageId) return;
    dirty.add(String(pageId)); changedPages.add(String(pageId));
    clearTimeout(changedTimer);
    changedTimer = setTimeout(async () => {
      const ids = [...changedPages]; changedPages.clear();
      if (App.current() === 'inbox' && !document.hidden && ids.some(id => App.isSelected(id))) await load(true);
      await poll(null, ids.map(id => App.pageById(id)).filter(Boolean));
    }, 800);
  };
  setInterval(() => { tick().catch(() => {}); }, 15e3);
  let bsLive = false, bsAgain = false;
  // App Windows báo danh sách hội thoại của một Page vừa đổi (khách nhắn mới) → đọc lại danh sách Page đó ngay, vẽ lại, báo tin.
  let bsListBusy = new Set(), bsListAgain = new Set();
  // ── Zalo cá nhân: danh sách đọc từ Zalo Web (cột Zalo của app) ──
  const ZPAGE = { id: 'zalo', name: 'Zalo', zalo: true };
  // Giờ Zalo ghi kiểu "4 phút", "2 giờ", "Hôm qua", "06/11", "3 ngày" → mốc ms (gần đúng).
  const zTime = (t, now = Date.now()) => { t = String(t || '').trim().toLowerCase(); let m;
    if (!t || /vừa xong|just/.test(t)) return now;
    if ((m = t.match(/(\d+)\s*(giây|phút|giờ|ngày|tuần)/))) return now - Number(m[1]) * { 'giây': 1e3, 'phút': 6e4, 'giờ': 36e5, 'ngày': 864e5, 'tuần': 6048e5 }[m[2]];
    if (/hôm qua|yesterday/.test(t)) return now - 864e5;
    if ((m = t.match(/(\d{1,2})\/(\d{1,2})(?:\/(\d{2,4}))?/))) { const y = m[3] ? (m[3].length === 2 ? 2000 + Number(m[3]) : Number(m[3])) : new Date().getFullYear(); const d = new Date(y, Number(m[2]) - 1, Number(m[1]), 12); if (d > now) d.setFullYear(y - 1); return d.getTime(); }
    return now; };
  // Chỉ lấy hội thoại 1-1 với khách: bỏ nhóm, tài khoản Zalo chính thức (Zalo, Meta, Nạp Điện Thoại…) và My Documents.
  const zKeep = r => (r.api || !r.group) && !r.oa && !/^(my documents|zalo|cloud của tôi)$/i.test(r.name);
  let zFirst = true;
  // Nhãn CRM bạn gắn / gỡ tay trên hội thoại Zalo (API) → gắn / gỡ nhãn Zalo của nick đó.
  App.inbox.zaloLabelSync = (key, before, after) => {
    const c = S.zconvs.find(x => x.key === key && x.api); if (!c || !window.metaDesktop?.zaloNicks) return;
    for (const [list, other, on] of [[after, before, true], [before, after, false]]) for (const text of list) if (!other.includes(text))
      window.metaDesktop.zaloNicks({ act: 'label', uid: c.uid, text, on }).then(r => r?.error && r.error !== 'login' && toast('Nhãn Zalo: ' + r.error, 5000)).catch(() => {});
  };
  App.inbox.zaloList = async rows => {
    if (!Array.isArray(rows)) return;
    const st = await settings().catch(() => ({}));
    const old = new Map(S.zconvs.map(c => [c.id, c])), out = [], now = Date.now();
    const zMax = rows.some(r => r.api) ? 100 : 10; // Zalo Web: 10 khách mới nhất; API: 100 hội thoại (nhiều nick, có nhóm)
    rows.filter(zKeep).slice(0, zMax).forEach((r, i) => {
      const id = 'bs:zalo:' + r.id, prev = old.get(id), mine = /^(bạn|you)\s*:/i.test(r.snippet);
      const changed = !prev || prev.snippet !== r.snippet;
      const at = r.ts || (!changed && prev ? prev.lastAt : zTime(r.time, now) - i); // r.ts: Zalo qua API có giờ thật // tin cuối không đổi: giữ mốc cũ (Zalo ghi "4 phút" trôi theo giờ)
      const c = prev || { id, bs: true, zalo: true, platform: 'zalo', uid: r.id, page: ZPAGE, other: { id: 'zl' + r.id } };
      Object.assign(c, { api: !!r.api, group: !!r.group, other: { id: 'zl' + r.id, name: (r.group ? '👥 ' : '') + r.name + (r.nick ? ' · ' + r.nick : '') }, snippet: r.snippet, timeText: '', updated_time: new Date(at).toISOString(), lastAt: at,
        // Số chưa đọc: theo huy hiệu của Zalo; Zalo không hiện (vd hội thoại đang mở sẵn trong cột Zalo) thì tự đếm tin mới.
        unread_count: mine ? 0 : r.unread || (changed && prev && !zFirst ? (prev.unread_count || 0) + 1 : prev?.unread_count || 0),
        fromCustomer: !mine, key: App.crmKey('zalo', r.name), muted: r.muted });
      if (r.pic) S.pics.set(pictureKey(c), r.pic);
      if (r.labels?.length) App.crm?.addLabels?.(c.key, r.labels, { pageId: 'zalo', pageName: 'Zalo', name: r.name }).catch(() => {}); // nhãn Zalo → nhãn CRM
      const viewing = S.conv?.id === id && App.current() === 'inbox' && !document.hidden;
      if (viewing) c.unread_count = 0;
      if (changed && prev && !zFirst && !mine && !viewing && !r.muted && st.webNotify && InboxRules.notifyAllowed(st, 'zalo'))
        App.notify(`💬 ${r.name} · Zalo`, r.snippet || 'Tin nhắn mới');
      if (changed && prev && S.conv?.id === id && !S.sending) openBs(S.conv, { silent: true }).catch(() => {});
      if (changed && prev && !zFirst && !mine) App.services?.askCheck?.(c.key || App.crmKey('zalo', r.name), r.snippet).catch(() => {});
      out.push(c);
    });
    // Dòng Zalo không còn trong khung đang thấy (danh sách ảo) vẫn giữ lại.
    for (const c of S.zconvs) if (!out.some(x => x.id === c.id) && out.length < zMax && (!c.api || rows.some(r => r.api && 'bs:zalo:' + r.id === c.id))) out.push(c);
    zFirst = false; S.zconvs = out;
    S.convs = [...new Map([...S.convs.filter(c => !c.zalo), ...out].map(c => [c.id, c])).values()].sort((a, b) => new Date(b.updated_time) - new Date(a.updated_time)); App.auto?.tgKick?.(); // có tin mới: chép sang Telegram ngay
    if (App.current() === 'inbox') drawList();
  };
  // Mở Hộp thư: lấy danh sách Zalo (cuộn hết một lượt) nếu đã đăng nhập Zalo trong app.
  let zLoaded = 0;
  App.inbox.zaloCount = () => S.zconvs.length;
  App.inbox.zaloLoad = async (deep = false) => {
    if (!window.metaDesktop?.zaloList || (!deep && Date.now() - zLoaded < 60e3)) return;
    zLoaded = Date.now();
    const r = await window.metaDesktop.zaloList({ deep }).catch(e => ({ error: e.message }));
    S.zErr = r?.rows ? '' : r?.error || 'lỗi'; S.zSince ||= Date.now(); if (r?.rows) S.zSince = 0;
    if (r?.rows) App.inbox.zaloList(r.rows); else { zLoaded = Date.now() - 45e3; if (App.current() === 'inbox' && S.plat === 'zalo') drawList(); } // thử lại sau ~15 giây
  };
  setInterval(() => { if (App.current() === 'inbox' && !document.hidden && !S.zconvs.length) App.inbox.zaloLoad().catch(() => {}); }, 15e3);
  App.inbox.bsListChanged = async pageId => {
    if (!bsFirst()) return;
    const p = App.selected().find(x => String(x.id) === String(pageId)); if (!p) return;
    if (bsListBusy.has(p.id)) { bsListAgain.add(p.id); return; }
    bsListBusy.add(p.id);
    try {
      const list = await bsThreads(p, { force: true }).catch(() => null);
      if (list?.length) {
        for (const c of list) { const o = S.convs.find(x => x.id === c.id), held = unreadHold.get(c.id) || 0;
          if (o && o.lastMid) c.lastMid = o.lastMid;
          if (!c.unread_count && held && c.fromCustomer && (appRead.get(c.id) || 0) < (c.lastAt || 0) - 1000 && !(c.readAt >= (c.lastAt || 0) - 1000)) c.unread_count = held; }
        S.convs = [...new Map([...S.convs.filter(c => c.page.id !== p.id), ...list].map(c => [c.id, c])).values()].sort((a, b) => new Date(b.updated_time) - new Date(a.updated_time)); App.auto?.tgKick?.(); // có tin mới: chép sang Telegram ngay
        if (App.current() === 'inbox') await drawList();
        const fresh = S.conv && list.find(c => c.id === S.conv.id);
        if (fresh && fresh.snippet !== S.conv.snippet && !S.sending) { fresh.unread_count = 0; openBs(fresh, { silent: true }).catch(() => {}); }
      }
    } finally { bsListBusy.delete(p.id); if (bsListAgain.delete(p.id)) App.inbox.bsListChanged(p.id); }
  };
  // App Windows báo hội thoại đang mở trong khung ẩn vừa đổi (tin mới, đã gửi…) → đọc lại ngay.
  // Số tin chưa đọc app đã đếm: giữ tới khi BẠN mở khách trong app hoặc Page trả lời — đọc lại danh sách (Business Suite có khi coi là đã xem) không xoá.
  const unreadHold = new Map();
  App.inbox.bsChanged = (id, info) => {
    // Tin mới từ dữ liệu gốc: sửa ngay dòng khách trong danh sách (tin cuối, giờ, chưa đọc, đưa lên đầu) và báo tin.
    if (info?.ts && bsFirst()) {
      const row = S.convs.find(x => x.id === 'bs:' + id), pageId = id.split(':')[0];
      // Tin vừa đến (2 phút gần đây) mới được đếm/báo; tin cũ (đọc lại lịch sử) chỉ sửa dòng nếu mới hơn.
      const fresh = Date.now() - info.ts < 120e3, recent = Date.now() - info.ts < 30 * 60e3, newer = row && info.ts > (row.lastAt || 0) - 1000;
      if (row && (info.mid == null || info.mid !== row.lastMid) && (fresh ? info.ts >= (row.lastAt || 0) - 1000 : info.ts > (row.lastAt || 0) + 60e3)) {
        row.lastMid = info.mid;
        row.snippet = (info.mine ? 'Bạn: ' : '') + info.text; row.fromCustomer = !info.mine;
        row.updated_time = new Date(info.ts).toISOString(); row.lastAt = info.ts; row.timeText = '';
        const viewing = S.conv?.id === row.id && App.current() === 'inbox' && !document.hidden;
        if (!info.mine && fresh) prefetchHot(row);
        if (!info.mine && recent && info.text) App.services?.askCheck?.(row.key, info.text).catch(() => {});
        if (!info.mine && fresh && (info.pic || /^Đã gửi một ảnh/.test(info.text) || PAY_SAID.test(info.text || ''))) notePay(row.key, info.pic || /^Đã gửi một ảnh/.test(info.text) ? 'pic' : 'text');
        if (info.mine) { row.unread_count = 0; unreadHold.delete(row.id); } // Page đã trả lời → hết chờ
        else if (viewing) { row.unread_count = 0; markAppRead(row.id, info.ts); }
        else if (newer && recent) {
          // Đếm số câu khách đã nhắn (chưa đọc): cộng dồn từng tin mới, không thấp hơn số câu liên tiếp đọc từ dữ liệu gốc.
          row.unread_count = Math.max((row.unread_count || 0) + 1, info.streak || 1);
          unreadHold.set(row.id, row.unread_count);
          if (fresh) settings().then(st => { if (st.webNotify && !st.mutedPages?.includes(row.page.id) && InboxRules.notifyAllowed(st, row.page.id)) App.notify(`💬 ${row.other.name} · ${row.page.name}`, info.text || 'Tin nhắn mới'); }).catch(() => {});
        }
        bsNotified.set(row.id, `${row.snippet}|${row.timeText}`);
        S.convs.sort((a, b) => new Date(b.updated_time) - new Date(a.updated_time));
        const hit = bsCache.get(row.page.id); if (hit) hit.at = Date.now();
        if (App.current() === 'inbox') drawList();
      } else if (!row && !info.mine && Date.now() - info.ts < 10 * 60e3) App.inbox.bsListChanged(pageId); // khách mới chưa có trong danh sách
    }
    const c = S.conv;
    if (!c?.bs || `${c.page.id}:${c.uid}` !== id || S.sending || document.hidden) return;
    if (bsLive) { bsAgain = true; return; }
    bsLive = true; openBs(c, { silent: true }).catch(() => {}).finally(() => { bsLive = false; if (bsAgain) { bsAgain = false; App.inbox.bsChanged(id); } });
  };
  // Hội thoại Business Suite đang mở: đọc lại 20 giây/lần để tin mới của khách tự hiện (khung ẩn của Meta cập nhật trực tiếp).
  setInterval(async () => {
    const c = S.conv;
    if (bsLive || !c?.bs || S.sending || document.hidden || App.current() !== 'inbox') return;
    bsLive = true; try { await openBs(c, { silent: true, bg: true }); } catch {} finally { bsLive = false; }
  }, 20e3);
  document.addEventListener('visibilitychange', () => { if (!document.hidden) tick().catch(() => {}); });
  App.onLogin.push(async () => { lastPoll = Date.now(); await poll().catch(() => {}); });
  // App Windows: vừa mở app là các khung ẩn tải Business Suite + đọc danh sách + đọc trước tin luôn (không đợi bạn vào Hộp thư).
  App.onLogin.push(() => setTimeout(() => {
    if (!bsFirst()) return;
    for (const p of App.selected()) bsThreads(p).catch(() => {});
  }, 2500));
})();
