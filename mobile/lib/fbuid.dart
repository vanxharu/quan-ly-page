// Máy chủ Baostar cần UID (mã số Facebook) thay cho link: nhận ra máy chủ, hỏi UID (nút Lấy UID, Mở thử, hoặc dán tay).
// App không bao giờ tự gửi UID chưa được Văn bấm dùng: sai UID là mất tiền (Văn chốt 23/12/2026).
// UID để gửi Baostar nằm ở trường 'uid' của dòng báo giá (link vẫn giữ để hiện và so trùng); PC và máy chủ bot dùng cùng trường này.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'cloud.dart';
import 'theme.dart';

/// Baostar từ chối đơn vì cần UID ("Baostar: …" = đã trả lời là không tạo).
bool uidError(Object e) => e is ApiError && RegExp(r'^Baostar: .*\buid\b', caseSensitive: false).hasMatch(e.message);

/// Lỗi ghi ở dòng báo giá cho thấy phải gửi UID: nhắc UID, hoặc "Không thể chuyển đổi sang id. Vui lòng nhập thủ công".
bool wantsUidText(Object? error) => RegExp(r'\buid\b|sang id\b', caseSensitive: false).hasMatch('${error ?? ''}');

/// Máy chủ cần UID: Văn đã đánh dấu (svc.uidServers) → ghi chú trên web do PC đọc (svcweb.uid) → tên máy chủ có chữ UID.
bool needsUid(String id, String name) {
  if (Cloud.uidWait[id] case final bool on) return on;
  final set = Cloud.part('svc')['uidServers'];
  if (set is Map && set[id] is bool) return set[id] as bool;
  final web = Cloud.part('svcweb')['uid'];
  return web is List && web.any((x) => '$x' == id) || RegExp(r'\buid\b', caseSensitive: false).hasMatch(name);
}

/// Nhớ máy chủ cần / không cần UID (dùng chung với PC và máy chủ bot). Máy chủ bot khoá thì nhớ trên máy này trước.
Future<void> setNeedsUid(Iterable<String> ids, bool on) => Cloud.saveUidServers({for (final id in ids) id: on});

bool _isFb(Uri u) => RegExp(r'(^|\.)(facebook\.com|fb\.com|fb\.me|fb\.watch)$').hasMatch(u.host.toLowerCase());

Uri? _uri(String link) {
  final t = link.trim();
  return tryLink(RegExp(r'^https?://', caseSensitive: false).hasMatch(t) ? t : 'https://$t');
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

/// UID Văn đã bấm dùng / tự điền cho link, trong lần mở app này.
final uidPicked = <String, String>{};

/// UID đọc chắc được ngay từ link trang cá nhân / Page / nhóm (số nằm trong link), hoặc số Văn đã bấm dùng cho link đó.
/// Link bài viết → '': số trong đó là mã bài, để Văn xem rồi bấm.
String sureUid(String link) {
  if (uidPicked[link] case final id?) return id;
  final u = _uri(link);
  return linkUid(link).isEmpty || u != null && _isPost(u) ? '' : uidCache[link] ?? linkUid(link);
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

/// Dán thẳng UID vào ô link (dãy số, hoặc facebook.com/dãy số) → chính số đó; link khác → ''.
String ownUid(String link) => RegExp(r'^(?:https?://(?:www\.|m\.)?facebook\.com/)?(\d{5,30})/?$').firstMatch(link.trim())?.group(1) ?? '';

/// UID đã lấy trong lần mở app này.
final uidCache = <String, String>{};

final _fetching = <String, Future<String>>{};

/// Link → UID: có sẵn trong link, không thì mở trang công khai (không đăng nhập). Không lấy được / lỗi mạng → ''.
/// Nhiều nơi hỏi cùng một link lúc này thì dùng chung một lần tải.
Future<String> fetchUid(String link) {
  final had = uidCache[link] ?? linkUid(link);
  if (had.isNotEmpty) return Future.value(had);
  final u = _uri(link);
  if (u == null || !_isFb(u) || _isComment(u)) return Future.value('');
  return _fetching[link] ??= _fetchUid(u.replace(scheme: 'https'), link).whenComplete(() {
    _fetching.remove(link); // không trả future ra: whenComplete sẽ chờ chính nó
  });
}

/// Trang thường trước; 2 giây chưa xong hoặc không thấy UID thì hỏi thêm trang bản điện thoại, bên nào ra trước lấy bên đó.
Future<String> _fetchUid(Uri u, String link) async {
  final done = Completer<String>();
  var left = 2;
  Future<void> ask(Uri at) async {
    final id = await _readUid(at, link);
    left--;
    if (!done.isCompleted && (id.isNotEmpty || left == 0)) done.complete(id);
  }

  final alt = RegExp(r'(^|\.)facebook\.com$').hasMatch(u.host.toLowerCase()) ? u.replace(host: u.host.toLowerCase() == 'm.facebook.com' ? 'www.facebook.com' : 'm.facebook.com') : null;
  if (alt == null) left = 1;
  var second = alt == null;
  void more() {
    if (second || done.isCompleted) return;
    second = true;
    ask(alt!).ignore();
  }

  final wait = Timer(const Duration(seconds: 2), more);
  ask(u).then((_) => more()).ignore();
  final id = await done.future;
  wait.cancel();
  return id.isEmpty ? '' : uidCache[link] = uidPicked[link] ?? id; // Văn điền tay trong lúc chờ thì giữ số đó
}

Future<String> _readUid(Uri at, String link) async {
  try {
    final r = await client
        .get(
          at,
          headers: {
            'user-agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36',
            'accept': 'text/html',
            'accept-language': 'vi,en;q=0.8',
          },
        )
        .timeout(const Duration(seconds: 10));
    return uidFromHtml(r.body, link);
  } catch (_) {
    return '';
  }
}

final _asked = <String, ({int at, Future<String> id})>{};

/// UID để hiện (dòng dưới link, tin gửi khách): mỗi link chỉ hỏi Facebook một lần, không lấy được thì 10 phút sau mới hỏi lại
/// (không thì mỗi lần tạo đơn lại chờ thêm tới 5 giây).
Future<String> viewUid(String link) {
  final had = uidCache[link] ?? linkUid(link), was = _asked[link];
  if (had.isNotEmpty) return Future.value(had);
  if (was != null && now() - was.at < 600000) return was.id;
  final id = fetchUid(link).then((v) {
    if (v.isNotEmpty) _asked.remove(link); // đã nằm trong uidCache
    return v;
  });
  _asked[link] = (at: now(), id: id);
  return id;
}

String lineServer(Map l) {
  final id = '${l['serviceId'] ?? ''}';
  if (id.isNotEmpty) return id;
  final p = (Cloud.part('svc')['packages'] as List? ?? const []).whereType<Map>().where((p) => '${p['id']}' == '${l['packageId']}').firstOrNull;
  return '${p?['serviceId'] ?? ''}';
}

/// Các dòng phải hỏi UID: chưa có đơn, và Baostar vừa chê vì UID, hoặc máy chủ cần UID mà dòng chưa có UID.
List<Map> uidLines(List<Map> lines) => [
  for (final l in lines)
    if ('${l['providerOrderId'] ?? (l['done'] as Map?)?['providerOrderId'] ?? ''}'.isEmpty &&
        (wantsUidText(l['error']) ||
            needsUid(lineServer(l), '${l['serviceName'] ?? ''}') && '${l['uid'] ?? ''}'.isEmpty && ownUid('${l['link'] ?? ''}').isEmpty))
      l,
];

/// Hỏi UID cho từng link của [uidLines]. Trả {mã dòng: UID}; null = Văn bấm Huỷ. [pressed] = {link: UID} Văn vừa bấm dùng, khỏi hỏi lại.
Future<Map<String, String>?> askUids(BuildContext context, List<Map> lines, {Map<String, String> pressed = const {}}) async {
  final need = uidLines(lines), got = <String, String>{};
  for (final l in {for (final l in need) '${l['link'] ?? ''}'}) {
    if (!context.mounted) return null;
    final v = pressed[l] ?? await _uidDialog(context, l);
    if (v == null) return null;
    got[l] = v;
    if (v != l) uidCache[l] = uidPicked[l] = v; // tin gửi khách cũng ghi đúng UID này
  }
  // Dùng UID cho máy chủ chưa được nhớ là cần UID: nhớ luôn, đơn sau app tự điền UID.
  final fresh = {for (final l in need) if (got['${l['link'] ?? ''}'] != '${l['link'] ?? ''}' && !needsUid(lineServer(l), '${l['serviceName'] ?? ''}')) lineServer(l)};
  if (fresh.isNotEmpty) await setNeedsUid(fresh, true);
  return {for (final l in need) '${l['id']}': got['${l['link'] ?? ''}']!};
}

/// Hộp nhập UID: Lấy UID (tự điền) hoặc dán tay → Mở thử → Dùng UID này. Trả UID, hoặc chính [link] khi Văn chọn gửi link; null = huỷ.
Future<String?> _uidDialog(BuildContext context, String link) {
  final had = uidPicked[link] ?? linkUid(link), c = TextEditingController(text: had);
  var note = had.isEmpty || had != linkUid(link) ? '' : 'Số này có sẵn trong link. Bấm Mở thử nếu muốn xem lại.', busy = false;
  var auto = had.isEmpty; // mở hộp là tự lấy luôn, khỏi bấm
  return bsDialog<String>(
    context: context,
    builder: (d) => StatefulBuilder(
      builder: (d, set) {
        final id = linkUid(c.text);
        Future<void> get() async {
          set(() => (busy, note) = (true, 'Đang lấy UID…'));
          final v = await fetchUid(link);
          if (!d.mounted) return;
          set(() {
            busy = false;
            if (c.text.trim().isNotEmpty && c.text != had) return; // Văn đã dán số trong lúc chờ
            if (v.isNotEmpty) c.text = v;
            note = v.isEmpty ? 'Chưa tự lấy được UID của link này, dán tay giúp nhé.' : 'Bấm Mở thử xem đúng người, đúng bài chưa.';
          });
        }

        if (auto) {
          auto = false;
          WidgetsBinding.instance.addPostFrameCallback((_) => d.mounted ? get() : null);
        }
        return AlertDialog(
          title: const Text('Máy chủ này cần UID'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(link, style: const TextStyle(fontSize: 13)),
                const SizedBox(height: 12),
                TextField(
                  controller: c,
                  keyboardType: TextInputType.url,
                  onChanged: (_) => set(() => busy ? null : note = ''),
                  decoration: InputDecoration(
                    hintText: 'Dán UID (dãy số)',
                    suffixIcon: CopyPaste(c, onChanged: (_) => set(() => busy ? null : note = '')),
                  ),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton.icon(
                      onPressed: busy ? null : get,
                      icon: const Icon(Icons.search, size: 16),
                      label: const Text('Lấy UID'),
                    ),
                    TextButton.icon(
                      onPressed: id.isEmpty ? null : () => openUid(id),
                      icon: const Icon(Icons.open_in_new, size: 16),
                      label: const Text('Mở thử'),
                    ),
                    TextButton.icon(
                      onPressed: () => Clipboard.setData(ClipboardData(text: link)),
                      icon: const Icon(Icons.copy, size: 16),
                      label: const Text('Chép link'),
                    ),
                  ],
                ),
                if (note.isNotEmpty) Text(note, style: const TextStyle(fontSize: 13, color: Bs.text2)),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Huỷ')),
            TextButton(onPressed: () => Navigator.pop(d, link), child: const Text('Vẫn gửi link')),
            FilledButton(onPressed: id.isEmpty ? null : () => Navigator.pop(d, id), child: const Text('Dùng UID này')),
          ],
        );
      },
    ),
  );
}

/// Lấy UID cho các dòng để hiện cho khách (trường 'uidShow'; không dùng để tạo đơn). Tối đa 5 giây, không lấy được thì bỏ qua.
Future<void> loadUids(List<Map> lines) async {
  final links = {for (final l in lines) '${l['link'] ?? ''}'}.toList();
  Future<void> run() async {
    for (var i = 0; i < links.length; i += 5) {
      // 5 trang một lúc, đỡ bị Facebook chặn khi đơn nhiều link
      await Future.wait([
        for (final link in links.skip(i).take(5))
          viewUid(link).then((id) {
            if (id.isEmpty) return;
            for (final l in lines.where((l) => '${l['link'] ?? ''}' == link)) {
              l['uidShow'] = id;
            }
          }),
      ]);
    }
  }

  await run().timeout(const Duration(seconds: 5), onTimeout: () {});
}

/// "🆔 UID: <dãy số>", dòng dưới là link mở UID đó, cho từng link (không trùng). Messenger tự biến link thành bấm được.
List<String> uidRows(List<Map> lines) => {
  for (final l in lines)
    if ([l['uid'], l['uidShow'], linkUid('${l['link'] ?? ''}')].map((v) => '${v ?? ''}').where(RegExp(r'^\d{5,30}$').hasMatch).firstOrNull case final id?)
      '🆔 UID: $id\n👉 Mở: ${uidUrl(id)}',
}.toList();

String uidUrl(String id) => 'https://www.facebook.com/$id';

/// Link Facebook → hiện dòng UID bên dưới lúc tạo đơn.
bool isFbLink(String link) => link.startsWith('http') && (switch (_uri(link)) { final u? => _isFb(u), _ => false });

/// Dòng "UID: …" dưới link lúc tạo đơn: tự lấy khi chọn / gõ link, chạm để mở. Đặt key theo link để đổi link là lấy lại.
class UidLine extends StatefulWidget {
  final String link;
  final VoidCallback? onPicked; // có thì hiện nút tự điền / sửa UID; gọi sau khi Văn bấm dùng UID
  UidLine(this.link, {this.onPicked}) : super(key: ValueKey('uid$link'));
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
        final v = await viewUid(widget.link);
        if (mounted && uidPicked[widget.link] == null) setState(() => id = v);
      });
    }
  }

  Future<void> _fill() async {
    final v = await _uidDialog(context, widget.link);
    if (v == null || v == widget.link || !mounted) return;
    uidCache[widget.link] = uidPicked[widget.link] = v;
    setState(() => id = v);
    widget.onPicked!();
  }

  @override
  void dispose() {
    wait?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = id, ok = v != null && v.isNotEmpty;
    final text = InkWell(
      onTap: ok ? () => openUid(v) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(
          v == null
              ? 'Đang lấy UID…'
              : ok
              ? 'UID: $v ↗'
              : 'Chưa lấy được UID của link này',
          style: TextStyle(fontSize: 13, color: ok ? Bs.blue : Bs.text2, decoration: ok ? TextDecoration.underline : null),
        ),
      ),
    );
    if (widget.onPicked == null) return text;
    return Row(
      children: [
        Flexible(child: text),
        const SizedBox(width: 8),
        TextButton(onPressed: _fill, child: Text(ok ? 'Sửa' : 'Tự điền UID')),
      ],
    );
  }
}

/// Trình duyệt trong app: app Facebook hay bỏ qua link https và chỉ hiện Bảng feed.
Future<bool> openUid(String id) => launchUrl(Uri.parse(uidUrl(id)), mode: LaunchMode.inAppBrowserView);
