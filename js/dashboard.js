/* Tổng quan (giống Bảng điều khiển của page-hub.js): mỗi Page một thẻ — người theo dõi, hội thoại chưa đọc, bài hẹn trên FB,
 * bài gần nhất (cảnh báo quá 3 ngày), bài trong hàng chờ/lỗi; tổng cộng và cảnh báo ở trên. Bấm thẻ để mở Hộp thư của Page. */
(() => {
  let cache = null, at = 0, cacheKey = '', weekly = null;
  App.tab('dashboard', {
    mount(el) {
      el.append(h('div', { className: 'card-head' }, h('h3', { className: 'card-title', id: 'dbTitle', textContent: 'Tổng quan các Page đang chọn' }),
        h('button', { className: 'btn btn-soft', onclick: () => { cache = weekly = null; this.refresh(); } }, icon('i-sync'), 'Cập nhật')),
        h('div', { className: 'kpis', id: 'dbKpis' }), h('div', { id: 'dbAlerts' }), h('div', { id: 'dbWeek' }), h('div', { className: 'pcards section-gap', id: 'dbCards' }));
    },
    async refresh() {
      const sel = App.selected(), selKey = sel.map(p => p.id).join();
      if (!cache || cacheKey !== selKey || Date.now() - at > 5 * 60e3) {
        cacheKey = selKey; cache = null;
        $('dbCards').replaceChildren(empty(`Đang đọc số liệu của ${sel.length} Page…`));
        const held = await App.serverPosts({ fresh: true }).catch(() => []); // bài máy chủ bot giữ lịch (hẹn từ điện thoại)
        const loaded = await pool(sel, 5, async p => {
          const t = p.access_token, r = { page: p };
          const [info, convs, sched, last] = await Promise.all([
            api(`/${p.id}`, { fields: 'followers_count,fan_count' }, 'GET', t).catch(e => ({ error: e.message })),
            // Dùng chung bản lưu hội thoại với Hộp thư, không gọi Facebook lần nữa nếu vừa tải.
            App.inbox.convsFor(p, { maxAge: 5 * 60e3 }).then(data => ({ data }), e => ({ data: e.cache || [] })),
            api(`/${p.id}/scheduled_posts`, { fields: 'id', limit: 100 }, 'GET', t).catch(() => ({ data: [] })),
            api(`/${p.id}/posts`, { fields: 'created_time', limit: 1 }, 'GET', t).catch(() => ({ data: [] }))]);
          r.error = info.error; r.followers = info.followers_count ?? info.fan_count ?? 0;
          r.unread = (convs.data || []).filter(c => c.unread_count).length;
          const own = (sched.data || []).map(x => x.id), srv = held.filter(x => x.page.id === p.id && !own.includes(x.id));
          r.scheduled = own.length + srv.filter(x => !x.failed).length; r.schedErrors = srv.filter(x => x.failed).length;
          r.lastPost = last.data?.[0] ? new Date(last.data[0].created_time).getTime() : 0;
          return r;
        });
        if (cacheKey !== selKey) return; // đã đổi Page trong lúc đọc: lần tải sau lo phần hiển thị
        cache = loaded; at = Date.now();
      }
      const list = cache; // bấm Cập nhật lần nữa trong lúc chờ sẽ xoá cache
      const queue = await DB.get('fbScheduleQueueV1', []);
      const appts = (await DB.get('inboxApptsV1', [])).filter(a => !a.done);
      const rows = list.map(r => {
        const q = queue.filter(i => App.planner.pageOf(i)?.id === r.page.id);
        return { ...r, drafts: q.filter(i => ['draft', 'approved'].includes(i.status)).length, errors: q.filter(i => ['error', 'missed'].includes(i.status)).length,
          appts: appts.filter(a => a.pageId === r.page.id).length, stale: !r.lastPost || Date.now() - r.lastPost > 3 * 864e5 };
      });
      const sum = k => rows.reduce((s, r) => s + (r[k] || 0), 0);
      this.week().catch(e => $('dbWeek').replaceChildren(h('p', { className: 'hint', textContent: 'Tin nhắn 7 ngày: ' + e.message })));
      $('dbTitle').textContent = `Tổng quan ${rows.length} Page · cập nhật ${new Date(at).toLocaleTimeString('vi-VN', { hour: '2-digit', minute: '2-digit' })}`;
      $('dbKpis').replaceChildren(...[['Người theo dõi', num(sum('followers'))], ['Hội thoại chưa đọc', num(sum('unread'))], ['Bài đang hẹn giờ', num(sum('scheduled'))],
        ['Bài trong Lịch đăng', num(sum('drafts'))], ['Nhắc hẹn chưa xong', num(sum('appts'))]].map(([l, v]) => h('div', { className: 'kpi' }, h('div', { className: 'label', textContent: l }), h('div', { className: 'value', textContent: v }))));
      const alerts = [
        ...rows.filter(r => r.unread).map(r => ['pending', `💬 ${r.page.name}: ${r.unread} hội thoại chưa đọc`, () => App.openConversation(r.page.id, '')]),
        ...rows.filter(r => r.schedErrors).map(r => ['err', `⚠ ${r.page.name}: ${r.schedErrors} bài hẹn máy chủ đăng lỗi`, () => App.show('scheduled')]),
        ...rows.filter(r => r.errors).map(r => ['err', `⚠ ${r.page.name}: ${r.errors} bài lỗi/lỡ giờ trong Lịch đăng`, () => App.show('planner')]),
        ...rows.filter(r => r.stale && !r.error).map(r => ['pending', `🕒 ${r.page.name}: ${r.lastPost ? 'đã ' + Math.floor((Date.now() - r.lastPost) / 864e5) + ' ngày chưa đăng' : 'chưa có bài'}`, () => { App.setSelected([r.page.id]); App.posting.open(); }])];
      $('dbAlerts').replaceChildren(...alerts.slice(0, 12).map(([cls, t, fn]) => h('div', { className: 'status ' + cls, style: 'margin-bottom:4px;cursor:pointer', textContent: t, onclick: fn })));
      $('dbCards').replaceChildren(...rows.sort((a, b) => b.unread - a.unread || b.followers - a.followers).map(r => h('div', { className: 'pcard', onclick: () => App.openConversation(r.page.id, '') },
        h('div', { className: 'n', title: r.page.name, style: 'display:flex;gap:8px;align-items:center' }, App.avatar(r.page.name, App.pageAvatarUrl(r.page), 26), h('span', { style: 'overflow:hidden;text-overflow:ellipsis', textContent: r.page.name })),
        r.error ? h('div', { className: 'status err', textContent: r.error }) : h('div', { className: 'm' },
          h('span', {}, 'Theo dõi ', h('b', { textContent: num(r.followers) })), h('span', {}, 'Chưa đọc ', h('b', { textContent: r.unread })),
          h('span', {}, 'Hẹn FB ', h('b', { textContent: r.scheduled })), h('span', {}, 'Hàng chờ ', h('b', { textContent: r.drafts })),
          h('span', { style: 'grid-column:1/-1' + (r.stale ? ';color:var(--err-text)' : '') }, 'Bài gần nhất: ', h('b', { textContent: r.lastPost ? fmtShort(r.lastPost) : 'chưa có' }))))));
    },
    // Tin nhắn 7 ngày + so sánh các Page (máy chủ bot ghi lại mọi tin của Page đã kết nối).
    async week() {
      if (!weekly || Date.now() - weekly.at > 5 * 60e3) { const [st, cm] = await Promise.all([App.fbAdmin('stats', { days: 7 }), App.fbAdmin('comments', { days: 1 }).catch(() => null)]); weekly = { at: Date.now(), st, cm }; }
      const { st, cm } = weekly, rows = App.selected().map(page => ({ page, s: st.pages[page.id], c: cm?.comments.filter(x => String(x.page_id) === String(page.id)).length })).filter(r => r.s || r.c);
      if (!rows.length) return $('dbWeek').replaceChildren();
      const days = st.days.map((_, i) => rows.reduce((t, r) => t + (r.s?.daily.inbound[i] || 0), 0)), max = Math.max(1, ...days), day = d => d.slice(8) + '/' + d.slice(5, 7);
      $('dbWeek').replaceChildren(h('div', { className: 'card section-gap' }, h('h3', { className: 'card-title', textContent: `Khách nhắn 7 ngày: ${num(days.reduce((a, b) => a + b, 0))} tin${cm ? ` · ${num(rows.reduce((t, r) => t + r.c, 0))} bình luận trong 24 giờ` : ''}` }),
        h('div', { className: 'bars', role: 'img', 'aria-label': st.days.map((d, i) => `${day(d)}: ${days[i]}`).join(', ') }, ...st.days.map((d, i) => { const b = h('div', { className: 'b', style: `height:${Math.max(2, days[i] / max * 100)}%` }); b.dataset.tip = `${day(d)}: ${num(days[i])} tin`; return b; })),
        h('div', { className: 'row hint', style: 'gap:3px;flex-wrap:nowrap' }, ...st.days.map(d => h('span', { style: 'flex:1;text-align:center', textContent: day(d) }))),
        h('div', { className: 'scroll section-gap' }, h('table', {}, h('thead', {}, h('tr', {}, ...['Page', 'Tin khách', 'Page trả lời', 'Số khách', ...(cm ? ['Bình luận 24 giờ'] : [])].map((t, i) => h('th', { className: i ? '' : 'left', textContent: t })))),
          h('tbody', {}, ...rows.sort((a, b) => (b.s?.inbound || 0) - (a.s?.inbound || 0)).map(r => h('tr', {}, h('td', { className: 'left' }, App.pageTag(r.page)), ...[r.s?.inbound, r.s?.outbound, r.s?.customers, ...(cm ? [r.c] : [])].map(v => h('td', { textContent: num(v || 0) })))))))));
    }
  });
})();
