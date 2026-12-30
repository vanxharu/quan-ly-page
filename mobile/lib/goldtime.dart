// Giờ vàng đăng bài (điền sẵn, sửa được) và thông báo nhắc lên bài hằng ngày.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'notify.dart';
import 'promo.dart';
import 'theme.dart';

/// Giờ vàng mặc định (phút trong ngày): sáng trước giờ làm, trưa nghỉ, tối rảnh, tối muộn lướt Facebook.
const defaultGoldenHours = [7 * 60, 11 * 60 + 30, 19 * 60 + 30, 21 * 60];

/// Nhắc trước giờ vàng bao nhiêu phút (đủ để mở app, soạn hoặc duyệt bài).
const remindLead = 15;

String hhmm(int minutes) => '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';

class GoldenHours {
  List<int> minutes; // đã sắp xếp, không trùng
  bool remind;
  GoldenHours(List<int> m, {this.remind = false}) : minutes = normalizeHours(m);

  static Future<GoldenHours> load() async {
    final p = await SharedPreferences.getInstance();
    final saved = p.getStringList('goldenHours');
    final m = saved?.map(int.tryParse).whereType<int>().toList();
    return GoldenHours(m == null || m.isEmpty ? defaultGoldenHours : m, remind: p.getBool('postRemind') ?? false);
  }

  /// Lưu cài đặt và hẹn lại nhắc. false = máy không cho hẹn thông báo (cài đặt vẫn lưu).
  Future<bool> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList('goldenHours', [for (final m in minutes) '$m']);
    await p.setBool('postRemind', remind);
    return syncPostReminders(this);
  }
}

List<int> normalizeHours(Iterable<int> m) => (m.where((x) => x >= 0 && x < 24 * 60).toSet().toList()..sort());

/// [count] giờ vàng sắp tới, cách bây giờ ít nhất [lead] (Facebook cần ≥ 10 phút để hẹn).
List<DateTime> nextGoldenSlots(List<int> golden, int count, {DateTime? now, Duration lead = const Duration(minutes: 15)}) {
  final hours = normalizeHours(golden.isEmpty ? defaultGoldenHours : golden);
  final n = now ?? DateTime.now(), from = n.add(lead), out = <DateTime>[];
  for (var day = 0; out.length < count && day < 400; day++) {
    for (final m in hours) {
      final t = DateTime(n.year, n.month, n.day + day, m ~/ 60, m % 60);
      if (!t.isBefore(from)) out.add(t);
      if (out.length == count) break;
    }
  }
  return out;
}

/// Khung giờ vàng thứ [k] của [slots] (từ giờ vàng đó tới trước giờ vàng kế tiếp) đã có bài nào trong [times] chưa.
bool slotTaken(List<DateTime> slots, int k, Iterable<DateTime> times) =>
    times.any((t) => !t.isBefore(slots[k]) && (k + 1 >= slots.length || t.isBefore(slots[k + 1])));

/// "Hôm nay 19:30", "Mai 07:00", "T7 20/12 11:30".
String slotLabel(DateTime t, [DateTime? now]) {
  final n = now ?? DateTime.now();
  final d = DateTime(t.year, t.month, t.day).difference(DateTime(n.year, n.month, n.day)).inDays;
  final time = hhmm(t.hour * 60 + t.minute);
  if (d == 0) return 'Hôm nay $time';
  if (d == 1) return 'Mai $time';
  const wd = ['T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'CN'];
  return '${wd[t.weekday - 1]} ${t.day}/${t.month} $time';
}

const _remindBase = 7100; // mã thông báo nhắc: 7100 + thứ tự giờ vàng
const _remindMax = 24;

const _channel = MethodChannel('quanlypage/update');
bool _tzReady = false;

/// Múi giờ để hẹn nhắc: theo tên múi giờ của máy (Android TimeZone.getDefault().id, qua kênh gốc) để
/// "hằng ngày lúc 19:15" đi theo giờ máy cả khi có giờ mùa hè. Không đọc được tên → [locationForOffset] theo độ lệch
/// hiện tại (lần mở app sau hẹn lại, nên đổi múi giờ cũng tự đúng lại).
Future<tz.Location> deviceLocation() async {
  if (!_tzReady) {
    tzdata.initializeTimeZones();
    _tzReady = true;
  }
  try {
    final name = await _channel.invokeMethod<String>('timeZone');
    if (name != null && name.isNotEmpty) return tz.getLocation(name);
  } catch (e) {
    debugPrint('goldtime: không đọc được múi giờ máy: $e');
  }
  return locationForOffset(DateTime.now().timeZoneOffset);
}

/// Múi giờ cố định theo độ lệch nguyên giờ (Etc/GMT-7 = UTC+7, dấu ngược theo chuẩn IANA); lệch lẻ phút → UTC
/// (giờ hẹn vẫn đúng tới khi máy đổi múi giờ / giờ mùa hè, và được hẹn lại mỗi lần mở app).
tz.Location locationForOffset(Duration offset) {
  if (offset == Duration.zero) return tz.UTC;
  if (offset.inMinutes % 60 == 0) {
    final h = offset.inHours;
    try {
      return tz.getLocation('Etc/GMT${h > 0 ? '-' : '+'}${h.abs()}');
    } catch (_) {}
  }
  return tz.UTC;
}

/// Giờ hẹn lần nhắc đầu tiên cho giờ vàng [m] (phút trong ngày) theo múi giờ [loc]: trước [remindLead] phút,
/// đã qua thì sang ngày mai.
tz.TZDateTime firstReminderAt(tz.Location loc, int m, tz.TZDateTime now) {
  var at = tz.TZDateTime(loc, now.year, now.month, now.day, m ~/ 60, m % 60).subtract(const Duration(minutes: remindLead));
  if (!at.isAfter(now)) at = tz.TZDateTime(loc, now.year, now.month, now.day + 1, m ~/ 60, m % 60).subtract(const Duration(minutes: remindLead));
  return at;
}

/// Mở app: hẹn lại nhắc giờ vàng (nếu đang bật) theo múi giờ hiện tại của máy.
Future<void> resyncPostReminders() async {
  final g = await GoldenHours.load();
  if (g.remind) await syncPostReminders(g);
}

/// Lên lịch lại thông báo nhắc hằng ngày (trước mỗi giờ vàng [remindLead] phút). Tắt nhắc thì xoá hết.
/// Trả false nếu máy không cho hẹn (giữ cài đặt, lần mở app sau thử lại); lỗi được ghi log.
/// Các lần hẹn lại chạy nối tiếp (bật rồi tắt nhanh, xoá 2 giờ liên tiếp): lần sau luôn chạy sau lần trước,
/// trạng thái cuối cùng thắng, không còn nhắc sót khi đã tắt.
Future<bool> syncPostReminders(GoldenHours g) {
  final run = _remindChain.then((_) => _syncPostRemindersNow(g));
  _remindChain = run.then((_) {}, onError: (_) {});
  return run;
}

Future<void> _remindChain = Future.value();

Future<bool> _syncPostRemindersNow(GoldenHours g) async {
  final plugin = FlutterLocalNotificationsPlugin();
  try {
    await initNotify();
    for (var i = 0; i < _remindMax; i++) {
      await plugin.cancel(id: _remindBase + i);
    }
    if (!g.remind) return true;
    final loc = await deviceLocation();
    final now = tz.TZDateTime.now(loc);
    for (final (i, m) in g.minutes.take(_remindMax).indexed) {
      await plugin.zonedSchedule(
        id: _remindBase + i,
        // Giờ theo múi giờ máy: lặp hằng ngày đúng giờ địa phương (DateTimeComponents.time).
        scheduledDate: firstReminderAt(loc, m, now),
        matchDateTimeComponents: DateTimeComponents.time,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: '⏰ Sắp tới giờ vàng ${hhmm(m)}',
        body: 'Còn $remindLead phút nữa là giờ khách lướt Facebook đông. Mở app để đăng hoặc hẹn bài.',
        payload: '{"type":"postReminder"}',
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails('postRemind', 'Nhắc lên bài', channelDescription: 'Nhắc đăng bài trước giờ vàng'),
        ),
      );
    }
    return true;
  } catch (e) {
    debugPrint('goldtime: không hẹn được nhắc lên bài: $e');
    return false;
  }
}

const _promoBase = 7200, _promoMax = 12; // mã thông báo dịp khuyến mãi: 7200 + thứ tự dịp

/// Nhắc dịp khuyến mãi (bật sẵn): 9 giờ sáng ngày đầu gợi ý của mỗi dịp sắp tới. Gọi khi mở app và khi bật / tắt.
Future<bool> syncPromoReminders() {
  final run = _remindChain.then((_) => _syncPromoNow());
  _remindChain = run.then((_) {}, onError: (_) {});
  return run;
}

Future<bool> _syncPromoNow() async {
  final plugin = FlutterLocalNotificationsPlugin();
  try {
    await initNotify();
    for (var i = 0; i < _promoMax; i++) {
      await plugin.cancel(id: _promoBase + i);
    }
    if (!((await SharedPreferences.getInstance()).getBool('promoRemind') ?? true)) return true;
    final loc = await deviceLocation(), now = tz.TZDateTime.now(loc);
    final next = [for (final d in promoDays(now)) (d.name, d.end, tz.TZDateTime(loc, d.start.year, d.start.month, d.start.day, 9))].where((d) => d.$3.isAfter(now));
    for (final (i, (name, end, at)) in next.take(_promoMax).indexed) {
      await plugin.zonedSchedule(
        id: _promoBase + i,
        scheduledDate: at,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: '🎁 Sắp tới dịp: $name',
        body: 'Bấm để tạo bài khuyến mãi, app điền sẵn dịp và thời hạn đến hết ngày ${end.day}/${end.month}.',
        payload: '{"type":"promo"}',
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails('promo', 'Nhắc dịp khuyến mãi', channelDescription: 'Nhắc tạo bài khuyến mãi khi tới dịp'),
        ),
      );
    }
    return true;
  } catch (e) {
    debugPrint('goldtime: không hẹn được nhắc dịp khuyến mãi: $e');
    return false;
  }
}

/// Cài đặt giờ vàng + nhắc lên bài.
class GoldenHoursScreen extends StatefulWidget {
  const GoldenHoursScreen({super.key});
  @override
  State<GoldenHoursScreen> createState() => _GoldenHoursScreenState();
}

class _GoldenHoursScreenState extends State<GoldenHoursScreen> {
  GoldenHours? g;
  bool promoOn = true;

  @override
  void initState() {
    super.initState();
    GoldenHours.load().then((v) => mounted ? setState(() => g = v) : null);
    SharedPreferences.getInstance().then((p) => mounted ? setState(() => promoOn = p.getBool('promoRemind') ?? true) : null);
  }

  Future<void> save() async {
    setState(() {});
    final ok = await g!.save();
    if (!ok && g!.remind && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Máy chưa cho hẹn thông báo nhắc lên bài. Đã lưu giờ vàng, lần mở app sau sẽ thử lại.')));
    }
  }

  Future<int?> pickTime(int initial) async {
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: initial ~/ 60, minute: initial % 60),
      helpText: 'Giờ vàng',
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    return t == null ? null : t.hour * 60 + t.minute;
  }

  Future<void> setRemind(bool v) async {
    if (v) {
      final ok = await FlutterLocalNotificationsPlugin()
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission()
          .catchError((_) => false);
      if (ok == false && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Bật quyền thông báo cho app để nhận nhắc lên bài.')));
        return;
      }
    }
    g!.remind = v;
    await save();
    if (mounted && v) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Sẽ nhắc trước mỗi giờ vàng $remindLead phút, mỗi ngày.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = g;
    return Scaffold(
      appBar: AppBar(title: const Text('Giờ vàng & nhắc lên bài')),
      body: v == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(
                    'Giờ vàng là giờ khách lướt Facebook đông. App điền sẵn các giờ này khi hẹn bài và khi tạo nhiều bài một lần. '
                    'Bạn sửa, thêm hoặc xoá tuỳ Page của mình.',
                    style: TextStyle(color: Bs.text2, fontSize: 13),
                  ),
                ),
                const SectionHeader('Giờ vàng'),
                BsGroup(
                  children: [
                    for (final m in v.minutes)
                      ListTile(
                        leading: const Icon(Icons.schedule, color: Bs.amberDark),
                        title: Text(hhmm(m), style: const TextStyle(fontWeight: FontWeight.w600)),
                        onTap: () async {
                          final n = await pickTime(m);
                          if (n == null) return;
                          v.minutes = normalizeHours([...v.minutes.where((x) => x != m), n]);
                          await save();
                        },
                        trailing: IconButton(
                          tooltip: 'Xoá',
                          onPressed: v.minutes.length <= 1
                              ? null
                              : () {
                                  v.minutes = v.minutes.where((x) => x != m).toList();
                                  save();
                                },
                          icon: const Icon(Icons.close),
                        ),
                      ),
                    ListTile(
                      leading: const Icon(Icons.add, color: Bs.blue),
                      title: const Text('Thêm giờ', style: TextStyle(color: Bs.blue)),
                      onTap: () async {
                        final n = await pickTime(20 * 60);
                        if (n == null) return;
                        v.minutes = normalizeHours([...v.minutes, n]);
                        await save();
                      },
                    ),
                  ],
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () {
                      v.minutes = [...defaultGoldenHours];
                      save();
                    },
                    child: Text('Khôi phục giờ vàng gợi ý (${defaultGoldenHours.map(hhmm).join(', ')})'),
                  ),
                ),
                const SectionHeader('Nhắc lên bài'),
                BsGroup(
                  children: [
                    SwitchListTile(
                      value: v.remind,
                      onChanged: setRemind,
                      title: const Text('Thông báo nhắc tôi lên bài'),
                      subtitle: Text('Mỗi ngày, trước mỗi giờ vàng $remindLead phút. Bấm thông báo để mở màn Đăng bài.'),
                    ),
                    SwitchListTile(
                      value: promoOn,
                      onChanged: (on) async {
                        setState(() => promoOn = on);
                        await (await SharedPreferences.getInstance()).setBool('promoRemind', on);
                        final ok = await syncPromoReminders();
                        if (!ok && on && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Máy chưa cho hẹn thông báo. Lần mở app sau sẽ thử lại.')));
                        }
                      },
                      title: const Text('Nhắc dịp khuyến mãi'),
                      subtitle: const Text('9 giờ sáng, trước lễ, ngày sale và cuối tháng 3 ngày, trước Tết 14 ngày.'),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}
