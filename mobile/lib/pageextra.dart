/// Dữ liệu Graph thêm cho màn Chi tiết Page: đánh giá (trả lời được), quảng cáo tuần này, reels (xem lượt phát, đăng reel),
/// bài người khác gắn thẻ Page, thông tin Page (sửa được).
library;

import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'api.dart';
import 'baostar.dart' show money;
import 'main.dart';
import 'msgbutton.dart' show adAccount;
import 'pageapi.dart' show uploadUnpublishedPhoto;
import 'post.dart' show withMessengerLine;

typedef Review = ({String text, String who, bool positive, int? stars, DateTime at, String story});

List<Review> parseReviews(Map r) => [
  for (final j in (r['data'] as List? ?? const []).whereType<Map>())
    (
      text: '${j['review_text'] ?? ''}'.trim(),
      who: '${j['reviewer'] is Map ? j['reviewer']['name'] ?? '' : ''}',
      positive: j['recommendation_type'] != 'negative',
      stars: (j['rating'] as num?)?.toInt(),
      at: DateTime.tryParse('${j['created_time'] ?? ''}')?.toLocal() ?? DateTime(2000),
      story: '${j['open_graph_story'] is Map ? j['open_graph_story']['id'] ?? '' : ''}',
    ),
];

Future<List<Review>> loadReviews(FbPage p) async => parseReviews(
  await fbGet('/${p.id}/ratings', p.token, {
    'fields': 'created_time,recommendation_type,review_text,rating,reviewer{name},open_graph_story{id}',
    'limit': '10',
  }),
);

/// Trả lời đánh giá = bình luận vào bài đánh giá (open_graph_story) bằng tên Page.
Future<void> replyReview(FbPage p, Review r, String text) => fbPost('/${r.story}/comments', p.token, {'message': text});

typedef AdWeek = ({String name, String status, double spend, int reach, int messages});

/// Quảng cáo của Page [pageId] trong tài khoản quảng cáo, kèm số tuần này (tuần bắt đầu Chủ nhật như Business Suite).
/// Bỏ quảng cáo đã tắt mà tuần này không tiêu đồng nào.
List<AdWeek> parseAdsWeek(Map r, String pageId) {
  final out = <AdWeek>[];
  for (final j in (r['data'] as List? ?? const []).whereType<Map>()) {
    final c = j['creative'] is Map ? j['creative'] as Map : const {};
    final spec = c['object_story_spec'] is Map ? c['object_story_spec'] as Map : const {};
    if (!'${c['effective_object_story_id'] ?? ''}'.startsWith('${pageId}_') && '${spec['page_id'] ?? ''}' != pageId) continue;
    final ins = j['insights'] is Map && j['insights']['data'] is List && (j['insights']['data'] as List).isNotEmpty
        ? (j['insights']['data'] as List).first as Map
        : const {};
    var messages = 0;
    for (final a in (ins['actions'] as List? ?? const []).whereType<Map>()) {
      if (a['action_type'] == 'onsite_conversion.messaging_conversation_started_7d') messages = int.tryParse('${a['value']}') ?? 0;
    }
    final spend = double.tryParse('${ins['spend'] ?? 0}') ?? 0, status = '${j['effective_status'] ?? ''}';
    if (spend <= 0 && status != 'ACTIVE') continue;
    out.add((name: '${j['name'] ?? ''}', status: status, spend: spend, reach: int.tryParse('${ins['reach'] ?? 0}') ?? 0, messages: messages));
  }
  return out..sort((a, b) => b.spend.compareTo(a.spend));
}

Future<({List<AdWeek> ads, String currency})> loadAdsWeek(FbPage p) async {
  final t = session.token ?? '', act = await adAccount(t);
  final r = await fbGet('/$act/ads', t, {
    'fields':
        'name,effective_status,creative{effective_object_story_id,object_story_spec},insights.date_preset(this_week_sun_today){spend,reach,actions}',
    'limit': '200',
  });
  final cur = await fbGet('/$act', t, {'fields': 'currency'}).then((a) => '${a['currency'] ?? ''}', onError: (_) => '');
  return (ads: parseAdsWeek(r, p.id), currency: cur);
}

String spendText(double v, String currency) => currency.isEmpty || currency == 'VND' ? money(v) : '${v.toStringAsFixed(2)} $currency';

typedef Reel = ({String id, String text, DateTime at, int plays, int viewers, String link});

int _videoMetric(Map j, String name) {
  for (final m in ((j['video_insights'] is Map ? j['video_insights']['data'] : null) as List? ?? const []).whereType<Map>()) {
    final v = m['values'] is List && (m['values'] as List).isNotEmpty ? (m['values'] as List).first : null;
    if (m['name'] == name && v is Map && v['value'] is num) return (v['value'] as num).toInt();
  }
  return -1;
}

List<Reel> parseReels(Map r) => [
  for (final j in (r['data'] as List? ?? const []).whereType<Map>())
    (
      id: '${j['id'] ?? ''}',
      text: '${j['description'] ?? ''}'.trim(),
      at: graphTime(j['created_time'] ?? j['updated_time']) ?? DateTime(2000),
      plays: _videoMetric(j, 'blue_reels_play_count'),
      viewers: _videoMetric(j, 'post_impressions_unique'),
      link: '${j['permalink_url'] ?? ''}'.isEmpty
          ? 'https://www.facebook.com/reel/${j['id']}'
          : '${j['permalink_url']}'.startsWith('http')
          ? '${j['permalink_url']}'
          : 'https://www.facebook.com${j['permalink_url']}',
    ),
];

/// Reel gần đây của Page kèm lượt phát; Page không cho đọc số (thiếu quyền) thì đọc lại không kèm số (-1).
Future<List<Reel>> loadReels(FbPage p) async {
  const base = 'id,description,created_time,updated_time,permalink_url';
  for (final f in ['$base,video_insights.metric(blue_reels_play_count,post_impressions_unique)', base]) {
    try {
      return parseReels(await fbGet('/${p.id}/video_reels', p.token, {'fields': f, 'limit': '10'}));
    } on ApiError catch (e) {
      if (e.tokenExpired || f == base) rethrow;
    }
  }
  return const [];
}

/// Đăng reel (video dọc 3–90 giây) lên Page: khởi tạo, tải tệp lên rupload, rồi đăng. Trả mã video.
Future<String> publishReel(FbPage p, Uint8List bytes, String text) =>
    _uploadVideo(p, 'video_reels', bytes, {'video_state': 'PUBLISHED', 'description': withMessengerLine(p.id, text)});

/// Đăng tin (story) video lên Page: video dọc, 3–60 giây. Cùng cách tải lên như reel.
Future<String> publishVideoStory(FbPage p, Uint8List bytes) => _uploadVideo(p, 'video_stories', bytes, const {});

/// Tải video kiểu "start → rupload → finish" (reel và tin video dùng chung).
Future<String> _uploadVideo(FbPage p, String edge, Uint8List bytes, Map<String, String> finish) async {
  final start = await fbPost('/${p.id}/$edge', p.token, {'upload_phase': 'start'});
  final id = '${start['video_id'] ?? ''}';
  if (id.isEmpty) throw ApiError('Facebook không trả mã video.');
  final up = await client
      .post(
        Uri.parse('https://rupload.facebook.com/video-upload/${graph.split('/').last}/$id'),
        headers: {'Authorization': 'OAuth ${p.token}', 'offset': '0', 'file_size': '${bytes.length}', 'content-type': 'application/octet-stream'},
        body: bytes,
      )
      .timeout(const Duration(minutes: 5));
  graphResult(up);
  await fbPost('/${p.id}/$edge', p.token, {'upload_phase': 'finish', 'video_id': id, ...finish});
  return id;
}

typedef Tagged = ({String who, String text, DateTime at, String link});

List<Tagged> parseTagged(Map r) => [
  for (final j in (r['data'] as List? ?? const []).whereType<Map>())
    (
      who: '${j['from'] is Map ? j['from']['name'] ?? '' : ''}',
      text: '${j['message'] ?? ''}'.trim(),
      at: DateTime.tryParse('${j['created_time'] ?? ''}')?.toLocal() ?? DateTime(2000),
      link: '${j['permalink_url'] ?? ''}'.isNotEmpty ? '${j['permalink_url']}' : 'https://www.facebook.com/${j['id']}',
    ),
];

/// Bài người khác gắn thẻ / nhắc tới Page (cần quyền pages_read_user_content).
Future<List<Tagged>> loadTagged(FbPage p) async =>
    parseTagged(await fbGet('/${p.id}/tagged', p.token, {'fields': 'id,message,from{name},created_time,permalink_url', 'limit': '10'}));

/// Thông tin Page sửa được trong app: giới thiệu, điện thoại, website.
const pageInfoFields = {'about': 'Giới thiệu', 'phone': 'Số điện thoại', 'website': 'Website'};

Future<Map<String, String>> loadPageInfo(FbPage p) async {
  final r = await fbGet('/${p.id}', p.token, {'fields': pageInfoFields.keys.join(',')});
  return {for (final k in pageInfoFields.keys) k: '${r[k] ?? ''}'};
}

/// Chỉ gửi ô đã đổi (Facebook từ chối cả lần sửa nếu một ô không hợp lệ).
Future<void> savePageInfo(FbPage p, Map<String, String> old, Map<String, String> now) async {
  final changed = {for (final k in now.keys) if (now[k]!.trim() != (old[k] ?? '').trim()) k: now[k]!.trim()};
  if (changed.isNotEmpty) await fbPost('/${p.id}', p.token, changed);
}

/// Số liệu sâu một bài: lượt bấm theo loại (link, ảnh, khác) và cảm xúc theo loại. Chỉ số Facebook bỏ thì bỏ qua.
Future<({Map<String, int> clicks, Map<String, int> reactions})> loadPostDetail(PagePost p) async {
  Future<Map<String, int>> metric(String name) => fbGet('/${p.id}/insights', p.page.token, {'metric': name}).then((r) {
    final d = (r['data'] as List? ?? const []).whereType<Map>().firstOrNull;
    final v = d?['values'] is List && (d!['values'] as List).isNotEmpty ? (d['values'] as List).first['value'] : null;
    return {for (final e in (v is Map ? v.entries : const <MapEntry>[])) '${e.key}': (e.value as num? ?? 0).toInt()};
  }, onError: (_) => <String, int>{});
  final c = metric('post_clicks_by_type'), re = metric('post_reactions_by_type_total');
  return (clicks: await c, reactions: await re);
}

const reactionNames = {'like': '👍 Thích', 'love': '❤️ Yêu thích', 'care': '🥰 Thương thương', 'haha': '😆 Haha', 'wow': '😮 Wow', 'sorry': '😢 Buồn', 'anger': '😡 Phẫn nộ'};
const clickNames = {'link clicks': 'Bấm vào link', 'photo view': 'Xem ảnh', 'video play': 'Phát video', 'other clicks': 'Bấm khác'};

/// Chặn người trên Page (không bình luận, nhắn tin, thích được nữa): bình luận dùng mã người dùng, tin nhắn dùng PSID.
Future<void> blockOnPage(FbPage p, {String? userId, String? psid}) async {
  final r = await fbPost('/${p.id}/blocked', p.token, {
    if (userId != null) 'user': [userId],
    if (psid != null) 'psid': [psid],
  });
  if (r.values.any((v) => v == false)) throw ApiError('Facebook không chặn được người này.');
}

/// Đổi ảnh đại diện Page: tải ảnh lên (chưa đăng) rồi đặt làm ảnh đại diện.
Future<void> setPagePicture(FbPage p, List<int> bytes, String filename) async {
  final photo = await uploadUnpublishedPhoto(p, bytes, filename);
  await fbPost('/${p.id}/picture', p.token, {'photo': photo});
}

/// Đổi ảnh bìa Page, không đăng tin "đã cập nhật ảnh bìa" lên bảng tin.
Future<void> setPageCover(FbPage p, List<int> bytes, String filename) async {
  final photo = await uploadUnpublishedPhoto(p, bytes, filename);
  await fbPost('/${p.id}', p.token, {'cover': photo, 'no_feed_story': true});
}

/// Đăng video thường (dài, không phải reel) lên Page; đọc tệp thẳng từ máy, không nạp cả video vào bộ nhớ. Trả mã video.
Future<String> publishVideo(FbPage p, String path, String text) async {
  final req = http.MultipartRequest('POST', Uri.parse('${graph.replaceFirst('graph.', 'graph-video.')}/${p.id}/videos').replace(queryParameters: {'access_token': p.token}))
    ..fields['description'] = withMessengerLine(p.id, text)
    ..files.add(await http.MultipartFile.fromPath('source', path));
  final j = graphResult(await http.Response.fromStream(await client.send(req).timeout(const Duration(minutes: 15))));
  return '${j['id'] ?? ''}';
}

typedef Live = ({String id, String title, String status, DateTime at, int liveViews, int views, int comments, String link});

String _fbLink(Object? u, String fallback) {
  final s = '${u ?? ''}';
  return s.isEmpty ? fallback : (s.startsWith('http') ? s : 'https://www.facebook.com$s');
}

List<Live> parseLives(Map r) => [
  for (final j in (r['data'] as List? ?? const []).whereType<Map>())
    (
      id: '${j['id'] ?? ''}',
      title: '${j['title'] ?? ''}'.trim().isNotEmpty ? '${j['title']}'.trim() : '${j['description'] ?? ''}'.trim(),
      status: '${j['status'] ?? ''}',
      at: graphTime(j['broadcast_start_time'] ?? j['planned_start_time'] ?? j['creation_time']) ?? DateTime(2000), // Live đã hẹn: giờ hẹn phát
      liveViews: j['live_views'] is num ? (j['live_views'] as num).toInt() : -1,
      views: j['video'] is Map ? _videoMetric(j['video'] as Map, 'total_video_views') : -1,
      comments: j['comments'] is Map && j['comments']['summary'] is Map && j['comments']['summary']['total_count'] is num
          ? (j['comments']['summary']['total_count'] as num).toInt()
          : -1,
      link: _fbLink(j['permalink_url'], 'https://www.facebook.com/${j['id']}'),
    ),
];

/// Video Live của Page (đang phát, đã phát, đã hẹn) kèm người đang xem, lượt xem sau khi phát và số bình luận.
/// Facebook không cho đọc số lượt xem video thì đọc lại không kèm (-1).
Future<List<Live>> loadLives(FbPage p) async {
  const base = 'id,title,description,status,live_views,creation_time,broadcast_start_time,planned_start_time,permalink_url,comments.limit(0).summary(true)';
  for (final f in ['$base,video{video_insights.metric(total_video_views)}', base]) {
    try {
      return parseLives(await fbGet('/${p.id}/live_videos', p.token, {'fields': f, 'limit': '10'}));
    } on ApiError catch (e) {
      if (e.tokenExpired || f == base) rethrow;
    }
  }
  return const [];
}

String liveStatus(String s) => switch (s) {
  'LIVE' => '🔴 Đang phát',
  'VOD' => 'Đã phát',
  'SCHEDULED_UNPUBLISHED' || 'SCHEDULED_LIVE' => 'Đã hẹn',
  'UNPUBLISHED' => 'Chưa phát',
  'PROCESSING' => 'Đang xử lý',
  _ => s,
};

typedef LiveComment = ({String who, String text, DateTime at});

/// Bình luận của một video Live, mới nhất trước.
Future<List<LiveComment>> loadLiveComments(FbPage p, String liveId) async {
  final r = await fbGet('/$liveId/comments', p.token, {'fields': 'from{name},message,created_time', 'order': 'reverse_chronological', 'limit': '50'});
  return [
    for (final j in (r['data'] as List? ?? const []).whereType<Map>())
      (who: '${j['from'] is Map ? j['from']['name'] ?? '' : ''}', text: '${j['message'] ?? ''}', at: graphTime(j['created_time']) ?? DateTime(2000)),
  ];
}
