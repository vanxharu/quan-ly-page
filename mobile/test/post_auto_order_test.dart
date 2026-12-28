// Đăng bài ở Page bật tự lên đơn: hộp "Đã đăng bài" hiện ngay, đơn Baostar chạy nền rồi hiện mã trong hộp.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/assets.dart';
import 'package:quanlypage/cloud.dart';
import 'package:quanlypage/post.dart';
import 'package:quanlypage/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_vault.dart';

void main() {
  testWidgets('báo đã đăng ngay, không chờ Baostar; đơn được / đơn lỗi đều hiện sau trong hộp', (t) async {
    // Một test chung: hàng đợi lưu của app sống suốt phiên, test sau không chạy tiếp được hàng đợi của test trước.
    for (final fail in [false, true]) {
      SharedPreferences.setMockInitialValues({'postDraft': 'Khai trương', 'postButton': false});
      FlutterSecureStorage.setMockInitialValues({'baostarKey': 'k'});
      final dir = Directory.systemTemp.createTempSync('post');
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
      final old = client, gate = Completer<void>(), store = <String, dynamic>{};
      addTearDown(() {
        client = old;
        session.pages = [];
        dir.deleteSync(recursive: true);
      });
      var adds = 0;
      http.Response json(Object o) => http.Response(jsonEncode(o), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      client = MockClient((r) async {
        if (r.url.host.contains('baostar')) {
          if ((jsonDecode(r.body) as Map)['action'] == 'services') {
            return json([
              {'service': 9, 'name': 'Like', 'category': 'Facebook', 'rate': '1000', 'min': 50, 'max': 5000},
            ]);
          }
          adds++;
          await gate.future;
          return json(fail ? {'error': 'Not enough funds'} : {'order': 777});
        }
        if (r.url.path.endsWith('/feed')) return json({'id': '111_5'});
        final b = r.body.startsWith('{') ? jsonDecode(r.body) as Map : {};
        if (b['action'] == 'vault_set') applyParts(store, b['parts']);
        return json({'data': store});
      });
      Cloud.data = {};
      await t.runAsync(() => Cloud.load('tok'));
      await AutoOwnStore.save('111', const AutoOwn(on: true, serviceId: '9', name: 'Like', qty: 100));
      session.pages = [FbPage('111', 'Page A', 'tk', '')];
      Future<void> settle() async {
        for (var i = 0; i < 10; i++) {
          await t.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
          await t.pump(const Duration(milliseconds: 100));
        }
      }

      await t.pumpWidget(MaterialApp(home: PostScreen(page: session.pages.first)));
      await settle();
      final send = find.ancestor(of: find.text('Đăng ngay'), matching: find.byWidgetPredicate((w) => w is FilledButton));
      await t.scrollUntilVisible(send, 300, scrollable: find.byType(Scrollable).first);
      await t.tap(send);
      await settle();
      expect(adds, 1); // Baostar chưa trả lời
      expect(find.text('Đã đăng bài'), findsOneWidget);
      expect(find.textContaining('Đang tự lên đơn'), findsOneWidget);
      gate.complete();
      await settle();
      expect(find.textContaining('Đang tự lên đơn'), findsNothing);
      expect(find.textContaining(fail ? '⚠️ Chưa tự lên đơn được' : '#777'), findsOneWidget);
      expect(adds, 1);
      final quotes = store['quotes']['value']['items'] as List;
      if (fail) {
        expect((quotes.single as Map)['state'], 'paid'); // còn ở "Đã thu, chưa tạo đơn" để thử lại
      } else {
        expect(quotes, isEmpty);
        expect(((store['orders']['value']['items'] as List).single as Map)['providerOrderId'], '777');
      }
      await t.tap(find.text('Đóng'));
      await settle();
      await t.pumpWidget(const SizedBox());
    }
  });
}
