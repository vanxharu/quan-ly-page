// Bài có nút "Gửi tin nhắn" thật qua tài khoản quảng cáo (giống bản PC, js/core.js graphMessengerPost):
// tải ảnh lên tài khoản quảng cáo → tạo mẫu quảng cáo có nút MESSAGE_PAGE → Facebook tạo bài ẩn trên Page →
// đăng ngay (is_published) hoặc nhờ máy chủ bot đăng đúng giờ (Facebook không cho hẹn giờ loại bài ẩn này).
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

/// Không làm được bài có nút (thiếu quyền, chưa có tài khoản quảng cáo…): bài chưa được tạo, đăng cách cũ được.
class ButtonUnavailable implements Exception {
  final String message;
  ButtonUnavailable(this.message);
  @override
  String toString() => message;
}

const messengerCtaLink = 'https://fb.com/messenger_doc/';

/// Nội dung mẫu quảng cáo cho bài có nút Gửi tin nhắn (ảnh qua [imageHash], bài chữ thì không có ảnh).
Map<String, dynamic> messengerCreative(String pageId, String text, {String? imageHash, DateTime? now}) => {
  'name': 'Quan ly Page ${(now ?? DateTime.now()).toUtc().toIso8601String()}',
  'object_story_spec': {
    'page_id': pageId,
    'link_data': {
      if (imageHash != null) 'image_hash': imageHash,
      'link': messengerCtaLink,
      'message': text,
      'call_to_action': {
        'type': 'MESSAGE_PAGE',
        'value': {'app_destination': 'MESSENGER'},
      },
    },
  },
};

/// Tài khoản quảng cáo dùng tạo bài có nút: nhớ lần trước, không thì lấy tài khoản đang hoạt động đầu tiên.
Future<String> adAccount(String userToken) async {
  final prefs = await SharedPreferences.getInstance();
  final saved = prefs.getString('adAccountId') ?? '';
  if (saved.isNotEmpty) return saved;
  final list = ((await fbGet('/me/adaccounts', userToken, {'fields': 'id,account_status', 'limit': '50'}))['data'] as List? ?? []).whereType<Map>().toList();
  final acc = list.where((a) => a['account_status'] == 1).firstOrNull ?? list.firstOrNull;
  if (acc == null) {
    throw ButtonUnavailable('Tài khoản Facebook chưa có tài khoản quảng cáo. Tạo một tài khoản ở business.facebook.com (không cần nạp tiền) để gắn nút.');
  }
  await prefs.setString('adAccountId', '${acc['id']}');
  return '${acc['id']}';
}

Future<void> forgetAdAccount() async => (await SharedPreferences.getInstance()).remove('adAccountId');

final _granted = <String, bool>{};

/// Tạo bài có nút Gửi tin nhắn. [at] = null: đăng ngay; có giờ: máy chủ bot đăng đúng giờ. Trả mã bài.
/// Lỗi trước khi bài lên ([ButtonUnavailable] hoặc lỗi Facebook ở các bước chuẩn bị) thì chưa có bài nào công khai.
Future<String> publishWithButton(
  FbPage p,
  String userToken,
  String text, {
  List<int>? image,
  String filename = 'bai-viet.jpg',
  DateTime? at,
  Duration poll = const Duration(seconds: 3),
}) async {
  final story = await _prepare(p, userToken, text, image, filename, poll);
  if (at == null) {
    // Bước cuối: lỗi ở đây có thể bài đã lên rồi, nên báo lỗi chứ không đăng lại cách khác (tránh 2 bài).
    // Rớt mạng ở bước này: bật lại đúng bài này (bật 2 lần vô hại), không để người dùng bấm Đăng lại tạo bài có nút thứ hai.
    try {
      await fbPost('/$story', p.token, {'is_published': true});
    } catch (e) {
      if (!isNetworkError(e)) rethrow;
      try {
        await fbPost('/$story', p.token, {'is_published': true});
      } catch (e2) {
        if (!isNetworkError(e2)) rethrow;
        throw PostUncertain();
      }
    }
    return story;
  }
  await serverSchedule(p, userToken, story, at);
  return story;
}

/// Máy chủ bot đang khoá thì không ai đăng bài hẹn: báo ngay, khỏi tải ảnh, tạo bài ẩn rồi xoá (cả phút mỗi bài).
/// Hỏi lại máy chủ một lần vì có thể vừa mở.
Future<void> checkSchedulable(String userToken) async {
  if (!serverLocked.value) return;
  try {
    await server('post_schedule', {'userToken': userToken, 'op': 'list'});
  } on ApiError catch (e) {
    if (e.locked) throw ApiError('Máy chủ bot đang khoá nên chưa hẹn giờ được. Bỏ giờ hẹn để đăng ngay, hoặc hẹn lại khi máy chủ mở.', 402);
  } catch (_) {}
}

/// Nhờ máy chủ bot đăng bài ẩn (chưa đăng) [story] lúc [at]: mọi bài hẹn giờ của app đi đường này, không dùng lịch Facebook.
/// Máy chủ không nhận thì xoá bài ẩn rồi báo lỗi, để bấm hẹn lại không ra 2 bài.
Future<void> serverSchedule(FbPage p, String userToken, String story, DateTime at) async {
  _rows = null;
  try {
    await server('post_schedule', {'userToken': userToken, 'op': 'add', 'pageId': p.id, 'postId': story, 'at': at.toUtc().toIso8601String()});
  } on ApiError catch (e) {
    if (e.tokenExpired) rethrow;
    // Máy chủ đã trả lời là không nhận: bài ẩn chưa ai thấy, xoá đi rồi báo.
    await fbDelete('/$story', p.token).catchError((_) => <String, dynamic>{});
    throw ButtonUnavailable('Máy chủ bot chưa nhận lịch đăng ($e).');
  } catch (e) {
    // Rớt mạng / hết giờ chờ: máy chủ có thể ĐÃ nhận lịch. Hỏi lại danh sách trước khi hẹn cách khác (tránh 2 bài).
    final rows = await server('post_schedule', {'userToken': userToken, 'op': 'list'}).catchError((_) => <String, dynamic>{});
    final list = rows['posts'];
    if (list is! List) throw Exception('Mất kết nối khi gửi lịch cho máy chủ bot, chưa rõ đã hẹn được chưa. Xem mục Bài đã lên lịch trước khi hẹn lại.');
    final ok = list.whereType<Map>().any((r) => '${r['postId'] ?? r['post_id'] ?? r['id']}' == story);
    if (!ok) {
      // Máy chủ chậm có thể ghi lịch SAU lần hỏi này: xoá bài ẩn trên Facebook rồi mới hẹn cách thường (đến giờ máy chủ
      // không còn bài để đăng → không ra 2 bài). Xoá không được thì báo lỗi, không hẹn thêm.
      try {
        await fbDelete('/$story', p.token);
      } catch (_) {
        throw Exception('Mất kết nối khi gửi lịch cho máy chủ bot, chưa rõ đã hẹn được chưa. Xem mục Bài đã lên lịch trước khi hẹn lại.');
      }
      throw ButtonUnavailable('Máy chủ bot chưa nhận lịch đăng ($e).');
    }
  }
}

({String token, DateTime at, Future<List<Map>> rows})? _rows;

/// Lịch bài hẹn trên máy chủ bot (bài chờ đăng + bài đăng lỗi) của mọi Page của tài khoản. Nhớ 20 giây để
/// Tổng quan tải nhiều Page cùng lúc chỉ hỏi máy chủ một lần.
Future<List<Map>> serverScheduleRows(String userToken) {
  final c = _rows;
  if (c != null && c.token == userToken && DateTime.now().difference(c.at) < const Duration(seconds: 20)) return c.rows;
  final rows = userToken.isEmpty
      ? Future.value(<Map>[])
      : server('post_schedule', {'userToken': userToken, 'op': 'list'}).then((r) => (r['posts'] as List? ?? []).whereType<Map>().toList());
  _rows = (token: userToken, at: DateTime.now(), rows: rows);
  rows.catchError((_) {
    if (identical(_rows?.rows, rows)) _rows = null;
    return <Map>[];
  });
  return rows;
}

/// Giờ các bài đang chờ đăng trên máy chủ, theo mã Page.
Future<Map<String, List<DateTime>>> bookedTimes(String userToken) async {
  final m = <String, List<DateTime>>{};
  for (final r in await serverScheduleRows(userToken)) {
    final t = DateTime.tryParse('${r['publish_at']}');
    if (r['status'] == 'pending' && t != null) (m['${r['page_id']}'] ??= []).add(t.toLocal());
  }
  return m;
}

/// Các bước chuẩn bị (chưa có gì công khai): lỗi nào cũng thành [ButtonUnavailable], trừ token hết hạn.
Future<String> _prepare(FbPage p, String userToken, String text, List<int>? image, String filename, Duration poll) async {
  try {
    return await _story(p, userToken, text, image, filename, poll);
  } on ButtonUnavailable {
    rethrow;
  } on ApiError catch (e) {
    if (e.tokenExpired) rethrow;
    // Tài khoản quảng cáo nhớ từ trước có thể không còn dùng được (đổi tài khoản Facebook, bị gỡ quyền): lần sau tìm lại.
    if (e.code != null && !rateLimitCodes.contains(e.code)) await forgetAdAccount();
    throw ButtonUnavailable('Facebook chưa tạo được bài có nút (${e.message}).');
  } catch (e) {
    throw ButtonUnavailable('Chưa tạo được bài có nút ($e).');
  }
}

Future<String> _story(FbPage p, String userToken, String text, List<int>? image, String filename, Duration poll) async {
  if (userToken.isEmpty) throw ButtonUnavailable('Đăng nhập Facebook lại để gắn nút Gửi tin nhắn.');
  _granted[userToken] ??= await fbGet(
    '/me/permissions',
    userToken,
  ).then((r) => (r['data'] as List? ?? []).any((x) => x is Map && x['permission'] == 'ads_management' && x['status'] == 'granted')).catchError((_) => true);
  if (_granted[userToken] != true) {
    throw ButtonUnavailable('Chưa cấp quyền quảng cáo (ads_management): vào Cài đặt › Đăng xuất rồi đăng nhập Facebook lại để gắn nút.');
  }
  final act = await adAccount(userToken);
  String? hash;
  if (image != null) {
    final req = http.MultipartRequest('POST', Uri.parse('$graph/$act/adimages').replace(queryParameters: {'access_token': userToken}))
      ..files.add(http.MultipartFile.fromBytes('filename', image, filename: filename));
    final j = graphResult(await http.Response.fromStream(await client.send(req).timeout(const Duration(seconds: 90))));
    final imgs = j['images'];
    hash = imgs is Map && imgs.isNotEmpty ? '${(imgs.values.first as Map)['hash'] ?? ''}' : '';
    if (hash.isEmpty) throw ButtonUnavailable('Facebook chưa nhận ảnh cho bài có nút Gửi tin nhắn.');
  }
  final creative = await fbPost('/$act/adcreatives', userToken, messengerCreative(p.id, text, imageHash: hash));
  // Facebook thường mất 10–60 giây mới tạo xong bài từ mẫu quảng cáo: hỏi dày lúc đầu, chờ tối đa ~90 giây.
  var story = '';
  for (var i = 0; i < 40 && story.isEmpty; i++) {
    if (i > 0) await Future.delayed(i <= 15 ? poll ~/ 3 : poll);
    story = '${(await fbGet('/${creative['id']}', userToken, {'fields': 'effective_object_story_id'}))['effective_object_story_id'] ?? ''}';
  }
  if (story.isEmpty) throw ButtonUnavailable('Facebook chưa tạo xong bài có nút Gửi tin nhắn.');
  return story;
}

/// Bài hẹn giờ của app: máy chủ bot giữ lịch, tới giờ đăng bài ẩn đã tạo sẵn trên Facebook.
Future<List<PagePost>> loadServerScheduled(String userToken, List<FbPage> pages) async {
  final rows = await serverScheduleRows(userToken);
  final byId = {for (final p in pages) p.id: p};
  final out = <PagePost>[];
  await Future.wait([
    for (final r in rows)
      if (byId[r['page_id']] case final page?)
        fbGet('/${r['post_id']}', page.token, {
          'fields': 'id,message,full_picture,permalink_url',
        }).catchError((_) => <String, dynamic>{'id': r['post_id']}).then((j) => out.add(serverPost(page, r, j))),
  ]);
  out.sort((a, b) => a.at.compareTo(b.at));
  return out;
}

/// Một dòng lịch của máy chủ + nội dung bài đọc từ Facebook.
PagePost serverPost(FbPage page, Map row, Map j) {
  final p = PagePost.fromJson(page, {...j, 'id': row['post_id']}, scheduled: true)
    ..viaServer = true
    ..serverError = row['status'] == 'error' ? '${row['error'] ?? ''}' : '';
  p.at = DateTime.tryParse('${row['publish_at']}')?.toLocal() ?? p.at;
  return p;
}

Future<void> serverReschedule(String userToken, PagePost p, DateTime at) {
  _rows = null;
  return server('post_schedule', {'userToken': userToken, 'op': 'update', 'postId': p.id, 'at': at.toUtc().toIso8601String()});
}

Future<void> serverCancel(String userToken, PagePost p) {
  _rows = null;
  return server('post_schedule', {'userToken': userToken, 'op': 'cancel', 'postId': p.id});
}

/// Xoá / huỷ một bài. Bài có nút chờ máy chủ bot đăng: bỏ lịch trên máy chủ TRƯỚC rồi mới xoá trên Facebook.
/// Làm ngược lại thì bài đã bị xoá trên Facebook (ở Business Suite, hoặc lần trước xoá xong mà bỏ lịch lỗi)
/// làm mọi lần xoá sau báo lỗi, lịch trên máy chủ không bao giờ được bỏ, bài cứ nằm mãi trong "Đã lên lịch".
Future<void> deleteOrCancelPost(String userToken, PagePost p) async {
  if (!p.viaServer) return deletePagePost(p);
  await serverCancel(userToken, p);
  try {
    await deletePagePost(p);
  } on ApiError catch (e) {
    // Lịch đã bỏ: bài ẩn chưa đăng này không bao giờ lên nữa. Facebook báo không còn bài (mã 100) = đã xoá từ trước.
    if (e.code != 100) rethrow;
  }
}
