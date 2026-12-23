/* Nhóm tab "Tự động": cấu hình bot chạy trên máy chủ (bảng rules, flows, page_settings, logs, bot_orders của Supabase).
 * Máy chủ (server/fb-webhook.ts) đọc các bảng này mỗi khi Facebook báo tin nhắn / bình luận mới. */
(() => {
  const S = App.server, sb = () => S.sb, q = (...a) => S.q(...a);
  let flowsCache = [], connected = [];
  // Mạng / máy chủ lỗi lúc lưu: báo ra, không im lặng như đã lưu.
  const saving = fn => async e => { try { await fn(e); } catch (err) { toast(`Chưa lưu được: ${err.message}`, 6000); if (e?.target && 'disabled' in e.target) e.target.disabled = false; } };
  const loadShared = async () => {
    [flowsCache, connected] = await Promise.all([q(sb().from('flows').select('*').order('created_at')), q(sb().from('pages').select('id,name,picture'))]);
  };
  const pageName = id => id ? (App.pageById(id)?.name || connected.find(p => p.id === id)?.name || id) : 'Mọi Page';
  const scopeSelect = (value = '') => h('select', { name: 'page_id' }, h('option', { value: '', textContent: 'Mọi Page' }),
    ...[...new Map([...connected, ...App.selected().map(p => ({ id: String(p.id), name: p.name }))].map(p => [String(p.id), p])).values()].map(p => h('option', { value: p.id, textContent: p.name, selected: String(p.id) === String(value) })));
  const flowSelect = (name, value = '', none = '— không —') => h('select', { name }, h('option', { value: '', textContent: none }),
    ...flowsCache.map(f => h('option', { value: f.id, textContent: f.name, selected: f.id === value })));
  const lines = v => String(v || '').split('\n').map(s => s.trim()).filter(Boolean);
  const notConnected = () => connected.length ? null : h('div', { className: 'status pending', textContent: 'Chưa có Page nào kết nối với máy chủ: vào Quản lý › Cài đặt › Máy chủ bot › "Kết nối … Page".' });
  const tplInsert = async target => {
    const tpls = await App.templates.list();
    return h('select', { style: 'width:auto', onchange: e => { const t = tpls.find(x => x.id === e.target.value); if (t) target.value = t.content; e.target.value = ''; } },
      h('option', { value: '', textContent: 'Chèn mẫu tin…' }), ...tpls.map(t => h('option', { value: t.id, textContent: t.title })));
  };
  const panel = (id, render) => App.tab(id, {
    mount(el) { el.append(h('div', { id: id + 'Body' })); },
    async refresh() {
      const el = $(id + 'Body');
      if (S.gate(el)) return;
      await guard(el, async () => { await loadShared(); await render(el); });
    }
  });

  // Bot chạy trong app máy tính (js/local-bot.js): công tắc + trạng thái.
  const localBotCard = kind => {
    const B = App.localBot; if (!B) return null;
    const pages = App.selected();
    return h('div', { className: 'card' }, h('div', { className: 'row', style: 'gap:10px;align-items:center' },
      h('label', { className: 'row', style: 'gap:6px;font-weight:600' }, h('input', { type: 'checkbox', checked: B.on, onchange: e => { B.setOn(e.target.checked); toast(e.target.checked ? 'Đã bật bot trong app.' : 'Đã tắt bot trong app.'); } }), '🤖 Bot chạy trong app'),
      h('span', { className: 'hint grow', textContent: `${pages.length} Page đang chọn · ${kind === 'message' ? 'trả lời tin nhắn trong ~1 giây' : 'kiểm tra bình luận mới 90 giây/lần'}${B.status ? ' · ' + B.status : ''}` })),
      h('p', { className: 'hint', style: 'margin:6px 0 0', textContent: kind === 'message'
        ? 'Chạy khi app đang mở (kể cả lúc khoá), cho các Page đang chọn ở góc trên. Không cần Meta duyệt ứng dụng. Nút bấm của kịch bản được gửi thành danh sách đánh số — khách trả lời số hoặc tên mục. Bạn chat tay với khách thì bot im lặng với khách đó theo số phút ở Menu & lời chào.'
        : 'Chạy khi app đang mở, cho các Page đang chọn: ẩn bình luận có SĐT / link, tự thích, trả lời công khai và nhắn riêng theo quy tắc bên dưới. Không trả lời lại bình luận có từ trước khi mở app.' }));
  };
  // Thử từ khoá / bình luận: xem bot sẽ trả lời gì, không gửi đi đâu.
  function tester(rules, kind) {
    const text = h('input', { type: 'text', className: 'grow', placeholder: kind === 'message' ? 'Gõ thử tin khách nhắn, VD: like bao nhiêu shop' : 'Gõ thử bình luận của khách', 'aria-label': 'Câu thử', oninput: () => run() });
    const page = scopeSelect(App.selected()[0]?.id || ''); page.style.width = 'auto'; page.onchange = () => run();
    const out = h('div', { dataset: { noI18n: '' } });
    const run = () => { if (!text.value.trim()) return out.replaceChildren();
      const r = Pure.matchRule(rules, text.value, { pageId: page.value }), flow = r?.flow_id && flowsCache.find(f => f.id === r.flow_id);
      out.replaceChildren(...(!r ? [h('div', { className: 'status pending', textContent: kind === 'message' ? 'Không khớp từ khoá nào: bot dùng câu trả lời mặc định (nếu có) hoặc im lặng.' : 'Không khớp quy tắc nào: bot không trả lời.' })]
        : [h('div', { className: 'status ok', textContent: 'Khớp quy tắc: ' + (r.name || (r.keywords || []).join(', ') || 'mọi tin') }),
          ...lines(r.public_reply).map((l, i, a) => h('p', { textContent: `Trả lời công khai${a.length > 1 ? ` (ngẫu nhiên ${i + 1}/${a.length})` : ''}: ${l}` })),
          flow ? h('p', { textContent: `Chạy kịch bản "${flow.name}": ${App.flowStepLabel(flow.steps[0] || {})}` }) : r.reply ? h('p', { style: 'white-space:pre-wrap', textContent: (kind === 'message' ? 'Bot trả lời: ' : 'Nhắn riêng: ') + r.reply }) : null].filter(Boolean))); };
    return h('div', { className: 'card' }, h('div', { className: 'row', style: 'gap:8px;flex-wrap:wrap' }, h('strong', { textContent: kind === 'message' ? 'Thử từ khoá' : 'Thử bình luận' }), text, page), out);
  }
  App.flowStepLabel = s => [s.tpl ? 'Tin mẫu /' + s.tpl : '', String(s.text || '').trim().split('\n')[0], (s.cards || []).length ? '🃏 ' + s.cards.map(c => c.title).filter(Boolean).join(' · ') : ''].filter(Boolean).join(' · ') || 'Bước ' + (s.id || '');

  // ── Mẫu có sẵn (giống app Android: mobile/lib/flows.dart, botsettings.dart) ──
  const flowId = name => flowsCache.find(f => f.name === name)?.id || null;
  const START = 'Chào & chọn dịch vụ', PRICE = 'Bảng giá theo nền tảng', PAY = 'Hướng dẫn chuyển khoản', FIX = 'Bảo hành - đơn bị tụt', TIME = 'Hỏi thời gian chạy';
  const NV = 'Dạ nhân viên sẽ trả lời mình ngay khi có thể ạ 🙏 Mình cứ để lại tin nhắn nhé.', IMG = 'https://vanxharu.github.io/quan-ly-page/img/bot';
  const SELF = { title: '🛒 Tự đặt đơn', order: true };
  function priceSteps(first, tpl) {
    const nv = { title: 'Gặp nhân viên', next: 'nv' }, order = p => ({ title: 'Đặt đơn', order: true, ...(p ? { platform: p } : {}) });
    const plats = [['Facebook', 'facebook', 'Like, follow, view, mắt live, share, bình luận', 'bgfb', 'Facebook'], ['TikTok', 'tiktok', 'Follow, tim, view, mắt live, share', 'bgtt', 'TikTok'], ['Instagram', 'instagram', 'Follow, like, view reels', 'bgig', 'Instagram'],
      ['YouTube', 'youtube', 'Sub, view, like, giờ xem', 'bgyt', 'YouTube'], ['Combo 4 nền tảng', 'combo', 'Tư vấn combo FB + TikTok + IG + YouTube', 'combo', ''], ['Mắt Livestream', 'live', 'Mắt live giữ ổn định, không tụt', 'live', '']];
    return [{ id: first, ...(tpl ? { tpl } : {}), text: 'Mình chọn dịch vụ bên dưới để xem bảng giá nhé 👇', cards: [
        ...plats.map((p, i) => ({ title: p[0], subtitle: p[2], image: `${IMG}/${p[1]}.jpg`, buttons: [{ title: 'Xem bảng giá', next: 'bg' + (i + 1) }, order(p[4]), nv] })),
        { title: 'Cần tư vấn?', subtitle: 'Nhân viên trả lời ngay khi có thể', image: `${IMG}/support.jpg`, buttons: [SELF, nv] }] },
      ...plats.map((p, i) => ({ id: 'bg' + (i + 1), tpl: p[3], buttons: [order(p[4]), { title: 'Xem nền tảng khác', next: first }, nv] })), { id: 'nv', text: NV, buttons: [SELF] }];
  }
  const sampleFlows = async priceId => { const inv = (await DB.get('svcSettingsV1', {}))?.invoice || {}; return [{ name: START, steps: priceSteps('s1', 'chao') },
    { name: PAY, steps: [{ id: 's1', qr: true, text: `🏦 Thông tin chuyển khoản:\n${inv.acc ? `${App.services.bankName(inv.bin) || 'Ngân hàng'} · STK ${inv.acc}${inv.holder ? ' · ' + inv.holder : ''}` : 'Mình quét mã QR shop gửi kèm nhé.'}\n⚠️ Nội dung chuyển khoản BẮT BUỘC ghi đúng mã báo giá (dạng DVxxxxxx, có trong tin báo giá shop gửi). Ghi đúng mã thì tiền về là đơn tự chạy, không cần chờ shop xác nhận ạ.`,
        buttons: [{ title: 'Chưa có mã, đặt đơn', order: true }, { title: 'Đã chuyển rồi', next: 's3' }] },
      { id: 's3', text: 'Shop cảm ơn {tên} ạ ❤️ Tiền về đúng mã là đơn tự chạy, xong shop báo mình liền. Nếu quên ghi mã thì mình gửi shop ảnh chụp giao dịch nhé.' }] },
    { name: FIX, steps: [{ id: 's1', text: 'Dạ shop xin lỗi vì bất tiện ạ 🙏 Mình gửi shop link đơn (hoặc mã đơn) bị tụt nhé, shop kiểm tra và báo lại mình ngay.', ask: 'note', next: 's2' }, { id: 's2', text: 'Shop nhận rồi ạ ✅ Shop kiểm tra ngay, có kết quả shop báo mình liền nhé.' }] },
    { name: TIME, steps: [{ id: 's1', text: 'Dạ đơn thường bắt đầu sau 5–30 phút khi tiền về, tốc độ tuỳ dịch vụ (like/follow chạy dần cho tự nhiên, tránh bị Facebook quét). Xong shop tự nhắn mình ạ ✅', buttons: [{ title: 'Xem bảng giá', flow: priceId }, { title: 'Gặp nhân viên', next: 's2' }] }, { id: 's2', text: NV, buttons: [SELF] }] }]; };
  function sampleRules() {
    const start = flowId(START), price = flowId(PRICE); if (!start || !price) return null;
    const rule = (name, priority, keywords, reply, flow_id = null) => ({ kind: 'message', name, keywords, match: 'contains', reply, priority, enabled: true, flow_id });
    return [rule('Khách báo đã chuyển khoản', 6, ['đã chuyển', 'đã ck', 'ck rồi', 'chuyển rồi', 'chuyển khoản rồi', 'đã gửi tiền'], 'Shop cảm ơn mình ạ ❤️ Tiền về đúng mã DV… là đơn tự chạy, xong shop báo mình liền. Nếu quên ghi mã thì mình gửi shop ảnh chụp giao dịch nhé.'),
      rule('Hỏi cách chuyển khoản', 5, ['chuyển khoản', 'stk', 'số tài khoản', 'thanh toán', 'mã qr'], 'Dạ mình chuyển khoản theo QR trong tin báo giá, nội dung BẮT BUỘC ghi đúng mã DV… để đơn tự chạy ạ.', flowId(PAY)),
      rule('Bảo hành / đơn bị tụt', 4, ['bảo hành', 'bị tụt', 'tụt', 'rớt', 'giảm like', 'mất follow'], 'Dạ mình gửi shop link đơn bị tụt nhé, shop kiểm tra và báo lại mình ngay ạ 🙏', flowId(FIX)),
      rule('Hỏi thời gian chạy', 3, ['bao lâu', 'khi nào chạy', 'bao giờ', 'chạy chưa', 'lên chưa'], 'Dạ đơn thường bắt đầu sau 5–30 phút khi tiền về, xong shop tự nhắn mình ạ ✅', flowId(TIME)),
      rule('Muốn đặt đơn', 2, ['đặt đơn', 'lên đơn', 'tăng like', 'tăng follow', 'tăng view', 'tăng sub', 'mắt live', 'cần tăng'], 'Dạ mình chọn dịch vụ để đặt đơn nhé 👇', price),
      rule('Hỏi giá', 1, ['bảng giá', 'giá', 'bao nhiêu', 'nhiêu tiền', 'báo giá'], 'Dạ mình chọn dịch vụ để xem bảng giá nhé 👇', price)];
  }
  const sampleCommentRules = () => [{ kind: 'comment', name: 'Khách hỏi giá dưới bài', keywords: ['giá', 'bao nhiêu', 'nhiêu tiền', 'báo giá', 'check ib', 'inbox', 'ib mình', 'ib em', 'tư vấn'], match: 'contains', priority: 1, enabled: true, flow_id: flowId(PRICE),
      public_reply: 'Shop đã inbox báo giá cho {tên} rồi ạ, mình xem tin nhắn nhé ❤️\nDạ shop gửi giá vào tin nhắn cho {tên} rồi nha 📩\nShop nhắn riêng {tên} rồi ạ, mình check tin nhắn giúp shop nhé 🥰', reply: 'Chào {tên} 👋 Shop gửi mình bảng giá nè. Mình cần tăng dịch vụ nào thì nhắn shop ngay tại đây nhé ❤️' },
    { kind: 'comment', name: 'Mọi bình luận khác', keywords: [], match: 'contains', priority: 0, enabled: true, flow_id: null,
      public_reply: 'Cảm ơn {tên} đã quan tâm ạ, shop nhắn riêng mình rồi nhé ❤️\nShop đã inbox {tên} rồi ạ 📩\nDạ {tên} xem tin nhắn giúp shop nha 🥰', reply: 'Chào {tên} 👋 Shop đã nhận bình luận của mình. Mình cần tư vấn gì cứ nhắn shop ngay tại đây nhé ❤️' }];
  function sampleMenu() {
    const start = flowId(START), price = flowId(PRICE); if (!start || !price) return null;
    const staff = 'Dạ mình nhắn câu hỏi giúp shop, nhân viên trả lời ngay ạ 🙏', item = (title, f) => f ? { title, type: 'flow', value: f } : { title, type: 'reply', value: staff }, ask = (question, f) => f ? { question, flow_id: f } : { question, text: staff };
    return { greeting: 'Chào {{user_first_name}} 👋 Shop nhận tăng like, follow, view, mắt live Facebook, TikTok, Instagram, YouTube. Bấm Bắt đầu để xem giá & đặt đơn nhé!', welcome_flow_id: start,
      persistent_menu: [item('🛒 Đặt đơn', start), item('💰 Bảng giá', price), item('🏦 Chuyển khoản', flowId(PAY)), item('🛠️ Hỗ trợ đơn', flowId(FIX)), item('💬 Gặp nhân viên', null)],
      ice_breakers: [ask('Bảng giá thế nào?', price), ask('Tôi muốn đặt đơn', start), ask('Cách chuyển khoản?', flowId(PAY)), ask('Bao lâu đơn chạy?', flowId(TIME))] };
  }

  // ── Quy tắc (dùng chung cho từ khoá tin nhắn và bình luận) ──
  const runFlow = flowId => (page, me) => App.fbAdmin('run_flow', { pageId: page.id, psid: me.psid, flowId });
  // Gửi thử một quy tắc từ khoá: chạy kịch bản, hoặc gửi đúng câu trả lời + nút + ảnh như bot.
  const testRule = r => r.flow_id ? runFlow(r.flow_id) : async (page, me) => {
    const quick_replies = (r.quick_replies || []).map(q => ({ content_type: 'text', title: q.title, payload: q.payload }));
    if (r.reply) for (const [i, text, all] of App.splitText(App.resolveVars(r.reply, { name: me.name, pageName: page.name })).map((t, i, l) => [i, t, l])) await App.testMessage(page, me, { text, ...(quick_replies.length && i === all.length - 1 ? { quick_replies } : {}) });
    if (r.image_url) await App.testMessage(page, me, { attachment: { type: 'image', payload: { url: r.image_url } } });
  };
  function ruleList(el, kind, rerender) {
    let editing = null;
    const draw = async () => {
      const rules = await q(sb().from('rules').select('*').eq('kind', kind).order('priority', { ascending: false }).order('created_at'));
      const box = h('div', {});
      el.replaceChildren(...[localBotCard(kind), kind === 'message' && App.selected().length && !App.localBot ? routingCard(App.selected()) : null, App.localBot ? null : notConnected(), box].filter(Boolean));
      box.append(
        h('div', { className: 'toolbar' }, h('h3', { className: 'card-title grow', textContent: kind === 'message' ? `Quy tắc trả lời tin nhắn (${rules.length})` : `Quy tắc trả lời bình luận (${rules.length})` }),
          h('button', { className: 'btn btn-soft', textContent: kind === 'message' ? '+ Từ khoá mẫu' : '+ Mẫu trả lời bình luận', onclick: saving(async () => {
            const all = kind === 'message' ? sampleRules() : sampleCommentRules(); if (!all) return toast('Tạo 5 kịch bản mẫu ở tab Kịch bản trước, từ khoá mẫu chạy các kịch bản đó.', 6000);
            const add = all.filter(s => !rules.some(r => r.name === s.name)); if (!add.length) return toast('Đã có đủ quy tắc mẫu.');
            if (!confirm(`Thêm ${add.length} quy tắc mẫu cho Mọi Page và bật ngay?\n${add.map(r => '• ' + r.name).join('\n')}`)) return;
            await q(sb().from('rules').insert(add)); toast(`Đã thêm ${add.length} quy tắc.`); draw(); }) }),
          h('button', { className: 'btn btn-primary', textContent: '+ Quy tắc mới', onclick: () => { editing = {}; draw(); } })),
        rules.length ? tester(rules, kind) : '',
        editing ? await editor(editing) : '',
        rules.length ? h('div', { className: 'card scroll' }, h('table', {},
          h('thead', {}, h('tr', {}, ...['Tên', 'Từ khoá', 'Page', kind === 'message' ? 'Trả lời' : 'Công khai / Nhắn riêng', 'Lượt', 'Bật', ''].map((t, i) => h('th', { className: i < 4 ? 'left' : '', textContent: t })))),
          h('tbody', {}, ...rules.map(r => h('tr', {},
            h('td', { className: 'left', textContent: r.name || '—' }),
            h('td', { className: 'left' }, (r.keywords || []).length ? h('div', { className: 'tags' }, ...r.keywords.map(k => h('span', { className: 'tag', textContent: k }))) : h('span', { className: 'hint', textContent: kind === 'message' ? 'mọi tin' : 'mọi bình luận' })),
            h('td', { className: 'left', textContent: pageName(r.page_id) + (r.post_id ? ` · bài ${r.post_id}` : '') }),
            h('td', { className: 'left', textContent: (r.flow_id ? `▶ ${flowsCache.find(f => f.id === r.flow_id)?.name || 'kịch bản'}` : '') + [r.public_reply, r.reply].filter(Boolean).join(' / ').slice(0, 90) }),
            h('td', { textContent: r.hits }),
            h('td', {}, h('input', { type: 'checkbox', checked: r.enabled, onchange: async e => {
              const on = e.target.checked;
              try { await q(sb().from('rules').update({ enabled: on }).eq('id', r.id)); toast(on ? 'Đã bật quy tắc.' : 'Đã tắt quy tắc.'); }
              catch (err) { e.target.checked = !on; toast(`Chưa lưu được: ${err.message}`, 6000); }
            } })),
            h('td', {}, kind === 'message' ? App.testButton(() => r.page_id ? [App.pageById(r.page_id)].filter(Boolean) : App.selected(), testRule(r)) : null,
              h('button', { className: 'btn btn-ghost btn-sm', textContent: 'Sửa', onclick: () => { editing = r; draw(); } }),
              h('button', { className: 'btn btn-danger btn-sm', style: 'margin-left:4px', textContent: 'Xoá', onclick: saving(async () => {
                if (!confirm('Xoá quy tắc này?')) return; await q(sb().from('rules').delete().eq('id', r.id)); draw();
              }) }))))))) : empty(kind === 'message' ? 'Chưa có quy tắc. Ví dụ: từ khoá "giá, bao nhiêu" → gửi bảng giá.' : 'Chưa có quy tắc. Ví dụ: mọi bình luận → trả lời "Shop đã inbox bạn ạ" + nhắn riêng bảng giá.'));
    };
    async function editor(r) {
      const reply = h('textarea', { name: 'reply', value: r.reply || '', placeholder: kind === 'message' ? 'Nội dung bot gửi. Dùng được {tên}, {tên_khách}.' : 'Tin nhắn riêng gửi vào Messenger người bình luận (để trống = không nhắn).' });
      const form = h('form', { className: 'card', onsubmit: saving(async e => {
        e.preventDefault(); const f = new FormData(form);
        const row = { kind, name: String(f.get('name')).trim(), keywords: String(f.get('keywords')).split(',').map(s => s.trim()).filter(Boolean),
          match: f.get('match'), page_id: f.get('page_id') || null, reply: String(f.get('reply')), flow_id: f.get('flow_id') || null,
          image_url: String(f.get('image_url') || '').trim(), priority: Number(f.get('priority')) || 0, enabled: !!f.get('enabled'),
          quick_replies: lines(f.get('quick')).map(t => ({ title: t.slice(0, 20), payload: `TEXT:${t}` })),
          ...(kind === 'comment' ? { public_reply: String(f.get('public_reply')), post_id: String(f.get('post_id') || '').trim() || null } : {}) };
        if (!row.reply && !row.flow_id && !row.public_reply) return toast('Cần nội dung trả lời hoặc kịch bản.');
        if (r.id) await q(sb().from('rules').update(row).eq('id', r.id)); else await q(sb().from('rules').insert(row));
        editing = null; toast('Đã lưu quy tắc. Bot dùng ngay, không cần tải lại.'); draw();
      }) },
        h('div', { className: 'card-head' }, h('h3', { className: 'card-title', textContent: r.id ? 'Sửa quy tắc' : 'Quy tắc mới' })),
        h('div', { className: 'form-grid' },
          h('label', { className: 'field' }, 'Tên quy tắc', h('input', { type: 'text', name: 'name', value: r.name || '', placeholder: 'VD: Hỏi giá' })),
          h('label', { className: 'field' }, 'Từ khoá (cách nhau dấu phẩy, trống = tất cả)', h('input', { type: 'text', name: 'keywords', value: (r.keywords || []).join(', '), placeholder: 'giá, bao nhiêu, bảng giá' })),
          h('label', { className: 'field' }, 'Cách khớp', h('select', { name: 'match' }, h('option', { value: 'contains', textContent: 'Có chứa từ khoá' }), h('option', { value: 'exact', textContent: 'Đúng nguyên câu', selected: r.match === 'exact' }))),
          h('label', { className: 'field' }, 'Áp dụng cho', scopeSelect(r.page_id || '')),
          kind === 'comment' ? h('label', { className: 'field' }, 'ID bài viết (trống = mọi bài)', h('input', { type: 'text', name: 'post_id', value: r.post_id || '', placeholder: 'VD: 1234567890_9876543210' })) : null,
          kind === 'comment' ? h('label', { className: 'field wide' }, 'Trả lời công khai dưới bình luận (mỗi dòng 1 câu, bot chọn ngẫu nhiên; trống = không trả lời)', h('textarea', { name: 'public_reply', value: r.public_reply || '', placeholder: 'Shop đã inbox {tên} rồi ạ ❤️\nDạ {tên} xem tin nhắn giúp shop nha 📩' })) : null,
          h('label', { className: 'field wide' }, kind === 'message' ? 'Bot trả lời' : 'Nhắn riêng (Facebook cho 1 tin trong 7 ngày kể từ bình luận)', reply),
          h('label', { className: 'field' }, 'Hoặc chạy kịch bản', flowSelect('flow_id', r.flow_id || '')),
          h('label', { className: 'field' }, 'Nút trả lời nhanh (mỗi dòng một nút)', h('textarea', { name: 'quick', value: (r.quick_replies || []).map(x => x.title).join('\n'), style: 'min-height:60px', placeholder: 'Đặt hàng\nXem thêm' })),
          kind === 'message' ? h('label', { className: 'field' }, 'Link ảnh gửi kèm (tuỳ chọn)', h('input', { type: 'url', name: 'image_url', value: r.image_url || '', placeholder: 'https://…' })) : null,
          h('label', { className: 'field' }, 'Ưu tiên (số lớn khớp trước)', h('input', { type: 'number', name: 'priority', value: r.priority || 0 })),
          h('label', { className: 'row', style: 'gap:6px' }, h('input', { type: 'checkbox', name: 'enabled', checked: r.enabled !== false }), 'Bật')),
        h('div', { className: 'row section-gap' }, h('button', { className: 'btn btn-primary', textContent: 'Lưu quy tắc' }), await tplInsert(reply),
          h('button', { type: 'button', className: 'btn btn-ghost', textContent: 'Huỷ', onclick: () => { editing = null; draw(); } })));
      return form;
    }
    return draw();
  }

  panel('botrules', el => ruleList(el, 'message'));

  panel('botcomments', async el => {
    const settings = await q(sb().from('page_settings').select('*'));
    const top = h('div', { className: 'card' }, h('div', { className: 'card-head' }, h('h3', { className: 'card-title', textContent: 'Với mọi bình luận (các Page đang chọn)' })));
    const rows = App.localBot ? App.selected() : App.selected().filter(p => connected.some(c => c.id === p.id));
    // Page chưa có dòng cài đặt (vừa kết nối) thì update không ghi gì: dùng upsert theo page_id.
    const toggle = (s, key, label, pageId) => h('label', { className: 'row', style: 'gap:4px' }, h('input', { type: 'checkbox', checked: !!s[key], onchange: async e => {
      const on = e.target.checked;
      // Chưa có dòng: máy chủ đang coi như tắt hết, nên ghi rõ các giá trị tắt (mặc định của bảng là bật, sẽ tự bật bot và ẩn bình luận).
      const base = s.page_id ? {} : { bot_enabled: false, hide_phone: false, hide_link: false, like_comments: false };
      try { await q(sb().from('page_settings').upsert({ ...base, page_id: pageId, [key]: on, updated_at: new Date().toISOString() }, { onConflict: 'page_id' })); Object.assign(s, base, { page_id: pageId, [key]: on }); toast('Đã lưu.'); }
      catch (err) { e.target.checked = !on; toast(`Chưa lưu được: ${err.message}`, 6000); }
    } }), label);
    top.append(rows.length ? h('div', { style: 'display:grid;gap:6px' }, ...rows.map(p => { const s = settings.find(x => x.page_id === p.id) || {};
      return h('div', { className: 'row', style: 'gap:14px' }, h('span', { className: 'row grow', style: 'gap:6px' }, App.avatar(p.name, App.pageAvatarUrl(p), 22), p.name),
        toggle(s, 'hide_phone', 'Ẩn bình luận có SĐT', p.id), toggle(s, 'hide_link', 'Ẩn bình luận có link', p.id), toggle(s, 'like_comments', 'Tự thích', p.id)); }))
      : h('p', { className: 'hint', textContent: 'Không có Page đang chọn nào đã kết nối máy chủ.' }));
    const list = h('div', { className: 'section-gap' }), onServer = App.selected().filter(p => connected.some(c => c.id === p.id));
    el.replaceChildren(...[top, onServer.length ? bannedWords(onServer) : null, list].filter(Boolean));
    await ruleList(list, 'comment');
    list.append(h('p', { className: 'hint', textContent: 'Mỗi người chỉ được bot trả lời 1 lần trên mỗi bài (bình luận thêm không bị trả lời lặp). Bình luận ẩn chỉ người viết và bạn bè họ thấy.' }));
  });

  // Từ cấm: bình luận chứa từ này bị máy chủ ẩn. Danh sách riêng từng Page.
  function bannedWords(pages) {
    const sel = h('select', { style: 'width:auto', 'aria-label': 'Page', onchange: () => show() }, ...pages.map(p => h('option', { value: p.id, textContent: p.name })));
    const ta = h('textarea', { rows: 4, placeholder: 'lừa đảo\nshop khác rẻ hơn', disabled: true, 'aria-label': 'Từ cấm' }), all = h('input', { type: 'checkbox' }), words = {};
    const show = () => { ta.value = (words[sel.value] || []).join('\n'); };
    const save = h('button', { type: 'button', className: 'btn btn-primary btn-sm', textContent: 'Lưu từ cấm', disabled: true, onclick: saving(async e => {
      e.target.disabled = true; const list = lines(ta.value.replace(/,/g, '\n'));
      for (const id of all.checked ? pages.map(p => p.id) : [sel.value]) { await App.fbAdmin('bot_settings', { pageId: id, set: { hide_words: list } }); words[id] = list; }
      e.target.disabled = false; toast('Đã lưu từ cấm.'); }) });
    // Chưa đọc được danh sách đang có thì khoá ô nhập, tránh lưu đè bằng danh sách trống.
    const state = h('span', { className: 'hint', textContent: 'Đang đọc…' });
    App.fbAdmin('bot_settings').then(r => { for (const s of r.settings || []) words[s.page_id] = s.hide_words || []; ta.disabled = save.disabled = false; state.textContent = ''; show(); }, e => { state.textContent = 'Chưa đọc được từ cấm: ' + e.message; });
    return h('div', { className: 'card section-gap' }, h('div', { className: 'row', style: 'gap:8px' }, h('h3', { className: 'card-title grow', textContent: 'Từ cấm (mỗi dòng 1 từ): bình luận có từ này tự bị ẩn' }), sel), ta,
      h('div', { className: 'row', style: 'gap:10px;margin-top:6px' }, save, pages.length > 1 ? h('label', { className: 'row', style: 'gap:4px' }, all, `Dùng cho cả ${pages.length} Page`) : null, state));
  }

  // ── Kịch bản ──────────────────────────────────────────────
  // Shop bán dịch vụ tăng tương tác: không hỏi tên/SĐT/địa chỉ; nút Đặt đơn để bot tự hỏi dịch vụ, gói, link, số lượng rồi báo giá + QR.
  const SAMPLE = () => ({ name: 'Chào & đặt dịch vụ', steps: [
    { id: 's1', text: 'Chào {tên} 👋 Shop nhận tăng like, follow, view, mắt live… Mình cần dịch vụ nào ạ?', buttons: [{ title: 'Xem bảng giá', next: 's2' }, { title: 'Đặt đơn', order: true }, { title: 'Gặp nhân viên', next: 's3' }] },
    { id: 's2', text: 'Bảng giá của shop: …(sửa nội dung ở đây)…', buttons: [{ title: 'Đặt đơn', order: true }] },
    { id: 's3', text: 'Dạ mình gửi shop link + dịch vụ cần tăng nhé, nhân viên báo giá ngay ạ 🙏' }] });
  let editingFlow = null;
  panel('botflows', async function draw(el) {
    const body = h('div', {});
    el.replaceChildren(body);
    body.append(h('div', { className: 'toolbar' }, h('h3', { className: 'card-title grow', textContent: `Kịch bản (${flowsCache.length})` }),
      h('button', { className: 'btn btn-soft', textContent: '+ 5 kịch bản mẫu', onclick: saving(async e => {
        const miss = [PRICE, START, PAY, FIX, TIME].filter(n => !flowId(n)); if (!miss.length) return toast('Đã có đủ 5 kịch bản mẫu.');
        if (!confirm(`Tạo ${miss.length} kịch bản mẫu?\n${miss.map(n => '• ' + n).join('\n')}\n\nBảng giá dùng các mẫu tin /bgfb /bgtt /bgig /bgyt /combo /live, lời chào dùng /chao.`)) return;
        const btn = e.target; btn.disabled = true;
        // Bảng giá tạo trước để kịch bản khác trỏ tới.
        if (!flowId(PRICE)) { await q(sb().from('flows').insert({ name: PRICE, steps: priceSteps('s1') })); await loadShared(); }
        const rest = (await sampleFlows(flowId(PRICE))).filter(f => !flowId(f.name)); if (rest.length) await q(sb().from('flows').insert(rest));
        await loadShared(); toast('Đã tạo kịch bản mẫu.'); draw(el); }) }),
      h('button', { className: 'btn btn-soft', textContent: '+ Tạo từ mẫu "Chào & đặt dịch vụ"', onclick: () => { editingFlow = SAMPLE(); draw(el); } }),
      h('button', { className: 'btn btn-primary', textContent: '+ Kịch bản trống', onclick: () => { editingFlow = { name: '', steps: [{ id: 's1', text: '' }] }; draw(el); } })));
    if (editingFlow) body.append(flowEditor(editingFlow, async () => { editingFlow = null; await loadShared(); draw(el); }));
    body.append(flowsCache.length ? h('div', { className: 'tpl-cards' }, ...flowsCache.map(f => h('div', { className: 'tpl-card' },
      h('strong', { textContent: f.name }), h('div', { className: 'hint', textContent: `${f.steps.length} bước · ${f.steps.filter(s => s.ask).map(s => ({ name: 'tên', phone: 'SĐT', address: 'địa chỉ' })[s.ask]).join(', ') || 'không hỏi thông tin'}${f.steps.some(s => s.action === 'order') ? ' · tạo đơn' : ''}` }),
      h('div', { className: 'content', textContent: f.steps[0]?.text || App.flowStepLabel(f.steps[0] || {}) }),
      h('div', { className: 'actions' }, h('button', { className: 'btn btn-ghost btn-sm', textContent: 'Sửa', onclick: () => { editingFlow = structuredClone(f); draw(el); scrollTo({ top: 0, behavior: 'smooth' }); } }),
        App.testButton(App.selected, runFlow(f.id)),
        h('button', { className: 'btn btn-danger btn-sm', textContent: 'Xoá', onclick: saving(async () => {
          // Quy tắc đang chạy kịch bản này sẽ trỏ vào kịch bản không còn: báo trước và gỡ liên kết để bot không im lặng.
          const using = await q(sb().from('rules').select('id,name').eq('flow_id', f.id));
          if (!confirm(`Xoá kịch bản "${f.name}"?${using.length ? `\n${using.length} quy tắc đang dùng kịch bản này (${using.map(r => r.name || 'không tên').join(', ')}) sẽ bị gỡ kịch bản.` : ''}`)) return;
          if (using.length) await q(sb().from('rules').update({ flow_id: null }).eq('flow_id', f.id));
          await q(sb().from('flows').delete().eq('id', f.id)); await loadShared(); draw(el);
        }) })))))
      : empty('Chưa có kịch bản. Bấm "Tạo từ mẫu" để có sẵn luồng chào khách → bảng giá → Đặt đơn (bot báo giá + QR).'));
  });
  function flowEditor(f, done) {
    const wrap = h('div', { className: 'card' }); let tpls = [];
    App.templates.list().then(l => { tpls = l.map(t => String(t.shortcut || '').replace(/^\//, '')).filter(Boolean); draw(); }).catch(() => {});
    const draw = () => {
      const ids = f.steps.map(s => s.id);
      const stepSel = (value, onchange, none = '— kết thúc —') => h('select', { style: 'width:auto', onchange: e => onchange(e.target.value) },
        h('option', { value: '', textContent: none }), ...ids.map(id => h('option', { value: id, textContent: `Bước ${id}`, selected: id === value })));
      // Các nút của một bước hoặc một thẻ.
      const btnRows = (o, max) => [...(o.buttons || []).map((b, j) => h('div', { className: 'meta' }, '🔘',
        h('input', { type: 'text', value: b.title, placeholder: 'Chữ trên nút (≤ 20 ký tự)', maxLength: 20, style: 'width:170px', oninput: e => { b.title = e.target.value; } }),
        h('select', { style: 'width:auto', onchange: e => { const k = e.target.value; delete b.next; delete b.url; delete b.flow; delete b.order; delete b.platform; if (k === 'url') b.url = 'https://'; if (k === 'order') b.order = true; if (k === 'flow') b.flow = ''; draw(); } },
          ...[['step', 'sang bước', b.url == null && b.flow == null && !b.order], ['url', 'mở link', b.url != null], ['flow', 'chạy kịch bản khác', b.flow != null], ['order', 'Đặt đơn (bot báo giá)', !!b.order]].map(([v, t, on]) => h('option', { value: v, textContent: t, selected: on }))),
        b.order ? null : b.url != null ? h('input', { type: 'url', value: b.url, style: 'width:200px', oninput: e => { b.url = e.target.value; } })
          : b.flow != null ? (() => { const sel = flowSelect('f', b.flow, '— chọn kịch bản —'); sel.style.width = 'auto'; sel.onchange = e => { b.flow = e.target.value; }; return sel; })() : stepSel(b.next, v => { b.next = v || undefined; }, '— chọn bước —'),
        h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: '×', onclick: () => { o.buttons.splice(j, 1); draw(); } }))),
        (o.buttons || []).length < max ? h('button', { type: 'button', className: 'btn btn-ghost btn-sm', style: 'justify-self:start', textContent: '+ Nút bấm', onclick: () => { (o.buttons ||= []).push({ title: '' }); draw(); } }) : null];
      wrap.replaceChildren(
        h('div', { className: 'card-head' }, h('h3', { className: 'card-title', textContent: f.id ? 'Sửa kịch bản' : 'Kịch bản mới' })),
        h('label', { className: 'field' }, 'Tên kịch bản', h('input', { type: 'text', value: f.name, oninput: e => { f.name = e.target.value; } })),
        ...f.steps.map((s, i) => h('div', { className: 'qitem', style: 'grid-template-columns:auto minmax(0,1fr) auto;margin-top:10px' },
          h('span', { className: 'badge', textContent: s.id }),
          h('div', { style: 'display:grid;gap:6px' },
            h('textarea', { value: s.text || '', placeholder: 'Bot nói gì ở bước này? Dùng {tên} để gọi tên khách.', style: 'min-height:56px', oninput: e => { s.text = e.target.value; } }),
            h('div', { className: 'meta' },
              h('label', { className: 'row', style: 'gap:4px' }, 'Hỏi khách:', h('select', { style: 'width:auto', onchange: e => { s.ask = e.target.value || undefined; draw(); } },
                ...[['', 'không hỏi'], ['name', 'tên'], ['phone', 'SĐT'], ['address', 'địa chỉ'], ['note', 'ghi chú']].map(([v, t]) => h('option', { value: v, textContent: t, selected: (s.ask || '') === v })))),
              h('label', { className: 'row', style: 'gap:4px' }, s.ask ? 'Trả lời xong sang:' : 'Rồi sang:', stepSel(s.next, v => { s.next = v || undefined; })),
              h('label', { className: 'row', style: 'gap:4px' }, h('input', { type: 'checkbox', checked: s.action === 'order', onchange: e => { s.action = e.target.checked ? 'order' : undefined; } }), 'Tạo đơn ở bước này'),
              h('input', { type: 'url', placeholder: 'Link ảnh (tuỳ chọn)', value: s.image || '', style: 'width:180px', oninput: e => { s.image = e.target.value.trim() || undefined; } }),
              h('label', { className: 'row', style: 'gap:4px', title: 'Bot gửi mẫu tin có sẵn (cả ảnh) ở bước này' }, 'Gửi mẫu tin:', h('select', { style: 'width:auto', onchange: e => { s.tpl = e.target.value || undefined; } }, ...[...new Set(['', s.tpl || '', ...tpls])].map(v => h('option', { value: v, textContent: v ? '/' + v : 'không', selected: v === (s.tpl || '') })))),
              h('label', { className: 'row', style: 'gap:4px' }, h('input', { type: 'checkbox', checked: !!s.qr, onchange: e => { s.qr = e.target.checked || undefined; } }), 'Gửi kèm QR chuyển khoản')),
            ...(s.cards || []).map((c, k) => h('div', { className: 'card', style: 'display:grid;gap:6px;padding:10px' },
              h('div', { className: 'meta' }, '🃏', h('input', { type: 'text', value: c.title || '', maxLength: 80, placeholder: 'Tên thẻ', style: 'width:170px', oninput: e => { c.title = e.target.value; } }),
                h('input', { type: 'text', value: c.subtitle || '', maxLength: 80, placeholder: 'Mô tả ngắn', style: 'width:220px', oninput: e => { c.subtitle = e.target.value; } }),
                h('input', { type: 'url', value: c.image || '', placeholder: 'Link ảnh thẻ', style: 'width:200px', oninput: e => { c.image = e.target.value.trim() || undefined; } }),
                h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: 'Bỏ thẻ', onclick: () => { s.cards.splice(k, 1); if (!s.cards.length) delete s.cards; draw(); } })),
              ...btnRows(c, 3))),
            ...(s.ask ? [] : btnRows(s, 13)),
            !s.ask && (s.cards || []).length < 10 ? h('button', { type: 'button', className: 'btn btn-ghost btn-sm', style: 'justify-self:start', textContent: '+ Thẻ có ảnh', onclick: () => { (s.cards ||= []).push({ title: '', buttons: [] }); draw(); } }) : null),
          h('button', { type: 'button', className: 'btn btn-danger btn-sm', textContent: 'Xoá bước', disabled: f.steps.length < 2, onclick: () => { f.steps.splice(i, 1); draw(); } }))),
        h('div', { className: 'row section-gap' },
          h('button', { type: 'button', className: 'btn btn-ghost', textContent: '+ Thêm bước', onclick: () => {
            let n = f.steps.length + 1; while (ids.includes('s' + n)) n++; f.steps.push({ id: 's' + n, text: '' }); draw();
          } }),
          h('span', { className: 'grow' }),
          h('button', { type: 'button', className: 'btn btn-ghost', textContent: 'Huỷ', onclick: () => done() }),
          h('button', { type: 'button', className: 'btn btn-primary', textContent: 'Lưu kịch bản', onclick: saving(async () => {
            if (!f.name.trim()) return toast('Đặt tên kịch bản.');
            const named = o => ({ ...o, buttons: (o.buttons || []).filter(b => b.title) });
            const steps = f.steps.map(s => ({ ...named(s), ...(s.cards ? { cards: s.cards.map(named) } : {}) })), btns = s => [...s.buttons, ...(s.cards || []).flatMap(c => c.buttons)];
            if (steps.some(s => (s.cards || []).some(c => !String(c.title || '').trim()))) return toast('Có thẻ chưa có tên.');
            if (steps.some(s => btns(s).some(b => !b.url && !b.next && !b.order && !b.flow))) return toast('Có nút chưa chọn bước đích.');
            // Bước vừa xoá có thể vẫn được bước/nút khác trỏ tới: bot sẽ dừng giữa chừng.
            const known = new Set(steps.map(s => s.id));
            const broken = steps.filter(s => (s.next && !known.has(s.next)) || btns(s).some(b => b.next && !known.has(b.next))).map(s => s.id);
            if (broken.length) return toast(`Bước ${broken.join(', ')} đang trỏ tới bước đã xoá: chọn lại bước đích.`, 6000);
            if (steps.some(s => !String(s.text || '').trim() && !s.tpl && !s.cards?.length)) return toast('Có bước chưa có nội dung bot nói.');
            if (steps.some(s => btns(s).some(b => b.url && !/^https?:\/\/\S+\.\S+/.test(b.url)))) return toast('Có nút "mở link" chưa có link hợp lệ.');
            const row = { name: f.name.trim(), steps };
            if (f.id) await q(sb().from('flows').update(row).eq('id', f.id)); else await q(sb().from('flows').insert(row));
            toast('Đã lưu kịch bản.'); done();
          }) })),
        h('p', { className: 'hint', textContent: '≤ 3 nút: hiện dạng nút bấm (có thể mở link). Nhiều hơn: hiện dạng nút trả lời nhanh. Bước có "Hỏi khách" sẽ chờ khách gõ trả lời; SĐT sai định dạng bot hỏi lại.' }));
    };
    draw();
    return wrap;
  }

  // ── Áp Menu & lời chào lên Messenger (làm ngay trên web bằng token Page vừa đăng nhập) ──
  // Facebook: lệnh xoá chỉ nhận tên viết hoa (PERSISTENT_MENU, ICE_BREAKERS…) và không có GREETING; menu cố định cần app là
  // "ứng dụng chính" của Page. Lỗi menu không được làm hỏng lời chào, nút Bắt đầu và câu hỏi gợi ý.
  const NOT_PRIMARY = /ứng dụng chính|primary|default app|chưa đặt ứng dụng|not.*(primary|default).*app|thread owner/i;
  const menuAction = (m, max) => m.type === 'url' ? { type: 'web_url', title: Pure.noWarrantyTitle(m.title).slice(0, max), url: m.value.trim() } : { type: 'postback', title: Pure.noWarrantyTitle(m.title).slice(0, max), payload: m.type === 'flow' ? `FLOW:${m.value}` : m.type === 'reply' ? `REPLY:${m.value.slice(0, 990)}` : `TEXT:${m.value || m.title}` };
  const icePayload = q => q.flow_id ? `FLOW:${q.flow_id}` : q.text ? `REPLY:${q.text.slice(0, 990)}` : `TEXT:${q.question}`;
  // Tin thử của menu cố định (tin nút, tối đa 3 nút một tin, tên nút ≤ 20 ký tự; bỏ link sai vì Facebook từ chối cả tin) và câu hỏi gợi ý (nút trả lời nhanh).
  App.menuTestMessages = s => {
    const items = (s.persistent_menu || []).filter(m => m.title && m.value && (m.type !== 'url' || /^https?:\/\/\S+$/i.test(m.value.trim()))), ice = (s.ice_breakers || []).filter(q => q.question), out = [];
    for (let i = 0; i < items.length; i += 3) out.push({ attachment: { type: 'template', payload: { template_type: 'button', text: i ? '[Thử] Menu (tiếp)' : '[Thử] Menu cố định', buttons: items.slice(i, i + 3).map(m => menuAction(m, 20)) } } });
    if (ice.length) out.push({ text: '[Thử] Câu hỏi gợi ý', quick_replies: ice.map(q => ({ content_type: 'text', title: q.question.slice(0, 20), payload: icePayload(q) })) });
    return out;
  };
  App.messengerProfileBody = s => {
    const body = { get_started: { payload: 'GET_STARTED' } };
    const greeting = Pure.noWarranty(s.greeting); if (greeting) body.greeting = [{ locale: 'default', text: greeting.slice(0, 160) }];
    const menu = (s.persistent_menu || []).filter(m => m.title && m.value).slice(0, 20);
    if (menu.length) body.persistent_menu = [{ locale: 'default', composer_input_disabled: false, call_to_actions: menu.map(m => menuAction(m, 30)) }];
    const ice = (s.ice_breakers || []).filter(q => q.question).slice(0, 4);
    if (ice.length) body.ice_breakers = [{ locale: 'default', call_to_actions: ice.map(q => ({ question: q.question.slice(0, 80), payload: icePayload(q) })) }];
    return body;
  };
  App.applyMessengerProfile = async (page, s, call = api) => {
    const body = App.messengerProfileBody(s), notes = [];
    try { await call('/me/messenger_profile', body, 'POST', page.access_token); }
    catch (e) {
      if (!body.persistent_menu || !NOT_PRIMARY.test(e.message)) throw e;
      delete body.persistent_menu;
      await call('/me/messenger_profile', body, 'POST', page.access_token);
      notes.push('Chưa đặt được menu cố định: Facebook yêu cầu VNPAGE là ứng dụng nhận tin chính của Page (xem hướng dẫn bên dưới). Lời chào, nút Bắt đầu và câu hỏi gợi ý đã áp dụng.');
    }
    // Mục để trống thì xoá khỏi Messenger. Lời chào không xoá được qua API (Facebook không có GREETING trong danh sách xoá).
    const remove = [['persistent_menu', 'PERSISTENT_MENU'], ['ice_breakers', 'ICE_BREAKERS']].filter(([k]) => !body[k] && !(k === 'persistent_menu' && notes.length)).map(([, f]) => f);
    if (remove.length) await call('/me/messenger_profile', { fields: remove }, 'DELETE', page.access_token);
    if (!s.greeting) notes.push('Lời chào để trống: Messenger giữ lời chào cũ (Facebook không cho xoá lời chào qua API).');
    return { notes, menuBlocked: notes.length > 0 && !!(s.persistent_menu || []).some(m => m.title && m.value) && !body.persistent_menu };
  };

  // ── Ứng dụng nhận tin mặc định (Conversation Routing) ─────────
  // Facebook không có API để app tự đặt mình làm ứng dụng mặc định; chỉ đọc được app đang giữ hội thoại (thread_owner).
  // Kiểm tra từng Page bằng hội thoại gần nhất (dùng lại bản lưu Hộp thư), lưu kết quả 6 giờ, và mở đúng chỗ cài đặt.
  const ROUTING_KEY = 'msgrRoutingV1', ROUTING_TTL = 6 * 3600e3;
  const KNOWN_APPS = { '263902037430900': 'Inbox in Meta Business Suite', '170005996917513': 'AhaChat' };
  const myAppId = () => String($('appId')?.value?.trim() || App.DEFAULT_APP_ID);
  const routingSaved = () => { try { return JSON.parse(local.get(ROUTING_KEY) || '{}'); } catch { return {}; } };
  App.routing = {
    async check(page) {
      let convs = [];
      try { convs = await App.inbox.convsFor(page, { maxAge: 10 * 60e3, low: false }); } catch (e) { if (e.cache) convs = e.cache; }
      const psid = convs.map(c => c.other?.id).find(id => id && String(id) !== String(page.id));
      let result;
      if (!psid) result = { status: 'unknown', reason: 'Page chưa có hội thoại để kiểm tra.' };
      else try {
        const r = await api(`/${page.id}/thread_owner`, { recipient: psid }, 'GET', page.access_token);
        const owner = String(r.data?.[0]?.thread_owner?.app_id || '');
        result = !owner ? { status: 'unknown', reason: 'Hội thoại gần nhất đang để trống quyền; chưa xác định được.' }
          : owner === myAppId() ? { status: 'ok' } : { status: 'other', appId: owner, appName: KNOWN_APPS[owner] || 'Ứng dụng ' + owner };
      } catch (e) { result = { status: 'unknown', reason: e.message }; }
      const saved = routingSaved(); saved[page.id] = { ...result, at: Date.now() }; local.set(ROUTING_KEY, JSON.stringify(saved));
      return result;
    },
    get(pageId) { const r = routingSaved()[pageId]; return r && Date.now() - r.at < ROUTING_TTL ? r : null; },
    markBlocked(pageId) { const saved = routingSaved(); saved[pageId] = { status: 'other', appName: 'ứng dụng khác', reason: 'Facebook báo VNPAGE chưa là ứng dụng chính khi đặt menu.', at: Date.now() }; local.set(ROUTING_KEY, JSON.stringify(saved)); }
  };
  function routingCard(pages) {
    const box = h('div', { className: 'card routing-card' });
    const draw = () => {
      const rows = pages.map(p => ({ p, r: App.routing.get(p.id) }));
      const missing = rows.filter(x => x.r && x.r.status !== 'ok');
      box.replaceChildren(
        h('div', { className: 'card-head' }, h('h3', { className: 'card-title', textContent: 'Ứng dụng nhận tin mặc định' }),
          h('button', { className: 'btn btn-soft btn-sm', textContent: `Kiểm tra ${pages.length} Page`, onclick: async e => { e.target.disabled = true; e.target.textContent = 'Đang kiểm tra…'; await pool(pages, 3, p => App.routing.check(p)); draw(); } })),
        h('p', { className: 'hint', textContent: missing.length ? `${missing.length} Page chưa đặt VNPAGE làm ứng dụng nhận tin mặc định: bot không nhận được tin và không đặt được menu cố định. Facebook không cho app tự đổi; bấm 2 nút theo thứ tự cho từng Page.`
          : 'VNPAGE cần là ứng dụng nhận tin mặc định thì bot mới trả lời và đặt được menu cố định. Bấm Kiểm tra để xem từng Page.' }),
        h('div', { className: 'list' }, ...rows.map(({ p, r }) => h('div', { className: 'item routing-row', style: 'cursor:default' },
          App.pageTag(p),
          h('span', { className: 'status ' + (!r ? 'pending' : r.status === 'ok' ? 'ok' : r.status === 'other' ? 'err' : 'pending'),
            textContent: !r ? 'Chưa kiểm tra' : r.status === 'ok' ? '✓ VNPAGE đang nhận tin' : r.status === 'other' ? `Đang nhận tin: ${r.appName}` : 'Chưa rõ', title: r?.reason || '' }),
          r && r.status !== 'ok' ? h('span', { className: 'row', style: 'gap:6px;flex-wrap:wrap' },
            App.metaLink(`https://www.facebook.com/${encodeURIComponent(p.id)}`, '1. Mở Page, bấm "Chuyển" ↗'),
            App.metaLink('https://www.facebook.com/settings?tab=msgr_conversation_routing', '2. Đặt VNPAGE làm mặc định ↗'),
            h('button', { className: 'btn btn-ghost btn-sm', textContent: 'Kiểm tra lại', onclick: async e => { e.target.disabled = true; await App.routing.check(p); draw(); } })) : null))),
        missing.length ? h('p', { className: 'hint', textContent: 'Ở bước 2: tại "Ứng dụng định tuyến mặc định" bấm Thiết lập (hoặc ⋯ › Chỉnh sửa), chọn VNPAGE, bấm Lưu/Tiếp tục. Nếu Page đang dùng chatbot khác (AhaChat, Fchat…), chatbot đó sẽ ngừng tự trả lời.' }) : null);
    };
    draw();
    return box;
  }
  App.routingCard = routingCard;

  // ── Menu & lời chào ────────────────────────────────────────
  panel('botmenu', async el => {
    const pages = App.selected().filter(p => connected.some(c => c.id === p.id));
    if (!pages.length) return el.replaceChildren(notConnected() || h('div', { className: 'status pending', textContent: 'Các Page đang chọn chưa kết nối máy chủ. Kết nối ở Quản lý › Cài đặt › Máy chủ bot.' }));
    const all = await q(sb().from('page_settings').select('*').in('page_id', pages.map(p => p.id)));
    const s = { ...(all.find(x => x.page_id === pages[0].id) || {}) };
    delete s.typing_seconds; const typing = (await App.fbAdmin('bot_settings').catch(() => ({ settings: [] }))).settings.find(x => x.page_id === pages[0].id)?.typing_seconds;
    if (typing != null) s.typing_seconds = typing;
    s.persistent_menu ||= []; s.ice_breakers ||= [];
    const form = h('div', { className: 'card' });
    const draw = () => form.replaceChildren(
      h('div', { className: 'card-head' }, h('h3', { className: 'card-title', textContent: `Cài đặt bot cho ${pages.length} Page đang chọn` }),
        h('button', { type: 'button', className: 'btn btn-soft btn-sm', textContent: 'Điền menu mẫu', onclick: () => { const m = sampleMenu(); if (!m) return toast('Tạo 5 kịch bản mẫu ở tab Kịch bản trước.', 5000); Object.assign(s, m); draw(); toast('Đã điền mẫu, xem lại rồi bấm Lưu.'); } }), h('div', { className: 'tags' }, ...pages.map(App.pageTag))),
      pages.length > 1 ? h('p', { className: 'hint', textContent: `Đang hiện cài đặt của ${pages[0].name}; bấm Lưu sẽ áp cùng cài đặt cho cả ${pages.length} Page.` }) : null,
      h('div', { className: 'form-grid' },
        h('label', { className: 'row', style: 'gap:6px' }, h('input', { type: 'checkbox', checked: s.bot_enabled !== false, onchange: e => { s.bot_enabled = e.target.checked; } }), 'Bật bot'),
        h('label', { className: 'field' }, 'Bot im lặng khi bạn chat tay (phút)', h('input', { type: 'number', min: 0, value: s.pause_minutes ?? 30, oninput: e => { s.pause_minutes = Number(e.target.value) || 0; } })),
        h('label', { className: 'field' }, 'Hiện "đang soạn tin" trước khi bot trả lời (giây, 0–10)', h('input', { type: 'number', min: 0, max: 10, value: s.typing_seconds ?? '', placeholder: '2', oninput: e => { s.typing_seconds = e.target.value; } })),
        h('label', { className: 'field' }, 'Kịch bản khi khách bấm "Bắt đầu"', (() => { const sel = flowSelect('w', s.welcome_flow_id || '', '— không có —'); sel.onchange = e => { s.welcome_flow_id = e.target.value || null; }; return sel; })()),
        h('label', { className: 'field wide' }, 'Lời chào (hiện trước khi khách nhắn, ≤ 160 ký tự)', h('input', { type: 'text', maxLength: 160, value: s.greeting || '', placeholder: 'Chào {{user_first_name}}! Shop sẵn sàng hỗ trợ bạn.', oninput: e => { s.greeting = e.target.value; } })),
        h('label', { className: 'field wide' }, 'Trả lời mặc định khi không khớp từ khoá (tối đa 1 lần/12 giờ/khách; trống = im lặng)', h('input', { type: 'text', value: s.fallback_text || '', placeholder: 'Shop đã nhận tin, nhân viên sẽ trả lời ngay ạ!', oninput: e => { s.fallback_text = e.target.value; } }))),
      h('h4', { className: 'card-title section-gap', textContent: 'Menu cố định (≤ 20 mục)' }),
      ...s.persistent_menu.map((m, i) => h('div', { className: 'meta', style: 'display:flex;gap:6px;flex-wrap:wrap;margin-top:6px' },
        h('input', { type: 'text', value: m.title || '', placeholder: 'Tên mục (≤ 30 ký tự)', maxLength: 30, style: 'width:180px', oninput: e => { m.title = e.target.value; } }),
        h('select', { style: 'width:auto', onchange: e => { m.type = e.target.value; m.value = ''; draw(); } }, ...[['flow', 'chạy kịch bản'], ['url', 'mở link'], ['text', 'như khách gõ chữ'], ['reply', 'bot trả lời chữ này']].map(([v, t]) => h('option', { value: v, textContent: t, selected: (m.type || 'flow') === v }))),
        (m.type || 'flow') === 'flow' ? (() => { const sel = flowSelect('m', m.value || '', '— chọn kịch bản —'); sel.style.width = 'auto'; sel.onchange = e => { m.value = e.target.value; }; return sel; })()
          : h('input', { type: m.type === 'url' ? 'url' : 'text', value: m.value || '', placeholder: m.type === 'url' ? 'https://…' : m.type === 'reply' ? 'VD: Giá 100k ạ' : 'VD: giá', style: 'width:200px', oninput: e => { m.value = e.target.value; } }),
        h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: '×', onclick: () => { s.persistent_menu.splice(i, 1); draw(); } }))),
      h('button', { type: 'button', className: 'btn btn-ghost btn-sm', style: 'margin-top:6px', textContent: '+ Mục menu', onclick: () => { s.persistent_menu.push({ title: '', type: 'flow', value: '' }); draw(); } }),
      h('h4', { className: 'card-title section-gap', textContent: 'Câu hỏi gợi ý khi khách mở chat lần đầu (≤ 4)' }),
      ...s.ice_breakers.map((b, i) => h('div', { style: 'display:flex;gap:6px;flex-wrap:wrap;margin-top:6px' },
        h('input', { type: 'text', value: b.question || '', placeholder: 'VD: Shop ship tỉnh không?', maxLength: 80, style: 'width:240px', oninput: e => { b.question = e.target.value; } }),
        (() => { const sel = flowSelect('i', b.flow_id || '', '→ như khách gõ câu này'); sel.style.width = 'auto'; sel.onchange = e => { b.flow_id = e.target.value || undefined; draw(); }; return sel; })(),
        // Không chạy kịch bản: có chữ thì bot trả lời chữ này (REPLY:), trống thì xét như khách gõ câu hỏi.
        b.flow_id ? null : h('input', { type: 'text', value: b.text || '', placeholder: 'Bot trả lời… (trống = như khách gõ câu này)', style: 'width:240px', oninput: e => { b.text = e.target.value; } }),
        h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: '×', onclick: () => { s.ice_breakers.splice(i, 1); draw(); } }))),
      s.ice_breakers.length < 4 ? h('button', { type: 'button', className: 'btn btn-ghost btn-sm', style: 'margin-top:6px', textContent: '+ Câu hỏi gợi ý', onclick: () => { s.ice_breakers.push({ question: '' }); draw(); } }) : null,
      h('div', { className: 'row section-gap' }, h('button', { className: 'btn btn-primary', textContent: `Lưu & áp dụng cho ${pages.length} Page`, onclick: save }),
        // Thử được ngay cả khi chưa lưu.
        App.testButton(() => pages, async (page, me) => { const list = App.menuTestMessages(s); if (!list.length) throw Error('Chưa có mục menu hay câu hỏi gợi ý nào điền đủ.'); for (const m of list) await App.testMessage(page, me, m); })),
      h('div', { className: 'log', id: 'bmLog' }));
    async function save(e) {
      e.target.disabled = true; $('bmLog').replaceChildren(); let blocked = false;
      const row = { bot_enabled: s.bot_enabled !== false, pause_minutes: s.pause_minutes ?? 30, welcome_flow_id: s.welcome_flow_id || null, greeting: s.greeting || '',
        fallback_text: s.fallback_text || '', persistent_menu: s.persistent_menu.filter(m => m.title && m.value), ice_breakers: s.ice_breakers.filter(b => b.question), updated_at: new Date().toISOString() };
      for (const p of pages) {
        try {
          await q(sb().from('page_settings').upsert({ page_id: p.id, ...row }));
          if (s.typing_seconds != null && s.typing_seconds !== '') await App.fbAdmin('bot_settings', { pageId: p.id, set: { typing_seconds: Number(s.typing_seconds) } });
          // Áp lên Messenger bằng token Page của phiên đăng nhập hiện tại (luôn mới), không phụ thuộc token lưu trên máy chủ.
          const live = App.pageById(p.id);
          if (live?.access_token) {
            const { notes, menuBlocked } = await App.applyMessengerProfile(live, row);
            if (menuBlocked) { blocked = true; App.routing.markBlocked(p.id); }
            $('bmLog').append(h('div', { className: 'status ' + (menuBlocked ? 'pending' : 'ok'), textContent: `${menuBlocked ? '⚠' : '✓'} ${p.name}${notes.length ? ' · ' + notes.join(' ') : ''}` }));
          } else {
            const { refreshed } = await S.callWithFreshToken('profile', { pageId: p.id });
            $('bmLog').append(h('div', { className: 'status ok', textContent: `✓ ${p.name}${refreshed ? ' (đã làm mới token)' : ''}` }));
          }
        } catch (err) { $('bmLog').append(h('div', { className: 'status err', textContent: `✗ ${p.name}: ${err.message}` })); }
      }
      if (blocked) { const card = $('botmenuBody')?.querySelector('.routing-card'); if (card) card.replaceWith(routingCard(pages)); }
      e.target.disabled = false;
    }
    draw();
    el.replaceChildren(routingCard(pages), form, h('p', { className: 'hint', textContent: 'Messenger có thể mất vài phút mới hiện menu / lời chào mới; khách cũ cần mở lại khung chat.' }));
  });

  // ── Nhắc & báo khách (máy chủ tự nhắn, kể cả khi tắt máy) ──
  App.tab('botnotice', {
    mount(el) { el.append(h('div', { id: 'bnBody' })); },
    async refresh() {
      const DEF = 'Chào {tên}, shop gửi lại báo giá {mã}: {tiền}đ. Bạn chuyển khoản giúp shop để shop chạy đơn ngay nhé ạ!';
      const f = await DB.get('followupV1', {}), d = await DB.get('donenotifyV1', {}), hasKey = !!(await DB.get('svcSettingsV1', {}))?.apiKey;
      const on = h('input', { type: 'checkbox', checked: f.enabled === true }), hours = h('select', { style: 'width:auto' }, ...[1, 2, 3, 6, 12].map(n => h('option', { value: n, textContent: n + ' giờ', selected: n === (Number(f.hours) || 3) }))), text = h('textarea', { maxLength: 600, value: String(f.text || '').trim() || DEF });
      const on2 = h('input', { type: 'checkbox', checked: d.enabled !== false }), text2 = h('textarea', { maxLength: 1000, value: d.text || '', placeholder: 'Dạ đơn {đơn} của mình đã HOÀN THÀNH ✅ …' });
      const save = (key, v) => saving(async () => { await DB.set(key, v()); toast('Đã lưu, đang gửi lên máy chủ.'); });
      $('bnBody').replaceChildren(
        h('div', { className: 'card' }, h('h3', { className: 'card-title', textContent: 'Nhắc khách chưa chuyển khoản' }), h('label', { className: 'row', style: 'gap:6px' }, on, 'Bật nhắc tự động'), h('label', { className: 'row', style: 'gap:6px;margin:8px 0' }, 'Nhắc sau khi báo giá', hours),
          h('label', { className: 'field' }, 'Nội dung nhắc ({tên} = tên khách, {mã} = mã báo giá, {tiền} = số tiền còn thiếu)', text), h('p', { className: 'hint', textContent: 'Khách im lặng sau báo giá thì bot gửi 1 tin nhắc. Mỗi báo giá nhắc tối đa 1 lần, chỉ khi còn trong 24 giờ từ tin cuối của khách.' }),
          h('button', { className: 'btn btn-primary', textContent: 'Lưu', onclick: save('followupV1', () => ({ enabled: on.checked, hours: Number(hours.value), text: text.value.trim() || DEF })) })),
        h('div', { className: 'card section-gap' }, h('h3', { className: 'card-title', textContent: 'Báo khách khi đơn hoàn thành' }), hasKey ? null : h('div', { className: 'status pending', textContent: 'Chưa có API key dịch vụ: nhập ở Dịch vụ › Cài đặt để máy chủ hỏi được trạng thái đơn.' }),
          h('label', { className: 'row', style: 'gap:6px' }, on2, 'Tự nhắn khách khi đơn xong (máy chủ hỏi trạng thái 3 phút/lần)'), h('label', { className: 'field', style: 'margin-top:8px' }, 'Nội dung riêng, để trống = tin mặc định ({tên}, {đơn} = dịch vụ đã xong, {mã} = mã chuyển khoản)', text2),
          h('p', { className: 'hint', textContent: 'Mỗi đơn báo 1 lần. Đơn chạy thiếu, bị huỷ hay gói VIP không tự báo. Quá 24 giờ thì chờ khách nhắn lại (trong 7 ngày) rồi báo.' }),
          h('button', { className: 'btn btn-primary', textContent: 'Lưu', onclick: save('donenotifyV1', () => ({ enabled: on2.checked, text: text2.value.trim() })) })));
    }
  });
  // Kiểm tra nhận tin: máy chủ bot có nhận được tin của từng Page không.
  async function diagDialog() {
    const box = h('div', {}, empty('Đang kiểm tra…')); App.dialog('Kiểm tra nhận tin', box);
    await guard(box, async () => { const r = await App.fbAdmin('diag'), ago = t => t ? fmtTime(t) : 'chưa có';
      box.replaceChildren(h('div', { className: 'status ' + (r.app.error || !r.app.active ? 'err' : 'ok'), textContent: r.app.error ? 'Ứng dụng VNPAGE: ' + r.app.error : r.app.active ? '✓ Facebook đang gửi tin về máy chủ bot' : 'Facebook chưa bật gửi tin về máy chủ bot' }),
        ...r.pages.map(p => { const bad = !p.token ? 'máy chủ chưa có token, kết nối lại ở Cài đặt' : typeof p.fields === 'string' ? p.fields : !p.fields.includes('messages') ? 'Page chưa đăng ký nhận tin nhắn' : '';
          return h('div', { style: 'margin-top:8px' }, h('div', { className: 'status ' + (bad ? 'err' : 'ok'), textContent: `${bad ? '✗' : '✓'} ${p.name}${bad ? ': ' + bad : ''}` }), h('div', { className: 'hint', textContent: `Tin khách gần nhất: ${ago(p.lastCustomerAt)}${p.lastError ? ` · lỗi gần nhất ${ago(p.lastError.created_at)}: ${p.lastError.detail?.message || ''}` : ''}` })); })); });
  }

  // ── Nhật ký & đơn bot ──────────────────────────────────────
  panel('botlog', async el => {
    const ids = App.selected().map(p => p.id);
    const [orders, logs] = await Promise.all([
      q(sb().from('bot_orders').select('*').in('page_id', ids).order('created_at', { ascending: false }).limit(100)),
      // Lọc theo Page ngay trên máy chủ: lấy 150 dòng chung rồi mới lọc thì Page ít việc bị Page nhiều việc che mất.
      q(sb().from('logs').select('*').neq('kind', 'comment_in').or(ids.length ? `page_id.is.null,page_id.in.(${ids.map(id => `"${id}"`).join(',')})` : 'page_id.is.null').order('created_at', { ascending: false }).limit(150))]);
    const KIND = { keyword: ['Từ khoá', 'blue'], order: ['Đơn', 'green'], comment: ['Bình luận', 'purple'], comment_reply: ['Trả lời bình luận', 'teal'], error: ['Lỗi', 'red'] };
    const detail = d => [d.name, d.rule, d.text, (d.done || []).join(', '), d.message, d.phone].filter(Boolean).join(' · ');
    el.replaceChildren(
      h('div', { className: 'card' }, h('div', { className: 'card-head' }, h('h3', { className: 'card-title', textContent: `Đơn bot thu được (${orders.filter(o => !o.imported).length} chưa đưa vào Bán hàng)` })),
        orders.length ? h('div', { className: 'scroll' }, h('table', {}, h('thead', {}, h('tr', {}, ...['Lúc', 'Page', 'Tên', 'SĐT', 'Địa chỉ', ''].map((t, i) => h('th', { className: i > 0 && i < 5 ? 'left' : '', textContent: t })))),
          h('tbody', {}, ...orders.map(o => h('tr', {}, h('td', { textContent: fmtShort(o.created_at) }), h('td', { className: 'left', textContent: pageName(o.page_id) }),
            h('td', { className: 'left', textContent: o.name }), h('td', { className: 'left', textContent: o.phone }), h('td', { className: 'left', textContent: o.address }),
            h('td', {}, o.imported ? h('span', { className: 'tag tone-green', textContent: 'Đã đưa vào' }) : h('button', { className: 'btn btn-soft btn-sm', textContent: 'Đưa vào Bán hàng', onclick: saving(async e => {
              e.target.disabled = true;
              const page = App.pageById(o.page_id), id = 'ord-bot-' + o.id, all = await DB.get('shopOrdersV1', []); // mã cố định: bấm lại sau khi lỗi mạng không thêm đơn lần 2
              if (!all.some(x => x.id === id)) await DB.set('shopOrdersV1', [...all, { id, at: new Date(o.created_at).getTime(), updatedAt: Date.now(), source: 'bot',
                customerKey: App.crmKey(o.page_id, o.name), pageKey: o.page_id, customer: { name: o.name, phone: o.phone, address: o.address }, items: [], discount: 0, shipFee: 0, shipCost: 0, status: 'new', note: o.note || `Đơn bot ${page?.name || ''}` }]);
              await q(sb().from('bot_orders').update({ imported: true }).eq('id', o.id));
              toast('Đã thêm vào Bán hàng (nhớ điền sản phẩm & giá).'); App.tabs.botlog.refresh();
            }) }))))))) : empty('Chưa có đơn. Kịch bản có bước "Tạo đơn" sẽ ghi đơn vào đây.')),
      h('div', { className: 'card' }, h('div', { className: 'card-head' }, h('h3', { className: 'card-title', textContent: 'Nhật ký bot (150 việc gần nhất)' }), h('button', { className: 'btn btn-ghost', textContent: 'Kiểm tra nhận tin', onclick: diagDialog }), h('button', { className: 'btn btn-soft', onclick: () => App.tabs.botlog.refresh() }, icon('i-sync'), 'Tải lại')),
        logs.length ? h('div', { className: 'list' }, ...logs.filter(l => !l.page_id || ids.includes(l.page_id)).map(l => { const [t, tone] = KIND[l.kind] || [l.kind, 'gray'];
          return h('div', { className: 'item', style: 'cursor:default' }, h('span', { className: 'tag tone-' + tone, textContent: t }),
            h('div', { className: 'body' }, h('div', { className: 'snippet', textContent: detail(l.detail) || JSON.stringify(l.detail) }), h('div', { className: 'hint', textContent: `${fmtTime(l.created_at)} · ${pageName(l.page_id)}` }))); }))
          : empty('Bot chưa làm gì. Khi có tin nhắn / bình luận khớp quy tắc, việc bot làm sẽ hiện ở đây.')));
  });

})();
