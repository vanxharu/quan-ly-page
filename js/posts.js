/* Đăng bài › Bài đã đăng: bài của các Page đang chọn kèm lượt xem, tương tác; sửa, xoá, xem số liệu chi tiết, lên đơn Baostar.
 * Quản lý › Tài sản của tôi: Page của bạn, đơn mua cho Page / bài của mình, tự lên đơn cho bài mới. */
(() => {
  const loaded = {}, S = { posts: [], errors: [], next: new Map(), picked: new Set(), q: '', sort: 'new', filter: 'all' };
  const BASE = 'id,message,full_picture,permalink_url,created_time', COUNT = BASE + ',shares,reactions.summary(true).limit(0),comments.summary(true).limit(0)';
  const FULL = COUNT + ',insights.metric(post_media_view,post_total_media_view_unique)';
  const shape = page => p => { const ins = Object.fromEntries((p.insights?.data || []).map(x => [x.name, x.values?.[0]?.value]));
    return { id: p.id, page, at: Date.parse(p.created_time), text: p.message || '', img: p.full_picture || '', link: p.permalink_url || App.metaPostUrl(p.id), views: ins.post_media_view ?? null, reach: ins.post_total_media_view_unique ?? null,
      likes: p.reactions?.summary?.total_count ?? 0, comments: p.comments?.summary?.total_count ?? 0, shares: p.shares?.count || 0 }; };
  // Page không cho đọc số liệu (thiếu quyền read_insights) thì vẫn phải hiện bài.
  App.pagePosts = async (page, { limit = 25, since, after } = {}) => {
    let err; for (const fields of [FULL, COUNT, BASE]) try {
      const r = await api(`/${page.id}/published_posts`, { fields, limit, ...(since ? { since } : {}), ...(after ? { after } : {}) }, 'GET', page.access_token);
      return { posts: (r.data || []).map(shape(page)), after: r.paging?.next ? r.paging.cursors?.after || '' : '' };
    } catch (e) { err = e; if (e.rateLimited) break; }
    throw err;
  };
  // Lọc bài (như app Android): 'unordered' chỉ bài chưa lên đơn, 'low' ít tương tác trước (cùng thì bài mới trước), còn lại giữ nguyên.
  App.filterPosts = (list, f, ordered) => { const eng = p => p.likes + p.comments + p.shares;
    return f === 'unordered' ? list.filter(p => !ordered(p)) : f === 'low' ? [...list].sort((a, b) => eng(a) - eng(b) || b.at - a.at) : list; };
  // Số đơn tài sản (trừ đơn huỷ) theo link đã chuẩn hoá: bài nhận ra theo link dựng từ mã bài hoặc permalink.
  const ownCounts = async () => { const V = App.services, m = new Map(); if (!V) return m;
    for (const o of await DB.get('shopOrdersV1', []).catch(() => [])) if (V.isOwn(o) && o.status !== 'cancelled' && o.link) { const k = V.linkKey(o.link); m.set(k, (m.get(k) || 0) + 1); }
    return m; };
  const orderedN = p => { const V = App.services; return V && S.own ? Math.max(S.own.get(V.linkKey(V.postLink(p.id))) || 0, S.own.get(V.linkKey(p.link)) || 0) : 0; };
  const nums = p => [p.views != null ? `👁 ${num(p.views)}` : '', p.reach != null ? `👤 ${num(p.reach)}` : '', `👍 ${num(p.likes)}`, `💬 ${num(p.comments)}`, `↗ ${num(p.shares)}`].filter(Boolean).join('  ');

  App.dialog = (title, ...body) => { const dlg = h('dialog', { className: 'svc-dialog', onclose: () => dlg.remove() }, h('div', { className: 'card-head' }, h('h3', { className: 'card-title', textContent: title }),
    h('button', { type: 'button', className: 'icon-btn', 'aria-label': 'Đóng', textContent: '×', onclick: () => dlg.close() })), ...body); document.body.append(dlg); dlg.showModal(); return dlg; };
  App.postDetail = p => {
    const box = h('div', {}, empty('Đang đọc số liệu…'));
    App.dialog('Số liệu chi tiết', h('p', { className: 'muted', dataset: { noI18n: '' }, textContent: p.text.slice(0, 160) || '(bài chỉ có ảnh)' }), h('p', { textContent: nums(p) }), box);
    guard(box, async () => {
      const val = m => api(`/${p.id}/insights`, { metric: m }, 'GET', p.page.access_token).then(r => r.data?.[0]?.values?.[0]?.value || {});
      const [clicks, rx] = await Promise.allSettled([val('post_clicks_by_type'), val('post_reactions_by_type_total')]);
      if (clicks.status === 'rejected' && rx.status === 'rejected') throw clicks.reason;
      const CL = { 'link clicks': 'Bấm liên kết', 'photo view': 'Xem ảnh', 'video play': 'Phát video', 'other clicks': 'Bấm chỗ khác' }, RX = { like: '👍 Thích', love: '❤️ Yêu thích', care: '🥰 Thương thương', haha: '😆 Haha', wow: '😮 Wow', sorry: '😢 Buồn', anger: '😡 Phẫn nộ' };
      const part = (title, r, names) => [h('h4', { className: 'card-title section-gap', textContent: title }), ...(r.status === 'rejected' ? [h('p', { className: 'hint', textContent: r.reason.message })]
        : Object.keys(r.value).length ? Object.entries(r.value).map(([k, v]) => h('div', { className: 'row' }, h('span', { className: 'grow', textContent: names[k] || k }), h('b', { textContent: num(v) }))) : [h('p', { className: 'hint', textContent: 'Chưa có.' })])];
      box.replaceChildren(...part('Lượt bấm', clicks, CL), ...part('Cảm xúc', rx, RX));
    });
  };
  const edit = (p, done) => {
    const ta = h('textarea', { rows: 8, value: p.text });
    const save = h('button', { type: 'button', className: 'btn btn-primary', textContent: 'Lưu', onclick: async () => {
      if (!ta.value.trim()) return toast('Nội dung không được để trống.'); save.disabled = true;
      try { await api(`/${p.id}`, { message: ta.value.trim() }, 'POST', p.page.access_token); p.text = ta.value.trim(); dlg.close(); toast('Đã sửa bài trên Facebook.'); done(); }
      catch (e) { toast('Chưa sửa được: ' + e.message, 7000); save.disabled = false; } } });
    const dlg = App.dialog('Sửa nội dung bài', ta, h('div', { className: 'row', style: 'justify-content:flex-end;margin-top:8px' }, save));
  };

  App.tab('posts', {
    mount(el) {
      el.append(h('div', { className: 'card' },
        h('div', { className: 'card-head' }, h('h3', { className: 'card-title', id: 'psTitle', textContent: 'Bài đã đăng' }),
          h('span', { className: 'row', style: 'gap:8px' }, h('button', { className: 'btn btn-danger', id: 'psDel', hidden: true, onclick: () => this.remove(S.posts.filter(p => S.picked.has(p.id))) }), h('button', { className: 'btn btn-primary', id: 'psOrder', hidden: true, onclick: () => this.order() }),
            h('button', { className: 'btn btn-soft', onclick: () => this.refresh() }, icon('i-sync'), 'Tải lại'))),
        h('div', { className: 'toolbar' }, h('input', { type: 'search', className: 'grow', placeholder: 'Tìm trong nội dung bài…', 'aria-label': 'Tìm bài', oninput: e => { S.q = e.target.value; this.draw(); } }),
          h('select', { style: 'width:auto', 'aria-label': 'Sắp xếp', onchange: e => { S.sort = e.target.value; this.draw(); } }, ...[['new', 'Mới nhất'], ['views', 'Nhiều lượt xem'], ['likes', 'Nhiều cảm xúc'], ['comments', 'Nhiều bình luận']].map(([v, t]) => h('option', { value: v, textContent: t }))),
          h('select', { style: 'width:auto', 'aria-label': 'Lọc bài', onchange: e => { S.filter = e.target.value; this.draw(); } }, ...[['all', 'Tất cả bài'], ['unordered', 'Chưa lên đơn'], ['low', 'Ít tương tác']].map(([v, t]) => h('option', { value: v, textContent: t })))),
        h('div', { id: 'psErr' }), h('div', { className: 'list', id: 'psList', style: 'max-height:none' }), h('button', { type: 'button', className: 'btn btn-ghost', id: 'psMore', hidden: true, textContent: 'Tải thêm bài cũ hơn', onclick: e => this.more(e.target) })));
    },
    async refresh(panel) {
      S.own = await ownCounts();
      const done = App.reuseLoad(panel, loaded); if (!done) return this.draw();
      const key = App.selected().map(p => p.id).join(); this.key = key; S.posts = []; S.errors = []; S.picked.clear(); S.next = new Map(App.selected().map(p => [p, '']));
      $('psList').replaceChildren(empty('Đang tải bài…')); await this.load(key); if (this.key === key && !S.errors.length) done();
    },
    async load(key) {
      const todo = [...S.next]; S.next = new Map(); S.errors = [];
      await pool(todo, 5, async ([page, after]) => { try { const r = await App.pagePosts(page, { after }); if (this.key !== key) return; const have = new Set(S.posts.map(p => p.id)); S.posts.push(...r.posts.filter(p => !have.has(p.id))); if (r.after) S.next.set(page, r.after); } catch (e) { if (this.key === key) { S.errors.push(`${page.name}: ${e.message}`); S.next.set(page, after); } } }); // Page lỗi: giữ chỗ đọc dở, bấm Tải thêm là đọc lại
      if (this.key === key) this.draw();
    },
    async more(btn) { btn.disabled = true; await this.load(this.key); btn.disabled = false; },
    async remove(posts) {
      if (!posts.length || !confirm(`Xoá ${posts.length} bài trên Facebook? Không khôi phục được.`)) return;
      const failed = [], gone = new Set();
      const task = App.task?.('delete', `🗑 Xoá ${posts.length} bài`, posts.length);
      await pool(posts, 3, p => api(`/${p.id}`, {}, 'DELETE', p.page.access_token).then(() => { gone.add(p.id); task?.step('ok'); }, e => { failed.push(`${p.page.name}: ${e.message}`); task?.step('fail', failed.at(-1)); }));
      task?.end(failed[0]);
      S.posts = S.posts.filter(p => !gone.has(p.id)); gone.forEach(id => S.picked.delete(id)); this.draw();
      toast(`Đã xoá ${gone.size}/${posts.length} bài.${failed.length ? ' Lỗi: ' + failed.slice(0, 3).join('; ') : ''}`, 6000);
    },
    order(posts = S.posts.filter(p => S.picked.has(p.id))) {
      const pages = new Set(posts.map(p => p.page)); if (pages.size > 1) return toast('Mỗi lần lên đơn chọn bài của 1 Page.', 5000); // đơn ghi theo Page
      App.services.ownOrder(posts[0].page, posts.map(p => App.services.postLink(p.id)));
    },
    draw() {
      const q = norm(S.q), found = S.posts.filter(p => !q || norm(p.text).includes(q)), n = S.picked.size;
      const list = App.filterPosts(found.sort((a, b) => (S.sort === 'new' ? 0 : (b[S.sort] ?? -1) - (a[S.sort] ?? -1)) || b.at - a.at), S.filter, orderedN);
      const badge = p => [Date.now() - p.at < 864e5 ? 'Mới' : '', orderedN(p) ? `Đã lên đơn ${orderedN(p)} lần` : 'Chưa lên đơn'].filter(Boolean).join(' · ');
      $('psTitle').textContent = `Bài đã đăng (${list.length})`; $('psDel').hidden = $('psOrder').hidden = !n; $('psDel').textContent = `Xoá ${n} bài`; $('psOrder').textContent = `🚀 Lên đơn ${n} bài`; $('psMore').hidden = !S.next.size;
      $('psErr').replaceChildren(...S.errors.map(e => h('div', { className: 'status err', textContent: e })));
      const act = (t, fn, cls = 'btn-ghost') => h('button', { type: 'button', className: 'btn btn-sm ' + cls, textContent: t, onclick: fn });
      $('psList').replaceChildren(...(list.length ? list.map(p => h('div', { className: 'item', style: 'cursor:default' },
        h('input', { type: 'checkbox', checked: S.picked.has(p.id), 'aria-label': 'Chọn bài', onchange: e => { e.target.checked ? S.picked.add(p.id) : S.picked.delete(p.id); this.draw(); } }),
        p.img ? h('img', { className: 'thumb', src: p.img, alt: '', loading: 'lazy' }) : null,
        h('div', { className: 'body' }, h('div', { className: 'top' }, App.pageTag(p.page), h('span', { className: 'time', textContent: fmtTime(p.at) })),
          h('div', { className: 'snippet', style: 'margin-top:3px', dataset: { noI18n: '' }, textContent: p.text || '(bài chỉ có ảnh)' }), h('div', { className: 'hint', style: 'margin-top:4px', textContent: `${nums(p)}  ·  ${badge(p)}` }),
          h('div', { className: 'row', style: 'gap:4px;margin-top:6px' }, App.metaLink(p.link, 'Xem ↗'), act('Số liệu', () => App.postDetail(p)), act('Sửa', () => edit(p, () => this.draw())), act('🚀 Lên đơn', () => this.order([p]), 'btn-soft'), act('Xoá', () => this.remove([p]), 'btn-danger')))))
        : [empty(S.posts.length ? 'Không có bài khớp.' : 'Chưa có bài.')]));
    }
  });

  // ── Tài sản của tôi ──
  App.tab('assets', {
    mount(el) { el.append(h('div', { className: 'card-head' }, h('h3', { className: 'card-title', textContent: 'Tài sản của tôi' }), h('button', { className: 'btn btn-soft', onclick: async e => { const b = e.currentTarget; b.disabled = true; try { await App.services.refreshStatus(); } catch (x) { toast(x.message, 5000); } b.disabled = false; this.refresh(); } }, icon('i-sync'), 'Cập nhật đơn')),
      h('p', { className: 'hint', textContent: 'Mua like, follow, view… cho Page và bài của chính bạn. Chỉ tính tiền gốc, không cộng vào doanh thu.' }), h('div', { className: 'kpis', id: 'asKpis' }), h('div', { id: 'asPages' }), h('div', { className: 'card section-gap', id: 'asOrders' })); },
    async refresh() {
      const V = App.services, orders = (await DB.get('shopOrdersV1', [])).filter(V.isOwn).sort((a, b) => b.at - a.at), cfg = await DB.get(V.AUTO_OWN, {}), m = new Date(); m.setDate(1); m.setHours(0, 0, 0, 0);
      const waits = (await V.quotes()).filter(V.isOwn), run = o => ['new', 'shipping'].includes(o.status), mine = o => o.at >= m && !['cancelled', 'returned'].includes(o.status), cost = l => l.reduce((t, o) => t + V.orderCost(o), 0);
      $('asKpis').replaceChildren(...[['Tiền gốc tháng này', money(cost(orders.filter(mine)))], ['Đơn đang chạy', num(orders.filter(run).length)], ['Đơn tháng này', num(orders.filter(mine).length)], ['Chờ lên đơn', num(waits.length)]].map(([l, v]) =>
        h('div', { className: 'kpi' }, h('div', { className: 'label', textContent: l }), h('div', { className: 'value', textContent: v }))));
      const save = async (id, patch) => { const c = await DB.get(V.AUTO_OWN, {}); await DB.set(V.AUTO_OWN, { ...c, [id]: { on: false, serviceId: '', name: '', qty: 100, ...c[id], ...patch } }); this.refresh(); };
      const pick = async (p, c) => { let list; try { list = await V.list(); } catch (e) { return toast(e.message, 6000); } const v = await V.pickServer(list, c.serviceId), x = list.find(y => y.id === v); if (x) save(p.id, { serviceId: v, name: x.name, qty: Math.max(x.min, c.qty || 0) }); };
      $('asPages').replaceChildren(...App.selected().map(p => { const c = cfg[p.id] || {}, os = orders.filter(o => String(o.pageKey) === String(p.id));
        return h('div', { className: 'card', style: 'margin-bottom:8px' }, h('div', { className: 'row', style: 'gap:8px;flex-wrap:wrap' }, App.avatar(p.name, App.pageAvatarUrl(p), 30), h('strong', { className: 'grow', textContent: p.name }),
            h('span', { className: 'hint', textContent: `${os.filter(run).length} đơn đang chạy · tháng này ${money(cost(os.filter(mine)))}` }),
            h('button', { className: 'btn btn-ghost btn-sm', textContent: 'Chi tiết Page', onclick: () => App.openPageHub(p.id) }), h('button', { className: 'btn btn-primary btn-sm', textContent: '🚀 Lên đơn cho Page', onclick: () => V.ownOrder(p, [`https://www.facebook.com/${p.id}`]) })),
          h('div', { className: 'row', style: 'gap:8px;flex-wrap:wrap;margin-top:8px' }, h('label', { className: 'row', style: 'gap:6px' }, h('input', { type: 'checkbox', checked: !!c.on, onchange: e => { if (e.target.checked && !c.serviceId) { e.target.checked = false; return toast('Chọn máy chủ trước rồi bật.'); }
              if (e.target.checked && !confirm(`Mỗi bài đăng / hẹn từ app này lên ${p.name} sẽ tự lên đơn và trừ tiền Baostar. Bật?`)) { e.target.checked = false; return; } save(p.id, { on: e.target.checked }); } }), 'Tự lên đơn cho bài mới'),
            h('button', { className: 'btn btn-soft btn-sm', textContent: c.serviceId ? `MC ${c.serviceId} · ${c.name}`.slice(0, 60) : 'Chọn máy chủ…', onclick: () => pick(p, c) }), h('input', { type: 'number', min: 1, value: c.qty || 100, style: 'width:100px', 'aria-label': 'Số lượng mỗi bài', onchange: e => save(p.id, { qty: Math.max(1, Math.round(Number(e.target.value) || 0)) }) }), h('span', { className: 'hint', textContent: 'mỗi bài' }))); }));
      $('asOrders').replaceChildren(h('h3', { className: 'card-title', textContent: 'Đơn của tôi' }), waits.length ? h('div', { className: 'status pending', style: 'cursor:pointer', textContent: `${waits.length} đơn chờ lên hoặc bị lỗi: xem ở Dịch vụ › Báo giá`, onclick: () => App.show('services') }) : null,
        h('div', { className: 'list' }, ...(orders.length ? orders.slice(0, 100).map(o => h('div', { className: 'item', style: 'cursor:default' }, h('div', { className: 'body' }, h('b', { textContent: `#${o.providerOrderId || '—'} · ${o.displayName || o.serviceName || ''} · ${num(o.qty ?? o.items?.[0]?.qty)}` }),
          h('div', { className: 'hint' }, `${fmtTime(o.at)} · ${App.pageById(o.pageKey)?.name || o.pageName || ''} · ${money(V.orderCost(o))} · `, o.link && /^https?:\/\//i.test(o.link) ? h('a', { href: o.link, target: '_blank', rel: 'noopener', textContent: 'mở link' }) : '')), h('span', { className: 'status ' + (o.status === 'done' ? 'ok' : o.status === 'cancelled' ? 'err' : 'pending'), textContent: V.statusVi(o.svcStatus) }))) : [empty('Chưa có đơn nào cho tài sản của bạn.')])));
    }
  });
})();
