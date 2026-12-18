import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/msgbutton.dart';

void main() {
  final old = client;
  tearDown(() => client = old);
  final page = FbPage('p1', 'Shop', 'tok', '');
  PagePost post({bool server = true}) => PagePost.fromJson(page, {'id': 'p1_9', 'message': 'x'}, scheduled: true)..viaServer = server;

  test('R5-09 huỷ bài có nút: bỏ lịch máy chủ trước, bài đã mất trên Facebook vẫn huỷ được', () async {
    final calls = <String>[];
    client = MockClient((r) async {
      if (r.method == 'DELETE') {
        calls.add('fb');
        return http.Response(jsonEncode({'error': {'message': 'Object with ID p1_9 does not exist', 'code': 100}}), 400);
      }
      calls.add('server:${jsonDecode(r.body)['op']}');
      return http.Response(jsonEncode({'ok': true}), 200);
    });
    await deleteOrCancelPost('u', post());
    expect(calls, ['server:cancel', 'fb']);
  });

  test('R5-09 bài thường: lỗi Facebook vẫn báo lỗi, không gọi máy chủ', () async {
    final calls = <String>[];
    client = MockClient((r) async {
      calls.add(r.method);
      return http.Response(jsonEncode({'error': {'message': 'does not exist', 'code': 100}}), 400);
    });
    await expectLater(deleteOrCancelPost('u', post(server: false)), throwsA(isA<ApiError>()));
    expect(calls, ['DELETE']);
  });
}
