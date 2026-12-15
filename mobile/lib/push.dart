import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';

import 'api.dart';
import 'inbox.dart';
import 'main.dart';

// Cấu hình Firebase do CI truyền vào (--dart-define, lấy từ secret GOOGLE_SERVICES_JSON). Thiếu → app chạy, chỉ không có thông báo.
const _apiKey = String.fromEnvironment('FIREBASE_API_KEY');
const _appId = String.fromEnvironment('FIREBASE_APP_ID');
const _sender = String.fromEnvironment('FIREBASE_SENDER_ID');
const _project = String.fromEnvironment('FIREBASE_PROJECT_ID');

class Push {
  static final status = ValueNotifier('Chưa bật');
  static bool _started = false;
  static String _fbToken = ''; // token Facebook mới nhất, dùng khi Firebase đổi mã thông báo

  /// Tin khách mới (dữ liệu thông báo: pageId, psid, name, pic, text, at): hộp thư và khung chat chèn thẳng vào, không tải lại.
  static final incoming = ValueNotifier<Map<String, dynamic>?>(null);

  /// Dựng hội thoại từ thông báo (khỏi gọi Facebook).
  static Conversation? conversationOf(Map<String, dynamic> d) {
    final page = session.pages.where((p) => p.id == d['pageId']).firstOrNull;
    if (page == null || d['psid'] == null) return null;
    return Conversation.fromRow(page, {'psid': d['psid'], 'name': d['name'], 'pic': d['pic'], 'last_text': d['text'], 'last_at': d['at'], 'unread': 1});
  }

  static Future<void> register(String fbToken) async {
    if (_apiKey.isEmpty) {
      status.value = 'Bản này chưa cấu hình Firebase.';
      return;
    }
    _fbToken = fbToken;
    try {
      if (!_started) {
        await Firebase.initializeApp(
          options: const FirebaseOptions(apiKey: _apiKey, appId: _appId, messagingSenderId: _sender, projectId: _project),
        );
        FirebaseMessaging.onMessageOpenedApp.listen(_open);
        FirebaseMessaging.onMessage.listen(_foreground);
        // Đăng ký một lần (register chạy lại mỗi lần đăng nhập, nghe thêm sẽ gửi trùng push_register).
        FirebaseMessaging.instance.onTokenRefresh.listen(
          (t) => server('push_register', {'userToken': _fbToken, 'fcmToken': t}).catchError((_) => <String, dynamic>{}),
        );
        final first = await FirebaseMessaging.instance.getInitialMessage();
        if (first != null) _open(first);
        _started = true;
      }
      final perm = await FirebaseMessaging.instance.requestPermission();
      if (perm.authorizationStatus == AuthorizationStatus.denied) {
        status.value = 'Bạn đã tắt quyền thông báo của app.';
        return;
      }
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null) {
        status.value = 'Không lấy được mã thông báo.';
        return;
      }
      final r = await server('push_register', {'userToken': fbToken, 'fcmToken': token});
      status.value = 'Đang bật cho ${r['pages']} Page.';
    } catch (e) {
      status.value = 'Lỗi bật thông báo: $e';
    }
  }

  /// Đăng xuất: bỏ mã thông báo của máy này để không nhận tin của tài khoản cũ nữa.
  static Future<void> unregister() async {
    _fbToken = '';
    status.value = 'Chưa bật';
    if (!_started) return;
    await FirebaseMessaging.instance.deleteToken().catchError((_) {});
  }

  static void _foreground(RemoteMessage m) {
    incoming.value = Map.of(m.data);
    if (ChatOpen.key == '${m.data['pageId']}_${m.data['psid']}') return; // đang mở đúng khách: tin đã hiện trong khung chat
    final ctx = navKey.currentContext;
    if (ctx == null || m.notification == null) return;
    ScaffoldMessenger.of(ctx).showSnackBar(
      SnackBar(
        content: Text('${m.notification!.title}: ${m.notification!.body}'),
        action: SnackBarAction(label: 'Mở', onPressed: () => _open(m)),
      ),
    );
  }

  static Future<void> _open(RemoteMessage m) async {
    final c = conversationOf(m.data);
    if (c != null) navKey.currentState?.push(MaterialPageRoute(builder: (_) => ChatScreen(c)));
  }
}
