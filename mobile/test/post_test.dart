import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/pageextra.dart';
import 'package:quanlypage/post.dart';

void main() {
  test('withMessengerLine adds the m.me link once', () {
    expect(messengerLink('123'), 'https://m.me/123');
    expect(withMessengerLine('123', 'Giảm giá  '), 'Giảm giá\n\n💬 Nhắn tin cho Page: https://m.me/123');
    expect(withMessengerLine('123', ''), '💬 Nhắn tin cho Page: https://m.me/123');
    final once = withMessengerLine('123', 'A');
    expect(withMessengerLine('123', once), once);
    expect(withMessengerLine('123', 'Nhắn m.me/123 nhé'), 'Nhắn m.me/123 nhé');
  });
  test('tắt nút: bài chữ, bài ảnh, reel vẫn có link m.me của Page ở cuối, không gọi tài khoản quảng cáo', () async {
    final old = client;
    addTearDown(() => client = old);
    final page = FbPage('P', 'Shop', 'tok', ''), sent = <String>[];
    client = MockClient((r) async {
      sent.add('${r.url.path} ${r.body.replaceAll('%2F', '/')}');
      return http.Response(jsonEncode({'id': 'P_1', 'video_id': '9', 'success': true}), 200);
    });
    await publishPost(page, 'bai chu', button: false);
    expect(sent.single, contains('m.me/P'));
    sent.clear();
    await publishPost(page, 'bai anh', image: [1, 2], button: false);
    expect(sent.single, allOf(contains('/photos'), contains('m.me/P')));
    sent.clear();
    await publishReel(page, Uint8List(3), 'reel');
    expect(sent.last, contains('m.me/P'));
  });
  test('postError explains missing permission', () {
    expect(postError('(#200) Requires pages_manage_posts permission'), contains('đăng nhập Facebook lại'));
    expect(postError('Lỗi mạng'), 'Lỗi mạng');
  });
}
