// Máy chủ Baostar cần UID (mã số Facebook) thay cho link: nhận ra máy chủ, hỏi UID (nút Lấy UID, Mở thử, hoặc dán tay).
// App không bao giờ tự gửi UID chưa được Văn bấm dùng: sai UID là mất tiền (Văn chốt 23/12/2026).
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

/// Dán thẳng UID vào ô link (dãy số, hoặc facebook.com/dãy số) → chính số đó; link khác → ''.
String ownUid(String link) => RegExp(r'^(?:https?://(?:www\.|m\.)?facebook\.com/)?(\d{5,30})/?$').firstMatch(link.trim())?.group(1) ?? '';

/// UID đã lấy trong lần mở app này.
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

/// Các dòng phải hỏi UID: chưa có đơn, và Baostar vừa chê vì UID, hoặc máy chủ cần UID mà dòng chưa có UID.
List<Map> uidLines(List<Map> lines) => [
  for (final l in lines)
    if ('${l['providerOrderId'] ?? (l['done'] as Map?)?['providerOrderId'] ?? ''}'.isEmpty &&
        (RegExp(r'\buid\b', caseSensitive: false).hasMatch('${l['error'] ?? ''}') ||
            needsUid(lineServer(l), '${l['serviceName'] ?? ''}') && '${l['uid'] ?? ''}'.isEmpty && ownUid('${l['link'] ?? ''}').isEmpty))
      l,
];

/// Hỏi UID cho từng link của [uidLines]. Trả {mã dòng: UID}; null = Văn bấm Huỷ.
Future<Map<String, String>?> askUids(BuildContext context, List<Map> lines) async {
  final need = uidLines(lines), got = <String, String>{};
  for (final l in {for (final l in need) '${l['link'] ?? ''}'}) {
    if (!context.mounted) return null;
    final v = await _uidDialog(context, l);
    if (v == null) return null;
    got[l] = v;
  }
  // Lỗi do máy chủ bot ghi lại: máy chủ dịch vụ này chưa được nhớ là cần UID.
  final fresh = {for (final l in need) if (!needsUid(lineServer(l), '${l['serviceName'] ?? ''}')) lineServer(l)};
  if (fresh.isNotEmpty) await setNeedsUid(fresh, true);
  return {for (final l in need) '${l['id']}': got['${l['link'] ?? ''}']!};
}

/// Hộp nhập UID: Lấy UID (tự điền) hoặc dán tay → Mở thử → Dùng UID này. Trả UID, hoặc chính [link] khi Văn chọn gửi link; null = huỷ.
Future<String?> _uidDialog(BuildContext context, String link) {
  final c = TextEditingController();
  var note = '', busy = false;
  return showDialog<String>(
    context: context,
    builder: (d) => StatefulBuilder(
      builder: (d, set) {
        final id = linkUid(c.text);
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
                  onChanged: (_) => set(() => note = ''),
                  decoration: const InputDecoration(hintText: 'Dán UID (dãy số)'),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton.icon(
                      onPressed: busy
                          ? null
                          : () async {
                              set(() => (busy, note) = (true, 'Đang lấy UID…'));
                              final v = await fetchUid(link);
                              if (!d.mounted) return;
                              set(() {
                                busy = false;
                                if (v.isNotEmpty) c.text = v;
                                note = v.isEmpty ? 'Chưa tự lấy được UID của link này, dán tay giúp nhé.' : 'Bấm Mở thử xem đúng người, đúng bài chưa.';
                              });
                            },
                      icon: const Icon(Icons.search, size: 16),
                      label: const Text('Lấy UID'),
                    ),
                    TextButton.icon(
                      // Trình duyệt trong app: app Facebook hay bỏ qua link https và chỉ hiện Bảng feed.
                      onPressed: id.isEmpty ? null : () => launchUrl(Uri.parse('https://www.facebook.com/$id'), mode: LaunchMode.inAppBrowserView),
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
            FilledButton(onPressed: busy || id.isEmpty ? null : () => Navigator.pop(d, id), child: const Text('Dùng UID này')),
          ],
        );
      },
    ),
  );
}
