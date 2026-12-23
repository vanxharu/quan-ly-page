/* CRM khách (giống inbox-crm.js của tiện ích): giai đoạn, trạng thái đơn, nhãn, ghi chú, nhắc hẹn, tạo đơn.
 * Lưu: metaCrmV1 { "<pageId>|<tên>": {...} }, inboxApptsV1 [nhắc hẹn], shopOrdersV1 [đơn, dùng chung tab Bán hàng].
 * Khác tiện ích: dữ liệu chỉ nằm trên trình duyệt này, không ghi ngược lên bảng thông tin khách của Business Suite. */
(() => {
  const STAGES = ['Tiếp nhận', 'Đủ tiêu chuẩn', 'Đã chuyển đổi', 'Không hoạt động'];
  const ORDER_STATUSES = ['Đã đặt hàng', 'Đã thanh toán', 'Đã vận chuyển', 'Đã đặt lịch'];
  const LOCAL_STATUS = { new: 'Mới', shipping: 'Đang giao', done: 'Hoàn thành' };
  const CRM = 'metaCrmV1', APPT = 'inboxApptsV1', ORDERS = 'shopOrdersV1';

  App.notify = (title, body) => {
    try { if (Notification.permission === 'granted') { new Notification(title, { body, icon: 'https://www.facebook.com/favicon.ico' }); return; } } catch {}
    toast(`${title}: ${body}`, 5000);
  };

  let writing = Promise.resolve(); // sửa lần lượt: hai khách cập nhật cùng lúc không lần nào đè mất lần kia
  const crm = App.crm = {
    STAGES, ORDER_STATUSES,
    async all() { return DB.get(CRM, {}); },
    async get(key) { return (await DB.get(CRM, {}))[key] || {}; },
    update: (key, patch) => writing = writing.catch(() => {}).then(async () => {
      const all = await DB.get(CRM, {}), before = all[key]?.manualLabels || [];
      all[key] = { labels: [], notes: [], ...(all[key] || {}), ...patch, readAt: Date.now() };
      if (patch.manualLabels) App.inbox?.zaloLabelSync?.(key, before, patch.manualLabels);
      await DB.set(CRM, all);
      return all[key];
    }),
    async addLabels(key, labels, base) {
      const cur = await crm.get(key);
      const next = [...new Set([...(cur.labels || []), ...labels])];
      if (next.length !== (cur.labels || []).length || !cur.name) await crm.update(key, { ...base, labels: next });
      return next;
    },
    // Nhãn tự gắn theo lời khách (vd "Hỏi giá"): khớp lại mỗi lần đọc tin. Nhãn tự gắn trước đây mà lời khách không còn khớp
    // (gắn nhầm vì tin của shop) thì gỡ; nhãn bạn gắn tay không bao giờ bị gỡ; nhãn bạn đã bỏ thì không tự gắn lại.
    async syncAutoLabels(key, auto, base, ruleLabels) {
      const cur = await crm.get(key), labels = cur.labels || [], manual = cur.manualLabels || [];
      auto = auto.filter(l => !(cur.noAuto || []).includes(l));
      const prevAuto = cur.autoLabels ?? labels.filter(l => ruleLabels.includes(l) && !manual.includes(l));
      const drop = prevAuto.filter(l => !auto.includes(l) && !manual.includes(l));
      const next = [...new Set([...labels.filter(l => !drop.includes(l)), ...auto])];
      if (JSON.stringify(next) !== JSON.stringify(labels) || JSON.stringify(cur.autoLabels) !== JSON.stringify(auto)) await crm.update(key, { ...base, labels: next, autoLabels: auto });
      return next;
    },
    // Khớp nhãn 2 chiều với Business Suite (như app Android). Chỉ khách có mã Messenger (PSID); Zalo và khách chưa có mã thì bỏ qua.
    async syncMeta(page, psid, key, base) {
      if (!page?.access_token || !/^\d+$/.test(String(psid || ''))) return false;
      const t = page.access_token, low = l => String(l || '').normalize('NFC').trim().toLowerCase(), names = r => r.map(x => String(x.page_label_name || '').trim()).filter(Boolean);
      const meta = names((await api(`/${psid}/custom_labels`, { fields: 'page_label_name', limit: 100 }, 'GET', t)).data || []);
      const cur = await crm.get(key), m = Pure.mergeLabels(cur.labels || [], meta, cur.metaLabels), on = meta.filter(l => !m.remove.includes(l));
      let err = null;
      if (m.add.length || m.remove.length) try {
        const ids = new Map((await apiPaged(`/${page.id}/custom_labels`, { fields: 'page_label_name', limit: 100 }, t, 20)).map(x => [low(x.page_label_name), x.id]));
        for (const l of m.add) { const id = ids.get(low(l)) || (await api(`/${page.id}/custom_labels`, { page_label_name: l }, 'POST', t)).id; await api(`/${id}/label`, { user: psid }, 'POST', t); on.push(l); }
        for (const l of m.remove) if (ids.has(low(l))) await api(`/${ids.get(low(l))}/label`, { user: psid }, 'DELETE', t);
      } catch (e) { err = e; on.push(...m.remove); }
      // Nhãn đổi trong lúc chờ Facebook: chỉ áp phần Business Suite vừa gắn / gỡ lên bản mới nhất, không ghi đè.
      const now = await crm.get(key), next = [...new Set([...(now.labels || []).filter(l => !m.gone.includes(l)), ...m.labels.filter(l => !(cur.labels || []).includes(l))])];
      const added = next.filter(l => !(now.labels || []).includes(l)), changed = added.length || next.length !== (now.labels || []).length;
      if (changed || JSON.stringify(on) !== JSON.stringify(now.metaLabels)) await crm.update(key, { ...base, labels: next, metaLabels: on,
        ...(added.length ? { manualLabels: [...new Set([...(now.manualLabels || []), ...added])] } : {}),
        ...(m.gone.length ? { noAuto: [...new Set([...(now.noAuto || []), ...m.gone])], manualLabels: (now.manualLabels || []).filter(l => !m.gone.includes(l)).concat(added) } : {}) });
      if (err) throw err;
      return !!changed;
    },
    async allLabels() { return [...new Set(Object.values(await crm.all()).flatMap(c => c.labels || []))].sort(); }
  };

  // ── Khung CRM dưới hội thoại ──────────────────────────────
  let form = '', expanded = local.get('crmExpanded') === '1';
  crm.renderPanel = async function render(box, ctx) {
    const key = App.crmKey(ctx.page.id, ctx.name);
    const base = { pageId: ctx.page.id, pageName: ctx.page.name, name: ctx.name, psid: ctx.psid };
    const c = await crm.get(key);
    // Đơn nhập tay chỉ ghép theo tên khi có tên, và chỉ đơn không gắn Page hoặc cùng Page (tránh ghép nhầm khách trùng tên ở Page khác).
    const sameName = o => !!norm(ctx.name) && norm(o.customer?.name) === norm(ctx.name) && (!o.pageKey || String(o.pageKey) === String(ctx.page.id));
    const orders = (await DB.get(ORDERS, [])).filter(o => o.customerKey === key || (o.source !== 'inbox' && sameName(o)));
    const appts = (await DB.get(APPT, [])).filter(a => a.key === key && !a.done).sort((a, b) => a.at - b.at);
    const settings = InboxRules.withDefaults(await DB.get(InboxRules.SETTINGS_KEY));
    const suggested = InboxRules.detectAutoLabels(ctx.messages, settings.rules).filter(l => !(c.labels || []).includes(l));
    const rerender = () => render(box, ctx);
    const save = async patch => { await crm.update(key, { ...base, ...patch }); rerender();
      if (patch.labels) crm.syncMeta(ctx.page, ctx.psid, key, base).catch(e => toast(e.sub === 2018344 || Number(e.code) === 2
        ? `Nhãn chỉ lưu trong app: Page ${ctx.page.name} có thể chưa chấp nhận Điều khoản liên hệ. Mở facebook.com/${ctx.page.id}/inbox/page_contact_tos/ để chấp nhận 1 lần.` : 'Nhãn chưa sang Business Suite: ' + e.message, 9000)); };

    const sel = (field, options, label) => h('select', { title: label, 'aria-label': label, onchange: e => save({ [field]: e.target.value }) },
      h('option', { value: '', textContent: label + '…' }), ...[...new Set([c[field], ...options].filter(Boolean))].map(o => h('option', { value: o, textContent: o, selected: o === c[field] })));
    const labelInput = h('input', { type: 'text', placeholder: '+ nhãn', list: 'crmLabelList',
      onkeydown: e => { if (e.key === 'Enter' && e.target.value.trim()) { e.preventDefault(); const l = e.target.value.trim(); save({ labels: [...new Set([...(c.labels || []), l])], manualLabels: [...new Set([...(c.manualLabels || []), l])], noAuto: (c.noAuto || []).filter(x => x !== l) }); } } });
    const datalist = h('datalist', { id: 'crmLabelList' }, ...(await crm.allLabels()).map(l => h('option', { value: l })));
    const btn = (k, text, title) => h('button', { type: 'button', className: 'btn btn-sm ' + (form === k ? 'btn-soft' : 'btn-ghost'), textContent: text, title,
      onclick: () => { form = form === k ? '' : k; rerender(); } });
    const extra = orders.filter(o => o.source !== 'service').length + appts.length + (c.notes || []).length;

    if (ctx.isCurrent && !ctx.isCurrent()) return;
    box.replaceChildren(
      h('div', { className: 'crm-row' },
        sel('stage', STAGES, 'Giai đoạn'), sel('orderStatus', ORDER_STATUSES, 'Đơn'),
        // Bỏ nhãn tay: nhãn tự gắn thì nhớ để không tự gắn lại cho khách này.
        ...(c.labels || []).map(l => tag(l, () => save({ labels: c.labels.filter(x => x !== l), manualLabels: (c.manualLabels || []).filter(x => x !== l),
          ...(settings.rules.some(r => r.label === l) ? { noAuto: [...new Set([...(c.noAuto || []), l])] } : {}) }))),
        ...suggested.map(l => h('button', { type: 'button', className: 'tag', textContent: '+ ' + l, title: 'Gợi ý theo lời khách', onclick: () => save({ labels: [...(c.labels || []), l], manualLabels: [...new Set([...(c.manualLabels || []), l])], noAuto: (c.noAuto || []).filter(x => x !== l) }) })),
        labelInput, datalist,
        h('span', { style: 'margin-left:auto;display:flex;gap:4px;flex-wrap:wrap' }, btn('note', '📝', 'Ghi chú'), btn('remind', '⏰', 'Nhắc hẹn'),
          h('button', { type: 'button', className: 'btn btn-sm btn-ghost', textContent: (expanded ? '▴' : '▾') + (extra ? ` ${extra}` : ''), title: 'Đơn, nhắc hẹn, ghi chú',
            onclick: () => { expanded = !expanded; local.set('crmExpanded', expanded ? '1' : '0'); rerender(); } }))),
      form ? formEl() : null,
      // Hộp thư kiểu Teams, tab Đơn & dịch vụ: luôn mở chi tiết (đơn, nhắc hẹn, ghi chú).
      expanded || box.closest?.('[data-cview=crm]') ? h('div', { className: 'crm-detail' },
        // Đơn bán tay (đơn dịch vụ có khung riêng bên dưới): đổi trạng thái ngay tại đây.
        ...orders.filter(o => o.source !== 'service').slice(0, 10).map(o => h('div', { className: 'row', style: 'gap:6px;align-items:center;flex-wrap:wrap' }, `🧾 ${fmtShort(o.at)} · ${(o.items || []).map(i => `${i.name} x${i.qty}`).join(', ')} · ${money(Pure.orderTotals(o).revenue)}`,
          h('select', { 'aria-label': 'Trạng thái đơn', style: 'width:auto', onchange: async e => { const all = await DB.get(ORDERS, []), x = all.find(y => y.id === o.id); if (!x) return;
            x.status = e.target.value; x.updatedAt = Date.now(); if (x.status === 'done') x.completedAt ||= Date.now(); await DB.set(ORDERS, all); toast('Đã đổi trạng thái đơn.'); } },
            ...Object.entries({ ...LOCAL_STATUS, cancelled: 'Đã huỷ' }).map(([v, t]) => h('option', { value: v, textContent: t, selected: v === o.status }))))),
        ...appts.map(a => h('div', {}, `⏰ ${fmtShort(a.at)} · ${a.text} `, h('button', { className: 'btn btn-sm btn-ghost', textContent: 'Xong', onclick: async () => {
          const all = await DB.get(APPT, []); const x = all.find(y => y.id === a.id); if (x) x.done = true; await DB.set(APPT, all); rerender();
        } }))),
        ...(c.notes || []).map((n, i) => h('div', {}, `📝 ${fmtShort(n.at)} · ${n.text} `, h('button', { className: 'btn btn-sm btn-ghost', textContent: '×', title: 'Xoá ghi chú',
          onclick: () => save({ notes: c.notes.filter((_, j) => j !== i) }) }))),
        extra ? null : h('div', { className: 'hint', textContent: 'Chưa có đơn, nhắc hẹn hay ghi chú.' })) : null);

    function formEl() {
      const done = async e => { e.preventDefault(); const f = new FormData(e.target); await submit(f); form = ''; rerender(); };
      if (form === 'note') return h('form', { onsubmit: done }, h('textarea', { name: 'text', required: true, placeholder: 'Ghi chú về khách…', style: 'min-height:60px' }),
        h('div', { className: 'row' }, h('button', { className: 'btn btn-primary btn-sm', textContent: 'Lưu ghi chú' })));
      if (form === 'remind') return h('form', { onsubmit: done }, h('div', { className: 'row' },
        h('input', { type: 'datetime-local', name: 'at', required: true, value: toLocalInput(Date.now() + 3600e3), style: 'width:auto' }),
        h('input', { type: 'text', name: 'text', className: 'grow', placeholder: 'Nhắc gì? (VD: gọi lại báo giá)', required: true }),
        h('button', { className: 'btn btn-primary btn-sm', textContent: 'Đặt nhắc' })), h('div', { className: 'hint', textContent: 'Trang sẽ báo khi đến giờ nếu đang mở.' }));
      const hint = InboxRules.parseOrderHints(ctx.messages);
      const items = h('div', { style: 'display:grid;gap:6px' });
      const addItem = (name = '') => items.append(h('div', { className: 'row' },
        // Chỉ dòng đầu bắt buộc: dòng thêm sau để trống không được chặn nút Lưu đơn.
        h('input', { name: 'iname', className: 'grow', placeholder: 'Sản phẩm / gói', value: name, required: !items.children.length }),
        h('input', { name: 'iqty', type: 'number', min: 1, value: 1, style: 'width:70px', title: 'Số lượng' }),
        h('input', { name: 'iprice', type: 'number', min: 0, step: 1000, placeholder: 'Giá', style: 'width:110px' }),
        h('input', { name: 'icost', type: 'number', min: 0, step: 1000, placeholder: 'Giá vốn', style: 'width:110px' })));
      (hint.items.length ? hint.items : [{ name: '' }]).forEach(i => addItem(i.name));
      return h('form', { onsubmit: done }, items,
        h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: '+ Thêm dòng', onclick: () => addItem(), style: 'justify-self:start' }),
        h('div', { className: 'form-grid' },
          h('label', { className: 'field' }, 'SĐT', h('input', { name: 'phone', type: 'text', value: hint.phone })),
          h('label', { className: 'field' }, 'Địa chỉ', h('input', { name: 'address', type: 'text', value: hint.address })),
          h('label', { className: 'field' }, 'Phí ship khách trả', h('input', { name: 'shipFee', type: 'number', min: 0, step: 1000 })),
          h('label', { className: 'field' }, 'Giảm giá', h('input', { name: 'discount', type: 'number', min: 0, step: 1000 })),
          h('label', { className: 'field' }, 'Trạng thái', h('select', { name: 'status' }, ...Object.entries(LOCAL_STATUS).map(([v, t]) => h('option', { value: v, textContent: t })))),
          h('label', { className: 'field wide' }, 'Ghi chú', h('input', { name: 'note', type: 'text' }))),
        h('div', { className: 'row' }, h('button', { className: 'btn btn-primary btn-sm', textContent: 'Lưu đơn' }), h('span', { className: 'hint', textContent: 'Đơn hiện ở tab Quản lý › Bán hàng.' })));
    }
    async function submit(f) {
      if (form === 'note') return crm.update(key, { ...base, notes: [...(c.notes || []), { text: String(f.get('text')).trim(), at: Date.now() }] });
      if (form === 'remind') {
        const all = await DB.get(APPT, []);
        all.push({ id: uid('appt'), key, name: ctx.name, pageId: ctx.page.id, psid: ctx.psid, at: new Date(f.get('at')).getTime(), text: String(f.get('text')).trim(), done: false });
        return DB.set(APPT, all);
      }
      const names = f.getAll('iname'), qty = f.getAll('iqty'), price = f.getAll('iprice'), cost = f.getAll('icost');
      const order = { id: uid('ord'), at: Date.now(), updatedAt: Date.now(), source: 'inbox', customerKey: key, pageKey: ctx.page.id,
        customer: { name: ctx.name, phone: String(f.get('phone')).trim(), address: String(f.get('address')).trim() },
        items: names.map((n, i) => ({ name: n.trim(), qty: Number(qty[i]) || 1, price: Number(price[i]) || 0, cost: Number(cost[i]) || 0 })).filter(i => i.name),
        discount: Number(f.get('discount')) || 0, shipFee: Number(f.get('shipFee')) || 0, shipCost: 0, status: String(f.get('status')), note: String(f.get('note')).trim() };
      await DB.set(ORDERS, [...await DB.get(ORDERS, []), order]);
      if (!c.orderStatus) await crm.update(key, { ...base, orderStatus: 'Đã đặt hàng' });
      toast('Đã lưu đơn.');
    }
  };

  // ── Báo nhắc hẹn khi trang đang mở ────────────────────────
  // Một bộ đếm duy nhất: đăng nhập lại (đổi tài khoản, gia hạn token) không được tạo thêm bộ đếm báo trùng.
  let apptTimer = 0;
  App.onLogin.push(() => {
    if (apptTimer) return;
    apptTimer = setInterval(async () => {
      const all = await DB.get(APPT, []);
      const due = all.filter(a => !a.done && !a.notified && a.at <= Date.now());
      if (!due.length) return;
      due.forEach(a => { a.notified = true; App.notify(`⏰ Nhắc hẹn: ${a.name}`, a.text); });
      await DB.set(APPT, all);
    }, 30e3);
  });

  // ── Tab Khách hàng: Kanban theo giai đoạn ─────────────────
  let shown = [];
  async function exportCsv() {
    if (!shown.length) return toast('Không có khách nào đang hiện để xuất.');
    const orders = await DB.get(ORDERS, []);
    csvDownload(`khach-hang-${Pure.dayKeyOf(Date.now())}.csv`, [['Khách', 'Page', 'Giai đoạn', 'Trạng thái đơn', 'Nhãn', 'Số đơn', 'Ghi chú', 'Cập nhật'],
      ...shown.map(([key, c]) => [c.name, c.pageName, c.stage, c.orderStatus, (c.labels || []).join('; '), orders.filter(o => o.customerKey === key).length,
        (c.notes || []).map(n => n.text).join(' | '), c.readAt ? fmtTime(c.readAt) : ''])]);
  }
  App.tab('crm', {
    mount(el) {
      el.append(
        h('div', { className: 'toolbar' },
          h('input', { type: 'search', className: 'grow', id: 'crmSearch', placeholder: '🔍 Tìm khách, nhãn, ghi chú…', oninput: () => this.refresh() }),
          h('select', { id: 'crmLabel', style: 'width:auto', onchange: () => this.refresh() }),
          h('button', { className: 'btn btn-ghost', textContent: 'Xuất CSV', title: 'Xuất các khách đang hiện', onclick: () => exportCsv() })),
        h('div', { className: 'card', id: 'crmAppts' }),
        h('div', { className: 'kanban', id: 'crmBoard' }),
        h('p', { className: 'hint', textContent: 'Kéo thẻ sang cột khác để đổi giai đoạn. Bấm tên khách để mở hội thoại trong Hộp thư.' }));
    },
    async refresh() {
      const all = await crm.all();
      const q = norm($('crmSearch').value), lab = $('crmLabel').value;
      // Khách của các Page đang chọn (khách nhập từ tiện ích không rõ Page vẫn hiện).
      const inSel = id => !id || !App.pageById(id) || App.isSelected(id);
      const labels = await crm.allLabels();
      $('crmLabel').replaceChildren(h('option', { value: '', textContent: 'Mọi nhãn' }), ...labels.map(l => h('option', { value: l, textContent: l, selected: l === lab })));
      const orders = await DB.get(ORDERS, []);
      const rows = shown = Object.entries(all).filter(([, c]) => inSel(c.pageId) && (!lab || (c.labels || []).includes(lab)) &&
        (!q || norm([c.name, c.pageName, ...(c.labels || []), ...(c.notes || []).map(n => n.text)].join(' ')).includes(q)));
      const cols = [['', 'Chưa phân loại'], ...STAGES.map(s => [s, s])];
      $('crmBoard').replaceChildren(...cols.map(([stage, title]) => {
        const list = rows.filter(([, c]) => (STAGES.includes(c.stage) ? c.stage : '') === stage).sort((a, b) => (b[1].readAt || 0) - (a[1].readAt || 0));
        const col = h('div', { className: 'kcol', dataset: { stage },
          ondragover: e => { e.preventDefault(); col.classList.add('over'); }, ondragleave: () => col.classList.remove('over'),
          ondrop: async e => { e.preventDefault(); col.classList.remove('over'); const key = e.dataTransfer.getData('text/plain'); if (key) { await crm.update(key, { stage }); this.refresh(); } } },
          h('h4', {}, h('span', { textContent: title }), h('span', { className: 'badge', textContent: list.length })),
          ...list.slice(0, 200).map(([key, c]) => h('div', { className: 'kcard', draggable: true, ondragstart: e => e.dataTransfer.setData('text/plain', key) },
            h('a', { href: '#', className: 'n', textContent: c.name || '(không tên)', onclick: e => { e.preventDefault(); App.openConversation?.(c.pageId, c.name); } }),
            h('div', { className: 'hint', textContent: [c.pageName, c.orderStatus, orders.filter(o => o.customerKey === key).length ? `${orders.filter(o => o.customerKey === key).length} đơn` : ''].filter(Boolean).join(' · ') }),
            (c.labels || []).length ? h('div', { className: 'tags' }, ...c.labels.map(l => tag(l))) : null,
            h('button', { type: 'button', className: 'btn btn-ghost btn-sm', textContent: '×', title: 'Xoá khách khỏi danh sách (không ảnh hưởng hội thoại trên Facebook)', style: 'position:absolute;top:4px;right:4px;padding:0 6px',
              onclick: async () => {
                if (!confirm(`Xoá "${c.name || 'khách'}" khỏi danh sách khách? Nhãn, ghi chú của khách này trên trình duyệt sẽ mất.`)) return;
                const cur = await crm.all(); delete cur[key]; await DB.set(CRM, cur); this.refresh();
              } }))));
        return col;
      }));
      const appts = (await DB.get(APPT, [])).filter(a => !a.done && inSel(a.pageId)).sort((a, b) => a.at - b.at);
      $('crmAppts').replaceChildren(h('div', { className: 'card-head' }, h('h3', { className: 'card-title', textContent: `Nhắc hẹn sắp tới (${appts.length})` })),
        ...(appts.length ? appts.slice(0, 20).map(a => h('div', { className: 'row', style: 'padding:4px 0' },
          h('span', { className: 'status ' + (a.at < Date.now() ? 'err' : 'pending'), textContent: fmtShort(a.at) }),
          h('a', { href: '#', textContent: a.name, onclick: e => { e.preventDefault(); App.openConversation?.(a.pageId, a.name); } }),
          h('span', { className: 'muted grow', textContent: a.text }),
          h('button', { className: 'btn btn-ghost btn-sm', textContent: 'Xong', onclick: async () => {
            const list = await DB.get(APPT, []); const x = list.find(y => y.id === a.id); if (x) x.done = true; await DB.set(APPT, list); this.refresh();
          } }))) : [h('div', { className: 'hint', textContent: 'Không có nhắc hẹn. Đặt nhắc trong khung CRM dưới mỗi hội thoại.' })]));
    }
  });
})();
