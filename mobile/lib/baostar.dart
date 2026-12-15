import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'cloud.dart';
import 'main.dart';

/// API key Baostar lưu mã hoá trên máy (tự lấy từ web nếu đã nhập ở PC).
class BaostarStore {
  static Future<Baostar> load() async => Baostar(await storage.read(key: 'baostarKey') ?? '', await storage.read(key: 'baostarUrl') ?? baostarDefaultUrl);
  static Future<void> save(String key, String url) async {
    await storage.write(key: 'baostarKey', value: key);
    await storage.write(key: 'baostarUrl', value: url);
  }
}

String money(num v) => '${v.round().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.')}đ';

/// "70k" → 70000, "1.200.000đ" → 1200000.
int parseMoney(String s) {
  final t = s.toLowerCase().replaceAll(RegExp(r'[\s.,đ]'), '');
  final k = RegExp(r'^(\d+)k$').firstMatch(t);
  return k != null ? int.parse(k[1]!) * 1000 : int.tryParse(t.replaceAll(RegExp(r'\D'), '')) ?? 0;
}

const banks = {
  '970436': 'Vietcombank', '970415': 'VietinBank', '970418': 'BIDV', '970405': 'Agribank', '970422': 'MBBank', '970407': 'Techcombank', //
  '970416': 'ACB', '970432': 'VPBank', '970423': 'TPBank', '970403': 'Sacombank', '970437': 'HDBank', '970441': 'VIB', '970443': 'SHB',
  '970431': 'Eximbank', '970426': 'MSB', '970448': 'OCB', '970440': 'SeABank', '970449': 'LPBank', '963388': 'Timo', '546034': 'CAKE',
};

Map get invoice => Cloud.part('svc')['invoice'] as Map? ?? {};

/// Tỉ giá USD trong cài đặt dịch vụ của PC (phần 'svc' trong kho); trống/0 → 27000 như PC.
num get usdRate {
  final r = num.tryParse('${Cloud.part('svc')['usdRate']}') ?? 0;
  return r > 0 ? r : 27000;
}

/// Tạo đơn Baostar cho một dòng báo giá và lưu đơn vào dữ liệu chung với PC. Trả mã đơn Baostar.
Future<String> placeLine(Map quote, Map line) async {
  final b = await BaostarStore.load();
  final svc = SmmService('${line['serviceId']}', '${line['serviceName']}', '', 0, 0, 0);
  final id = await b.add(svc, '${line['link']}', (line['qty'] as num).toInt(), comments: '${line['comments'] ?? ''}');
  final rec = orderRecord(providerOrderId: id, provider: Uri.parse(b.url).host, line: line, quote: quote);
  await Cloud.saveList('orders', upsert: [rec]).catchError((_) {}); // đơn đã chạy trên Baostar: lỗi lưu chung không được chặn
  return id;
}

/// Dòng báo giá đã tạo đơn trong lần mở app này (mã dòng → mã đơn): lưu chung lỗi hết thì bấm lại vẫn không tạo trùng đơn.
final _placed = <String, String>{};

/// Khách đã trả tiền: tạo đơn cho mọi dòng chưa tạo, rồi bỏ báo giá khỏi danh sách chờ.
Future<List<String>> placeQuote(Map q) async {
  q['state'] = 'paid';
  q['paidAmount'] = q['sell'];
  q['paidAt'] = now();
  final ids = <String>[];
  // Lưu báo giá sau mỗi đơn: dòng sau lỗi thì bấm lại không tạo trùng đơn (tiền thật) cho dòng đã chạy.
  await Cloud.saveList('quotes', upsert: [q]);
  for (final l in (q['lines'] as List).whereType<Map>()) {
    // Đã có đơn cho dòng này (lần trước lưu báo giá lỗi) → dùng lại mã đơn, không tạo lần nữa.
    l['providerOrderId'] ??=
        Cloud.items('orders').where((o) => '${o['quoteLineId']}' == '${l['id']}' && o['payCode'] == q['payCode']).firstOrNull?['providerOrderId'] ??
        _placed['${q['payCode']}|${l['id']}'];
    if (l['providerOrderId'] != null) continue;
    l['providerOrderId'] = _placed['${q['payCode']}|${l['id']}'] = await placeLine(q, l);
    ids.add('${l['providerOrderId']}');
    await Cloud.saveList('quotes', upsert: [q]).catchError((_) {});
  }
  await Cloud.saveList('quotes', remove: ['${q['id']}']);
  return ids;
}

// Trạng thái Baostar → trạng thái đơn chung, giống mapStatus của PC (js/services.js).
final _final = RegExp(r'^(completed|partial|canceled|cancelled|refunded)$', caseSensitive: false);
String mapStatus(String s) => RegExp(r'^(completed|partial)$', caseSensitive: false).hasMatch(s)
    ? 'done'
    : RegExp(r'^(canceled|cancelled|refunded)$', caseSensitive: false).hasMatch(s)
    ? 'cancelled'
    : RegExp('progress|processing', caseSensitive: false).hasMatch(s)
    ? 'shipping'
    : 'new';
Map setSvcStatus(Map o, String st) {
  o['svcStatus'] = st;
  o['status'] = mapStatus(st);
  if (_final.hasMatch(st) && o['status'] == 'done' && (o['completedAt'] ?? 0) == 0) o['completedAt'] = DateTime.now().millisecondsSinceEpoch;
  return o;
}

String quoteText(Map q) {
  final inv = invoice;
  // PC lưu ô trống là '' (không phải null) → kiểm tra rỗng như PC.
  final bank = '${inv['acc'] ?? ''}'.isEmpty
      ? ''
      : '\n🏦 ${banks['${inv['bin']}'] ?? 'Ngân hàng'} · STK ${inv['acc']}${'${inv['holder'] ?? ''}'.isNotEmpty ? ' · ${inv['holder']}' : ''}';
  return '🧾 Báo giá: ${q['displayName']}\n'
      'Số lượng: ${q['qty']}\n'
      '💰 Thành tiền: ${money(quoteDue(q))}$bank\n'
      'Nội dung chuyển khoản: ${q['payCode']}\n'
      'Bạn chuyển khoản xong báo shop, shop chạy đơn ngay ạ ❤️';
}

/// Tab Đơn hàng: số liệu hôm nay/tháng, báo giá chờ thanh toán, đơn gần đây (chung với PC).
class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});
  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  String balance = '', error = '';
  bool loading = false;
  final busy = <String>{};
  Map<String, String> pics = {}; // ảnh khách theo psid và theo crmKey, lấy từ hộp thư đã lưu trên máy

  @override
  void initState() {
    super.initState();
    _loadPics();
    reload();
  }

  Future<void> _loadPics() async {
    try {
      final rows = jsonDecode((await SharedPreferences.getInstance()).getString('convCache') ?? '[]') as List;
      final m = <String, String>{};
      for (final r in rows.whereType<Map>()) {
        final pic = '${r['pic'] ?? ''}';
        if (pic.isEmpty) continue;
        m['${r['psid']}'] = pic;
        m[crmKey('${r['page_id']}', '${r['name'] ?? ''}')] = pic;
      }
      if (mounted) setState(() => pics = m);
    } catch (_) {}
  }

  /// Thẻ đơn/báo giá: ảnh khách (góc có ảnh Page chốt đơn), logo nền tảng, màu theo trạng thái.
  Widget _card(Map o, {required String amount, required String status, required Color color, String extra = '', Widget? trailing}) {
    final name = '${o['customer']?['name'] ?? 'Khách'}';
    final page = session.pages.where((p) => p.id == '${o['pageKey'] ?? ''}').firstOrNull;
    final pagePic = '${o['pageAvatar'] ?? ''}'.isNotEmpty ? '${o['pageAvatar']}' : page?.picture ?? '';
    final pageName = '${o['pageName'] ?? ''}'.isNotEmpty ? '${o['pageName']}' : page?.name ?? '';
    final pic = pics['${o['psid'] ?? ''}'] ?? pics['${o['customerKey'] ?? ''}'] ?? '';
    final service = '${o['displayName'] ?? o['serviceName'] ?? (o['items'] as List?)?.firstOrNull?['name'] ?? 'Đơn'}';
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: color, width: 4)),
        ),
        padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 48,
              height: 48,
              child: Stack(
                children: [
                  avatar(pic, name, r: 22),
                  if (pagePic.isNotEmpty || pageName.isNotEmpty)
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: CircleAvatar(radius: 10, backgroundColor: Colors.white, child: avatar(pagePic, pageName, r: 8.5)),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text(
                        amount,
                        style: TextStyle(fontWeight: FontWeight.w700, color: color),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      platformLogo('$service ${o['serviceName'] ?? ''} ${o['link'] ?? ''}', size: 18),
                      const SizedBox(width: 6),
                      Expanded(child: Text(service, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(10)),
                        child: Text(
                          status,
                          style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (extra.isNotEmpty) Text(extra, style: const TextStyle(fontSize: 12, color: Colors.black54)),
                    ],
                  ),
                  if (pageName.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      'Chốt ở $pageName',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: Colors.black45),
                    ),
                  ],
                ],
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }

  Future<void> reload() async {
    if (session.token == null || !mounted) return; // gọi sau await: màn có thể đã đóng
    setState(() => loading = true);
    try {
      await Cloud.load(session.token!);
      error = '';
    } catch (e) {
      error = 'Không đọc được dữ liệu chung: $e';
    }
    if (mounted) setState(() => loading = false);
    try {
      balance = await (await BaostarStore.load()).balance();
    } catch (e) {
      balance = '$e';
    }
    if (mounted) setState(() {});
  }

  Future<void> paid(Map q) async {
    final ok = await confirm(
      context,
      'Đã nhận ${money(quoteDue(q))} từ ${q['customer']?['name'] ?? 'khách'}?',
      'App sẽ tạo đơn Baostar cho báo giá ${q['payCode']}.',
    );
    if (!ok) return;
    setState(() => busy.add('${q['id']}'));
    try {
      final ids = await placeQuote(q);
      snack('Đã tạo đơn ${ids.map((i) => '#$i').join(', ')}');
    } catch (e) {
      snack('Lỗi tạo đơn: $e');
    }
    busy.remove('${q['id']}');
    reload();
  }

  Future<void> cancel(Map q) async {
    if (!await confirm(context, 'Huỷ báo giá ${q['payCode']}?', 'Báo giá bị xoá ở cả app và PC.')) return;
    await Cloud.saveList('quotes', remove: ['${q['id']}']).catchError((e) => snack('$e'));
    reload();
  }

  Future<void> refreshStatus(List<Map> orders) async {
    final b = await BaostarStore.load();
    final changed = <Map>[];
    for (final o
        in orders
            .where((o) => o['providerOrderId'] != null && !RegExp('Completed|Canceled|Refunded', caseSensitive: false).hasMatch('${o['svcStatus']}'))
            .take(20)) {
      try {
        final st = (await b.status('${o['providerOrderId']}')).split(' ·').first;
        if (st != o['svcStatus']) changed.add(setSvcStatus(o, st));
      } catch (_) {}
    }
    // Đơn bản cũ của app chỉ ghi svcStatus (PC không xem lại đơn đã xong) → sửa trạng thái chung cho đúng.
    for (final o in orders.where((o) => (o['status'] ?? 'new') == 'new' && _final.hasMatch('${o['svcStatus']}') && !changed.contains(o))) {
      changed.add(setSvcStatus(o, '${o['svcStatus']}'));
    }
    if (changed.isNotEmpty) await Cloud.saveList('orders', upsert: changed).catchError((_) {});
    snack(changed.isEmpty ? 'Trạng thái đơn chưa đổi.' : 'Đã cập nhật ${changed.length} đơn.');
    reload();
  }

  void snack(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  @override
  Widget build(BuildContext context) {
    final quotes = Cloud.items('quotes').where((q) => !quoteExpired(q) || q['state'] == 'paid').toList()
      ..sort((a, b) => ((b['at'] ?? 0) as num).compareTo((a['at'] ?? 0) as num));
    final orders = Cloud.items('orders')..sort((a, b) => ((b['at'] ?? 0) as num).compareTo((a['at'] ?? 0) as num));
    final t = DateTime.now(), day = DateTime(t.year, t.month, t.day).millisecondsSinceEpoch, month = DateTime(t.year, t.month).millisecondsSinceEpoch;
    Widget stat(String label, int from) {
      // Như PC: đơn huỷ / hoàn tiền không tính doanh thu, lãi.
      final os = orders.where(
        (o) => ((o['at'] ?? 0) as num) >= from && o['status'] != 'cancelled' && !RegExp('cancel|refund', caseSensitive: false).hasMatch('${o['svcStatus']}'),
      );
      final sell = os.fold<num>(0, (s, o) => s + orderSell(o)), cost = os.fold<num>(0, (s, o) => s + orderCost(o));
      return Expanded(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(color: Colors.black54)),
                Text(money(sell), style: Theme.of(context).textTheme.titleLarge),
                Text('${os.length} đơn · lãi ${money(sell - cost)}', style: const TextStyle(fontSize: 12)),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Đơn hàng'),
        actions: [IconButton(onPressed: () => refreshStatus(orders), tooltip: 'Cập nhật trạng thái đơn', icon: const Icon(Icons.sync))],
        bottom: loading ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2)) : null,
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
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 88),
          children: [
            Row(children: [stat('Hôm nay', day), stat('Tháng này', month)]),
            ListTile(dense: true, leading: const Icon(Icons.account_balance_wallet_outlined), title: Text('Số dư Baostar: $balance')),
            if (error.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.warning_amber, color: Colors.orange),
                title: Text(error),
              ),
            if (quotes.isNotEmpty) _header('Chờ thanh toán (${quotes.length})'),
            for (final q in quotes)
              _card(
                q,
                amount: money(quoteDue(q) > 0 ? quoteDue(q) : (q['sell'] ?? 0) as num),
                status: q['state'] == 'paid' ? 'Đã thu, chưa tạo đơn' : 'Chờ chuyển khoản',
                color: q['state'] == 'paid' ? Colors.blue.shade700 : Colors.orange.shade800,
                extra: 'SL ${q['qty']} · ${q['payCode']}',
                trailing: busy.contains('${q['id']}')
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                      )
                    : PopupMenuButton<String>(
                        onSelected: (v) => v == 'paid' ? paid(q) : cancel(q),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'paid', child: Text('Đã nhận tiền → tạo đơn')),
                          PopupMenuItem(value: 'cancel', child: Text('Huỷ báo giá')),
                        ],
                      ),
              ),
            _header('Đơn gần đây'),
            if (orders.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('Chưa có đơn.')),
              ),
            for (final o in orders.take(100))
              _card(
                o,
                amount: money(orderSell(o)),
                status: statusVi('${o['svcStatus'] ?? o['status'] ?? ''}'),
                color: statusColor('${o['svcStatus'] ?? o['status'] ?? ''}'),
                extra: '${o['providerOrderId'] != null ? '#${o['providerOrderId']} · ' : ''}lãi ${money(orderSell(o) - orderCost(o))} · ${shortDate(o['at'])}',
              ),
          ],
        ),
      ),
    );
  }

  Widget _header(String s) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 16, 8, 4),
    child: Text(s, style: Theme.of(context).textTheme.titleMedium),
  );
}

/// Trạng thái đơn Baostar → chữ Việt + màu.
String statusVi(String s) => switch (s.toLowerCase()) {
  'completed' || 'done' => 'Hoàn thành',
  'pending' || 'new' => 'Chờ chạy',
  'in progress' || 'processing' || 'shipping' => 'Đang chạy',
  'partial' => 'Chạy một phần',
  'canceled' || 'cancelled' => 'Đã huỷ',
  'refunded' => 'Hoàn tiền',
  '' => 'Đơn',
  _ => s,
};
Color statusColor(String s) => switch (s.toLowerCase()) {
  'completed' || 'done' => Colors.green.shade700,
  'in progress' || 'processing' || 'shipping' => Colors.blue.shade700,
  'partial' => Colors.amber.shade800,
  'canceled' || 'cancelled' || 'refunded' => Colors.red.shade700,
  _ => Colors.orange.shade800,
};

String shortDate(dynamic ms) {
  if (ms is! num) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms.toInt());
  return '${d.day}/${d.month} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

Future<bool> confirm(BuildContext context, String title, String body) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Không')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Đồng ý')),
        ],
      ),
    ) ==
    true;

/// Kết quả khi mở từ hội thoại: báo giá cần gửi cho khách, hoặc mã đơn vừa tạo.
class OrderResult {
  final Map? quote;
  final String? orderId;
  OrderResult({this.quote, this.orderId});
}

/// Nền tảng của dịch vụ (đoán theo tên/nhóm) + logo, để chọn dịch vụ bằng mắt.
const platforms = [
  ('Facebook', 'facebook.com', r'facebook|\bfb\b|fanpage'),
  ('Instagram', 'instagram.com', r'instagram|\big\b'),
  ('TikTok', 'tiktok.com', r'tiktok|tik tok'),
  ('YouTube', 'youtube.com', r'youtube|\byt\b'),
  ('Shopee', 'shopee.vn', r'shopee'),
  ('Threads', 'threads.net', r'threads'),
  ('Telegram', 'telegram.org', r'telegram'),
  ('X', 'x.com', r'twitter|\bx\.com'),
  ('Google', 'google.com', r'google|map'),
];
(String, String)? platformOf(String text) {
  for (final (name, domain, re) in platforms) {
    if (RegExp(re, caseSensitive: false).hasMatch(text)) return (name, domain);
  }
  return null;
}

Widget platformLogo(String text, {double size = 28}) {
  final p = platformOf(text);
  return ClipRRect(
    borderRadius: BorderRadius.circular(size / 4),
    child: p == null
        ? Container(
            width: size,
            height: size,
            color: Colors.blueGrey.shade50,
            child: Icon(Icons.bolt, size: size * .7, color: Colors.blueGrey),
          )
        : Image.network(
            'https://www.google.com/s2/favicons?domain=${p.$2}&sz=64',
            width: size,
            height: size,
            errorBuilder: (_, _, _) => CircleAvatar(radius: size / 2, child: Text(p.$1[0])),
          ),
  );
}

class NewOrderScreen extends StatefulWidget {
  final Conversation? conv; // mở từ hội thoại
  final String link;
  const NewOrderScreen({super.key, this.conv, this.link = ''});
  @override
  State<NewOrderScreen> createState() => _NewOrderScreenState();
}

Widget _figure(String label, String value, Color color) => Column(
  children: [
    Text(label, style: const TextStyle(fontSize: 12, color: Colors.black54)),
    const SizedBox(height: 2),
    Text(
      value,
      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: color),
    ),
  ],
);

class _NewOrderScreenState extends State<NewOrderScreen> {
  List<SmmService> all = [];
  SmmService? svc;
  final search = TextEditingController(), link = TextEditingController(), qty = TextEditingController(), comments = TextEditingController();
  final price = TextEditingController();
  String msg = '';
  String? platform;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    link.text = widget.link;
    BaostarStore.load()
        .then((b) => b.services(usdRate: usdRate))
        .then((l) => mounted ? setState(() => all = l) : null)
        .catchError((e) => mounted ? setState(() => msg = '$e') : null);
  }

  int get q => int.tryParse(qty.text.trim()) ?? 0;
  int get sell => parseMoney(price.text);

  String? check() {
    final s = svc!;
    if (!RegExp(r'^https?://').hasMatch(link.text.trim())) return 'Link phải bắt đầu bằng http(s)://';
    if (q < s.min || q > s.max) return 'Số lượng phải từ ${s.min} đến ${s.max}.';
    return null;
  }

  Map _quote() {
    final c = widget.conv ?? Conversation(FbPage('', '', '', ''), '', '', '', 'Khách lẻ', DateTime.now(), 0);
    return newQuote(svc: svc!, link: link.text.trim(), qty: q, sell: sell, comments: svc!.needsComments ? comments.text.trim() : '', c: c);
  }

  /// Báo giá: lưu (PC cũng thấy) rồi trả về để khung chat gửi cho khách kèm QR.
  Future<void> sendQuote() async {
    final err = check() ?? (sell <= 0 ? 'Nhập giá bán cho khách.' : null);
    if (err != null) return setState(() => msg = err);
    setState(() => busy = true);
    try {
      final quote = _quote()..['sentAt'] = now();
      await Cloud.saveList('quotes', upsert: [quote]);
      if (mounted) Navigator.pop(context, OrderResult(quote: quote));
    } catch (e) {
      if (mounted) setState(() => msg = 'Chưa lưu được báo giá: $e');
    }
    if (mounted) setState(() => busy = false);
  }

  /// Tạo đơn ngay (khách đã trả / chốt riêng).
  Future<void> placeNow() async {
    final err = check();
    if (err != null) return setState(() => msg = err);
    final s = svc!;
    if (!await confirm(
      context,
      'Tạo đơn Baostar?',
      '${s.name}\n${link.text.trim()}\nSL $q · tiền gốc ${money(s.cost(q))}${sell > 0 ? ' · bán ${money(sell)}' : ''}',
    )) {
      return;
    }
    setState(() {
      busy = true;
      msg = '';
    });
    try {
      final quote = _quote()..addAll({'paidAmount': sell, 'paidAt': now(), 'payCode': ''});
      final id = await placeLine(quote, (quote['lines'] as List).first as Map);
      if (mounted) Navigator.pop(context, OrderResult(orderId: id));
    } catch (e) {
      if (mounted) setState(() => msg = '$e');
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final words = search.text.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    final found = all
        .where((s) => platform == null || platformOf('${s.category} ${s.name}')?.$1 == platform)
        .where((s) => words.every('${s.id} ${s.name} ${s.category}'.toLowerCase().contains))
        .take(80)
        .toList();
    final have = {for (final s in all) platformOf('${s.category} ${s.name}')?.$1}.whereType<String>().toSet();
    final inChat = widget.conv != null;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(inChat ? 'Đơn cho ${widget.conv!.customerName}' : 'Tạo đơn Baostar')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (svc == null) ...[
            SizedBox(
              height: 84,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final (name, _, _) in platforms.where((p) => have.contains(p.$1)))
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => setState(() => platform = platform == name ? null : name),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          width: 76,
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            color: platform == name ? cs.primaryContainer : cs.surfaceContainerHighest.withValues(alpha: .5),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: platform == name ? cs.primary : Colors.transparent, width: 1.5),
                          ),
                          child: Column(
                            children: [
                              platformLogo(name, size: 32),
                              const SizedBox(height: 6),
                              Text(name, style: const TextStyle(fontSize: 12), overflow: TextOverflow.ellipsis),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: search,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: platform == null ? 'Tìm dịch vụ (vd: like, follow)' : 'Tìm trong $platform',
                prefixIcon: const Icon(Icons.search),
              ),
            ),
            if (all.isEmpty && msg.isEmpty) const LinearProgressIndicator(),
            for (final s in found)
              Card(
                margin: const EdgeInsets.only(top: 8),
                child: ListTile(
                  leading: platformLogo('${s.category} ${s.name}'),
                  title: Text(s.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text('#${s.id} · ${money(s.rate)}/1000 · ${s.min}–${s.max}', style: const TextStyle(fontSize: 12)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => setState(() => svc = s),
                ),
              ),
          ] else ...[
            Card(
              color: cs.primaryContainer.withValues(alpha: .5),
              child: ListTile(
                leading: platformLogo('${svc!.category} ${svc!.name}', size: 36),
                title: Text(svc!.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('#${svc!.id} · ${money(svc!.rate)}/1000 · ${svc!.min}–${svc!.max}'),
                trailing: IconButton(tooltip: 'Đổi dịch vụ', icon: const Icon(Icons.swap_horiz), onPressed: () => setState(() => svc = null)),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: link,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: 'Link', prefixIcon: Icon(Icons.link)),
            ),
            TextField(
              controller: qty,
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: 'Số lượng', prefixIcon: const Icon(Icons.numbers)),
            ),
            TextField(
              controller: price,
              keyboardType: TextInputType.text,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Giá bán cho khách (vd 70k)', prefixIcon: Icon(Icons.sell_outlined)),
            ),
            if (svc!.needsComments)
              TextField(
                controller: comments,
                maxLines: 5,
                decoration: const InputDecoration(labelText: 'Bình luận (mỗi dòng 1 bình luận)'),
              ),
            const SizedBox(height: 12),
            if (q > 0)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _figure('Tiền gốc', money(svc!.cost(q)), Colors.black87),
                      _figure('Giá bán', sell > 0 ? money(sell) : '—', cs.primary),
                      _figure('Lãi', sell > 0 ? money(sell - svc!.cost(q)) : '—', sell >= svc!.cost(q) ? Colors.green.shade700 : Colors.red),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 12),
            if (inChat) ...[
              FilledButton.icon(onPressed: busy ? null : sendQuote, icon: const Icon(Icons.qr_code_2), label: const Text('Gửi báo giá + QR cho khách')),
              const SizedBox(height: 8),
              OutlinedButton(onPressed: busy ? null : placeNow, child: Text(busy ? 'Đang xử lý…' : 'Khách đã trả, tạo đơn ngay')),
            ] else
              FilledButton(onPressed: busy ? null : placeNow, child: Text(busy ? 'Đang tạo…' : 'Tạo đơn')),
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
