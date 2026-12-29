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
    App.postsChanged?.(); sched = null; await App.services?.dropAutoOwn?.(p.id);
  };

  // Chặn người khỏi Page: { user } = người bình luận, { psid } = khách nhắn tin.
  App.blockPerson = async (page, who) => {
    const r = await api(`/${page.id}/blocked`, who.psid ? { psid: [who.psid] } : { user: [who.user] }, 'POST', page.access_token);
    if (Object.values(r || {}).some(v => v === false)) throw Error('Facebook chưa chặn được người này.');
  };

  // ── Gửi thử: gửi qua Page về Messenger của chính bạn (hội thoại của bạn với Page) để xem đúng như khách thấy ──
  const sameName = (a, b) => String(a || '').trim().toLowerCase() === String(b || '').trim().toLowerCase();
  // Danh sách chọn trong hộp thoại; đóng mà chưa chọn = null.
  const choose = (title, hint, list) => new Promise(done => {
    const dlg = App.dialog(title, hint ? h('p', { className: 'hint', textContent: hint }) : null, h('div', { className: 'list', style: 'max-height:50vh;overflow:auto' },
      ...(list.length ? list.map(([text, value]) => h('button', { type: 'button', className: 'btn btn-ghost', style: 'width:100%;justify-content:flex-start;margin-bottom:6px', dataset: { noI18n: '' }, textContent: text, onclick: () => { done(value); dlg.close(); } })) : [empty('Chưa có hội thoại nào.')])));
    dlg.addEventListener('close', () => done(null));
  });
  // Nhớ người nhận lần trước; chưa có thì tìm hội thoại trùng tên Facebook của bạn, không chắc chắn thì cho chọn.
  async function testTarget(page, pick) {
    const key = 'testTo_' + page.id; let me = null;
    if (!pick) try { me = JSON.parse(local.get(key)); } catch {}
    if (me?.psid) return me;
    const [convs, mine] = await Promise.all([App.inbox.convsFor(page, { low: false }).catch(e => { if (e.cache) return e.cache; throw e; }), api('/me', { fields: 'name' }, 'GET', App.userToken)]);
    const list = convs.filter(c => /^\d+$/.test(c.other?.id || '')), own = list.filter(c => sameName(c.other.name, mine.name));
    const c = !pick && own.length === 1 ? own[0] : await choose('Gửi thử tới ai?', 'Chọn hội thoại của bạn với Page (nhắn Page 1 tin từ tài khoản cá nhân nếu chưa thấy).', [...own, ...list.filter(c => !own.includes(c))].map(c => [c.other.name || c.other.id, c]));
    if (!c) return null;
    me = { psid: c.other.id, name: c.other.name || '' }; local.set(key, JSON.stringify(me)); return me;
  }
  // send(page, me): nhiều Page thì hỏi gửi qua Page nào.
  App.testSend = async (pages, send, pick = false) => {
    const page = pages.length > 1 ? await choose('Gửi thử qua Page nào?', '', pages.map(p => [p.name, p])) : pages[0]; if (!page) return pages.length ? null : toast('Chọn Page trước.');
    let me = null, text;
    try { me = await testTarget(page, pick); if (!me) return; await send(page, me); text = `Đã gửi thử tới ${me.name}. Mở Messenger để xem.`; }
    catch (e) {
      text = [10, 551].includes(Number(e.code)) || /outside|24 giờ/i.test(e.message)
        ? `Không gửi được tới ${me?.name || 'bạn'}: Facebook chỉ cho Page nhắn trong 24 giờ kể từ tin cuối người đó nhắn. Nhắn Page 1 tin rồi thử lại, hoặc đổi người nhận.` : 'Gửi thử lỗi: ' + e.message;
    }
    const dlg = App.dialog('Gửi thử', h('p', { textContent: text }), h('div', { className: 'row', style: 'justify-content:flex-end' },
      h('button', { type: 'button', className: 'btn btn-ghost', textContent: 'Đổi người nhận', onclick: () => { dlg.close(); App.testSend([page], send, true); } }), h('button', { type: 'button', className: 'btn btn-primary', textContent: 'Xong', onclick: () => dlg.close() })));
  };
  App.testButton = (pages, send) => h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: 'Gửi thử', title: 'Gửi về Messenger của bạn để xem trước', onclick: async e => { const b = e.target; b.disabled = true; try { await App.testSend(pages(), send); } finally { b.disabled = false; } } });
  App.testMessage = (page, me, message) => api(`/${page.id}/messages`, { recipient: { id: me.psid }, messaging_type: 'RESPONSE', message: { ...message, metadata: 'mabot' } }, 'POST', page.access_token);

  // ── Reel, tin (story), video dài ──
  App.publishClip = async (page, file, kind, text = '') => {
    const t = page.access_token;
    if (kind === 'story' && file.type.startsWith('image/')) {
      const form = new FormData(); form.append('source', file); form.append('published', 'false');
      const photo = await api(`/${page.id}/photos`, form, 'POST', t);
      return api(`/${page.id}/photo_stories`, { photo_id: photo.id }, 'POST', t);
    }
    if (!file.type.startsWith('video/')) throw Error('Chọn tệp video.');
    if (kind !== 'story') text = App.withMessengerLine(page, text);
    if (kind === 'video') { const form = new FormData(); form.append('source', file); form.append('description', text); return api(`https://graph-video.facebook.com/${App.VERSION}/${page.id}/videos`, form, 'POST', t); }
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
