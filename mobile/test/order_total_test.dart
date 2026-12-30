// Màn tạo đơn: giá ở mục 3 và tổng ở thanh dưới không được lệch nhau.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/baostar.dart';
import 'package:quanlypage/cloud.dart';
import 'package:quanlypage/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('1 link: Khách trả = giá mục 3; nhiều link: giá từng link, tự cộng tổng', (t) async {
    t.view.physicalSize = const Size(1200, 4000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    FlutterSecureStorage.setMockInitialValues({'baostarKey': 'k'});
    SharedPreferences.setMockInitialValues({});
    session.token = 'tok';
    Cloud.data = {'svc': {'at': 1, 'value': {'markup': 600, 'usdRate': 1}}};
    const head = {'content-type': 'application/json; charset=utf-8'};
    final mock = client = MockClient((r) async {
      if (r.url.host == 'smm.baostar.net') {
        return (jsonDecode(r.body) as Map)['action'] == 'services'
            ? http.Response(jsonEncode([{'service': 7, 'name': 'Follow MC7', 'category': 'Facebook Follow', 'rate': 100000, 'min': 10, 'max': 5000}]), 200, headers: head)
            : http.Response(jsonEncode({'balance': 1, 'currency': 'VND'}), 200, headers: head);
      }
      return http.Response(jsonEncode({'data': Cloud.data}), 200, headers: head);
    });
    await http.runWithClient(() async {
      await t.pumpWidget(const MaterialApp(home: NewOrderScreen(link: 'https://www.facebook.com/a')));
      Future<void> settle() async {
        for (var i = 0; i < 10; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
          await t.pump(const Duration(milliseconds: 100));
        }
      }
      void total(String label, int v) {
        final row = find.ancestor(of: find.text(label), matching: find.byType(Row)).first;
        expect(find.descendant(of: row, matching: find.text(money(v))), findsOneWidget, reason: '$label ${money(v)}');
      }
      final price = find.ancestor(of: find.byIcon(Icons.sell_outlined), matching: find.byType(TextField));
      final linkBox = find.ancestor(of: find.byIcon(Icons.link), matching: find.byType(TextField));
      Finder lineBox(int i) => find.widgetWithText(TextFormField, 'Giá bán').at(i);

      await settle();
      await t.tap(find.textContaining('Follow').last);
      await settle();
      await t.tap(find.text('Follow MC7'));
      await settle();
      expect(find.byIcon(Icons.edit), findsNothing); // không còn sửa riêng tổng
      total('Khách trả', 700000);
      await t.tap(find.widgetWithText(ChoiceChip, '5.000'));
      await settle();
      total('Khách trả', 3500000);
      await t.enterText(price, '900000');
      await settle();
      total('Khách trả', 900000);

      // Nhiều link: 2 dòng đã thêm + 1 dòng đang nhập.
      for (final l in ['b', 'c']) {
        await t.tap(find.text('Thêm link / dịch vụ khác vào cùng báo giá'));
        await settle();
        await t.enterText(linkBox, 'https://www.facebook.com/$l');
        await settle();
      }
      expect(find.text('Giá bán cho link này'), findsOneWidget);
      total('Tổng 3 link', 2700000);
      await t.enterText(lineBox(0), '300000');
      await t.enterText(lineBox(1), '200000');
      await t.enterText(price, '100000');
      await settle();
      total('Tổng 3 link', 600000);

      // Đổi số lượng dòng 1: ô giá và tổng cùng đổi, dòng khác giữ nguyên.
      await t.tap(find.textContaining('SL 5.000').first);
      await settle();
      await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '2500');
      await t.tap(find.text('Lưu'));
      await settle();
      expect(find.widgetWithText(TextFormField, money(150000)), findsOneWidget);
      total('Tổng 3 link', 450000);

      await t.tap(find.byTooltip('Bỏ dòng này').first);
      await settle();
      total('Tổng 2 link', 300000);

      // Hộp xác nhận dùng đúng tổng đang hiện.
      await t.tap(find.text('Tạo đơn ngay'));
      await settle();
      expect(find.textContaining('bán ${money(300000)}'), findsOneWidget);
    }, () => mock);
  });
}
