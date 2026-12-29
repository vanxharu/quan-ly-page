/* Đăng bài › Đăng 3 nền tảng: soạn một bài, đăng ngay hoặc hẹn giờ lên Page Facebook, Threads, Instagram (chuyên nghiệp) một lượt,
 * rồi tự bình luận dưới bài (Threads: trả lời nối tiếp thành chuỗi 1/2, 2/2…). Có mẫu prompt để AI viết bài + bình luận, và tuỳ chọn mặc định.
 * Facebook đăng từ trình duyệt bằng token Page (App.publish); Threads/Instagram: token giữ trên máy chủ (fb-admin), máy chủ đăng bài hẹn kể cả khi app đóng. */
(() => {
  const NET = { facebook: 'Facebook', threads: 'Threads', instagram: 'Instagram' }, SRV = ['threads', 'instagram'];
  const LIMIT = { facebook: 63206, threads: 500, instagram: 2200 }, CLIMIT = { facebook: 8000, threads: 500, instagram: 2200 }, MAX_CM = 5;
  const ST = { pending: ['Chờ đăng', 'pending'], processing: ['Meta đang xử lý', 'pending'], published: ['Đã đăng', 'ok'], error: ['Lỗi', 'err'], cancelled: ['Đã huỷ', ''], done: ['Đã bình luận', 'ok'] };
  const PROMPT_KEY = 'socialPromptsV1', DEF_KEY = 'socialDefaultsV1', DRAFT_KEY = 'socialDraftV1';
  const VOICE = 'Bạn là người viết nội dung mạng xã hội tiếng Việt, giọng gần gũi, tự nhiên như người thật chia sẻ, không sáo rỗng, tối đa 2 emoji và 2 hashtag.\n';
  const PROMPTS = [
    { id: 'tang', name: 'Tặng tài liệu / link (chuỗi kiểu Threads)', text: VOICE + 'Viết một chuỗi bài cho {nền tảng} về: {chủ đề}, đúng kiểu chuỗi Threads: bài chính rồi chính tác giả trả lời nối tiếp.\nBài chính: 1 câu ngắn mời nhận (dưới 120 ký tự), xuống dòng ghi link thứ nhất trên một dòng riêng, rồi 1 câu ngắn kêu gọi (lưu lại, ưu đãi nếu chủ đề có nói). Tổng dưới 300 ký tự.\nViết {số bình luận} bình luận nối tiếp, mỗi bình luận: 1 dòng tiêu đề ngắn giới thiệu, xuống dòng ghi một link trên dòng riêng. Có nhiều link thì mỗi bình luận dùng link tiếp theo; hết link thì nhắc lại link thứ nhất kèm lời mời ngắn khác.\nLink: {link}\nKhông viết đoạn dài, không chèn mẹo hay giải thích, không đặt link giữa câu.\nVí dụ cách trình bày (chỉ là ví dụ, thay bằng link thật ở trên; không có link thì bỏ dòng link):\nTặng mọi người bộ đề mini test N5 nha\nhttps://link-1\nAi cần thì lưu lại dùng dần nhé ^^\n---\nWeb luyện dịch tiếng Nhật miễn phí\nhttps://link-2' },
    { id: 'ban', name: 'Bán hàng / giới thiệu sản phẩm', text: VOICE + 'Viết bài bán hàng cho {nền tảng} về: {chủ đề}.\nBài chính dưới 450 ký tự: nêu vấn đề khách hay gặp, sản phẩm giải quyết thế nào, một lợi ích nổi bật, mời nhắn tin. Không tự bịa giá hay khuyến mãi.\nViết {số bình luận} bình luận tác giả tự đăng dưới bài: bình luận 1 có link xem / mua {link} và một câu chốt ngắn; các bình luận sau trả lời câu khách hay hỏi (giao hàng, đổi trả, cách dùng).' },
    { id: 'hoi', name: 'Hỏi đáp tăng tương tác', text: VOICE + 'Viết bài cho {nền tảng} về: {chủ đề}, dạng câu hỏi mở để mọi người bình luận trả lời, dưới 300 ký tự.\nViết {số bình luận} bình luận tác giả tự đăng dưới bài: chia sẻ câu trả lời của chính mình hoặc gợi ý thêm, kèm link {link} nếu có.' },
  ];
  // Kịch bản riêng từng nơi: thêm vào mọi mẫu (cả mẫu đã sửa), giống mobile/lib/social.dart.
  const STYLE = {
    facebook: 'bài 4 đến 8 dòng, câu đầu gây tò mò, kể một tình huống thật hoặc nêu lợi ích cụ thể, cuối bài mời bình luận hoặc nhắn tin. Không đặt link trong bài: mọi link nằm trong bình luận, bắt đầu từ bình luận 1, kèm một câu giới thiệu (nếu không có bình luận nào thì đặt link ở cuối bài).',
    threads: 'câu ngắn, giọng trò chuyện như nhắn cho bạn bè, bài và từng bình luận dưới 450 ký tự, tối đa 1 hashtag. Link đặt ngay trong bài trên một dòng riêng; các bình luận là phần viết tiếp của bài, mỗi phần một ý hoặc một link.',
    instagram: 'câu đầu thật ngắn, bắt mắt, gợi tới hình ảnh của bài; các dòng sau ngắn, cách dòng cho dễ đọc; cuối bài 3 đến 5 hashtag. Không ghi địa chỉ link ở bài hay bình luận (Instagram không bấm được link), có link thì nói "link ở trang cá nhân". Bình luận là câu hỏi hoặc lời mời tương tác, không lặp lại bài.',
  };
  const DEFAULTS = { nets: ['facebook', 'threads'], autoComment: true, comments: [''], prompt: 'tang', kind: 'feed' };

  // Nhiều link (cách nhau dấu cách): đánh số để AI đặt link 1 vào bài, link 2, 3… vào từng bình luận.
  const linkList = l => { const a = String(l || '').split(/\s+/).filter(Boolean); return !a.length ? '(không có link, bỏ qua phần link)' : a.length === 1 ? a[0] : a.map((x, i) => `link ${i + 1}: ${x}`).join('; '); };
  // Điền mẫu prompt, luôn thêm khung trả lời BÀI / BÌNH LUẬN n để tự tách được (sửa mẫu không làm hỏng việc tách).
  function fillPrompt(tpl, { topic = '', link = '', nets = [], parts = 0 } = {}) {
    const names = nets.map(n => NET[n] || n).join(', ') || 'mạng xã hội';
    const body = String(tpl || '').replace(/\{chủ đề\}/g, topic.trim() || '(tự chọn chủ đề phù hợp)').replace(/\{link\}/g, linkList(link))
      .replace(/\{nền tảng\}/g, names).replace(/\{số bình luận\}/g, String(parts));
    const style = nets.length ? '\n\nPhong cách riêng từng nơi (chỗ nào khác yêu cầu ở trên thì làm theo phần này):\n' + nets.map(n => `- ${NET[n]}: ${STYLE[n]}`).join('\n') + (nets.length > 1 ? '\nViết riêng cho từng nơi, không chép lại câu chữ của nhau.' : '') : '';
    const frame = 'BÀI:\n<nội dung bài>\n' + Array.from({ length: parts }, (_, i) => `BÌNH LUẬN ${i + 1}:\n<nội dung bình luận ${i + 1}>\n`).join('');
    return body + style + '\n\n' + MetaAIProtocol.SAFE_POST + '\n\nTrả lời đúng mẫu dưới đây, không thêm lời dẫn hay giải thích:\n' + (nets.length > 1 ? nets.map(n => `=== ${NET[n].toUpperCase()} ===\n${frame}`).join('\n') : frame);
  }
  // Tách câu trả lời của AI thành bài + các bình luận (chịu được **BÀI:**, ### Bình luận 2: …). Không có nhãn thì cả đoạn là bài.
  function parseAI(raw) {
    const out = { post: '', comments: [] }; let cur = null, buf = [];
    const flush = () => { if (!cur) return; const t = buf.join('\n').trim(); if (cur === 'post') out.post = t; else if (t) out.comments.push(t); buf = []; };
    for (const line of String(raw || '').replace(/\r/g, '').split('\n')) {
      const m = line.match(/^\s*[#*_>\s]*(BÀI(?:\s*(?:ĐĂNG|CHÍNH))?|BÌNH\s*LUẬN(?:\s*\d+)?)\s*[*_]*\s*[:：]\s*[*_]*\s?(.*)$/iu);
      if (m) { flush(); cur = /^BÀI/iu.test(m[1]) ? 'post' : 'cm'; buf = m[2] ? [m[2]] : []; }
      else if (cur) buf.push(line);
    }
    flush();
    if (!out.post && !out.comments.length) out.post = String(raw || '').trim();
    return out;
  }
  // Câu trả lời viết riêng từng nơi (=== THREADS === …) → { threads: { post, comments }, … }. Nhiều nơi mà không có nhãn nơi nào → {}.
  function parseNets(raw, nets) {
    const out = {}, buf = {}; let cur = '';
    for (const line of String(raw || '').replace(/\r/g, '').split('\n')) {
      const m = line.match(/^[\s=*_>-]*(?:#+\s+)?[\s=*_]*(FACEBOOK|THREADS|INSTAGRAM)[\s=*_:：-]*$/i);
      if (m) buf[cur = m[1].toLowerCase()] = []; else if (cur) buf[cur].push(line);
    }
    if (!cur && nets.length === 1) buf[nets[0]] = [raw];
    for (const n of nets) if (buf[n]) out[n] = parseAI(buf[n].join('\n'));
    // Link trên Instagram không bấm được: AI lỡ ghi thì đổi thành lời dẫn về trang cá nhân.
    if (out.instagram) { const bio = t => t.replace(/(?:link\s*:?\s*)?https?:\/\/\S+/gi, 'link ở trang cá nhân'); out.instagram = { post: bio(out.instagram.post), comments: out.instagram.comments.map(bio) }; }
    return out;
  }
  // Ô ý tưởng: tách link (nếu có) khỏi chủ đề.
  function splitIdea(raw) {
    const t = String(raw || ''), links = t.match(/https?:\/\/\S+/g) || [];
    return { link: links.join(' '), topic: links.reduce((x, l) => x.replace(l, ' '), t).replace(/\s+/g, ' ').trim() };
  }
  // Tự chọn kiểu bài theo ý tưởng: bán hàng → mẫu bán, câu hỏi → hỏi đáp, có link → tặng tài liệu / link; còn lại giữ mẫu mặc định.
  function pickTemplate(raw, ids, fallback) {
    const { link, topic } = splitIdea(raw), has = id => ids.includes(id) ? id : '';
    if (/(?<![\p{L}\d])(bán|giá|mua|order|ship|sale|khuyến mãi|giảm giá|sản phẩm|shop|inbox|đặt hàng)(?![\p{L}\d])/iu.test(topic)) return has('ban') || fallback;
    if (/\?\s*$/.test(topic) || /^(hỏi|mọi người|có ai|ai đã)(?![\p{L}\d])/iu.test(topic)) return has('hoi') || fallback;
    if (link) return has('tang') || fallback;
    return fallback;
  }
  App.social = { fillPrompt, parseAI, parseNets, splitIdea, pickTemplate, PROMPTS };

  // by: null = mọi nơi dùng chung bài đang soạn; { facebook, threads, instagram: { text, comments } } = viết riêng, ô soạn đang mở bài của nơi `cur`.
  const S = { by: null, cur: '', accounts: [], posts: [], fbComments: [], files: [], comments: [''], prompts: PROMPTS, defaults: DEFAULTS, fbDone: { key: '', ids: new Set() } };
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
  const LOST = /failed to (fetch|send a request)|networkerror|load failed/i;
  const isVideo = f => f.type.startsWith('video/');
  const red = 'color:var(--red,#DC2626)';

  App.tab('social', {
    mount(el) {
      const net = id => h('label', { className: 'row', style: 'gap:6px' }, h('input', { type: 'checkbox', id: 'soOn' + id, onchange: () => this.form() }), NET[id]);
      const btn = (text, onclick, cls = 'btn-ghost', id) => h('button', { type: 'button', className: 'btn btn-sm ' + cls, textContent: text, onclick, ...(id ? { id } : {}) });
      el.append(
        h('div', { className: 'card' }, h('h3', { className: 'card-title', textContent: 'Bạn muốn đăng gì?' }),
          h('textarea', { id: 'soIdea', rows: 2, placeholder: 'Gõ chủ đề, sản phẩm hoặc dán link, vd: tặng đề thi N5 https://… (để trống thì AI tự chọn chủ đề)', 'aria-label': 'Ý tưởng bài đăng',
            oninput: () => { $('soPrompt').value = pickTemplate($('soIdea').value, S.prompts.map(p => p.id), S.defaults.prompt); this.drawPrompt($('soPrompt').value); this.saveDraft(); } }),
          h('div', { className: 'row', style: 'gap:8px;flex-wrap:wrap;align-items:center;margin-top:8px' }, btn('Viết bằng AI', e => this.write(e.currentTarget), 'btn-primary', 'soWrite'),
            h('span', { className: 'hint', textContent: 'Kiểu bài:' }), h('select', { id: 'soPrompt', style: 'width:auto', 'aria-label': 'Kiểu bài', onchange: () => this.drawPrompt() })),
          h('div', { className: 'hint', id: 'soAiStep', role: 'status', textContent: 'AI viết riêng bài và bình luận cho từng nơi đang chọn rồi điền vào ô dưới để bạn sửa. Link: Facebook đặt ở bình luận, Threads đặt trong bài, Instagram dẫn về link ở trang cá nhân.' }),
          h('details', { style: 'margin-top:8px' }, h('summary', { textContent: 'Tuỳ chỉnh AI (dùng ChatGPT ngoài, sửa mẫu)' }),
            h('div', { className: 'row', style: 'gap:8px;flex-wrap:wrap;margin-top:6px' }, btn('Sao chép prompt', () => this.copyPrompt()), h('a', { className: 'btn btn-sm btn-ghost', href: 'https://chatgpt.com/', target: '_blank', rel: 'noopener', textContent: 'Mở ChatGPT ↗' })),
            h('textarea', { id: 'soPaste', rows: 3, placeholder: 'Dán câu trả lời của ChatGPT vào đây (BÀI: … BÌNH LUẬN 1: …)', style: 'margin-top:6px' }),
            h('div', { className: 'row', style: 'justify-content:flex-end;margin-top:6px' }, btn('Điền vào bài', () => this.applyPaste(), 'btn-soft')),
            h('p', { className: 'hint', textContent: 'Sửa mẫu: chỗ trống tự điền {chủ đề}, {link}, {nền tảng}, {số bình luận}. Khung trả lời BÀI / BÌNH LUẬN luôn được thêm ở cuối.' }),
            h('input', { id: 'soPName', placeholder: 'Tên mẫu', 'aria-label': 'Tên mẫu' }),
            h('textarea', { id: 'soPText', rows: 7, style: 'margin-top:6px', 'aria-label': 'Nội dung mẫu prompt' }),
            h('div', { className: 'row', style: 'gap:6px;flex-wrap:wrap;margin-top:6px' }, btn('Lưu mẫu', () => this.savePrompt(), 'btn-soft'), btn('Thêm thành mẫu mới', () => this.savePrompt(true)),
              btn('Xoá mẫu', () => this.dropPrompt(), 'btn-danger'), btn('Khôi phục mẫu gốc', () => this.resetPrompts())))),
        h('div', { className: 'card section-gap' }, h('h3', { className: 'card-title', textContent: 'Soạn bài' }),
          h('div', { className: 'row', style: 'gap:14px;flex-wrap:wrap' }, net('facebook'), net('threads'), net('instagram'),
            h('select', { id: 'soKind', style: 'width:auto', 'aria-label': 'Loại bài Instagram', hidden: true, onchange: () => this.form() }, h('option', { value: 'feed', textContent: 'Instagram: bài / Reels' }), h('option', { value: 'story', textContent: 'Instagram: Story (không có bình luận)' }))),
          h('div', { className: 'hint', id: 'soPages' }),
          h('div', { id: 'soTabs', className: 'row', style: 'gap:6px;flex-wrap:wrap;margin-top:8px' }),
          h('textarea', { id: 'soText', rows: 6, placeholder: 'Nội dung bài…', 'aria-label': 'Nội dung bài', style: 'margin-top:8px', oninput: () => this.form() }), h('div', { className: 'hint', id: 'soCount' }), App.zaloField(() => this.form()),
          h('label', { className: 'row', style: 'gap:6px;margin-top:10px' }, h('input', { type: 'checkbox', id: 'soAuto', onchange: () => this.form() }), h('strong', { textContent: 'Tự bình luận sau khi đăng' })),
          h('p', { className: 'hint', textContent: 'Mỗi ô là một bình luận, đăng theo thứ tự ngay khi bài lên (bài hẹn giờ cũng vậy). Threads: trả lời nối tiếp thành chuỗi 1/2, 2/2… và link hiện ảnh xem trước. Facebook / Instagram: bình luận dưới bài. Instagram không bấm được link, kể cả trong bình luận.' }),
          h('div', { id: 'soCm' }), h('div', { className: 'row', style: 'margin-top:4px' }, btn('+ Thêm phần nối tiếp', () => { if (S.comments.length >= MAX_CM) return toast(`Tối đa ${MAX_CM} phần.`); S.comments.push(''); this.drawComments(); }, 'btn-ghost', 'soAddCm')),
          h('div', { className: 'row', style: 'gap:8px;flex-wrap:wrap;margin-top:10px' },
            h('label', { className: 'btn btn-ghost' }, 'Thêm ảnh / video', h('input', { type: 'file', multiple: true, accept: 'image/jpeg,image/png,image/webp,video/mp4,video/quicktime', hidden: true, onchange: e => { S.files.push(...e.target.files); e.target.value = ''; this.form(); } })),
            h('span', { className: 'hint', textContent: 'Giờ đăng (để trống = đăng ngay):' }), h('input', { type: 'datetime-local', id: 'soAt', style: 'width:auto', 'aria-label': 'Giờ đăng', onchange: () => this.form() })),
          h('div', { id: 'soFiles', className: 'row', style: 'gap:6px;flex-wrap:wrap;margin-top:8px' }),
          h('div', { className: 'row', style: 'justify-content:space-between;gap:8px;flex-wrap:wrap;margin-top:10px' },
            h('span', { className: 'row', style: 'gap:6px' }, btn('Lưu làm mặc định', () => this.saveDefaults()), btn('Về mặc định', () => this.applyDefaults())),
            h('button', { className: 'btn btn-primary', id: 'soGo', onclick: e => this.send(e.currentTarget) })),
          h('p', { className: 'hint', textContent: 'Mặc định gồm: nơi đăng, bật / tắt tự bình luận, nội dung các ô bình luận, mẫu prompt, loại bài Instagram.' }),
          h('div', { className: 'log', id: 'soLog' })),
        h('div', { className: 'card section-gap' }, h('div', { className: 'card-head' }, h('h3', { className: 'card-title', textContent: 'Tài khoản Threads & Instagram' }),
          h('button', { className: 'btn btn-soft', onclick: () => this.refresh() }, icon('i-sync'), 'Tải lại')), h('div', { id: 'soAcc' }),
          h('p', { className: 'hint', textContent: 'Facebook dùng các Page đang chọn ở thanh trên cùng. Instagram phải là tài khoản chuyên nghiệp. Token Threads / Instagram dùng 60 ngày, máy chủ tự gia hạn.' })),
        h('div', { className: 'card section-gap' }, h('h3', { className: 'card-title', textContent: 'Bài Threads & Instagram' }), h('div', { className: 'list', id: 'soList', style: 'max-height:none' })),
        h('div', { className: 'card section-gap', id: 'soFbCard', hidden: true }, h('h3', { className: 'card-title', textContent: 'Bình luận cho bài Facebook hẹn giờ' }), h('div', { className: 'list', id: 'soFbList', style: 'max-height:none' })));
      window.addEventListener('focus', () => { if (App.current() === 'social') this.refresh(); });
      App.onPageChange?.push(() => this.form());
      this.applyDefaults();
      Promise.all([DB.get(PROMPT_KEY, PROMPTS), DB.get(DEF_KEY, DEFAULTS)]).then(([p, d]) => { S.prompts = p?.length ? p : PROMPTS; S.defaults = { ...DEFAULTS, ...d }; this.applyDefaults(); }).catch(() => {})
        .then(() => DB.get(DRAFT_KEY, null)).then(d => d && this.applyDraft(d)).catch(() => {}).finally(() => { S.draftReady = true; });
    },
    // ── Bản nháp: bài (AI viết hoặc tự gõ), ý tưởng, bình luận, ảnh / video, nơi đăng, giờ… giữ trên máy tới khi đăng xong hoặc xoá.
    // Đóng app / tải lại trang trước khi đăng không mất bài. Chưa đọc xong nháp thì không lưu (khỏi ghi nháp rỗng đè mất bài).
    saveDraft() {
      if (!S.draftReady) return;
      this.stash();
      const d = { by: S.by && { ...S.by }, cur: S.cur, idea: $('soIdea').value, text: $('soText').value, comments: [...S.comments], auto: $('soAuto').checked, nets: this.picked(), kind: $('soKind').value, at: $('soAt').value, prompt: $('soPrompt').value, files: [...S.files], fbDone: { key: S.fbDone.key, ids: [...S.fbDone.ids] } };
      (d.idea.trim() || d.text.trim() || d.files.length || d.by ? DB.set(DRAFT_KEY, d) : DB.del(DRAFT_KEY)).catch(() => {});
    },
    applyDraft(d) {
      if ($('soText').value.trim() || $('soIdea').value.trim()) return; // đã gõ bài mới trong lúc đọc nháp: giữ bài đang gõ
      $('soIdea').value = d.idea || ''; $('soText').value = d.text || ''; $('soAt').value = d.at || '';
      for (const n of Object.keys(NET)) $('soOn' + n).checked = (d.nets || []).includes(n) && !$('soOn' + n).disabled;
      $('soAuto').checked = !!d.auto; $('soKind').value = d.kind === 'story' ? 'story' : 'feed';
      S.comments = d.comments?.length ? d.comments.slice(0, MAX_CM) : [''];
      S.by = d.by || null; S.cur = d.cur || '';
      S.files = (d.files || []).filter(f => f instanceof Blob); // ảnh / video giữ nguyên tệp trong IndexedDB
      if (d.fbDone?.ids?.length) S.fbDone = { key: d.fbDone.key, ids: new Set(d.fbDone.ids) }; // Page đã lên bài này rồi: mở lại app bấm đăng tiếp không ra 2 bài
      if (d.prompt) this.drawPrompt(d.prompt);
      this.drawComments();
      $('soAiStep').textContent = 'Đã mở lại bài đang soạn dở (tự lưu trên máy này tới khi đăng xong).';
    },
    // ── Mẫu prompt + AI ──
    prompt() { return S.prompts.find(p => p.id === $('soPrompt').value) || S.prompts[0]; },
    drawPrompt(id) {
      const sel = $('soPrompt'), want = id || sel.value || S.defaults.prompt;
      sel.replaceChildren(...S.prompts.map(p => h('option', { value: p.id, textContent: p.name })));
      sel.value = S.prompts.some(p => p.id === want) ? want : S.prompts[0].id;
      const p = this.prompt(); $('soPName').value = p.name; $('soPText').value = p.text;
    },
    filled() { const { topic, link } = splitIdea($('soIdea').value); return fillPrompt(this.prompt().text, { topic, link, nets: this.picked(), parts: $('soAuto').checked ? S.comments.length : 0 }); },
    async write(b) {
      if (splitIdea($('soIdea').value).link && !$('soAuto').checked) { $('soAuto').checked = true; this.form(); } // có link: đặt link vào bình luận
      const nLinks = splitIdea($('soIdea').value).link.split(' ').filter(Boolean).length; // mỗi link sau link đầu một bình luận
      while (S.comments.length < Math.min(MAX_CM, nLinks - 1)) S.comments.push('');
      this.drawComments();
      if (!App.hasAI?.()) return toast('Chưa có AI trong app (đăng nhập ChatGPT trong app Windows hoặc nhập API key ở Cài đặt). Dùng Sao chép prompt để dán vào ChatGPT.', 9000);
      b.disabled = true; $('soAiStep').textContent = 'Đang viết…';
      try {
        const r = await App.gptAsk({ prompt: this.filled(), wait: 3 * 60e3, onStep: t => { $('soAiStep').textContent = t; } });
        if (!String(r?.text || '').trim()) throw new Error(r?.error === 'login' ? 'chưa đăng nhập ChatGPT' : r?.error || 'AI không trả lời');
        this.fill(r.text); $('soAiStep').textContent = 'Đã điền bài và bình luận bên dưới. Sửa nếu cần, bấm Viết bằng AI lần nữa để có bản khác.'; $('soText').scrollIntoView?.({ block: 'center', behavior: 'smooth' });
      } catch (e) { $('soAiStep').textContent = 'AI chưa viết được: ' + e.message; }
      b.disabled = false;
    },
    async copyPrompt() {
      const text = this.filled();
      try { await navigator.clipboard.writeText(text); toast('Đã chép prompt. Dán vào ChatGPT, rồi chép câu trả lời về ô bên dưới.', 5000); }
      catch { $('soPaste').value = text; $('soPaste').select(); toast('Trình duyệt chặn chép tự động: prompt đang ở ô bên dưới, bấm Ctrl+C để chép rồi xoá ô.', 8000); }
    },
    applyPaste() {
      const raw = $('soPaste').value.trim(); if (!raw) return toast('Dán câu trả lời của AI vào ô trước.');
      this.fill(raw); $('soPaste').value = '';
    },
    fill(raw) {
      const nets = this.picked(), got = parseNets(raw, nets), first = Object.values(got)[0], r = first || parseAI(raw);
      if (nets.length > 1 && first) {
        this.split(true);
        for (const n of nets) { const v = got[n] || first, old = S.by[n]; S.by[n] = { text: v.post || old.text, comments: v.comments.length ? v.comments.slice(0, MAX_CM) : old.comments }; }
        this.load(nets[0]);
      } else {
        if (nets.length > 1) S.by = null; // AI trả một bài chung cho mọi nơi
        if (r.post) $('soText').value = r.post; // AI chỉ trả bình luận: giữ bài đang có
        if (r.comments.length) S.comments = r.comments.slice(0, MAX_CM);
      }
      if (r.comments.length) $('soAuto').checked = true;
      this.drawComments();
      toast(`${S.by ? `Đã viết riêng cho ${nets.length} nơi, bấm tên từng nơi để xem.` : `Đã điền bài${r.comments.length ? ` và ${Math.min(r.comments.length, MAX_CM)} bình luận` : ''}.`} Sửa lại nếu cần rồi bấm đăng.`);
    },
    // ── Bài riêng từng nơi ──
    stash() { if (S.by) S.by[S.cur] = { text: $('soText').value, comments: S.comments }; }, // cất ô soạn vào bài của nơi đang mở
    load(p) { S.cur = p; $('soText').value = S.by[p].text; S.comments = [...S.by[p].comments]; this.drawComments(); },
    split(on) {
      if (!on) { S.by = null; return this.form(); }
      if (S.by) return this.stash();
      S.by = Object.fromEntries(Object.keys(NET).map(n => [n, { text: $('soText').value, comments: [...S.comments] }])); S.cur = this.picked()[0] || 'facebook';
    },
    content(p) { this.stash(); return S.by ? S.by[p] : { text: $('soText').value, comments: S.comments }; },
    drawTabs(nets) {
      const tab = (text, on, onclick) => h('button', { type: 'button', className: 'btn btn-sm ' + (on ? 'btn-primary' : 'btn-ghost'), ariaPressed: String(on), textContent: text, onclick });
      $('soTabs').hidden = nets.length < 2;
      $('soTabs').replaceChildren(...(S.by ? [h('span', { className: 'hint', textContent: 'Đang sửa bài của:' }), ...nets.map(n => tab(NET[n], n === S.cur, () => { this.stash(); this.load(n); })),
        tab('Dùng chung một bài', false, () => { if (confirm(`Dùng bài và bình luận của ${NET[S.cur]} cho mọi nơi? Bài riêng của các nơi khác sẽ mất.`)) this.split(false); })]
        : [h('span', { className: 'hint', textContent: 'Mọi nơi đang dùng chung một bài.' }), tab('Viết riêng từng nơi', false, () => { this.split(true); this.form(); })]));
    },
    async savePrompt(asNew) {
      const name = $('soPName').value.trim(), text = $('soPText').value.trim();
      if (!name || !text) return toast('Nhập tên và nội dung mẫu.');
      const id = asNew ? uid('pr') : this.prompt().id;
      S.prompts = asNew ? [...S.prompts, { id, name, text }] : S.prompts.map(p => p.id === id ? { id, name, text } : p);
      await DB.set(PROMPT_KEY, S.prompts); this.drawPrompt(id); toast('Đã lưu mẫu prompt.');
    },
    async dropPrompt() {
      if (S.prompts.length < 2) return toast('Cần giữ lại ít nhất một mẫu.');
      if (!confirm(`Xoá mẫu "${this.prompt().name}"?`)) return;
      S.prompts = S.prompts.filter(p => p.id !== this.prompt().id); await DB.set(PROMPT_KEY, S.prompts); this.drawPrompt(S.prompts[0].id);
    },
    async resetPrompts() {
      if (!confirm('Đưa các mẫu prompt về bản gốc? Mẫu bạn đã sửa hoặc thêm sẽ mất.')) return;
      S.prompts = PROMPTS; await DB.set(PROMPT_KEY, PROMPTS); this.drawPrompt('tang');
    },
    // ── Mặc định ──
    applyDefaults() {
      const d = S.defaults;
      for (const n of Object.keys(NET)) $('soOn' + n).checked = d.nets.includes(n) && !$('soOn' + n).disabled; // chưa kết nối (ô khoá) mà tích thì không bỏ tích được
      $('soAuto').checked = !!d.autoComment; $('soKind').value = d.kind === 'story' ? 'story' : 'feed';
      S.comments = d.comments?.length ? [...d.comments] : [''];
      if (S.by) for (const v of Object.values(S.by)) v.comments = [...S.comments];
      this.drawPrompt(d.prompt); this.drawComments();
    },
    async saveDefaults() {
      const comments = S.comments.map(t => t.trim()).filter(Boolean);
      S.defaults = { nets: this.picked(), autoComment: $('soAuto').checked, comments: comments.length ? comments : [''], prompt: $('soPrompt').value, kind: $('soKind').value };
      await DB.set(DEF_KEY, S.defaults); toast('Đã lưu làm mặc định.');
    },
    // ── Soạn bài ──
    drawComments() {
      $('soCm').replaceChildren(...S.comments.map((t, i) => h('div', { className: 'row', style: 'gap:6px;align-items:flex-start;margin-top:6px' },
        h('span', { className: 'hint', style: 'min-width:34px;padding-top:8px', textContent: `${i + 2}/${S.comments.length + 1}` }), // đánh số như chuỗi Threads: bài chính là 1
        h('textarea', { rows: 2, value: t, placeholder: i ? 'Phần nối tiếp…' : 'Bình luận đầu tiên, vd: link tài liệu, mã giảm giá…', 'aria-label': `Bình luận ${i + 1}`, style: 'flex:1', oninput: e => { S.comments[i] = e.target.value; this.form(); } }),
        S.comments.length > 1 ? h('button', { type: 'button', className: 'icon-btn', 'aria-label': `Bỏ bình luận ${i + 1}`, textContent: '×', onclick: () => { S.comments.splice(i, 1); this.drawComments(); } }) : null)));
      this.form();
    },
    picked() { return Object.keys(NET).filter(id => $('soOn' + id)?.checked); },
    form() {
      const nets = this.picked();
      if (S.by && nets.length && !nets.includes(S.cur)) { this.stash(); return this.load(nets[0]); } // nơi đang sửa vừa bị bỏ chọn
      this.drawTabs(nets);
      const on = $('soAuto').checked, story = nets.includes('instagram') && $('soKind').value === 'story';
      $('soKind').hidden = !nets.includes('instagram');
      $('soCm').querySelectorAll('textarea').forEach(t => { t.disabled = !on; }); $('soAddCm').disabled = !on;
      const pages = App.selected?.() || [];
      $('soPages').textContent = nets.includes('facebook') ? (pages.length ? `Facebook: ${pages.length} Page đang chọn (${pages.map(p => p.name).join(', ').slice(0, 120)})` : 'Facebook: chưa chọn Page nào ở thanh trên cùng.') : '';
      const longCm = on ? nets.filter(p => this.content(p).comments.some(t => t.trim().length > CLIMIT[p])).map(p => `${NET[p]}: có bình luận quá ${CLIMIT[p]} ký tự`) : [];
      $('soCount').textContent = [...nets.map(p => `${NET[p]}: ${this.netText(p, nets).length}/${LIMIT[p]}`), ...longCm, story && on ? 'Story Instagram không có bình luận' : ''].filter(Boolean).join(' · ');
      $('soFiles').replaceChildren(...S.files.map((f, i) => h('span', { className: 'chip' }, (isVideo(f) ? '🎬 ' : '🖼 ') + f.name.slice(0, 30) + ' ',
        h('button', { type: 'button', className: 'icon-btn', 'aria-label': 'Bỏ file', textContent: '×', onclick: () => { S.files.splice(i, 1); this.form(); } }))));
      $('soGo').textContent = ($('soAt').value ? 'Hẹn giờ' : 'Đăng ngay') + (nets.length > 1 ? ` lên ${nets.length} nơi` : '');
      this.saveDraft();
    },
    // Kiểm tra trước khi tải file / đăng, báo rõ theo từng nền tảng (máy chủ kiểm lại lần nữa).
    check(nets, text, comments, at) {
      const files = S.files, vids = files.filter(isVideo).length;
      if (!nets.length) return 'Chọn ít nhất một nơi đăng.';
      if (at && Date.parse(at) < Date.now() - 60e3) return 'Giờ đăng đã qua.';
      if (comments.length > MAX_CM) return `Tối đa ${MAX_CM} bình luận nối tiếp.`;
      for (const p of nets) {
        if (text.length > LIMIT[p]) return `${NET[p]} cho tối đa ${LIMIT[p]} ký tự (bài đang có ${text.length}). Rút ngắn bài hoặc bỏ chọn ${NET[p]}.`;
        const i = comments.findIndex(t => t.length > CLIMIT[p]); if (i >= 0) return `${NET[p]}: bình luận ${i + 1} dài ${comments[i].length} ký tự, tối đa ${CLIMIT[p]}.`;
      }
      if (nets.includes('facebook')) {
        if (!(App.selected?.() || []).length) return 'Facebook: chọn Page ở thanh trên cùng.';
        if (!text && !files.length) return 'Facebook cần chữ hoặc ảnh / video.';
        if (vids && files.length > 1) return 'Facebook: bài video chỉ đăng 1 video, không kèm ảnh. Bớt file hoặc bỏ chọn Facebook.';
        if (files.length > 10) return 'Facebook cho tối đa 10 ảnh mỗi bài.';
        if (at && Date.parse(at) < Date.now() + 600e3) return 'Facebook: giờ hẹn phải sau hiện tại ít nhất 10 phút.';
      }
      if (nets.includes('threads') && !text && !files.length) return 'Bài Threads cần chữ hoặc ảnh / video.';
      if (nets.includes('instagram')) {
        if (!files.length) return 'Instagram bắt buộc có ảnh hoặc video. Thêm file hoặc bỏ chọn Instagram.';
        if (files.length > 10) return 'Instagram cho tối đa 10 ảnh / video mỗi bài.';
        if ($('soKind').value === 'story' && files.length !== 1) return 'Story Instagram chỉ đăng 1 ảnh hoặc 1 video.';
      }
      return '';
    },
    async connect(p) {
      try { const { url } = await call('social_start', { provider: p }); window.open(url, '_blank', 'noopener'); }
      catch (e) { return toast(e.message, 7000); }
      toast(`Đăng nhập ${NET[p]} ở cửa sổ vừa mở, xong quay lại đây.`, 6000);
      const before = S.accounts.find(a => a.provider === p)?.expires_at;
      for (let i = 0; i < 45 && S.accounts.find(a => a.provider === p)?.expires_at === before; i++) { await sleep(4000); if (App.current() === 'social') await this.refresh(); }
    },
    // Chữ sẽ gửi lên p. Threads / Instagram: thêm sẵn dòng Zalo để đếm đúng giới hạn; Facebook thì App.publish tự thêm. Story không có chữ.
    netText(p, nets) {
      const t = this.content(p).text.trim();
      if (p === 'facebook' || !t && !S.files.length || p === 'instagram' && $('soKind').value === 'story') return t;
      return App.withZaloLine(t, p === 'threads' || !S.by && nets.includes('threads'));
    },
    async send(btn) {
      const nets = this.picked(), at = $('soAt').value ? new Date($('soAt').value).toISOString() : '';
      // Chụp bài của từng nơi trước khi gửi.
      const body = Object.fromEntries(nets.map(p => { const c = this.content(p); return [p, { text: this.netText(p, nets), comments: $('soAuto').checked ? c.comments.map(t => t.trim()).filter(Boolean) : [] }]; }));
      const bad = nets.length ? nets.map(p => this.check([p], body[p].text, body[p].comments, at)).find(Boolean) : 'Chọn ít nhất một nơi đăng.'; if (bad) return toast(bad, 8000);
      btn.disabled = true; $('soLog').replaceChildren();
      const log = (cls, msg, link) => $('soLog').append(h('div', { className: 'status ' + cls, textContent: msg }), link || '');
      let fails = 0;
      // Threads + Instagram: máy chủ đăng, rồi bình luận khi bài lên (kể cả bài hẹn giờ, app đóng vẫn chạy).
      const srv = nets.filter(n => SRV.includes(n));
      // Bài riêng thì gửi từng nơi, mỗi nơi tải file riêng: máy chủ xoá file ngay khi nơi đầu đăng xong.
      for (const group of S.by ? srv.map(p => [p]) : srv.length ? [srv] : []) {
        const { text, comments } = body[group[0]], names = group.map(p => NET[p]).join(' / ');
        let posting = false; // đã gửi lệnh đăng: rớt mạng từ đây thì máy chủ có thể đã đăng
        try {
          const media = []; for (const f of S.files) { btn.textContent = `Đang tải file ${media.length + 1}/${S.files.length}…`; media.push(await upload(f)); }
          btn.textContent = `Đang gửi ${names}…`;
          posting = true;
          const r = await call('social_post', { providers: group, text, media, kind: $('soKind').value, at, comments });
          for (const p of r.posts) {
            if (p.status === 'error') { fails++; log('err', `✗ ${NET[p.provider]}: ${p.error}`); continue; }
            $('soOn' + p.provider).checked = false; // bấm lại chỉ gửi nơi còn lỗi
            const cmErr = p.comment_state === 'error'; if (cmErr) fails++;
            const cm = p.comment_state === 'done' ? ', đã bình luận' : cmErr ? `, bình luận lỗi: ${p.comment_error}` : p.comment_state === 'pending' ? ', bình luận sẽ lên ngay sau bài' : '';
            log(cmErr ? 'pending' : 'ok', `✓ ${NET[p.provider]}: ${at ? 'đã hẹn ' + fmtTime(Date.parse(at)) : p.status === 'published' ? 'đã đăng' : 'Meta đang xử lý video, bài sẽ tự lên'}${cm}`,
              p.permalink ? h('a', { className: 'btn btn-sm btn-ghost', href: p.permalink, target: '_blank', rel: 'noopener', textContent: 'Xem ↗' }) : null);
          }
        } catch (e) {
          fails++; const lost = posting && LOST.test(e.message);
          if (lost) group.forEach(p => { $('soOn' + p).checked = false; });
          log('err', `✗ ${names}: ${lost ? 'mất kết nối lúc gửi, bài có thể đã lên. Xem danh sách bài bên dưới; chưa có thì chọn lại rồi đăng.' : e.message}`);
        }
      }
      // Facebook: đăng từ trình duyệt lên từng Page; bình luận ngay (đăng ngay) hoặc máy chủ giữ tới giờ (hẹn giờ).
      if (nets.includes('facebook')) try {
        const { text, comments } = body.facebook, key = [text, at, ...S.files.map(f => f.name + f.size)].join('|');
        if (S.fbDone.key !== key) S.fbDone = { key, ids: new Set() };
        const pages = (App.selected?.() || []).filter(p => !S.fbDone.ids.has(p.id)), when = at ? Math.floor(Date.parse(at) / 1000) : 0;
        const urls = await Promise.all(S.files.map(fileToDataUrl)), media = urls.length > 1 ? urls : urls[0] || '';
        for (const page of pages) {
          btn.textContent = `Đang gửi Facebook: ${page.name}…`;
          try {
            const res = await App.publish(page, text, media, when), id = res?.post_id || res?.id;
            S.fbDone.ids.add(page.id);
            let note = when ? 'đã hẹn ' + fmtTime(when * 1000) : 'đã đăng', cls = 'ok';
            if (comments.length && !id) { note += ', Facebook không trả mã bài nên chưa bình luận'; cls = 'pending'; fails++; }
            else if (comments.length && when) { try { await call('fb_comment_later', { pageId: String(page.id), postId: String(id), at, comments }); note += ', bình luận sẽ lên khi bài lên'; } catch (e) { note += `, chưa giữ được bình luận: ${e.message}`; cls = 'pending'; fails++; } }
            else if (comments.length) { let n = 0; try { for (const m of comments) { await api(`/${id}/comments`, { message: m }, 'POST', page.access_token); n++; } note += `, đã bình luận ${n} phần`; } catch (e) { note += `, bình luận ${n + 1} lỗi: ${e.message}`; cls = 'pending'; fails++; } }
            log(cls, `✓ Facebook · ${page.name}: ${note}`, id ? App.metaLink(when ? App.metaScheduledUrl(page.id) : App.metaPostUrl(id), when ? 'Xem lịch hẹn ↗' : 'Xem bài ↗') : null);
          } catch (e) { fails++; log('err', `✗ Facebook · ${page.name}: ${!e.code && LOST.test(e.message) ? 'mất kết nối, bài có thể đã lên. Kiểm tra Page trước khi bấm đăng lại.' : e.message}`); }
        }
        if ((App.selected?.() || []).every(p => S.fbDone.ids.has(p.id))) $('soOnfacebook').checked = false;
      } catch (e) { fails++; log('err', `✗ Facebook: ${e.message}`); }
      toast(fails ? 'Có chỗ chưa xong, xem các dòng dưới nút đăng. Bấm lại chỉ gửi nơi còn lỗi.' : at ? 'Đã hẹn giờ hết.' : 'Đã đăng hết.', fails ? 8000 : 4000);
      if (!fails) { S.by = null; S.fbDone = { key: '', ids: new Set() }; $('soText').value = ''; $('soIdea').value = ''; $('soAt').value = ''; S.files = []; DB.del(DRAFT_KEY).catch(() => {}); this.applyDefaults(); }
      btn.disabled = false; this.form(); this.refresh();
    },
    async refresh() {
      try { const r = await call('social_list'); S.accounts = r.accounts; S.posts = r.posts; S.fbComments = r.fbComments || []; }
      catch (e) { $('soAcc').replaceChildren(h('div', { className: 'status err', textContent: e.message })); return; }
      this.draw();
    },
    draw() {
      // Threads / Instagram chưa kết nối: bỏ chọn và khoá ô, ghi rõ để khỏi bấm đăng rồi mới báo lỗi.
      for (const p of SRV) { const on = S.accounts.some(a => a.provider === p), box = $('soOn' + p); box.disabled = !on; if (!on) box.checked = false;
        box.parentElement.lastChild.textContent = NET[p] + (on ? '' : ' (chưa kết nối, xem cuối trang)'); }
      this.form();
      $('soAcc').replaceChildren(...SRV.map(p => { const a = S.accounts.find(x => x.provider === p), name = NET[p];
        return h('div', { className: 'row', style: 'gap:8px;margin:6px 0' }, h('strong', { style: 'width:90px', textContent: name }),
          h('span', { className: 'grow ' + (a ? '' : 'muted'), textContent: a ? `@${a.username}${a.expires_at ? ` · token tới ${fmtTime(Date.parse(a.expires_at))}` : ''}` : 'Chưa kết nối' }),
          a ? h('button', { className: 'btn btn-ghost btn-sm', textContent: 'Ngắt', onclick: async () => { if (!confirm(`Ngắt ${name}? Bài hẹn chưa đăng sẽ báo lỗi.`)) return; try { await call('social_disconnect', { provider: p }); } catch (e) { toast(e.message, 6000); } this.refresh(); } }) : null,
          h('button', { className: 'btn btn-sm ' + (a ? 'btn-soft' : 'btn-primary'), textContent: a ? 'Kết nối lại' : 'Kết nối', onclick: () => this.connect(p) })); }));
      const cmLine = p => p.comment_state === 'done' ? `Bình luận: đã đăng ${(p.comment_ids || []).length} phần` : p.comment_state === 'pending' ? `Bình luận: ${(p.comments || []).length} phần chờ đăng${p.comment_error ? ' · ' + p.comment_error : ''}` : p.comment_state === 'error' ? `Bình luận lỗi: ${p.comment_error}` : '';
      $('soList').replaceChildren(...(S.posts.length ? S.posts.map(p => { const [label, tone] = ST[p.status] || [p.status, ''], cm = cmLine(p);
        return h('div', { className: 'item', style: 'cursor:default' }, h('div', { className: 'body' },
          h('div', { className: 'top' }, h('b', { textContent: NET[p.provider] + (p.kind === 'story' ? ' Story' : '') }), h('span', { className: 'time', textContent: fmtTime(Date.parse(p.publish_at)) })),
          h('div', { className: 'snippet', style: 'margin-top:3px', dataset: { noI18n: '' }, textContent: p.text || `(${(p.media || []).length} ảnh / video)` }),
          cm ? h('div', { className: 'hint', style: p.comment_state === 'error' ? red : '', textContent: cm }) : null,
          p.error ? h('div', { className: 'hint', style: red, textContent: p.error }) : null,
          h('div', { className: 'row', style: 'gap:4px;margin-top:6px' }, p.permalink ? h('a', { className: 'btn btn-sm btn-ghost', href: p.permalink, target: '_blank', rel: 'noopener', textContent: 'Xem ↗' }) : null,
            p.status === 'pending' ? h('button', { className: 'btn btn-sm btn-danger', textContent: 'Huỷ', onclick: async () => { try { await call('social_cancel', { id: p.id }); } catch (e) { toast(e.message, 6000); } this.refresh(); } }) : null)),
          h('span', { className: 'status ' + tone, textContent: label })); }) : [empty('Chưa có bài.')]));
      $('soFbCard').hidden = !S.fbComments.length;
      $('soFbList').replaceChildren(...S.fbComments.map(c => { const [label, tone] = ST[c.status] || [c.status, ''];
        return h('div', { className: 'item', style: 'cursor:default' }, h('div', { className: 'body' },
          h('div', { className: 'top' }, h('b', { textContent: App.pageById?.(c.page_id)?.name || 'Page ' + c.page_id }), h('span', { className: 'time', textContent: fmtTime(Date.parse(c.publish_at)) })),
          h('div', { className: 'snippet', dataset: { noI18n: '' }, textContent: (c.comments || []).join(' · ') }),
          c.error ? h('div', { className: 'hint', style: c.status === 'error' ? red : '', textContent: c.error }) : null),
          h('span', { className: 'status ' + tone, textContent: label })); }));
    }
  });
})();
