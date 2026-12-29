// Bài riêng từng nơi: mỗi nơi nhận đúng bài + bình luận của mình và tải ảnh riêng; bỏ chọn nơi đang sửa thì mở bài nơi khác.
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
  testWidgets('mỗi nơi nhận bài riêng', (t) async {
    t.view.physicalSize = const Size(1200, 5000);
    t.view.devicePixelRatio = 1;
    SharedPreferences.setMockInitialValues({
      'postDraft': 'Bài thử',
      'postDraftMeta': jsonEncode({
        'pages': ['111'],
        'cur': 'facebook',
        'by': {
          'facebook': {'post': 'cũ', 'comments': ['cũ']},
          'threads': {'post': 'Bài TH', 'comments': ['cm TH']},
          'instagram': {'post': 'Bài IG', 'comments': ['cm IG']},
        },
        'button': false,
        'comments': ['Bình luận nháp'],
      }),
      'postExtraNets': ['threads', 'instagram'],
      'postAutoComment': true,
    });
    FlutterSecureStorage.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('postextra');
    File('${dir.path}/post-draft.img').writeAsBytesSync(base64Decode('/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAFA3PEY8MlBGQUZaVVBfeMiCeG5uePWvuZHI////////////////////////////////////////////////////2wBDAVVaWnhpeOuCguv/////////////////////////////////////////////////////////////////////////wAARCAABAAEDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAT/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AIgAf//Z'));
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    final old = client, sent = <String>[], comments = <String>[];
    var ups = 0;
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
        if (b['action'] == 'social_upload') return json({'path': 'a.jpg', 'token': 'x', 'url': 'https://x/${++ups}.jpg'});
        if (b['action'] == 'social_post') {
          sent.add('${b['providers']} ${b['text']} ${b['comments']} ${(b['media'] as List).single['url']}');
          return json({
            'posts': [
              for (final p in b['providers'] as List) {'provider': p, 'status': 'published', 'comment_state': 'done'},
            ],
          });
        }
        return json({});
      }
      if (r.method == 'POST' && r.url.path.endsWith('/comments')) comments.add('${(jsonDecode(utf8.decode(r.bodyBytes)) as Map)['message']}');
      if (r.method == 'POST' && r.url.path.endsWith('/photos')) {
        sent.add(utf8.decode(r.bodyBytes, allowMalformed: true).contains('Bài thử') ? 'FB Bài thử' : 'FB sai');
        return json({'post_id': '111_1'});
      }
      return json({'data': []});
    });
    session.token = 'x';
    session.allPages = session.pages = [FbPage('111', 'Page A', 'tk', '')];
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
    await settle(find.text('Đăng ngay · 3 nơi'));
    await settle();
    expect(find.text('Bình luận nháp'), findsOneWidget);
    await t.tap(find.text('Bài Threads'));
    await t.pump();
    expect(find.text('Bài TH'), findsOneWidget);
    expect(find.text('cm TH'), findsOneWidget);
    await t.enterText(find.text('Bài TH'), 'Bài TH sửa');
    await t.pump();
    // Bỏ chọn Threads khi đang sửa bài Threads: ô soạn chuyển sang nơi khác; chọn lại vẫn còn bài đã sửa.
    await t.tap(find.widgetWithText(FilterChip, 'Threads'));
    await settle();
    expect(find.text('Bài thử'), findsOneWidget);
    await t.tap(find.widgetWithText(FilterChip, 'Threads'));
    await settle();
    await t.tap(find.text('Đăng ngay · 3 nơi'));
    await settle(find.text('Đã đăng bài'));
    expect(sent, ['FB Bài thử', '[instagram] Bài IG\n\n📱 Zalo: 0899779488 [cm IG] https://x/1.jpg', '[threads] Bài TH sửa\n\n📱 Zalo: https://zalo.me/0899779488 [cm TH] https://x/2.jpg']);
    expect(comments, ['Bình luận nháp']);
    await t.tap(find.text('Đóng'));
    await settle();
    expect(find.text('Mọi nơi đang dùng chung một bài.'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await settle();
  });
}
