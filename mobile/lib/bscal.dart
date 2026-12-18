// Đọc lịch bài hẹn từ Business Suite (business.facebook.com) trong WebView, đăng nhập Facebook 1 lần (WebView nhớ phiên).
// Lý do: Graph `/{page}/scheduled_posts` có lúc trả rỗng dù lịch Business Suite còn bài (bài hẹn đặt thẳng trong Business Suite).
// Cách đọc: trang lịch tự tải dữ liệu (JSON nhúng trong trang + các lượt gọi mạng của nó); app dò trong dữ liệu đó mọi mục có
// giờ hẹn ở tương lai. Không dựa vào giao diện, nhưng Meta đổi cách trả dữ liệu thì có thể không đọc được nữa.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'api.dart';
import 'theme.dart';

/// Chrome máy tính: Business Suite bản điện thoại hay chuyển sang app / m.facebook.com.
const _ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

/// Trang danh sách bài đã lên lịch của một Page trong Business Suite.
Uri bsScheduledUrl(String pageId) => Uri.parse('https://business.facebook.com/latest/posts/scheduled_posts?asset_id=${Uri.encodeComponent(pageId)}');

/// Một bài hẹn đọc được từ Business Suite.
typedef BsPost = ({String id, DateTime at, String text});

/// Dò trong một khối JSON (đã giải mã) mọi object có khoá giờ hẹn (vd scheduled_publish_time) mang giờ ở tương lai
/// (tối đa 90 ngày). Trả theo mã (hoặc theo giờ nếu không có mã), không trùng.
List<BsPost> findScheduledInJson(Object? root, DateTime now) {
  final out = <String, BsPost>{};
  final key = RegExp(r'sched\w*time|scheduled_publish|publish_time|scheduledTime|publishTime', caseSensitive: false);
  final from = now.millisecondsSinceEpoch ~/ 1000, to = from + 90 * 86400;
  String textOf(Map m) {
    for (final k in ['message', 'text', 'title', 'caption', 'body']) {
      final v = m[k];
      if (v is String && v.trim().isNotEmpty) return v.trim();
      if (v is Map && v['text'] is String) return '${v['text']}'.trim();
    }
    return '';
  }

  void walk(Object? v, int depth) {
    if (depth > 60) return;
    if (v is List) {
      for (final x in v) {
        walk(x, depth + 1);
      }
    } else if (v is Map) {
      for (final e in v.entries) {
        if (e.key is! String || !key.hasMatch(e.key as String)) continue;
        var t = e.value is num ? (e.value as num).toInt() : int.tryParse('${e.value}');
        if (t == null) continue;
        if (t > 100000000000) t ~/= 1000; // mili giây
        if (t <= from || t > to) continue;
        final id = '${v['id'] ?? v['post_id'] ?? v['story_id'] ?? v['content_id'] ?? ''}';
        final at = DateTime.fromMillisecondsSinceEpoch(t * 1000);
        out.putIfAbsent(id.isEmpty ? 't$t' : id, () => (id: id, at: at, text: textOf(v)));
      }
      for (final x in v.values) {
        walk(x, depth + 1);
      }
    }
  }

  walk(root, 0);
  // Cùng giờ: mục không mã trùng với mục có mã → bỏ mục không mã.
  final timed = {
    for (final p in out.values)
      if (p.id.isNotEmpty) p.at,
  };
  return [
    for (final p in out.values)
      if (p.id.isNotEmpty || !timed.contains(p.at)) p,
  ]..sort((a, b) => a.at.compareTo(b.at));
}

/// Giải mã chữ trả về của Facebook: có thể có tiền tố `for (;;);` và nhiều dòng JSON nối nhau.
List<Object?> decodeFbPayload(String s) {
  final body = s.startsWith('for (;;);') ? s.substring(9) : s;
  final out = <Object?>[];
  try {
    out.add(jsonDecode(body));
    return out;
  } catch (_) {}
  for (final line in body.split('\n')) {
    final l = line.trim();
    if (l.isEmpty || !(l.startsWith('{') || l.startsWith('['))) continue;
    try {
      out.add(jsonDecode(l));
    } catch (_) {}
  }
  return out;
}

/// Kết quả đọc gần nhất mỗi Page, lưu trong máy.
class BsCache {
  static const prefsKey = 'bs_scheduled_v1';

  static Future<Map<String, ({DateTime readAt, List<BsPost> posts})>> load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(prefsKey);
      final m = raw == null ? const {} : jsonDecode(raw) as Map;
      return {
        for (final e in m.entries)
          if (e.value is Map)
            '${e.key}': (
              readAt: DateTime.fromMillisecondsSinceEpoch((e.value['readAt'] as num? ?? 0).toInt()),
              posts: [
                for (final p in (e.value['posts'] as List? ?? const []).whereType<Map>())
                  (
                    id: '${p['id'] ?? ''}',
                    at: DateTime.fromMillisecondsSinceEpoch((p['at'] as num? ?? 0).toInt() * 1000),
                    text: '${p['text'] ?? ''}',
                  ),
              ],
            ),
      };
    } catch (_) {
      return {};
    }
  }

  static Future<void> save(String pageId, List<BsPost> posts, DateTime readAt) async {
    try {
      final p = await SharedPreferences.getInstance();
      final m = Map<String, dynamic>.from(jsonDecode(p.getString(prefsKey) ?? '{}') as Map);
      m[pageId] = {
        'readAt': readAt.millisecondsSinceEpoch,
        'posts': [
          for (final x in posts) {'id': x.id, 'at': x.at.millisecondsSinceEpoch ~/ 1000, 'text': x.text},
        ],
      };
      await p.setString(prefsKey, jsonEncode(m));
    } catch (_) {}
  }

  /// Bài còn ở tương lai của một Page (đọc trong 3 ngày gần nhất), giờ tăng dần.
  static List<BsPost> upcoming(Map<String, ({DateTime readAt, List<BsPost> posts})> all, String pageId, DateTime now) {
    final e = all[pageId];
    if (e == null || now.difference(e.readAt) > const Duration(days: 3)) return const [];
    return [
      for (final p in e.posts)
        if (p.at.isAfter(now)) p,
    ];
  }
}

/// Mã JS cài vào trang: chặn fetch / XHR để lấy chữ trả về, và đọc JSON nhúng trong thẻ <script>. Gửi qua kênh QLPBS.
const _hook = r'''(() => {
  if (window.__qlpbs) { window.__qlpbsScan && window.__qlpbsScan(); return; }
  window.__qlpbs = true;
  const send = s => { try { if (s && s.length > 20 && /sched|publish_time|publishTime/i.test(s)) QLPBS.postMessage(s.length > 3000000 ? s.slice(0, 3000000) : s); } catch (e) {} };
  const of = window.fetch;
  if (of) window.fetch = function () { return of.apply(this, arguments).then(r => { try { r.clone().text().then(send).catch(() => {}); } catch (e) {} return r; }); };
  const os = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.send = function () { this.addEventListener('load', () => { try { if (!this.responseType || this.responseType === 'text') send(this.responseText); } catch (e) {} }); return os.apply(this, arguments); };
  const seen = new WeakSet();
  window.__qlpbsScan = () => { for (const s of document.querySelectorAll('script[type="application/json"]')) { if (seen.has(s)) continue; seen.add(s); send(s.textContent); } };
  window.__qlpbsScan();
  setInterval(window.__qlpbsScan, 2000);
})()''';

/// Mở Business Suite cho từng Page, đọc bài hẹn, lưu vào [BsCache]. Trả số Page đọc xong.
Future<int?> openBsReader(BuildContext context, List<FbPage> pages) =>
    Navigator.push<int>(context, MaterialPageRoute(builder: (_) => BsReaderScreen(pages)));

class BsReaderScreen extends StatefulWidget {
  final List<FbPage> pages;
  const BsReaderScreen(this.pages, {super.key});
  @override
  State<BsReaderScreen> createState() => _BsReaderScreenState();
}

class _BsReaderScreenState extends State<BsReaderScreen> {
  int i = 0, done = 0;
  bool needLogin = false, finished = false;
  final found = <String, BsPost>{};
  final results = <String, int>{}; // mã Page → số bài đọc được
  Timer? wait;
  DateTime lastHit = DateTime.now(), began = DateTime.now();
  int reopened = 0; // số lần mở lại trang lịch sau khi bị chuyển trang (tránh lặp)

  FbPage get page => widget.pages[i];

  late final WebViewController c = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setUserAgent(_ua)
    ..addJavaScriptChannel('QLPBS', onMessageReceived: (m) => onData(m.message))
    ..setNavigationDelegate(
      NavigationDelegate(
        onPageStarted: (_) => inject(),
        onProgress: (_) => inject(),
        onPageFinished: (url) {
          inject();
          final login = RegExp(r'login|checkpoint|two_step|/recover').hasMatch(url);
          if (mounted && login != needLogin) {
            setState(() => needLogin = login);
            if (!login) began = lastHit = DateTime.now(); // vừa đăng nhập xong: tính lại thời gian chờ
          }
          // Đăng nhập xong Facebook đưa về trang khác: mở lại đúng trang lịch của Page đang đọc (tối đa 2 lần).
          if (!login && !url.contains('business.facebook.com/latest') && reopened < 2) {
            reopened++;
            c.loadRequest(bsScheduledUrl(page.id));
          }
        },
      ),
    );

  void inject() => c.runJavaScript(_hook).catchError((_) {});

  @override
  void initState() {
    super.initState();
    start();
  }

  @override
  void dispose() {
    wait?.cancel();
    super.dispose();
  }

  void onData(String s) {
    final now = DateTime.now();
    var hit = false;
    for (final j in decodeFbPayload(s)) {
      for (final p in findScheduledInJson(j, now)) {
        final k = p.id.isEmpty ? 't${p.at.millisecondsSinceEpoch}' : p.id;
        if (!found.containsKey(k)) {
          found[k] = p;
          hit = true;
        }
      }
    }
    if (hit) {
      lastHit = now;
      if (mounted) setState(() {});
    }
  }

  /// Mở trang của Page thứ i; đợi dữ liệu lặng 6 giây (tối đa 30 giây) rồi lưu và sang Page kế.
  void start() {
    found.clear();
    reopened = 0;
    began = lastHit = DateTime.now();
    c.loadRequest(bsScheduledUrl(page.id));
    wait?.cancel();
    wait = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (needLogin) return; // chờ người dùng đăng nhập
      final now = DateTime.now();
      final quiet = now.difference(lastHit) >= const Duration(seconds: 6) && now.difference(began) >= const Duration(seconds: 10);
      if (!quiet && now.difference(began) < const Duration(seconds: 30)) return;
      wait?.cancel();
      final list = found.values.toList()..sort((a, b) => a.at.compareTo(b.at));
      await BsCache.save(page.id, list, now);
      results[page.id] = list.length;
      done++;
      if (!mounted) return;
      if (i + 1 < widget.pages.length) {
        setState(() => i++);
        start();
      } else {
        setState(() => finished = true);
      }
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(finished ? 'Đã đọc lịch Business Suite' : 'Đọc lịch Business Suite ${i + 1}/${widget.pages.length}'),
      leading: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context, done)),
    ),
    body: Column(
      children: [
        Container(
          width: double.infinity,
          color: needLogin ? Bs.amberSoft : Bs.blueSoft,
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Text(
            finished
                ? 'Xong ${widget.pages.length} Page: ${widget.pages.map((p) => '${p.name}: ${results[p.id] ?? 0} bài').join(' · ')}'
                : needLogin
                ? 'Đăng nhập Facebook bên dưới (chỉ lần đầu). Đăng nhập xong app tự đọc tiếp.'
                : '${page.name}: đang đọc… thấy ${found.length} bài hẹn',
            style: TextStyle(color: needLogin ? Bs.amberDark : Bs.text, fontSize: 13),
          ),
        ),
        if (finished)
          Padding(
            padding: const EdgeInsets.all(12),
            child: FilledButton(onPressed: () => Navigator.pop(context, done), child: const Text('Xong')),
          ),
        Expanded(child: WebViewWidget(controller: c)),
      ],
    ),
  );
}
