import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'inbox.dart';
import 'main.dart';
import 'notify.dart';
import 'theme.dart';
import 'watch.dart';

// Cấu hình Firebase do CI truyền vào (--dart-define, lấy từ secret GOOGLE_SERVICES_JSON). Thiếu → app chạy, chỉ không có thông báo.
const _apiKey = String.fromEnvironment('FIREBASE_API_KEY');
const _appId = String.fromEnvironment('FIREBASE_APP_ID');
const _sender = String.fromEnvironment('FIREBASE_SENDER_ID');
const _project = String.fromEnvironment('FIREBASE_PROJECT_ID');

class Push {
  static final status = ValueNotifier('Chưa bật');
  static bool _on = false;

  /// Thông báo chỉ hiện tin của Page đang chọn ở Cài đặt › Page đang quản lý (lọc ngay trên máy, xem showMessage).
  static void pagesChanged() {
    if (_on) status.value = 'Đang bật cho ${session.pages.length} Page.';
  }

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

  static Future<void>? _setup; // đang khởi tạo: hai lần register sát nhau (đăng nhập lại) chờ chung một lần
  static bool _listening = false;

  /// Khởi tạo Firebase + nghe thông báo đúng một lần. Lỗi giữa chừng thì lần register sau làm tiếp,
  /// không khởi tạo lại Firebase (lỗi duplicate-app) và không nghe trùng (mỗi tin hiện 2 thông báo, push_register 2 lần).
  static Future<void> _init() async {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: const FirebaseOptions(apiKey: _apiKey, appId: _appId, messagingSenderId: _sender, projectId: _project),
      );
    }
    if (!_listening) {
      _listening = true;
      FirebaseMessaging.onMessageOpenedApp.listen(_open);
      FirebaseMessaging.onMessage.listen(_foreground);
      FirebaseMessaging.onBackgroundMessage(pushBackground);
      onNotificationTap = _openData;
      FirebaseMessaging.instance.onTokenRefresh.listen(
        (t) => _fbToken.isEmpty ? null : pushRegister(_fbToken, t).catchError((_) {}),
      );
    }
    await initNotify();
    final tapped = await launchData();
    if (tapped != null) _openData(tapped);
    final first = await FirebaseMessaging.instance.getInitialMessage();
    if (first != null) _open(first);
    _started = true;
  }

  static Future<void> register(String fbToken) async {
    if (_apiKey.isEmpty) {
      status.value = 'Bản này chưa cấu hình Firebase.';
      // Không có Firebase thì requestPermission của FCM không chạy: vẫn xin quyền thông báo (Android 13+)
      // cho nhắc giờ vàng, nhận tiền ngân hàng, tạo bài xong… qua flutter_local_notifications.
      await askLocalPermission();
      return;
    }
    _fbToken = fbToken;
    try {
      if (!_started) await (_setup ??= _init().whenComplete(() => _setup = null));
      final perm = await FirebaseMessaging.instance.requestPermission();
      if (perm.authorizationStatus == AuthorizationStatus.denied) {
        status.value = 'Bạn đã tắt quyền thông báo của app.';
        return;
      }
      // Đã đăng xuất (hoặc đổi tài khoản) trong lúc chờ: dừng, không đăng ký máy này cho tài khoản cũ.
      if (_fbToken != fbToken) return;
      final token = await FirebaseMessaging.instance.getToken();
      if (_fbToken != fbToken) {
        if (_fbToken.isEmpty) await FirebaseMessaging.instance.deleteToken().catchError((_) {});
        return;
      }
      if (token == null) {
        status.value = 'Không lấy được mã thông báo.';
        return;
      }
      await pushRegister(fbToken, token);
      if (_fbToken != fbToken) {
        // Đăng xuất đúng lúc máy chủ đang ghi: bỏ mã này để máy chủ không gửi được tin của tài khoản cũ nữa.
        if (_fbToken.isEmpty) await FirebaseMessaging.instance.deleteToken().catchError((_) {});
        return;
      }
      _on = true;
      pagesChanged();
      _offerBattery();
    } catch (e) {
      status.value = serverLocked.value
          ? 'Máy chủ bot đang khoá: app tự hỏi Facebook, tin báo chậm khoảng 1 phút.'
          : 'Lỗi bật thông báo: ${friendlyError(e)}';
      if (serverLocked.value) {
        serverLocked
          ..removeListener(_reopened)
          ..addListener(_reopened);
        await Watch.sync();
        _offerBattery();
      }
    }
  }

  /// Máy chủ mở lại khi app đang chạy: đăng ký thông báo đẩy ngay, không đợi lần mở app sau.
  static void _reopened() {
    if (serverLocked.value) return;
    serverLocked.removeListener(_reopened);
    if (_fbToken.isNotEmpty) register(_fbToken);
  }

  /// Xin quyền POST_NOTIFICATIONS qua flutter_local_notifications (đã có quyền thì không hiện gì). Lỗi → false.
  static Future<bool> askLocalPermission() async {
    try {
      await initNotify();
      return await FlutterLocalNotificationsPlugin()
              .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
              ?.requestNotificationsPermission() ??
          true;
    } catch (e) {
      debugPrint('push: không xin được quyền thông báo: $e');
      return false;
    }
  }

  /// Đăng xuất: bỏ mã thông báo của máy này để không nhận tin của tài khoản cũ nữa.
  static Future<void> unregister() async {
    _fbToken = '';
    status.value = 'Chưa bật';
    if (!_started) return;
    await FirebaseMessaging.instance.deleteToken().catchError((_) {});
  }

  static const _ch = MethodChannel('quanlypage/update');
  static final battery = ValueNotifier<bool?>(null); // true = được chạy nền không giới hạn

  static Future<bool> batteryOk() async {
    final ok = await _ch.invokeMethod<bool>('batteryOk').catchError((_) => true) ?? true;
    battery.value = ok;
    return ok;
  }

  static Future<void> askBattery() => _ch.invokeMethod('batteryAsk').catchError((_) => null);

  /// Hỏi một lần sau khi bật thông báo: máy đang tiết kiệm pin cho app thì xin chạy nền không giới hạn.
  static Future<void> _offerBattery() async {
    if (await batteryOk()) return;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('askedBattery') == true) return;
    await prefs.setBool('askedBattery', true);
    final ctx = navKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    final go = await bsDialog<bool>(
      context: ctx,
      builder: (c) => AlertDialog(
        title: const Text('Cho app chạy nền'),
        content: const Text('Để không lỡ tin khách khi tắt màn hình, cho Quản lý Page "không giới hạn pin". Bấm Cho phép rồi chọn Cho phép ở bảng tiếp theo.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Để sau')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Cho phép')),
        ],
      ),
    );
    if (go == true) await askBattery();
  }

  static void _foreground(RemoteMessage m) {
    if (m.data['type'] == 'newPost') {
      showNewPost(Map.of(m.data)).catchError((_) {});
      return;
    }
    // Thông báo thường của máy chủ (vd bài hẹn đăng lỗi): app đang mở thì Android không tự hiện, hiện giúp.
    if (m.notification case final n? when m.data['psid'] == null) {
      plainAlert(n.title ?? '', n.body ?? '').catchError((_) {});
      return;
    }
    deliver(Map.of(m.data));
  }

  /// Tin khách mới lúc app đang mở (máy chủ đẩy tới, hoặc app tự hỏi Facebook khi máy chủ khoá).
  static Future<void> deliver(Map<String, dynamic> d) async {
    incoming.value = d;
    if (ChatOpen.key == '${d['pageId']}_${d['psid']}') return; // đang mở đúng khách: tin đã hiện trong khung chat
    // Đang mở app nhưng ở màn khác: vẫn hiện thông báo nổi (có ô Trả lời) như khi app chạy nền.
    await showMessage(d).catchError((_) {});
  }

  static Future<void> _open(RemoteMessage m) => _openData(m.data);

  static Future<void> _openData(Map<String, dynamic> d) async {
    final c = conversationOf(d);
    if (c != null && ChatOpen.key != c.key) navKey.currentState?.push(MaterialPageRoute(builder: (_) => ChatScreen(c)));
  }
}
