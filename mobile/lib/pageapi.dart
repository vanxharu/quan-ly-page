import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'api.dart';
import 'main.dart' show session;
import 'msgbutton.dart' show serverScheduleRows;

/// Câu lỗi để hiện cho người dùng: không lộ access_token, lỗi mạng thành câu dễ hiểu.
/// (Tạm thời; Tech Lead sẽ hợp nhất với friendlyError trong api.dart.)
String cleanErr(Object e) => friendlyError(e);

/// Lỗi do token Page hết hạn / bị thu hồi (Graph mã 190, hoặc câu lỗi nói về access token).
bool isTokenError(Object? e) {
  if (e == null) return false;
  if (e is ApiError && e.tokenExpired) return true;
  return RegExp(r'#190|error validating access token|access token (has expired|is invalid)|session has expired|session is invalid', caseSensitive: false).hasMatch('$e');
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
  final int scheduled24h; // bài hẹn trong 24 giờ tới
  final DateTime? nextScheduled; // bài hẹn sớm nhất còn ở tương lai
  final DateTime? lastPublished;
  final String lastText;
  final int comments24h;
  final int? followers;
  final int scheduleErrors; // bài hẹn máy chủ đăng lỗi
  final bool scheduleKnown; // false: chưa đọc được lịch hẹn (rớt mạng), không được báo "chưa có bài hẹn"
  const PageStats({
    required this.scheduledCount,
    this.scheduled24h = 0,
    this.nextScheduled,
    this.lastPublished,
    this.lastText = '',
    this.comments24h = 0,
    this.followers,
    this.scheduleErrors = 0,
    this.scheduleKnown = true,
  });
}

/// Tổng hợp số liệu từ giờ các bài hẹn, các bài gần đây và số người theo dõi.
PageStats buildStats({required List<DateTime>? scheduledAt, required List<RecentPost> recent, int? followers, required DateTime now, int scheduleErrors = 0}) {
  final future = (scheduledAt ?? const <DateTime>[]).where((t) => t.isAfter(now)).toList()..sort();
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
    scheduledCount: scheduledAt?.length ?? 0,
    scheduleKnown: scheduledAt != null,
    scheduled24h: future.where((t) => !t.isAfter(now.add(const Duration(hours: 24)))).length,
    nextScheduled: future.isEmpty ? null : future.first,
    lastPublished: last?.at,
    lastText: last?.text ?? '',
    comments24h: n,
    followers: followers,
    scheduleErrors: scheduleErrors,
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
  if (s.scheduleKnown && (next == null || next.isAfter(now.add(const Duration(hours: 24))))) {
    out.add(const DashAlert(AlertKind.noSchedule, 'Chưa có bài hẹn giờ trong 24 giờ tới (hẹn ở màn Đăng bài).'));
  }
  final last = s.lastPublished;
  if (last == null || now.difference(last) >= const Duration(days: 3)) {
    out.add(DashAlert(AlertKind.stale, last == null ? 'Chưa thấy bài đăng nào.' : 'Đã ${now.difference(last).inDays} ngày chưa đăng bài.'));
  }
  if (s.scheduleErrors > 0) {
    out.add(DashAlert(AlertKind.error, '${s.scheduleErrors} bài hẹn giờ đăng lỗi: mở Bài viết › Đã lên lịch để xem lý do và đăng lại.'));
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

/// Trường cho request gộp: người theo dõi + 5 bài gần nhất (kèm giờ bình luận), một lần gọi Graph (field expansion).
const combinedStatsFields =
    'followers_count,'
    'published_posts.limit(5){id,message,created_time,comments.order(reverse_chronological).limit(50){created_time}}';

/// Giờ các bài hẹn của Page theo lịch máy chủ bot (app không đọc lịch hẹn của Facebook). Lỗi → null (không biết).
Future<List<DateTime>?> serverScheduledAt(String pageId) => serverScheduleRows(session.token ?? '')
    .then<List<DateTime>?>((rows) => [
          for (final r in rows)
            if ('${r['page_id']}' == pageId && r['status'] == 'pending')
              if (DateTime.tryParse('${r['publish_at']}') case final t?) t.toLocal(),
        ])
    .catchError((_) => null);

/// Số bài hẹn của Page mà máy chủ đăng lỗi. Lỗi tải → 0.
Future<int> serverScheduleErrors(String pageId) => serverScheduleRows(session.token ?? '')
    .then((rows) => rows.where((r) => '${r['page_id']}' == pageId && r['status'] == 'error').length)
    .catchError((_) => 0);

/// Tải số liệu một Page: thử một request gộp; Facebook từ chối (không phải lỗi token) thì tải riêng từng phần như cũ.
Future<PageStats> loadPageStats(FbPage page, {DateTime? now}) async {
  try {
    final sched = serverScheduledAt(page.id), errs = serverScheduleErrors(page.id);
    final r = await fbGet('/${page.id}', page.token, {'fields': combinedStatsFields});
    return parseCombinedStats(r, now ?? DateTime.now(), scheduled: await sched, scheduleErrors: await errs);
  } on ApiError catch (e) {
    if (isTokenError(e)) rethrow;
  }
  return loadPageStatsSeparate(page, now: now);
}

/// Cách cũ: bài hẹn + bài gần đây (bắt buộc), người theo dõi (đọc được thì có) — 3 request.
Future<PageStats> loadPageStatsSeparate(FbPage page, {DateTime? now}) async {
  final followers = pageFollowers(page).then<int?>((v) => v).catchError((_) => null);
  final sched = serverScheduledAt(page.id), errs = serverScheduleErrors(page.id);
  final recent = await loadRecentPosts(page);
  return buildStats(scheduledAt: await sched, recent: recent, followers: await followers, now: now ?? DateTime.now(), scheduleErrors: await errs);
}

/// Tổng của cả bảng tổng quan (dòng đầu màn): bài lên lịch trong 24h tới, bình luận 24h, số Page cần chú ý.
typedef DashTotals = ({int scheduled24h, int comments24h, int warnPages, int loadedPages});

/// Cộng số liệu các Page đã tải ([stats] theo id Page); Page lỗi / có cảnh báo tính vào [warnPages].
DashTotals dashTotals(Iterable<String> pageIds, Map<String, PageStats> stats, Map<String, Object> errors, DateTime now) {
  var s24 = 0, c24 = 0, warn = 0, loaded = 0;
  for (final id in {...pageIds}) {
    final s = stats[id], e = errors[id];
    if (s != null && e == null) {
      loaded++;
      s24 += s.scheduled24h;
      c24 += s.comments24h;
    }
    if (pageAlerts(e == null ? s : null, e, now).isNotEmpty) warn++;
  }
  return (scheduled24h: s24, comments24h: c24, warnPages: warn, loadedPages: loaded);
}

/// Đọc kết quả gộp `/{page}?fields=followers_count,published_posts…` thành số liệu; [scheduled] = giờ bài hẹn (máy chủ bot).
PageStats parseCombinedStats(Map r, DateTime now, {List<DateTime>? scheduled = const [], int scheduleErrors = 0}) {
  Map edge(String k) => r[k] is Map ? r[k] as Map : const {};
  return buildStats(scheduledAt: scheduled, recent: parseRecentPosts(edge('published_posts')), followers: (r['followers_count'] as num?)?.toInt(), now: now, scheduleErrors: scheduleErrors);
}

// ── Đăng nhiều ảnh trong một bài ──

/// Facebook cho tối đa 10 ảnh trong một bài (attached_media).
const maxPostImages = 10;

/// Một ảnh đã chọn để đăng.
typedef PostImage = ({Uint8List bytes, String name});

/// Thêm ảnh mới vào danh sách đang có, cắt còn [max] ảnh. Trả danh sách mới và số ảnh bị bỏ.
({List<T> list, int dropped}) addLimited<T>(List<T> current, Iterable<T> added, {int max = maxPostImages}) {
  final all = [...current, ...added];
  return all.length <= max ? (list: all, dropped: 0) : (list: all.sublist(0, max), dropped: all.length - max);
}

/// Tham số dạng form cho `POST /{page}/feed` kèm nhiều ảnh: attached_media[i]={"media_fbid":"…"} + message (+ bài ẩn khi hẹn giờ).
Map<String, String> multiPhotoFeedParams(List<String> mediaIds, String message, {DateTime? at}) => {
  'message': message,
  for (final (i, id) in mediaIds.indexed) 'attached_media[$i]': jsonEncode({'media_fbid': id}),
  if (at != null) 'published': 'false', // bài ẩn, máy chủ bot đăng đúng giờ
};

/// Tải một ảnh lên Page ở dạng chưa đăng (published=false) để gắn vào bài nhiều ảnh. Trả mã ảnh (media_fbid).
/// [scheduled]: bài hẹn giờ cần ảnh tạm (temporary=true) để Facebook giữ ảnh đến giờ đăng.
Future<String> uploadUnpublishedPhoto(
  FbPage p,
  List<int> bytes,
  String filename, {
  bool scheduled = false,
  Duration timeout = const Duration(seconds: 90),
}) async {
  final req = http.MultipartRequest('POST', Uri.parse('$graph/${p.id}/photos').replace(queryParameters: {'access_token': p.token}))
    ..fields['published'] = 'false'
    ..files.add(http.MultipartFile.fromBytes('source', bytes, filename: filename));
  if (scheduled) req.fields['temporary'] = 'true';
  final j = graphResult(await http.Response.fromStream(await client.send(req).timeout(timeout)));
  final id = '${j['id'] ?? ''}';
  if (id.isEmpty) throw ApiError('Facebook không trả mã ảnh.');
  return id;
}

/// Đăng tin (story) ảnh lên Page: tải ảnh dạng chưa đăng rồi `POST /{page}/photo_stories`. Trả mã bài tin.
Future<String> publishPhotoStory(FbPage p, List<int> bytes, String filename) async {
  final photo = await uploadUnpublishedPhoto(p, bytes, filename);
  final r = await fbPost('/${p.id}/photo_stories', p.token, {'photo_id': photo});
  return '${r['post_id'] ?? r['id'] ?? ''}';
}

/// Đăng một bài nhiều ảnh: tải từng ảnh (chưa đăng) rồi tạo bài `/{page}/feed` gắn các ảnh. [at] khác null: tạo bài ẩn
/// (người gọi nhờ máy chủ bot đăng đúng giờ, xem guardDuplicate). Trả mã bài.
Future<String> publishMultiPhotoPost(FbPage p, String message, List<PostImage> images, {DateTime? at}) async {
  final ids = <String>[];
  for (final img in images.take(maxPostImages)) {
    ids.add(await uploadUnpublishedPhoto(p, img.bytes, img.name, scheduled: at != null));
  }
  final r = await client
      .post(
        Uri.parse('$graph/${p.id}/feed').replace(queryParameters: {'access_token': p.token}),
        body: multiPhotoFeedParams(ids, message, at: at),
      )
      .timeout(const Duration(seconds: 60));
  return '${graphResult(r)['id'] ?? ''}';
}

// ── Nháp bài nhiều ảnh ──

/// Tên tệp ảnh nháp thứ [i] (0 = ảnh đầu). Ảnh đầu giữ tên cũ "post-draft.img" để nháp bản cũ (một ảnh) vẫn đọc được.
String draftImageName(int i) => i == 0 ? 'post-draft.img' : 'post-draft-${i + 1}.img';

/// Đọc các ảnh nháp trong [dir] theo thứ tự, dừng ở tệp đầu tiên không có / rỗng.
Future<List<Uint8List>> readDraftImages(Directory dir) async {
  final out = <Uint8List>[];
  for (var i = 0; i < maxPostImages; i++) {
    final f = File('${dir.path}/${draftImageName(i)}');
    if (!await f.exists()) break;
    final b = await f.readAsBytes();
    if (b.isEmpty) break;
    out.add(b);
  }
  return out;
}

/// Ghi các ảnh nháp vào [dir] và xoá các tệp ảnh nháp thừa.
Future<void> writeDraftImages(Directory dir, List<List<int>> images) async {
  for (var i = 0; i < maxPostImages; i++) {
    final f = File('${dir.path}/${draftImageName(i)}');
    if (i < images.length) {
      await f.writeAsBytes(images[i]);
    } else if (await f.exists()) {
      await f.delete();
    }
  }
}
