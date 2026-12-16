// Bảng giá bán (= "Gói bán của tôi" trên PC, kho chung svc.packages): bot bán theo bảng này, khách chọn VIP / thường theo tên gói.
import 'package:flutter/material.dart';

import 'api.dart' show SmmService;
import 'baostar.dart';
import 'cloud.dart';
import 'main.dart';

const tiers = {'': 'Không chia', 'VIP': 'VIP', 'thường': 'Thường'};

/// Tên gói: "Nền tảng · Dịch vụ · VIP|thường" (bot tách nền tảng và gói VIP/thường từ tên).
String pkgName(String plat, String service, String tier) => [plat.trim(), service.trim(), tier].where((x) => x.isNotEmpty).join(' · ');

/// Dán bảng giá, mỗi dòng: Nền tảng | Dịch vụ | VIP/thường/- | giá (đ / 1.000) [| số lượng → gói cố định giá trọn gói].
/// Trả (gói đọc được, các dòng sai).
(List<Map<String, dynamic>>, List<String>) parsePriceLines(String text) {
  final out = <Map<String, dynamic>>[], bad = <String>[];
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final c = line.split('|').map((x) => x.trim()).toList();
    final price = c.length > 3 ? parseMoney(c[3]) : 0, qty = c.length > 4 ? parseMoney(c[4]) : 0;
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
  await Cloud.savePart('svc', {...Cloud.part('svc'), 'packages': parsePriceLines(shopPriceList).$1, 'priceListV1': now()});
}

String pkgPrice(Map p) => p['kind'] == 'fixed' ? '${money((p['price'] ?? 0) as num)} / ${p['qty']}' : '${money(((p['unitPrice'] ?? 0) as num) * 1000)} / 1.000';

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
    Cloud.load(session.token!).then((_) => mounted ? setState(() => pkgs = _read()) : null).whenComplete(() => mounted ? setState(() => busy = false) : null);
  }

  List<Map> _read() =>
      [for (final p in Cloud.part('svc')['packages'] as List? ?? []) Map.of(p as Map)]..sort((a, b) => '${a['name']}'.compareTo('${b['name']}'));

  void _say(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  /// Đọc kho mới nhất rồi chỉ thay danh sách gói (giữ hoá đơn, API key… trong svc).
  Future<void> _save(List<Map> next, String done) async {
    setState(() => busy = true);
    try {
      await Cloud.load(session.token!);
      await Cloud.savePart('svc', {...Cloud.part('svc'), 'packages': next});
      pkgs = _read();
      _say(done);
    } catch (e) {
      _say('Chưa lưu được: $e');
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _paste() async {
    final box = TextEditingController();
    var replace = true;
    final ok = await showDialog<bool>(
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
    await _save([if (!replace) ...pkgs, ...add], 'Đã lưu ${add.length} gói${bad.isEmpty ? '' : ', bỏ ${bad.length} dòng sai'}');
  }

  Future<void> _edit([Map? p]) async {
    final parts = '${p?['name'] ?? ''}'.split(' · ');
    final last = parts.length > 2 ? parts.last : '';
    var tier = last == 'VIP' ? 'VIP' : (last.toLowerCase() == 'thường' ? 'thường' : '');
    final plat = TextEditingController(text: parts.first);
    final svc = TextEditingController(text: parts.length > 1 ? parts.sublist(1, tier.isEmpty ? parts.length : parts.length - 1).join(' · ') : '');
    var fixed = p?['kind'] == 'fixed';
    final price = TextEditingController(
      text: p == null ? '' : money(fixed ? (p['price'] ?? 0) as num : ((p['unitPrice'] ?? 0) as num) * 1000).replaceAll('đ', ''),
    );
    final qty = TextEditingController(text: fixed ? '${p?['qty'] ?? ''}' : '');
    final server = TextEditingController(text: '${p?['serviceId'] ?? ''}');
    var srvName = '${p?['serverName'] ?? ''}'; // tên máy chủ đã chọn, hiện dưới ô
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(c).viewInsets.bottom),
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
              DropdownButtonFormField<String>(
                initialValue: tier,
                decoration: const InputDecoration(labelText: 'Loại gói'),
                items: [for (final e in tiers.entries) DropdownMenuItem(value: e.key == 'Thường' ? 'thường' : e.key, child: Text(e.value))],
                onChanged: (v) => tier = v ?? '',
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
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Số lượng'),
                ),
              TextField(
                controller: price,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: fixed ? 'Giá cả gói (đ)' : 'Giá cho 1.000 (đ)'),
              ),
              TextField(
                controller: server,
                readOnly: true,
                onTap: () async {
                  final s = await Navigator.push<SmmService>(c, MaterialPageRoute(builder: (_) => NewOrderScreen(pickOnly: true, platform: plat.text.trim())));
                  if (s != null) set(() => (server.text = s.id, srvName = s.name));
                },
                decoration: InputDecoration(
                  labelText: 'Máy chủ Baostar (chạm để chọn)',
                  helperText: srvName.isNotEmpty ? srvName : 'Để trống được, chọn sau. Chưa có máy chủ thì đơn không tự chạy.',
                  helperMaxLines: 2,
                  suffixIcon: server.text.isEmpty
                      ? const Icon(Icons.chevron_right)
                      : IconButton(icon: const Icon(Icons.close), onPressed: () => set(() => (server.text = '', srvName = ''))),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Lưu gói')),
            ],
          ),
        ),
      ),
    );
    if (ok != true) return;
    final v = parseMoney(price.text), n = parseMoney(qty.text);
    if (plat.text.trim().isEmpty || svc.text.trim().isEmpty || v <= 0 || (fixed && n <= 0)) return _say('Cần nền tảng, dịch vụ và giá.');
    final next = <String, dynamic>{
      ...?p?.cast<String, dynamic>(),
      'id': p?['id'] ?? uid('pkg'),
      'name': pkgName(plat.text, svc.text, tier),
      'serviceId': server.text.trim(),
      'serverName': server.text.isEmpty ? '' : srvName,
      'kind': fixed ? 'fixed' : 'unit',
      'auto': false,
    }..removeWhere((k, _) => ['qty', 'price', 'unitPrice'].contains(k));
    fixed ? next.addAll({'qty': n, 'price': v}) : next['unitPrice'] = v / 1000;
    await _save([for (final x in pkgs) x['id'] == next['id'] ? next : x, if (p == null) next], 'Đã lưu gói');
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
                    await _save([], 'Đã xoá hết gói');
                },
        ),
      ],
    ),
    floatingActionButton: FloatingActionButton.extended(onPressed: busy ? null : _edit, icon: const Icon(Icons.add), label: const Text('Thêm gói')),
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
                    for (final p in pkgs)
                      ListTile(
                        title: Text('${p['name']}'),
                        subtitle: Text(
                          '${pkgPrice(p)} · ${'${p['serviceId'] ?? ''}'.isEmpty ? '⚠️ chưa chọn máy chủ' : 'MC ${p['serviceId']}${'${p['serverName'] ?? ''}'.isEmpty ? '' : ' · ${p['serverName']}'}'}',
                          style: TextStyle(color: '${p['serviceId'] ?? ''}'.isEmpty ? Colors.orange.shade800 : null),
                        ),
                        onTap: busy ? null : () => _edit(p),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline),
                          onPressed: busy
                              ? null
                              : () => _save([
                                  for (final x in pkgs)
                                    if (x['id'] != p['id']) x,
                                ], 'Đã xoá gói'),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    ),
  );
}
