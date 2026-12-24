import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/watch.dart';
import 'package:shared_preferences/shared_preferences.dart';

final page = FbPage('P', 'Shop', 't', '');
String iso(DateTime t) => '${t.toUtc().toIso8601String().substring(0, 19)}+0000';

/// Hội thoại Graph; [msgs] mới trước như Facebook trả: (người gửi, chữ, giờ).
Map<String, dynamic> conv(String psid, List<(String, String, DateTime)> msgs, {int unread = 1}) => {
  'id': 't_$psid',
  'snippet': msgs.first.$2,
  'updated_time': iso(msgs.first.$3),
  'unread_count': unread,
  'participants': {
    'data': [
      {'id': psid, 'name': 'Khách $psid'},
      {'id': 'P', 'name': 'Shop'},
    ],
  },
  'messages': {
    'data': [
      for (final (f, t, at) in msgs) {'from': {'id': f}, 'message': t, 'created_time': iso(at)},
    ],
  },
};
Conversation c(Map<String, dynamic> j) => Conversation.fromJson(page, j);

/// Máy chủ bot theo [status], Facebook trả [convs].
void mockNet(int Function() status, List<Map<String, dynamic>> Function() convs) {
  client = MockClient((r) async {
    if (r.url.host.contains('supabase')) return http.Response('{}', status());
    return http.Response(jsonEncode({'data': r.url.path.endsWith('/conversations') ? convs() : []}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
  });
}

void main() {
  final t0 = DateTime.now().subtract(const Duration(minutes: 10));
  DateTime at(int s) => t0.add(Duration(seconds: s));
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    serverLocked.value = false;
  });
  tearDown(() => client = http.Client());

  test('Tin mới của khách: báo; Page đã trả lời thì thôi; tự động trả lời của Facebook thì vẫn báo', () {
    List<String> texts(Map<String, dynamic> j) => [for (final d in freshMessages([c(j)], at(0))) '${d['text']}'];
    expect(texts(conv('u', [('u', 'b', at(20)), ('u', 'a', at(10)), ('u', 'cũ', at(-5))])), ['a', 'b']);
    expect(texts(conv('u', [('P', 'dạ', at(90)), ('u', 'a', at(10))])), isEmpty);
    expect(texts(conv('u', [('P', 'Chào bạn', at(12)), ('u', 'a', at(10))])), ['a']);
    expect(texts(conv('u', [('u', '', at(10))])), ['[ảnh / tệp]']);
  });

  test('Trả lời rồi thì không tô đậm dù Facebook còn đếm chưa đọc', () {
    expect(c(conv('u', [('P', 'dạ', at(90)), ('u', 'a', at(10))], unread: 3)).unread, 0);
    expect(c(conv('u', [('u', 'a', at(10))], unread: 3)).unread, 3);
  });

  test('Lần đầu chỉ đặt mốc, sau đó mỗi tin báo đúng một lần; nhiều Page cùng lúc không mất mốc', () async {
    final now = DateTime.now(), p2 = FbPage('Q', 'B', 't', '');
    expect(await takeFresh(page, [c(conv('u', [('u', 'cũ', at(1))]))]), isEmpty);
    final l = [c(conv('u', [('u', 'mới', now.add(const Duration(seconds: 5)))]))];
    final r = await Future.wait([takeFresh(page, l), takeFresh(p2, [])]);
    expect(r[0].single['text'], 'mới');
    expect(await takeFresh(page, l), isEmpty);
    expect((jsonDecode((await SharedPreferences.getInstance()).getString(watchMarksKey)!) as Map).keys, {'P', 'Q'});
  });

  test('Hạn mức Graph đọc từ tiêu đề', () {
    expect(fbUsage({}), 0);
    expect(fbUsage({'x-app-usage': '{"call_count":28,"total_time":25,"total_cputime":31}'}), 31);
    expect(fbUsage({'x-business-use-case-usage': '{"1":[{"type":"pages","call_count":80,"total_cputime":2,"total_time":3,"estimated_time_to_regain_access":99}]}'}), 80);
  });

  test('Dịch vụ nền: báo tin mới, bỏ Page đã ẩn, dừng khi đăng xuất hoặc máy chủ mở lại', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    FlutterSecureStorage.setMockInitialValues({
      'fbToken': 'x',
      'pages': jsonEncode([
        {'id': 'P', 'name': 'Shop', 'token': 't', 'picture': ''},
        {'id': 'H', 'name': 'Ẩn', 'token': 't', 'picture': ''},
      ]),
    });
    final mark = at(0).millisecondsSinceEpoch;
    SharedPreferences.setMockInitialValues({
      'hiddenPages': ['H'],
      watchMarksKey: jsonEncode({'P': mark, 'H': mark}),
    });
    var status = 402;
    mockNet(() => status, () => [conv('u', [('u', 'alo', at(10))])]);
    final shown = <String>[];
    Future<void> show(Map<String, dynamic> d) async => shown.add('${d['pageId']}:${d['text']}');
    expect(await watchTick(0, show: show), true);
    expect(await watchTick(30, show: show), true);
    expect(shown, ['P:alo']);
    status = 200;
    expect(await watchTick(60, show: show), false);
    FlutterSecureStorage.setMockInitialValues({});
    expect(await watchTick(1, show: show), false);
  });

  test('Máy chủ mở lại: quét Facebook lượt cuối rồi mới dừng, không sót tin vừa tới', () async {
    FlutterSecureStorage.setMockInitialValues({
      'fbToken': 'x',
      'pages': jsonEncode([
        {'id': 'P', 'name': 'Shop', 'token': 't', 'picture': ''},
      ]),
    });
    SharedPreferences.setMockInitialValues({
      watchMarksKey: jsonEncode({'P': at(0).millisecondsSinceEpoch}),
    });
    mockNet(() => 200, () => [conv('u', [('u', 'còn không shop', at(10))])]);
    final shown = <String>[];
    expect(await watchTick(30, show: (d) async => shown.add('${d['text']}')), false);
    expect(shown, ['còn không shop']);
    expect((await SharedPreferences.getInstance()).getString(watchMarksKey), isNull);
  });
}
