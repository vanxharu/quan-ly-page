import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/inbox.dart';
import 'package:quanlypage/main.dart';
import 'package:quanlypage/push.dart';
import 'package:quanlypage/watch.dart';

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

// Tệp riêng: hàng chờ ghi mốc (_marksQueue) tạo ở giờ thật của bài thử khác thì đứng yên trong giờ giả của testWidgets.
void main() {
  final t0 = DateTime.now().subtract(const Duration(minutes: 10));
  DateTime at(int s) => t0.add(Duration(seconds: s));
  tearDown(() => client = http.Client());

  testWidgets('Máy chủ khoá: hộp thư đang mở tự hiện tin mới từ Facebook, dịch vụ nền được bật; mở lại thì tắt', (t) async {
    final calls = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('quanlypage/update'), (m) async {
      calls.add(m.method);
      return true;
    });
    var status = 402, convs = [conv('u', [('u', 'câu cũ', at(0))])];
    mockNet(() => status, () => convs);
    session.token = 'x';
    session.allPages = [page];
    session.vault = Vault([], {}, '', '');
    Watch.init(() => session.token);
    final got = <String>[];
    void on() => got.add('${Push.incoming.value?['text']}');
    Push.incoming.addListener(on);
    await t.pumpWidget(const MaterialApp(home: InboxScreen()));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    expect(find.textContaining('câu cũ'), findsOneWidget);
    expect(calls, contains('watchStart'));
    await t.pump(const Duration(seconds: 31));
    await t.pump(const Duration(seconds: 1));
    convs = [conv('u', [('u', 'câu mới', DateTime.now().add(const Duration(seconds: 2))), ('u', 'câu cũ', at(0))])];
    await t.pump(const Duration(seconds: 31));
    await t.pump(const Duration(seconds: 1));
    expect(find.textContaining('câu mới'), findsOneWidget);
    expect(got, ['câu mới']);
    status = 200;
    await t.pump(const Duration(minutes: 5));
    await t.pump(const Duration(seconds: 1));
    expect(serverLocked.value, false);
    expect(calls.last, 'watchStop');
    Push.incoming.removeListener(on);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
