import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'activity.dart';
import 'api.dart';
import 'bscal.dart';
import 'bulkpost.dart';
import 'goldtime.dart';
import 'main.dart';
import 'post.dart' show PostScreen;
import 'msgbutton.dart';
import 'theme.dart';

const _weekdays = ['T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'CN'];

String _two(int n) => n.toString().padLeft(2, '0');

/// "T5 18/12 09:30" (thêm năm khi khác năm nay).
String fmtWhen(DateTime t, [DateTime? now]) {
  final n = now ?? DateTime.now();
  return '${_weekdays[t.weekday - 1]} ${t.day}/${t.month}${t.year == n.year ? '' : '/${t.year}'} ${_two(t.hour)}:${_two(t.minute)}';
}

/// Còn bao lâu tới giờ hẹn: "còn 25 phút", "còn 3 giờ", "còn 2 ngày", hoặc "quá giờ".
String untilLabel(DateTime t, [DateTime? now]) {
  final d = t.difference(now ?? DateTime.now());
  if (d.isNegative) return 'quá giờ';
  if (d.inMinutes < 60) return 'còn ${d.inMinutes} phút';
  if (d.inHours < 24) return 'còn ${d.inHours} giờ';
  return 'còn ${d.inDays} ngày';
}

/// Bỏ bài trùng mã (cùng một bài đọc về 2 lần), giữ thứ tự.
List<PagePost> uniquePosts(Iterable<PagePost> l) {
  final seen = <String>{};
  return [
    for (final p in l)
      if (seen.add('${p.page.id}|${p.id}')) p,
  ];
}

/// Mã các bài có vẻ bị đăng 2 lần: khác mã bài nhưng cùng Page, cùng nội dung, cách nhau không quá 10 phút.
Set<String> likelyDuplicates(List<PagePost> l) {
  final out = <String>{};
  for (var i = 0; i < l.length; i++) {
    for (var j = i + 1; j < l.length; j++) {
      final a = l[i], b = l[j];
      if (a.id != b.id &&
          a.page.id == b.page.id &&
          a.message.trim().isNotEmpty &&
          a.message.trim() == b.message.trim() &&
          a.at.difference(b.at).inMinutes.abs() <= 10) {
        out.addAll([a.id, b.id]);
      }
    }
  }
  return out;
}

/// Tên Page để hiện: Page trùng tên thêm đuôi mã Page để phân biệt.
String pageLabel(FbPage p, List<FbPage> all) {
  final same = all.where((x) => x.name == p.name).map((x) => x.id).toSet();
  return same.length > 1 ? '${p.name} · …${p.id.substring(p.id.length > 5 ? p.id.length - 5 : 0)}' : p.name;
}

/// Lịch nội dung Business Suite của một Page (chỗ thấy cả bài hẹn đặt trong Business Suite, app không đọc được).
String businessSuiteCalendar(String pageId) => 'https://business.facebook.com/latest/content_calendar?asset_id=${Uri.encodeComponent(pageId)}';

/// Đếm bài hẹn theo Page và theo nơi giữ lịch: trên lịch Facebook (Business Suite thấy) / máy chủ bot giữ (bài có nút nhắn tin).
/// Có đủ mọi Page; Page chưa có bài hẹn lên đầu để dễ thấy Page nào thiếu bài.
/// [bs]: số bài hẹn đọc được từ lịch Business Suite theo Page (bài API không trả về).
List<({FbPage page, int facebook, int server, int bs})> scheduleBreakdown(List<PagePost> l, List<FbPage> pages, {Map<String, int> bs = const {}}) {
  final rows = [
    for (final pg in pages)
      (
        page: pg,
        facebook: l.where((p) => p.page.id == pg.id && !p.viaServer).length,
        server: l.where((p) => p.page.id == pg.id && p.viaServer).length,
        bs: bs[pg.id] ?? 0,
      ),
  ];
  bool empty(({FbPage page, int facebook, int server, int bs}) r) => r.facebook + r.server == 0 && r.bs == 0;
  return [...rows.where(empty), ...rows.where((r) => !empty(r))];
}

/// Số gọn: 1234 → 1,2K; 2500000 → 2,5Tr.
String compactCount(int n) {
  String f(double v) => (v >= 100 ? v.toStringAsFixed(0) : v.toStringAsFixed(1).replaceAll(RegExp(r'\.0$'), '')).replaceAll('.', ',');
  if (n >= 1000000) return '${f(n / 1000000)}Tr';
  if (n >= 1000) return '${f(n / 1000)}K';
  return '$n';
}

/// Đuôi mã bài (6 số cuối) để phân biệt 2 bài giống nhau.
String shortPostId(String id) {
  final tail = id.split('_').last;
  return tail.length > 6 ? tail.substring(tail.length - 6) : tail;
}

/// Chọn giờ đăng: giờ vàng sắp tới (điền sẵn, bấm là chọn) hoặc "Giờ khác…" chọn ngày + giờ tuỳ ý. Huỷ → null.
Future<DateTime?> pickPostTime(BuildContext context, DateTime? initial) async {
  final g = await GoldenHours.load();
  if (!context.mounted) return null;
  final slots = nextGoldenSlots(g.minutes, 8);
  final pick = await showModalBottomSheet<Object>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Chọn giờ đăng', style: Theme.of(c).textTheme.titleMedium),
            const SizedBox(height: 4),
            const Text('Giờ vàng sắp tới (khách lướt Facebook đông):', style: TextStyle(color: Bs.text2, fontSize: 13)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final t in slots)
                  ChoiceChip(
                    avatar: const Icon(Icons.local_fire_department_outlined, size: 18, color: Bs.amberDark),
                    label: Text(slotLabel(t)),
                    selected: initial != null && initial.isAtSameMomentAs(t),
                    onSelected: (_) => Navigator.pop(c, t),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(onPressed: () => Navigator.pop(c, 'custom'), icon: const Icon(Icons.edit_calendar_outlined), label: const Text('Giờ khác…')),
            TextButton.icon(onPressed: () => Navigator.pop(c, 'edit'), icon: const Icon(Icons.tune), label: const Text('Sửa giờ vàng & nhắc lên bài')),
          ],
        ),
      ),
    ),
  );
  if (pick is DateTime || pick == null || !context.mounted) return pick as DateTime?;
  if (pick == 'edit') {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const GoldenHoursScreen()));
    return context.mounted ? pickPostTime(context, initial) : null;
  }
  return pickCustomTime(context, initial);
}

/// Chọn ngày rồi giờ đăng tuỳ ý. Mặc định 1 giờ tới (làm tròn 5 phút). Huỷ giữa chừng → null.
Future<DateTime?> pickCustomTime(BuildContext context, DateTime? initial) async {
  final now = DateTime.now();
  var start = initial ?? now.add(const Duration(hours: 1));
  start = DateTime(start.year, start.month, start.day, start.hour, start.minute - start.minute % 5);
  final day = await showDatePicker(
    context: context,
    initialDate: start,
    firstDate: DateTime(now.year, now.month, now.day),
    lastDate: now.add(const Duration(days: 75)),
    helpText: 'Ngày đăng',
  );
  if (day == null || !context.mounted) return null;
  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(start),
    helpText: 'Giờ đăng',
    builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!),
  );
  if (time == null) return null;
  final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
  final err = scheduleTimeError(at);
  if (err != null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    return null;
  }
  return at;
}

/// Thêm › Bài viết: bài đã đăng và bài đã lên lịch của mọi Page. Sửa chữ, xoá, đăng ngay, đổi giờ, huỷ hẹn.
class PostsScreen extends StatefulWidget {
  const PostsScreen({super.key, this.scheduled = false, this.asTab = false});
  final bool scheduled; // mở sẵn thẻ Đã lên lịch
  /// Thẻ "Đăng bài" ở thanh dưới: gom Đăng bài, Tạo nhiều bài, Giờ vàng vào nút Tạo bài; chỉ tải khi mở thẻ lần đầu.
  final bool asTab;
  @override
  State<PostsScreen> createState() => PostsScreenState();
}

/// Home gọi opened() khi chọn thẻ Đăng bài (IndexedStack giữ màn từ lúc mở app).
final postsKey = GlobalKey<PostsScreenState>();

class PostsScreenState extends State<PostsScreen> with SingleTickerProviderStateMixin {
  late final tabs = TabController(length: 2, vsync: this, initialIndex: widget.scheduled ? 1 : 0);
  List<PagePost> published = [], scheduled = [];
  final errors = <String>[];
  Map<String, ({DateTime readAt, List<BsPost> posts})> bsCache = {}; // lịch đọc từ Business Suite
  final working = <String>{}; // bài đang xử lý (nút quay vòng)
  final expanded = <String>{};
  bool loading = false, loaded = false;
  int limit = 25; // số bài đã đăng mỗi Page, Tải thêm thì tăng
  String? pageFilter;
  Set<String> dupes = {};
  bool compact = false; // kiểu xem gọn (như Business Suite) thay cho thẻ lớn
  Set<String>? picked; // đang chọn nhiều bài để xoá hàng loạt (null = không chọn)
  int deleting = -1; // đang xoá hàng loạt: số bài đã xử lý
  int deleteTotal = 0; // đang xoá hàng loạt: tổng số bài

  Future<void> setCompact(bool v) async {
    setState(() => compact = v);
    (await SharedPreferences.getInstance()).setBool('postsCompact', v);
  }

  /// Mỗi Page một lần (danh sách Page có thể lặp khi Facebook trả trùng giữa các trang kết quả).
  List<FbPage> get pages {
    final seen = <String>{};
    return [
      for (final p in session.pages)
        if (seen.add(p.id)) p,
    ];
  }

  @override
  void initState() {
    super.initState();
    // Đổi giữa Đã đăng / Đã lên lịch thì bỏ chọn (mỗi lần xoá hàng loạt chỉ trong một thẻ).
    tabs.addListener(() {
      if (picked != null && deleting < 0 && tabs.index != pickedTab) setState(() => picked = null);
    });
    SharedPreferences.getInstance().then((p) => mounted ? setState(() => compact = p.getBool('postsCompact') ?? false) : null);
    if (!widget.asTab) refresh();
  }

  DateTime? loadedAt;

  /// Mở thẻ Đăng bài: lần đầu thì tải; quay lại thì giữ nguyên danh sách, chỉ tải lại ngầm khi đã quá 5 phút
  /// (trước đây lần nào chuyển thẻ cũng tải lại toàn bộ, gây giật).
  void opened() {
    if (!loaded || loadedAt == null || DateTime.now().difference(loadedAt!) > const Duration(minutes: 5)) refresh();
  }

  /// Mở một màn đăng bài, quay về thì tải lại danh sách (bài vừa đăng / hẹn hiện ngay).
  Future<void> openThen(Widget screen, {bool toScheduled = false}) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    if (!mounted) return;
    if (toScheduled) tabs.animateTo(1);
    refresh();
  }

  Future<void> createMenu() async {
    final pick = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const BsIcon(Icons.post_add_outlined, color: Bs.blue),
              title: const Text('Đăng bài'),
              subtitle: const Text('Một bài cho một hoặc nhiều Page, đăng ngay hoặc hẹn giờ'),
              onTap: () => Navigator.pop(c, 0),
            ),
            ListTile(
              leading: const BsIcon(Icons.library_add_outlined, color: Bs.blue),
              title: const Text('Tạo nhiều bài'),
              subtitle: const Text('Nhiều bài cho nhiều Page bằng ChatGPT, tự xếp vào giờ vàng'),
              onTap: () => Navigator.pop(c, 1),
            ),
            ListTile(
              leading: const BsIcon(Icons.alarm, color: Bs.amber),
              title: const Text('Giờ vàng & nhắc lên bài'),
              subtitle: const Text('Sửa giờ vàng, thông báo nhắc trước giờ đăng'),
              onTap: () => Navigator.pop(c, 2),
            ),
          ],
        ),
      ),
    );
    if (!mounted || pick == null) return;
    switch (pick) {
      case 0:
        await openThen(const PostScreen());
      case 1:
        await openThen(const BulkPostScreen(), toScheduled: true);
      default:
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const GoldenHoursScreen()));
    }
  }

  @override
  void dispose() {
    tabs.dispose();
    super.dispose();
  }

  bool _again = false; // có yêu cầu tải lại lúc đang tải (vd đổi Page ở Cài đặt): tải xong thì tải lại một lần

  Future<void> refresh() async {
    if (loading) {
      _again = true;
      return;
    }
    if (session.pages.isEmpty) return;
    setState(() => loading = true);
    final errs = <String>[], pub = <PagePost>[], sch = <PagePost>[];
    await Future.wait([
      for (final p in pages) ...[
        loadPagePosts(p, limit: limit).then(pub.addAll).catchError((e) => errs.add('${p.name}: ${friendlyError(e)}')),
        loadPagePosts(p, scheduled: true, limit: 100).then(sch.addAll).catchError((e) => errs.add('${p.name} (lên lịch): ${friendlyError(e)}')),
      ],
      // Bài có nút Gửi tin nhắn do máy chủ bot đăng đúng giờ (Facebook không liệt kê ở trên).
      loadServerScheduled(session.token ?? '', pages).then(sch.addAll).catchError((e) => errs.add('Bài có nút nhắn tin (máy chủ bot): ${friendlyError(e)}')),
    ]);
    final bsc = await BsCache.load();
    pub.sort((a, b) => b.at.compareTo(a.at));
    sch.sort((a, b) => a.at.compareTo(b.at));
    if (!mounted) {
      loading = false;
      return;
    }
    setState(() {
      published = uniquePosts(pub);
      scheduled = uniquePosts(sch);
      bsCache = bsc;
      dupes = likelyDuplicates([...published, ...scheduled]);
      errors
        ..clear()
        ..addAll(errs);
      loading = false;
      loaded = true;
      loadedAt = DateTime.now();
    });
    if (_again) {
      _again = false;
      refresh();
    }
  }

  void toast(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  /// Chạy một thao tác trên bài, báo kết quả rồi tải lại danh sách.
  /// [log]: loại thao tác ghi vào nhật ký hoạt động khi thành công (null = không ghi).
  Future<void> act(PagePost p, Future<void> Function() f, String done, {bool reload = true, String? log, String? logText}) async {
    setState(() => working.add(p.id));
    try {
      await f();
      if (log != null) unawaited(ActivityLog.add(log, p.page.name, logText ?? '$done ${activityPostText(p.message, 0, null)}'.trim()));
      if (mounted) toast(done);
      if (reload) await refresh();
    } catch (e) {
      if (mounted) toast('Lỗi: ${postsError(e)}');
    } finally {
      if (mounted) setState(() => working.remove(p.id));
    }
  }

  Future<bool> confirm(String title, String body, String ok, {bool danger = false}) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Thôi')),
            FilledButton(
              style: danger ? FilledButton.styleFrom(backgroundColor: Bs.red) : null,
              onPressed: () => Navigator.pop(c, true),
              child: Text(ok),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> edit(PagePost p) async {
    final box = TextEditingController(text: p.message);
    final t = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.of(ctx).viewInsets.bottom + 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Sửa nội dung · ${p.page.name}', style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 8),
            TextField(
              controller: box,
              autofocus: true,
              minLines: 4,
              maxLines: 12,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(border: OutlineInputBorder()),
            ),
            const SizedBox(height: 8),
            FilledButton(onPressed: () => Navigator.pop(ctx, box.text.trim()), child: const Text('Lưu')),
          ],
        ),
      ),
    );
    box.dispose();
    if (t == null || t == p.message.trim()) return;
    await act(
      p,
      () async {
        await editPostText(p, t);
        p.message = t;
      },
      'Đã sửa nội dung bài.',
      reload: false,
      log: 'post_edit',
      logText: 'Đã sửa nội dung bài: ${activityPostText(t, 0, null)}',
    );
  }

  Future<void> remove(PagePost p) async {
    final ok = await confirm(
      p.scheduled ? 'Huỷ bài đã lên lịch?' : 'Xoá bài trên Facebook?',
      p.scheduled
          ? 'Bài hẹn ${fmtWhen(p.at)} trên ${p.page.name} sẽ bị xoá và không được đăng. Không khôi phục được.'
          : 'Bài sẽ bị xoá khỏi ${p.page.name} cùng bình luận và lượt thích. Không khôi phục được.',
      p.scheduled ? 'Huỷ hẹn' : 'Xoá bài',
      danger: true,
    );
    if (!ok || !mounted) return;
    await act(
      p,
      () async {
        await deleteOrCancelPost(session.token ?? '', p);
      },
      p.scheduled ? 'Đã huỷ bài hẹn.' : 'Đã xoá bài.',
      log: 'post_delete',
    );
  }

  Future<void> publishNow(PagePost p) async {
    if (!await confirm('Đăng bài này ngay?', 'Bài sẽ lên ${p.page.name} bây giờ thay vì ${fmtWhen(p.at)}.', 'Đăng ngay') || !mounted) return;
    await act(
      p,
      () async {
        await publishScheduledNow(p);
        // Bài đã lên Facebook: bỏ lịch trên máy chủ lỗi thì không báo "Lỗi" (bấm lại sẽ đăng lần 2 → Facebook báo lỗi);
        // tới giờ máy chủ chỉ đặt lại is_published cho bài đã đăng, không ra bài mới.
        if (p.viaServer) await serverCancel(session.token ?? '', p).catchError((Object e) => debugPrint('posts: bỏ lịch máy chủ lỗi: $e'));
      },
      'Đã đăng bài lên ${p.page.name}.',
      log: 'post_now',
    );
  }

  Future<void> changeTime(PagePost p) async {
    final at = await pickPostTime(context, p.at.isAfter(DateTime.now()) ? p.at : null);
    if (at == null || !mounted) return;
    await act(p, () => p.viaServer ? serverReschedule(session.token ?? '', p, at) : reschedulePost(p, at), 'Đã đổi giờ đăng: ${fmtWhen(at)}', log: 'post_time');
  }

  void open(PagePost p) => launchUrl(
    Uri.parse(p.scheduled ? 'https://business.facebook.com/latest/posts/scheduled_posts?asset_id=${Uri.encodeComponent(p.page.id)}' : p.link),
    mode: LaunchMode.externalApplication,
  );

  int pickedTab = 0;
  List<PagePost> get current => visible(tabs.index == 1 ? scheduled : published);

  void startPicking([PagePost? p]) => setState(() {
    pickedTab = tabs.index;
    picked = {if (p != null) p.id};
  });

  void togglePick(PagePost p) => setState(() => picked!.contains(p.id) ? picked!.remove(p.id) : picked!.add(p.id));

  /// Xoá / huỷ hẹn hàng loạt các bài đã chọn (hỏi lại một lần, xoá lần lượt, báo bài lỗi).
  Future<void> removeMany() async {
    final l = current.where((p) => picked?.contains(p.id) ?? false).toList();
    if (l.isEmpty) return;
    final sched = l.every((p) => p.scheduled), n = l.length;
    final pagesN = l.map((p) => p.page.id).toSet().length;
    final ok = await confirm(
      sched ? 'Huỷ $n bài đã lên lịch?' : 'Xoá $n bài trên Facebook?',
      '${sched ? '$n bài hẹn sẽ bị xoá và không được đăng' : '$n bài sẽ bị xoá cùng bình luận và lượt thích'}'
      '${pagesN > 1 ? ' (trên $pagesN Page)' : ' trên ${l.first.page.name}'}. Không khôi phục được.',
      sched ? 'Huỷ $n bài' : 'Xoá $n bài',
      danger: true,
    );
    if (!ok || !mounted) return;
    setState(() {
      deleting = 0;
      deleteTotal = n;
      working.addAll(l.map((p) => p.id));
    });
    final fails = <String>[];
    for (final p in l) {
      try {
        await deleteOrCancelPost(session.token ?? '', p);
        unawaited(ActivityLog.add('post_delete', p.page.name, '${sched ? 'Đã huỷ bài hẹn' : 'Đã xoá bài'} ${activityPostText(p.message, 0, null)}'.trim()));
      } catch (e) {
        fails.add('${p.page.name}: ${postsError(e)}');
      }
      if (mounted) setState(() => deleting++);
    }
    if (!mounted) return;
    setState(() {
      deleting = -1;
      picked = null;
      working.removeAll(l.map((p) => p.id));
    });
    toast(fails.isEmpty ? (sched ? 'Đã huỷ $n bài hẹn.' : 'Đã xoá $n bài.') : 'Xong ${n - fails.length}/$n bài. Lỗi: ${fails.toSet().take(3).join('; ')}');
    await refresh();
  }

  /// Đang chọn nhiều: bấm vào bài để chọn/bỏ, ô tick góc phải. Không chọn: giữ lâu một bài để bắt đầu chọn.
  Widget selectable(PagePost p, Widget child, {double right = 8}) {
    if (picked == null) return GestureDetector(onLongPress: () => startPicking(p), child: child);
    final on = picked!.contains(p.id);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: deleting >= 0 ? null : () => togglePick(p),
      child: Stack(
        children: [
          AbsorbPointer(child: child),
          Positioned(
            top: 8,
            right: right,
            child: Icon(on ? Icons.check_circle : Icons.radio_button_unchecked, color: on ? Bs.blue : Bs.text3, size: 26),
          ),
        ],
      ),
    );
  }

  // Chỉ Page đang quản lý: Page vừa bỏ chọn ở Cài đặt không còn hiện, kể cả khi danh sách chưa tải lại xong.
  List<PagePost> visible(List<PagePost> l) {
    final ids = {for (final p in session.pages) p.id};
    // Page đang lọc vừa bỏ ở Cài đặt (còn 1 Page thì hàng chip ẩn): bỏ lọc, không kẹt danh sách trống.
    if (pageFilter != null && !ids.contains(pageFilter)) pageFilter = null;
    return l.where((p) => ids.contains(p.page.id) && (pageFilter == null || p.page.id == pageFilter)).toList();
  }

  Widget menu(PagePost p) => PopupMenuButton<String>(
    onSelected: (v) => switch (v) {
      'edit' => edit(p),
      'time' => changeTime(p),
      'now' => publishNow(p),
      'copy' => Clipboard.setData(ClipboardData(text: p.message)).then((_) => toast('Đã chép nội dung bài.')),
      'open' => open(p),
      'pick' => startPicking(p),
      _ => remove(p),
    },
    itemBuilder: (_) => [
      if (p.scheduled) const PopupMenuItem(value: 'now', child: Text('Đăng ngay')),
      if (p.scheduled) const PopupMenuItem(value: 'time', child: Text('Đổi giờ đăng')),
      const PopupMenuItem(value: 'edit', child: Text('Sửa nội dung')),
      const PopupMenuItem(value: 'copy', child: Text('Chép nội dung')),
      PopupMenuItem(value: 'open', child: Text(p.scheduled ? 'Mở Business Suite' : 'Xem trên Facebook')),
      const PopupMenuItem(value: 'pick', child: Text('Chọn nhiều để xoá')),
      PopupMenuItem(
        value: 'delete',
        child: Text(p.scheduled ? 'Huỷ hẹn (xoá bài)' : 'Xoá bài', style: const TextStyle(color: Bs.red)),
      ),
    ],
  );

  /// Kiểu xem gọn như Business Suite › Nội dung: ảnh nhỏ, tiêu đề, Page, trạng thái + ngày, số liệu.
  Widget row(PagePost p) {
    final busy = working.contains(p.id), late = p.scheduled && p.at.isBefore(DateTime.now());
    final title = p.message.trim().isEmpty ? '(Bài chỉ có ảnh)' : p.message.trim().split('\n').first;
    const small = TextStyle(color: Bs.text2, fontSize: 12);
    Widget metric(IconData i, int n) => Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(i, size: 13, color: Bs.text2),
          Text(' ${compactCount(n)}', style: small),
        ],
      ),
    );
    return InkWell(
      onTap: () => open(p),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 0, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Container(
                width: 64,
                height: 64,
                color: Bs.field,
                alignment: Alignment.center,
                child: p.picture.isEmpty
                    ? const Text(
                        'Aa',
                        style: TextStyle(color: Bs.text3, fontWeight: FontWeight.w600),
                      )
                    : Image.network(
                        p.picture,
                        width: 64,
                        height: 64,
                        fit: BoxFit.cover,
                        // Giải mã ở cỡ gần cỡ hiện (rộng gấp đôi ô để ảnh ngang vẫn phủ kín, không mờ), không phải ảnh gốc vài nghìn px.
                        cacheWidth: (128 * MediaQuery.devicePixelRatioOf(context)).round(),
                        errorBuilder: (_, _, _) => const Icon(Icons.image_outlined, color: Bs.text3),
                      ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      avatar(p.page.picture, p.page.name, r: 8),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(pageLabel(p.page, pages), maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      p.scheduled
                          ? (late ? const BsTag('Quá giờ', color: Bs.amberDark, bg: Bs.amberSoft) : const BsTag('Đã lên lịch'))
                          : const BsTag('Đã đăng', color: Bs.greenDark, bg: Bs.greenSoft),
                      Text(fmtWhen(p.at), style: small),
                      if (p.scheduled && !late) Text(untilLabel(p.at), style: small),
                      if (dupes.contains(p.id)) const BsTag('Đăng trùng?', color: Bs.amberDark, bg: Bs.amberSoft),
                      if (p.viaServer) const BsTag('Nút nhắn tin', color: Bs.greenDark, bg: Bs.greenSoft),
                      if (p.serverError.isNotEmpty) BsTag('Máy chủ đăng lỗi: ${p.serverError}', color: Bs.red, bg: Bs.redSoft),
                    ],
                  ),
                  if (!p.scheduled) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        metric(Icons.thumb_up_alt_outlined, p.reactions),
                        metric(Icons.mode_comment_outlined, p.comments),
                        metric(Icons.share_outlined, p.shares),
                        if (p.views >= 0) metric(Icons.visibility_outlined, p.views),
                        if (p.reach >= 0) metric(Icons.people_outline, p.reach),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            busy
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : menu(p),
          ],
        ),
      ),
    );
  }

  Widget card(PagePost p) {
    final busy = working.contains(p.id), late = p.scheduled && p.at.isBefore(DateTime.now()), open_ = expanded.contains(p.id);
    final stat = TextStyle(color: Bs.text2, fontSize: 13);
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      elevation: 0,
      color: Bs.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 4, 6),
            child: Row(
              children: [
                avatar(p.page.picture, p.page.name, r: 16),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pageLabel(p.page, pages),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Row(
                        children: [
                          Icon(p.scheduled ? Icons.schedule : Icons.public, size: 13, color: Bs.text3),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              '${fmtWhen(p.at)} · ID ${shortPostId(p.id)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Bs.text3, fontSize: 12),
                            ),
                          ),
                          if (p.scheduled) ...[
                            const SizedBox(width: 6),
                            late ? const BsTag('Quá giờ, Facebook chưa đăng', color: Bs.amberDark, bg: Bs.amberSoft) : BsTag(untilLabel(p.at)),
                          ],
                          if (p.viaServer) ...[const SizedBox(width: 6), const BsTag('Nút nhắn tin', color: Bs.greenDark, bg: Bs.greenSoft)],
                          if (p.serverError.isNotEmpty) ...[const SizedBox(width: 6), const BsTag('Máy chủ đăng lỗi', color: Bs.red, bg: Bs.redSoft)],
                          if (dupes.contains(p.id)) ...[const SizedBox(width: 6), const BsTag('Đăng trùng?', color: Bs.amberDark, bg: Bs.amberSoft)],
                        ],
                      ),
                    ],
                  ),
                ),
                if (busy)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                else
                  menu(p),
              ],
            ),
          ),
          if (p.message.isNotEmpty)
            InkWell(
              onTap: () => setState(() => open_ ? expanded.remove(p.id) : expanded.add(p.id)),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Text(p.message, maxLines: open_ ? null : 4, overflow: open_ ? null : TextOverflow.ellipsis),
              ),
            ),
          if (p.picture.isNotEmpty)
            GestureDetector(
              onTap: p.scheduled ? null : () => open(p),
              child: Image.network(
                p.picture,
                height: 180,
                fit: BoxFit.cover,
                // Giải mã theo bề ngang màn hình, không phải ảnh gốc: cuộn danh sách bài mượt, đỡ tốn bộ nhớ.
                cacheWidth: (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context)).round(),
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          if (!p.scheduled)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: Row(
                children: [
                  const Icon(Icons.thumb_up_alt_outlined, size: 15, color: Bs.text2),
                  Text(' ${p.reactions}', style: stat),
                  const SizedBox(width: 14),
                  const Icon(Icons.mode_comment_outlined, size: 15, color: Bs.text2),
                  Text(' ${p.comments}', style: stat),
                  const SizedBox(width: 14),
                  const Icon(Icons.share_outlined, size: 15, color: Bs.text2),
                  Text(' ${p.shares}', style: stat),
                  if (p.views >= 0) ...[
                    const SizedBox(width: 14),
                    const Icon(Icons.visibility_outlined, size: 15, color: Bs.text2),
                    Text(' ${compactCount(p.views)} xem', style: stat),
                  ],
                  if (p.reach >= 0) ...[
                    const SizedBox(width: 14),
                    const Icon(Icons.people_outline, size: 15, color: Bs.text2),
                    Text(' ${compactCount(p.reach)} tiếp cận', style: stat),
                  ],
                  const Spacer(),
                  TextButton(onPressed: () => open(p), child: const Text('Xem bài')),
                ],
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
              child: Wrap(
                spacing: 6,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: busy ? null : () => publishNow(p),
                    icon: const Icon(Icons.send_rounded, size: 18),
                    label: const Text('Đăng ngay'),
                  ),
                  OutlinedButton.icon(
                    onPressed: busy ? null : () => changeTime(p),
                    icon: const Icon(Icons.edit_calendar_outlined, size: 18),
                    label: const Text('Đổi giờ'),
                  ),
                  TextButton(
                    onPressed: busy ? null : () => remove(p),
                    style: TextButton.styleFrom(foregroundColor: Bs.red),
                    child: const Text('Huỷ hẹn'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// Bảng đối chiếu với Business Suite: mỗi Page bao nhiêu bài trên lịch Facebook, bao nhiêu bài máy chủ bot giữ.
  Widget scheduleSummary(List<PagePost> shown) {
    final now = DateTime.now();
    // Bài Business Suite chưa có trong danh sách API (khác giờ hẹn) mới tính thêm.
    final bsCount = <String, int>{
      for (final pg in pages)
        pg.id: BsCache.upcoming(bsCache, pg.id, now).where((b) => !shown.any((p) => p.page.id == pg.id && p.at.difference(b.at).inMinutes.abs() < 1)).length,
    };
    final rows = scheduleBreakdown(shown, pageFilter == null ? pages : pages.where((p) => p.id == pageFilter).toList(), bs: bsCount);
    final bsTotal = rows.fold(0, (a, r) => a + r.bs);
    String readAt(String id) => bsCache[id] == null ? '' : ' (đọc ${fmtWhen(bsCache[id]!.readAt)})';
    const small = TextStyle(color: Bs.text2, fontSize: 13);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(color: Bs.surface, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${shown.length + bsTotal} bài hẹn${rows.any((r) => r.facebook + r.server + r.bs == 0) ? ' · ${rows.where((r) => r.facebook + r.server + r.bs == 0).length} Page app chưa thấy bài' : ''}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          for (final r in rows)
            InkWell(
              // Chạm Page → mở lịch Business Suite của Page để đối chiếu (bài hẹn tạo trong Business Suite app không đọc được).
              onTap: () => launchUrl(Uri.parse(businessSuiteCalendar(r.page.id)), mode: LaunchMode.externalApplication),
              child: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    avatar(r.page.picture, r.page.name, r: 9),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '${pageLabel(r.page, pages)}: ',
                              style: const TextStyle(fontWeight: FontWeight.w600, color: Bs.text),
                            ),
                            if (r.facebook + r.server + r.bs == 0)
                              const TextSpan(
                                text: 'APP CHƯA THẤY BÀI HẸN',
                                style: TextStyle(color: Bs.amberDark, fontWeight: FontWeight.w700),
                              )
                            else if (r.facebook + r.server > 0)
                              TextSpan(text: '${r.facebook} trên lịch Facebook'),
                            if (r.bs > 0) TextSpan(text: '${r.facebook + r.server > 0 ? ' · ' : ''}${r.bs} trên Business Suite${readAt(r.page.id)}'),
                            if (r.server > 0) TextSpan(text: ' · ${r.server} có nút nhắn tin (máy chủ bot đăng)'),
                          ],
                        ),
                        style: small,
                      ),
                    ),
                    const Icon(Icons.open_in_new, size: 14, color: Bs.text3),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () async {
              await openBsReader(context, pageFilter == null ? pages : pages.where((p) => p.id == pageFilter).toList());
              final c = await BsCache.load();
              if (mounted) setState(() => bsCache = c);
            },
            icon: const Icon(Icons.sync),
            label: Text(bsCache.isEmpty ? 'Đọc lịch Business Suite' : 'Đọc lại lịch Business Suite'),
          ),
          const SizedBox(height: 6),
          const Text(
            'Bài hẹn đặt thẳng trong Business Suite: Facebook không trả cho app qua API. Bấm "Đọc lịch Business Suite" (đăng nhập Facebook '
            'lần đầu) để app đọc từ trang lịch. Chạm tên Page để mở lịch Business Suite. Bài có nút nhắn tin do máy chủ bot giữ, tới giờ mới đăng nên Business Suite chưa thấy.',
            style: TextStyle(color: Bs.text3, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget list(List<PagePost> all, {required bool sched}) {
    final shown = visible(all);
    final more = !sched && limit < 100 && pages.any((pg) => all.where((p) => p.page.id == pg.id).length >= limit);
    return RefreshIndicator(
      onRefresh: refresh,
      // Dựng dần theo chỗ cuộn tới: vài trăm bài không dựng (và không tải ảnh) cùng lúc khi mở thẻ.
      child: LazyListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.only(top: 8, bottom: widget.asTab ? 96 : 24), // chừa chỗ nút Tạo bài
        [
          for (final e in errors) () => errorBanner(postsError(e), margin: const EdgeInsets.fromLTRB(12, 0, 12, 8)),
          if (pages.length > 1)
            () => SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final pg in [null, ...pages])
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(pg == null ? 'Tất cả Page' : pageLabel(pg, pages), overflow: TextOverflow.ellipsis),
                        selected: pageFilter == pg?.id,
                        onSelected: (_) => setState(() => pageFilter = pg?.id),
                      ),
                    ),
                ],
              ),
            ),
          if (sched && loaded && pages.isNotEmpty) () => scheduleSummary(shown),
          if (!loaded) () => const SkeletonList(count: 4, card: true),
          if (loaded && shown.isEmpty)
            () => EmptyState(
              icon: sched ? Icons.event_available_outlined : Icons.article_outlined,
              text: sched ? 'Chưa có bài nào đang hẹn giờ.\nHẹn giờ ở màn Đăng bài hoặc Business Suite.' : 'Chưa có bài đã đăng.',
            ),
          // Dạng gọn: mỗi hàng một mục riêng (vẫn liền một khối bo góc), dựng dần như dạng thẻ.
          if (compact)
            for (final (i, p) in shown.indexed)
              () => Container(
                margin: EdgeInsets.fromLTRB(12, 0, 12, i == shown.length - 1 ? 10 : 0),
                decoration: BoxDecoration(
                  color: Bs.surface,
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(i == 0 ? 12 : 0),
                    bottom: Radius.circular(i == shown.length - 1 ? 12 : 0),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(children: [if (i > 0) const Divider(height: 1, indent: 86), selectable(p, row(p))]),
              )
          else
            for (final p in shown) () => selectable(p, card(p), right: 20),
          if (loaded && more)
            () => Center(
              child: TextButton(
                onPressed: loading
                    ? null
                    : () {
                        limit = limit >= 50 ? 100 : 50;
                        refresh();
                      },
                child: Text(loading ? 'Đang tải…' : 'Tải thêm bài cũ hơn'),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final nSched = visible(scheduled).length;
    final sel = picked, cur = sel == null ? const <PagePost>[] : current;
    final allOn = sel != null && cur.isNotEmpty && cur.every((p) => sel.contains(p.id));
    // Chỉ đếm bài đang hiện (đổi lọc Page / tải lại sau khi chọn: bài đã chọn mà không còn hiện thì không bị xoá).
    final nSel = sel == null ? 0 : cur.where((p) => sel.contains(p.id)).length;
    // Đang chọn nhiều: nút Back của máy thôi chọn (không thoát màn / thoát app); đang xoá thì chờ xoá xong.
    return PopScope(
      canPop: sel == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && deleting < 0 && picked != null) setState(() => picked = null);
      },
      child: Scaffold(
      appBar: AppBar(
        leading: sel == null
            ? null
            : IconButton(tooltip: 'Thôi chọn', onPressed: deleting >= 0 ? null : () => setState(() => picked = null), icon: const Icon(Icons.close)),
        title: Text(
          sel == null
              ? (widget.asTab ? 'Đăng bài' : 'Bài viết')
              : deleting >= 0
              ? 'Đang xoá $deleting/$deleteTotal…'
              : 'Đã chọn $nSel',
        ),
        actions: sel != null
            ? [
                TextButton(
                  onPressed: deleting >= 0 ? null : () => setState(() => picked = allOn ? {} : {for (final p in cur) p.id}),
                  child: Text(allOn ? 'Bỏ chọn hết' : 'Chọn hết'),
                ),
                IconButton(
                  tooltip: tabs.index == 1 ? 'Huỷ hẹn các bài đã chọn' : 'Xoá các bài đã chọn',
                  onPressed: nSel == 0 || deleting >= 0 ? null : removeMany,
                  icon: const Icon(Icons.delete_outline, color: Bs.red),
                ),
              ]
            : [
                IconButton(tooltip: 'Chọn nhiều để xoá', onPressed: loaded ? () => startPicking() : null, icon: const Icon(Icons.checklist)),
                if (widget.asTab)
                  IconButton(
                    tooltip: 'Giờ vàng & nhắc lên bài',
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const GoldenHoursScreen())),
                    icon: const Icon(Icons.alarm),
                  ),
                IconButton(
                  tooltip: compact ? 'Xem dạng thẻ' : 'Xem gọn như Business Suite',
                  onPressed: () => setCompact(!compact),
                  icon: Icon(compact ? Icons.view_agenda_outlined : Icons.view_list_outlined),
                ),
                IconButton(
                  tooltip: 'Tải lại',
                  onPressed: loading ? null : refresh,
                  icon: loading ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.refresh),
                ),
              ],
        bottom: TabBar(
          controller: tabs,
          tabs: [
            const Tab(text: 'Đã đăng'),
            Tab(text: loaded && nSched > 0 ? 'Đã lên lịch ($nSched)' : 'Đã lên lịch'),
          ],
        ),
      ),
      floatingActionButton: widget.asTab && sel == null
          ? FloatingActionButton.extended(onPressed: createMenu, icon: const Icon(Icons.edit_outlined), label: const Text('Tạo bài'))
          : null,
      body: session.pages.isEmpty
          ? const EmptyState(icon: Icons.flag_outlined, text: 'Chưa có Page nào. Đăng nhập Facebook để xem bài.')
          : TabBarView(
              controller: tabs,
              children: [
                KeepAlive(child: list(published, sched: false)),
                KeepAlive(child: list(scheduled, sched: true)),
              ],
            ),
      ),
    );
  }
}

/// Giữ trang con của TabBarView khi vuốt sang trang kia (không dựng lại, giữ chỗ đang cuộn).
class KeepAlive extends StatefulWidget {
  const KeepAlive({super.key, required this.child});
  final Widget child;
  @override
  State<KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<KeepAlive> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// Lỗi thiếu quyền đọc/sửa bài → câu dễ hiểu.
String postsError(Object e) {
  final m = friendlyError(e);
  return RegExp(r'pages_read_engagement|pages_manage_posts|#200|#10\b|permission', caseSensitive: false).hasMatch(m)
      ? '$m\nThiếu quyền quản lý bài: vào Cài đặt › Đăng xuất rồi đăng nhập Facebook lại, cho phép mọi quyền Page.'
      : m;
}
