// Thông báo tin khách do app tự hiện (máy chủ gửi tin chỉ có dữ liệu): có ô Trả lời và nút Đã đọc ngay trên thông báo,
// chạy cả khi app đã tắt (Firebase đánh thức app ở chế độ nền).
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

const _apiKey = String.fromEnvironment('FIREBASE_API_KEY');
const _appId = String.fromEnvironment('FIREBASE_APP_ID');
const _sender = String.fromEnvironment('FIREBASE_SENDER_ID');
const _project = String.fromEnvironment('FIREBASE_PROJECT_ID');
const _graph = 'https://graph.facebook.com/v25.0';

final _plugin = FlutterLocalNotificationsPlugin();
bool _ready = false;

/// Bấm vào thông báo (không phải nút): app mở hội thoại này. Gán trong push.dart.
void Function(Map<String, dynamic> data)? onNotificationTap;

int notifId(Map d) => '${d['pageId']}_${d['psid']}'.hashCode & 0x7fffffff;

Future<void> initNotify() async {
  if (_ready) return;
  await _plugin.initialize(
    settings: const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')),
    onDidReceiveNotificationResponse: _onResponse,
    onDidReceiveBackgroundNotificationResponse: notifyBackgroundResponse,
  );
  _ready = true;
}

/// Mở app bằng thông báo khi app đang tắt hẳn.
Future<Map<String, dynamic>?> launchData() async {
  final d = await _plugin.getNotificationAppLaunchDetails();
  final r = d?.notificationResponse;
  if (d?.didNotificationLaunchApp != true || r == null || r.actionId != null) return null;
  return _decode(r.payload);
}

Map<String, dynamic>? _decode(String? p) {
  try {
    return (jsonDecode(p ?? '') as Map).cast<String, dynamic>();
  } catch (_) {
    return null;
  }
}

/// Hiện thông báo tin khách: kênh "messages" mức cao (hiện nổi), ô Trả lời + nút Đã đọc.
Future<void> showMessage(Map<String, dynamic> d) async {
  await initNotify();
  final text = '${d['text'] ?? ''}';
  await _plugin.show(
    id: notifId(d),
    title: '${d['title'] ?? d['name'] ?? 'Khách'}',
    body: text,
    payload: jsonEncode(d),
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        'messages',
        'Tin nhắn khách',
        importance: Importance.max,
        priority: Priority.high,
        category: AndroidNotificationCategory.message,
        styleInformation: BigTextStyleInformation(text),
        actions: const [
          AndroidNotificationAction('reply', 'Trả lời', inputs: [AndroidNotificationActionInput(label: 'Nhập tin trả lời…')], allowGeneratedReplies: true),
          AndroidNotificationAction('read', 'Đã đọc', cancelNotification: true),
        ],
      ),
    ),
  );
}

void _onResponse(NotificationResponse r) {
  final d = _decode(r.payload);
  if (d == null) return;
  if (r.actionId == null) {
    onNotificationTap?.call(d);
  } else {
    _act(r, d);
  }
}

@pragma('vm:entry-point')
void notifyBackgroundResponse(NotificationResponse r) {
  final d = _decode(r.payload);
  if (d != null && r.actionId != null) _act(r, d);
}

/// Trả lời / Đã đọc bằng token Page lưu trên máy (gửi thẳng Facebook, như khi trả lời trong app).
Future<void> _act(NotificationResponse r, Map<String, dynamic> d) async {
  WidgetsFlutterBinding.ensureInitialized();
  await initNotify();
  final id = notifId(d);
  try {
    final pages = jsonDecode(await const FlutterSecureStorage().read(key: 'pages') ?? '[]') as List;
    final token = '${pages.whereType<Map>().where((p) => '${p['id']}' == '${d['pageId']}').firstOrNull?['token'] ?? ''}';
    if (token.isEmpty) throw Exception('chưa đăng nhập Page này trong app');
    final text = (r.input ?? '').trim();
    final body = r.actionId == 'reply'
        ? {
            'recipient': {'id': d['psid']},
            'messaging_type': 'RESPONSE',
            'message': {'text': text},
          }
        : {
            'recipient': {'id': d['psid']},
            'sender_action': 'mark_seen',
          };
    if (r.actionId == 'reply' && text.isEmpty) return;
    final res = await http
        .post(Uri.parse('$_graph/me/messages?access_token=$token'), headers: {'Content-Type': 'application/json'}, body: jsonEncode(body))
        .timeout(const Duration(seconds: 20));
    final err = (jsonDecode(res.body) as Map)['error'];
    if (err is Map) throw Exception(err['message'] ?? 'Facebook từ chối');
    if (r.actionId == 'reply') {
      await _plugin.show(
        id: id,
        title: '${d['title'] ?? d['name'] ?? 'Khách'}',
        body: 'Bạn: $text',
        payload: jsonEncode(d),
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails('messages', 'Tin nhắn khách', importance: Importance.low, priority: Priority.low, timeoutAfter: 4000),
        ),
      );
    } else {
      await _plugin.cancel(id: id);
    }
  } catch (e) {
    await _plugin.show(
      id: id,
      title: 'Chưa gửi được cho ${d['name'] ?? 'khách'}',
      body: '$e'.replaceFirst('Exception: ', ''),
      payload: jsonEncode(d),
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails('messages', 'Tin nhắn khách', importance: Importance.max, priority: Priority.high),
      ),
    );
  }
}

/// Tin đến khi app đang chạy nền hoặc đã tắt: Firebase chạy hàm này ở luồng riêng.
@pragma('vm:entry-point')
Future<void> pushBackground(RemoteMessage m) async {
  if (m.notification != null || m.data['psid'] == null) return; // tin kiểu cũ: Android đã tự hiện
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp(
      options: const FirebaseOptions(apiKey: _apiKey, appId: _appId, messagingSenderId: _sender, projectId: _project),
    );
  }
  await showMessage(Map.of(m.data));
}
