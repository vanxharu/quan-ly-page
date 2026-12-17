// Vòng ổn định 3 (17/12 tối): test cho các lỗi R4-xx sau khi sửa.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/main.dart';
import 'package:quanlypage/post.dart';

void main() {
  final page = FbPage('111', 'Shop A', 'tok', '');

  group('R4-01 Page đã bỏ chọn vẫn tìm được theo mã (đơn / báo giá nhắn khách)', () {
    tearDown(() {
      session.hiddenPages = {};
      session.pages = [];
    });
    test('pageById tìm cả Page ẩn; session.pages không có Page ẩn', () {
      session.pages = [page, FbPage('222', 'Shop B', 't2', '')];
      session.hiddenPages = {'111'};
      session.pages = session.allPages; // xoá bộ nhớ tạm danh sách
      expect(session.pages.map((p) => p.id), ['222']);
      expect(session.pageById('111')?.name, 'Shop A');
      expect(session.pageById('999'), isNull);
    });
  });

  group('R4-02 Đăng ngay mà rớt mạng: không ra 2 bài, không mời "thử lại" mù', () {
    late http.Client old;
    setUp(() => old = client);
    tearDown(() => client = old);

    String feedWith(String msg) => jsonEncode({
      'data': [
        {'id': '111_9', 'message': msg, 'created_time': DateTime.now().toUtc().toIso8601String()},
      ],
    });

    test('bài chữ không nút: hết giờ chờ nhưng bài đã lên → dùng bài đó', () async {
      var posts = 0;
      client = MockClient((r) async {
        if (r.method == 'POST') {
          posts++;
          throw TimeoutException('x');
        }
        return http.Response.bytes(utf8.encode(feedWith('Xin chào cả nhà')), 200, headers: {'content-type': 'application/json; charset=UTF-8'});
      });
      expect(await publishPost(page, 'Xin chào cả nhà', button: false), '111_9');
      expect(posts, 1);
    });

    test('bài chữ có nút: rớt mạng, chưa thấy bài → báo "có thể đã lên", KHÔNG đăng lại cách khác', () async {
      var posts = 0;
      client = MockClient((r) async {
        if (r.method == 'POST') {
          posts++;
          throw http.ClientException('reset');
        }
        return http.Response(jsonEncode({'data': []}), 200);
      });
      await expectLater(publishPost(page, 'Bài mới'), throwsA(isA<PostUncertain>()));
      expect(posts, 1, reason: 'trước đây lỗi mạng không dò bài, người dùng bấm lại ra 2 bài');
      expect(postError(PostUncertain()), contains('có thể vẫn đã lên'));
    });

    test('bài chữ có nút: Facebook trả lỗi (đã trả lời) vẫn đăng kèm link như cũ', () async {
      var posts = 0;
      client = MockClient((r) async {
        if (r.method == 'POST') {
          posts++;
          return posts == 1
              ? http.Response(jsonEncode({'error': {'message': 'Invalid call_to_action', 'code': 100}}), 400)
              : http.Response(jsonEncode({'id': '111_5'}), 200);
        }
        return http.Response(jsonEncode({'data': []}), 200);
      });
      expect(await publishPost(page, 'Bài mới'), '111_5');
      expect(posts, 2);
    });

    test('hẹn giờ: lỗi mạng giữ nguyên (không dò /feed)', () async {
      var gets = 0;
      client = MockClient((r) async {
        if (r.method == 'GET') gets++;
        throw http.ClientException('reset');
      });
      await expectLater(
        guardDuplicate(page, 'x', DateTime.now().add(const Duration(hours: 1)), () => throw http.ClientException('reset')),
        throwsA(isA<http.ClientException>()),
      );
      expect(gets, 0);
    });

    test('bài nhiều ảnh: bước cuối hết giờ chờ nhưng đã lên → dùng bài đó', () async {
      client = MockClient((r) async => http.Response.bytes(utf8.encode(feedWith('Ảnh mới\n\n💬 Nhắn tin')), 200, headers: {'content-type': 'application/json; charset=UTF-8'}));
      expect(await guardDuplicate(page, 'Ảnh mới', null, () => throw TimeoutException('x')), '111_9');
    });
  });
}
