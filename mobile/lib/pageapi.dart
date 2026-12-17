import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'api.dart';

/// Câu lỗi để hiện cho người dùng: không lộ access_token, lỗi mạng thành câu dễ hiểu.
/// (Tạm thời; Tech Lead sẽ hợp nhất với friendlyError trong api.dart.)
String cleanErr(Object e) {
  if (e is SocketException || e is http.ClientException || e is TimeoutException) return 'Mất kết nối mạng, thử lại.';
  return '$e'.replaceAll(RegExp(r'access_token=[^&\s]+'), 'access_token=***');
}

/// Lỗi do token Page hết hạn / bị thu hồi (Graph mã 190, hoặc câu lỗi nói về access token).
bool isTokenError(Object? e) {
  if (e == null) return false;
  if (e is ApiError && e.tokenExpired) return true;
  return RegExp(r'#190|access token|session has expired|session is invalid', caseSensitive: false).hasMatch('$e');
}

// ── Bình luận ──

/// Xoá hẳn một bình luận (Graph DELETE /{comment-id}, quyền pages_manage_engagement).
Future<void> deleteComment(FbComment c) => fbDelete('/${c.id}', c.page.token);

final _picCache = <String, Future<String>>{};

/// Ảnh đại diện người bình luận: hỏi Graph lấy URL ảnh thật (redirect=0) để URL ảnh không chứa access_token.
/// Không có / lỗi → '' (hiện chữ cái đầu). Mỗi người chỉ hỏi một lần trong phiên.
Future<String> commenterPicture(FbComment c) {
  if (c.fromId.isEmpty) return Future.value('');
  return _picCache.putIfAbsent('${c.page.id}|${c.fromId}', () async {
    try {
      final d = (await fbGet('/${c.fromId}/picture', c.page.token, {'type': 'small', 'redirect': '0'}))['data'];
      if (d is! Map || d['is_silhouette'] == true) return '';
      final url = '${d['url'] ?? ''}';
      return url.contains('access_token=') ? '' : url;
    } catch (_) {
      return '';
    }
  });
}

// ── Bảng tổng quan ──

/// "vừa xong", "25 phút trước", "3 giờ trước", "2 ngày trước", quá 7 ngày: "ngày 17/12".
String agoLabel(DateTime t, DateTime now) {
  final d = now.difference(t);
  if (d.inMinutes < 1) return 'vừa xong';
  if (d.inHours < 1) return '${d.inMinutes} phút trước';
  if (d.inDays < 1) return '${d.inHours} giờ trước';
  if (d.inDays < 7) return '${d.inDays} ngày trước';
  return 'ngày ${t.day}/${t.month}${t.year == now.year ? '' : '/${t.year}'}';
}

/// Một bài đã đăng gần đây kèm giờ các bình luận mới nhất.
typedef RecentPost = ({String id, String text, DateTime at, List<DateTime> commentTimes});

/// Đọc bài đã đăng gần nhất của Page kèm giờ bình luận (published_posts, quyền pages_read_engagement).
Future<List<RecentPost>> loadRecentPosts(FbPage page, {int limit = 5}) async {
  final r = await fbGet('/${page.id}/published_posts', page.token, {
    'fields': 'id,message,created_time,comments.order(reverse_chronological).limit(50){created_time}',
    'limit': '$limit',
  });
  return parseRecentPosts(r);
}

List<RecentPost> parseRecentPosts(Map r) => [
  for (final p in (r['data'] as List? ?? []).whereType<Map>())
    (
      id: '${p['id'] ?? ''}',
      text: '${p['message'] ?? ''}',
      at: DateTime.tryParse('${p['created_time'] ?? ''}')?.toLocal() ?? DateTime(2000),
      commentTimes: [
        for (final c in (p['comments'] is Map ? (p['comments']['data'] as List? ?? []) : []).whereType<Map>())
          if (DateTime.tryParse('${c['created_time'] ?? ''}') case final t?) t.toLocal(),
      ],
    ),
];

/// Số liệu một Page trên bảng tổng quan.
class PageStats {
  final int scheduledCount;
  final DateTime? nextScheduled; // bài hẹn sớm nhất còn ở tương lai
  final DateTime? lastPublished;
  final String lastText;
  final int comments24h;
  final int? followers;
  const PageStats({required this.scheduledCount, this.nextScheduled, this.lastPublished, this.lastText = '', this.comments24h = 0, this.followers});
}

/// Tổng hợp số liệu từ giờ các bài hẹn, các bài gần đây và số người theo dõi.
PageStats buildStats({required List<DateTime> scheduledAt, required List<RecentPost> recent, int? followers, required DateTime now}) {
  final future = scheduledAt.where((t) => t.isAfter(now)).toList()..sort();
  RecentPost? last;
  for (final p in recent) {
    if (last == null || p.at.isAfter(last.at)) last = p;
  }
  final since = now.subtract(const Duration(hours: 24));
  var n = 0;
  for (final p in recent) {
    n += p.commentTimes.where((t) => t.isAfter(since) && !t.isAfter(now)).length;
  }
  return PageStats(
    scheduledCount: scheduledAt.length,
    nextScheduled: future.isEmpty ? null : future.first,
    lastPublished: last?.at,
    lastText: last?.text ?? '',
    comments24h: n,
    followers: followers,
  );
}

enum AlertKind { token, error, noSchedule, stale }

class DashAlert {
  final AlertKind kind;
  final String text;
  const DashAlert(this.kind, this.text);
  bool get severe => kind == AlertKind.token || kind == AlertKind.error;
}

/// Cảnh báo cho một Page: lỗi token / lỗi tải, không có bài hẹn trong 24h tới, chưa đăng bài 3 ngày.
List<DashAlert> pageAlerts(PageStats? s, Object? error, DateTime now) {
  if (error != null) {
    return [
      isTokenError(error)
          ? const DashAlert(AlertKind.token, 'Token Page hết hạn hoặc bị thu hồi: đăng xuất rồi đăng nhập lại.')
          : DashAlert(AlertKind.error, 'Không tải được: ${cleanErr(error)}'),
    ];
  }
  if (s == null) return const [];
  final out = <DashAlert>[];
  final next = s.nextScheduled;
  if (next == null || next.isAfter(now.add(const Duration(hours: 24)))) {
    out.add(const DashAlert(AlertKind.noSchedule, 'Không có bài nào lên lịch trong 24 giờ tới.'));
  }
  final last = s.lastPublished;
  if (last == null || now.difference(last) >= const Duration(days: 3)) {
    out.add(DashAlert(AlertKind.stale, last == null ? 'Chưa thấy bài đăng nào.' : 'Đã ${now.difference(last).inDays} ngày chưa đăng bài.'));
  }
  return out;
}

/// Chạy [f] cho từng phần tử, tối đa [limit] việc cùng lúc. Lỗi của từng việc do [f] tự xử lý.
Future<void> runLimited<T>(Iterable<T> items, int limit, Future<void> Function(T) f) async {
  final it = items.iterator;
  Future<void> worker() async {
    while (it.moveNext()) {
      await f(it.current);
    }
  }

  await Future.wait([for (var i = 0; i < (limit < 1 ? 1 : limit); i++) worker()]);
}

/// Tải số liệu một Page: bài hẹn + bài gần đây (bắt buộc), người theo dõi (đọc được thì có).
Future<PageStats> loadPageStats(FbPage page, {DateTime? now}) async {
  final followers = pageFollowers(page).then<int?>((v) => v).catchError((_) => null);
  final r = await Future.wait([loadPagePosts(page, scheduled: true, limit: 50), loadRecentPosts(page)]);
  final sched = r[0] as List<PagePost>;
  return buildStats(scheduledAt: [for (final p in sched) p.at], recent: r[1] as List<RecentPost>, followers: await followers, now: now ?? DateTime.now());
}
