/* Quản lý › Chi tiết Page: mọi thứ của MỘT Page (như màn Chi tiết Page + Thông tin chi tiết của app Android).
 * Mỗi mục tải và báo lỗi riêng: Facebook không cho đọc mục nào thì các mục khác vẫn hiện. */
(() => {
  let pageId = '', days = 28, seq = 0;
  const SNAP = 'pageSnapV1', VISIT = 'pageVisitsV1';
  const gt = v => /^\d+$/.test(String(v || '')) ? Number(v) * 1000 : Date.parse(v) || 0, fb = u => !u ? '' : /^https?:/i.test(u) ? u : 'https://www.facebook.com' + u;
  const dayKey = (d = new Date()) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
  const btn = (t, fn, cls = 'btn-soft') => h('button', { type: 'button', className: 'btn btn-sm ' + cls, textContent: t, onclick: fn });
  const kpi = (label, value, note = '') => h('div', { className: 'kpi' }, h('div', { className: 'label', textContent: label }), h('div', { className: 'value', textContent: value }), note ? h('div', { className: 'hint', textContent: note }) : null);
  const change = c => c?.pct == null ? '' : `${c.pct >= 0 ? '▲' : '▼'} ${Math.abs(c.pct).toFixed(1).replace('.', ',').replace(/,0$/, '')}% so với kỳ trước`;
  const row = (...kids) => h('div', { className: 'item', style: 'cursor:default' }, h('div', { className: 'body' }, ...kids));
  const text = t => h('div', { className: 'snippet', dataset: { noI18n: '' }, textContent: t });
  const get = (page, path, params) => api(path, params, 'GET', page.access_token);
  // Đọc kèm số liệu; Facebook từ chối phần số liệu thì đọc lại không kèm.
  const fallback = async (page, path, full, base) => { try { return await get(page, path, { fields: full, limit: 10 }); } catch (e) { if (e.rateLimited) throw e; return get(page, path, { fields: base, limit: 10 }); } };
  const metric = (list, name) => list?.data?.find(m => m.name === name)?.values?.[0]?.value;
  const pickFile = accept => new Promise(done => { const i = h('input', { type: 'file', accept, onchange: () => done(i.files[0]) }); i.click(); });
  const working = (b, fn) => async () => { b.disabled = true; try { await fn(); } catch (e) { toast(e.message, 7000); } b.disabled = false; };
  App.openPageHub = id => { pageId = String(id); App.show('pagehub'); };

  const SECTIONS = [['Chỉ số Page', numbers], ['Hiệu quả', insights], ['Kế hoạch hàng tuần', plan], ['Đánh giá mới', reviews], ['Quảng cáo tuần này', ads], ['Reels, tin và video', clips], ['Video trực tiếp', lives], ['Bài nhắc tới Page', tagged]];
  App.tab('pagehub', {
    mount(el) { el.append(h('div', { className: 'toolbar' }, h('select', { id: 'phPage', style: 'width:auto', 'aria-label': 'Chọn Page', onchange: e => { pageId = e.target.value; this.refresh(); } }),
      h('select', { style: 'width:auto', 'aria-label': 'Số ngày', onchange: e => { days = Number(e.target.value); this.refresh(); } }, h('option', { value: 28, textContent: '28 ngày' }), h('option', { value: 7, textContent: '7 ngày' })),
      h('button', { className: 'btn btn-soft', onclick: () => this.refresh() }, icon('i-sync'), 'Tải lại')), h('div', { id: 'phBody' })); },
    refresh() {
      const sel = App.selected(), page = sel.find(p => p.id === pageId) || App.pageById(pageId) || sel[0], my = ++seq;
      if (!page) return $('phBody').replaceChildren(empty('Chưa chọn Page nào.'));
      pageId = page.id;
      $('phPage').replaceChildren(...[...new Map([page, ...sel].map(p => [p.id, p])).values()].map(p => h('option', { value: p.id, textContent: p.name, selected: p.id === pageId })));
      const ctx = { page, live: () => my === seq };
      ctx.posts = App.pagePosts(page, { limit: 100 }); ctx.posts.catch(() => {});
      $('phBody').replaceChildren(...SECTIONS.map(([title, fn]) => { const box = h('div', {}, empty('Đang tải…')); fn(box, ctx).catch(e => box.replaceChildren(h('div', { className: 'status err', textContent: e.message })));
        return h('div', { className: 'card section-gap' }, h('h3', { className: 'card-title', textContent: title }), box); }));
    }
  });

  async function numbers(box, { page }) {
    const r = await get(page, `/${page.id}`, { fields: 'followers_count,fan_count,overall_star_rating,rating_count' }), now = { follow: r.followers_count ?? r.fan_count ?? 0, like: r.fan_count ?? 0, star: r.overall_star_rating || 0 };
    // Ảnh chụp số mỗi ngày trên máy này: Facebook không cho đọc lại số của hôm qua.
    const all = await DB.get(SNAP, {}), today = dayKey(), snaps = (all[page.id] || []).filter(s => s.day !== today), last = snaps.at(-1);
    await DB.set(SNAP, { ...all, [page.id]: [...snaps, { day: today, ...now }].slice(-40) });
    const diff = k => { const d = last ? Math.round((now[k] - last[k]) * 10) / 10 : 0; return d ? `${d > 0 ? '▲' : '▼'} ${num(Math.abs(d))} từ ${last.day.slice(8)}/${last.day.slice(5, 7)}` : ''; };
    const image = (label, act) => { const b = btn(label, null, 'btn-ghost'); b.onclick = working(b, async () => { const f = await pickFile('image/*'); if (!f || !confirm(`${label} của ${page.name} bằng ảnh "${f.name}"?`)) return;
      const form = new FormData(); form.append('source', f); form.append('published', 'false'); const photo = await api(`/${page.id}/photos`, form, 'POST', page.access_token); await act(photo.id); toast('Đã đổi. Facebook có thể mất vài phút mới hiện ảnh mới.', 5000); }); return b; };
    box.replaceChildren(h('div', { className: 'kpis' }, kpi('Người theo dõi', num(now.follow), diff('follow')), kpi('Lượt thích Page', num(now.like), diff('like')), kpi('Điểm đánh giá', now.star ? `${now.star} ★` : 'chưa có', [r.rating_count ? `${num(r.rating_count)} lượt` : '', diff('star')].filter(Boolean).join(' · '))),
      h('div', { className: 'row', style: 'gap:6px;flex-wrap:wrap' }, App.metaLink(`https://www.facebook.com/${page.id}`, 'Mở Page ↗'), btn('Sửa thông tin Page', () => editInfo(page), 'btn-ghost'),
        image('Đổi ảnh đại diện', id => api(`/${page.id}/picture`, { photo: id }, 'POST', page.access_token)), image('Đổi ảnh bìa', id => api(`/${page.id}`, { cover: id, no_feed_story: true }, 'POST', page.access_token))));
  }
  async function editInfo(page) {
    const F = { about: 'Giới thiệu', phone: 'Số điện thoại', website: 'Website' };
    let old; try { old = await get(page, `/${page.id}`, { fields: Object.keys(F).join() }); } catch (e) { return toast(e.message, 6000); }
    const inputs = Object.fromEntries(Object.keys(F).map(k => [k, h(k === 'about' ? 'textarea' : 'input', { value: old[k] || '' })])), save = btn('Lưu lên Facebook', null, 'btn-primary');
    save.onclick = working(save, async () => { // chỉ gửi ô đã đổi: một ô sai Facebook từ chối cả lần sửa
      const changed = Object.fromEntries(Object.keys(F).filter(k => inputs[k].value.trim() !== (old[k] || '').trim()).map(k => [k, inputs[k].value.trim()]));
      if (Object.keys(changed).length) await api(`/${page.id}`, changed, 'POST', page.access_token); dlg.close(); toast('Đã lưu thông tin Page.'); });
    const dlg = App.dialog('Thông tin ' + page.name, ...Object.entries(F).map(([k, t]) => h('label', { className: 'field' }, t, inputs[k])), h('div', { className: 'row', style: 'justify-content:flex-end;margin-top:8px' }, save));
  }

  async function insights(box, { page, posts }) {
    const until = Math.floor(Date.now() / 1000), errors = [], M = { page_media_view: 'Lượt xem', page_total_media_view_unique: 'Người xem', page_post_engagements: 'Tương tác', page_consumptions_by_consumption_type: 'Bấm vào liên kết', page_follows: 'Lượt theo dõi' };
    const val = (m, v) => typeof v === 'number' ? v : m === 'page_consumptions_by_consumption_type' ? v?.['link clicks'] || 0 : Object.values(v || {}).reduce((a, b) => a + (Number(b) || 0), 0);
    const read = (m, period, back) => get(page, `/${page.id}/insights`, { metric: m, period, since: until - back * 86400, until }).then(r => (r.data?.[0]?.values || []).map(v => ({ day: String(v.end_time || '').slice(0, 10), v: val(m, v.value) })));
    const n = days, d = {}; let roll = [], msg = null, top = [];
    await Promise.all([...Object.keys(M).filter(m => m !== 'page_total_media_view_unique').map(m => read(m, 'day', 2 * n).then(l => { d[m] = l; }, e => errors.push(`${M[m]}: ${e.message}`))),
      read('page_total_media_view_unique', n === 7 ? 'week' : 'days_28', n + 2).then(l => { roll = l.map(x => x.v); }, e => errors.push(`Người xem: ${e.message}`)),
      App.fbAdmin('msg_insights', { pageId: page.id, days: n }).then(r => { msg = r; }, e => errors.push(`Nhắn tin: ${e.message}`)), posts.then(r => { top = r.posts; }, e => errors.push(`Bài viết: ${e.message}`))]);
    const tiles = Object.entries(d).filter(([, l]) => l.length).map(([m, l]) => { const c = Pure.periodChange(l.map(x => x.v), n, m === 'page_follows'); return kpi(M[m], num(c.cur), change(c)); });
    if (roll.length) { const cur = roll.at(-1), prev = roll.length > n ? roll.at(-1 - n) : 0; tiles.splice(1, 0, kpi('Người xem', num(cur), change({ pct: prev ? (cur - prev) / prev * 100 : null }))); }
    if (msg) { const st = Pure.periodChange(msg.started, n), rp = Pure.periodChange(msg.replied, n);
      tiles.push(kpi('Người liên hệ', num(msg.contactsCur), change({ pct: msg.contactsPrev ? (msg.contactsCur - msg.contactsPrev) / msg.contactsPrev * 100 : null })), kpi('Cuộc trò chuyện mới', num(st.cur), change(st)), kpi('Tỷ lệ phản hồi', st.cur ? Math.round(rp.cur / st.cur * 100) + '%' : '—', 'trả lời trong 24 giờ')); }
    const views = (d.page_media_view || []).slice(-n), max = Math.max(1, ...views.map(x => x.v)), score = p => p.views ?? p.likes + p.comments + p.shares;
    const best = top.filter(p => p.at > Date.now() - n * 864e5).sort((a, b) => score(b) - score(a)).slice(0, 5);
    box.replaceChildren(h('div', { className: 'kpis' }, ...tiles),
      views.length ? h('div', { className: 'bars', role: 'img', 'aria-label': `Lượt xem từng ngày, ${n} ngày` }, ...views.map(x => { const b = h('div', { className: 'b', style: `height:${Math.max(2, x.v / max * 100)}%` }); b.dataset.tip = `${x.day.slice(8)}/${x.day.slice(5, 7)}: ${num(x.v)} lượt xem`; return b; })) : '',
      best.length ? h('h4', { className: 'card-title section-gap', textContent: 'Nội dung hàng đầu' }) : '', h('div', { className: 'list' }, ...best.map(p => h('div', { className: 'item', onclick: () => App.postDetail(p) }, p.img ? h('img', { className: 'thumb', src: p.img, alt: '', loading: 'lazy' }) : null,
        h('div', { className: 'body' }, text(p.text || '(bài chỉ có ảnh)'), h('div', { className: 'hint', textContent: `${fmtTime(p.at)} · ${p.views != null ? num(p.views) + ' lượt xem · ' : ''}${num(p.likes)} cảm xúc · ${num(p.comments)} bình luận` }))))),
      ...errors.map(e => h('p', { className: 'hint', textContent: e })));
  }

  const ofPage = (a, page) => String(a.creative?.effective_object_story_id || '').startsWith(page.id + '_') || String(a.creative?.object_story_spec?.page_id || '') === page.id;
  async function plan(box, { page, posts }) {
    const all = await DB.get(VISIT, {}), visits = [...new Set([...(all[page.id] || []), dayKey()])].sort().slice(-60); await DB.set(VISIT, { ...all, [page.id]: visits });
    const no = () => null, [p, a, s, ig, msg] = await Promise.all([posts.then(r => r.posts.map(x => x.at), no),
      // shortcut: 200 quảng cáo mới nhất của tài khoản quảng cáo; nhiều hơn thì tuần cũ có thể thiếu, khi đó lọc theo ngày.
      App.adAccount().then(act => api(`/${act}/ads`, { fields: 'created_time,creative{effective_object_story_id,object_story_spec}', limit: 200 }, 'GET', App.userToken)).then(r => r.data.filter(x => ofPage(x, page)).map(x => gt(x.created_time)), no),
      get(page, `/${page.id}/stories`, { since: Math.floor(Date.now() / 1000) - 36 * 86400, limit: 100 }).then(r => (r.data || []).map(x => gt(x.creation_time || x.created_time)), no),
      get(page, `/${page.id}`, { fields: 'instagram_business_account' }).then(r => !!r.instagram_business_account, no), App.fbAdmin('msg_insights', { pageId: page.id, days: 21 }).catch(no)]);
    const t = new Date(), week = i => Pure.weekPlan(new Date(t.getFullYear(), t.getMonth(), t.getDate() - t.getDay() - 7 * i), { posts: p, ads: a, stories: s, instagram: i ? null : ig, msg, visits }), done = l => l.filter(x => x.ok).length;
    const cur = week(0), ACT = { ad: () => window.open('https://adsmanager.facebook.com/adsmanager/manage/campaigns', '_blank', 'noopener'), post: () => { App.setSelected([page.id]); App.posting.open(); }, story: () => publish(page, 'story'),
      ig: () => window.open(`https://business.facebook.com/latest/settings/instagram_account?asset_id=${page.id}`, '_blank', 'noopener'), reply: () => App.openConversation(page.id, '') };
    box.replaceChildren(h('p', { textContent: `Tuần này xong ${done(cur)}/6 · còn ${7 - t.getDay()} ngày · mục tiêu khoảng 4/6` }), h('progress', { max: 6, value: done(cur), style: 'width:100%', 'aria-label': 'Tiến độ tuần này' }),
      ...cur.map(x => h('div', { className: 'row', style: 'gap:8px;margin-top:8px' }, h('span', { textContent: x.ok ? '✅' : x.ok === false ? '⬜' : '❔', title: x.ok == null ? 'App chưa đọc được từ Facebook' : '' }), h('span', { className: 'grow' }, x.title, x.note ? h('div', { className: 'hint', textContent: x.note }) : null), !x.ok && ACT[x.id] ? btn('Làm ngay', ACT[x.id], 'btn-ghost') : null)),
      h('p', { className: 'hint section-gap', textContent: 'Các tuần trước: ' + [1, 2, 3, 4].map(i => { const d = new Date(t.getFullYear(), t.getMonth(), t.getDate() - t.getDay() - 7 * i); return `tuần ${d.getDate()}/${d.getMonth() + 1}: ${done(week(i))}/6`; }).join(' · ') }));
  }

  async function reviews(box, { page }) {
    const list = (await get(page, `/${page.id}/ratings`, { fields: 'created_time,recommendation_type,review_text,rating,reviewer{name},open_graph_story{id}', limit: 10 })).data || [];
    box.replaceChildren(h('div', { className: 'list' }, ...(list.length ? list.map(r => { const input = h('input', { type: 'text', className: 'grow', placeholder: 'Trả lời đánh giá…', 'aria-label': 'Trả lời đánh giá' }), b = btn('Gửi', null, 'btn-primary');
      b.onclick = working(b, async () => { if (!input.value.trim()) return toast('Nhập nội dung trả lời.'); await api(`/${r.open_graph_story.id}/comments`, { message: input.value.trim() }, 'POST', page.access_token); input.value = ''; toast('Đã trả lời đánh giá.'); });
      return row(h('div', { className: 'top' }, h('b', { textContent: r.reviewer?.name || 'Người dùng' }), h('span', { className: 'tag tone-' + (r.recommendation_type === 'negative' ? 'red' : 'green'), textContent: r.rating ? `${r.rating} ★` : r.recommendation_type === 'negative' ? 'Không đề xuất' : 'Đề xuất' }), h('span', { className: 'time', textContent: fmtTime(r.created_time) })),
        text(r.review_text || '(không có chữ)'), r.open_graph_story?.id ? h('div', { className: 'row', style: 'margin-top:6px' }, input, b) : null); }) : [empty('Chưa có đánh giá.')])));
  }

  async function ads(box, { page }) {
    const act = await App.adAccount(), [r, acc] = await Promise.all([api(`/${act}/ads`, { fields: 'name,effective_status,creative{effective_object_story_id,object_story_spec},insights.date_preset(this_week_sun_today){spend,reach,actions}', limit: 200 }, 'GET', App.userToken), api(`/${act}`, { fields: 'currency' }, 'GET', App.userToken).catch(() => ({}))]);
    const cur = acc.currency || 'VND', cash = v => cur === 'VND' ? money(v) : `${v.toFixed(2)} ${cur}`;
    const list = r.data.filter(a => ofPage(a, page)).map(a => { const i = a.insights?.data?.[0] || {}; return { name: a.name, status: a.effective_status, spend: Number(i.spend) || 0, reach: Number(i.reach) || 0, msgs: Number(i.actions?.find(x => x.action_type === 'onsite_conversion.messaging_conversation_started_7d')?.value) || 0 }; })
      .filter(a => a.spend > 0 || a.status === 'ACTIVE').sort((a, b) => b.spend - a.spend);
    box.replaceChildren(list.length ? h('div', { className: 'scroll' }, h('table', {}, h('thead', {}, h('tr', {}, ...['Quảng cáo', 'Trạng thái', 'Đã tiêu', 'Tiếp cận', 'Tin nhắn'].map((t, i) => h('th', { className: i ? '' : 'left', textContent: t })))),
      h('tbody', {}, ...list.map(a => h('tr', {}, h('td', { className: 'left', textContent: a.name }), h('td', { textContent: a.status === 'ACTIVE' ? 'Đang chạy' : 'Đã dừng' }), h('td', { textContent: cash(a.spend) }), h('td', { textContent: num(a.reach) }), h('td', { textContent: num(a.msgs) })))))) : empty('Tuần này Page chưa chạy quảng cáo nào.'));
  }

  function publish(page, kind) {
    const T = { reel: ['Đăng Reel', 'Video dọc, 3–90 giây', 'video/*'], story: ['Đăng tin (story)', 'Ảnh, hoặc video dọc 3–60 giây', 'image/*,video/*'], video: ['Đăng video dài', 'Giữ app mở tới khi tải xong', 'video/*'] }[kind];
    const file = h('input', { type: 'file', accept: T[2] }), cap = h('textarea', { rows: 4, placeholder: 'Nội dung kèm theo' }), go = btn(`Đăng lên ${page.name}`, null, 'btn-primary');
    go.onclick = working(go, async () => { const f = file.files[0]; if (!f) return toast('Chọn tệp trước.'); go.textContent = 'Đang tải lên…';
      try { await App.publishClip(page, f, kind, cap.value.trim()); dlg.close(); toast('Đã đăng. Facebook có thể xử lý video vài phút mới hiện.', 6000); } finally { go.textContent = `Đăng lên ${page.name}`; } });
    const dlg = App.dialog(T[0], h('label', { className: 'field' }, T[1], file), kind === 'story' ? null : h('label', { className: 'field' }, 'Nội dung', cap), h('div', { className: 'row', style: 'justify-content:flex-end;margin-top:8px' }, go));
  }
  async function clips(box, { page }) {
    const list = h('div', { className: 'list section-gap' }, empty('Đang tải Reels…'));
    box.replaceChildren(h('div', { className: 'row', style: 'gap:6px;flex-wrap:wrap' }, btn('+ Reel', () => publish(page, 'reel')), btn('+ Tin (story)', () => publish(page, 'story')), btn('+ Video dài', () => publish(page, 'video'))), list);
    const base = 'id,description,created_time,updated_time,permalink_url';
    await guard(list, async () => { const reels = (await fallback(page, `/${page.id}/video_reels`, base + ',video_insights.metric(blue_reels_play_count,post_impressions_unique)', base)).data || [];
      list.replaceChildren(...(reels.length ? reels.map(r => { const plays = metric(r.video_insights, 'blue_reels_play_count'), seen = metric(r.video_insights, 'post_impressions_unique');
        return row(text(r.description || '(Reel không có chữ)'), h('div', { className: 'hint' }, [fmtTime(gt(r.created_time || r.updated_time)), plays != null ? `${num(plays)} lượt phát` : '', seen != null ? `${num(seen)} người xem` : ''].filter(Boolean).join(' · ') + ' ', App.metaLink(fb(r.permalink_url) || `https://www.facebook.com/reel/${r.id}`, 'Xem ↗'))); }) : [empty('Chưa có Reel.')])); });
  }

  async function lives(box, { page }) {
    const base = 'id,title,description,status,live_views,creation_time,broadcast_start_time,planned_start_time,permalink_url,comments.limit(0).summary(true)', ST = { LIVE: '🔴 Đang phát', VOD: 'Đã phát', SCHEDULED_UNPUBLISHED: 'Đã hẹn', SCHEDULED_LIVE: 'Đã hẹn', UNPUBLISHED: 'Chưa phát', PROCESSING: 'Đang xử lý' };
    const list = (await fallback(page, `/${page.id}/live_videos`, base + ',video{video_insights.metric(total_video_views)}', base)).data || [];
    const comments = v => { const b = h('div', { className: 'list' }, empty('Đang tải bình luận…')); App.dialog('Bình luận Live', b);
      guard(b, async () => { const cs = (await get(page, `/${v.id}/comments`, { fields: 'from{name},message,created_time', order: 'reverse_chronological', limit: 50 })).data || []; b.replaceChildren(...(cs.length ? cs.map(c => row(h('div', { className: 'top' }, h('b', { textContent: c.from?.name || 'Người dùng' }), h('span', { className: 'time', textContent: fmtTime(gt(c.created_time)) })), text(c.message || ''))) : [empty('Chưa có bình luận.')])); }); };
    box.replaceChildren(h('div', { className: 'list' }, ...(list.length ? list.map(v => { const views = metric(v.video?.video_insights, 'total_video_views');
      return row(h('div', { className: 'top' }, h('b', { dataset: { noI18n: '' }, textContent: v.title || v.description || 'Video trực tiếp' }), h('span', { className: 'tag', textContent: ST[v.status] || v.status })),
        h('div', { className: 'hint', textContent: [fmtTime(gt(v.broadcast_start_time || v.planned_start_time || v.creation_time)), v.status === 'LIVE' ? `${num(v.live_views || 0)} đang xem` : '', views != null ? `${num(views)} lượt xem` : '', `${num(v.comments?.summary?.total_count || 0)} bình luận`].filter(Boolean).join(' · ') }),
        h('div', { className: 'row', style: 'gap:6px;margin-top:4px' }, App.metaLink(fb(v.permalink_url) || `https://www.facebook.com/${v.id}`, 'Xem ↗'), btn('Bình luận', () => comments(v), 'btn-ghost'))); }) : [empty('Page chưa phát trực tiếp.')])));
  }

  async function tagged(box, { page }) {
    const list = (await get(page, `/${page.id}/tagged`, { fields: 'id,message,from{name},created_time,permalink_url', limit: 10 })).data || [];
    box.replaceChildren(h('div', { className: 'list' }, ...(list.length ? list.map(t => row(h('div', { className: 'top' }, h('b', { textContent: t.from?.name || 'Người dùng' }), h('span', { className: 'time', textContent: fmtTime(t.created_time) })), text(t.message || '(không có chữ)'), App.metaLink(fb(t.permalink_url) || `https://www.facebook.com/${t.id}`, 'Xem ↗'))) : [empty('Chưa có ai nhắc tới Page.')])));
  }
})();
