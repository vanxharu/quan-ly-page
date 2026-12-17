// QA vòng 3 (AGENT 2): hai test này thất bại trên mã trước khi sửa (lỗi QA-201, QA-202); nay phải xanh.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';

void main() {
  test('QA-201: server() không được tự gửi lại thao tác không idempotent (run_flow) khi kết nối đóng giữa chừng', () async {
    final actions = <String>[];
    Future<http.Response> handler(http.Request r) async {
      actions.add('${jsonDecode(r.body)['action']}');
      // Máy chủ đã nhận và chạy kịch bản, rồi kết nối rớt lúc đang trả kết quả.
      if (actions.length == 1) throw http.ClientException('Connection closed while receiving data');
      return http.Response('{"ok":true}', 200);
    }

    final old = client;
    client = MockClient(handler);
    try {
      // http.Client() trong server() dùng client của zone (runWithClient) → không ra mạng thật.
      await http.runWithClient(
        () => server('run_flow', {'userToken': 'x', 'pageId': '1', 'psid': '2', 'flowId': 'f'}).catchError((_) => <String, dynamic>{}),
        () => MockClient(handler),
      );
    } finally {
      client = old;
    }
    expect(actions.where((a) => a == 'run_flow').length, 1, reason: 'kịch bản bị gửi cho khách 2 lần');
  });

  test('QA-202: một trang bình luận tải lỗi mạng không được làm mất toàn bộ bình luận của Page', () async {
    final now = DateTime.now();
    final page = FbPage('p1', 'Shop', 'tok', '');
    final old = client;
    client = MockClient((r) async {
      if (r.url.path.endsWith('/p1/feed')) {
        return http.Response(
          jsonEncode({
            'data': [
              {
                'id': 'p1_1',
                'message': 'bài',
                'created_time': now.toUtc().toIso8601String(),
                'comments': {
                  'data': [
                    {'id': 'c1', 'message': 'hi', 'from': {'id': 'u1', 'name': 'A'}, 'created_time': now.toUtc().toIso8601String()},
                  ],
                  'paging': {'next': 'https://graph.facebook.com/v25.0/p1_1/comments?after=X'},
                },
              },
            ],
          }),
          200,
        );
      }
      throw TimeoutException('chậm'); // trang 2 bình luận: mạng chập chờn
    });
    try {
      final list = await loadComments(page, now: now);
      expect(list.map((c) => c.id), ['c1']);
    } catch (e) {
      fail('loadComments ném lỗi $e → cả Page hiện banner lỗi, mất bình luận trang 1');
    } finally {
      client = old;
    }
  });
}
