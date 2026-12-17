// Test cho các lỗi QA do Agent 3 sửa (QA-001, 004, 011, 013, 003, 002, 007, 021...).
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:quanlypage/api.dart';
import 'package:quanlypage/post.dart';

void main() {
  group('QA-001 friendlyError', () {
    test('lỗi mạng → câu chung, không lộ URL có access_token', () {
      final e = http.ClientException('Connection closed', Uri.parse('https://graph.facebook.com/v25.0/me?access_token=SECRET123'));
      expect('$e', contains('SECRET123')); // nguyên nhân gốc
      expect(friendlyError(e), 'Mất kết nối mạng, thử lại.');
      expect(friendlyError(const SocketException('x')), 'Mất kết nối mạng, thử lại.');
      expect(friendlyError(TimeoutException('t')), 'Mất kết nối mạng, thử lại.');
    });

    test('chuỗi khác: che access_token', () {
      final s = friendlyError(Exception('GET https://x/y?a=1&access_token=EAAB_xyz&b=2 lỗi'));
      expect(s, isNot(contains('EAAB_xyz')));
      expect(s, contains('access_token=***&b=2'));
      expect(friendlyError(ApiError('Hết hạn')), 'Hết hạn');
    });

    test('postError không lộ token', () {
      final e = http.ClientException('fail', Uri.parse('https://graph.facebook.com/1/feed?access_token=SECRET'));
      expect(postError(e), 'Mất kết nối mạng, thử lại.');
      expect(postError(Exception('url?access_token=SECRET x')), isNot(contains('SECRET')));
    });
  });
}
