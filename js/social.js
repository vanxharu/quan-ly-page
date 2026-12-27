/* Đăng bài › Threads & Instagram: kết nối tài khoản Threads, Instagram (chuyên nghiệp) của bạn, đăng ngay hoặc hẹn giờ chữ / ảnh / video.
 * Token giữ trên máy chủ (fb-admin, bảng social_accounts); máy chủ đăng bài hẹn kể cả khi app đóng. */
(() => {
  const NET = { threads: 'Threads', instagram: 'Instagram' }, ST = { pending: ['Chờ đăng', 'pending'], processing: ['Meta đang xử lý', 'pending'], published: ['Đã đăng', 'ok'], error: ['Lỗi', 'err'], cancelled: ['Đã huỷ', ''] };
  const S = { accounts: [], posts: [], files: [] };
  const call = (action, body = {}) => {
    if (!App.userToken) throw new Error('Đăng nhập Facebook trên trang này trước.');
    return App.server.call(action, { userToken: App.userToken, ...body });
  };
  // Instagram chỉ nhận ảnh JPEG: đổi PNG/WebP sang JPEG trước khi tải lên.
  const toJpeg = file => /jpe?g$/i.test(file.type) ? file : new Promise((res, rej) => {
    const img = new Image(); img.onerror = () => rej(new Error('Không đọc được ảnh ' + file.name));
    img.onload = () => { const c = h('canvas', { width: img.naturalWidth, height: img.naturalHeight }), x = c.getContext('2d'); x.fillStyle = '#fff'; x.fillRect(0, 0, c.width, c.height); x.drawImage(img, 0, 0); URL.revokeObjectURL(img.src); c.toBlob(b => b ? res(b) : rej(new Error('Không đổi được ảnh sang JPEG')), 'image/jpeg', 0.92); };
    img.src = URL.createObjectURL(file);
  });
  async function upload(file) {
    const video = file.type.startsWith('video/'), body = video ? file : await toJpeg(file), ext = video ? (/quicktime|\.mov$/i.test(file.type + file.name) ? 'mov' : 'mp4') : 'jpg';
    const r = await call('social_upload', { ext });
    const { error } = await App.server.sb.storage.from('social').uploadToSignedUrl(r.path, r.token, body, { contentType: video ? file.type || 'video/mp4' : 'image/jpeg' });
    if (error) throw new Error('Tải file lên chưa được: ' + error.message);
    return { url: r.url, type: video ? 'video' : 'image' };
  }

  App.tab('social', {
    mount(el) {
      const net = (id, on) => h('label', { className: 'row', style: 'gap:6px' }, h('input', { type: 'checkbox', id: 'soOn' + id, checked: on, onchange: () => this.form() }), NET[id]);
      el.append(
        h('div', { className: 'card' }, h('div', { className: 'card-head' }, h('h3', { className: 'card-title', textContent: 'Tài khoản Threads & Instagram' }),
          h('button', { className: 'btn btn-soft', onclick: () => this.refresh() }, icon('i-sync'), 'Tải lại')), h('div', { id: 'soAcc' }),
          h('p', { className: 'hint', textContent: 'Instagram phải là tài khoản chuyên nghiệp (Doanh nghiệp hoặc Người sáng tạo). Token dùng 60 ngày, máy chủ tự gia hạn.' })),
        h('div', { className: 'card section-gap' }, h('h3', { className: 'card-title', textContent: 'Soạn bài' }),
          h('div', { className: 'row', style: 'gap:14px;flex-wrap:wrap' }, net('threads', true), net('instagram', false),
            h('select', { id: 'soKind', style: 'width:auto', 'aria-label': 'Loại bài Instagram', hidden: true }, h('option', { value: 'feed', textContent: 'Instagram: bài / Reels' }), h('option', { value: 'story', textContent: 'Instagram: Story' }))),
          h('textarea', { id: 'soText', rows: 6, placeholder: 'Nội dung bài…', style: 'margin-top:8px', oninput: () => this.form() }), h('div', { className: 'hint', id: 'soCount' }),
          h('div', { className: 'row', style: 'gap:8px;flex-wrap:wrap;margin-top:8px' },
            h('label', { className: 'btn btn-ghost' }, 'Thêm ảnh / video', h('input', { type: 'file', multiple: true, accept: 'image/jpeg,image/png,image/webp,video/mp4,video/quicktime', hidden: true, onchange: e => { S.files.push(...e.target.files); e.target.value = ''; this.form(); } })),
            h('span', { className: 'hint', textContent: 'Giờ đăng (để trống = đăng ngay):' }), h('input', { type: 'datetime-local', id: 'soAt', style: 'width:auto', onchange: () => this.form() })),
          h('div', { id: 'soFiles', className: 'row', style: 'gap:6px;flex-wrap:wrap;margin-top:8px' }),
          h('div', { className: 'row', style: 'justify-content:flex-end;margin-top:8px' }, h('button', { className: 'btn btn-primary', id: 'soGo', onclick: e => this.send(e.currentTarget) }))),
        h('div', { className: 'card section-gap' }, h('h3', { className: 'card-title', textContent: 'Bài Threads & Instagram' }), h('div', { className: 'list', id: 'soList', style: 'max-height:none' })));
      window.addEventListener('focus', () => { if (App.current() === 'social') this.refresh(); });
      this.form();
    },
    async refresh() {
      try { const r = await call('social_list'); S.accounts = r.accounts; S.posts = r.posts; }
      catch (e) { $('soAcc').replaceChildren(h('div', { className: 'status err', textContent: e.message })); return; }
      this.draw();
    },
    picked() { return Object.keys(NET).filter(id => $('soOn' + id).checked); },
    form() {
      const nets = this.picked(), n = $('soText').value.length, ig = nets.includes('instagram');
      $('soKind').hidden = !ig;
      $('soCount').textContent = nets.map(p => `${NET[p]}: ${n}/${p === 'threads' ? 500 : 2200}`).join(' · ');
      $('soFiles').replaceChildren(...S.files.map((f, i) => h('span', { className: 'chip' }, (f.type.startsWith('video/') ? '🎬 ' : '🖼 ') + f.name.slice(0, 30) + ' ',
        h('button', { type: 'button', className: 'icon-btn', 'aria-label': 'Bỏ file', textContent: '×', onclick: () => { S.files.splice(i, 1); this.form(); } }))));
      $('soGo').textContent = $('soAt').value ? 'Hẹn giờ' : 'Đăng ngay';
    },
    async connect(p) {
      try { const { url } = await call('social_start', { provider: p }); window.open(url, '_blank', 'noopener'); }
      catch (e) { return toast(e.message, 7000); }
      toast(`Đăng nhập ${NET[p]} ở cửa sổ vừa mở, xong quay lại đây.`, 6000);
      for (let i = 0; i < 45 && !S.accounts.some(a => a.provider === p); i++) { await sleep(4000); if (App.current() === 'social') await this.refresh(); }
    },
    async send(btn) {
      const nets = this.picked(), text = $('soText').value.trim(), at = $('soAt').value ? new Date($('soAt').value).toISOString() : '';
      if (!nets.length) return toast('Chọn Threads hoặc Instagram.');
      if (at && Date.parse(at) < Date.now() - 60e3) return toast('Giờ đăng đã qua.');
      btn.disabled = true;
      try {
        const media = []; for (const f of S.files) { btn.textContent = `Đang tải file ${media.length + 1}/${S.files.length}…`; media.push(await upload(f)); }
        btn.textContent = 'Đang gửi…';
        const r = await call('social_post', { providers: nets, text, media, kind: $('soKind').value, at });
        const bad = r.posts.filter(p => p.status === 'error');
        toast(bad.length ? bad.map(p => `${NET[p.provider]}: ${p.error}`).join(' · ') : at ? 'Đã hẹn giờ.' : r.posts.some(p => p.status !== 'published') ? 'Đã gửi, Meta đang xử lý video, bài sẽ tự lên.' : 'Đã đăng.', bad.length ? 9000 : 4000);
        if (!bad.length) { $('soText').value = ''; $('soAt').value = ''; S.files = []; }
      } catch (e) { toast('Chưa đăng được: ' + e.message, 9000); }
      btn.disabled = false; this.form(); this.refresh();
    },
    draw() {
      $('soAcc').replaceChildren(...Object.entries(NET).map(([p, name]) => { const a = S.accounts.find(x => x.provider === p);
        return h('div', { className: 'row', style: 'gap:8px;margin:6px 0' }, h('strong', { style: 'width:90px', textContent: name }),
          h('span', { className: 'grow ' + (a ? '' : 'muted'), textContent: a ? `@${a.username} · token tới ${fmtTime(Date.parse(a.expires_at))}` : 'Chưa kết nối' }),
          a ? h('button', { className: 'btn btn-ghost btn-sm', textContent: 'Ngắt', onclick: async () => { if (!confirm(`Ngắt ${name}? Bài hẹn chưa đăng sẽ báo lỗi.`)) return; try { await call('social_disconnect', { provider: p }); } catch (e) { toast(e.message, 6000); } this.refresh(); } }) : null,
          h('button', { className: 'btn btn-sm ' + (a ? 'btn-soft' : 'btn-primary'), textContent: a ? 'Kết nối lại' : 'Kết nối', onclick: () => this.connect(p) })); }));
      $('soList').replaceChildren(...(S.posts.length ? S.posts.map(p => { const [label, tone] = ST[p.status] || [p.status, ''];
        return h('div', { className: 'item', style: 'cursor:default' }, h('div', { className: 'body' },
          h('div', { className: 'top' }, h('b', { textContent: NET[p.provider] + (p.kind === 'story' ? ' Story' : '') }), h('span', { className: 'time', textContent: fmtTime(Date.parse(p.publish_at)) })),
          h('div', { className: 'snippet', style: 'margin-top:3px', dataset: { noI18n: '' }, textContent: p.text || `(${(p.media || []).length} ảnh / video)` }),
          p.error ? h('div', { className: 'hint', style: 'color:var(--red,#DC2626)', textContent: p.error }) : null,
          h('div', { className: 'row', style: 'gap:4px;margin-top:6px' }, p.permalink ? h('a', { className: 'btn btn-sm btn-ghost', href: p.permalink, target: '_blank', rel: 'noopener', textContent: 'Xem ↗' }) : null,
            p.status === 'pending' ? h('button', { className: 'btn btn-sm btn-danger', textContent: 'Huỷ', onclick: async () => { try { await call('social_cancel', { id: p.id }); } catch (e) { toast(e.message, 6000); } this.refresh(); } }) : null)),
          h('span', { className: 'status ' + tone, textContent: label })); }) : [empty('Chưa có bài.')]));
    }
  });
})();
