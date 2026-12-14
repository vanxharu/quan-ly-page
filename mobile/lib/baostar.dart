import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'main.dart';

/// API key lưu mã hoá trên máy; lịch sử đơn lưu trong máy.
class BaostarStore {
  static Future<Baostar> load() async => Baostar(await storage.read(key: 'baostarKey') ?? '', await storage.read(key: 'baostarUrl') ?? baostarDefaultUrl);
  static Future<void> save(String key, String url) async {
    await storage.write(key: 'baostarKey', value: key);
    await storage.write(key: 'baostarUrl', value: url);
  }

  static Future<List<Map<String, dynamic>>> orders() async =>
      ((jsonDecode((await SharedPreferences.getInstance()).getString('baostarOrders') ?? '[]') as List).cast<Map<String, dynamic>>());
  static Future<void> saveOrders(List<Map<String, dynamic>> list) async =>
      (await SharedPreferences.getInstance()).setString('baostarOrders', jsonEncode(list.take(200).toList()));
}

String money(num v) => '${v.round().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.')}đ';

class BaostarScreen extends StatefulWidget {
  const BaostarScreen({super.key});
  @override
  State<BaostarScreen> createState() => _BaostarScreenState();
}

class _BaostarScreenState extends State<BaostarScreen> {
  List<Map<String, dynamic>> orders = [];
  String balance = '';

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    orders = await BaostarStore.orders();
    if (mounted) setState(() {});
    try {
      balance = await (await BaostarStore.load()).balance();
    } catch (e) {
      balance = '$e';
    }
    if (mounted) setState(() {});
  }

  Future<void> checkStatus() async {
    final b = await BaostarStore.load();
    for (final o in orders.take(20)) {
      try {
        o['status'] = await b.status('${o['id']}');
      } catch (e) {
        o['status'] = '$e';
      }
    }
    await BaostarStore.saveOrders(orders);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Đơn Baostar'),
      actions: [IconButton(onPressed: checkStatus, tooltip: 'Cập nhật trạng thái', icon: const Icon(Icons.sync))],
    ),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: () async {
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const NewOrderScreen()));
        reload();
      },
      icon: const Icon(Icons.add),
      label: const Text('Tạo đơn'),
    ),
    body: RefreshIndicator(
      onRefresh: reload,
      child: ListView(
        children: [
          ListTile(leading: const Icon(Icons.account_balance_wallet_outlined), title: Text('Số dư: $balance')),
          if (orders.isEmpty)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: Text('Chưa có đơn nào tạo từ app.')),
            ),
          for (final o in orders)
            ListTile(
              title: Text('#${o['id']} · ${o['service']}', maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                '${o['customer'] != null && '${o['customer']}'.isNotEmpty ? '${o['customer']} · ' : ''}${o['link']}\n'
                'SL ${o['qty']} · gốc ${money(o['cost'] ?? 0)}${(o['price'] ?? 0) > 0 ? ' · bán ${money(o['price'])}' : ''} · ${o['status'] ?? 'mới tạo'}',
              ),
              isThreeLine: true,
            ),
        ],
      ),
    ),
  );
}

class NewOrderScreen extends StatefulWidget {
  final String link, customer; // mở từ hội thoại: link khách gửi + tên khách
  const NewOrderScreen({super.key, this.link = '', this.customer = ''});
  @override
  State<NewOrderScreen> createState() => _NewOrderScreenState();
}

class _NewOrderScreenState extends State<NewOrderScreen> {
  List<SmmService> all = [];
  SmmService? svc;
  final search = TextEditingController(),
      link = TextEditingController(),
      qty = TextEditingController(),
      comments = TextEditingController(),
      price = TextEditingController();
  String msg = '';
  bool busy = false;

  @override
  void initState() {
    super.initState();
    link.text = widget.link;
    BaostarStore.load().then((b) => b.services()).then((l) => setState(() => all = l)).catchError((e) => setState(() => msg = '$e'));
  }

  int get q => int.tryParse(qty.text.trim()) ?? 0;

  Future<void> submit() async {
    final s = svc!;
    if (!RegExp(r'^https?://').hasMatch(link.text.trim())) return setState(() => msg = 'Link phải bắt đầu bằng http(s)://');
    if (q < s.min || q > s.max) return setState(() => msg = 'Số lượng phải từ ${s.min} đến ${s.max}.');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Tạo đơn Baostar?'),
        content: Text('${s.name}\n${link.text.trim()}\nSL $q · tiền gốc ${money(s.cost(q))}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Tạo đơn')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      busy = true;
      msg = '';
    });
    try {
      final id = await (await BaostarStore.load()).add(s, link.text.trim(), q, comments: comments.text.trim());
      final list = await BaostarStore.orders();
      list.insert(0, {
        'id': id,
        'service': s.name,
        'link': link.text.trim(),
        'qty': q,
        'cost': s.cost(q),
        'price': int.tryParse(price.text.replaceAll(RegExp(r'\D'), '')) ?? 0,
        'customer': widget.customer,
        'at': DateTime.now().toIso8601String(),
      });
      await BaostarStore.saveOrders(list);
      if (mounted) Navigator.pop(context, id);
    } catch (e) {
      setState(() => msg = '$e');
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final words = search.text.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    final found = all.where((s) => words.every('${s.id} ${s.name} ${s.category}'.toLowerCase().contains)).take(50).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Tạo đơn Baostar')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (svc == null) ...[
            TextField(
              controller: search,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Tìm dịch vụ (vd: like facebook)', prefixIcon: Icon(Icons.search)),
            ),
            if (all.isEmpty && msg.isEmpty) const LinearProgressIndicator(),
            for (final s in found)
              ListTile(
                title: Text('${s.id} · ${s.name}', maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text('${s.category}\n${money(s.rate)}/1000 · ${s.min}–${s.max}'),
                isThreeLine: true,
                onTap: () => setState(() => svc = s),
              ),
          ] else ...[
            Card(
              child: ListTile(
                title: Text(svc!.name),
                subtitle: Text('${money(svc!.rate)}/1000 · ${svc!.min}–${svc!.max}'),
                trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => svc = null)),
              ),
            ),
            TextField(
              controller: link,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: 'Link'),
            ),
            TextField(
              controller: qty,
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: 'Số lượng', helperText: q > 0 ? 'Tiền gốc ${money(svc!.cost(q))}' : null),
            ),
            TextField(
              controller: price,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Giá bán cho khách (đ, không bắt buộc)'),
            ),
            if (svc!.needsComments)
              TextField(
                controller: comments,
                maxLines: 5,
                decoration: const InputDecoration(labelText: 'Bình luận (mỗi dòng 1 bình luận)'),
              ),
            const SizedBox(height: 16),
            FilledButton(onPressed: busy ? null : submit, child: Text(busy ? 'Đang tạo…' : 'Tạo đơn')),
          ],
          if (msg.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(msg, style: const TextStyle(color: Colors.red)),
            ),
        ],
      ),
    );
  }
}
