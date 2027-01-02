// Gọi Facebook Graph API, máy chủ bot (Supabase fb-admin) và API Baostar. Giống phần web (js/core.js, js/inbox.js, js/services.js).
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const graph = 'https://graph.facebook.com/v25.0';
const fbAdmin = 'https://kpzkokyndacmzuvyaxsc.supabase.co/functions/v1/fb-admin';
const supabaseKey = 'sb_publishable_MWXmQ59hooGPVZEtGaqkIA_XOvzsxlZ'; // khoá công khai, như trang web

class ApiError implements Exception {
  final String message;
  final int? code;
  final int? subcode; // error_subcode của Graph (vd 2018344: Page chưa chấp nhận Điều khoản liên hệ)
  ApiError(this.message, [this.code, this.subcode]);
  bool get tokenExpired => code == 190;

  /// Máy chủ bot bị Supabase khoá (HTTP 402): chắc chắn không máy nào ghi được kho, khác với rớt mạng.
  bool get locked => code == 402;
  @override
  String toString() => message;
}

/// Câu lỗi để hiện cho người dùng: lỗi mạng (toString của ClientException chứa cả URL kèm access_token)
/// → câu chung; chuỗi khác thì che giá trị access_token để không lộ token lên màn hình / thông báo.
String friendlyError(Object e) {
  if (e is SocketException || e is http.ClientException || e is TimeoutException) return 'Mất kết nối mạng, thử lại.';
  // Lỗi gửi tin hay gặp: nói bằng tiếng Việt việc cần làm. #200 giữ nguyên vì nhiều màn dò chữ này để mời cấp quyền.
  if (e is ApiError) {
    if (e.code == 10 && e.message.contains('outside')) return 'Đã quá 24 giờ từ tin cuối của khách, Facebook không cho nhắn. Chờ khách nhắn lại.';
    if (e.code == 551) return 'Khách này hiện không nhận được tin (đã chặn Page hoặc khoá tài khoản).';
    if (e.code == 368) return 'Facebook đang tạm chặn thao tác này của Page. Nghỉ vài giờ rồi thử lại.';
  }
  return '$e'.replaceAll(RegExp(r'access_token=[^&\s]+'), 'access_token=***');
}

/// Lỗi mạng (rớt kết nối / hết giờ chờ): không biết bên kia đã nhận yêu cầu hay chưa.
bool isNetworkError(Object e) => e is TimeoutException || e is SocketException || e is http.ClientException;

/// Rớt mạng lúc đăng ngay mà chưa thấy bài trên Page: bài có thể đã lên. Không phải [ApiError] để không bị đăng lại cách khác.
class PostUncertain implements Exception {
  final bool scheduled;
  PostUncertain({this.scheduled = false});
  @override
  String toString() => scheduled
      ? 'Mất kết nối mạng giữa chừng, bài có thể vẫn đã được hẹn. Mở Bài đã lên lịch kiểm tra trước khi hẹn lại.'
      : 'Mất kết nối mạng giữa chừng, bài có thể vẫn đã lên. Mở Bài đã đăng kiểm tra trước khi đăng lại.';
}

/// Graph mã 4/17/32/613, 80001 (Page) / 80006 (Messenger): Facebook giới hạn tần suất gọi.
const rateLimitCodes = {4, 17, 32, 613, 80001, 80006};
const rateLimitMessage = 'Facebook đang giới hạn tần suất, thử lại sau ít phút';

/// Token Facebook hết hạn / không hợp lệ giữa chừng (Graph mã 190): main.dart gán để đăng xuất, mời đăng nhập lại.
void Function()? onTokenExpired;

http.Client client = http.Client();

/// Mạng yếu làm một lời gọi treo mãi thì hộp thư không bao giờ tự tải lại: quá 20 giây là lỗi.
const httpTimeout = Duration(seconds: 20);

/// Kết nối mới tinh, không dùng lại đường truyền cũ (test thay được).
http.Client Function() freshClient = http.Client.new;

/// Đọc từ Facebook. Đường truyền cũ đã chết (vừa mở lại app, đổi Wi-Fi / 4G) → thử lại ngay bằng kết nối mới.
/// [hedge]: quá thời gian này chưa trả lời thì hỏi thêm một lượt bằng kết nối mới, lượt nào về trước lấy lượt đó.
Future<http.Response> _get(Uri url, Duration? hedge) {
  final out = Completer<http.Response>();
  Timer? timer;
  var running = 1, second = false;
  void done(http.Response r) {
    timer?.cancel();
    if (!out.isCompleted) out.complete(r);
  }

  late void Function() again;
  void fail(Object e, StackTrace s) {
    running--;
    if (!second && !out.isCompleted && e is! TimeoutException) return again();
    if (running == 0 && !out.isCompleted) out.completeError(e, s);
  }

  again = () {
    timer?.cancel();
    second = true;
    running++;
    final cl = freshClient();
    cl.get(url).timeout(httpTimeout).whenComplete(cl.close).then(done, onError: fail);
  };
  if (hedge != null) timer = Timer(hedge, again);
  client.get(url).timeout(httpTimeout).then(done, onError: fail);
  return out.future;
}

Future<Map<String, dynamic>> fbGet(String path, String token, [Map<String, String> q = const {}, Duration? hedge]) async {
  final url = path.startsWith('http') ? Uri.parse(path) : Uri.parse('$graph$path').replace(queryParameters: {...q, 'access_token': token});
  final r = await _get(url, hedge);
  if (fbUsage(r.headers) >= 75) _fbPausedUntil = DateTime.now().add(const Duration(minutes: 10));
  return _graphResult(r);
}

DateTime _fbPausedUntil = DateTime(2000);

/// Sắp chạm / đã chạm giới hạn tần suất của Facebook: việc tự hỏi định kỳ nghỉ 10 phút, chừa hạn mức cho gửi tin.
bool get fbPaused => DateTime.now().isBefore(_fbPausedUntil);

/// Phần trăm hạn mức Graph đã dùng, số cao nhất trong các tiêu đề X-App-Usage / X-Business-Use-Case-Usage.
int fbUsage(Map<String, String> headers) {
  var top = 0;
  for (final h in ['x-app-usage', 'x-page-usage', 'x-business-use-case-usage']) {
    for (final m in RegExp(r'"(?:call_count|total_time|total_cputime)"\s*:\s*(\d+)').allMatches(headers[h] ?? '')) {
      top = max(top, int.parse(m[1]!));
    }
  }
  return top;
}

Future<Map<String, dynamic>> fbPost(String path, String token, Map<String, dynamic> body) async => _graphResult(
  await client
      .post(
        Uri.parse('$graph$path').replace(queryParameters: {'access_token': token}),
        headers: {'content-type': 'application/json'},
        body: jsonEncode(body),
      )
      .timeout(httpTimeout),
);

Future<Map<String, dynamic>> fbDelete(String path, String token, [Map<String, String> q = const {}]) async =>
    _graphResult(await client.delete(Uri.parse('$graph$path').replace(queryParameters: {...q, 'access_token': token})).timeout(httpTimeout));

/// Cho tệp khác tải lên dạng multipart (đăng bài ảnh).
Map<String, dynamic> graphResult(http.Response r) => _graphResult(r);

Map<String, dynamic> _graphResult(http.Response r) {
  final j = _json(r.body);
  final e = j['error'];
  if (e is Map) {
    final code = (e['code'] as num?)?.toInt();
    final err = ApiError(rateLimitCodes.contains(code) ? rateLimitMessage : '${e['message'] ?? 'Lỗi Facebook'}', code, (e['error_subcode'] as num?)?.toInt());
    if (err.tokenExpired) onTokenExpired?.call();
    if (rateLimitCodes.contains(code)) _fbPausedUntil = DateTime.now().add(const Duration(minutes: 10));
    throw err;
  }
  if (r.statusCode >= 400) throw ApiError('Facebook trả lỗi HTTP ${r.statusCode}');
  return j;
}

Map<String, dynamic> _asMap(dynamic v) => v is Map<String, dynamic> ? v : {'data': v};

Map<String, dynamic> _json(String s) {
  try {
    return _asMap(jsonDecode(s));
  } catch (_) {
    return {};
  }
}

// Hàm ngoài cùng, không async: closure gửi sang luồng phụ chỉ mang theo đúng dữ liệu, không kéo theo trạng thái await.
Future<dynamic> _decodeOff(String s) => Isolate.run(() => jsonDecode(s));
Future<String> _encodeOff(Object d) => Isolate.run(() => jsonEncode(d));

/// Dữ liệu lớn (kho chung, danh sách máy chủ Baostar): giải mã ở luồng phụ để màn hình không khựng. Dữ liệu nhỏ làm luôn cho nhanh.
Future<dynamic> decodeJson(String s) async => s.length > 100000 ? await _decodeOff(s) : jsonDecode(s);
Future<String> encodeJsonOff(Object d) => _encodeOff(d);

/// Nhớ kết quả của hàm chỉ phụ thuộc chuỗi vào (bỏ dấu, chuẩn hoá link…): danh sách dài vẽ lại không phải tính lại từng dòng.
T Function(String) memoized<T>(T Function(String) f, {int max = 20000}) {
  final m = <String, T>{};
  return (s) {
    if (m.length >= max) m.clear();
    return m.putIfAbsent(s, () => f(s));
  };
}

class FbPage {
  final String id, name, token, picture;
  FbPage(this.id, this.name, this.token, this.picture);
}

Future<List<FbPage>> loadPages(String userToken) async {
  final out = <FbPage>[];
  String? next;
  var r = await fbGet('/me/accounts', userToken, {'fields': 'id,name,access_token,picture.width(64){url}', 'limit': '100'});
  for (var i = 0; i < 5; i++) {
    for (final p in (r['data'] as List? ?? [])) {
      out.add(FbPage('${p['id']}', '${p['name'] ?? ''}', '${p['access_token'] ?? ''}', '${p['picture']?['data']?['url'] ?? ''}'));
    }
    next = r['paging']?['next'] as String?;
    if (next == null) break;
    r = await fbGet(next, userToken);
  }
  return out;
}

class Conversation {
  final FbPage page;
  String id; // mã hội thoại Graph (t_…); rỗng khi mới chỉ có từ máy chủ bot
  String snippet, customerName, pic;
  final String customerId;
  DateTime updated;
  int unread;
  List<Message> lastFew = const []; // vài tin cuối, cũ trước (chỉ khi hỏi Facebook kèm tin)
  DateTime? lastCustomer, botPaused; // từ máy chủ bot: tin cuối của khách (giới hạn 24 giờ), bot tạm dừng tới
  Conversation(this.page, this.id, this.snippet, this.customerId, this.customerName, this.updated, this.unread, [this.pic = '']);
  String get key => '${page.id}_$customerId';

  factory Conversation.fromJson(FbPage page, Map<String, dynamic> c) {
    final people = (c['participants']?['data'] as List? ?? []).cast<Map>();
    final other = people.firstWhere((p) => '${p['id']}' != page.id, orElse: () => {});
    final few = [
      for (final m in (c['messages']?['data'] as List? ?? []).whereType<Map>().toList().reversed)
        Message('${m['message'] ?? ''}', '${m['from']?['id'] ?? ''}', DateTime.tryParse('${m['created_time']}')?.toLocal() ?? DateTime(2000), const []),
    ];
    // Facebook vẫn đếm chưa đọc sau khi trả lời qua app: tin cuối là của Page thì coi như đã đọc (như bản PC).
    final answered = few.isNotEmpty && few.last.fromId == page.id;
    return Conversation(
      page,
      '${c['id']}',
      '${c['snippet'] ?? ''}',
      '${other['id'] ?? ''}',
      '${other['name'] ?? 'Khách'}',
      DateTime.tryParse('${c['updated_time']}')?.toLocal() ?? DateTime(2000),
      answered ? 0 : (c['unread_count'] as num?)?.toInt() ?? 0,
    )
      ..lastFew = few
      ..lastCustomer = latestAt(few.where((m) => m.fromId == '${other['id']}'));
  }

  /// Hàng của bảng conversations trên máy chủ bot (hoặc bộ nhớ đệm trên máy, cùng dạng).
  factory Conversation.fromRow(FbPage page, Map r) =>
      Conversation(
          page,
          '${r['id'] ?? ''}',
          '${r['last_text'] ?? ''}',
          '${r['psid']}',
          '${r['name'] ?? ''}'.isEmpty ? 'Khách' : '${r['name']}',
          DateTime.tryParse('${r['last_at']}')?.toLocal() ?? DateTime(2000),
          (r['unread'] as num?)?.toInt() ?? 0,
          '${r['pic'] ?? ''}',
        )
        ..lastCustomer = DateTime.tryParse('${r['last_customer_at']}')?.toLocal()
        ..botPaused = DateTime.tryParse('${r['bot_paused_until']}')?.toLocal();
  Map<String, dynamic> toRow() => {
    'page_id': page.id,
    'id': id,
    'psid': customerId,
    'name': customerName,
    'pic': pic,
    'last_text': snippet,
    'last_at': updated.toUtc().toIso8601String(),
    'unread': unread,
    'last_customer_at': lastCustomer?.toUtc().toIso8601String(),
    'bot_paused_until': botPaused?.toUtc().toIso8601String(),
  };
}

/// Gộp danh sách: Graph mới hơn thì thắng phần chữ/giờ; giữ ảnh khách và mã hội thoại đã biết. Mới nhất lên đầu.
List<Conversation> mergeConversations(Iterable<Conversation> base, Iterable<Conversation> fresh) {
  final by = {for (final c in base) c.key: c};
  for (final f in fresh) {
    final o = by[f.key];
    if (o == null) {
      by[f.key] = f;
      continue;
    }
    if (f.id.isNotEmpty) o.id = f.id;
    if (f.pic.isNotEmpty) o.pic = f.pic;
    if (f.lastFew.isNotEmpty) o.lastFew = f.lastFew;
    o.lastCustomer ??= f.lastCustomer;
    if (f.lastCustomer != null) o.lastCustomer = f.lastCustomer;
    // Chỉ máy chủ bot (hàng không có mã hội thoại) biết bot đang tạm dừng hay không.
    if (f.botPaused != null || (f.lastCustomer != null && f.id.isEmpty)) o.botPaused = f.botPaused;
    if (f.customerName != 'Khách') o.customerName = f.customerName;
    if (!f.updated.isBefore(o.updated)) {
      // Cùng mốc giờ = không có tin mới: giữ số chưa đọc đã xoá khi mở hội thoại.
      o.unread = f.updated.isAfter(o.updated) ? f.unread : min(o.unread, f.unread);
      o.snippet = f.snippet;
      o.updated = f.updated;
    }
  }
  return by.values.toList()..sort((a, b) => b.updated.compareTo(a.updated));
}

/// Dấu vân tay những gì hộp thư hiện (thứ tự, chữ, giờ, chưa đọc, ảnh…): giống nhau = khỏi vẽ lại.
String convSignature(Iterable<Conversation> list) => [
  for (final c in list)
    '${c.key}|${c.id}|${c.customerName}|${c.snippet}|${c.updated.microsecondsSinceEpoch}|${c.unread}|${c.pic}|${c.lastCustomer}|${c.botPaused}',
].join('\n');

/// Hộp thư từ máy chủ bot: một lời gọi cho mọi Page (chỉ Page đã "Kết nối Page" với máy chủ).
/// [since]: chỉ lấy hội thoại có tin từ mốc này (hỏi định kỳ, khỏi tải lại cả 300 hội thoại).
Future<List<Conversation>> serverConversations(String userToken, List<FbPage> pages, {DateTime? since}) async {
  final byId = {for (final p in pages) p.id: p};
  final rows = (await server('inbox', {'userToken': userToken, 'since': ?since?.toUtc().toIso8601String()}))['conversations'] as List? ?? [];
  return [
    for (final r in rows.whereType<Map>())
      if (byId['${r['page_id']}'] != null) Conversation.fromRow(byId['${r['page_id']}']!, r),
  ];
}

/// Tin nhắn từ máy chủ bot + mốc khách đã xem (readAt) và lần cuối khách nhắn (đã nhận tin trước đó).
Future<({List<Message> messages, DateTime? readAt, DateTime? lastCustomer, DateTime? deliveredAt})> serverMessages(String userToken, Conversation c, {DateTime? last}) async {
  // last: giờ tin cuối đã có; máy chủ không có tin mới hơn thì trả danh sách rỗng.
  final j = await server('inbox', {'userToken': userToken, 'pageId': c.page.id, 'psid': c.customerId, 'last': ?last?.toUtc().toIso8601String()});
  final rows = j['messages'] as List? ?? [];
  return (
    messages: [
      for (final r in rows.whereType<Map>().toList().reversed)
        Message(
          '${r['text'] ?? ''}',
          r['from_page'] == true ? c.page.id : c.customerId,
          DateTime.tryParse('${r['created_at']}')?.toLocal() ?? DateTime(2000),
          const [],
        ),
    ],
    readAt: DateTime.tryParse('${j['readAt']}')?.toLocal(),
    lastCustomer: DateTime.tryParse('${j['lastCustomerAt']}')?.toLocal(),
    deliveredAt: DateTime.tryParse('${j['deliveredAt']}')?.toLocal(),
  );
}

const _convFields = 'id,updated_time,snippet,unread_count,participants';

/// [messages]: kèm vài tin cuối của mỗi khách (biết ai nhắn cuối, để báo tin khi máy chủ bot bị khoá).
Future<List<Conversation>> loadConversations(FbPage page, {int limit = 25, bool messages = false}) async {
  final r = await fbGet('/${page.id}/conversations', page.token, {
    'platform': 'messenger',
    'fields': messages ? '$_convFields,messages.limit(5){message,from,created_time}' : _convFields,
    'limit': '$limit',
  });
  return (r['data'] as List? ?? []).map((c) => Conversation.fromJson(page, c as Map<String, dynamic>)).toList();
}

/// Mở hội thoại từ thông báo (chỉ biết Page + PSID khách).
Future<Conversation?> findConversation(FbPage page, String psid) async {
  final r = await fbGet('/${page.id}/conversations', page.token, {'platform': 'messenger', 'user_id': psid, 'fields': _convFields});
  final list = r['data'] as List? ?? [];
  return list.isEmpty ? null : Conversation.fromJson(page, list.first as Map<String, dynamic>);
}

class Message {
  final String text, fromId;
  final DateTime at;
  final List<String> images;

  /// Mã tin trên Messenger (mid): cần để thả cảm xúc / trả lời đúng tin. Tin từ máy chủ bot chưa có, tải từ Facebook mới có.
  final String id;

  /// Tin này trả lời tin nào: chữ của tin được trích (hiện phía trên bong bóng).
  final String? replyText;
  Message(this.text, this.fromId, this.at, this.images, {this.id = '', this.replyText});
  Map toJson() => {'t': text, 'f': fromId, 'a': at.millisecondsSinceEpoch, 'i': images, if (id.isNotEmpty) 'id': id, if (replyText != null) 'r': replyText};
  static Message fromJson(Map j) => Message(
    '${j['t'] ?? ''}',
    '${j['f'] ?? ''}',
    DateTime.fromMillisecondsSinceEpoch((j['a'] as num?)?.toInt() ?? 0),
    [for (final u in j['i'] as List? ?? const []) '$u'],
    id: '${j['id'] ?? ''}',
    replyText: j['r'] as String?,
  );
}

/// Facebook không trả chữ của thẻ, không trả nút của tin có nút (bot gửi): lấy chữ máy chủ bot đã lưu cho tin của Page gần cùng lúc (≤ 2 phút).
List<Message> withBotText(List<Message> graph, List<Message> server, String pageId) {
  final shown = {for (final m in graph) m.text};
  final pool = server.where((m) => m.fromId == pageId && m.text.isNotEmpty && !shown.contains(m.text)).toList();
  return [
    for (final m in graph)
      if (m.fromId == pageId && m.images.isEmpty)
        () {
          // Tin có nút: Facebook trả chữ nhưng không có nút → dùng bản máy chủ (cùng chữ + dòng [nút]).
          // Bản lưu cùng mã tin (app tự gửi) khớp chắc chắn, kể cả khi giờ điện thoại lệch.
          bool same(Message s) => s.id.isNotEmpty && s.id == m.id;
          final hit = pool
              .where((s) => same(s) || (s.at.difference(m.at).abs() < const Duration(minutes: 2) && (m.text.isEmpty || s.text.startsWith('${m.text}\n['))))
              .fold<Message?>(null, (b, s) => b == null || same(s) || (!same(b) && s.at.difference(m.at).abs() < b.at.difference(m.at).abs()) ? s : b);
          if (hit == null) return m;
          pool.remove(hit);
          return Message(hit.text, m.fromId, m.at, m.images, id: m.id, replyText: m.replyText);
        }()
      else
        m,
  ];
}

/// Tin có nút app tự gửi (báo giá kèm nút copy): Facebook không trả chữ của tin này, còn bản máy chủ bot lưu (tin vọng lại) thì
/// không có khi máy chủ bị khoá / Page chưa kết nối → nhớ chữ + nút trên máy để khung chat hiện như khách thấy.
class SentBot {
  static const prefsKey = 'sent_bot_v1';
  static final all = <String, List<Message>>{};
  static Future<void>? _loading;

  static Future<void> load() => _loading ??= () async {
    try {
      final m = jsonDecode((await SharedPreferences.getInstance()).getString(prefsKey) ?? '{}') as Map;
      m.forEach((k, v) => all.putIfAbsent('$k', () => [for (final j in v as List) Message.fromJson(j as Map)]));
    } catch (_) {}
  }();

  static List<Message> of(Conversation c) => all[c.key] ?? const [];

  /// [mid]: mã tin Facebook trả khi gửi (trùng mã tin khi tải lại hội thoại), khớp đúng tin kể cả khi giờ máy lệch.
  static Future<void> add(Conversation c, String text, String mid) async {
    await load();
    final cut = DateTime.now().subtract(const Duration(days: 30)), keep = of(c).where((m) => m.at.isAfter(cut)).toList();
    all[c.key] = [...keep.skip(max(0, keep.length - 19)), Message(text, c.page.id, DateTime.now(), const [], id: mid)];
    all.removeWhere((_, l) => l.every((m) => m.at.isBefore(cut)));
    try {
      await (await SharedPreferences.getInstance()).setString(prefsKey, jsonEncode(all.map((k, v) => MapEntry(k, [for (final m in v) m.toJson()]))));
    } catch (_) {}
  }
}

final _btnLine = RegExp(r'^\[[^\[\]\n]+\](?: \[[^\[\]\n]+\])*$'), _btnTitle = RegExp(r'\[([^\[\]]+)\]');

/// Tách chữ máy chủ lưu cho tin bot (shownText): dòng cuối "[a] [b]" thành nút, "🃏 tên" + dòng nút dưới nó thành thẻ.
/// Chỉ nhận dòng toàn nhóm [..] và không phải dòng đầu (tin "[ảnh]" một mình vẫn là chữ).
({String text, List<String> buttons, List<({String title, List<String> buttons})> cards}) botParts(String text) {
  List<String>? btns(String l) => _btnLine.hasMatch(l) ? [for (final m in _btnTitle.allMatches(l)) m[1]!] : null;
  final lines = text.split('\n');
  // Thẻ trượt: mọi dòng là "🃏 tên" hoặc một dòng nút ngay dưới tên thẻ.
  final cards = <({String title, List<String> buttons})>[];
  for (final l in lines) {
    if (l.startsWith('🃏 ')) {
      cards.add((title: l.substring('🃏 '.length), buttons: <String>[]));
    } else if (btns(l) case final b? when cards.isNotEmpty && cards.last.buttons.isEmpty) {
      cards.last.buttons.addAll(b);
    } else {
      cards.clear();
      break;
    }
  }
  if (cards.isNotEmpty) return (text: '', buttons: const [], cards: cards);
  final last = lines.length > 1 ? btns(lines.last) : null;
  if (last == null) return (text: text, buttons: const [], cards: const []);
  return (text: lines.take(lines.length - 1).join('\n'), buttons: last, cards: const []);
}

/// Mốc giờ muộn nhất trong các tin (null khi không có tin).
DateTime? latestAt(Iterable<Message> list) => list.isEmpty ? null : list.map((m) => m.at).reduce((a, b) => a.isAfter(b) ? a : b);

final _linkRe = RegExp(
  r'(?:https?://|www\.)\S+|\b(?:(?:m|web|vt|vm)\.)?(?:facebook\.com|fb\.com|fb\.watch|instagram\.com|tiktok\.com|youtube\.com|youtu\.be|threads\.net|shopee\.vn|x\.com|twitter\.com|t\.me)/\S*',
  caseSensitive: false,
);

/// Như Uri.tryParse, nhưng link khách dán cụt ký tự (%E0%A4…) cũng ra null thay vì văng lỗi khi đọc đường dẫn / tham số.
Uri? tryLink(String s) {
  try {
    final u = Uri.tryParse(s);
    u?.pathSegments;
    u?.queryParameters;
    return u;
  } catch (_) {
    return null;
  }
}

/// Link trong một tin: cả link có https:// lẫn link khách gõ thiếu (facebook.com/abc, www.…, vt.tiktok.com/…), chuẩn về https://.
List<String> linksIn(String text) => [
  for (final m in _linkRe.allMatches(text))
    if (m[0]!.replaceFirst(RegExp(r'[).,;:!?\]}>"\x27…]+$'), '') case final l when l.contains('/') || l.startsWith('www.'))
      RegExp(r'^https?://', caseSensitive: false).hasMatch(l) ? l : 'https://$l',
];

/// Link để lên đơn trong 1 tin: khách chia sẻ bài qua Messenger thì 1 tin có cả link rút gọn (facebook.com/share/r/…,
/// fb.watch, vt.tiktok.com) lẫn link thật của bài (facebook.com/reel/…) → cùng 1 bài, chỉ giữ link thật.
List<String> orderLinksIn(String text) {
  final ls = linksIn(text).toSet().toList();
  if (ls.length < 2) return ls;
  String site(String l) {
    final h = (Uri.tryParse(l)?.host ?? '').toLowerCase().replaceFirst(RegExp(r'^(www|m|web|vt|vm)\.'), '');
    if (RegExp(r'(^|\.)(facebook\.com|fb\.com|fb\.watch|fb\.me)$').hasMatch(h)) return 'fb';
    if (h.endsWith('tiktok.com')) return 'tt';
    return h;
  }

  bool short(String l) {
    final u = Uri.tryParse(l);
    final h = (u?.host ?? '').toLowerCase();
    return RegExp(r'/share/').hasMatch(u?.path ?? '') || RegExp(r'^(fb\.watch|fb\.me|vt\.tiktok\.com|vm\.tiktok\.com)$').hasMatch(h);
  }

  return [
    for (final l in ls)
      if (!short(l) || !ls.any((x) => x != l && !short(x) && site(x) == site(l))) l,
  ];
}

/// Link shares của nhãn dán (vd nút like) là link ảnh trên máy chủ ảnh Facebook, không phải bài khách chia sẻ.
final _picLink = RegExp(r'^https://[^/]*\bfbcdn\.net/.*\.(png|jpe?g|gif|webp)(\?|$)', caseSensitive: false);

/// Ảnh là nhãn dán (Facebook để nhãn dán ở nhóm t39.1997), không phải ảnh khách chụp.
bool isSticker(String url) => url.contains('/t39.1997-');

/// Một trang 40 tin (cũ trước, mới sau) + link trang cũ hơn (null: hết). [next]: link trang cũ hơn của lần tải trước.
Future<(List<Message>, String?)> loadMessages(Conversation c, {String? next}) async {
  const fields = 'id,message,from,created_time,attachments{image_data,name},shares{link}', hedge = Duration(seconds: 5);
  final Map r;
  if (c.id.isEmpty && next == null) {
    // Chưa biết mã hội thoại (mở từ thông báo): hỏi mã kèm luôn tin trong một lượt.
    final j = await fbGet('/${c.page.id}/conversations', c.page.token, {'platform': 'messenger', 'user_id': c.customerId, 'fields': 'id,messages.limit(40){$fields}'}, hedge);
    final hit = (j['data'] as List? ?? []).whereType<Map>().firstOrNull;
    if (hit == null) return (<Message>[], null);
    c.id = '${hit['id'] ?? ''}';
    r = hit['messages'] as Map? ?? const {};
  } else {
    r = await fbGet(next ?? '/${c.id}/messages', c.page.token, {'fields': fields, 'limit': '40'}, hedge);
  }
  final older = r['paging'] is Map ? r['paging']['next'] : null;
  final list = (r['data'] as List? ?? [])
      .map((m) {
        final atts = (m['attachments']?['data'] as List? ?? []);
        final imgs = atts.map((a) => a['image_data']?['url']).whereType<String>().toList();
        final files = atts.where((a) => a['image_data'] == null).map((a) => '[${a['name'] ?? 'tệp đính kèm'}]');
        // Khách chia sẻ bài viết / video qua Messenger: link nằm ở shares, không có trong chữ của tin.
        final msg = '${m['message'] ?? ''}';
        // Tin đã có link (vd facebook.com/share/r/…) thì bỏ link shares (cùng bài, dạng /reel/…): 1 tin = 1 link.
        final shared = linksIn(msg).isNotEmpty
            ? <String>[]
            : (m['shares']?['data'] as List? ?? []).map((x) => '${x is Map ? x['link'] ?? '' : ''}').where((l) => l.isNotEmpty).take(1).toList();
        if (shared.isNotEmpty && _picLink.hasMatch(shared.first)) {
          if (imgs.isEmpty) imgs.add(shared.first);
          shared.clear();
        }
        final text = [if (msg.isNotEmpty) msg, ...shared, ...files].join('\n');
        return Message(text, '${m['from']?['id'] ?? ''}', DateTime.tryParse('${m['created_time']}')?.toLocal() ?? DateTime(2000), imgs, id: '${m['id'] ?? ''}');
      })
      .toList()
      .reversed
      .toList();
  return (list, older is String && older.isNotEmpty && list.isNotEmpty ? older : null);
}

/// Đang xem tin cũ ([older]) mà trang mới nhất đổi từ [was] sang [fresh] (có tin mới nên tin đầu trang bị đẩy ra ngoài):
/// tin bị đẩy ra được chuyển sang phần tin cũ, khung chat không bị hụt tin ở giữa.
List<Message> keepOlder(List<Message> older, List<Message> was, List<Message> fresh) {
  if (older.isEmpty || fresh.isEmpty) return older;
  final have = {for (final m in [...older, ...fresh]) m.id};
  return [...older, ...was.where((m) => m.id.isNotEmpty && !have.contains(m.id) && !m.at.isAfter(fresh.first.at))];
}

/// Page chỉ nhắn được trong 24 giờ kể từ tin cuối của khách (chính sách Messenger).
/// [replyTo]: mid của tin cần trả lời (khách thấy tin trích như bấm Trả lời trên Messenger).
/// Trả về mid của tin vừa gửi.
Future<String> sendTextTo(Conversation c, String text, {String? replyTo}) => _sendParts(c.page, c.customerId, text, replyTo: replyTo);

/// Tin dài đang gửi dở (Page|khách|nội dung → số phần đã tới khách, lúc nào, mã tin đầu).
final _partsSent = <String, (int, DateTime, String)>{};

/// Messenger nhận tối đa 2000 ký tự mỗi tin: tin dài hơn (báo giá / đơn nhiều link, mẫu dài) chia thành nhiều tin.
/// Đứt giữa chừng rồi gửi lại đúng tin đó trong 15 phút: đi tiếp từ phần chưa gửi, khách không nhận trùng phần đầu.
Future<String> _sendParts(FbPage page, String psid, String text, {String? replyTo, bool test = false}) async {
  final key = '${page.id}|$psid|$text', had = _partsSent.remove(key);
  final resume = had != null && DateTime.now().difference(had.$2) < const Duration(minutes: 15);
  var first = resume ? had.$3 : '';
  for (final (i, part) in splitMessage(text).indexed) {
    if (resume && i < had.$1) continue;
    try {
      final r = await fbPost('/${page.id}/messages', page.token, {
        'recipient': {'id': psid},
        'messaging_type': 'RESPONSE',
        'message': {'text': part, if (test) 'metadata': 'mabot'},
        if (i == 0 && replyTo != null && replyTo.isNotEmpty) 'reply_to': {'mid': replyTo},
      });
      if (i == 0) first = '${r['message_id'] ?? ''}';
    } catch (_) {
      if (i > 0) _partsSent[key] = (i, DateTime.now(), first);
      rethrow;
    }
  }
  return first;
}

/// Chia tin dài thành các phần ≤ [max] ký tự (Messenger từ chối cả tin dài hơn 2000): cắt ở cuối dòng, không có thì ở
/// dấu cách, không cắt đôi emoji. Tin ngắn trả nguyên một phần.
List<String> splitMessage(String text, [int max = 2000]) {
  final out = <String>[];
  var rest = text;
  while (rest.length > max) {
    var cut = rest.lastIndexOf('\n', max);
    if (cut < max ~/ 2) cut = rest.lastIndexOf(' ', max);
    if (cut < max ~/ 2) {
      cut = max;
      final u = rest.codeUnitAt(cut - 1);
      if (u >= 0xD800 && u <= 0xDBFF) cut--; // nửa đầu của emoji: để cả emoji sang phần sau
    }
    final head = rest.substring(0, cut).trimRight();
    if (head.isNotEmpty) out.add(head);
    rest = rest.substring(cut).replaceFirst(RegExp(r'^[ \n]+'), '');
  }
  if (rest.trim().isNotEmpty || out.isEmpty) out.add(rest);
  return out;
}

/// Thả cảm xúc vào một tin (Send API, sender_action react); [emoji] null = gỡ cảm xúc đã thả.
Future<void> reactTo(Conversation c, String mid, String? emoji) => fbPost('/${c.page.id}/messages', c.page.token, {
  'recipient': {'id': c.customerId},
  'sender_action': emoji == null ? 'unreact' : 'react',
  'payload': {'message_id': mid, 'reaction': ?emoji},
});

/// Gửi ảnh (tệp trên máy) cho khách. test: tin "Gửi thử", gắn mã bot để máy chủ không tưởng nhân viên trả lời tay rồi cho bot im lặng.
Future<void> sendImage(Conversation c, List<int> bytes, String filename, {bool test = false}) =>
    sendImageTo(c.page, c.customerId, bytes, filename, test: test);

Future<void> sendImageTo(FbPage page, String psid, List<int> bytes, String filename, {bool test = false}) async {
  final req = http.MultipartRequest('POST', Uri.parse('$graph/${page.id}/messages').replace(queryParameters: {'access_token': page.token}))
    ..fields['recipient'] = jsonEncode({'id': psid})
    ..fields['messaging_type'] = 'RESPONSE'
    ..fields['message'] = jsonEncode({
      'attachment': {
        'type': 'image',
        'payload': {'is_reusable': true},
      },
      if (test) 'metadata': 'mabot',
    })
    ..files.add(http.MultipartFile.fromBytes('filedata', bytes, filename: filename));
  _graphResult(await http.Response.fromStream(await client.send(req).timeout(const Duration(seconds: 60))));
}

/// Tên biến tiếng Việt trong tin mẫu → khoá PC lưu trong "biến mẫu tin".
const _tplVars = {
  'tên_page': 'pageName', 'page_name': 'pageName', 'sản_phẩm': 'product', 'giá': 'price', 'sdt': 'phone', 'địa_chỉ': 'address', //
  'đơn_vị_ship': 'shipper', 'mã_vận_đơn': 'trackingCode', 'link_tra_cứu': 'trackingLink',
};

/// Tin mẫu, thay biến như PC (App.resolveVars): {tên_khách}/{name} = họ tên khách, {tên} = tên gọi (chữ cuối),
/// {tên_page} = [pageName], còn lại lấy từ "biến mẫu tin". Biến chưa đặt thì để nguyên cho người gửi thấy.
String fillTemplate(String text, String customer, Map vars, {String pageName = ''}) => text.replaceAllMapped(RegExp(r'\{([^{}\s]+)\}'), (m) {
  final k = m[1]!, name = customer.trim().isEmpty || customer == 'Khách' ? '${vars['name'] ?? ''}'.trim() : customer.trim();
  if (const ['tên_khách', 'full_name', 'name'].contains(k)) return name.isEmpty ? 'bạn' : name;
  if (const ['tên', 'first_name'].contains(k)) return name.isEmpty ? 'bạn' : name.split(RegExp(r'\s+')).last;
  if (const ['danh_xưng', 'gender'].contains(k)) return 'Anh/Chị';
  if (pageName.isNotEmpty && _tplVars[k] == 'pageName') return pageName;
  final v = vars[_tplVars[k] ?? k];
  return v == null || '$v'.isEmpty ? m[0]! : '$v';
});

class Template {
  final String title, shortcut, content, image; // image: ảnh đính kèm dạng data URL (PC: imageData), gửi sau chữ
  Template(this.title, this.shortcut, this.content, [this.image = '']);
  late final Uint8List? imageBytes = () {
    final i = image.indexOf('base64,');
    if (i < 0) return null;
    try {
      return base64Decode(image.substring(i + 7));
    } catch (_) {
      return null;
    }
  }();
}

/// Kho theo tài khoản Facebook (web lưu ở máy chủ): tin mẫu, biến mẫu tin, API key Baostar.
class Vault {
  final List<Template> templates;
  final Map vars;
  final String baostarKey, baostarUrl;
  Vault(this.templates, this.vars, this.baostarKey, this.baostarUrl);
  factory Vault.fromData(Map d) {
    Map part(String k) => d[k] is Map && d[k]['value'] is Map ? d[k]['value'] as Map : const {};
    final t = (part('tpl')['templates'] as List? ?? []).whereType<Map>();
    final svc = part('svc');
    return Vault(
      [for (final x in t) Template('${x['title'] ?? ''}', '${x['shortcut'] ?? ''}'.replaceFirst('/', ''), '${x['content'] ?? ''}', '${x['imageData'] ?? ''}')],
      part('vars'),
      '${svc['apiKey'] ?? ''}',
      '${svc['apiUrl'] ?? ''}',
    );
  }
}

// ── Máy chủ bot ──
const _readOnlyActions = {'inbox', 'comments', 'auto_log', 'vault_get', 'stats', 'diag', 'long_token', 'push_register', 'ai_keys'};

/// Thao tác gửi lại an toàn khi kết nối rớt giữa chừng (chỉ đọc, hoặc ghi đè cùng một giá trị).
bool serverRetryable(String action, Map<String, dynamic> body) =>
    _readOnlyActions.contains(action) ||
    // máy chủ ghi theo mã bài (upsert / sửa theo post_id): gửi lại không tạo lịch thứ hai. Huỷ thì không: lần 2 báo "không tìm thấy".
    (action == 'post_schedule' && const {'add', 'update', 'list'}.contains(body['op'])) ||
    (action == 'flows' && body['save'] == null && body['remove'] == null) || // flows cũng dùng để lưu / xoá kịch bản
    (action == 'bot_settings' && body.keys.every((k) => k == 'userToken'));

/// Supabase đang khoá máy chủ bot (402): không có thông báo đẩy, app phải tự hỏi thẳng Facebook (watch.dart, inbox.dart).
final serverLocked = ValueNotifier(false);

Future<Map<String, dynamic>> server(String action, Map<String, dynamic> body, {Duration timeout = httpTimeout}) async {
  Future<http.Response> post(http.Client cl) => cl
      .post(
        Uri.parse(fbAdmin),
        headers: {'content-type': 'application/json', 'apikey': supabaseKey, 'authorization': 'Bearer $supabaseKey'},
        body: jsonEncode({'action': action, ...body}),
      )
      .timeout(timeout);
  http.Response r;
  try {
    r = await post(client);
  } on http.ClientException {
    // Kết nối cũ bị máy chủ đóng giữa chừng ("Connection closed while receiving data"): mở kết nối mới, thử lại một lần.
    // Chỉ thử lại thao tác chỉ đọc / gửi lại vô hại: máy chủ có thể đã làm xong (vd. đã gửi kịch bản cho khách) rồi mới rớt kết nối.
    if (!serverRetryable(action, body)) rethrow;
    final fresh = http.Client();
    try {
      r = await post(fresh);
    } finally {
      fresh.close();
    }
  }
  // Supabase khoá cả project khi vượt hạn mức gói: mọi lời gọi trả 402 cho tới chu kỳ mới hoặc khi nâng gói.
  if (r.statusCode == 402) {
    serverLocked.value = true;
    throw ApiError('Supabase đang tạm khoá máy chủ bot vì vượt hạn mức gói (lỗi 402). Xem supabase.com › Usage; tự mở lại khi sang chu kỳ mới hoặc khi nâng gói.', 402);
  }
  if (r.statusCode < 400) serverLocked.value = false;
  Map<String, dynamic> j;
  try {
    j = _asMap(await decodeJson(r.body));
  } on FormatException {
    j = {};
  }
  if (j['error'] != null) {
    // Máy chủ báo token người dùng sai / hết hạn → coi như mã 190. Lỗi token Page lưu trên máy chủ thì không đăng xuất (đăng nhập lại không sửa được).
    final msg = '${j['error']}', bad = RegExp(r'Token Facebook không hợp lệ').hasMatch(msg);
    if (bad) onTokenExpired?.call();
    throw ApiError(msg, bad ? 190 : null);
  }
  if (r.statusCode >= 400) throw ApiError('Máy chủ trả lỗi HTTP ${r.statusCode}');
  return j;
}

/// Token 60 ngày (máy chủ đổi giúp). Lỗi → dùng token ngắn hạn như cũ.
Future<String> longToken(String userToken) async {
  try {
    return '${(await server('long_token', {'userToken': userToken}))['token'] ?? userToken}';
  } catch (_) {
    return userToken;
  }
}

// ── Baostar (API SMM chuẩn: key + action) ──
const baostarDefaultUrl = 'https://smm.baostar.net/api/v2';

/// Baostar bọc kết quả { success, message, status, data }; API SMM chuẩn trả thẳng.
dynamic unwrapSmm(dynamic j) {
  if (j is Map && j['error'] != null) throw ApiError('Baostar: ${j['error']}');
  if (j is Map && j.containsKey('success')) {
    final s = j['success'];
    if (s == false || s == 0 || s == 'false') throw ApiError('Baostar: ${j['message'] ?? j['msg'] ?? 'lỗi HTTP ${j['status']}'}');
    return j['data'] ?? j;
  }
  return j;
}

class SmmService {
  final String id, name, category;
  final double rate;
  final int min, max;
  final bool refill; // máy chủ nhận yêu cầu bảo hành
  SmmService(this.id, this.name, this.category, this.rate, this.min, this.max, {this.refill = false});
  bool get needsComments => RegExp(r'comment|bình luận', caseSensitive: false).hasMatch('$name $category');
  double cost(int qty) => rate * qty / 1000;
}

num? _num(dynamic v) => v is num ? v : num.tryParse('$v');

/// Danh sách dịch vụ có thể là mảng, { data: [...] }, { services: [...] } hoặc object theo mã dịch vụ.
/// Giống PC (services.js): giá API /1000 phần lớn < 100 → giá theo USD, nhân tỉ giá usdRate để ra VND.
List<SmmService> parseServices(dynamic v, {num usdRate = 27000}) {
  final List raw = v is List
      ? v
      : v is Map && v['data'] is List
      ? v['data']
      : v is Map && v['services'] is List
      ? v['services']
      : v is Map
      ? v.values.whereType<Map>().toList()
      : [];
  double rate(Map x) => (_num(x['rate'] ?? x['price']) ?? 0).toDouble();
  final rates = raw.whereType<Map>().map(rate).where((r) => r != 0).toList()..sort();
  final mul = rates.isNotEmpty && rates[rates.length >> 1] < 100 ? usdRate.toDouble() : 1.0;
  return raw
      .whereType<Map>()
      .map(
        (x) => SmmService(
          '${x['service'] ?? x['id'] ?? x['service_id']}',
          '${x['name'] ?? ''}',
          '${x['category'] ?? ''}',
          rate(x) * mul,
          (_num(x['min']) ?? 1).toInt(),
          (_num(x['max']) ?? 1000000000).toInt(),
          refill: ['true', '1'].contains('${x['refill']}'),
        ),
      )
      .toList();
}

/// services (danh sách dài) và refill: chậm hơn lệnh thường nhưng không được treo mãi (test đổi được cho nhanh).
Duration baostarSlowTimeout = const Duration(seconds: 30);

class Baostar {
  final String url, key;
  Baostar(this.key, [this.url = baostarDefaultUrl]);

  /// [timeout] chỉ cho lệnh chỉ đọc (status/balance); 'add' không đặt giới hạn.
  Future<dynamic> call(String action, [Map<String, dynamic> params = const {}, Duration? timeout]) async {
    if (key.isEmpty) throw ApiError('Chưa nhập API key Baostar (Menu › Cài đặt).');
    // http:// gửi API key không mã hoá: người cùng Wi-Fi đọc được và tiêu tiền trong tài khoản.
    if (Uri.tryParse(url)?.scheme != 'https') throw ApiError('Địa chỉ API Baostar phải bắt đầu bằng https:// (Menu › Cài đặt).');
    final req = client.post(
      Uri.parse(url),
      headers: {'content-type': 'application/json', 'accept': 'application/json'},
      body: jsonEncode({'key': key, 'action': action, ...params}),
    ); // 'add' không đặt giới hạn giờ: đơn đã tạo mà báo lỗi thì dễ bấm tạo lại lần nữa
    final r = timeout == null ? await req : await req.timeout(timeout);
    dynamic j;
    try {
      j = await decodeJson(r.body);
    } catch (_) {
      throw ApiError('API Baostar trả về không phải JSON (HTTP ${r.statusCode})');
    }
    return unwrapSmm(j);
  }

  Future<dynamic> rawServices() => call('services', const {}, baostarSlowTimeout);

  Future<List<SmmService>> services({num usdRate = 27000}) async {
    final list = parseServices(await rawServices(), usdRate: usdRate);
    if (list.isEmpty) throw ApiError('Baostar không trả về dịch vụ nào. Kiểm tra lại API key.');
    return list;
  }

  Future<String> balance() async {
    final j = await call('balance', const {}, httpTimeout);
    return j is Map ? '${j['balance']} ${j['currency'] ?? ''}'.trim() : '$j';
  }

  /// Số dư dạng số + đơn vị tiền (để so với giá gốc trước khi tự tạo đơn).
  Future<(num, String)> balanceInfo() async {
    final j = await call('balance', const {}, httpTimeout);
    return j is Map ? (num.tryParse('${j['balance']}') ?? 0, '${j['currency'] ?? ''}') : (0, '');
  }

  /// Tạo đơn, trả mã đơn. Có bình luận thì luôn gửi (đơn từ báo giá không còn tên nhóm dịch vụ để nhận ra).
  Future<String> add(SmmService s, String link, int qty, {String comments = ''}) async {
    final j = await call('add', {
      'service': int.tryParse(s.id) ?? s.id,
      'link': link,
      'quantity': qty,
      if (s.needsComments || comments.trim().isNotEmpty) 'comments': comments,
    });
    // Cùng danh sách khoá với PC (addOrder trong js/services.js) và máy chủ bot; trống hoặc 0 = không có mã.
    final id = j is Map ? '${j['order'] ?? j['order_id'] ?? j['orderId'] ?? j['id'] ?? ''}' : '';
    if (const ['', '0'].contains(id)) throw ApiError('Baostar không trả mã đơn: ${jsonEncode(j)}');
    return id;
  }

  /// Trạng thái một đơn như API SMM v2: {status, start_count, remains, charge, …}.
  Future<Map> statusInfo(String order) async {
    final j = await call('status', {'order': order}, httpTimeout);
    return j is Map ? j : {'status': '$j'};
  }

  Future<String> status(String order) async {
    final j = await statusInfo(order);
    final rem = j['remains'] != null ? ' · còn ${j['remains']}' : '';
    return '${j['status'] ?? '?'}$rem';
  }

  /// Trạng thái yêu cầu bảo hành như refreshRefills của PC: action=refill_status&refill=ID ('' khi Baostar không ghi).
  Future<String> refillStatus(String id) async {
    final j = await call('refill_status', {'refill': int.tryParse(id) ?? id}, httpTimeout), r = j is List ? j.firstOrNull : j;
    return r is Map && r['error'] == null ? '${r['status'] ?? ''}' : '';
  }

  /// Bảo hành (bù số lượng tụt) như requestRefill của PC: action=refill&order=ID → mã yêu cầu.
  Future<String> refill(String order) async {
    final j = await call('refill', {'order': int.tryParse(order) ?? order}, baostarSlowTimeout);
    final id = j is Map ? '${j['refill'] ?? j['id'] ?? j['refill_id'] ?? ''}' : '';
    if (id.isEmpty || id == '0') throw ApiError('Web dịch vụ không nhận yêu cầu bảo hành (máy chủ có thể không hỗ trợ hoặc chưa đến lúc bảo hành).');
    return id;
  }
}

/// Gửi ảnh theo đường dẫn (vd QR VietQR) cho khách.
Future<void> sendImageUrl(Conversation c, String url) => fbPost('/${c.page.id}/messages', c.page.token, {
  'recipient': {'id': c.customerId},
  'messaging_type': 'RESPONSE',
  'message': {
    'attachment': {
      'type': 'image',
      'payload': {'url': url, 'is_reusable': false},
    },
  },
});

/// Page (id + trang) đã có trong danh sách tên miền được phép của Page, hỏi Facebook một lần mỗi lượt mở app.
final _allowedSites = <String>{};

/// Thêm trang vào danh sách tên miền được phép của Page (cần cho messenger_extensions). Lệnh ghi thay cả danh sách nên phải giữ các tên miền cũ.
Future<bool> _allowSite(FbPage page, String site) async {
  final key = '${page.id} $site';
  if (_allowedSites.contains(key)) return true;
  try {
    return await () async {
      final rows = (await fbGet('/me/messenger_profile', page.token, {'fields': 'whitelisted_domains'}))['data'] as List;
      final had = [for (final r in rows) ...?((r as Map)['whitelisted_domains'] as List?)].cast<String>();
      if (!had.any((d) => d == site || d == '$site/')) {
        await fbPost('/me/messenger_profile', page.token, {'whitelisted_domains': [...had, site]});
      }
      return _allowedSites.add(key);
    }().timeout(const Duration(seconds: 8));
  } catch (_) {
    return false; // vẫn gửi tin, chỉ là trang có thể mở cả màn hình
  }
}

/// Tin chữ có một nút mở trang web ngay dưới tin ([text] ≤ 640 ký tự, [title] ≤ 20 ký tự).
Future<void> sendUrlButton(Conversation c, String text, String title, String url) async {
  Future<Map<String, dynamic>> send(bool ext) => fbPost('/${c.page.id}/messages', c.page.token, {
    'recipient': {'id': c.customerId},
    'messaging_type': 'RESPONSE',
    'message': {
      'attachment': {
        'type': 'template',
        'payload': {
          'template_type': 'button',
          'text': text,
          'buttons': [
            // tall: trang trượt lên khoảng 3/4 màn hình ngay trên khung chat. Chỉ có tall thì máy thật vẫn mở cả màn hình (31/12/2026) → thêm messenger_extensions.
            {
              'type': 'web_url', 'title': title, 'url': url, 'webview_height_ratio': 'tall', 'webview_share_button': 'hide', //
              if (ext) ...{'messenger_extensions': true, 'fallback_url': url},
            },
          ],
        },
      },
    },
  });
  final ext = await _allowSite(c.page, Uri.parse(url).origin);
  Map<String, dynamic> r;
  try {
    r = await send(ext);
  } on ApiError catch (e) {
    // Mã 100 = Facebook từ chối nội dung nút, tin chắc chắn chưa đi. Lỗi khác (mạng, 24 giờ) không gửi lại kẻo trùng tin.
    if (!ext || e.code != 100) rethrow;
    r = await send(false);
  }
  await SentBot.add(c, '$text\n[$title]', '${r['message_id'] ?? ''}');
}

/// Gửi tin cho một khách theo PSID (gửi hàng loạt). Chỉ trong 24 giờ kể từ tin cuối của khách.
/// test: tin "Gửi thử", gắn mã bot để máy chủ không cho bot im lặng 30 phút với chính bạn.
Future<void> sendToPsid(FbPage page, String psid, String text, {bool test = false}) => _sendParts(page, psid, text, test: test);

// ── Bình luận ──
class FbComment {
  final FbPage page;
  final String id, postId, postText, fromId, fromName, message;
  final DateTime at;
  bool hidden, liked, privateSent = false;
  bool canPrivate; // Facebook còn cho nhắn riêng (bình luận chưa quá 7 ngày, chưa nhắn)
  int replies;
  FbComment(
    this.page,
    this.id,
    this.postId,
    this.postText,
    this.fromId,
    this.fromName,
    this.message,
    this.at,
    this.hidden,
    this.liked,
    this.replies, [
    this.canPrivate = true,
  ]);
  bool get byPage => fromId == page.id;
}

/// Tối đa số trang bình luận (mỗi trang 25) đọc cho một bài; chỉ bài có bình luận trong [commentPagingAge] mới đọc thêm trang.
const commentPagesPerPost = 3;
const commentPagingAge = Duration(days: 7);

/// Số bài gần nhất đọc bình luận mỗi Page. Page đăng nhiều bài/ngày: 10 bài chỉ phủ vài giờ,
/// bình luận ở bài cũ hơn một chút là biến mất khỏi màn Bình luận.
const commentFeedPosts = 50;

/// Facebook đôi khi từ chối lời gọi quá nặng ("reduce the amount of data"): thử lại với số bài này.
const commentFeedFallback = 15;

/// Bình luận mới trên [commentFeedPosts] bài gần nhất của Page (không tính bình luận của chính Page).
/// Bài có tương tác trong 7 ngày gần đây (updated_time, Facebook đổi mốc này khi có bình luận mới) đọc thêm theo
/// paging.next, tối đa [commentPagesPerPost] trang/bài, lần lượt từng trang; gặp lỗi giới hạn tần suất thì ngừng đọc thêm
/// (giữ phần đã có), lỗi khác chỉ bỏ phần còn lại của bài đó.
Future<List<FbComment>> loadComments(FbPage page, {DateTime? now}) async {
  Future<Map<String, dynamic>> feed(int n) => fbGet('/${page.id}/feed', page.token, {
    'fields':
        'id,message,created_time,updated_time,comments.limit(25).order(reverse_chronological){id,message,from,created_time,is_hidden,user_likes,comment_count,can_reply_privately}',
    'limit': '$n',
  });
  Map<String, dynamic> r;
  try {
    r = await feed(commentFeedPosts);
  } on ApiError catch (e) {
    if (rateLimitCodes.contains(e.code) || e.tokenExpired) rethrow;
    r = await feed(commentFeedFallback);
  }
  final since = (now ?? DateTime.now()).subtract(commentPagingAge);
  final out = <FbComment>[];
  var limited = false;
  for (final p in (r['data'] as List? ?? []).whereType<Map>()) {
    var block = p['comments'] is Map ? p['comments'] as Map : const {};
    final active = DateTime.tryParse('${p['updated_time'] ?? p['created_time']}');
    final recent = active?.isAfter(since) ?? false;
    for (var pageNo = 1; ; pageNo++) {
      for (final c in (block['data'] as List? ?? []).whereType<Map>()) {
        out.add(_comment(page, p, c));
      }
      final next = block['paging'] is Map ? block['paging']['next'] : null;
      if (limited || !recent || next is! String || next.isEmpty || pageNo >= commentPagesPerPost) break;
      try {
        block = await fbGet(next, page.token);
      } on ApiError catch (e) {
        if (rateLimitCodes.contains(e.code)) limited = true;
        break;
      } catch (_) {
        limited = true; // mạng rớt: không đọc thêm trang của các bài còn lại (mỗi lần chờ tới 20 giây)
        break; // mạng chập chờn / quá thời gian ở trang sau: giữ bình luận đã tải, bỏ phần còn lại của bài này
      }
    }
  }
  return out.where((c) => !c.byPage).toList();
}

FbComment _comment(FbPage page, Map p, Map c) => FbComment(
  page,
  '${c['id']}',
  '${p['id']}',
  '${p['message'] ?? ''}',
  '${c['from']?['id'] ?? ''}',
  '${c['from']?['name'] ?? 'Người dùng Facebook'}',
  '${c['message'] ?? ''}',
  DateTime.tryParse('${c['created_time']}')?.toLocal() ?? DateTime(2000),
  c['is_hidden'] == true,
  c['user_likes'] == true,
  (c['comment_count'] as num?)?.toInt() ?? 0,
  c['can_reply_privately'] != false,
);

/// Bình luận khách mà máy chủ bot lưu qua webhook trong 30 ngày, ở mọi bài (kể cả bài cũ ngoài [commentFeedPosts] bài
/// app đọc từ Facebook). Chỉ Page trong [pages]; chưa có nội dung bài (máy chủ chỉ biết mã bài), xem [withPostTexts].
Future<List<FbComment>> serverComments(String userToken, List<FbPage> pages, {DateTime? now}) async {
  final byId = {for (final p in pages) p.id: p};
  final rows = (await server('comments', {'userToken': userToken}))['comments'] as List? ?? const [];
  final privateUntil = (now ?? DateTime.now()).subtract(const Duration(days: 7)); // Facebook cho nhắn riêng trong 7 ngày
  return [
    for (final r in rows.whereType<Map>())
      if (byId['${r['page_id']}'] case final page? when '${r['id'] ?? ''}'.isNotEmpty && '${r['from_id']}' != page.id)
        () {
          final at = DateTime.tryParse('${r['at']}')?.toLocal() ?? DateTime(2000);
          final name = '${r['name'] ?? ''}';
          return FbComment(
            page,
            '${r['id']}',
            '${r['post'] ?? ''}',
            '',
            '${r['from_id'] ?? ''}',
            name.isEmpty ? 'Người dùng Facebook' : name,
            '${r['text'] ?? ''}',
            at,
            r['hidden'] == true,
            false,
            0,
            at.isAfter(privateUntil),
          );
        }(),
  ];
}

/// Điền nội dung bài cho các bình luận chưa có (đọc theo lô `?ids=`, 50 bài/lần). Lỗi thì giữ "bài viết".
Future<List<FbComment>> withPostTexts(List<FbComment> list) async {
  final texts = <String, String>{};
  final byPage = <String, (FbPage, Set<String>)>{};
  for (final c in list) {
    if (c.postText.isEmpty && c.postId.isNotEmpty) (byPage[c.page.id] ??= (c.page, <String>{})).$2.add(c.postId);
  }
  for (final (page, ids) in byPage.values) {
    final all = ids.toList();
    for (var i = 0; i < all.length; i += 50) {
      try {
        final r = await fbGet('/', page.token, {'ids': all.skip(i).take(50).join(','), 'fields': 'message'});
        r.forEach((k, v) {
          if (v is Map && '${v['message'] ?? ''}'.isNotEmpty) texts[k] = '${v['message']}';
        });
      } catch (_) {}
    }
  }
  return [
    for (final c in list)
      texts[c.postId] == null || c.postText.isNotEmpty
          ? c
          : (FbComment(c.page, c.id, c.postId, texts[c.postId]!, c.fromId, c.fromName, c.message, c.at, c.hidden, c.liked, c.replies, c.canPrivate)
              ..privateSent = c.privateSent),
  ];
}

/// Đọc lại từ Facebook số trả lời, đã thích, đã ẩn, còn nhắn riêng được không của các bình luận máy chủ lưu (webhook chỉ
/// ghi lúc khách bình luận, nên bình luận đã trả lời vẫn đếm là "Chưa trả lời"). Theo lô 50 mã; bình luận đã bị xoá trên
/// Facebook (lỗi 803 nêu rõ mã) thì bỏ khỏi danh sách; lỗi khác giữ nguyên như máy chủ lưu.
Future<List<FbComment>> withCommentState(List<FbComment> list) async {
  final gone = <FbComment>{};
  final byPage = <String, List<FbComment>>{};
  for (final c in list) {
    (byPage[c.page.id] ??= []).add(c);
  }
  await Future.wait(
    byPage.values.map((all) async {
      for (var i = 0; i < all.length; i += 50) {
        var ask = all.skip(i).take(50).toList();
        for (var turn = 0; turn < 3 && ask.isNotEmpty; turn++) {
          try {
            final r = await fbGet('/', ask.first.page.token, {
              'ids': ask.map((c) => c.id).join(','),
              'fields': 'comment_count,user_likes,is_hidden,can_reply_privately',
            });
            for (final c in ask) {
              if (r[c.id] case final Map v) {
                c
                  ..replies = (v['comment_count'] as num?)?.toInt() ?? c.replies
                  ..liked = v['user_likes'] == true
                  ..hidden = v['is_hidden'] is bool ? v['is_hidden'] as bool : c.hidden
                  ..canPrivate = v['can_reply_privately'] is bool ? v['can_reply_privately'] as bool : c.canPrivate;
              }
            }
            break;
          } on ApiError catch (e) {
            if (rateLimitCodes.contains(e.code) || e.tokenExpired) return;
            final ids = {for (final m in RegExp(r'\d+_\d+|\d{6,}').allMatches(e.message)) m[0]!};
            final dead = e.code == 803 ? ask.where((c) => ids.contains(c.id)).toSet() : const <FbComment>{};
            if (dead.isEmpty) break;
            gone.addAll(dead);
            ask = ask.where((c) => !dead.contains(c)).toList();
          } catch (_) {
            return; // rớt mạng: giữ như máy chủ lưu
          }
        }
      }
    }),
  );
  return list.where((c) => !gone.contains(c)).toList();
}

/// Trả lời bình luận. Rớt mạng / hết giờ chờ mà Facebook thật ra đã nhận (Page đã có trả lời cùng chữ) thì coi là xong,
/// không báo lỗi để người dùng bấm gửi lại ra 2 trả lời giống nhau.
Future<void> replyComment(FbComment c, String text) async {
  try {
    await fbPost('/${c.id}/comments', c.page.token, {'message': text});
  } catch (e) {
    if (!isNetworkError(e) || !await pageReplied(c, text)) rethrow;
  }
}

/// Page đã có trả lời [text] dưới bình luận [c] chưa (đọc 25 trả lời mới nhất). Lỗi khi đọc → false.
Future<bool> pageReplied(FbComment c, String text) async {
  try {
    final r = await fbGet('/${c.id}/comments', c.page.token, {'fields': 'message,from', 'order': 'reverse_chronological', 'limit': '25'});
    return (r['data'] as List? ?? const []).whereType<Map>().any((x) => '${x['from']?['id']}' == c.page.id && '${x['message'] ?? ''}'.trim() == text.trim());
  } catch (_) {
    return false;
  }
}

Future<void> likeComment(FbComment c) => fbPost('/${c.id}/likes', c.page.token, {});
Future<void> hideComment(FbComment c, bool hide) => fbPost('/${c.id}', c.page.token, {'is_hidden': hide});

/// Nhắn riêng cho người bình luận (mỗi bình luận chỉ một lần, trong 7 ngày). Trả PSID khách ('' nếu Facebook không trả).
Future<String> privateReply(FbComment c, String text) async =>
    '${(await fbPost('/${c.page.id}/messages', c.page.token, {
          'recipient': {'comment_id': c.id},
          'message': {'text': text},
        }))['recipient_id'] ?? ''}';

/// Hội thoại Messenger sẵn có với người bình luận, null nếu khách chưa từng nhắn Page.
/// Mã người bình luận thường khác PSID Messenger, nên thử theo mã trước rồi theo tên
/// trong 100 hội thoại gần nhất (chỉ nhận khi đúng một người trùng tên, tránh mở nhầm khách).
Future<Conversation?> commentConversation(FbComment c) async {
  if (c.fromId.isNotEmpty) {
    try {
      final conv = await findConversation(c.page, c.fromId);
      if (conv != null) return conv;
    } catch (_) {}
  }
  final same = (await loadConversations(c.page, limit: 100)).where((v) => v.customerName == c.fromName).toList();
  return same.length == 1 ? same.first : null;
}

/// Số người theo dõi từng Page (Graph).
Future<int?> pageFollowers(FbPage p) async => ((await fbGet('/${p.id}', p.token, {'fields': 'followers_count,fan_count'}))['followers_count'] as num?)?.toInt();

/// Ảnh đại diện khách qua Graph. Có Page không trả profile_pic → thử /{psid}/picture. Lỗi → ''.
/// Riêng lỗi giới hạn tần suất thì ném ra (ApiError mã trong [rateLimitCodes]) để bên gọi ngừng hỏi tiếp.
Future<String> profilePic(Conversation c) async {
  try {
    final p = '${(await fbGet('/${c.customerId}', c.page.token, {'fields': 'profile_pic'}))['profile_pic'] ?? ''}';
    if (p.isNotEmpty) return p;
  } on ApiError catch (e) {
    if (rateLimitCodes.contains(e.code)) rethrow;
  } catch (_) {}
  try {
    final d = (await fbGet('/${c.customerId}/picture', c.page.token, {'type': 'large', 'redirect': '0'}))['data'] as Map?;
    return d == null || d['is_silhouette'] == true ? '' : '${d['url'] ?? ''}';
  } on ApiError catch (e) {
    if (rateLimitCodes.contains(e.code)) rethrow;
    return '';
  } catch (_) {
    return '';
  }
}

/// Link trang cá nhân Facebook của khách, nếu Facebook chịu trả (thường chỉ một số khách/Page; giống PC). Không có → ''.
String fbProfileLink(dynamic v) {
  final u = tryLink('${v ?? ''}');
  if (u == null || u.scheme != 'https' || !{'www.facebook.com', 'facebook.com', 'm.facebook.com'}.contains(u.host)) return '';
  final p = u.path.replaceAll(RegExp(r'^/+|/+$'), '');
  if (p == 'profile.php' && RegExp(r'^\d{5,30}$').hasMatch(u.queryParameters['id'] ?? ''))
    return 'https://www.facebook.com/profile.php?id=${u.queryParameters['id']}';
  const bad = {
    'login',
    'checkpoint',
    'help',
    'privacy',
    'settings',
    'photo.php',
    'l.php',
    'home.php',
    'watch',
    'reel',
    'groups',
    'pages',
    'recover',
    'dialog',
    'share',
  };
  return RegExp(r'^[a-zA-Z0-9.]{3,100}$').hasMatch(p) && !bad.contains(p.toLowerCase()) ? 'https://www.facebook.com/$p' : '';
}

/// UID thật của khách trong link hội thoại Facebook trả về (giống PC, js/core.js): link dạng `/messages/t/<UID>`
/// hoặc Business Suite `?selected_item_id=<UID>`. Mã trùng PSID (không phải UID) thì bỏ.
String uidFromThreadLink(dynamic link, String psid) {
  var t = '${link ?? ''}'.trim();
  if (t.isEmpty) return '';
  if (t.startsWith('/')) t = 'https://www.facebook.com$t';
  final u = tryLink(t);
  if (u == null || !{'facebook.com', 'www.facebook.com', 'business.facebook.com', 'm.facebook.com'}.contains(u.host)) return '';
  final id =
      RegExp(r'^/messages/t/(\d{5,30})/?$').firstMatch(u.path)?.group(1) ??
      [
        u.queryParameters['selected_item_id'],
        u.queryParameters['threadid'],
        u.queryParameters['thread_id'],
      ].map((v) => (v ?? '').replaceFirst(RegExp(r'^user:'), '')).firstWhere((v) => RegExp(r'^\d{5,30}$').hasMatch(v), orElse: () => '');
  return id == psid ? '' : id;
}

/// Link trang cá nhân Facebook của khách, như Meta Business Suite:
/// link Facebook trả cho khách (ít khi có) → UID thật trong link hội thoại → ''.
Future<String> customerProfileLink(Conversation c) async {
  try {
    final l = fbProfileLink((await fbGet('/${c.customerId}', c.page.token, {'fields': 'link'}))['link']);
    if (l.isNotEmpty) return l;
  } catch (_) {}
  var convId = c.id;
  if (convId.isEmpty) {
    try {
      convId = (await findConversation(c.page, c.customerId))?.id ?? '';
    } catch (_) {}
  }
  if (convId.isEmpty) return '';
  Map<String, dynamic> t = const {};
  try {
    t = await fbGet('/$convId', c.page.token, {'fields': 'link,participants,senders'});
  } catch (_) {
    // Page không được đọc participants / senders: vẫn thử riêng link hội thoại.
    try {
      t = await fbGet('/$convId', c.page.token, {'fields': 'link'});
    } catch (_) {}
  }
  for (final k in ['participants', 'senders']) {
    for (final p in (t[k]?['data'] as List? ?? []).whereType<Map>()) {
      if ('${p['id']}' == c.page.id) continue;
      final l = fbProfileLink(p['link']);
      if (l.isNotEmpty) return l;
    }
  }
  final uid = uidFromThreadLink(t['link'], c.customerId);
  return uid.isEmpty ? '' : 'https://www.facebook.com/profile.php?id=$uid';
}

/// Link mở đúng hội thoại của khách mà Facebook trả về (trường `link` của hội thoại, thường là hộp thư Page / Business Suite).
/// Lỗi hoặc không có → ''.
Future<String> conversationLink(Conversation c) async {
  var convId = c.id;
  try {
    if (convId.isEmpty) convId = (await findConversation(c.page, c.customerId))?.id ?? '';
    if (convId.isEmpty) return '';
    var l = '${(await fbGet('/$convId', c.page.token, {'fields': 'link'}))['link'] ?? ''}'.trim();
    if (l.startsWith('/')) l = 'https://www.facebook.com$l';
    final u = Uri.tryParse(l);
    return u != null && u.scheme == 'https' && (u.host == 'facebook.com' || u.host.endsWith('.facebook.com')) ? l : '';
  } catch (_) {
    return '';
  }
}

// ── Bài đã đăng / đã lên lịch (Thêm › Bài đã đăng) ──
class PagePost {
  final FbPage page;
  final String id, picture, link;
  String message;
  DateTime at; // giờ đăng (bài đã đăng) hoặc giờ hẹn (bài lên lịch)
  final bool scheduled;
  final int reactions, comments, shares;
  final int views, reach; // lượt xem / tiếp cận (-1 = Facebook không trả số, vd thiếu quyền read_insights)
  bool viaServer = false; // bài có nút Gửi tin nhắn, máy chủ bot đăng đúng giờ
  String serverError = ''; // máy chủ đăng lỗi (lý do)
  PagePost(
    this.page,
    this.id,
    this.message,
    this.picture,
    this.link,
    this.at,
    this.scheduled, {
    this.reactions = 0,
    this.comments = 0,
    this.shares = 0,
    this.views = -1,
    this.reach = -1,
  });

  /// Đọc một bài từ Graph (published_posts / scheduled_posts).
  static PagePost fromJson(FbPage page, Map j, {required bool scheduled}) {
    final sched = graphTime(j['scheduled_publish_time']);
    final at = scheduled && sched != null ? sched : DateTime.tryParse('${j['created_time'] ?? ''}')?.toLocal() ?? DateTime(2000);
    int total(dynamic v) => ((v is Map ? (v['summary'] is Map ? v['summary']['total_count'] : v['count']) : null) as num?)?.toInt() ?? 0;
    final id = '${j['id'] ?? ''}';
    int insight(String name) {
      final d = j['insights'] is Map ? j['insights']['data'] : null;
      for (final m in (d is List ? d : const []).whereType<Map>()) {
        final v = m['values'] is List && (m['values'] as List).isNotEmpty ? (m['values'] as List).first : null;
        if (m['name'] == name && v is Map && v['value'] is num) return (v['value'] as num).toInt();
      }
      return -1;
    }

    return PagePost(
      page,
      id,
      '${j['message'] ?? ''}',
      '${j['full_picture'] ?? ''}',
      '${j['permalink_url'] ?? ''}'.isNotEmpty ? '${j['permalink_url']}' : 'https://www.facebook.com/$id',
      at,
      scheduled,
      reactions: total(j['reactions']),
      comments: total(j['comments']),
      shares: total(j['shares']),
      views: insight('post_media_view'),
      reach: insight('post_total_media_view_unique'),
    );
  }
}

/// Bài đã đăng của một Page, mới nhất trước. Bài hẹn giờ không đọc từ Facebook (Graph hay trả thiếu):
/// app giữ lịch trên máy chủ bot, xem [loadServerScheduled].
/// Kèm số tương tác, lượt xem, tiếp cận; Page không cho đọc (thiếu quyền) thì đọc lại không kèm số.
Future<List<PagePost>> loadPagePosts(FbPage page, {int limit = 25}) async {
  const base = 'id,message,full_picture,permalink_url,created_time';
  const stats = '$base,shares,reactions.summary(true).limit(0),comments.summary(true).limit(0)';
  // Lượt xem / tiếp cận cần quyền read_insights; thiếu quyền thì đọc lại không kèm, rồi không kèm cả số tương tác.
  var r = <String, dynamic>{};
  for (final f in ['$stats,insights.metric(post_media_view,post_total_media_view_unique)', stats, base]) {
    try {
      r = await fbGet('/${page.id}/published_posts', page.token, {'fields': f, 'limit': '$limit'});
      break;
    } on ApiError catch (e) {
      if (e.tokenExpired || f == base) rethrow;
    }
  }
  return [for (final j in (r['data'] as List? ?? []).whereType<Map>()) PagePost.fromJson(page, j, scheduled: false)];
}

/// Facebook chỉ nhận giờ hẹn từ 10 phút đến 75 ngày kể từ lúc gửi. Trả câu lỗi, null nếu hợp lệ.
String? scheduleTimeError(DateTime at, [DateTime? now]) {
  final n = now ?? DateTime.now();
  if (at.isBefore(n.add(const Duration(minutes: 10)))) return 'Giờ hẹn phải sau hiện tại ít nhất 10 phút.';
  if (at.isAfter(n.add(const Duration(days: 75)))) return 'Facebook chỉ cho hẹn trước tối đa 75 ngày.';
  return null;
}

int unixSeconds(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

/// Giờ Graph trả về dạng số giây (1766030400), chuỗi số ("1766030400") hoặc chuỗi giờ ("2026-12-18T03:00:00+0000").
/// Trước đây chỉ đọc dạng số: dạng chuỗi làm bài hẹn hiện sai giờ / Tổng quan báo nhầm "không có bài lên lịch".
DateTime? graphTime(Object? v) {
  if (v is num) return DateTime.fromMillisecondsSinceEpoch(v.toInt() * 1000);
  final s = '${v ?? ''}'.trim();
  if (s.isEmpty) return null;
  final n = int.tryParse(s);
  return n != null ? DateTime.fromMillisecondsSinceEpoch(n * 1000) : DateTime.tryParse(s)?.toLocal();
}

Future<void> editPostText(PagePost p, String text) => fbPost('/${p.id}', p.page.token, {'message': text});
Future<void> deletePagePost(PagePost p) => fbDelete('/${p.id}', p.page.token);
Future<void> publishScheduledNow(PagePost p) => fbPost('/${p.id}', p.page.token, {'is_published': true});
