// Gọi Facebook Graph API, máy chủ bot (Supabase fb-admin) và API Baostar. Giống phần web (js/core.js, js/inbox.js, js/services.js).
import 'dart:convert';

import 'package:http/http.dart' as http;

const graph = 'https://graph.facebook.com/v25.0';
const fbAdmin = 'https://kpzkokyndacmzuvyaxsc.supabase.co/functions/v1/fb-admin';
const supabaseKey = 'sb_publishable_MWXmQ59hooGPVZEtGaqkIA_XOvzsxlZ'; // khoá công khai, như trang web

class ApiError implements Exception {
  final String message;
  final int? code;
  ApiError(this.message, [this.code]);
  bool get tokenExpired => code == 190;
  @override
  String toString() => message;
}

http.Client client = http.Client();

Future<Map<String, dynamic>> fbGet(String path, String token, [Map<String, String> q = const {}]) async {
  final url = path.startsWith('http') ? Uri.parse(path) : Uri.parse('$graph$path').replace(queryParameters: {...q, 'access_token': token});
  return _graphResult(await client.get(url));
}

Future<Map<String, dynamic>> fbPost(String path, String token, Map<String, dynamic> body) async => _graphResult(
  await client.post(
    Uri.parse('$graph$path').replace(queryParameters: {'access_token': token}),
    headers: {'content-type': 'application/json'},
    body: jsonEncode(body),
  ),
);

Map<String, dynamic> _graphResult(http.Response r) {
  final j = _json(r.body);
  final e = j['error'];
  if (e is Map) throw ApiError('${e['message'] ?? 'Lỗi Facebook'}', (e['code'] as num?)?.toInt());
  if (r.statusCode >= 400) throw ApiError('Facebook trả lỗi HTTP ${r.statusCode}');
  return j;
}

Map<String, dynamic> _json(String s) {
  try {
    final v = jsonDecode(s);
    return v is Map<String, dynamic> ? v : {'data': v};
  } catch (_) {
    return {};
  }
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
  final String id, snippet, customerId, customerName;
  final DateTime updated;
  final int unread;
  Conversation(this.page, this.id, this.snippet, this.customerId, this.customerName, this.updated, this.unread);

  factory Conversation.fromJson(FbPage page, Map<String, dynamic> c) {
    final people = (c['participants']?['data'] as List? ?? []).cast<Map>();
    final other = people.firstWhere((p) => '${p['id']}' != page.id, orElse: () => {});
    return Conversation(
      page,
      '${c['id']}',
      '${c['snippet'] ?? ''}',
      '${other['id'] ?? ''}',
      '${other['name'] ?? 'Khách'}',
      DateTime.tryParse('${c['updated_time']}') ?? DateTime(2000),
      (c['unread_count'] as num?)?.toInt() ?? 0,
    );
  }
}

const _convFields = 'id,updated_time,snippet,unread_count,participants';

Future<List<Conversation>> loadConversations(FbPage page, {int limit = 25}) async {
  final r = await fbGet('/${page.id}/conversations', page.token, {'platform': 'messenger', 'fields': _convFields, 'limit': '$limit'});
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
  Message(this.text, this.fromId, this.at, this.images);
}

Future<List<Message>> loadMessages(Conversation c) async {
  final r = await fbGet('/${c.id}/messages', c.page.token, {'fields': 'message,from,created_time,attachments{image_data,name}', 'limit': '40'});
  return (r['data'] as List? ?? [])
      .map((m) {
        final atts = (m['attachments']?['data'] as List? ?? []);
        final imgs = atts.map((a) => a['image_data']?['url']).whereType<String>().toList();
        final files = atts.where((a) => a['image_data'] == null).map((a) => '[${a['name'] ?? 'tệp đính kèm'}]');
        final text = [if ('${m['message'] ?? ''}'.isNotEmpty) '${m['message']}', ...files].join('\n');
        return Message(text, '${m['from']?['id'] ?? ''}', DateTime.tryParse('${m['created_time']}') ?? DateTime(2000), imgs);
      })
      .toList()
      .reversed
      .toList();
}

/// Page chỉ nhắn được trong 24 giờ kể từ tin cuối của khách (chính sách Messenger).
Future<void> sendText(Conversation c, String text) => fbPost('/${c.page.id}/messages', c.page.token, {
  'recipient': {'id': c.customerId},
  'messaging_type': 'RESPONSE',
  'message': {'text': text},
});

// ── Máy chủ bot ──
Future<Map<String, dynamic>> server(String action, Map<String, dynamic> body) async {
  final r = await client.post(
    Uri.parse(fbAdmin),
    headers: {'content-type': 'application/json', 'apikey': supabaseKey, 'authorization': 'Bearer $supabaseKey'},
    body: jsonEncode({'action': action, ...body}),
  );
  final j = _json(r.body);
  if (j['error'] != null) throw ApiError('${j['error']}');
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
  SmmService(this.id, this.name, this.category, this.rate, this.min, this.max);
  bool get needsComments => RegExp(r'comment|bình luận', caseSensitive: false).hasMatch('$name $category');
  double cost(int qty) => rate * qty / 1000;
}

num? _num(dynamic v) => v is num ? v : num.tryParse('$v');

/// Danh sách dịch vụ có thể là mảng, { data: [...] }, { services: [...] } hoặc object theo mã dịch vụ.
List<SmmService> parseServices(dynamic v) {
  final List raw = v is List
      ? v
      : v is Map && v['data'] is List
      ? v['data']
      : v is Map && v['services'] is List
      ? v['services']
      : v is Map
      ? v.values.whereType<Map>().toList()
      : [];
  return raw
      .whereType<Map>()
      .map(
        (x) => SmmService(
          '${x['service'] ?? x['id'] ?? x['service_id']}',
          '${x['name'] ?? ''}',
          '${x['category'] ?? ''}',
          (_num(x['rate'] ?? x['price']) ?? 0).toDouble(),
          (_num(x['min']) ?? 1).toInt(),
          (_num(x['max']) ?? 1000000000).toInt(),
        ),
      )
      .toList();
}

class Baostar {
  final String url, key;
  Baostar(this.key, [this.url = baostarDefaultUrl]);

  Future<dynamic> call(String action, [Map<String, dynamic> params = const {}]) async {
    if (key.isEmpty) throw ApiError('Chưa nhập API key Baostar (tab Cài đặt).');
    final r = await client.post(
      Uri.parse(url),
      headers: {'content-type': 'application/json', 'accept': 'application/json'},
      body: jsonEncode({'key': key, 'action': action, ...params}),
    );
    dynamic j;
    try {
      j = jsonDecode(r.body);
    } catch (_) {
      throw ApiError('API Baostar trả về không phải JSON (HTTP ${r.statusCode})');
    }
    return unwrapSmm(j);
  }

  Future<List<SmmService>> services() async {
    final list = parseServices(await call('services'));
    if (list.isEmpty) throw ApiError('Baostar không trả về dịch vụ nào. Kiểm tra lại API key.');
    return list;
  }

  Future<String> balance() async {
    final j = await call('balance');
    return j is Map ? '${j['balance']} ${j['currency'] ?? ''}'.trim() : '$j';
  }

  /// Tạo đơn, trả mã đơn.
  Future<String> add(SmmService s, String link, int qty, {String comments = ''}) async {
    final j = await call('add', {'service': int.tryParse(s.id) ?? s.id, 'link': link, 'quantity': qty, if (s.needsComments) 'comments': comments});
    final id = j is Map ? (j['order'] ?? j['order_id'] ?? j['id']) : null;
    if (id == null) throw ApiError('Baostar không trả mã đơn: ${jsonEncode(j)}');
    return '$id';
  }

  Future<String> status(String order) async {
    final j = await call('status', {'order': order});
    if (j is! Map) return '$j';
    final rem = j['remains'] != null ? ' · còn ${j['remains']}' : '';
    return '${j['status'] ?? '?'}$rem';
  }
}
