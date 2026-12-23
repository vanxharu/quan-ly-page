/* Dùng chung cho các phần mang từ app Android sang: gọi máy chủ bằng phiên Facebook, bài hẹn do máy chủ giữ, chặn người,
 * đăng Reel / tin / video, và tab Nhật ký hoạt động (việc bạn vừa làm trên Page ở máy này). */
(() => {
  // Lệnh máy chủ xác minh bằng token Facebook (như app Android): không cần đăng nhập máy chủ bot.
  App.fbAdmin = async (action, body = {}) => {
    if (!App.userToken) throw Error('Đăng nhập Facebook lại giúp bạn.');
    const r = await App.server.call(action, { userToken: App.userToken, ...body });
    if (r?.error) throw Error(r.error);
    return r || {};
  };

  // ── Bài hẹn máy chủ bot giữ (hẹn từ điện thoại, bài ảnh + nút): cùng dạng với scheduled_posts của Facebook ──
  let sched = null; const bodies = new Map();
  App.serverPosts = ({ fresh = false } = {}) => {
    // Lịch đăng hỏi cho từng Page cùng lúc: dùng chung một lần đọc.
    if (sched && Date.now() - sched.at < (fresh ? 5e3 : 60e3)) return sched.list;
    const mine = sched = { at: Date.now(), list: readSched() };
    mine.list.catch(() => { if (sched === mine) sched = null; });
    return mine.list;
  };
  async function readSched() {
    const rows = ((await App.fbAdmin('post_schedule', { op: 'list' })).posts || []).map(r => ({ ...r, page: App.pageById(r.page_id) })).filter(r => r.page);
    return pool(rows, 5, async r => {
      if (!bodies.has(r.post_id)) await api(`/${r.post_id}`, { fields: 'message,full_picture' }, 'GET', r.page.access_token).then(b => bodies.set(r.post_id, b)).catch(() => {});
      const b = bodies.get(r.post_id) || { message: '(chưa đọc được nội dung bài)' };
      return { id: r.post_id, page: r.page, server: true, failed: r.status === 'error' ? r.error || 'lỗi' : '', message: b.message || '', full_picture: b.full_picture || '', scheduled_publish_time: Math.floor(Date.parse(r.publish_at) / 1000) };
    });
  }
  App.forgetServerPosts = () => { sched = null; }; // vừa đổi lịch: lần đọc sau hỏi lại máy chủ
  // Huỷ bài hẹn. Bài máy chủ giữ: bỏ lịch trước rồi mới xoá, để máy chủ không đăng giữa chừng.
  App.dropScheduled = async p => {
    if (p.server) await App.fbAdmin('post_schedule', { op: 'cancel', postId: p.id });
    await api(`/${p.id}`, {}, 'DELETE', p.page.access_token).catch(e => { if (Number(e.code) !== 100) throw e; });
    sched = null; await App.services?.dropAutoOwn?.(p.id);
  };

  // Chặn người khỏi Page: { user } = người bình luận, { psid } = khách nhắn tin.
  App.blockPerson = async (page, who) => {
    const r = await api(`/${page.id}/blocked`, who.psid ? { psid: [who.psid] } : { user: [who.user] }, 'POST', page.access_token);
    if (Object.values(r || {}).some(v => v === false)) throw Error('Facebook chưa chặn được người này.');
  };

  // ── Reel, tin (story), video dài ──
  App.publishClip = async (page, file, kind, text = '') => {
    const t = page.access_token;
    if (kind === 'story' && file.type.startsWith('image/')) {
      const form = new FormData(); form.append('source', file); form.append('published', 'false');
      const photo = await api(`/${page.id}/photos`, form, 'POST', t);
      return api(`/${page.id}/photo_stories`, { photo_id: photo.id }, 'POST', t);
    }
    if (!file.type.startsWith('video/')) throw Error('Chọn tệp video.');
    if (kind === 'video') { const form = new FormData(); form.append('source', file); if (text) form.append('description', text); return api(`https://graph-video.facebook.com/${App.VERSION}/${page.id}/videos`, form, 'POST', t); }
    const edge = `/${page.id}/${kind === 'reel' ? 'video_reels' : 'video_stories'}`;
    const { video_id: id } = await api(edge, { upload_phase: 'start' }, 'POST', t); if (!id) throw Error('Facebook chưa nhận video.');
    const up = await fetch(`https://rupload.facebook.com/video-upload/${App.VERSION}/${id}`, { method: 'POST', headers: { Authorization: 'OAuth ' + t, offset: '0', file_size: String(file.size) }, body: file }).then(r => r.json()).catch(() => ({}));
    if (!up.success) throw Error(up.debug_info?.message || up.error?.message || 'Tải video lên Facebook chưa xong, thử lại.');
    return api(edge, { upload_phase: 'finish', video_id: id, ...(kind === 'reel' ? { video_state: 'PUBLISHED', description: text } : {}) }, 'POST', t);
  };

  // ── Nhật ký hoạt động ──
  const LOG = 'activityLogV1', MAX = 500;
  const KINDS = { reply: ['Trả lời bình luận', 'teal'], private: ['Nhắn riêng', 'blue'], like: ['Thích', 'purple'], hide: ['Ẩn / hiện', 'gray'], delete: ['Xoá', 'red'], block: ['Chặn', 'red'], post: ['Đăng bài', 'green'], schedule: ['Hẹn giờ', 'orange'], edit: ['Sửa', 'amber'] };
  // Nhận ra việc vừa làm từ chính lời gọi Facebook: mọi nút trong app đều được ghi, không phải gắn từng chỗ.
  App.activityOf = (path, params, method, pageId) => {
    const [id = '', edge = ''] = path.split('/').filter(Boolean), get = k => params instanceof FormData ? params.get(k) : params?.[k];
    const isPage = id === String(pageId), isPost = id.startsWith(pageId + '_'), text = String(get('message') || get('caption') || get('description') || '');
    if (method === 'DELETE') return edge === 'likes' ? ['like', 'Bỏ thích bình luận'] : edge || !id.includes('_') ? null : ['delete', isPost ? 'Xoá bài viết' : 'Xoá bình luận'];
    if (edge === 'comments') return ['reply', text];
    if (edge === 'likes') return ['like', 'Thích bình luận'];
    if (edge === 'blocked') return ['block', 'Chặn một người'];
    if (edge === 'messages') return params?.recipient?.comment_id ? ['private', String(params.message?.text || '')] : null;
    if (!edge && get('is_hidden') != null) return ['hide', String(get('is_hidden')) === 'true' ? 'Ẩn bình luận' : 'Hiện lại bình luận'];
    if (!edge && get('is_published')) return ['post', 'Đăng ngay bài hẹn'];
    if (!edge && get('scheduled_publish_time')) return ['schedule', 'Đổi giờ: ' + fmtTime(Number(get('scheduled_publish_time')))];
    if (!edge && isPost && text) return ['edit', text];
    if (!isPage) return null;
    if (['feed', 'photos', 'videos'].includes(edge)) { const at = Number(get('scheduled_publish_time'));
      return at ? ['schedule', `${fmtTime(at)} · ${text}`] : String(get('published')) === 'false' ? null : ['post', text || '(bài chỉ có ảnh / video)']; }
    if (edge === 'photo_stories' || edge === 'video_stories' && get('upload_phase') === 'finish') return ['post', 'Đăng tin (story)'];
    if (edge === 'video_reels' && get('upload_phase') === 'finish') return ['post', 'Reel: ' + text];
    if (!edge || edge === 'picture') return ['edit', edge || get('cover') ? 'Đổi ảnh Page' : 'Sửa thông tin Page'];
    return null;
  };
  let writing = Promise.resolve();
  App.logActivity = (kind, page, text) => { const row = { at: Date.now(), kind, page: String(page || ''), text: String(text || '').slice(0, 300) };
    return writing = writing.catch(() => {}).then(async () => DB.set(LOG, [row, ...await DB.get(LOG, [])].slice(0, MAX))); };
  App.onApi = (...a) => { const r = App.activityOf(...a); if (r) App.logActivity(r[0], a[3], r[1]).catch(() => {}); };

  let kind = '';
  App.tab('activity', {
    mount(el) { el.append(h('div', { className: 'card' }, h('div', { className: 'card-head' }, h('h3', { className: 'card-title', textContent: 'Nhật ký hoạt động' }),
      h('button', { type: 'button', className: 'btn btn-ghost', textContent: 'Xoá nhật ký', onclick: async () => { if (confirm('Xoá hết nhật ký trên máy này?')) { await DB.set(LOG, []); this.refresh(); } } })),
      h('p', { className: 'hint', textContent: `Việc làm trên các Page đang chọn từ máy này (kể cả bot chạy trong app), giữ ${MAX} việc gần nhất. Việc máy chủ bot tự làm xem ở Tự động › Nhật ký & đơn bot.` }),
      h('div', { className: 'chips', id: 'acKinds' }), h('div', { className: 'list section-gap', id: 'acList' }))); },
    async refresh() {
      const all = (await DB.get(LOG, [])).filter(x => !x.page || App.isSelected(x.page)), list = all.filter(x => !kind || x.kind === kind);
      $('acKinds').replaceChildren(...[['', `Tất cả ${all.length}`], ...Object.entries(KINDS).map(([k, [t]]) => [k, `${t} ${all.filter(x => x.kind === k).length}`])].map(([k, t]) =>
        h('button', { type: 'button', className: 'chip', 'aria-pressed': String(kind === k), textContent: t, onclick: () => { kind = k; this.refresh(); } })));
      $('acList').replaceChildren(...(list.length ? list.map(x => h('div', { className: 'item', style: 'cursor:default' }, h('span', { className: 'tag tone-' + (KINDS[x.kind]?.[1] || 'gray'), textContent: KINDS[x.kind]?.[0] || x.kind }),
        h('div', { className: 'body' }, h('div', { className: 'snippet', dataset: { noI18n: '' }, textContent: x.text || '—' }), h('div', { className: 'hint', textContent: `${fmtTime(x.at)} · ${App.pageById(x.page)?.name || ''}` })))) : [empty('Chưa có việc nào.')]));
    }
  });
})();
