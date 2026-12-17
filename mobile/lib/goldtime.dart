// Giờ vàng đăng bài (điền sẵn, sửa được) và thông báo nhắc lên bài hằng ngày.
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import 'notify.dart';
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

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList('goldenHours', [for (final m in minutes) '$m']);
    await p.setBool('postRemind', remind);
    await syncPostReminders(this);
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

/// Lên lịch lại thông báo nhắc hằng ngày (trước mỗi giờ vàng [remindLead] phút). Tắt nhắc thì xoá hết.
Future<void> syncPostReminders(GoldenHours g) async {
  final plugin = FlutterLocalNotificationsPlugin();
  try {
    await initNotify();
    for (var i = 0; i < _remindMax; i++) {
      await plugin.cancel(id: _remindBase + i);
    }
    if (!g.remind) return;
    final now = DateTime.now();
    for (final (i, m) in g.minutes.take(_remindMax).indexed) {
      var at = DateTime(now.year, now.month, now.day, m ~/ 60, m % 60).subtract(const Duration(minutes: remindLead));
      if (!at.isAfter(now)) at = at.add(const Duration(days: 1));
      await plugin.zonedSchedule(
        id: _remindBase + i,
        // Giờ UTC tương ứng: lặp hằng ngày đúng giờ máy (Việt Nam không đổi giờ mùa hè).
        scheduledDate: tz.TZDateTime.from(at, tz.UTC),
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
  } catch (_) {
    // Máy không cho hẹn thông báo: giữ cài đặt, lần mở sau thử lại.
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

  @override
  void initState() {
    super.initState();
    GoldenHours.load().then((v) => mounted ? setState(() => g = v) : null);
  }

  Future<void> save() async {
    setState(() {});
    await g!.save();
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
                  ],
                ),
              ],
            ),
    );
  }
}
