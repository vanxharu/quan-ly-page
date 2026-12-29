// Bài Facebook đã lên mà bình luận lỗi: bình luận còn lại được giữ, Gửi lại chỉ gửi phần thiếu, không đăng lại bài.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/main.dart';
import 'package:quanlypage/post.dart';
import 'package:quanlypage/taskbar.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('bình luận lỗi được giữ lại để gửi riêng', (t) async {
    t.view.physicalSize = const Size(1200, 5000);
    t.view.devicePixelRatio = 1;
    SharedPreferences.setMockInitialValues({
      'postDraft': 'Bài thử',
      'postDraftMeta': jsonEncode({
        'pages': ['111'],
        'button': false,
        'comments': ['Phần một', 'Phần hai'],
      }),
            'postAutoComment': true,
    });
    FlutterSecureStorage.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('postextra');
    File('${dir.path}/post-draft.img').writeAsBytesSync(base64Decode('/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAFA3PEY8MlBGQUZaVVBfeMiCeG5uePWvuZHI////////////////////////////////////////////////////2wBDAVVaWnhpeOuCguv/////////////////////////////////////////////////////////////////////////wAARCAABAAEDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAT/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AIgAf//Z'));
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    final old = client, sent = <String>[], comments = <String>[];
    var bad = true;
    http.Response json(Object o, [int code = 200]) => http.Response(jsonEncode(o), code, headers: {'content-type': 'application/json; charset=utf-8'});
    client = MockClient((r) async {
      if (r.url.host.contains('supabase')) {
        if (r.method == 'PUT') return json({});
        final b = jsonDecode(r.body) as Map;
        if (b['action'] == 'social_list') {
          return json({
            'accounts': [
              {'provider': 'threads'},
              {'provider': 'instagram'},
            ],
          });
        }
        if (b['action'] == 'social_upload') return json({'path': 'a.jpg', 'token': 'x', 'url': 'https://x/a.jpg'});
        if (b['action'] == 'social_post') {
          sent.addAll([for (final p in b['providers'] as List) '$p']);
          return json({
            'posts': [
              for (final p in b['providers'] as List) {'provider': p, 'status': p == 'instagram' && bad ? 'error' : 'published', 'error': 'Lỗi thử', 'comment_state': 'done'},
            ],
          });
        }
        return json({});
      }
      if (r.method == 'POST' && r.url.path.endsWith('/comments')) {
        final hai = (jsonDecode(r.body) as Map)['message'] == 'Phần hai';
        if (hai && bad) return json({'error': {'message': 'Lỗi thử', 'code': 1}}, 400);
        comments.add(hai ? 'hai' : 'một');
      }
      if (r.method == 'POST' && r.url.path.endsWith('/photos')) {
        final page = r.url.path.contains('111') ? 'A' : 'B';
        if (page == 'B') {
          return json({
            'error': {'message': 'Lỗi thử', 'code': 1},
          }, 400);
        }
        sent.add(page);
        return json({'post_id': '${page == 'A' ? 111 : 222}_1'});
      }
      return json({'data': []});
    });
    session.token = 'x';
    session.allPages = session.pages = [FbPage('111', 'Page A', 'tk', ''), FbPage('222', 'Page B', 'tk', '')];
    addTearDown(() {
      client = old;
      session.pages = [];
      session.token = null;
      AppTask.list.value = const [];
      dir.deleteSync(recursive: true);
      t.view.reset();
    });
    Future<void> settle([Finder? until]) async {
      for (var i = 0; i < (until == null ? 15 : 150) && !(until?.evaluate().isNotEmpty ?? false); i++) {
        await t.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    await t.pumpWidget(const MaterialApp(home: PostScreen()));
    await settle(find.text('Phần hai'));
    await t.tap(find.text('Đăng ngay'));
    await settle(find.text('Đã đăng bài'));
    await t.tap(find.text('Đóng'));
    await settle();
    expect(sent, ['A']);
    expect(comments, ['một']);
    expect(find.text('Bình luận chưa gửi · Page A'), findsOneWidget);
    expect(find.text('Phần hai'), findsOneWidget);

    // Gửi lại vẫn lỗi: vẫn giữ đúng một mục. Hết lỗi: gửi nốt phần hai, bài không đăng lại.
    await t.tap(find.text('Gửi lại'));
    await settle();
    expect(find.text('Bình luận chưa gửi · Page A'), findsOneWidget);
    bad = false;
    await t.tap(find.text('Gửi lại'));
    await settle();
    expect(comments, ['một', 'hai']);
    expect(sent, ['A']);
    expect(find.text('Bình luận chưa gửi · Page A'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await settle();
  });
}
