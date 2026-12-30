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
  testWidgets('hai so', (t) async {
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
      void dump(String s) => debugPrint('== $s: ${t.widgetList<TextField>(find.byType(TextField)).map((f) => f.controller?.text).toList()} | ${t.widgetList<Text>(find.byType(Text)).map((x) => x.data ?? x.textSpan?.toPlainText()).toList().toList()}');
      await settle();
      dump('list');
      await t.tap(find.textContaining('Follow').last);
      await settle();
      await t.tap(find.text('Follow MC7'));
      await settle();
      dump('mo');
      await t.tap(find.byIcon(Icons.edit));
      await settle();
      await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '250000');
      await t.tap(find.text('Lưu'));
      await settle();
      dump('but chi 250k');
      await t.tap(find.widgetWithText(ChoiceChip, '5.000'));
      await settle();
      dump('SL 5000');
      await t.enterText(find.byType(TextField).at(2), '900000');
      await settle();
      dump('muc 3 = 900k');
      await t.tap(find.text('Tạo đơn ngay'));
      await settle();
      dump('xac nhan');
    }, () => mock);
  });
}
