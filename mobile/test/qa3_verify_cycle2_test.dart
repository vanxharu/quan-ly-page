import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/main.dart' show isAccountPrefKey;
import 'package:quanlypage/msgbutton.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response j(Object o) => http.Response(jsonEncode(o), 200, headers: {'content-type': 'application/json'});

/// Graph giả: tài khoản quảng cáo act_9 → bài ẩn 1_55. [admin] trả lời fb-admin.
var deleteOk = true; // QA-402: xoá bài ẩn trên Facebook được hay không

MockClient fake(Future<http.Response> Function(Map body) admin, {List<String>? calls}) => MockClient((r) async {
  final u = r.url.toString();
  calls?.add('${r.method} ${r.url.path}');
  if (u.contains('/me/permissions')) return j({'data': [{'permission': 'ads_management', 'status': 'granted'}]});
  if (u.contains('/me/adaccounts')) return j({'data': [{'id': 'act_9', 'account_status': 1}]});
  if (u.contains('/act_9/adimages')) return j({'images': {'a.jpg': {'hash': 'H'}}});
  if (u.contains('/act_9/adcreatives')) return j({'id': 'cr1'});
  if (u.contains('/cr1')) return j({'effective_object_story_id': '1_55'});
  if (u.contains('functions/v1/fb-admin')) return admin(jsonDecode(r.body) as Map);
  if (r.method == 'DELETE' && r.url.path.endsWith('/1_55') && deleteOk) return j({'success': true});
  return http.Response('{}', 404);
});

void main() {
  final page = FbPage('1', 'Shop', 'pt', '');
  final at = DateTime.utc(2026, 12, 18, 12, 30);

  test('QA-201: serverRetryable', () {
    expect(serverRetryable('flows', {'userToken': 't'}), isTrue);
    expect(serverRetryable('flows', {'userToken': 't', 'save': []}), isFalse);
    expect(serverRetryable('flows', {'userToken': 't', 'remove': ['x']}), isFalse);
    expect(serverRetryable('post_schedule', {'op': 'cancel'}), isFalse); // QA-401
    for (final op in ['add', 'update', 'list']) {
      expect(serverRetryable('post_schedule', {'op': op}), isTrue);
    }
    expect(serverRetryable('run_flow', {}), isFalse);
  });

  test('QA-302: adAccountId là khoá của tài khoản (xoá khi đăng xuất)', () {
    expect(isAccountPrefKey('adAccountId'), isTrue);
  });

  test('QA-301: add rớt mạng, list có post_id → coi là đã hẹn', () async {
    SharedPreferences.setMockInitialValues({});
    client = fake((b) async {
      if (b['op'] == 'add') throw http.ClientException('Connection closed');
      return j({'posts': [{'post_id': '1_55', 'page_id': '1', 'publish_at': at.toIso8601String(), 'status': 'pending'}]});
    });
    expect(await publishWithButton(page, 'ut', 'Bài', image: [1], at: at, poll: Duration.zero), '1_55');
  });

  test('QA-301: add rớt mạng, list không có → ButtonUnavailable', () async {
    SharedPreferences.setMockInitialValues({});
    client = fake((b) async {
      if (b['op'] == 'add') throw http.ClientException('Connection closed');
      return j({'posts': []});
    });
    final calls = <String>[];
    client = fake((b) async {
      if (b['op'] == 'add') throw http.ClientException('Connection closed');
      return j({'posts': []});
    }, calls: calls);
    deleteOk = true;
    await expectLater(publishWithButton(page, 'ut', 'Bài', image: [1], at: at, poll: Duration.zero), throwsA(isA<ButtonUnavailable>()));
    expect(calls.where((c) => c.startsWith('DELETE') && c.endsWith('/1_55')), isNotEmpty, reason: 'QA-402: xoá bài ẩn trước khi hẹn cách thường');
  });

  test('QA-402: add rớt mạng, list không có, xoá bài ẩn lỗi → lỗi thường (không hẹn thêm bài thứ 2)', () async {
    SharedPreferences.setMockInitialValues({});
    client = fake((b) async {
      if (b['op'] == 'add') throw http.ClientException('Connection closed');
      return j({'posts': []});
    });
    deleteOk = false;
    try {
      await expectLater(
        publishWithButton(page, 'ut', 'Bài', image: [1], at: at, poll: Duration.zero),
        throwsA(predicate((e) => e is! ButtonUnavailable)),
      );
    } finally {
      deleteOk = true;
    }
  });

  test('QA-301: add rớt mạng, list cũng lỗi → lỗi thường (không đăng cách khác)', () async {
    SharedPreferences.setMockInitialValues({});
    client = fake((b) async => throw http.ClientException('down'));
    await expectLater(
      publishWithButton(page, 'ut', 'Bài', image: [1], at: at, poll: Duration.zero),
      throwsA(predicate((e) => e is! ButtonUnavailable)),
    );
  });

  test('QA-301: máy chủ trả lỗi rõ ràng → ButtonUnavailable, không gọi list', () async {
    SharedPreferences.setMockInitialValues({});
    final ops = <String>[];
    client = fake((b) async {
      ops.add('${b['op']}');
      return j({'error': 'Máy chủ chưa có quyền Page này'});
    });
    await expectLater(publishWithButton(page, 'ut', 'Bài', image: [1], at: at, poll: Duration.zero), throwsA(isA<ButtonUnavailable>()));
    expect(ops, ['add']);
  });

  test('QA-302: lỗi Graph (không phải giới hạn) → quên adAccountId; giới hạn tần suất → giữ', () async {
    SharedPreferences.setMockInitialValues({'adAccountId': 'act_9'});
    client = MockClient((r) async {
      final u = r.url.toString();
      if (u.contains('/me/permissions')) return j({'data': [{'permission': 'ads_management', 'status': 'granted'}]});
      return http.Response(jsonEncode({'error': {'message': 'x', 'code': u.contains('adimages') ? 100 : 100}}), 400);
    });
    await expectLater(publishWithButton(page, 'ut', 'Bài', image: [1], at: at, poll: Duration.zero), throwsA(isA<ButtonUnavailable>()));
    expect((await SharedPreferences.getInstance()).getString('adAccountId'), isNull);

    SharedPreferences.setMockInitialValues({'adAccountId': 'act_9'});
    client = MockClient((r) async {
      if (r.url.toString().contains('/me/permissions')) return j({'data': [{'permission': 'ads_management', 'status': 'granted'}]});
      return http.Response(jsonEncode({'error': {'message': 'slow', 'code': 17}}), 400);
    });
    await expectLater(publishWithButton(page, 'ut', 'Bài', image: [1], at: at, poll: Duration.zero), throwsA(isA<ButtonUnavailable>()));
    expect((await SharedPreferences.getInstance()).getString('adAccountId'), 'act_9');
  });

  test('QA-303: trang sau rớt mạng → không đọc trang sau của bài khác', () async {
    final now = DateTime.utc(2026, 12, 17);
    var pagingCalls = 0;
    Map post(String id) => {
      'id': id,
      'created_time': now.toIso8601String(),
      'comments': {
        'data': [{'id': '${id}_c', 'message': 'hi', 'from': {'id': '9', 'name': 'A'}, 'created_time': now.toIso8601String()}],
        'paging': {'next': 'https://graph.facebook.com/next_$id'},
      },
    };
    client = MockClient((r) async {
      if (r.url.path.contains('next_')) {
        pagingCalls++;
        throw http.ClientException('down');
      }
      return j({'data': [post('1_1'), post('1_2'), post('1_3')]});
    });
    final out = await loadComments(page, now: now);
    expect(out.length, 3);
    expect(pagingCalls, 1);
  });
}
