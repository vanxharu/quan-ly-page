// Thông báo tin khách do app tự hiện (máy chủ gửi tin chỉ có dữ liệu): có ô Trả lời và nút Đã đọc ngay trên thông báo,
// chạy cả khi app đã tắt (Firebase đánh thức app ở chế độ nền).
import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart' show FbPage, friendlyError, server, splitMessage;
import 'assets.dart' show AutoOwnStore, ownOrderedKey;

const _apiKey = String.fromEnvironment('FIREBASE_API_KEY');
const _appId = String.fromEnvironment('FIREBASE_APP_ID');
const _sender = String.fromEnvironment('FIREBASE_SENDER_ID');
const _project = String.fromEnvironment('FIREBASE_PROJECT_ID');
const _graph = 'https://graph.facebook.com/v25.0';

final _plugin = FlutterLocalNotificationsPlugin();
bool _ready = false;

/// Bấm vào thông báo (không phải nút): app mở hội thoại này. Gán trong push.dart.
void Function(Map<String, dynamic> data)? onNotificationTap;

/// Bấm thông báo nhắc lên bài: app mở màn Đăng bài. Gán trong main.dart.
void Function()? onPostReminderTap;
void Function()? onPromoTap;

/// Bấm thông báo tiền vào chưa khớp: app mở Lịch sử nhận tiền để gán. Gán trong main.dart.
void Function()? onBankTap;

/// Bấm thông báo bài VIP thiếu like: app mở thống kê của đơn đó. Gán trong main.dart.
void Function(Map<String, dynamic> data)? onVipTap;

/// Thông báo bài mới của Page: [order] = bấm Đồng ý (tạo đơn luôn), không thì mở Tài sản của tôi. Gán trong main.dart.
void Function(Map<String, dynamic> data, bool order)? onNewPostTap;

int notifId(Map d) => '${d['pageId']}_${d['psid']}'.hashCode & 0x7fffffff;

Future<void> initNotify() async {
  if (_ready) return;
  await _plugin.initialize(
    settings: const InitializationSettings(android: AndroidInitializationSettings('ic_stat_msg')),
    onDidReceiveNotificationResponse: _onResponse,
    onDidReceiveBackgroundNotificationResponse: notifyBackgroundResponse,
  );
  _ready = true;
}

/// Mở app bằng thông báo bài mới khi app đang tắt hẳn: (dữ liệu, bấm Đồng ý). Bấm Bỏ qua / thông báo khác → null.
Future<(Map<String, dynamic>, bool)?> launchNewPost() async {
  final d = await _plugin.getNotificationAppLaunchDetails();
  final r = d?.notificationResponse, m = _decode(r?.payload);
  if (d?.didNotificationLaunchApp != true || m == null || m['type'] != 'newPost' || r!.actionId == 'own_skip') return null;
  return (m, r.actionId == 'own_order');
}

/// Máy chủ báo Page có bài mới (kể cả đăng qua Business Suite): Page bật "Hỏi lên đơn bài mới" thì hỏi có lên đơn không.
/// Bài máy này vừa tự lên đơn (đăng từ app) thì thôi. Chạy được ở luồng nền.
Future<void> showNewPost(Map<String, dynamic> d) async {
  final c = (await AutoOwnStore.load())['${d['pageId']}'];
  if (c == null || !c.ask || !c.ready) return;
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload(); // màn chính (isolate khác) vừa ghi bài đã tự lên đơn
  if ((prefs.getStringList(ownOrderedKey) ?? const []).contains('${d['postId']}')) return;
  await initNotify();
  final page = '${d['pageName'] ?? ''}'.isEmpty ? 'Page' : '${d['pageName']}';
  await _plugin.show(
    id: 'post_${d['postId']}'.hashCode & 0x7fffffff, // bài nhiều ảnh báo nhiều lần: hiện đè một thông báo
    title: 'Bài mới trên $page',
    body: 'Lên đơn ${c.name} · ${c.qty} cho bài này?',
    payload: jsonEncode({...d, 'type': 'newPost'}),
    notificationDetails: const NotificationDetails(
      android: AndroidNotificationDetails(
        'ownOrder',
        'Lên đơn bài mới',
        importance: Importance.high,
        priority: Priority.high,
        actions: [
          AndroidNotificationAction('own_order', 'Đồng ý', showsUserInterface: true, cancelNotification: true),
          AndroidNotificationAction('own_skip', 'Bỏ qua', cancelNotification: true),
        ],
      ),
    ),
  );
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

/// Page lưu trên máy (đăng nhập trong app), dùng được ở luồng nền.
Future<FbPage?> savedPage(String pageId) async {
  try {
    final pages = jsonDecode(await const FlutterSecureStorage().read(key: 'pages') ?? '[]') as List;
    final p = pages.whereType<Map>().where((p) => '${p['id']}' == pageId).firstOrNull;
    return p == null ? null : FbPage(pageId, '${p['name'] ?? ''}', '${p['token'] ?? ''}', '${p['picture'] ?? ''}');
  } catch (_) {
    return null;
  }
}

Future<String> _pageToken(String pageId) async => (await savedPage(pageId))?.token ?? '';

Future<Uint8List?> _get(String url) async {
  try {
    final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 3));
    final type = r.headers['content-type'] ?? '';
    return r.statusCode == 200 && r.bodyBytes.isNotEmpty && type.startsWith('image/') ? r.bodyBytes : null;
  } catch (_) {
    return null;
  }
}

// Khách nhắn liền nhiều tin: ảnh đã cắt tròn dùng lại ngay, thông báo sau không phải chờ tải ảnh.
final _avatars = <String, Uint8List>{};

/// Ảnh khách cho thông báo, chờ tối đa 3 giây: quá thì báo ngay không ảnh (tin tới nhanh quan trọng hơn ảnh).
Future<Uint8List?> _avatar(Map d) async {
  final k = '${d['pageId']}_${d['psid']}';
  final hit = _avatars[k];
  if (hit != null) return hit;
  final b = await _fetchAvatar(d).timeout(const Duration(seconds: 3), onTimeout: () => null);
  if (b != null) _avatars[k] = b;
  if (_avatars.length > 50) _avatars.remove(_avatars.keys.first); // giữ ít, mỗi ảnh vài chục KB
  return b;
}

/// Ảnh thật của khách, cắt tròn như Business Suite: ảnh máy chủ gửi kèm, không có thì hỏi Facebook bằng token Page.
Future<Uint8List?> _fetchAvatar(Map d) async {
  var bytes = '${d['pic'] ?? ''}'.startsWith('http') ? await _get('${d['pic']}') : null;
  if (bytes == null) {
    final token = await _pageToken('${d['pageId']}');
    if (token.isNotEmpty) bytes = await _get('$_graph/${d['psid']}/picture?type=large&access_token=$token');
  }
  if (bytes == null) return null;
  try {
    final img = (await (await ui.instantiateImageCodec(bytes, targetWidth: 192, targetHeight: 192)).getNextFrame()).image;
    final rec = ui.PictureRecorder(), c = ui.Canvas(rec), r = const ui.Rect.fromLTWH(0, 0, 192, 192);
    c.clipPath(ui.Path()..addOval(r));
    c.drawImageRect(img, ui.Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()), r, ui.Paint()..filterQuality = ui.FilterQuality.high);
    final out = await (await rec.endRecording().toImage(192, 192)).toByteData(format: ui.ImageByteFormat.png);
    return out?.buffer.asUint8List();
  } catch (_) {
    return bytes;
  }
}

/// Vài tin gần nhất của mỗi thông báo (khách nhắn liền "a", "b", "c" → hiện cả 3, không chỉ "c").
final _recent = <int, List<String>>{};

const _actions = [
  AndroidNotificationAction('reply', 'Trả lời', inputs: [AndroidNotificationActionInput(label: 'Nhập tin trả lời…')], allowGeneratedReplies: true),
  AndroidNotificationAction('read', 'Đã đọc', cancelNotification: true),
];

/// Mở hội thoại trong app: gỡ thông báo của khách đó. Giữ lại thông báo "Chưa gửi được / Chưa chắc đã gửi" (còn chữ bạn gõ).
Future<void> clearChatNotif(String key) async {
  final id = key.hashCode & 0x7fffffff;
  try {
    final l = await _plugin.getActiveNotifications();
    if (l.any((n) => n.id == id && !(n.title ?? '').startsWith('Chưa '))) await _plugin.cancel(id: id);
  } catch (_) {}
}

String _esc(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

/// Thông báo tin khách giống Business Suite: 1 ảnh tròn của khách (+ huy hiệu app do Android tự gắn), "Đến <Page>", tên khách, nội dung.
Future<void> showMessage(Map<String, dynamic> d) async {
  // Page đã bỏ chọn ở Cài đặt › Page đang quản lý: không báo (máy chủ vẫn gửi, lọc ở máy; luồng nền đọc lại lựa chọn mới nhất).
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    if ((prefs.getStringList('hiddenPages') ?? const []).contains('${d['pageId']}')) return;
  } catch (_) {}
  await initNotify();
  final text = '${d['text'] ?? ''}', name = '${d['name'] ?? ''}'.isEmpty ? 'Khách' : '${d['name']}';
  final page = '${d['pageName'] ?? ''}', title = page.isEmpty ? name : 'Đến $page';
  final id = notifId(d), cached = _avatars['${d['pageId']}_${d['psid']}'];
  Future<bool> isOpen() => _plugin.getActiveNotifications().then((l) => l.any((n) => n.id == id), onError: (_) => false);
  // Thông báo cũ đã bị vuốt/đọc → bắt đầu lại, không nối tin đã xem.
  final open = await isOpen();
  final lines = _recent[id] = [if (open) ...?_recent[id], text];
  if (lines.length > 5) lines.removeAt(0);
  final big = lines.map((t) => _esc(t).replaceAll('\n', '<br>')).join('<br>');
  // Báo ngay (ảnh khách đã có thì kèm luôn); chưa có ảnh thì tải xong mới gắn vào, cập nhật lặng lẽ không kêu lần hai.
  Future<void> post(Uint8List? pic, {bool quiet = false}) => _plugin.show(
    id: id,
    title: title,
    body: page.isEmpty ? text : '$name\n$text',
    payload: jsonEncode(d),
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        'messages',
        'Tin nhắn khách',
        importance: Importance.max,
        priority: Priority.high,
        category: AndroidNotificationCategory.message,
        largeIcon: pic == null ? null : ByteArrayAndroidBitmap(pic),
        onlyAlertOnce: quiet,
        styleInformation: BigTextStyleInformation(
          page.isEmpty ? big : '<b>${_esc(name)}</b><br>$big',
          htmlFormatBigText: true,
          contentTitle: _esc(title),
          htmlFormatContentTitle: true,
        ),
        actions: _actions,
      ),
    ),
  );
  await post(cached, quiet: d['more'] == true);
  if (cached != null) return;
  final pic = await _avatar(d);
  // Khách vừa nhắn thêm (thông báo mới đã hiện) hoặc đã vuốt / đọc: không gắn ảnh vào nội dung cũ.
  if (pic != null && identical(_recent[id], lines) && await isOpen()) await post(pic, quiet: true);
}

void _onResponse(NotificationResponse r) {
  final d = _decode(r.payload);
  if (d == null) return;
  if (d['type'] == 'promo') return onPromoTap?.call();
  if (d['type'] == 'postReminder') return onPostReminderTap?.call();
  if (d['type'] == 'bankLog') return onBankTap?.call();
  if (d['type'] == 'vipShort') return onVipTap?.call(d);
  if (d['type'] == 'newPost') {
    if (r.actionId != 'own_skip') onNewPostTap?.call(d, r.actionId == 'own_order');
    return;
  }
  if (r.actionId == null) {
    onNotificationTap?.call(d);
  } else {
    _act(r, d);
  }
}

@pragma('vm:entry-point')
Future<void> notifyBackgroundResponse(NotificationResponse r) async {
  final d = _decode(r.payload);
  if (d != null && d['type'] != 'newPost' && r.actionId != null) await _act(r, d); // Bỏ qua bài mới: chỉ đóng thông báo
}

/// Chữ hiện lại khi trả lời từ thông báo bị lỗi. Tin dài đứt giữa chừng: chỉ đưa phần khách chưa nhận, chép lại không gửi trùng.
String unsentNote(List<String> parts, int sent) => sent == 0
    ? 'Tin của bạn: ${parts.join('\n')}'
    : 'Khách đã nhận $sent/${parts.length} phần đầu. Chỉ gửi lại phần sau: ${parts.skip(sent).join('\n')}';

/// Trả lời / Đã đọc bằng token Page lưu trên máy (gửi thẳng Facebook, như khi trả lời trong app).
Future<void> _act(NotificationResponse r, Map<String, dynamic> d) async {
  WidgetsFlutterBinding.ensureInitialized();
  await initNotify();
  final id = notifId(d);
  _recent.remove(id);
  final text = (r.input ?? '').trim(), parts = splitMessage(text);
  var sent = 0; // số phần của tin dài đã tới khách
  try {
    final token = await _pageToken('${d['pageId']}');
    if (token.isEmpty) throw Exception('chưa đăng nhập Page này trong app');
    final reply = r.actionId == 'reply';
    if (reply && text.isEmpty) return;
    final to = {'id': d['psid']};
    final bodies = reply
        ? [
            for (final part in parts)
              {
                'recipient': to,
                'messaging_type': 'RESPONSE',
                'message': {'text': part},
              },
          ]
        : [
            {'recipient': to, 'sender_action': 'mark_seen'},
          ];
    for (final body in bodies) {
      final res = await http
          .post(Uri.parse('$_graph/me/messages?access_token=$token'), headers: {'Content-Type': 'application/json'}, body: jsonEncode(body))
          .timeout(const Duration(seconds: 20));
      final err = (jsonDecode(res.body) as Map)['error'];
      if (err is Map) throw Exception(err['message'] ?? 'Facebook từ chối');
      sent++;
    }
    if (reply) {
      await _plugin.show(
        id: id,
        title: '${d['title'] ?? d['name'] ?? 'Khách'}',
        body: 'Bạn: $text',
        payload: jsonEncode(d),
        notificationDetails: const NotificationDetails(
          // Cùng kênh 'messages' (quan trọng cao): silent để xác nhận không reo/hiện nổi lại như tin mới.
          android: AndroidNotificationDetails(
            'messages',
            'Tin nhắn khách',
            importance: Importance.low,
            priority: Priority.low,
            timeoutAfter: 4000,
            silent: true,
            onlyAlertOnce: true,
          ),
        ),
      );
    } else {
      await _plugin.cancel(id: id);
      // Bỏ "chưa đọc" ở máy chủ luôn (mở hội thoại = đã đọc), để app không còn tô đậm. Lỗi: bỏ qua.
      final user = await const FlutterSecureStorage().read(key: 'fbToken') ?? '';
      if (user.isNotEmpty) {
        await server('inbox', {'userToken': user, 'pageId': '${d['pageId']}', 'psid': '${d['psid']}'}).catchError((_) => <String, dynamic>{});
      }
    }
  } catch (e) {
    // "Đã đọc" lỗi (mất mạng, Page chưa đăng nhập…): thông báo đã tự đóng theo ý người dùng. Không bật lại một thông báo
    // reo to "Chưa gửi được" (không có tin nào để gửi); vẫn thử bỏ "chưa đọc" ở máy chủ để app không tô đậm hội thoại.
    if (r.actionId != 'reply') {
      debugPrint('notify: Đã đọc lỗi: ${friendlyError(e)}');
      final user = await const FlutterSecureStorage().read(key: 'fbToken').catchError((_) => null) ?? '';
      if (user.isNotEmpty) {
        await server('inbox', {'userToken': user, 'pageId': '${d['pageId']}', 'psid': '${d['psid']}'}).catchError((_) => <String, dynamic>{});
      }
      return;
    }
    // Hết giờ chờ / rớt mạng khi trả lời: Facebook có thể đã nhận tin. Không mời gửi lại 1 chạm (khách nhận 2 lần),
    // bấm thông báo mở hội thoại để xem tin đã tới chưa.
    if (r.actionId == 'reply' && (e is TimeoutException || e is SocketException || e is http.ClientException)) {
      await _plugin.show(
        id: id,
        title: 'Chưa chắc đã gửi cho ${d['name'] ?? 'khách'}',
        body: 'Mạng chậm nên chưa biết tin đã tới chưa. Bấm để mở hội thoại kiểm tra trước khi gửi lại.\n${unsentNote(parts, sent)}',
        payload: jsonEncode(d),
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails('messages', 'Tin nhắn khách', importance: Importance.max, priority: Priority.high, onlyAlertOnce: true),
        ),
      );
      return;
    }
    await _plugin.show(
      id: id,
      title: 'Chưa gửi được cho ${d['name'] ?? 'khách'}',
      // Giữ tin đã gõ + nút Trả lời để gửi lại.
      body: '${friendlyError(e).replaceFirst('Exception: ', '')}${text.isEmpty ? '' : '\n${unsentNote(parts, sent)}'}',
      payload: jsonEncode(d),
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'messages',
          'Tin nhắn khách',
          importance: Importance.max,
          priority: Priority.high,
          onlyAlertOnce: true,
          actions: _actions,
        ),
      ),
    );
  }
}

/// Tin đến khi app đang chạy nền hoặc đã tắt: Firebase chạy hàm này ở luồng riêng.
@pragma('vm:entry-point')
Future<void> pushBackground(RemoteMessage m) async {
  if (m.data['type'] == 'newPost') return showNewPost(Map.of(m.data));
  if (m.notification != null || m.data['psid'] == null) return; // tin kiểu cũ: Android đã tự hiện
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp(
      options: const FirebaseOptions(apiKey: _apiKey, appId: _appId, messagingSenderId: _sender, projectId: _project),
    );
  }
  await showMessage(Map.of(m.data));
}

/// Nhắn khách bằng token Page lưu trên máy (dùng ở luồng nền, khi app chưa mở). Thiếu Page/PSID hoặc Facebook từ chối → false.
Future<bool> sendAsPage(String pageId, String psid, String text) async {
  final token = await _pageToken(pageId);
  if (token.isEmpty || psid.isEmpty) return false;
  try {
    for (final part in splitMessage(text)) {
      final res = await http
          .post(
            Uri.parse('$_graph/me/messages?access_token=$token'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'recipient': {'id': psid},
              'messaging_type': 'RESPONSE',
              'message': {'text': part},
            }),
          )
          .timeout(const Duration(seconds: 20));
      if ((jsonDecode(res.body) as Map)['error'] != null) return false;
    }
    return true;
  } catch (_) {
    return false;
  }
}

/// Thông báo cho chủ shop về tiền vào (kênh riêng "Chuyển khoản").
/// [openLog]: bấm vào mở Lịch sử nhận tiền để gán tay.
Future<void> bankAlert(String title, String body, {bool openLog = false}) =>
    plainAlert(title, body, channel: 'bank', channelName: 'Chuyển khoản', payload: openLog ? '{"type":"bankLog"}' : null);

/// Thông báo chữ thường (không mở hội thoại khi bấm), vd máy chủ báo bài hẹn đăng lỗi lúc app đang mở.
Future<void> plainAlert(String title, String body, {String channel = 'messages', String channelName = 'Tin nhắn khách', String? payload}) async {
  await initNotify();
  await _plugin.show(
    id: '$title$body'.hashCode & 0x7fffffff,
    title: title,
    body: body,
    payload: payload,
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        channel,
        channelName,
        importance: Importance.high,
        priority: Priority.high,
        styleInformation: BigTextStyleInformation(body),
      ),
    ),
  );
}

/// Nhắc Page cần chọn ở màn "Chọn tài sản" của Business Suite: nhiều Page trùng tên, phải thấy logo mới biết chọn Page nào.
Future<void> pickPageHint(FbPage p) async {
  await initNotify();
  final pic = await _avatar({'pageId': p.id, 'psid': p.id, 'pic': p.picture});
  await _plugin.show(
    id: 'pickPage'.hashCode & 0x7fffffff,
    title: 'Chọn Page có logo này',
    body: p.name,
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        'messages',
        'Tin nhắn khách',
        importance: Importance.max,
        priority: Priority.high,
        timeoutAfter: 30000,
        largeIcon: pic == null ? null : ByteArrayAndroidBitmap(pic),
        styleInformation: BigTextStyleInformation(p.name),
      ),
    ),
  );
}
