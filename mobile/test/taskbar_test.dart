import 'dart:async';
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
import 'package:quanlypage/more.dart';
import 'package:quanlypage/taskbar.dart';

import 'fake_vault.dart';

void main() {
  setUp(() => AppTask.list.value = const []);
  Widget app(Widget home) => MaterialApp(navigatorKey: navKey, builder: (_, c) => TaskDock(child: c!), home: home);

  testWidgets('thanh ở lại khi sang màn khác, giữ chữ đang gõ, chỉ mất khi bấm ✕', (t) async {
    await t.pumpWidget(app(const Scaffold(body: TextField())));
    await t.enterText(find.byType(TextField), 'đang gõ');
    var stopped = 0, opened = 0;
    final task = AppTask('a', 'Hẹn bài', 3, onStop: () => stopped++, onOpen: () => opened++);
    await t.pump();
    expect(find.text('đang gõ'), findsOneWidget);
    task.update(ok: 1, fail: 1, note: 'Page B');
    unawaited(navKey.currentState!.push(MaterialPageRoute(builder: (_) => const Scaffold(body: Text('màn khác')))));
    await t.pumpAndSettle();
    expect(find.text('màn khác'), findsOneWidget);
    expect(find.text('Hẹn bài · 2/3 · 1 lỗi'), findsOneWidget);
    await t.tap(find.text('Page B'));
    await t.tap(find.text('Dừng'));
    await t.pump();
    expect((opened, stopped), (1, 1));
    expect(find.text('Dừng'), findsNothing);
    task.end();
    await t.pump();
    expect(find.text('Đã dừng giữa chừng'), findsOneWidget);
    await t.tap(find.byIcon(Icons.close));
    await t.pump();
    expect(find.textContaining('Hẹn bài'), findsNothing);
    navKey.currentState!.pop();
    await t.pumpAndSettle();
    expect(find.text('đang gõ'), findsOneWidget);
  });

  testWidgets('tạo đơn: Thu nhỏ vẫn tạo đủ một lần, thanh báo kết quả ở màn khác', (t) async {
    FlutterSecureStorage.setMockInitialValues({'baostarKey': 'k'});
    final quote = {
      'id': 'qbar', 'payCode': 'DVBAR', 'state': 'quote', 'at': now(), 'sell': 2000, 'pageKey': '', //
      'lines': [
        for (final i in ['a', 'b']) {'id': i, 'serviceId': '7', 'serviceName': 'Follow $i', 'link': 'https://www.facebook.com/$i', 'qty': 100, 'sell': 1000},
      ],
    };
    final store = jsonDecode(
      jsonEncode({
        'svc': {'at': 1, 'value': {'apiKey': 'k'}},
        'quotes': {'at': 1, 'value': {'items': [quote], 'gone': {}}},
        'orders': {'at': 1, 'value': {'items': [], 'gone': {}}},
      }),
    ) as Map<String, dynamic>;
    var adds = 0;
    final gate = Completer<void>();
    final mock = client = MockClient((r) async {
      const head = {'content-type': 'application/json; charset=utf-8'};
      if (r.url.host.endsWith('facebook.com')) return http.Response('', 200);
      final b = jsonDecode(r.body) as Map;
      if (r.url.host == 'smm.baostar.net') {
        adds++;
        await gate.future;
        return http.Response(jsonEncode({'order': 9000 + adds}), 200);
      }
      if (b['action'] == 'vault_set') applyParts(store, b['parts']);
      return http.Response(jsonEncode({'data': store}), 200, headers: head);
    });
    Cloud.data = {};
    late BuildContext ctx;
    await t.pumpWidget(app(Scaffold(body: Builder(builder: (c) {
      ctx = c;
      return const Text('nền');
    }))));
    await http.runWithClient(() async {
      await t.runAsync(() => Cloud.load('tok'));
      List<String>? ids;
      unawaited(placeWithProgress(ctx, quote).then((v) => ids = v));
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      await t.tap(find.textContaining('Thu nhỏ'));
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.textContaining('Thu nhỏ'), findsNothing);
      expect(ids, isNull);
      expect(AppTask.list.value.single.ended, isFalse);
      gate.complete();
      for (var i = 0; i < 100 && ids == null; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      expect(ids, hasLength(2));
      expect(adds, 2);
      await t.pump(const Duration(seconds: 1));
      final task = AppTask.list.value.single;
      expect((task.ended, task.ok, task.fail), (true, 2, 0));
      expect(find.text('nền'), findsOneWidget);
      expect(find.textContaining('2/2'), findsOneWidget);
    }, () => mock);
    await t.pumpAndSettle();
  });

  testWidgets('gửi hàng loạt: rời màn vẫn gửi tiếp mỗi khách một lần, Dừng trên thanh thì thôi', (t) async {
    session.token = 'tok';
    session.vault = Vault([], {}, '', '');
    session.pages = [FbPage('P', 'Shop', 't', '')];
    addTearDown(() {
      session.token = null;
      session.vault = null;
      session.pages = [];
    });
    final at = DateTime.now().toUtc().toIso8601String(), sent = <String>[];
    final mock = client = MockClient((r) async {
      const head = {'content-type': 'application/json; charset=utf-8'};
      if (r.url.path.endsWith('/messages')) {
        sent.add((jsonDecode(r.body) as Map)['recipient']['id'] as String);
        return http.Response('{"message_id":"m"}', 200, headers: head);
      }
      return http.Response(
        jsonEncode({
          'conversations': [
            for (var i = 0; i < 4; i++) {'id': 'c$i', 'page_id': 'P', 'psid': 'k$i', 'name': 'Khách $i', 'last_at': at, 'last_customer_at': at},
          ],
        }),
        200,
        headers: head,
      );
    });
    Future<void> run(int s) async {
      for (var i = 0; i < s * 5; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
    }

    await http.runWithClient(() async {
      await t.pumpWidget(app(const Text('nền')));
      unawaited(navKey.currentState!.push(MaterialPageRoute(builder: (_) => const BulkScreen())));
      await run(2);
      await t.enterText(find.byType(TextField).first, 'Chào');
      await t.pump();
      await t.tap(find.textContaining('Gửi cho').last);
      await run(1);
      await t.tap(find.descendant(of: find.byType(Dialog), matching: find.bySubtype<ButtonStyleButton>()).last);
      await run(1);
      expect(sent, hasLength(1));
      navKey.currentState!.pop();
      await run(3);
      expect(find.text('nền'), findsOneWidget);
      expect(sent.length, inInclusiveRange(2, 3));
      await t.tap(find.text('Dừng'));
      final n = sent.length;
      await run(6);
      expect(sent, hasLength(n));
      expect(sent.toSet(), hasLength(n));
      expect((AppTask.list.value.single.ended, AppTask.list.value.single.ok), (true, n));
      expect(t.takeException(), isNull);
    }, () => mock);
  });
}
