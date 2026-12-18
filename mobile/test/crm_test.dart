import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/crm.dart';

void main() {
  test('tự gắn nhãn theo lời khách như PC', () {
    expect(detectAutoLabels(['Cho mình hỏi giá gói follow']), ['Hỏi giá']);
    expect(detectAutoLabels(['sđt em 0899 779 488 nhé']), ['Có SĐT']);
    expect(detectAutoLabels(['BẢNG GIÁ sao ạ', '0912345678']), ['Hỏi giá', 'Có SĐT']);
    expect(detectAutoLabels(['chào shop']), isEmpty);
    expect(detectAutoLabels([]), isEmpty);
  });

  test('dùng quy tắc riêng trong cài đặt Hộp thư của PC', () {
    final rules = [
      {
        'label': 'Muốn mua',
        'words': ['chốt', 'lấy gói'],
      },
    ];
    expect(detectAutoLabels(['ok chốt nhé'], rules), ['Muốn mua']);
    expect(detectAutoLabels(['giá bao nhiêu'], rules), isEmpty);
  });

  group('đồng bộ nhãn Meta', () {
    final page = FbPage('P1', 'Shop', 'tok', '');
    Conversation conv() => Conversation(page, 't_1', 'hi', 'U1', 'Lan', DateTime(2026), 0);
    http.Response err(int code, [int? sub]) => http.Response(
      jsonEncode({
        'error': {'message': 'Service temporarily unavailable', 'code': code, 'error_subcode': ?sub},
      }),
      400,
    );
    setUp(() => MetaLabels.retryDelay = Duration.zero);

    test('mã 2 tạm thời: tự thử lại rồi được', () async {
      var n = 0;
      client = MockClient(
        (r) async => ++n == 1
            ? err(2)
            : http.Response(
                jsonEncode({
                  'data': [
                    {'id': 'L1', 'page_label_name': 'VIP'},
                  ],
                }),
                200,
              ),
      );
      expect(await MetaLabels.of(conv()), ['VIP']);
      expect(n, 2);
    });

    test('chưa chấp nhận điều khoản: không thử lại, báo rõ và có link chấp nhận', () async {
      var n = 0;
      client = MockClient((r) async {
        n++;
        return err(2, MetaLabels.tosSubcode);
      });
      Object? e;
      try {
        await MetaLabels.of(conv());
      } catch (x) {
        e = x;
      }
      expect(n, 1);
      MetaLabels.fail(conv(), e!);
      expect(MetaLabels.error, contains('Điều khoản liên hệ'));
      expect(MetaLabels.tosPageId, 'P1');
      expect(MetaLabels.tosUrl('P1'), 'https://www.facebook.com/P1/inbox/page_contact_tos/');
      MetaLabels.ok();
      expect(MetaLabels.error, isNull);
      expect(MetaLabels.tosPageId, isNull);
    });

    test('lỗi khác giữ câu cũ, không hiện nút điều khoản', () {
      MetaLabels.fail(conv(), ApiError('Invalid user', 100));
      expect(MetaLabels.error, 'Invalid user');
      expect(MetaLabels.tosPageId, isNull);
    });
  });
}
