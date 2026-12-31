// Gói VIP like: từng bài mới của trang khách đã lên bao nhiêu like, bài nào thiếu thì soạn sẵn nội dung nhờ Baostar bảo hành.
// API Baostar chỉ có một số chung cho cả gói, không có từng bài, nên số like đọc trên chính Facebook, KHÔNG đăng nhập (Văn chốt 31/12/2026):
// Page mình quản lý thì hỏi Graph; trang của khách thì mở trang công khai như người lạ xem. Facebook chỉ cho người lạ thấy bài mới nhất
// và các reel gần đây, nên bài ảnh / chữ chỉ bắt được khi đang là bài mới nhất lúc quét; đã thấy rồi thì giữ lại và đo tiếp.
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'api.dart';
import 'baostar.dart';
import 'cloud.dart';
import 'fbuid.dart';
import 'main.dart';
import 'theme.dart';

/// Gói VIP tính theo like (gói bình luận không đo ở đây).
bool isVipLike(Map o) => isVipOrder(o) && vipQty(o).contains('like');

class VipPost {
  final String id, link; // mã bài của Facebook
  String text;
  int? likes; // null = chưa đọc được
  final int at; // giờ đăng (ms)
  int checkedAt, reportedAt; // lúc đo số like, lúc gửi Baostar bảo hành
  VipPost(this.id, this.link, this.at, {this.text = '', this.likes, this.checkedAt = 0, this.reportedAt = 0});
  VipPost.fromJson(Map j)
    : this(
        '${j['id']}',
        '${j['link']}',
        j['at'] as int? ?? 0,
        text: '${j['text'] ?? ''}',
        likes: j['likes'] as int?,
        checkedAt: j['checkedAt'] as int? ?? 0,
        reportedAt: j['reportedAt'] as int? ?? 0,
      );
  Map toJson() => {'id': id, 'link': link, 'text': text, 'likes': likes, 'at': at, 'checkedAt': checkedAt, 'reportedAt': reportedAt};
}

/// Các gói VIP like cùng chạy cho link của [o]: gói tách cảm xúc là nhiều đơn, mỗi bài được cộng đủ các đơn.
List<Map> vipPackages(Map o, [List<Map>? orders]) => [
  o,
  for (final x in orders ?? Cloud.items('orders'))
    if (x['id'] != o['id'] && x['status'] != 'cancelled' && '${x['providerOrderId'] ?? ''}'.isNotEmpty && isVipLike(x) && '${x['link']}' == '${o['link']}') x,
];

enum VipState {
  enough('Đủ', Bs.greenDark),
  short('Thiếu', Bs.red),
  fresh('Mới đăng, chờ lên', Bs.amberDark),
  unread('Chưa đọc được số', Bs.text2),
  over('Quá số bài / ngày của gói', Bs.text2),
  outside('Ngoài thời gian gói', Bs.text2);

  final String label;
  final Color color;
  const VipState(this.label, this.color);
}

const _freshMs = 3 * 3600000; // Baostar cần thời gian chạy: bài đăng chưa tới 3 giờ thì chưa kết luận thiếu

int _start(Map o) => ((o['at'] ?? 0) as num).toInt();

/// Số like bài đăng lúc [at] phải có: cộng các gói đang chạy lúc đó. 0 = ngoài gói.
int vipNeed(List<Map> packs, int at) => packs
    .where((o) => at >= _start(o) && (vipEndOf(o) == 0 || at <= vipEndOf(o)))
    .fold(0, (t, o) => t + orderQty(o));

/// Xếp loại từng bài theo gói. Giới hạn "5 bài / ngày" lấy từ tên máy chủ: bài thứ 6 trong ngày không được gói tính.
Map<VipPost, VipState> vipStates(List<VipPost> posts, List<Map> packs, [int? nowMs]) {
  final n = nowMs ?? now(), perDay = <String, int>{};
  final limits = [for (final o in packs) ?int.tryParse(RegExp(r'(\d+) bài / ngày').firstMatch(vipLimit(o))?[1] ?? '')];
  final limit = limits.isEmpty ? 0 : limits.reduce(max), out = <VipPost, VipState>{};
  for (final p in [...posts]..sort((a, b) => a.at.compareTo(b.at))) {
    final need = vipNeed(packs, p.at);
    var over = false;
    if (need > 0) {
      final d = DateTime.fromMillisecondsSinceEpoch(p.at), day = '${d.year}-${d.month}-${d.day}';
      over = limit > 0 && (perDay[day] = (perDay[day] ?? 0) + 1) > limit;
    }
    final likes = p.likes;
    out[p] = need == 0
        ? VipState.outside
        : likes != null && likes >= need
        ? VipState.enough
        : over
        ? VipState.over
        : likes == null
        ? VipState.unread
        : n - p.at < _freshMs
        ? VipState.fresh
        : VipState.short;
  }
  return out;
}

/// "8 bài: 6 đủ · 2 thiếu" (chỉ bài trong gói).
String vipSummary(Map<VipPost, VipState> s) {
  int c(VipState x) => s.values.where((v) => v == x).length;
  final all = s.length - c(VipState.outside);
  if (all == 0) return 'Chưa thấy bài mới nào từ lúc mua gói';
  return '$all bài: ${[
    '${c(VipState.enough)} đủ',
    '${c(VipState.short)} thiếu',
    if (c(VipState.fresh) > 0) '${c(VipState.fresh)} mới đăng',
    if (c(VipState.unread) > 0) '${c(VipState.unread)} chưa đọc được',
    if (c(VipState.over) > 0) '${c(VipState.over)} quá giới hạn ngày',
  ].join(' · ')}';
}

/// Nội dung gửi Baostar: mã đơn, gói, rồi từng bài thiếu kèm số like (không có tên khách, giá bán).
String vipSupportText(List<Map> packs, List<VipPost> posts) => [
  'Nhờ shop bảo hành giúp gói VIP like, các bài dưới đây chưa lên đủ like:',
  for (final o in packs) '#${o['providerOrderId']} · máy chủ ${o['serviceId'] ?? '?'} · ${o['link'] ?? ''} · ${vipFull(o)} · đặt lúc ${shortDate(o['at'])}',
  for (final (i, p) in posts.indexed)
    '${i + 1}. ${p.link} · ${p.likes ?? '?'}/${vipNeed(packs, p.at)} like · đăng ${shortDate(p.at)}',
  'Nhờ shop kiểm tra và tăng bù giúp, cảm ơn!',
].join('\n');

/// Bài và số cảm xúc nằm trong dữ liệu JSON của trang công khai: { mã bài: {at, link, text, likes} }.
/// Số cảm xúc nằm ở mục feedback, nối với bài qua mã feedback (bình luận cũng có feedback riêng nên không lấy số bừa). Không đọc bài gốc trong bài chia sẻ (của trang khác).
const pageDataJs = r'''(() => { const out = {}, post = {}, count = {};
  const find = (o, k) => { if (!o || typeof o !== 'object') return null; if (o[k]) return o[k]; for (const x in o) if (x !== 'attached_story') { const v = find(o[x], k); if (v) return v; } return null; };
  const walk = o => { if (!o || typeof o !== 'object') return;
    if (o.post_id && o.feedback?.id) post[o.feedback.id] = o.post_id;
    if (o.post_id && o.creation_time) { const p = out[o.post_id] ||= {}; p.at ||= o.creation_time; p.link ||= find(o, 'permalink_url') || ''; p.text ||= String(find(o, 'message')?.text || '').replace(/\s+/g, ' ').slice(0, 120); }
    const n = o.unified_reactors?.count ?? o.reaction_count?.count;
    if (typeof n === 'number' && o.id) count[o.id] = n;
    for (const k in o) if (k !== 'attached_story') walk(o[k]); };
  for (const s of document.querySelectorAll('script[type="application/json"]')) if (/creation_time|reaction_count|unified_reactors/.test(s.textContent)) try { walk(JSON.parse(s.textContent)); } catch (e) {}
  for (const f in count) if (out[post[f]]) out[post[f]].likes = count[f];
  return out; })()''';

/// Trang mới đã tải xong chưa (trang cũ được đánh dấu qlpOld trước khi mở trang mới).
const _readyJs = '''({ ok: !window.qlpOld && location.href !== 'about:blank' && document.readyState !== 'loading', url: location.href })''';

/// Trang Facebook trong WebView, không đăng nhập.
class FbReader {
  /// Trình duyệt máy tính: chỉ facebook.com bản máy tính cho xem trang công khai kèm số liệu.
  static const _ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36';
  late final WebViewController c = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setUserAgent(_ua)
    ..setNavigationDelegate(
      NavigationDelegate(
        // Không để trang nhảy ra app Facebook (intent:, fb://).
        onNavigationRequest: (r) => const {'http', 'https', 'about'}.contains(Uri.tryParse(r.url)?.scheme) ? NavigationDecision.navigate : NavigationDecision.prevent,
      ),
    );

  Future<void> wait(Duration d) => Future.delayed(d);
  Widget view() => WebViewWidget(controller: c);
  void close() => c.loadRequest(Uri.parse('about:blank')).ignore(); // WebView chỉ huỷ khi Dart dọn bộ nhớ: tắt trang ngay

  Future<dynamic> _js(String expr) async {
    dynamic v = await c.runJavaScriptReturningResult('JSON.stringify($expr)').timeout(const Duration(seconds: 20));
    // Android trả chuỗi JSON của một chuỗi JSON.
    for (var i = 0; i < 2 && v is String; i++) {
      v = jsonDecode(v);
    }
    return v;
  }

  /// Mở [url] và đọc bài trong đó. null = Facebook đòi đăng nhập mới cho xem, hoặc quá 30 giây chưa tải xong.
  Future<Map?> read(String url) async {
    await _js('(window.qlpOld = 1)').catchError((_) => 0);
    await c.loadRequest(Uri.parse(url));
    for (var i = 0; i < 30; i++) {
      await wait(const Duration(seconds: 1));
      try {
        final s = await _js(_readyJs) as Map;
        if (RegExp(r'facebook\.com/(login|checkpoint)').hasMatch('${s['url']}')) return null;
        if (s['ok'] == true) return await _js(pageDataJs) as Map;
      } catch (_) {} // trang đang chuyển
    }
    return null;
  }
}

const maxOpen = 10; // số bài mở riêng để đo mỗi lần quét

/// Quét trang [uid]: bài mới nhất + các reel gần đây, rồi mở riêng bài đã thấy lần trước mà chưa đủ like. [posts] được cập nhật dần.
/// Trả số bài còn chưa đo (quét lần nữa thì đo tiếp).
Future<int> scanVipPosts(FbReader r, String uid, List<Map> packs, List<VipPost> posts, void Function(String) tell, bool Function() stopped) async {
  final t0 = now();
  void merge(Map data, [String? only]) {
    for (final MapEntry(key: id as String, value: j as Map) in data.entries) {
      if (only != null && id != only) continue;
      var p = posts.where((p) => p.id == id).firstOrNull;
      if (p == null) {
        if (j['at'] is! num) continue;
        final link = '${j['link'] ?? ''}';
        posts.add(p = VipPost(id, link.isEmpty ? 'https://www.facebook.com/$uid/posts/$id' : link, (j['at'] as num).toInt() * 1000));
      }
      if ('${j['text'] ?? ''}'.isNotEmpty) p.text = '${j['text']}';
      if (j['likes'] is! num) continue;
      p.likes = (j['likes'] as num).toInt();
      p.checkedAt = now();
    }
  }

  tell('Đang mở trang của khách…');
  final home = await r.read('https://www.facebook.com/profile.php?id=$uid');
  if (home != null) merge(home);
  if (stopped()) return 0;
  tell('Đang đọc các reel…');
  final reels = await r.read('https://www.facebook.com/profile.php?id=$uid&sk=reels_tab');
  if (reels != null) merge(reels);
  if (home == null && reels == null) {
    throw ApiError('Facebook không cho xem trang này khi chưa đăng nhập (trang riêng tư, bị giới hạn, hoặc Facebook đang chặn tạm). Thử lại sau, hoặc bấm "Xem trang" để xem.');
  }
  List<VipPost> todo() => [
    for (final p in posts)
      if (p.checkedAt < t0 && vipNeed(packs, p.at) > (p.likes ?? 0)) p,
  ];
  final list = todo().take(maxOpen).toList();
  for (final (i, p) in list.indexed) {
    if (stopped()) break;
    tell('Đang đo bài ${i + 1}/${list.length}…');
    await r.wait(const Duration(seconds: 2));
    p.likes = null; // số cũ có thể đã sai, không dùng để kết luận thiếu
    final one = await r.read(p.link);
    if (one != null) merge(one, p.id);
    if (p.checkedAt < t0) p.checkedAt = now();
  }
  return todo().length;
}

/// Page mình quản lý: hỏi thẳng Graph, đủ giờ đăng và số cảm xúc. Quyền thiếu thì báo lỗi để quét kiểu trang khách.
Future<List<VipPost>> graphVipPosts(FbPage page) async {
  final r = await fbGet('/${page.id}/published_posts', page.token, {
    'fields': 'message,permalink_url,created_time,reactions.summary(true).limit(0)',
    'limit': '100',
  });
  return [
    for (final j in (r['data'] as List? ?? []).whereType<Map>())
      VipPost(
        '${j['id']}',
        '${j['permalink_url'] ?? 'https://www.facebook.com/${j['id']}'}',
        graphTime(j['created_time'])?.millisecondsSinceEpoch ?? 0,
        text: '${j['message'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' '),
        likes: (((j['reactions'] as Map?)?['summary'] as Map?)?['total_count'] as num?)?.toInt(),
        checkedAt: now(),
      ),
  ];
}

/// Kết quả đo lần gần nhất, giữ trên máy theo đơn (xoá khi đăng xuất).
const vipPostsPref = 'vipPosts_';
Future<List<VipPost>> savedVipPosts(Map o) async {
  final s = (await SharedPreferences.getInstance()).getString('$vipPostsPref${o['id']}');
  return s == null ? [] : [for (final j in jsonDecode(s) as List) VipPost.fromJson(j as Map)];
}

Future<void> _save(Map o, List<VipPost> posts) async =>
    (await SharedPreferences.getInstance()).setString('$vipPostsPref${o['id']}', jsonEncode([for (final p in posts) p.toJson()]));

class VipPostsScreen extends StatefulWidget {
  final Map o;
  final FbReader? reader; // chỉ cho kiểm thử
  const VipPostsScreen(this.o, {this.reader, super.key});
  @override
  State<VipPostsScreen> createState() => _VipPostsScreenState();
}

class _VipPostsScreenState extends State<VipPostsScreen> {
  FbReader? reader; // chỉ tạo khi cần mở trang khách
  late final packs = vipPackages(widget.o);
  List<VipPost> posts = [];
  final picked = <VipPost>{};
  bool busy = false, web = false, closed = false;
  String note = '';
  String get link => '${widget.o['link'] ?? ''}';

  @override
  void initState() {
    super.initState();
    savedVipPosts(widget.o).catchError((_) => <VipPost>[]).then((v) {
      if (!mounted) return;
      posts = v;
      scan();
    });
  }

  @override
  void dispose() {
    closed = true;
    reader?.close();
    super.dispose();
  }

  void _pickShort() {
    final s = vipStates(posts, packs);
    picked
      ..clear()
      ..addAll(posts.where((p) => s[p] == VipState.short && now() - p.reportedAt > 86400000));
  }

  Future<void> scan() async {
    if (busy) return;
    if (!isFbLink(link)) return setState(() => note = 'Đơn này không có link trang Facebook để quét.');
    setState(() {
      busy = true;
      note = 'Đang đọc bài…';
    });
    var msg = '';
    try {
      final own = session.pageById(linkUid(link));
      final viaGraph = own == null ? null : await graphVipPosts(own).then<List<VipPost>?>((v) => v).catchError((_) => null);
      if (viaGraph != null) {
        final reported = {for (final p in posts) p.id: p.reportedAt};
        posts = [for (final p in viaGraph) p..reportedAt = reported[p.id] ?? 0];
      } else {
        if (reader == null) setState(() => reader = widget.reader ?? FbReader());
        final uid = await fetchUid(link);
        if (uid.isEmpty) throw ApiError('Chưa lấy được UID của trang này, nên chưa quét được.');
        final left = await scanVipPosts(reader!, uid, packs, posts, (m) => mounted ? setState(() => note = m) : null, () => closed);
        if (left > 0) msg = 'Còn $left bài chưa đo xong. Bấm Quét lại để đo tiếp.';
      }
    } catch (e) {
      msg = friendlyError(e);
    }
    await _save(widget.o, posts).catchError((_) {}); // đóng màn giữa chừng vẫn giữ phần đã đo
    if (!mounted) return;
    _pickShort();
    setState(() {
      busy = false;
      note = msg;
    });
  }

  Future<void> send() async {
    final list = posts.where(picked.contains).toList();
    try {
      if (!await askSupport(context, packs, text: vipSupportText(packs, list))) return;
      for (final p in list) {
        p.reportedAt = now();
      }
      await _save(widget.o, posts);
      if (mounted) setState(picked.clear);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Chưa lưu được giờ gửi hỗ trợ: ${friendlyError(e)}')));
    }
  }

  Widget _tile(VipPost p, VipState s) {
    final can = s == VipState.short, need = vipNeed(packs, p.at);
    return CheckboxListTile(
      value: picked.contains(p),
      onChanged: can && !busy ? (v) => setState(() => v == true ? picked.add(p) : picked.remove(p)) : null,
      controlAffinity: ListTileControlAffinity.leading,
      title: Text(p.text.isEmpty ? '(bài không có chữ)' : p.text, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '${p.likes ?? '?'}${need > 0 ? '/$need' : ''} like · ${s.label}',
              style: TextStyle(color: s.color, fontWeight: FontWeight.w600),
            ),
            TextSpan(text: '\nĐăng ${shortDate(p.at)}'),
            if (p.reportedAt > 0) TextSpan(text: '\nĐã gửi Baostar ${shortDate(p.reportedAt)}'),
          ],
        ),
      ),
      secondary: IconButton(
        icon: const Icon(Icons.open_in_new, size: 20),
        tooltip: 'Mở bài',
        onPressed: () => launchUrl(Uri.parse(p.link), mode: LaunchMode.inAppBrowserView),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final states = vipStates(posts, packs), r = reader;
    final shown = posts.where((p) => states[p] != VipState.outside).toList()..sort((a, b) => b.at.compareTo(a.at));
    return Scaffold(
      appBar: AppBar(
        title: const Text('Like từng bài VIP'),
        bottom: loadingBar(busy),
        actions: [
          if (r != null) TextButton(onPressed: () => setState(() => web = !web), child: Text(web ? 'Xem kết quả' : 'Xem trang')),
          IconButton(icon: const Icon(Icons.refresh), tooltip: 'Quét lại', onPressed: busy ? null : scan),
        ],
      ),
      // Trang Facebook luôn nằm dưới lớp kết quả: gỡ khỏi màn hình thì nó ngừng vẽ, không tải thêm bài.
      body: Stack(
        children: [
          if (r != null) Positioned.fill(child: r.view()),
          if (!web)
            Positioned.fill(
              child: ColoredBox(
                color: Bs.bg,
                child: Material(
                  type: MaterialType.transparency,
                  child: ListView(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (posts.isNotEmpty) Text(vipSummary(states), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                            if (note.isNotEmpty) Text(note, style: const TextStyle(color: Bs.text2)),
                            Text(r != null
                                  ? 'Số like gồm cả like tự nhiên. Facebook chỉ cho xem bài mới nhất và các reel gần đây; bài ảnh, bài chữ cũ hơn có thể chưa có trong danh sách.'
                                  : 'Số like gồm cả like tự nhiên.', style: const TextStyle(fontSize: 12.5, color: Bs.text2)),
                          ],
                        ),
                      ),
                      for (final p in shown) _tile(p, states[p]!),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
          child: FilledButton.icon(
            onPressed: busy || picked.isEmpty ? null : send,
            icon: const Icon(Icons.support_agent),
            label: Text(picked.isEmpty ? 'Chọn bài thiếu để gửi Baostar' : 'Gửi Baostar bảo hành ${picked.length} bài'),
          ),
        ),
      ),
    );
  }
}
