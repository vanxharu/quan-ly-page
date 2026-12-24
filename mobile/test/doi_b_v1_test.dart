import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/inbox.dart';
import 'package:quanlypage/main.dart';
import 'package:quanlypage/notify.dart';
import 'package:quanlypage/post.dart';
import 'package:quanlypage/push.dart';
import 'package:quanlypage/watch.dart';
import 'package:shared_preferences/shared_preferences.dart';

final page = FbPage('P', 'Shop', 't', '');
const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
Conversation conv({int unread = 0, DateTime? at}) => Conversation(page, 't_u', 'chào', 'u', 'Lan', at ?? DateTime.now(), unread);
http.Response ok(Object j, [int code = 200]) => http.Response.bytes(utf8.encode(jsonEncode(j)), code, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ChatDrafts.all.clear();
    ChatUnsent.all.clear();
    session.token = 'x';
    session.pages = [page];
    session.vault = Vault([Template('Giá', 'gia', 'Bảng giá đây', 'data:image/png;base64,$png')], {}, '', '');
  });
  tearDown(() {
    client = http.Client();
    serverLocked.value = false;
    session.token = null;
    session.pages = [];
    session.vault = null;
  });

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  }

  testWidgets('Mở khách từ thông báo (không qua hộp thư): hộp thư hết đánh dấu chưa đọc', (t) async {
    final at = DateTime.now().subtract(const Duration(minutes: 1)).toUtc();
    client = MockClient((r) async {
      if (r.url.host.contains('supabase')) return ok({}, 402);
      return ok({
        'data': [
          if (r.url.path.endsWith('/conversations'))
            {
              'id': 't_u',
              'snippet': 'alo',
              'updated_time': at.toIso8601String(),
              'unread_count': 2,
              'participants': {
                'data': [
                  {'id': 'u', 'name': 'Lan'},
                ],
              },
            },
        ],
      });
    });
    final nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(MaterialApp(navigatorKey: nav, home: const InboxScreen()));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('Chưa đọc (1)'), findsOneWidget);
    unawaited(nav.currentState!.push(MaterialPageRoute(builder: (_) => ChatScreen(conv(unread: 1)))));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    nav.currentState!.pop();
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Chưa đọc (1)'), findsNothing);
    await close(t);
  });

  testWidgets('Gửi xong thoát ngay mà gửi lỗi: mở lại khách vẫn thấy tin lỗi, không mất', (t) async {
    final gate = Completer<http.Response>();
    client = MockClient((r) async => r.method == 'POST' && r.url.path.endsWith('/P/messages') ? gate.future : ok({'data': []}));
    await t.pumpWidget(MaterialApp(home: ChatScreen(conv())));
    await t.pump(const Duration(seconds: 1));
    await t.enterText(find.byType(TextField), 'dạ giá 50k');
    await t.pump();
    await t.tap(find.byTooltip('Gửi'));
    await t.pump();
    await t.pumpWidget(const SizedBox());
    expect(ChatDrafts.all['P_u'], isNull);
    gate.complete(ok({
      'error': {'message': 'lỗi', 'code': 1},
    }));
    await t.pump();
    expect(ChatUnsent.failedOf('P_u')!.m.text, 'dạ giá 50k');
    await t.pumpWidget(MaterialApp(home: ChatScreen(conv())));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Chưa gửi được · chạm để gửi lại, giữ để bỏ'), findsOneWidget);
    await close(t);
  });

  testWidgets('Tin mẫu có ảnh: chữ lỗi thì chưa gửi ảnh, chạm gửi lại thì ảnh đi theo; tin lỗi còn đó mà thoát, mở lại vẫn gửi đủ chữ và ảnh', (t) async {
    var fail = true;
    final sent = <String>[];
    client = MockClient((r) async {
      if (r.method != 'POST' || !r.url.path.endsWith('/P/messages')) return ok({'data': []});
      if (fail) {
        return ok({
          'error': {'message': 'lỗi', 'code': 1},
        });
      }
      sent.add((r.headers['content-type'] ?? '').startsWith('multipart') ? 'ảnh' : 'chữ');
      return ok({'message_id': 'm'});
    });
    Future<void> sendTpl() async {
      await t.enterText(find.byType(TextField), '/gia');
      await t.pump();
      await t.tap(find.text('/gia · Giá'));
      await t.pump();
      await t.tap(find.byTooltip('Gửi'));
      await t.pump(const Duration(seconds: 1));
    }

    await t.pumpWidget(MaterialApp(home: ChatScreen(conv())));
    await t.pump(const Duration(seconds: 1));
    await sendTpl();
    expect(sent, isEmpty);
    fail = false;
    await t.tap(find.text('Chưa gửi được · chạm để gửi lại, giữ để bỏ'));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(sent, ['chữ', 'ảnh']);
    fail = true;
    await sendTpl();
    await t.pumpWidget(const SizedBox());
    // App bị tắt: chỉ còn dữ liệu lưu trên máy.
    await t.pump(const Duration(seconds: 1));
    ChatUnsent.all.clear();
    sent.clear();
    fail = false;
    await t.pumpWidget(MaterialApp(home: ChatScreen(conv())));
    await t.pump(const Duration(seconds: 1));
    expect(sent, isEmpty); // không tự gửi lại
    await t.tap(find.text('Chưa gửi được · chạm để gửi lại, giữ để bỏ'));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(sent, ['chữ', 'ảnh']);
    expect(ChatUnsent.all, isEmpty);
    await close(t);
  });

  const unsure = 'Chưa chắc đã gửi · chạm để gửi lại, giữ để bỏ';

  /// Gửi 'dạ giá 50k' rồi thoát ngay; [gate] quyết định kết quả lần gửi. [inChat]: tin Facebook đang có.
  Future<int Function()> sendAndLeave(WidgetTester t, Completer<http.Response> gate, List<Map> inChat) async {
    var posts = 0;
    client = MockClient((r) async {
      if (r.method == 'POST' && r.url.path.endsWith('/P/messages')) {
        posts++;
        return gate.future;
      }
      if (r.url.host.contains('supabase')) return ok({}, 402);
      return ok({'data': r.url.path.endsWith('/messages') ? inChat : []});
    });
    await t.pumpWidget(MaterialApp(home: ChatScreen(conv())));
    await t.pump(const Duration(seconds: 1));
    await t.enterText(find.byType(TextField), 'dạ giá 50k');
    await t.pump();
    await t.tap(find.byTooltip('Gửi'));
    await t.pump();
    await t.pumpWidget(const SizedBox());
    return () => posts;
  }

  Map arrived() => {
    'id': 'm9',
    'message': 'dạ giá 50k',
    'from': {'id': 'P'},
    'created_time': DateTime.now().toUtc().toIso8601String(),
  };

  testWidgets('Gửi, thoát, rớt mạng nhưng Facebook đã nhận: mở lại không còn tin lỗi, ô nhập trống', (t) async {
    final gate = Completer<http.Response>(), inChat = <Map>[];
    await sendAndLeave(t, gate, inChat);
    gate.completeError(http.ClientException('rớt mạng'));
    await t.pump();
    inChat.add(arrived());
    await t.pumpWidget(MaterialApp(home: ChatScreen(conv())));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(t.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
    expect(find.textContaining('chạm để gửi lại'), findsNothing);
    expect(find.text('dạ giá 50k'), findsOneWidget);
    expect(ChatUnsent.all, isEmpty);
    await close(t);
  });

  testWidgets('Gửi, thoát, rớt mạng, chưa thấy tin trong hội thoại: chạm gửi lại thì hỏi trước', (t) async {
    final gate = Completer<http.Response>();
    final posts = await sendAndLeave(t, gate, []);
    gate.completeError(http.ClientException('rớt mạng'));
    await t.pump();
    await t.pumpWidget(MaterialApp(home: ChatScreen(conv())));
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text(unsure));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Có thể khách đã nhận tin này'), findsOneWidget);
    await t.tap(find.text('Để sau'));
    await t.pump(const Duration(seconds: 1));
    expect(posts(), 1);
    expect(find.text(unsure), findsOneWidget);
    await close(t);
  });

  testWidgets('Gửi, thoát, mở lại trước khi lần gửi cũ báo lỗi: tin hiện ở màn mới, thoát lần nữa vẫn còn', (t) async {
    final gate = Completer<http.Response>();
    await sendAndLeave(t, gate, []);
    await t.pumpWidget(MaterialApp(home: ChatScreen(conv())));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Đang gửi…'), findsOneWidget);
    gate.complete(ok({
      'error': {'message': 'lỗi', 'code': 1},
    }));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Chưa gửi được · chạm để gửi lại, giữ để bỏ'), findsOneWidget);
    await close(t);
    expect(ChatUnsent.failedOf('P_u')!.m.text, 'dạ giá 50k');
  });

  testWidgets('Gửi, thoát, mở lại rồi lần gửi cũ mới xong: màn mới hết "Đang gửi…"', (t) async {
    final gate = Completer<http.Response>(), inChat = <Map>[];
    await sendAndLeave(t, gate, inChat);
    await t.pumpWidget(MaterialApp(home: ChatScreen(conv())));
    await t.pump(const Duration(seconds: 1));
    inChat.add(arrived());
    gate.complete(ok({'message_id': 'm9'}));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Đang gửi…'), findsNothing);
    expect(find.text('dạ giá 50k'), findsOneWidget);
    await close(t);
  });

  testWidgets('Kiểm tra nhận tin: đăng ký thông báo không đổi trạng thái giữa lúc dựng màn', (t) async {
    client = MockClient((r) async => ok({}, 402));
    Push.status.value = 'Chưa bật';
    await t.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            ValueListenableBuilder(valueListenable: Push.status, builder: (_, v, _) => Text(v)),
            const Expanded(child: DiagScreen()),
          ],
        ),
      ),
    );
    expect(t.takeException(), isNull);
    await close(t);
  });

  test('Trả lời từ thông báo, tin dài đứt giữa chừng: chỉ đưa lại phần khách chưa nhận', () {
    expect(unsentNote(['a'], 0), 'Tin của bạn: a');
    expect(unsentNote(['đầu', 'giữa', 'cuối'], 1), 'Khách đã nhận 1/3 phần đầu. Chỉ gửi lại phần sau: giữa\ncuối');
  });

  testWidgets('Không tải được tin: hiện lỗi, thanh tải không chạy mãi; hết hạn 24 giờ thì nhắc', (t) async {
    client = MockClient((r) async => throw http.ClientException('mất mạng'));
    await t.pumpWidget(MaterialApp(home: ChatScreen(conv())));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(find.textContaining('Mất kết nối mạng'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await close(t);
    client = MockClient(
      (r) async => ok({
        'data': [
          if (r.url.path.endsWith('/messages'))
            {
              'id': 'm1',
              'message': 'hỏi giá',
              'from': {'id': 'u'},
              'created_time': DateTime.now().subtract(const Duration(hours: 30)).toUtc().toIso8601String(),
            },
        ],
      }),
    );
    await t.pumpWidget(MaterialApp(home: ChatScreen(conv())));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(find.textContaining('Đã quá 24 giờ'), findsOneWidget);
    await close(t);
  });

  test('Hạn 24 giờ: chỉ nhắc khi còn dưới 3 giờ hoặc đã quá', () {
    final now = DateTime(2026, 12, 24, 12);
    String? at(Duration d) => windowNote(now.subtract(d), now);
    expect(windowNote(null, now), isNull);
    expect(at(const Duration(hours: 20)), isNull);
    expect(at(const Duration(hours: 22, minutes: 30)), startsWith('Còn 1 giờ 30 phút'));
    expect(at(const Duration(hours: 23, minutes: 30)), startsWith('Còn 30 phút'));
    expect(at(const Duration(hours: 24)), startsWith('Đã quá 24 giờ'));
  });

  test('Đăng nhập lúc máy chủ khoá: dịch vụ nền tự đăng ký thông báo đẩy khi máy chủ mở lại', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    FlutterSecureStorage.setMockInitialValues({'fbToken': 'x', 'pages': '[]'});
    var status = 402;
    final asked = <Map>[];
    client = MockClient((r) async {
      asked.add(jsonDecode(r.body) as Map);
      return ok({}, status);
    });
    await expectLater(pushRegister('x', 'FCM1'), throwsA(isA<ApiError>()));
    asked.clear();
    status = 200;
    expect(await watchTick(30, show: (_) async {}), false);
    expect(asked.where((a) => a['action'] == 'push_register').single['fcmToken'], 'FCM1');
    expect((await SharedPreferences.getInstance()).getString(pushWaitKey), isNull);
  });

  test('Máy chủ khoá: hẹn giờ báo ngay, không tạo bài ẩn trên Facebook; đăng ngay vẫn được', () async {
    serverLocked.value = true;
    final fb = <String>[];
    client = MockClient((r) async {
      if (r.url.host.contains('supabase')) return ok({}, 402);
      fb.add('${r.method} ${r.url.path}');
      return ok({'id': 'P_1'});
    });
    final at = DateTime.now().add(const Duration(hours: 2));
    await expectLater(publishPost(page, 'bài', at: at), throwsA(predicate((e) => '$e'.contains('chưa hẹn giờ được'))));
    expect(fb, isEmpty);
    expect(await publishPost(page, 'bài', button: false), 'P_1');
  });

  test('Khách nhắn liền nhiều tin trong một lượt: chỉ tin đầu kêu', () {
    final t0 = DateTime.now();
    final c = conv()..lastFew = [for (var i = 1; i < 4; i++) Message('$i', 'u', t0.add(Duration(seconds: i)), const [])];
    expect([for (final d in freshMessages([c], t0)) d['more']], [null, true, true]);
  });
}
