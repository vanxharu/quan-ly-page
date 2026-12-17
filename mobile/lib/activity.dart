import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'pageapi.dart' show agoLabel, cleanErr;
import 'theme.dart';

/// Một dòng nhật ký: lúc nào, loại thao tác, Page nào, nội dung.
class ActivityEntry {
  final DateTime at;
  final String kind, page, text;
  const ActivityEntry(this.at, this.kind, this.page, this.text);

  Map<String, dynamic> toJson() => {'at': at.millisecondsSinceEpoch, 'k': kind, 'p': page, 't': text};

  /// null nếu dòng hỏng.
  static ActivityEntry? fromJson(dynamic j) {
    if (j is! Map) return null;
    final at = j['at'];
    // Mốc giờ ngoài phạm vi DateTime (±8.64e15 ms) hoặc NaN: bỏ riêng dòng này, không làm mất cả nhật ký.
    if (at is! num || at.isNaN || at.abs() > 8.64e15) return null;
    return ActivityEntry(DateTime.fromMillisecondsSinceEpoch(at.toInt()), '${j['k'] ?? ''}', '${j['p'] ?? ''}', '${j['t'] ?? ''}');
  }
}

/// Cắt chuỗi tối đa [max] đơn vị UTF-16, không cắt đôi cặp surrogate (emoji).
String cutText(String s, int max) {
  if (s.length <= max) return s;
  var n = max;
  final c = s.codeUnitAt(n - 1);
  if (c >= 0xD800 && c <= 0xDBFF) n--;
  return '${s.substring(0, n)}…';
}

/// Câu ghi nhật ký cho một bài: đầu nội dung (tối đa [max] ký tự), số ảnh, giờ hẹn.
String activityPostText(String text, int images, DateTime? at, {int max = 80}) {
  final t = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  String two(int n) => n.toString().padLeft(2, '0');
  return [
    if (t.isNotEmpty) cutText(t, max),
    if (images > 0) '$images ảnh',
    if (at != null) 'hẹn ${two(at.hour)}:${two(at.minute)} ${two(at.day)}/${two(at.month)}/${at.year}',
  ].join(' · ');
}

/// Nhật ký hoạt động lưu trên máy (SharedPreferences), mới nhất trước, tối đa [max] dòng.
abstract final class ActivityLog {
  static const prefsKey = 'activity_log_v1';
  static const max = 500;

  /// Tên hiện cho từng loại thao tác.
  static const kinds = {
    'reply': 'Trả lời bình luận',
    'like': 'Thích bình luận',
    'hide': 'Ẩn / hiện bình luận',
    'private': 'Nhắn riêng',
    'delete': 'Xoá bình luận',
    'post': 'Đăng bài',
    'schedule': 'Hẹn giờ đăng',
    'post_edit': 'Sửa bài',
    'post_delete': 'Xoá / huỷ bài',
    'post_time': 'Đổi giờ đăng',
    'post_now': 'Đăng ngay bài hẹn',
  };
  static String kindLabel(String k) => kinds[k] ?? k;

  /// Đọc danh sách từ chuỗi đã lưu; dữ liệu hỏng thì bỏ dòng hỏng (hỏng cả thì trả rỗng).
  static List<ActivityEntry> decode(String? s) {
    if (s == null || s.isEmpty) return [];
    try {
      final j = jsonDecode(s);
      if (j is! List) return [];
      return [for (final e in j) ?ActivityEntry.fromJson(e)];
    } catch (_) {
      return [];
    }
  }

  static String encode(List<ActivityEntry> l) => jsonEncode([for (final e in l) e.toJson()]);

  /// Thêm dòng mới lên đầu, cắt còn [max] dòng.
  static List<ActivityEntry> prepend(List<ActivityEntry> l, ActivityEntry e) => [e, ...l.take(max - 1)];

  /// Lọc theo loại và/hoặc tên Page (null = tất cả).
  static List<ActivityEntry> filter(List<ActivityEntry> l, {String? kind, String? page}) =>
      l.where((e) => (kind == null || e.kind == kind) && (page == null || e.page == page)).toList();

  static Future<void> _chain = Future.value();

  /// Ghi một thao tác. Các lần ghi xếp hàng nối tiếp nhau để không ghi đè lẫn nhau. Lỗi ghi bị bỏ qua.
  static Future<void> add(String kind, String pageName, String text, {DateTime? at}) => _chain = _chain.then((_) async {
    try {
      final p = await SharedPreferences.getInstance();
      final l = prepend(decode(p.getString(prefsKey)), ActivityEntry(at ?? DateTime.now(), kind, pageName, text));
      await p.setString(prefsKey, encode(l));
    } catch (_) {}
  });

  static Future<List<ActivityEntry>> load() async {
    await _chain;
    return decode((await SharedPreferences.getInstance()).getString(prefsKey));
  }

  /// Xoá nhật ký. Lỗi trả về cho người gọi nhưng không làm hỏng hàng đợi (các lần ghi sau vẫn chạy).
  static Future<void> clear() {
    final op = _chain.then((_) async {
      await (await SharedPreferences.getInstance()).remove(prefsKey);
    });
    _chain = op.catchError((_) {});
    return op;
  }
}

/// Màn xem nhật ký: lọc theo loại / Page, xoá nhật ký.
class ActivityScreen extends StatefulWidget {
  const ActivityScreen({super.key});
  @override
  State<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends State<ActivityScreen> {
  List<ActivityEntry> all = [];
  bool loading = true;
  String? kind, page;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    var l = all;
    try {
      l = await ActivityLog.load();
    } catch (_) {
      // đọc lỗi: giữ danh sách đang có, không kẹt vòng quay
    }
    if (mounted) {
      setState(() {
        all = l;
        loading = false;
      });
    }
  }

  Future<void> clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xoá nhật ký?'),
        content: Text('Xoá toàn bộ ${all.length} dòng nhật ký trên máy này. Không khôi phục được.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Huỷ')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: Bs.red),
            child: const Text('Xoá'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ActivityLog.clear();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Không xoá được nhật ký: ${cleanErr(e)}')));
    }
    if (mounted) setState(() => kind = page = null); // bộ lọc cũ không còn chip để bỏ
    await load();
  }

  Widget _chip(String label, bool on, VoidCallback tap) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: ChoiceChip(label: Text(label), selected: on, onSelected: (_) => tap()),
  );

  IconData _icon(String k) => switch (k) {
    'reply' => Icons.reply,
    'like' => Icons.thumb_up_outlined,
    'hide' => Icons.visibility_off_outlined,
    'private' => Icons.send_outlined,
    'delete' || 'post_delete' => Icons.delete_outline,
    'post' || 'post_now' => Icons.send_rounded,
    'schedule' || 'post_time' => Icons.schedule,
    'post_edit' => Icons.edit_outlined,
    _ => Icons.history,
  };

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final pages = {for (final e in all) e.page}.where((p) => p.isNotEmpty).toList()..sort();
    final kinds = {for (final e in all) e.kind}.toList()..sort();
    final shown = ActivityLog.filter(all, kind: kind, page: page);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Nhật ký hoạt động'),
        bottom: loadingBar(loading),
        actions: [if (all.isNotEmpty) IconButton(tooltip: 'Xoá nhật ký', icon: const Icon(Icons.delete_sweep_outlined), onPressed: clear)],
      ),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            if (kinds.length > 1)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                child: Row(
                  children: [
                    _chip('Mọi thao tác', kind == null, () => setState(() => kind = null)),
                    for (final k in kinds) _chip(ActivityLog.kindLabel(k), kind == k, () => setState(() => kind = k)),
                  ],
                ),
              ),
            if (pages.length > 1)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                child: Row(
                  children: [
                    _chip('Mọi Page', page == null, () => setState(() => page = null)),
                    for (final p in pages) _chip(p, page == p, () => setState(() => page = p)),
                  ],
                ),
              ),
            if (!loading && shown.isEmpty)
              EmptyState(icon: Icons.history, text: all.isEmpty ? 'Chưa có hoạt động nào được ghi.' : 'Không có hoạt động khớp bộ lọc.'),
            if (shown.isNotEmpty)
              BsGroup(
                margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                children: [
                  for (final e in shown)
                    ListTile(
                      leading: BsIcon(_icon(e.kind), color: e.kind == 'delete' || e.kind == 'post_delete' ? Bs.red : Bs.blue),
                      title: Text(e.text, maxLines: 3, overflow: TextOverflow.ellipsis),
                      subtitle: Text('${ActivityLog.kindLabel(e.kind)} · ${e.page} · ${agoLabel(e.at, now)}'),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
