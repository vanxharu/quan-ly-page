// Gói VIP like: từng bài mới của trang khách đã lên bao nhiêu like, bài nào thiếu thì soạn sẵn nội dung nhờ Baostar bảo hành.
// API Baostar chỉ có một số chung cho cả gói, không có từng bài, nên số like đọc trên chính Facebook:
// Page mình quản lý thì hỏi Graph; trang của khách thì mở facebook.com trong app (đăng nhập một lần) và chỉ đọc, không bấm gì.
// Cách đọc giống bản PC (desktop/fb-page-posts.js). Mỗi bài mở cách nhau 8–15 giây như Chế độ an toàn Facebook của PC, để tránh bị bắt xác minh.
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
  final String link;
  String text;
  int? likes; // null = chưa đọc được
  int at; // giờ đăng (ms), 0 = chưa rõ
  int checkedAt, reportedAt; // lúc đo số like, lúc gửi Baostar bảo hành
  VipPost(this.link, {this.text = '', this.likes, this.at = 0, this.checkedAt = 0, this.reportedAt = 0});
  VipPost.fromJson(Map j)
    : this(
        '${j['link']}',
        text: '${j['text'] ?? ''}',
        likes: j['likes'] as int?,
        at: j['at'] as int? ?? 0,
        checkedAt: j['checkedAt'] as int? ?? 0,
        reportedAt: j['reportedAt'] as int? ?? 0,
      );
  Map toJson() => {'link': link, 'text': text, 'likes': likes, 'at': at, 'checkedAt': checkedAt, 'reportedAt': reportedAt};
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
  noTime('Chưa rõ ngày đăng', Bs.amberDark),
  over('Quá số bài / ngày của gói', Bs.text2),
  outside('Ngoài thời gian gói', Bs.text2);

  final String label;
  final Color color;
  const VipState(this.label, this.color);
}

const _freshMs = 3 * 3600000; // Baostar cần thời gian chạy: bài đăng chưa tới 3 giờ thì chưa kết luận thiếu

int _start(Map o) => ((o['at'] ?? 0) as num).toInt();

/// Số like bài đăng lúc [at] phải có: cộng các gói đang chạy lúc đó. Chưa rõ giờ đăng thì tính mọi gói. 0 = ngoài gói.
int vipNeed(List<Map> packs, int at) => packs
    .where((o) => at == 0 || at >= _start(o) && (vipEndOf(o) == 0 || at <= vipEndOf(o)))
    .fold(0, (t, o) => t + orderQty(o));

/// Xếp loại từng bài theo gói. Giới hạn "5 bài / ngày" lấy từ tên máy chủ: bài thứ 6 trong ngày không được gói tính.
Map<VipPost, VipState> vipStates(List<VipPost> posts, List<Map> packs, [int? nowMs]) {
  final n = nowMs ?? now(), perDay = <String, int>{};
  final limits = [for (final o in packs) ?int.tryParse(RegExp(r'(\d+) bài / ngày').firstMatch(vipLimit(o))?[1] ?? '')];
  final limit = limits.isEmpty ? 0 : limits.reduce(max), out = <VipPost, VipState>{};
  for (final p in [...posts]..sort((a, b) => a.at.compareTo(b.at))) {
    final need = vipNeed(packs, p.at);
    var over = false;
    if (p.at > 0 && need > 0) {
      final d = DateTime.fromMillisecondsSinceEpoch(p.at), day = '${d.year}-${d.month}-${d.day}';
      over = limit > 0 && (perDay[day] = (perDay[day] ?? 0) + 1) > limit;
    }
    final likes = p.likes;
    out[p] = need == 0
        ? VipState.outside
        : likes != null && likes >= need && p.at > 0
        ? VipState.enough
        : over
        ? VipState.over
        : likes == null
        ? VipState.unread
        : p.at == 0
        ? VipState.noTime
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
    if (c(VipState.unread) + c(VipState.noTime) > 0) '${c(VipState.unread) + c(VipState.noTime)} chưa rõ',
    if (c(VipState.over) > 0) '${c(VipState.over)} quá giới hạn ngày',
  ].join(' · ')}';
}

/// Nội dung gửi Baostar: mã đơn, gói, rồi từng bài thiếu kèm số like (không có tên khách, giá bán).
String vipSupportText(List<Map> packs, List<VipPost> posts) => [
  'Nhờ shop bảo hành giúp gói VIP like, các bài dưới đây chưa lên đủ like:',
  for (final o in packs) '#${o['providerOrderId']} · máy chủ ${o['serviceId'] ?? '?'} · ${o['link'] ?? ''} · ${vipFull(o)} · đặt lúc ${shortDate(o['at'])}',
  for (final (i, p) in posts.indexed)
    '${i + 1}. ${p.link} · ${p.likes ?? '?'}/${vipNeed(packs, p.at)} like${p.at > 0 ? ' · đăng ${shortDate(p.at)}' : ''}',
  'Nhờ shop kiểm tra và tăng bù giúp, cảm ơn!',
].join('\n');

/// Số kiểu Facebook: "1.234", "1,2K", "3 N" (nghìn), "2,5 Tr".
int? fbNum(String t) {
  final m = RegExp(r'(\d+(?:[.,]\d+)*)\s*(K|N|Tr|M|nghìn|triệu)?(?![a-zà-ỹ])', caseSensitive: false).firstMatch(t.replaceAll('\u00a0', ' '));
  if (m == null) return null;
  final u = (m[2] ?? '').toLowerCase();
  if (u.isEmpty) return int.tryParse(m[1]!.replaceAll(RegExp('[.,]'), ''));
  final v = double.tryParse(m[1]!.replaceFirst(',', '.'));
  return v == null ? null : (v * (const {'k', 'n', 'nghìn'}.contains(u) ? 1000 : 1000000)).round();
}

/// Giờ đăng Facebook hiện ("3 giờ", "Hôm qua lúc 21:25", "30 tháng 12 lúc 21:25") → ms MUỘN NHẤT có thể
/// ("1 ngày" = 24–48 giờ trước). Chữ bị Facebook trộn, không hiểu → 0.
int fbTime(String t, [DateTime? at]) {
  final n = at ?? DateTime.now(), s = t.trim().toLowerCase();
  final hm = RegExp(r'(\d{1,2}):(\d{2})').firstMatch(s), h = hm == null ? 23 : int.parse(hm[1]!), mi = hm == null ? 59 : int.parse(hm[2]!);
  if (RegExp(r'^(vừa xong|just now)').hasMatch(s)) return n.millisecondsSinceEpoch;
  if (s.startsWith('hôm qua')) return DateTime(n.year, n.month, n.day - 1, h, mi).millisecondsSinceEpoch;
  final d = RegExp(r'^(\d{1,2}) tháng (\d{1,2})(?:,? (\d{4}))?(?: lúc \d{1,2}:\d{2})?$').firstMatch(s);
  if (d != null) {
    var x = DateTime(int.tryParse(d[3] ?? '') ?? n.year, int.parse(d[2]!), int.parse(d[1]!), h, mi);
    if (d[3] == null && x.isAfter(n.add(const Duration(days: 1)))) x = DateTime(n.year - 1, x.month, x.day, h, mi);
    return min(x.millisecondsSinceEpoch, n.millisecondsSinceEpoch);
  }
  final r = RegExp(r'^(\d{1,2})\s*(phút|giờ|ngày|tuần|m|h|d|w)$').firstMatch(s);
  if (r == null) return 0;
  final unit = switch (r[2]) { 'phút' || 'm' => 1, 'giờ' || 'h' => 60, 'ngày' || 'd' => 1440, _ => 10080 };
  return n.subtract(Duration(minutes: int.parse(r[1]!) * unit)).millisecondsSinceEpoch;
}

const _arts = r'''[...document.querySelectorAll('div[aria-posinset], [role="article"]')].filter(a => !a.parentElement?.closest('div[aria-posinset], [role="article"]'))''';

const _like = r'''[...document.querySelectorAll('[role="button"][aria-label]')].filter(e => /^(Thích|Like)$/i.test(e.getAttribute('aria-label')) && !e.closest('[role="article"] [role="article"]') && e.getBoundingClientRect().height > 0)[0]''';

/// Trang đang hiện: cần đăng nhập, không xem được, hay đã có bài.
const pageStateJs = '''(() => ({ url: location.href, login: !!document.querySelector('input[name="pass"]'), posts: $_arts.length,
  like: !!$_like, gone: /không xem được nội dung này|nội dung này hiện không (có|khả dụng)|trang này không khả dụng|content isn.t available|page isn.t available/i.test((document.body?.innerText || '').slice(0, 3000)) }))()''';

/// Mốc giờ của bài chỉ có link thật khi rê chuột: giả rê chuột rồi mới đọc.
const hoverJs = '''(() => { const arts = $_arts;
  for (const a of arts) for (const x of a.querySelectorAll('a[href]')) { x.dispatchEvent(new MouseEvent('mouseover', { bubbles: true })); x.dispatchEvent(new FocusEvent('focusin', { bubbles: true })); }
  return arts.length; })()''';

/// Các bài đang hiện trên trang khách. Số cảm xúc chỉ nhận khi có nhãn "Tất cả cảm xúc", không đoán từ số trơ (có thể là số bình luận).
const postsJs =
    '''(() => { const arts = $_arts;'''
    r'''
  const POST = /facebook\.com\/(?:[^?#]+\/(?:posts|videos|reel|photos?)\/|permalink\.php|story\.php|photo(?:\.php|\/)?\?|watch\/?\?v=|reel\/)/i;
  const clean = h => { const u = new URL(h), keep = new URLSearchParams(); for (const k of ['story_fbid', 'fbid', 'id', 'v']) if (u.searchParams.get(k)) keep.set(k, u.searchParams.get(k));
    return 'https://www.facebook.com' + u.pathname.replace(/\/+$/, '') + (keep.toString() ? '?' + keep : ''); };
  return arts.map(a => {
    const links = [...a.querySelectorAll('a[href]')].filter(x => POST.test(x.href) && !/comment_id=/.test(x.href));
    const ln = links.find(x => /\/posts\/|story_fbid=/.test(x.href)) || links[0]; if (!ln) return null;
    const msg = a.querySelector('[data-ad-preview="message"], [data-ad-comet-preview="message"]') || [...a.querySelectorAll('div[dir="auto"]')].find(d => (d.innerText || '').trim().length > 15);
    const ALL = /^(Tất cả cảm xúc|All reactions):?\s*\d/i;
    const lab = [...a.querySelectorAll('[aria-label]')].map(x => x.getAttribute('aria-label')).find(l => ALL.test(l || ''));
    const el = [...a.querySelectorAll('span, div')].find(e => e.childElementCount <= 2 && ALL.test((e.innerText || '').trim()));
    return { link: clean(ln.href), time: (ln.getAttribute('aria-label') || ln.innerText || '').trim().slice(0, 40),
      text: (msg?.innerText || '').replace(/\s+/g, ' ').trim().slice(0, 120), likes: (lab || el?.innerText || '').replace(/^[^\d]*/, '').split('\n')[0] };
  }).filter(Boolean); })()''';

/// Một bài đang mở: số cảm xúc và giờ đăng thật (giây) nằm trong dữ liệu trang. likes '0' = có nút Thích mà không có số nào
/// (Facebook không ghi gì khi chưa ai thích); '' = không đọc được.
const onePostJs =
    '''(() => { const btn = $_like;'''
    r'''
  const box = btn?.closest('div[aria-posinset], [role="article"]') || btn?.closest('[role="dialog"]') || document.querySelector('[role="main"]') || document.body, t = (box.innerText || '').replace(/\u00a0/g, ' ');
  const labels = [...box.querySelectorAll('[aria-label]')].map(x => x.getAttribute('aria-label')).join('\n');
  const all = /(?:Tất cả cảm xúc|All reactions)\s*:?\s*(\d[\d.,]*\s?(?:K|N|Tr|M)?)(?![a-zà-ỹ])/i, m = t.match(all) || labels.match(all);
  let likes = m ? m[1] : '';
  // Reel / video: số nằm ngay cạnh nút Thích.
  for (let e = btn, i = 0; !likes && e && i < 4; e = e.parentElement, i++) { const x = (e.innerText || '').trim(); if (/^\d[\d.,]*\s?(K|N|Tr|M)?$/i.test(x)) likes = x; }
  const reel = /\/(reel|videos|watch)\b/.test(location.pathname);
  // Không thấy tổng số nhưng có dấu vết cảm xúc ("Lan và 3 người khác", "Thích: 2 người") → không kết luận là 0.
  const trace = /(và|and) \d[\d.,]* (người khác|others)/i.test(t) || /^(Thích|Yêu thích|Like|Love|Haha|Wow|Care|Thương thương)\s*:\s*\d/im.test(labels);
  if (!likes && btn && !reel && !trace) likes = '0';
  const times = [...document.scripts].flatMap(s => [...(s.textContent || '').matchAll(/"(?:creation_time|publish_time)":(\d{10})\b/g)].map(x => +x[1])).filter(x => x * 1000 <= Date.now());
  return { likes, at: times.length ? Math.max(...times) : 0 }; })()''';

/// Phải đăng nhập Facebook trong app (hoặc Facebook bắt xác minh): Văn tự làm trên trang.
class FbLoginNeeded implements Exception {}

/// Trang Facebook trong WebView. Phiên đăng nhập được máy giữ, chỉ phải đăng nhập một lần.
class FbReader {
  /// Trình duyệt máy tính: bộ đọc dựa vào giao diện facebook.com bản máy tính.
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

  Future<void> open(String url) => c.loadRequest(Uri.parse(url));
  Future<void> wait(Duration d) => Future.delayed(d);
  Widget view() => WebViewWidget(controller: c);
  void close() => c.loadRequest(Uri.parse('about:blank')).ignore(); // WebView chỉ huỷ khi Dart dọn bộ nhớ: tắt trang ngay

  Future<dynamic> js(String expr) async {
    dynamic v = await c.runJavaScriptReturningResult('JSON.stringify($expr)').timeout(const Duration(seconds: 10));
    // Android trả chuỗi JSON của một chuỗi JSON.
    for (var i = 0; i < 2 && v is String; i++) {
      v = jsonDecode(v);
    }
    return v;
  }
}

/// Mở [url], chờ tới khi [ready] đúng. Trả false khi hết giờ hoặc Facebook báo không xem được.
Future<bool> _openPage(FbReader r, String url, bool Function(Map) ready) async {
  await r.open(url);
  for (var i = 0; i < 25; i++) {
    await r.wait(const Duration(seconds: 1));
    final Object? s;
    try {
      s = await r.js(pageStateJs);
    } catch (_) {
      continue; // trang đang chuyển
    }
    if (s is! Map || i < 2) continue; // giây đầu có thể vẫn là trang trước
    if (s['login'] == true || RegExp(r'facebook\.com/(login|checkpoint|two_step)').hasMatch('${s['url']}')) throw FbLoginNeeded();
    if (s['gone'] == true) return false;
    if (ready(s)) return true;
  }
  return false;
}

const maxOpen = 10; // số bài mở để đo mỗi lần quét

/// Quét trang khách: đọc danh sách bài, rồi mở từng bài trong gói chưa chắc đủ like để đo. [posts] được cập nhật dần, [tell] gọi mỗi khi có gì mới.
/// Trả số bài còn chưa đo (quét lần nữa thì đo tiếp).
Future<int> scanVipPosts(FbReader r, String link, List<Map> packs, List<VipPost> posts, void Function(String) tell, bool Function() stopped) async {
  final from = packs.map(_start).reduce(min), rnd = Random();
  bool old(VipPost p) => p.at > 0 && p.at < from;
  tell('Đang mở trang của khách…');
  if (!await _openPage(r, link, (s) => (s['posts'] as num? ?? 0) > 0)) {
    throw ApiError('Không thấy bài nào trên trang này (trang riêng tư, link không phải trang, hoặc Facebook đổi giao diện). Bấm "Xem trang" để kiểm tra.');
  }
  final seen = <VipPost>{};
  for (var i = 0, idle = 0; i < 12 && idle < 3 && seen.length < 30 && seen.where(old).length < 3 && !stopped(); i++) {
    await r.js(hoverJs).catchError((_) => 0);
    await r.wait(const Duration(milliseconds: 700));
    final list = await r.js(postsJs), before = seen.length;
    for (final j in (list as List).whereType<Map>()) {
      final at = fbTime('${j['time']}'), n = fbNum('${j['likes']}'), key = '${j['link']}';
      var p = posts.where((p) => p.link == key).firstOrNull;
      if (p == null) posts.add(p = VipPost(key));
      seen.add(p);
      if ('${j['text']}'.isNotEmpty) p.text = '${j['text']}';
      if (p.at == 0) p.at = at;
      // Số ở dòng thời gian hay thiếu: chỉ tin khi đã đủ gói, chưa đủ thì phải mở bài đo lại.
      if (n != null && n > (p.likes ?? 0) && p.at > 0 && n >= vipNeed(packs, p.at)) {
        p.likes = n;
        p.checkedAt = now();
      }
    }
    idle = seen.length == before ? idle + 1 : 0;
    tell('Đã thấy ${seen.length} bài…');
    await r.js('scrollBy(0, innerHeight * 1.6)').catchError((_) => 0);
    await r.wait(const Duration(milliseconds: 1400));
  }
  // Bài đã lưu lần trước mà lần này không thấy trên trang vẫn đo lại, trừ bài đã đủ hoặc ngoài gói.
  List<VipPost> todo() => [
    for (final p in {...seen, ...posts})
      if (vipNeed(packs, p.at) > 0 && !(p.at > 0 && (p.likes ?? 0) >= vipNeed(packs, p.at)) && now() - p.checkedAt > 1800000) p,
  ];
  final list = todo().take(maxOpen).toList();
  var olds = 0; // hai bài liền nhau đăng trước ngày mua: các bài sau còn cũ hơn (một bài có thể là bài ghim)
  for (final (i, p) in list.indexed) {
    if (stopped() || olds >= 2) break;
    tell('Đang đo bài ${i + 1}/${list.length}…');
    if (i > 0) await r.wait(Duration(milliseconds: 5000 + rnd.nextInt(7000))); // cộng ~3 giây chờ trang = 8–15 giây
    if (stopped()) break;
    p.checkedAt = now();
    p.likes = null;
    if (await _openPage(r, p.link, (s) => s['like'] == true)) {
      await r.wait(const Duration(milliseconds: 1500));
      final m = await r.js(onePostJs) as Map, at = (m['at'] as num? ?? 0).toInt() * 1000;
      p.likes = fbNum('${m['likes']}');
      if (at > 0) p.at = at;
    }
    olds = old(p) ? olds + 1 : 0;
    tell('Đang đo bài ${i + 1}/${list.length}…');
  }
  return olds >= 2 ? 0 : todo().length;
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
        '${j['permalink_url'] ?? 'https://www.facebook.com/${j['id']}'}',
        text: '${j['message'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' '),
        likes: (((j['reactions'] as Map?)?['summary'] as Map?)?['total_count'] as num?)?.toInt(),
        at: graphTime(j['created_time'])?.millisecondsSinceEpoch ?? 0,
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
  bool busy = false, web = false, login = false, closed = false;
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
      web = login = false;
      note = 'Đang đọc bài…';
    });
    var msg = '';
    try {
      final own = session.pageById(linkUid(link));
      final viaGraph = own == null ? null : await graphVipPosts(own).then<List<VipPost>?>((v) => v).catchError((_) => null);
      if (viaGraph != null) {
        final reported = {for (final p in posts) p.link: p.reportedAt};
        posts = [for (final p in viaGraph) p..reportedAt = reported[p.link] ?? 0];
      } else {
        if (reader == null) setState(() => reader = widget.reader ?? FbReader());
        final left = await scanVipPosts(reader!, link, packs, posts, (m) => mounted ? setState(() => note = m) : null, () => closed);
        if (left > 0) msg = 'Còn $left bài chưa đo xong. Bấm Quét lại để đo tiếp.';
      }
    } on FbLoginNeeded {
      web = login = true;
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
    final can = s == VipState.short || s == VipState.noTime, need = vipNeed(packs, p.at);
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
            if (p.at > 0) TextSpan(text: '\nĐăng ${shortDate(p.at)}'),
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
    final shown = posts.where((p) => states[p] != VipState.outside).toList()..sort((a, b) => (b.at == 0 ? 1 << 60 : b.at).compareTo(a.at == 0 ? 1 << 60 : a.at));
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
                            const Text('Số like gồm cả like tự nhiên. Mỗi bài đo cách nhau vài giây để Facebook không bắt xác minh.', style: TextStyle(fontSize: 12.5, color: Bs.text2)),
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
          child: login
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Đăng nhập Facebook trên trang này một lần để app xem được bài của khách.', style: TextStyle(fontSize: 12.5)),
                    const SizedBox(height: 6),
                    FilledButton(onPressed: busy ? null : scan, child: const Text('Đã đăng nhập, quét tiếp')),
                  ],
                )
              : FilledButton.icon(
                  onPressed: busy || picked.isEmpty ? null : send,
                  icon: const Icon(Icons.support_agent),
                  label: Text(picked.isEmpty ? 'Chọn bài thiếu để gửi Baostar' : 'Gửi Baostar bảo hành ${picked.length} bài'),
                ),
        ),
      ),
    );
  }
}
