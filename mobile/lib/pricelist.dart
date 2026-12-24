// Bảng giá bán (= "Gói bán của tôi" trên PC, kho chung svc.packages): bot bán theo bảng này, khách chọn VIP / thường theo tên gói.
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart' show SmmService, friendlyError;
import 'baostar.dart';
import 'cloud.dart';
import 'main.dart';
import 'theme.dart';

/// Tên gói: "Nền tảng · Dịch vụ · VIP|thường" (bot tách nền tảng và gói VIP/thường từ tên).
/// Tách đuôi loại gói: "Facebook · Like · VIP" → ("Facebook · Like", "VIP").
(String, String) tierOf(String name) {
  final p = name.split(' · '), last = p.length > 2 ? p.last : '';
  final t = last == 'VIP' ? 'VIP' : (last.toLowerCase() == 'thường' ? 'thường' : '');
  return (t.isEmpty ? name : p.take(p.length - 1).join(' · '), t);
}

String pkgName(String plat, String service, String tier) => [plat.trim(), service.trim(), tier].where((x) => x.isNotEmpty).join(' · ');

/// Dán bảng giá, mỗi dòng: Nền tảng | Dịch vụ | VIP/thường/- | giá (đ / 1.000) [| số lượng → gói cố định giá trọn gói].
/// Trả (gói đọc được, các dòng sai).
(List<Map<String, dynamic>>, List<String>) parsePriceLines(String text) {
  final out = <Map<String, dynamic>>[], bad = <String>[];
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final c = line.split('|').map((x) => x.trim()).toList();
    final price = c.length > 3 ? parsePrice(c[3]) : 0, qty = c.length > 4 ? parseMoney(c[4]) : 0;
    if (c.length < 4 || c[0].isEmpty || c[1].isEmpty || price <= 0) {
      bad.add(line);
      continue;
    }
    final t = c[2].toLowerCase(), tier = t.contains('vip') ? 'VIP' : (t.startsWith('th') ? 'thường' : '');
    out.add({
      'id': uid('pkg'),
      'name': pkgName(c[0], c[1], tier),
      'serviceId': '',
      if (qty > 0) ...{'kind': 'fixed', 'qty': qty, 'price': price} else ...{'kind': 'unit', 'unitPrice': price / 1000},
    });
  }
  return (out, bad);
}

/// Bảng giá shop của Văn (chép từ 4 ảnh /bgfb /bgtt /bgig /bgyt, 16/12/2026), chưa gắn máy chủ.
const shopPriceList = '''
Facebook | Follow cá nhân | thường | 70000
Facebook | Follow cá nhân | VIP | 100000
Facebook | Follow fanpage | thường | 80000
Facebook | Follow fanpage | VIP | 140000
Facebook | Thành viên nhóm | - | 100000
Facebook | Like bài viết | - | 50000
Facebook | Cảm xúc tuỳ chọn | - | 80000
Facebook | Comment | - | 1000000
Facebook | Share | thường | 50000
Facebook | Share | VIP | 200000
Facebook | View video | - | 20000
Facebook | Like tự động 30 ngày | - | 150000 | 1
TikTok | Follow | thường | 120000
TikTok | Follow | VIP | 300000
TikTok | Tim video | thường | 30000
TikTok | Tim video | VIP | 80000
TikTok | View video | thường | 10000
TikTok | View video | VIP | 30000
TikTok | Bình luận | - | 1500000
TikTok | Share | - | 50000
TikTok | Mắt live 30 phút | - | 300000
TikTok | Tim live | - | 10000
Instagram | Follow | thường | 70000
Instagram | Follow | VIP | 100000
Instagram | Like bài viết | thường | 50000
Instagram | Like bài viết | VIP | 80000
Instagram | Comment | thường | 500000
Instagram | Comment | VIP | 800000
Instagram | View story | - | 20000
Instagram | Mắt live 60 phút | - | 500000
YouTube | Sub | - | 999000
YouTube | Like | - | 100000
YouTube | Comment | - | 600000
YouTube | Mắt live 60 phút | - | 500000
YouTube | View | - | 100000
''';

/// Một lần cho cả tài khoản (cờ trong kho, máy khác / PC không nạp lại): thay toàn bộ gói cũ bằng bảng giá shop.
Future<void> seedShopPrices() async {
  if (Cloud.part('svc')['priceListV1'] != null) return;
  await Cloud.updatePart('svc', (svc) => svc['priceListV1'] != null ? null : {...svc, 'packages': parsePriceLines(shopPriceList).$1, 'priceListV1': now()});
}

/// Giá in ra ô sửa, giữ phần lẻ (12,5 chứ không làm tròn 13): 12500 → "12.500", 12.5 → "12,5".
String priceText(num v) {
  final c = (v * 100).round(), frac = (c % 100).toString().padLeft(2, '0').replaceAll(RegExp(r'0+$'), '');
  return money(c ~/ 100).replaceAll('đ', '') + (frac.isEmpty ? '' : ',$frac');
}

/// Như parseMoney nhưng nhận phần lẻ 1–2 số sau dấu , hoặc . ("12,5" / "12.5" → 12.5; "1.500" vẫn là 1500).
num parsePrice(String s) {
  final m = RegExp(r'^(.*\d)[.,](\d{1,2})$').firstMatch(s.trim().replaceAll(RegExp(r'\s|đ'), ''));
  return m == null ? parseMoney(s) : parseMoney(m[1]!) + int.parse(m[2]!) / pow(10, m[2]!.length);
}

String pkgPrice(Map p) =>
    p['kind'] == 'fixed' ? '${money((p['price'] ?? 0) as num)} / ${p['qty']}' : '${priceText(((p['unitPrice'] ?? 0) as num) * 1000)}đ / 1.000';

class PriceListScreen extends StatefulWidget {
  const PriceListScreen({super.key});
  @override
  State<PriceListScreen> createState() => _PriceListState();
}

class _PriceListState extends State<PriceListScreen> {
  List<Map> pkgs = [];
  bool busy = true;

  @override
  void initState() {
    super.initState();
    pkgs = _read();
    Cloud.load(session.token!).then<void>((_) => mounted ? setState(() => pkgs = _read()) : null).catchError((Object e) => _say('Chưa tải được bảng giá mới nhất: ${friendlyError(e)}')).whenComplete(() => mounted ? setState(() => busy = false) : null);
  }

  List<Map> _read() =>
      [for (final p in Cloud.part('svc')['packages'] as List? ?? []) Map.of(p as Map)]..sort((a, b) => '${a['name']}'.compareTo('${b['name']}'));

  void _say(String t) => !mounted ? null : ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  /// Đọc kho mới nhất rồi chỉ thay danh sách gói (giữ hoá đơn, API key… trong svc).
  /// [change] áp lên danh sách gói vừa tải về (không phải bản đang hiện): gói PC thêm / sửa trong lúc màn này mở không bị đè mất.
  Future<void> _save(List<Map> Function(List<Map> fresh) change, String done) async {
    if (!mounted) return;
    setState(() => busy = true);
    try {
      await Cloud.updatePart('svc', (svc) => {...svc, 'packages': change(_read())});
      pkgs = _read();
      _say(done);
    } catch (e) {
      _say('Chưa lưu được: ${friendlyError(e)}');
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _paste() async {
    final box = TextEditingController();
    var replace = true;
    final ok = await bsDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Dán bảng giá'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Mỗi dòng: Nền tảng | Dịch vụ | VIP/thường/- | giá cho 1.000\nGói trọn gói thêm | số lượng (giá là giá cả gói).',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: box,
                  minLines: 6,
                  maxLines: 12,
                  decoration: const InputDecoration(hintText: 'Facebook | Tăng like bài viết | VIP | 60000\nFacebook | Tăng like bài viết | thường | 30000'),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: replace,
                  onChanged: (v) => set(() => replace = v ?? true),
                  title: const Text('Xoá hết gói cũ, chỉ giữ bảng này'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Thôi')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Lưu')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final (add, bad) = parsePriceLines(box.text);
    if (add.isEmpty) return _say('Không đọc được dòng nào. Kiểm tra dấu | giữa các cột.');
    await _save((fresh) => [if (!replace) ...fresh, ...add], 'Đã lưu ${add.length} gói${bad.isEmpty ? '' : ', bỏ ${bad.length} dòng sai'}');
  }

  /// Sửa 1 dịch vụ (gộp gói VIP + thường cùng tên): mỗi loại có giá + máy chủ riêng. [group] rỗng = thêm mới.
  Future<void> _edit([List<Map> group = const []]) async {
    final (base, _) = group.isEmpty ? ('', '') : tierOf('${group.first['name']}');
    final parts = base.split(' · ');
    final plat = TextEditingController(text: parts.first);
    final svc = TextEditingController(text: parts.skip(1).join(' · '));
    var split = group.any((p) => tierOf('${p['name']}').$2.isNotEmpty);
    var fixed = group.isNotEmpty && group.first['kind'] == 'fixed';
    final qty = TextEditingController(text: fixed ? '${group.first['qty'] ?? ''}' : '');
    // Mỗi loại: giá, máy chủ, tên máy chủ, tự tách cảm xúc.
    final rows = {
      for (final t in ['', 'VIP', 'thường'])
        t: () {
          final p = group.where((p) => tierOf('${p['name']}').$2 == t).firstOrNull;
          final price = p == null ? 0 : (p['kind'] == 'fixed' ? (p['price'] ?? 0) as num : ((p['unitPrice'] ?? 0) as num) * 1000);
          return (
            p: p,
            price: TextEditingController(text: price > 0 ? priceText(price) : ''),
            server: TextEditingController(text: '${p?['serviceId'] ?? ''}'),
            name: ValueNotifier('${p?['serverName'] ?? ''}'),
            splitRx: ValueNotifier(p?['splitRx'] != false), // VIP mặc định tách
            limits: ValueNotifier<(Object?, Object?)>((p?['min'], p?['max'])), // giới hạn số lượng của máy chủ (bot không nhận số ngoài khoảng)
          );
        }(),
    };
    Widget tierBox(BuildContext c, StateSetter set, String t) {
      final r = rows[t]!;
      return Card(
        margin: const EdgeInsets.only(top: 10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (t.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(t == 'VIP' ? '⭐ VIP' : '💰 Thường', style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
              TextField(
                controller: r.price,
                keyboardType: TextInputType.phone, // bàn phím số 3×4
                inputFormatters: qtyInput,
                decoration: InputDecoration(labelText: fixed ? 'Giá cả gói (đ)' : 'Giá cho 1.000 (đ)'),
              ),
              TextField(
                controller: r.server,
                readOnly: true,
                onTap: () async {
                  final s = await Navigator.push<SmmService>(c, MaterialPageRoute(builder: (_) => NewOrderScreen(pickOnly: true, platform: plat.text.trim())));
                  if (s != null) set(() => (r.server.text = s.id, r.name.value = s.name, r.limits.value = (s.min, s.max)));
                },
                decoration: InputDecoration(
                  labelText: 'Máy chủ Baostar (chạm để chọn)',
                  helperText: r.name.value.isNotEmpty ? r.name.value : 'Để trống được, chọn sau. Chưa có máy chủ thì đơn không tự chạy.',
                  helperMaxLines: 2,
                  suffixIcon: r.server.text.isEmpty
                      ? const Icon(Icons.chevron_right)
                      : IconButton(icon: const Icon(Icons.close), onPressed: () => set(() => (r.server.text = '', r.name.value = ''))),
                ),
              ),
              if (t == 'VIP' && !fixed)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Tự tách đơn theo cảm xúc'),
                  subtitle: const Text('Máy chủ có cảm xúc: chia like/love/care/haha/wow tự nhiên, mỗi cảm xúc 1 đơn.'),
                  value: r.splitRx.value,
                  onChanged: (v) => set(() => r.splitRx.value = v),
                ),
            ],
          ),
        ),
      );
    }

    var err = '';
    bool bad() =>
        plat.text.trim().isEmpty ||
        svc.text.trim().isEmpty ||
        (fixed && parseMoney(qty.text) <= 0) ||
        (split ? ['VIP', 'thường'] : ['']).any((t) => parsePrice(rows[t]!.price.text) <= 0);
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(c).viewInsets.bottom),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: plat,
                  decoration: const InputDecoration(labelText: 'Nền tảng (Facebook, TikTok…)'),
                ),
                TextField(
                  controller: svc,
                  decoration: const InputDecoration(labelText: 'Dịch vụ (khách thấy)'),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Chia gói VIP / thường'),
                  value: split,
                  onChanged: (v) => set(() => split = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Gói trọn gói (số lượng cố định)'),
                  value: fixed,
                  onChanged: (v) => set(() => fixed = v),
                ),
                if (fixed)
                  TextField(
                    controller: qty,
                    keyboardType: TextInputType.phone, // bàn phím số 3×4
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(labelText: 'Số lượng'),
                  ),
                for (final t in split ? ['VIP', 'thường'] : ['']) tierBox(c, set, t),
                const SizedBox(height: 12),
                if (err.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(err, style: const TextStyle(color: Bs.red))),
                FilledButton(
                  // Thiếu ô nào thì báo ngay trong bảng, không đóng làm mất chữ đã nhập.
                  onPressed: () => bad()
                      ? set(() => err = 'Cần nền tảng, dịch vụ${fixed ? ', số lượng' : ''} và giá${split ? ' cho cả VIP và thường' : ''}.')
                      : Navigator.pop(c, true),
                  child: const Text('Lưu'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (ok != true) return;
    final n = parseMoney(qty.text), use = split ? ['VIP', 'thường'] : [''];
    final next = [
      for (final t in use)
        () {
          final r = rows[t]!, v = parsePrice(r.price.text);
          // Bỏ chia → gói "không chia" dùng lại gói VIP/thường cũ (giữ id cho báo giá đang chờ).
          final old = r.p ?? (t.isEmpty ? group.firstOrNull : null);
          return <String, dynamic>{
              ...?old?.cast<String, dynamic>(),
              'id': old?['id'] ?? uid('pkg'),
              'name': pkgName(plat.text, svc.text, t),
              'serviceId': r.server.text.trim(),
              'serverName': r.server.text.isEmpty ? '' : r.name.value,
              'min': r.server.text.isEmpty ? null : r.limits.value.$1,
              'max': r.server.text.isEmpty ? null : r.limits.value.$2,
              'splitRx': t == 'VIP' && !fixed && r.splitRx.value,
              'kind': fixed ? 'fixed' : 'unit',
              'auto': false,
            }
            ..removeWhere((k, _) => ['qty', 'price', 'unitPrice'].contains(k))
            ..addAll(fixed ? {'qty': n, 'price': v} : {'unitPrice': v / 1000});
        }(),
    ];
    final gone = {for (final p in group) p['id']};
    await _save(
      (fresh) => [
        for (final x in fresh)
          if (!gone.contains(x['id'])) x,
        ...next,
      ],
      'Đã lưu',
    );
  }

  /// Gói gộp theo dịch vụ (bỏ đuôi VIP / thường), giữ thứ tự tên.
  Map<String, List<Map>> get groups {
    final g = <String, List<Map>>{};
    for (final p in pkgs) {
      (g[tierOf('${p['name']}').$1] ??= []).add(p);
    }
    for (final l in g.values) {
      l.sort((a, b) => (tierOf('${b['name']}').$2 == 'VIP' ? 1 : 0) - (tierOf('${a['name']}').$2 == 'VIP' ? 1 : 0));
    }
    return g;
  }

  String _line(Map p) {
    final t = tierOf('${p['name']}').$2, srv = '${p['serviceId'] ?? ''}';
    return '${t.isEmpty ? '' : '${t == 'VIP' ? 'VIP' : 'Thường'}: '}${pkgPrice(p)} · '
        '${srv.isEmpty ? '⚠️ chưa chọn máy chủ' : 'MC $srv${t == 'VIP' && p['kind'] != 'fixed' && p['splitRx'] != false ? ' · tách cảm xúc' : ''}'}';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Bảng giá bán'),
      actions: [
        IconButton(tooltip: 'Dán bảng giá', icon: const Icon(Icons.content_paste), onPressed: busy ? null : _paste),
        IconButton(
          tooltip: 'Xoá hết gói',
          icon: const Icon(Icons.delete_sweep_outlined),
          onPressed: busy || pkgs.isEmpty
              ? null
              : () async {
                  if (await confirm(context, 'Xoá hết ${pkgs.length} gói?', 'Bot sẽ không bán gói nào cho tới khi Văn thêm gói mới.'))
                    await _save((_) => [], 'Đã xoá hết gói');
                },
        ),
      ],
    ),
    floatingActionButton: Pressable(scale: .93, child: FloatingActionButton.extended(onPressed: busy ? null : _edit, icon: const Icon(Icons.add), label: const Text('Thêm dịch vụ'))),
    body: Column(
      children: [
        if (busy) const LinearProgressIndicator(),
        Expanded(
          child: pkgs.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text('Chưa có gói. Bấm 📋 để dán cả bảng giá, hoặc + để thêm từng gói.', textAlign: TextAlign.center),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.only(bottom: 88),
                  children: [
                    for (final e in groups.entries)
                      ListTile(
                        title: Text(e.key),
                        subtitle: Text(
                          e.value.map(_line).join('\n'),
                          style: TextStyle(color: e.value.any((p) => '${p['serviceId'] ?? ''}'.isEmpty) ? Bs.amberDark : null),
                        ),
                        isThreeLine: e.value.length > 1,
                        onTap: busy ? null : () => _edit(e.value),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline),
                          onPressed: busy
                              ? null
                              : () async {
                                  if (!await confirm(context, 'Xoá ${e.key}?', 'Bot sẽ không bán dịch vụ này nữa.')) return;
                                  final gone = {for (final p in e.value) p['id']};
                                  _save(
                                    (fresh) => [
                                      for (final x in fresh)
                                        if (!gone.contains(x['id'])) x,
                                    ],
                                    'Đã xoá ${e.key}',
                                  );
                                },
                        ),
                      ),
                  ],
                ),
        ),
      ],
    ),
  );
}
