// Sửa một dòng đơn lỗi (link, UID, máy chủ, số lượng) ngay trên báo giá đã thu rồi lên lại: vẫn mã báo giá cũ để báo khách.
import 'package:flutter/material.dart';

import 'api.dart';
import 'baostar.dart';
import 'cloud.dart';
import 'fbuid.dart';
import 'theme.dart';

/// Máy chủ thay thế: cùng nhóm Baostar, cùng cảm xúc, nhận số lượng [qty]; giá gần máy chủ cũ nhất đứng trước.
List<SmmService> similarServers(List<SmmService> all, SmmService cur, int qty, SvcTree tree) =>
    [
      for (final s in all)
        if (s.id != cur.id &&
            s.category == cur.category &&
            s.needsComments == cur.needsComments &&
            rxLabel(s, tree) == rxLabel(cur, tree) &&
            qty >= s.min &&
            qty <= s.max)
          s,
    ]..sort((a, b) => (a.rate - cur.rate).abs().compareTo((b.rate - cur.rate).abs()));

/// Mở bảng sửa dòng [line] của báo giá [quote]. true = đã lưu, nơi gọi lên đơn lại ([quote] đã được cập nhật theo bản vừa sửa).
Future<bool> editLine(BuildContext context, Map quote, Map line) async =>
    await showModalBottomSheet<bool>(context: context, isScrollControlled: true, builder: (_) => _LineEdit(quote, line)) == true;

class _LineEdit extends StatefulWidget {
  final Map quote, line;
  const _LineEdit(this.quote, this.line);
  @override
  State<_LineEdit> createState() => _LineEditState();
}

class _LineEditState extends State<_LineEdit> {
  Map get l => widget.line;
  late final link = TextEditingController(text: '${l['link'] ?? ''}');
  late final uid = TextEditingController(text: _firstUid());
  late final qty = TextEditingController(text: '${l['qty'] ?? ''}');
  late final comments = TextEditingController(text: '${l['comments'] ?? ''}');
  late String sid = lineServer(l);
  List<SmmService> all = [];
  SvcTree tree = {};
  var err = '', busy = false, getting = false;

  SmmService? get svc => all.where((s) => s.id == sid).firstOrNull;
  bool get _need => needsUid(sid, svc?.name ?? '${l['serviceName'] ?? ''}');
  int get _qty => parseMoney(qty.text);

  /// UID đã dùng cho dòng, hoặc số có sẵn trong link khi Baostar đòi UID; không thì để trống (gửi link).
  String _firstUid() {
    final had = '${l['uid'] ?? ''}', t = '${l['link'] ?? ''}';
    if (RegExp(r'^\d{5,30}$').hasMatch(had)) return had;
    return wantsUidText(l['error']) || needsUid(lineServer(l), '${l['serviceName'] ?? ''}') ? sureUid(t) : '';
  }

  @override
  void initState() {
    super.initState();
    _load();
    _autoUid();
  }

  @override
  void dispose() {
    for (final c in [link, uid, qty, comments]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    void show(List<SmmService> s) {
      if (mounted) setState(() {
        all = s;
        tree = svcTreeOf(s, Cloud.part('svcweb'));
      });
    }

    try {
      final b = await BaostarStore.load(), old = await cachedServices(b.key);
      if (old.isNotEmpty) show(old);
      show(await freshServices(b));
    } catch (e) {
      if (mounted && all.isEmpty) setState(() => err = 'Chưa tải được danh sách máy chủ: ${friendlyError(e)}');
    }
  }

  /// Đổi link thì UID cũ không còn đúng: lấy lại từ link mới, không có thì để trống.
  void _linkChanged(String v) => setState(() {
    uid.text = uid.text.isNotEmpty || _need ? sureUid(v) : '';
    err = '';
  });

  /// Baostar đang đòi UID mà link không có sẵn số: tự lấy luôn, Văn chỉ xem lại.
  void _autoUid() {
    if (uid.text.isEmpty && !getting && (wantsUidText(l['error']) || _need) && isFbLink(link.text.trim())) _getUid();
  }

  void _server(SmmService s) => setState(() {
    sid = s.id;
    if (!all.any((x) => x.id == s.id)) all = [...all, s];
    // Máy chủ nhận link thì gửi link; muốn gửi UID vẫn dán được sau khi đổi.
    uid.text = !_need ? '' : (uid.text.isEmpty ? sureUid(link.text) : uid.text);
    err = '';
  });

  Future<void> _pick() async {
    final p = platformOf('${svc?.category ?? ''} ${l['serviceName']} ${link.text}')?.$1;
    final s = await Navigator.push<SmmService>(context, MaterialPageRoute(builder: (_) => NewOrderScreen(pickOnly: true, platform: p)));
    if (s != null && mounted) _server(s);
  }

  Future<void> _getUid() async {
    final from = link.text.trim(), was = uid.text;
    setState(() => getting = true);
    final v = await fetchUid(from);
    if (!mounted) return;
    setState(() {
      getting = false;
      if (link.text.trim() != from || uid.text != was) return; // vừa đổi link / dán số trong lúc chờ
      if (v.isNotEmpty) uid.text = v;
      err = v.isEmpty ? 'Chưa tự lấy được UID của link này, dán tay giúp nhé.' : '';
    });
  }

  Future<void> save() async {
    final raw = link.text.trim(), s = svc, id = uid.text.trim(), q = _qty;
    final to = RegExp(r'^\d{5,30}$').hasMatch(raw) ? uidUrl(raw) : raw; // dán thẳng UID vào ô link cũng được
    final why = !RegExp(r'^https?://').hasMatch(to)
        ? 'Link phải bắt đầu bằng http(s)://'
        : id.isNotEmpty && !RegExp(r'^\d{5,30}$').hasMatch(id)
        ? 'UID là dãy số.'
        : sid.isEmpty
        ? 'Chọn máy chủ.'
        : q <= 0 || s != null && (q < s.min || q > s.max)
        ? (s == null ? 'Nhập số lượng.' : 'Số lượng phải từ ${count(s.min)} đến ${count(s.max)}.')
        : s != null && s.needsComments && comments.text.trim().isEmpty
        ? 'Máy chủ này cần nội dung bình luận.'
        : '';
    if (why.isNotEmpty) return setState(() => err = why);
    setState(() {
      busy = true;
      err = '';
    });
    try {
      await saveLineEdit(widget.quote, '${l['id']}', link: to, uid: id, svc: s, qty: q, comments: comments.text.trim());
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          err = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = svc, id = linkUid(uid.text), old = '${l['error'] ?? ''}';
    final others = s == null ? const <SmmService>[] : similarServers(all, s, _qty, tree).take(3).toList();
    const gap = SizedBox(height: 12);
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Sửa đơn lỗi · ${widget.quote['payCode'] ?? ''}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            const Text('Lên lại vẫn dùng mã này và số tiền khách đã trả.', style: TextStyle(color: Bs.text2)),
            if (old.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(old, style: const TextStyle(color: Bs.red, fontSize: 13))),
            gap,
            TextField(
              controller: link,
              keyboardType: TextInputType.url,
              onChanged: _linkChanged,
              decoration: InputDecoration(labelText: 'Link', suffixIcon: CopyPaste(link, onChanged: _linkChanged)),
            ),
            gap,
            TextField(
              controller: uid,
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() => err = ''),
              decoration: InputDecoration(
                labelText: 'UID',
                suffixIcon: CopyPaste(uid, onChanged: (_) => setState(() => err = '')),
                helperText: uid.text.trim().isNotEmpty
                    ? 'Baostar sẽ nhận UID này thay cho link.'
                    : _need
                    ? 'Máy chủ này cần UID. Để trống thì app hỏi lúc lên đơn.'
                    : 'Để trống thì gửi link.',
              ),
            ),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(onPressed: getting || busy ? null : _getUid, icon: const Icon(Icons.search, size: 16), label: Text(getting ? 'Đang lấy UID…' : 'Lấy UID')),
                TextButton.icon(onPressed: id.isEmpty ? null : () => openUid(id), icon: const Icon(Icons.open_in_new, size: 16), label: const Text('Mở thử')),
              ],
            ),
            BsGroup(
              margin: EdgeInsets.zero,
              children: [
                ListTile(
                  dense: true,
                  title: Text(s?.name ?? '${l['serviceName'] ?? 'Chưa chọn máy chủ'}', maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text('Máy chủ #$sid${s == null ? '' : ' · gốc ${unitCost(s.rate)}/đv · ${money(s.cost(_qty))}'}'),
                  trailing: TextButton(onPressed: busy ? null : _pick, child: const Text('Đổi')),
                ),
              ],
            ),
            if (others.isNotEmpty) ...[
              const Padding(
                padding: EdgeInsets.only(top: 12, bottom: 4),
                child: Text('Máy chủ cùng loại, chạm để đổi', style: TextStyle(fontSize: 13, color: Bs.text2)),
              ),
              BsGroup(
                margin: EdgeInsets.zero,
                children: [
                  for (final o in others)
                    ListTile(
                      dense: true,
                      title: Text(o.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Text('#${o.id} · gốc ${unitCost(o.rate)}/đv · ${money(o.cost(_qty))}'),
                      onTap: busy ? null : () => _server(o),
                    ),
                ],
              ),
            ],
            gap,
            TextField(
              controller: qty,
              keyboardType: TextInputType.phone,
              inputFormatters: qtyInput,
              onChanged: (_) => setState(() => err = ''),
              decoration: InputDecoration(labelText: 'Số lượng', helperText: s == null ? null : 'Từ ${count(s.min)} đến ${count(s.max)}'),
            ),
            if (s?.needsComments ?? false) ...[
              gap,
              TextField(controller: comments, minLines: 2, maxLines: 6, decoration: const InputDecoration(labelText: 'Nội dung bình luận (mỗi dòng 1 bình luận)')),
            ],
            if (err.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(err, style: const TextStyle(color: Bs.red))),
            const SizedBox(height: 16),
            FilledButton(onPressed: busy ? null : save, child: Text(busy ? 'Đang lưu…' : 'Lưu và lên lại')),
          ],
        ),
      ),
    );
  }
}
