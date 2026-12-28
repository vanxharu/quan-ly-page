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
import 'package:quanlypage/bank.dart';
import 'package:quanlypage/baostar.dart';
import 'package:quanlypage/crm.dart';
import 'package:quanlypage/flows.dart';
import 'package:quanlypage/goldtime.dart';
import 'package:quanlypage/gptaccounts.dart';
import 'package:quanlypage/inbox.dart';
import 'package:quanlypage/main.dart' show Home, session;
import 'package:quanlypage/pageapi.dart';
import 'package:quanlypage/post.dart';
import 'package:quanlypage/posts.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('số tiền có dấu chấm cuối câu không bị nhân 100', () {
    expect(bankAmount('GD: +50,000.00.'), 50000);
    expect(bankAmount('+50.000.'), 50000);
    expect(bankAmount('+1,250,000, SD'), 1250000);
  });

  test('biến tin mẫu thay như PC', () {
    const vars = {'price': '50k', 'product': 'Like', 'pageName': 'Shop cũ'};
    String f(String t, [String n = 'Nguyễn Thị Lan', String page = '']) => fillTemplate(t, n, vars, pageName: page);
    expect(f('{tên} / {tên_khách}'), 'Lan / Nguyễn Thị Lan');
    expect(f('{sản_phẩm} {giá} {mã_vận_đơn}'), 'Like 50k {mã_vận_đơn}');
    expect([f('{tên_page}'), f('{tên_page}', 'Lan', 'Page A')], ['Shop cũ', 'Page A']);
    expect(f('Chào {tên}', 'Khách'), 'Chào bạn');
  });

  test('đơn chạy một phần: không tự báo hoàn thành, tin tay nói đúng số đã lên', () async {
    final o = <String, dynamic>{'id': 'p', 'status': 'done', 'svcStatus': 'Partial', 'remains': '40', 'qty': 100, 'pageKey': '1', 'psid': 'x'};
    var sent = 0;
    expect(await tellDoneOrders([o], send: (_, _) async => ++sent > 0), 0);
    expect([sent, o['doneSentAt']], [0, null]);
    expect(orderStatusMsg(o), allOf(contains('60/100'), isNot(contains('HOÀN THÀNH'))));
  });

  test('link trang cá nhân có UID dài không bị gắn nhãn Có SĐT', () {
    expect(detectAutoLabels(['https://facebook.com/profile.php?id=100001234567890']), isEmpty);
    expect(detectAutoLabels(['sđt em 0912 345 678']), ['Có SĐT']);
  });

  test('nút kịch bản: link dở dang / chưa chọn kịch bản thì không cho lưu', () {
    Map f(Map b) => {
      'name': 'x',
      'steps': [
        {
          'id': 's1',
          'text': 'hi',
          'buttons': [
            {'title': 'a', ...b},
          ],
        },
      ],
    };
    expect(flowProblem(f({'url': 'https://'})), contains('link chưa đúng'));
    expect(flowProblem(f({'url': 'https://m.me/shop'})), isNull);
    expect(flowProblem(f({'flow': ''})), contains('chưa chọn kịch bản'));
  });

  testWidgets('sửa kịch bản: xoá bước giữa giữ đúng chữ bước sau, quay ra khi chưa lưu thì hỏi', (t) async {
    t.view.physicalSize = const Size(1200, 6000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () => Navigator.push(
              c,
              MaterialPageRoute(
                builder: (_) => const FlowEditScreen({
                  'id': 'f1',
                  'name': 'Thử',
                  'steps': [
                    {'id': 's1', 'text': 'một'},
                    {'id': 's2', 'text': 'hai'},
                    {'id': 's3', 'text': 'ba'},
                  ],
                }),
              ),
            ),
            child: const Text('mở'),
          ),
        ),
      ),
    );
    Future<void> openIt() async {
      await t.tap(find.text('mở'));
      await t.pumpAndSettle();
    }

    await openIt();
    await t.pageBack(); // chưa sửa gì: ra luôn
    await t.pumpAndSettle();
    expect(find.byType(FlowEditScreen), findsNothing);

    await openIt();
    await t.tap(find.byTooltip('Xoá bước').at(1));
    await t.pumpAndSettle();
    expect(find.text('hai'), findsNothing);
    expect(find.text('ba'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('Bỏ thay đổi chưa lưu?'), findsOneWidget);
  });

  test('bình luận máy chủ lưu: đọc lại số trả lời, bỏ bình luận đã xoá', () async {
    final old = client;
    addTearDown(() => client = old);
    final asked = <String>[];
    client = MockClient((r) async {
      final ids = r.url.queryParameters['ids'] ?? '';
      asked.add(ids);
      if (ids.contains('9_2')) {
        return http.Response(jsonEncode({'error': {'code': 803, 'message': '(#803) Some of the aliases you requested do not exist: 9_2'}}), 404);
      }
      return http.Response(jsonEncode({'9_1': {'id': '9_1', 'comment_count': 2, 'user_likes': true, 'is_hidden': false, 'can_reply_privately': false}}), 200);
    });
    final p = FbPage('P', 'Shop', 't', '');
    FbComment c(String id) => FbComment(p, id, '9', '', 'U', 'An', 'hi', DateTime(2026), false, false, 0);
    final out = await withCommentState([c('9_1'), c('9_2'), c('9_3')]);
    expect(out.map((x) => x.id), ['9_1', '9_3']);
    expect(asked, ['9_1,9_2,9_3', '9_1,9_3']);
    expect((out[0].replies, out[0].liked, out[0].canPrivate), (2, true, false));
    expect(out[1].replies, 0);
  });

  test('mốc ngày trong khung chat', () {
    final n = DateTime(2026, 12, 22, 0, 5);
    expect(
      [DateTime(2026, 12, 22), DateTime(2026, 12, 21, 23, 59), DateTime(2026, 12, 20), DateTime(2025, 12, 22)].map((t) => dayLabel(t, n)),
      ['Hôm nay', 'Hôm qua', 'CN 20/12', 'T2 22/12/2025'],
    );
  });

  test('đang xem tin cũ mà có tin mới: tin bị đẩy khỏi trang đầu không mất', () {
    Message m(int i) => Message('t$i', 'x', DateTime(2026, 12, 1, 0, i), const [], id: '$i');
    expect(keepOlder([], [m(3), m(4)], [m(4), m(5)]), isEmpty);
    expect(keepOlder([m(1), m(2)], [m(3), m(4)], [m(4), m(5)]).map((x) => x.id), ['1', '2', '3']);
  });

  testWidgets('khung chat: xem tin cũ hơn, giữ tin đang gõ dở khi quay ra', (t) async {
    SharedPreferences.setMockInitialValues({});
    ChatDrafts.all.clear();
    final real = client;
    addTearDown(() => client = real);
    Map msg(int i) => {
      'id': 'm$i',
      'message': 'tin số $i',
      'from': {'id': 'kh'},
      'created_time': DateTime(2026, 12, i, 9).toUtc().toIso8601String(),
    };
    client = MockClient((r) async {
      final old = r.url.path.endsWith('/cu');
      return http.Response.bytes(
        utf8.encode(
          jsonEncode(
            r.url.path.contains('messages')
                ? {
                    'data': old ? [msg(2), msg(1)] : [msg(4), msg(3)],
                    if (!old) 'paging': {'next': 'https://graph.facebook.com/v1/messages/cu'},
                  }
                : {'data': []},
          ),
        ),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final c = Conversation(FbPage('P', 'Shop', 't', ''), 'c1', 'tin số 4', 'kh', 'Lan', DateTime(2026, 12, 4, 9), 0);
    await t.pumpWidget(MaterialApp(home: ChatScreen(c)));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('tin số 1'), findsNothing);
    await t.tap(find.text('Xem tin cũ hơn'));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    for (var i = 1; i <= 4; i++) {
      expect(find.text('tin số $i'), findsOneWidget);
    }
    expect(find.text('Xem tin cũ hơn'), findsNothing);
    await t.enterText(find.byType(TextField), 'đang gõ dở');
    await t.pumpWidget(const SizedBox());
    expect(ChatDrafts.all[c.key], 'đang gõ dở');
    await t.pumpWidget(MaterialApp(home: ChatScreen(c)));
    expect(find.text('đang gõ dở'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('nút Back ở thẻ khác về Hộp thư, không thoát app', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.pumpWidget(const MaterialApp(home: Home()));
    await t.tap(find.text('Menu'));
    await t.pump(const Duration(seconds: 1));
    int tab() => t.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;
    expect(tab(), 4);
    expect(await t.binding.handlePopRoute(), isTrue);
    await t.pump(const Duration(seconds: 1));
    expect(tab(), 0);
    await t.pumpWidget(const SizedBox());
  });

  test('chưa đọc được lịch hẹn thì không báo "chưa có bài hẹn"', () {
    final now = DateTime(2026, 12, 22, 12);
    final recent = [(id: 'p', text: '', at: now, commentTimes: <DateTime>[])];
    expect(pageAlerts(buildStats(scheduledAt: null, recent: recent, now: now), null, now), isEmpty);
    expect(pageAlerts(buildStats(scheduledAt: const [], recent: recent, now: now), null, now).single.kind, AlertKind.noSchedule);
  });

  test('trạng thái bảo hành đọc từ Baostar; hạn mức ChatGPT còn mấy giờ', () async {
    final old = client;
    addTearDown(() => client = old);
    var body = '{"status":"Completed"}';
    client = MockClient((r) async {
      expect(jsonDecode(r.body), containsPair('refill', 12));
      return http.Response(body, 200);
    });
    final b = Baostar('k', 'https://x.test/api');
    expect(await b.refillStatus('12'), 'Completed');
    body = '[{"status":"In progress"}]';
    expect(await b.refillStatus('12'), 'In progress');
    final now = DateTime(2026, 12, 22, 12);
    expect(GptAccount('a', 'x', now.subtract(const Duration(hours: 9)).millisecondsSinceEpoch).hoursLeft(now), 3);
  });

  testWidgets('chọn giờ đăng: khung giờ vàng Page đã có bài hẹn thì ghi rõ', (t) async {
    SharedPreferences.setMockInitialValues({});
    final old = client;
    addTearDown(() => client = old);
    session.token = 'tok-slot';
    addTearDown(() => session.token = null);
    final slot = nextGoldenSlots(defaultGoldenHours, 2)[1];
    client = MockClient((r) async => http.Response(
      jsonEncode({'posts': [for (final id in ['P1', 'P2']) {'page_id': id, 'status': 'pending', 'publish_at': slot.add(Duration(minutes: id == 'P1' ? 5 : 900)).toUtc().toIso8601String()}]}),
      200, headers: {'content-type': 'application/json; charset=utf-8'}));
    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => TextButton(onPressed: () => pickPostTime(c, null, pageIds: {'P1'}), child: const Text('go')))));
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    expect(find.text('${slotLabel(slot)} · đã có bài'), findsOneWidget);
    expect(find.textContaining('đã có bài'), findsOneWidget);
  });

  testWidgets('rời màn khi đang đăng: bài lên xong thì bỏ nháp, mở lại không đăng trùng', (t) async {
    SharedPreferences.setMockInitialValues({'postDraft': 'Khai trương'});
    FlutterSecureStorage.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('post');
    addTearDown(() => dir.deleteSync(recursive: true));
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    final old = client, gate = Completer<void>();
    addTearDown(() {
      client = old;
      session.pages = [];
    });
    var sent = 0;
    client = MockClient((r) async {
      if (r.method == 'POST' && r.url.path.endsWith('/feed')) {
        sent++;
        await gate.future;
      }
      return http.Response('{"id":"P1_9"}', 200);
    });
    session.pages = [FbPage('P1', 'Page A', 'tk', '')];
    final nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(MaterialApp(navigatorKey: nav, home: const SizedBox()));
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await t.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }
    nav.currentState!.push(MaterialPageRoute(builder: (_) => PostScreen(page: session.pages.first)));
    await settle();
    expect(find.text('Khai trương'), findsOneWidget);
    final send = find.ancestor(of: find.text('Đăng ngay'), matching: find.byWidgetPredicate((w) => w is FilledButton));
    await t.scrollUntilVisible(send, 300, scrollable: find.byType(Scrollable).first);
    await t.tap(send);
    await settle();
    expect(sent, 1);
    nav.currentState!.pop();
    await settle();
    // Mở lại khi bài trước còn đang đăng: không hiện lại bài đó, nút Đăng khoá tới khi xong.
    nav.currentState!.push(MaterialPageRoute(builder: (_) => PostScreen(page: session.pages.first)));
    await settle();
    expect(find.text('Khai trương'), findsNothing);
    gate.complete();
    await settle();
    expect(find.text('Khai trương'), findsNothing);
    nav.currentState!.pop();
    await settle();
    expect(sent, 1);
    expect((await SharedPreferences.getInstance()).getString('postDraft') ?? '', '');
  });
}
