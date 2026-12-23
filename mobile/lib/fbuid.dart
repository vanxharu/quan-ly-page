// Máy chủ Baostar cần UID (mã số Facebook) thay cho link: nhận ra máy chủ, đổi link → UID, hỏi Văn khi không tự lấy được.
// UID nằm ở trường 'uid' của dòng báo giá (link vẫn giữ để hiện và so trùng); PC và máy chủ bot dùng cùng trường này.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'cloud.dart';
import 'theme.dart';

/// Baostar từ chối đơn vì cần UID ("Baostar: …" = đã trả lời là không tạo).
bool uidError(Object e) => e is ApiError && RegExp(r'^Baostar: .*\buid\b', caseSensitive: false).hasMatch(e.message);

/// Máy chủ cần UID: Văn đã đánh dấu (svc.uidServers) → ghi chú trên web do PC đọc (svcweb.uid) → tên máy chủ có chữ UID.
bool needsUid(String id, String name) {
  final set = Cloud.part('svc')['uidServers'];
  if (set is Map && set[id] is bool) return set[id] as bool;
  final web = Cloud.part('svcweb')['uid'];
  return web is List && web.any((x) => '$x' == id) || RegExp(r'\buid\b', caseSensitive: false).hasMatch(name);
}

/// Link Facebook → hiện dòng UID bên dưới lúc tạo đơn.
bool isFbLink(String link) => link.startsWith('http') && (switch (_uri(link)) { final u? => _isFb(u), _ => false });

/// Nhớ máy chủ cần / không cần UID (dùng chung với PC và máy chủ bot).
Future<void> setNeedsUid(Iterable<String> ids, bool on) => Cloud.updatePart('svc', (cur) => {
  ...cur,
  'uidServers': {...?(cur['uidServers'] as Map?), for (final id in ids) id: on},
});

bool _isFb(Uri u) => RegExp(r'(^|\.)(facebook\.com|fb\.com|fb\.me|fb\.watch)$').hasMatch(u.host.toLowerCase());

Uri? _uri(String link) {
  final t = link.trim();
  return Uri.tryParse(RegExp(r'^https?://', caseSensitive: false).hasMatch(t) ? t : 'https://$t');
}

const _postKeys = ['story_fbid', 'fbid', 'v', 'multi_permalinks'];

bool _isComment(Uri u) => u.queryParameters.containsKey('comment_id') || u.queryParameters.containsKey('reply_comment_id');

bool _isPost(Uri u) =>
    _postKeys.any(u.queryParameters.containsKey) ||
    u.pathSegments.any(const {'posts', 'permalink', 'permalink.php', 'story.php', 'videos', 'reel', 'photo', 'photos', 'photo.php', 'watch'}.contains);

/// UID nằm sẵn trong link Facebook (trang cá nhân, Page, nhóm, bài viết, video); chỉ gõ số thì chính là UID. Không có → ''.
String linkUid(String link) {
  if (RegExp(r'^\d{5,30}$').hasMatch(link.trim())) return link.trim();
  final u = _uri(link);
  // Link bình luận: số trong link là mã bài, gửi đi sẽ chạy nhầm vào bài.
  if (u == null || !_isFb(u) || _isComment(u)) return '';
  String num(String? v) => RegExp(r'^(?:\d+_)?(\d{5,30})$').firstMatch(v ?? '')?.group(1) ?? '';
  // Link bài viết có cả id người đăng (?story_fbid=…&id=…): chỉ lấy mã bài, không lấy nhầm UID người đăng.
  for (final k in _postKeys) {
    if (u.queryParameters.containsKey(k)) return num(u.queryParameters[k]);
  }
  final segs = u.pathSegments.where((s) => s.isNotEmpty).toList();
  if (segs.isEmpty || segs.first == 'share') return '';
  if (segs.first == 'profile.php') return num(u.queryParameters['id']);
  return num(segs.last);
}

/// Đọc UID từ trang Facebook công khai của [link]. Chỉ nhận dấu hiệu gắn đúng trang đó; không chắc → '' (để hỏi Văn).
String uidFromHtml(String html, String link) {
  String og(String re) => (RegExp(re, caseSensitive: false).firstMatch(html)?.group(1) ?? '').replaceAll('&amp;', '&');
  var real = og(r'<meta[^>]+property="og:url"[^>]+content="([^"]+)"');
  if (real.isEmpty) real = og(r'<link[^>]+rel="canonical"[^>]+href="([^"]+)"');
  final u = _uri(real.isEmpty ? link : real);
  if (u == null || !_isFb(u)) return '';
  final direct = linkUid('$u');
  if (direct.isNotEmpty) return direct;
  String only(String re) {
    final ids = {for (final m in RegExp(re).allMatches(html)) m[1]!};
    return ids.length == 1 ? ids.first : '';
  }

  if (_isPost(u) || RegExp(r'/share/[pvr]/').hasMatch(link)) return only(r'"post_id":"(\d{5,30})"');
  final segs = u.pathSegments.where((s) => s.isNotEmpty).toList();
  // Trang con (tin, album, sự kiện…): mã trong trang là của chủ trang, không phải của link.
  if (segs.length != 1 && !(segs.length == 2 && segs.first == 'groups')) return '';
  final app = only(r'content="fb://(?:profile|page|group)/(?:\?id=)?(\d{5,30})');
  if (app.isNotEmpty) return app;
  final v = RegExp.escape(segs.last);
  return RegExp('"userVanity":"$v"[^{}]{0,200}"userID":"(\\d{5,30})"', caseSensitive: false).firstMatch(html)?.group(1) ??
      RegExp('"userID":"(\\d{5,30})"[^{}]{0,200}"userVanity":"$v"', caseSensitive: false).firstMatch(html)?.group(1) ??
      '';
}

/// UID đã lấy / đã nhập trong lần mở app này.
final uidCache = <String, String>{};

/// Link → UID: có sẵn trong link, không thì mở trang công khai (không đăng nhập). Không lấy được / lỗi mạng → ''.
Future<String> fetchUid(String link) async {
  final had = uidCache[link] ?? linkUid(link);
  if (had.isNotEmpty) return had;
  final u = _uri(link);
  if (u == null || !_isFb(u) || _isComment(u)) return '';
  try {
    final r = await client
        .get(
          u.replace(scheme: 'https'),
          headers: {
            'user-agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36',
            'accept': 'text/html',
            'accept-language': 'vi,en;q=0.8',
          },
        )
        .timeout(httpTimeout);
    final id = uidFromHtml(r.body, link);
    return id.isEmpty ? '' : uidCache[link] = id;
  } catch (_) {
    return '';
  }
}

String lineServer(Map l) {
  final id = '${l['serviceId'] ?? ''}';
  if (id.isNotEmpty) return id;
  final p = (Cloud.part('svc')['packages'] as List? ?? const []).whereType<Map>().where((p) => '${p['id']}' == '${l['packageId']}').firstOrNull;
  return '${p?['serviceId'] ?? ''}';
}

/// Lấy UID cho các dòng ở máy chủ cần UID (chưa tạo đơn, chưa có UID); link nào không tự lấy được thì hỏi Văn.
/// Trả {mã dòng: UID}; null = Văn bấm Huỷ.
Future<Map<String, String>?> askUids(BuildContext context, List<Map> lines) async {
  // UID gửi lần trước bị Baostar chê → hỏi lại, không dùng lại số cũ.
  bool bad(Map l) => '${l['uid'] ?? ''}'.isNotEmpty && RegExp(r'\buid\b', caseSensitive: false).hasMatch('${l['error'] ?? ''}');
  final need = [
    for (final l in lines)
      if (('${l['uid'] ?? ''}'.isEmpty || bad(l)) &&
          '${l['providerOrderId'] ?? (l['done'] as Map?)?['providerOrderId'] ?? ''}'.isEmpty &&
          needsUid(lineServer(l), '${l['serviceName'] ?? ''}'))
        l,
  ];
  final links = {for (final l in need) '${l['link'] ?? ''}'};
  if (links.isEmpty) return {};
  final wrong = {for (final l in need.where(bad)) '${l['link'] ?? ''}'};
  final slow = links.any((l) => !wrong.contains(l) && (uidCache[l] ?? linkUid(l)).isEmpty);
  final bar = slow ? ScaffoldMessenger.maybeOf(context) : null;
  bar?.showSnackBar(const SnackBar(content: Text('Đang lấy UID từ link…'), duration: Duration(seconds: 30)));
  final got = <String, String>{};
  try {
    final all = links.toList();
    for (var i = 0; i < all.length; i += 5) {
      // 5 trang một lúc, đỡ bị Facebook chặn khi đơn nhiều link
      await Future.wait([for (final l in all.skip(i).take(5)) (wrong.contains(l) ? Future.value('') : fetchUid(l)).then((id) => got[l] = id)]);
    }
  } finally {
    bar?.hideCurrentSnackBar();
  }
  for (final l in links.where((l) => got[l]!.isEmpty)) {
    if (!context.mounted) return null;
    final v = await _uidDialog(context, l);
    if (v == null) return null;
    got[l] = uidCache[l] = v;
  }
  return {for (final l in need) '${l['id']}': got['${l['link'] ?? ''}']!};
}

/// Nhập UID tay. Trả UID, hoặc chính [link] khi Văn chọn gửi link; null = huỷ.
Future<String?> _uidDialog(BuildContext context, String link) {
  final c = TextEditingController();
  var err = '';
  return showDialog<String>(
    context: context,
    builder: (d) => StatefulBuilder(
      builder: (d, set) => AlertDialog(
        title: const Text('Dán UID của link'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('App chưa tự lấy được UID của link:\n$link', style: const TextStyle(fontSize: 13)),
            const SizedBox(height: 12),
            TextField(
              controller: c,
              autofocus: true,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(hintText: 'Dán UID (dãy số)', errorText: err.isEmpty ? null : err, errorMaxLines: 3),
            ),
            TextButton.icon(
              onPressed: () => Clipboard.setData(ClipboardData(text: link)),
              icon: const Icon(Icons.copy, size: 16),
              label: const Text('Chép link để tra UID'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Huỷ')),
          TextButton(onPressed: () => Navigator.pop(d, link), child: const Text('Vẫn gửi link')),
          FilledButton(
            onPressed: () {
              final id = linkUid(c.text);
              id.isEmpty ? set(() => err = 'UID là dãy số, hoặc dán link có sẵn số (profile.php?id=…).') : Navigator.pop(d, id);
            },
            child: const Text('Dùng UID'),
          ),
        ],
      ),
    ),
  );
}

/// Dòng "UID …" dưới link lúc tạo đơn: tự lấy khi chọn / gõ link; chạm để chép, không lấy được thì chạm để dán UID.
/// [sends] = máy chủ đang chọn cần UID (UID này sẽ được gửi); máy chủ khác vẫn gửi link.
/// Đặt key theo link để đổi link là lấy lại.
class UidLine extends StatefulWidget {
  final String link;
  final bool sends;
  UidLine(this.link, {this.sends = false}) : super(key: ValueKey('uid$link'));
  @override
  State<UidLine> createState() => _UidLineState();
}

class _UidLineState extends State<UidLine> {
  late String? id = uidCache[widget.link] ?? (linkUid(widget.link).isEmpty ? null : linkUid(widget.link)); // null = đang lấy
  Timer? wait;

  @override
  void initState() {
    super.initState();
    if (id == null) {
      // Đang gõ dở thì chưa hỏi Facebook.
      wait = Timer(const Duration(milliseconds: 600), () async {
        final v = await fetchUid(widget.link);
        if (mounted) setState(() => id = v);
      });
    }
  }

  @override
  void dispose() {
    wait?.cancel();
    super.dispose();
  }

  Future<void> _tap() async {
    final v = id;
    if (v == null) return;
    if (v.isNotEmpty && v != widget.link) {
      await Clipboard.setData(ClipboardData(text: v));
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('Đã chép UID $v')));
      return;
    }
    final typed = await _uidDialog(context, widget.link);
    if (typed != null && mounted) setState(() => id = uidCache[widget.link] = typed);
  }

  @override
  Widget build(BuildContext context) {
    final v = id, ok = v != null && v.isNotEmpty && v != widget.link;
    final send = widget.sends ? 'sẽ gửi UID này' : 'máy chủ này gửi link';
    return Row(
      children: [
        Flexible(
          child: InkWell(
            onTap: v == null ? null : _tap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                v == null
                    ? 'Đang lấy UID…'
                    : ok
                    ? 'UID: $v · $send'
                    : 'Chưa lấy được UID${widget.sends ? '' : ', máy chủ này gửi link'}. Chạm để dán UID.',
                style: TextStyle(fontSize: 13, color: ok && widget.sends ? Bs.green : Bs.text2),
              ),
            ),
          ),
        ),
        if (ok)
          TextButton(
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            // Trình duyệt trong app: app Facebook hay bỏ qua link https và chỉ hiện Bảng feed.
            onPressed: () => launchUrl(Uri.parse('https://www.facebook.com/$v'), mode: LaunchMode.inAppBrowserView),
            child: const Text('Mở thử UID'),
          ),
      ],
    );
  }
}
