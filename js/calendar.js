/* Lịch nội dung (giống Công cụ lập kế hoạch của page-hub.js): lịch tháng gộp bài đã đăng, bài hẹn trên Facebook và hàng chờ của
 * Lịch đăng. Kéo bài hàng chờ (màu vàng) sang ngày khác để đổi ngày, giữ giờ; phải sau hiện tại ≥ 35 phút. */
(() => {
  let month = new Date(); month.setDate(1); month.setHours(0, 0, 0, 0);
  const fbCache = new Map();
  // Gộp vào tab "Lịch nội dung" (posting.js) làm kiểu xem Tháng; vẫn đọc bài đã đăng, bài hẹn trên FB và hàng chờ.
  App.monthCalendar = {
    reload() { fbCache.clear(); return this.refresh(); },
    mount(el) {
      el.append(h('div', { className: 'sc-month' },
        h('div', { className: 'toolbar' },
          h('button', { className: 'btn btn-ghost', textContent: '‹', 'aria-label': 'Tháng trước', onclick: () => { month.setMonth(month.getMonth() - 1); this.refresh(); } }),
          h('strong', { id: 'caMonth', style: 'min-width:130px;text-align:center' }),
          h('button', { className: 'btn btn-ghost', textContent: '›', 'aria-label': 'Tháng sau', onclick: () => { month.setMonth(month.getMonth() + 1); this.refresh(); } }),
          h('span', { className: 'hint' }, h('span', { className: 'ev posted', style: 'display:inline' }, 'đã đăng'), ' ', h('span', { className: 'ev fb', style: 'display:inline' }, 'hẹn trên FB'), ' ',
            h('span', { className: 'ev queue', style: 'display:inline' }, 'hàng chờ'))),
        h('div', { className: 'log', id: 'caLog' }),
        h('div', { className: 'cal', id: 'caGrid' })));
    },
    async refresh() {
      if (!$('caGrid')) return;
      const y = month.getFullYear(), m = month.getMonth();
      $('caMonth').textContent = `Tháng ${m + 1}/${y}`;
      const start = new Date(y, m, 1 - ((new Date(y, m, 1).getDay() + 6) % 7)); // bắt đầu từ thứ Hai
      const days = Array.from({ length: 42 }, (_, i) => new Date(start.getFullYear(), start.getMonth(), start.getDate() + i));
      const from = days[0].getTime(), to = days[41].getTime() + 864e5;
      const pages = App.selected(), one = pages.length === 1;
      const key = `${pages.map(p => p.id).join()}|${from}`;
      if (!fbCache.has(key)) {
        $('caLog').replaceChildren(h('div', { className: 'status pending', textContent: `Đang đọc bài của ${pages.length} Page…` }));
        const errors = [];
        const lists = await pool(pages, 5, async p => {
          const [posts, sched] = await Promise.all([
            to > Date.now() - 864e5 * 400 && from < Date.now() ? apiPaged(`/${p.id}/posts`, { fields: 'id,message,created_time,permalink_url,full_picture', since: Math.floor(from / 1000), until: Math.floor(Math.min(to, Date.now()) / 1000), limit: 100 }, p.access_token, 2).catch(e => { errors.push(`${p.name}: ${e.message}`); return []; }) : [],
            to > Date.now() ? apiPaged(`/${p.id}/scheduled_posts`, { fields: 'id,message,scheduled_publish_time,full_picture', limit: 100 }, p.access_token).catch(e => { errors.push(`${p.name}: ${e.message}`); return []; }) : []]);
          return [...posts.map(x => ({ type: 'posted', at: new Date(x.created_time).getTime(), text: x.message, page: p, link: x.permalink_url, img: x.full_picture || '' })),
            ...sched.map(x => ({ type: 'fb', at: x.scheduled_publish_time * 1000, text: x.message, page: p, fbId: x.id, img: x.full_picture || '' }))];
        });
        const known = new Set(lists.flat().map(x => x.fbId));
        const srv = to > Date.now() ? (await App.serverPosts().catch(e => { errors.push('Lịch trên máy chủ: ' + e.message); return []; })).filter(p => App.isSelected(p.page.id) && !known.has(p.id)) : [];
        fbCache.set(key, [...lists.flat(), ...srv.map(x => ({ type: x.failed ? 'error' : 'fb', at: x.scheduled_publish_time * 1000, text: x.message, page: x.page, fbId: x.id, img: x.full_picture || '' }))]);
        if (month.getFullYear() !== y || month.getMonth() !== m || !$('caGrid')) return; // đã bấm sang tháng khác trong lúc tải
        $('caLog').replaceChildren(...errors.map(e => h('div', { className: 'status err', textContent: e })));
      }
      const queue = (await DB.get('fbScheduleQueueV1', [])).filter(i => i.at && !['scheduled', 'posted'].includes(i.status) && App.isSelected(App.planner.pageOf(i)?.id))
        .map(i => ({ type: ['error', 'missed'].includes(i.status) ? 'error' : 'queue', at: i.at, text: i.text, page: App.planner.pageOf(i), id: i.id, img: /^data:video/.test(i.imageData || '') ? '' : i.imageData || '', busy: i.status === 'scheduling' }));
      if (month.getFullYear() !== y || month.getMonth() !== m) return;
      const events = [...fbCache.get(key), ...queue].filter(e => e.at >= from && e.at < to).sort((a, b) => a.at - b.at);
      const today = new Date().toDateString();
      $('caGrid').replaceChildren(...['T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'CN'].map(d => h('div', { className: 'dow', textContent: d })),
        ...days.map(d => {
          const evs = events.filter(e => new Date(e.at).toDateString() === d.toDateString());
          const cell = h('div', { className: 'day' + (d.getMonth() !== m ? ' out' : '') + (d.toDateString() === today ? ' today' : ''),
            ondragover: e => { e.preventDefault(); cell.classList.add('over'); }, ondragleave: () => cell.classList.remove('over'),
            ondrop: e => { e.preventDefault(); cell.classList.remove('over'); move(e.dataTransfer.getData('text/plain'), d); } },
            h('div', { className: 'num', textContent: d.getDate() }),
            // Mỗi bài: ảnh nhỏ của bài (có avatar Page đè góc) + giờ + đầu nội dung, giống Business Suite.
            ...evs.slice(0, 4).map(e => h(e.link ? 'a' : 'span', { className: 'ev ev-rich ' + e.type, href: e.link || undefined, target: e.link ? '_blank' : undefined, rel: 'noopener',
              draggable: e.type === 'queue' && !e.busy, ondragstart: ev => ev.dataTransfer.setData('text/plain', e.id),
              title: `${new Date(e.at).toLocaleTimeString('vi-VN', { hour: '2-digit', minute: '2-digit' })} · ${e.page?.name || ''}\n${e.text || ''}` },
              h('span', { className: 'ev-media' }, e.img ? h('img', { src: e.img, alt: '', loading: 'lazy' }) : h('span', { className: 'ev-noimg' }),
                h('span', { className: 'ev-avatar' }, App.avatar(e.page?.name || 'Page', App.pageAvatarUrl(e.page), 14))),
              h('span', { className: 'ev-copy' }, h('strong', { textContent: new Date(e.at).toLocaleTimeString('vi-VN', { hour: '2-digit', minute: '2-digit' }) }), ' ', (e.text || '(ảnh)').slice(0, 60)))),
            evs.length > 4 ? h('span', { className: 'hint', textContent: `+${evs.length - 4} bài` }) : null);
          return cell;
        }));
    }
  };
  async function move(id, day) {
    if (!id) return;
    const queue = await DB.get('fbScheduleQueueV1', []);
    const item = queue.find(i => i.id === id); if (!item) return;
    const old = new Date(item.at), next = new Date(day.getFullYear(), day.getMonth(), day.getDate(), old.getHours(), old.getMinutes()).getTime();
    if (next < Date.now() + Pure.MIN_LEAD) return toast('Ngày mới phải sau hiện tại ít nhất 35 phút.');
    item.at = next; await DB.set('fbScheduleQueueV1', queue); App.monthCalendar.refresh();
  }
})();
