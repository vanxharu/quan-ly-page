// Lên đơn Baostar cho tài sản của mình (Page và bài viết của Page đang quản lý).
// Đơn ghi "Tài sản của tôi": không giá bán, không tính doanh thu / lãi, chỉ tính tiền gốc đã chi.
// Tự lên đơn cho bài mới đăng / hẹn từ app: bật/tắt riêng từng Page, mỗi Page một dịch vụ + số lượng.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'baostar.dart';
import 'cloud.dart';
import 'main.dart';
import 'notify.dart' show plainAlert, savedPage;
import 'pagestats.dart';
import 'post.dart' show postLink;
import 'posts.dart' show compactCount;
import 'theme.dart';

const ownName = 'Tài sản của tôi';
const ownKey = 'own';

/// Đơn / báo giá cho tài sản của mình (không phải đơn khách).
bool isOwnOrder(Map o) => o['own'] == true || '${o['customerKey'] ?? ''}' == ownKey;

/// Link Page (theo id, luôn mở được) và link bài (permalink Facebook trả, không có thì dựng từ mã bài).
String pageUrl(FbPage p) => 'https://www.facebook.com/${p.id}';
String postUrl(PagePost p) => p.link.isNotEmpty ? p.link : postLink(p.id);

/// Báo giá cho tài sản của mình: giá bán 0, khách "Tài sản của tôi" (không có PSID nên không nhắn ai).
/// Đánh dấu bằng customerKey 'own' để đơn máy chủ tạo theo giờ hẹn (chỉ chép customerKey) vẫn nhận ra.
Map<String, dynamic> ownQuote(List<Map> lines, FbPage? page) {
  for (final l in lines) {
    l['sell'] = 0;
  }
  return newQuote(lines, Conversation(page ?? FbPage('', '', '', ''), '', '', '', ownName, DateTime.now(), 0))
    ..['own'] = true
    ..['customerKey'] = ownKey
    ..['sell'] = 0;
}

// ── Tự lên đơn cho bài mới (lưu trên máy, theo từng Page) ──

/// Cài đặt tự lên đơn của một Page: bật/tắt, máy chủ Baostar, số lượng.
/// [ask]: có bài mới trên Page (kể cả đăng qua Business Suite) thì điện thoại hỏi, bấm Đồng ý là tạo đơn luôn.
class AutoOwn {
  final bool on, ask;
  final String serviceId, name;
  final int qty;
  const AutoOwn({this.on = false, this.ask = false, this.serviceId = '', this.name = '', this.qty = 0});
  bool get ready => serviceId.isNotEmpty && qty > 0;
  factory AutoOwn.fromJson(Map j) => AutoOwn(
    on: j['on'] == true,
    ask: j['ask'] == true,
    serviceId: '${j['serviceId'] ?? ''}',
    name: '${j['name'] ?? ''}',
    qty: ((j['qty'] as num?) ?? 0).toInt(),
  );
  Map toJson() => {'on': on, 'ask': ask, 'serviceId': serviceId, 'name': name, 'qty': qty};
  AutoOwn copy({bool? on, bool? ask, String? serviceId, String? name, int? qty}) => AutoOwn(
    on: on ?? this.on,
    ask: ask ?? this.ask,
    serviceId: serviceId ?? this.serviceId,
    name: name ?? this.name,
    qty: qty ?? this.qty,
  );
}

class AutoOwnStore {
  static const _k = 'autoOwnOrder';
  static Future<Map<String, AutoOwn>> load() async {
    try {
      final m = jsonDecode((await SharedPreferences.getInstance()).getString(_k) ?? '{}');
      return {for (final e in (m as Map).entries) '${e.key}': AutoOwn.fromJson(e.value as Map)};
    } catch (_) {
      return {};
    }
  }

  static Future<void> save(String pageId, AutoOwn c) async {
    final all = await load();
    all[pageId] = c;
    await (await SharedPreferences.getInstance()).setString(_k, jsonEncode({for (final e in all.entries) e.key: e.value.toJson()}));
  }
}

/// Bài vừa đăng từ app sẽ được tạo đơn sau giờ đăng này (Facebook cần chút thời gian để bài hiện công khai).
const autoOrderDelay = Duration(minutes: 3);

/// Mã các bài máy này đã tự lên đơn (mới nhất cuối): thông báo "bài mới" của máy chủ thì khỏi hỏi lại bài đó.
const ownOrderedKey = 'ownOrderedPosts';

Future<void> _rememberOrdered(String postId) async {
  final prefs = await SharedPreferences.getInstance(), l = prefs.getStringList(ownOrderedKey) ?? [];
  await prefs.setStringList(ownOrderedKey, [...l.where((x) => x != postId), postId].reversed.take(100).toList().reversed.toList());
}

/// Bài mới đăng / hẹn từ app: Page bật tự lên đơn thì tạo đơn Baostar cho bài.
/// Đăng ngay: tạo đơn luôn. Hẹn giờ: máy chủ tự tạo đơn sau giờ đăng [autoOrderDelay], kể cả khi tắt app.
/// [asked]: Văn bấm Đồng ý trên thông báo bài mới, dùng công tắc "Hỏi lên đơn bài mới" thay cho "Tự lên đơn".
/// Trả dòng báo kết quả để hiện cùng kết quả đăng; '' = Page không bật. Không ném lỗi (bài đã đăng xong).
Future<String> autoOrderNewPost(FbPage p, String postId, DateTime? at, {Future<List<SmmService>> Function()? services, bool asked = false}) async {
  if (postId.isEmpty) return '';
  final c = (await AutoOwnStore.load())[p.id];
  if (c == null || !(asked ? c.ask : c.on) || !c.ready) return '';
  try {
    // Danh sách máy chủ nhớ trên máy (1 ngày) là đủ, khỏi tải lại vài nghìn dịch vụ; không thấy máy chủ mới hỏi Baostar.
    final b = services == null ? await BaostarStore.load() : null;
    var all = b == null ? await services!() : await cachedServices(b.key, maxAge: const Duration(days: 1));
    SmmService? pick() => all.where((x) => x.id == c.serviceId).firstOrNull;
    if (b != null && pick() == null) all = await freshServices(b);
    final s = pick();
    if (s == null) throw ApiError('máy chủ #${c.serviceId} không còn trên Baostar, chọn lại ở Menu › Tài sản của tôi');
    final qty = c.qty.clamp(s.min, s.max).toInt();
    final q = ownQuote([newLine(svc: s, link: postLink(postId), qty: qty, sell: 0, displayName: friendlyName(s))], p)
      ..['auto'] = true
      ..['state'] = 'paid'
      ..['paidAmount'] = 0
      ..['paidAt'] = now()
      ..['sentAt'] = now();
    final what = '${friendlyName(s)} ${count(qty)}';
    if (at != null) {
      final when = at.add(autoOrderDelay).millisecondsSinceEpoch;
      q['scheduleAt'] = when;
      await Cloud.saveList('quotes', upsert: [q]);
      await _rememberOrdered(postId);
      return '🚀 Tự lên đơn $what lúc ${whenText(when)}';
    }
    await _rememberOrdered(postId); // ghi trước khi gửi: lỗi giữa chừng vẫn không hỏi lên đơn lần nữa
    final ids = await placeQuote(q, isNew: true); // tự lưu báo giá kèm khoá trước khi gửi Baostar
    return '🚀 Đã tự lên đơn $what · ${ids.map((i) => '#$i').join(', ')}';
  } catch (e) {
    return '⚠️ Chưa tự lên đơn được: ${friendlyError(e)}';
  }
}

// ── Chọn bài để lên đơn: bài chưa lên đơn và ít tương tác lên trước ──

/// Link đơn có phải của bài này: đúng link bài (permalink hoặc link dựng từ mã bài) hoặc có mã số của bài.
bool linkIsPost(String link, String postId, String permalink) {
  String norm(String l) => l.trim().toLowerCase().replaceFirst(RegExp(r'^https?://(www\.|m\.|web\.)?'), '').replaceFirst(RegExp(r'/+$'), '');
  final l = norm(link), tail = postId.split('_').last;
  if (l.isEmpty) return false;
  if (l == norm(postLink(postId)) || (permalink.isNotEmpty && l == norm(permalink))) return true;
  return tail.length >= 8 && RegExp('(?<!\\d)$tail(?!\\d)').hasMatch(l);
}

/// Số đơn tài sản (trừ đơn huỷ) đã lên cho bài.
int ownOrderCount(String postId, String permalink, Iterable<Map> orders) =>
    orders.where((o) => isOwnOrder(o) && o['status'] != 'cancelled' && linkIsPost('${o['link'] ?? ''}', postId, permalink)).length;

/// Bài đã có đơn, hoặc đang có báo giá tài sản chờ lên đơn (hẹn giờ), hoặc máy này vừa tự lên đơn.
bool hasOwnOrder(String postId, Iterable<Map> orders, Iterable<Map> quotes, List<String> ordered) =>
    ordered.contains(postId) ||
    ownOrderCount(postId, '', orders) > 0 ||
    quotes.any((q) => isOwnOrder(q) && ((q['scheduleAt'] ?? 0) as num) > 0 && linesOf(q).any((l) => linkIsPost('${l['link'] ?? ''}', postId, '')));

int engagement(PagePost p) => p.reactions + p.comments + p.shares;

/// Bộ lọc bài ở Tài sản của tôi: 'all' giữ nguyên (mới nhất trước), 'unordered' chỉ bài chưa lên đơn,
/// 'low' ít tương tác trước (cùng thì bài mới trước).
List<PagePost> filterPosts(List<PagePost> l, String filter, int Function(PagePost) ordered) => switch (filter) {
  'unordered' => l.where((p) => ordered(p) == 0).toList(),
  'low' => [...l]..sort((x, y) {
    final e = engagement(x).compareTo(engagement(y));
    return e != 0 ? e : y.at.compareTo(x.at);
  }),
  _ => l,
};

/// Bấm Đồng ý trên thông báo bài mới: tạo đơn luôn theo máy chủ + số lượng đã cài của Page, báo kết quả bằng thông báo.
Future<void> orderAskedPost(Map d) async {
  final pageId = '${d['pageId'] ?? ''}', postId = '${d['postId'] ?? ''}';
  var r = '';
  try {
    final p = session.pages.where((x) => x.id == pageId).firstOrNull ?? await savedPage(pageId);
    if (p == null || postId.isEmpty) throw ApiError('chưa đăng nhập Page này trong app');
    // Đơn mới nhất (cả đơn lên từ máy tính) để không lên trùng một bài.
    if (session.token != null) await Cloud.load(session.token!).catchError((_) {});
    final ordered = (await SharedPreferences.getInstance()).getStringList(ownOrderedKey) ?? const [];
    r = hasOwnOrder(postId, Cloud.items('orders').whereType<Map>(), Cloud.items('quotes').whereType<Map>(), ordered)
        ? 'Bài này đã có đơn, không lên thêm.'
        : await autoOrderNewPost(p, postId, null, asked: true);
    if (r.isEmpty) r = 'Page chưa bật Hỏi lên đơn bài mới (Menu › Tài sản của tôi).';
  } catch (e) {
    r = '⚠️ Chưa lên đơn được: ${friendlyError(e)}';
  }
  await plainAlert('Lên đơn bài mới · ${d['pageName'] ?? ''}', r, channel: 'ownOrder', channelName: 'Lên đơn bài mới');
}

// ── Màn Tài sản của tôi: Page + bài viết, lên đơn, tự lên đơn bài mới ──

/// Mở màn tạo đơn cho tài sản của mình (điền sẵn các link, mỗi link một dòng). false = quay ra, chưa tạo gì.
Future<bool> openOwnOrder(BuildContext context, {FbPage? page, required List<String> links}) async {
  final r = await Navigator.push<OrderResult>(
    context,
    MaterialPageRoute(
      builder: (_) => NewOrderScreen(ownPage: page, own: true, link: links.join('\n')),
    ),
  );
  if (r == null || !context.mounted) return false;
  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(r.error ?? r.note ?? (r.orderId?.isNotEmpty == true ? 'Đã tạo đơn ${r.orderId}' : 'Đã lưu'))));
  return true;
}

class AssetsScreen extends StatefulWidget {
  const AssetsScreen({super.key});
  @override
  State<AssetsScreen> createState() => _AssetsScreenState();
}

class _AssetsScreenState extends State<AssetsScreen> with SingleTickerProviderStateMixin {
  late final tabs = TabController(length: 2, vsync: this);
  Map<String, AutoOwn> auto = {};
  final nums = <String, PageNums>{};
  Map<String, int> unread = {};
  List<PagePost> posts = [];
  String filter = 'all'; // Tất cả / Chưa lên đơn / Ít tương tác
  final picked = <String>{};
  bool loading = false;
  String err = '';

  @override
  void initState() {
    super.initState();
    tabs.addListener(() => setState(() {}));
    AutoOwnStore.load().then((a) => mounted ? setState(() => auto = a) : null);
    loadPosts();
    loadNums();
  }

  Future<void> loadNums() async {
    unreadByPage().then((u) => mounted ? setState(() => unread = u) : null);
    await Future.wait([for (final p in session.pages) loadPageNums(p).then((n) => mounted ? setState(() => nums[p.id] = n) : null)]);
  }

  void openDetail(FbPage p) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => PageDetailScreen(page: p, nums: nums[p.id], unread: unread[p.id] ?? 0)));

  @override
  void dispose() {
    tabs.dispose();
    super.dispose();
  }

  Future<void> loadPosts() async {
    setState(() {
      loading = true;
      err = '';
    });
    final out = <PagePost>[], errs = <String>[];
    await Future.wait([
      for (final p in session.pages)
        loadPagePosts(p, limit: 15).then(out.addAll).catchError((e) {
          errs.add('${p.name}: ${friendlyError(e)}');
          out.addAll(posts.where((x) => x.page.id == p.id)); // rớt mạng: giữ bài đang hiện (và bài đã tick) của Page này
        }),
    ]);
    out.sort((a, b) => b.at.compareTo(a.at));
    if (!mounted) return;
    setState(() {
      posts = out;
      loading = false;
      err = errs.join('\n');
      picked.retainAll(out.map((p) => p.id));
    });
  }

  /// Tiền gốc đã chi cho tài sản của mình tháng này (trừ đơn huỷ).
  (int, num) get spent {
    final t = DateTime.now(), from = DateTime(t.year, t.month).millisecondsSinceEpoch;
    final os = Cloud.items('orders').where((o) => isOwnOrder(o) && ((o['at'] ?? 0) as num) >= from && o['status'] != 'cancelled');
    return (os.length, os.fold<num>(0, (s, o) => s + orderCost(o)));
  }

  Future<void> setAuto(FbPage p, AutoOwn c) async {
    await AutoOwnStore.save(p.id, c);
    if (mounted) setState(() => auto[p.id] = c);
  }

  /// Chọn dịch vụ + số lượng tự lên đơn cho bài mới của Page. Xong thì bật luôn công tắc vừa gạt ([ask]: Hỏi lên đơn bài mới).
  Future<void> configure(FbPage p, {bool ask = false}) async {
    final s = await Navigator.push<SmmService>(context, MaterialPageRoute(builder: (_) => const NewOrderScreen(pickOnly: true, platform: 'Facebook')));
    if (s == null || !mounted) return;
    final cur = auto[p.id] ?? const AutoOwn();
    final c = TextEditingController(text: '${cur.qty > 0 ? cur.qty.clamp(s.min, s.max) : (s.min > 100 ? s.min : 100)}');
    final v = await bsDialog<int>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Số lượng mỗi bài mới · ${friendlyName(s)}'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.phone,
          inputFormatters: qtyInput,
          decoration: InputDecoration(helperText: 'Từ ${count(s.min)} đến ${count(s.max)} · gốc ${unitCost(s.rate)}/đv'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(d, parseMoney(c.text)), child: const Text('Lưu')),
        ],
      ),
    );
    if (v == null || !mounted) return;
    if (v < s.min || v > s.max) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Số lượng phải từ ${count(s.min)} đến ${count(s.max)}.')));
      return;
    }
    await setAuto(p, cur.copy(on: ask ? cur.on : true, ask: ask ? true : cur.ask, serviceId: s.id, name: friendlyName(s), qty: v));
  }

  Widget pageCard(FbPage p) {
    final c = auto[p.id] ?? const AutoOwn();
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Column(
        children: [
          ListTile(
            onTap: () => openDetail(p),
            leading: avatar(p.picture, p.name, r: 20),
            title: Text(
              p.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: const Text('Bấm xem chi tiết Page', style: TextStyle(fontSize: 12, color: Bs.blue)),
            trailing: FilledButton.tonalIcon(
              onPressed: () => openOwnOrder(context, page: p, links: [pageUrl(p)]),
              icon: const Icon(Icons.rocket_launch_outlined, size: 18),
              label: const Text('Lên đơn'),
            ),
          ),
          pageNumsLines(p, nums[p.id], unread[p.id] ?? 0),
          const Divider(height: 1),
          SwitchListTile(
            title: const Text('Tự lên đơn cho bài mới'),
            subtitle: Text(c.ready ? '${c.name} · ${count(c.qty)} mỗi bài đăng từ app' : 'Chưa chọn dịch vụ', style: const TextStyle(fontSize: 12)),
            value: c.on && c.ready,
            onChanged: (on) => on && !c.ready ? configure(p) : setAuto(p, c.copy(on: on)),
          ),
          SwitchListTile(
            title: const Text('Hỏi lên đơn khi có bài mới'),
            subtitle: Text(
              c.ready
                  ? 'Cả bài đăng qua Business Suite: điện thoại báo, bấm Đồng ý là tạo đơn ${c.name} · ${count(c.qty)}'
                  : 'Cả bài đăng qua Business Suite. Chưa chọn dịch vụ',
              style: const TextStyle(fontSize: 12),
            ),
            value: c.ask && c.ready,
            onChanged: (on) => on && !c.ready ? configure(p, ask: true) : setAuto(p, c.copy(ask: on)),
          ),
          if (c.ready)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: () => configure(p), child: const Text('Đổi dịch vụ / số lượng')),
            ),
        ],
      ),
    );
  }

  Widget pagesTab() {
    final (n, cost) = spent;
    return RefreshIndicator(
      onRefresh: loadNums,
      child: ListView(
      padding: const EdgeInsets.only(top: 8, bottom: 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Text(
            'Tháng này: $n đơn cho tài sản · tiền gốc ${money(cost)}. Đơn tài sản không tính vào doanh thu, lãi.',
            style: const TextStyle(fontSize: 12, color: Bs.text2),
          ),
        ),
        for (final p in session.pages) pageCard(p),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            'Tự lên đơn: bài đăng ngay thì app tạo đơn luôn; bài hẹn giờ thì máy chủ tạo đơn sau giờ đăng 3 phút, kể cả khi tắt app.',
            style: TextStyle(fontSize: 12, color: Bs.text2),
          ),
        ),
      ],
      ),
    );
  }

  /// Số đơn tài sản của từng bài đang hiện.
  Map<String, int> orderCounts() {
    final orders = Cloud.items('orders').whereType<Map>().where(isOwnOrder).toList();
    return {for (final p in posts) p.id: ownOrderCount(p.id, p.link, orders)};
  }

  /// Bài theo bộ lọc đang chọn; Chọn hết và Lên đơn chỉ tính các bài này.
  List<PagePost> visible([Map<String, int>? counts]) {
    final c = counts ?? orderCounts();
    return filterPosts(posts, filter, (p) => c[p.id] ?? 0);
  }

  Widget postsTab() {
    if (loading && posts.isEmpty) return const Center(child: CircularProgressIndicator());
    final now = DateTime.now(), counts = orderCounts(), shown = visible(counts);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Wrap(
            spacing: 8,
            children: [
              for (final (k, t) in const [('all', 'Tất cả'), ('unordered', 'Chưa lên đơn'), ('low', 'Ít tương tác')])
                ChoiceChip(label: Text(t), selected: filter == k, onSelected: (_) => setState(() => filter = k)),
            ],
          ),
        ),
        if (err.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(err, style: const TextStyle(color: Bs.red, fontSize: 12)),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: loadPosts,
            child: shown.isEmpty
                ? ListView(
                    children: const [
                      Padding(
                        padding: EdgeInsets.all(32),
                        child: Center(child: Text('Không có bài viết nào.')),
                      ),
                    ],
                  )
                : ListView.builder(
                    itemCount: shown.length,
                    itemBuilder: (_, i) {
                      final p = shown[i], on = picked.contains(p.id);
                      final title = p.message.trim().isEmpty ? '(Bài chỉ có ảnh)' : p.message.trim().split('\n').first;
                      return CheckboxListTile(
                        value: on,
                        onChanged: (v) => setState(() => v == true ? picked.add(p.id) : picked.remove(p.id)),
                        secondary: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: SizedBox(
                            width: 48,
                            height: 48,
                            child: p.picture.isEmpty
                                ? Container(
                                    color: Bs.field,
                                    alignment: Alignment.center,
                                    child: const Text('Aa', style: TextStyle(color: Bs.text3)),
                                  )
                                : Image.network(
                                    p.picture,
                                    fit: BoxFit.cover,
                                    cacheWidth: (96 * MediaQuery.devicePixelRatioOf(context)).round(), // ô 48px: không giải mã ảnh gốc
                                    errorBuilder: (_, _, _) => const Icon(Icons.image_outlined),
                                  ),
                          ),
                        ),
                        title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14)),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Wrap(
                                spacing: 12,
                                children: [
                                  for (final (icon, n) in [
                                    (Icons.thumb_up_alt_outlined, p.reactions),
                                    (Icons.mode_comment_outlined, p.comments),
                                    (Icons.share_outlined, p.shares),
                                    if (p.views >= 0) (Icons.visibility_outlined, p.views),
                                  ])
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(icon, size: 14, color: Bs.text2),
                                        Text(' ${compactCount(n)}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Bs.text)),
                                      ],
                                    ),
                                ],
                              ),
                            ),
                            Text(
                              [
                                if (now.difference(p.at) < const Duration(hours: 24)) 'Mới',
                                (counts[p.id] ?? 0) > 0 ? 'Đã lên đơn ${counts[p.id]} lần' : 'Chưa lên đơn',
                                p.page.name,
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: (counts[p.id] ?? 0) > 0 ? Bs.text2 : Bs.blue),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ),
        if (shown.any((p) => picked.contains(p.id)))
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                onPressed: () {
                  final sel = shown.where((p) => picked.contains(p.id)).toList();
                  final pages = sel.map((p) => p.page.id).toSet();
                  openOwnOrder(
                    context,
                    page: pages.length == 1 ? sel.first.page : null,
                    links: sel.map(postUrl).toList(),
                  ).then((done) => done && mounted ? setState(picked.clear) : null);
                },
                icon: const Icon(Icons.rocket_launch_outlined),
                label: Text('Lên đơn cho ${shown.where((p) => picked.contains(p.id)).length} bài'),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text(ownName),
      actions: [
        if (tabs.index == 1 && posts.isNotEmpty)
          Builder(
            builder: (_) {
              final ids = visible().map((p) => p.id).toSet(), all = ids.isNotEmpty && picked.containsAll(ids);
              return TextButton(
                onPressed: () => setState(() => all ? picked.removeAll(ids) : picked.addAll(ids)),
                child: Text(all ? 'Bỏ chọn hết' : 'Chọn hết'),
              );
            },
          ),
      ],
      bottom: TabBar(
        controller: tabs,
        tabs: const [
          Tab(text: 'Page'),
          Tab(text: 'Bài viết'),
        ],
      ),
    ),
    body: TabBarView(controller: tabs, children: [pagesTab(), postsTab()]),
  );
}
