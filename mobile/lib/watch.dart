// Máy chủ bot bị khoá (Supabase 402) thì không ai đẩy thông báo tin khách: app tự hỏi thẳng Facebook.
// App đang mở: hộp thư tự hỏi (inbox.dart). App ở nền / đã tắt: WatchService (Android) chạy watchMain mỗi phút một lượt.
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'notify.dart';

const watchMarksKey = 'watchMarks', watchOffKey = 'watchOff', pushWaitKey = 'pushWait';
const _every = Duration(minutes: 1);

/// Tin khách mới hơn [after] của một Page trong kết quả hỏi Facebook, cùng dạng dữ liệu thông báo đẩy của máy chủ.
/// Page đã trả lời sau đó thì thôi; trả lời trong 15 giây là tin tự động của Facebook (chào, vắng mặt) nên vẫn báo.
/// Một khách nhắn liền nhiều tin: mỗi tin một mục, cũ trước; từ mục thứ hai có 'more' (thêm vào thông báo, không kêu nữa).
List<Map<String, dynamic>> freshMessages(List<Conversation> list, DateTime after) => [
  for (final c in list)
    for (final (i, m) in c.lastFew
        .where((m) => m.fromId == c.customerId && m.at.isAfter(after))
        .where((m) => !c.lastFew.any((x) => x.fromId == c.page.id && x.at.difference(m.at) > const Duration(seconds: 15)))
        .indexed)
          {
            'pageId': c.page.id,
            'pageName': c.page.name,
            'psid': c.customerId,
            'name': c.customerName,
            'pic': c.pic,
            'text': m.text.isEmpty ? '[ảnh / tệp]' : m.text,
            'at': m.at.toUtc().toIso8601String(),
            if (i > 0) 'more': true,
          },
];

/// Đăng ký mã thông báo của máy với máy chủ bot. Máy chủ khoá: nhớ mã lại, dịch vụ nền đăng ký khi máy chủ mở
/// (app đang tắt thì không ai đăng ký thay, tin khách sẽ không báo nữa).
Future<void> pushRegister(String userToken, String fcmToken) async {
  final prefs = await SharedPreferences.getInstance();
  try {
    // mode 'data': máy chủ chỉ gửi dữ liệu, app tự hiện thông báo có ô Trả lời.
    await server('push_register', {'userToken': userToken, 'fcmToken': fcmToken, 'mode': 'data'});
    await prefs.remove(pushWaitKey);
  } on ApiError catch (e) {
    if (e.locked) await prefs.setString(pushWaitKey, fcmToken);
    rethrow;
  }
}

Future<void> _marksQueue = Future.value(); // nhiều Page xong cùng lúc: ghi mốc lần lượt, không đè nhau

/// Tin chưa báo của [page] trong [list], và dời mốc "đã báo" (lưu trên máy, chung cho app và dịch vụ nền nên không báo hai lần).
/// Page chưa có mốc (vừa bị khoá): chỉ đặt mốc từ bây giờ, không báo lại tin cũ.
Future<List<Map<String, dynamic>>> takeFresh(FbPage page, List<Conversation> list) {
  final job = _marksQueue.then((_) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    Map marks;
    try {
      marks = jsonDecode(prefs.getString(watchMarksKey) ?? '{}') as Map;
    } catch (_) {
      marks = {};
    }
    final had = marks[page.id];
    final out = had is int ? freshMessages(list, DateTime.fromMillisecondsSinceEpoch(had)) : <Map<String, dynamic>>[];
    var mark = had is int ? had : DateTime.now().millisecondsSinceEpoch;
    for (final m in list.expand((c) => c.lastFew)) {
      if (m.at.millisecondsSinceEpoch > mark) mark = m.at.millisecondsSinceEpoch;
    }
    if (mark != had) await prefs.setString(watchMarksKey, jsonEncode({...marks, page.id: mark}));
    return out;
  });
  _marksQueue = job.then((_) {}, onError: (_) {});
  return job;
}

/// Bật / tắt dịch vụ nền theo tình trạng máy chủ bot. Chạy ở luồng chính của app.
class Watch {
  static const _ch = MethodChannel('quanlypage/update');
  static const _visible = 'quanlypage.visible';
  static final off = ValueNotifier(false); // người dùng tắt ở Cài đặt
  static String? Function() _token = () => null;

  static void init(String? Function() token) {
    _token = token;
    serverLocked.addListener(_changed);
    SharedPreferences.getInstance().then((p) => off.value = p.getBool(watchOffKey) ?? false).catchError((_) => false);
    _mark(WidgetsBinding.instance.lifecycleState);
    AppLifecycleListener(onStateChange: _mark);
  }

  // Dịch vụ nền chạy cùng tiến trình, luồng khác: tên này còn đăng ký = app đang hiện trên màn hình, hộp thư tự hỏi rồi.
  static final _port = ReceivePort();
  static void _mark(AppLifecycleState? s) {
    IsolateNameServer.removePortNameMapping(_visible);
    if (s == null || s == AppLifecycleState.resumed || s == AppLifecycleState.inactive) {
      IsolateNameServer.registerPortWithName(_port.sendPort, _visible);
    }
  }

  static bool get appOnScreen => IsolateNameServer.lookupPortByName(_visible) != null;

  static Future<void> _changed() async {
    if (!serverLocked.value) await _forget();
    await sync();
  }

  static Future<void> _forget() async => (await SharedPreferences.getInstance()).remove(watchMarksKey);

  /// Khoá + đã đăng nhập + không tắt ở Cài đặt → chạy nền; còn lại → dừng.
  static Future<void> sync() async {
    final prefs = await SharedPreferences.getInstance();
    final on = serverLocked.value && _token() != null && !(prefs.getBool(watchOffKey) ?? false);
    await _ch.invokeMethod(on ? 'watchStart' : 'watchStop').catchError((_) => null);
  }

  static Future<void> setOff(bool v) async {
    off.value = v;
    await (await SharedPreferences.getInstance()).setBool(watchOffKey, v);
    await sync();
  }

  static Future<void> signedOut() async {
    await _forget();
    await (await SharedPreferences.getInstance()).remove(pushWaitKey);
    await sync();
  }
}

/// Một lượt của dịch vụ nền. Trả false = không cần chạy nữa (đã đăng xuất, hoặc máy chủ bot đã mở lại).
Future<bool> watchTick(int n, {Future<void> Function(Map<String, dynamic>)? show}) async {
  if (Watch.appOnScreen) return true;
  const storage = FlutterSecureStorage();
  final token = await storage.read(key: 'fbToken');
  if (token == null) return false;
  var reopened = false;
  // Mỗi 30 phút xem máy chủ bot đã mở lại chưa; mở rồi thì thông báo đẩy chạy lại như cũ.
  if (n > 0 && n % 30 == 0) {
    try {
      await server('inbox', {'userToken': token, 'since': DateTime.now().toUtc().toIso8601String()});
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      if (prefs.getString(pushWaitKey) case final fcm?) await pushRegister(token, fcm);
      reopened = true; // quét Facebook lượt cuối bên dưới rồi mới dừng: tin tới từ lượt trước chưa có thông báo đẩy
    } catch (_) {}
  }
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  if (fbPaused && !reopened) return true;
  final hidden = prefs.getStringList('hiddenPages') ?? const [];
  for (final p in (jsonDecode(await storage.read(key: 'pages') ?? '[]') as List).whereType<Map>()) {
    if (hidden.contains('${p['id']}')) continue;
    final page = FbPage('${p['id']}', '${p['name'] ?? ''}', '${p['token'] ?? ''}', '${p['picture'] ?? ''}');
    try {
      for (final d in await takeFresh(page, await loadConversations(page, messages: true))) {
        await (show ?? showMessage)(d);
      }
    } catch (e) {
      debugPrint('watch: ${page.name}: ${friendlyError(e)}'); // Page này lỗi: lượt sau hỏi lại, mốc chưa dời
    }
  }
  if (reopened) await prefs.remove(watchMarksKey);
  return !reopened;
}

/// Điểm vào của WatchService (WatchService.kt gọi theo tên).
@pragma('vm:entry-point')
Future<void> watchMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  for (var n = 0; ; n++) {
    try {
      if (!await watchTick(n)) break;
    } catch (e) {
      debugPrint('watch: ${friendlyError(e)}');
    }
    await Future.delayed(_every);
  }
  await const MethodChannel('quanlypage/watch').invokeMethod('stop');
}
