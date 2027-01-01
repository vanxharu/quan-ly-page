import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'activity.dart';
import 'api.dart';
import 'baostar.dart' show foldVi;
import 'assets.dart';
import 'bulkpost.dart';
import 'goldtime.dart';
import 'main.dart';
import 'post.dart' show PostScreen;
import 'msgbutton.dart';
import 'pageextra.dart' show loadPostDetail, reactionNames, clickNames;
import 'taskbar.dart';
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
/// [pageIds]: Page sẽ đăng, giờ vàng nào Page đã có bài hẹn thì ghi rõ (vẫn chọn được).
Future<DateTime?> pickPostTime(BuildContext context, DateTime? initial, {Set<String> pageIds = const {}}) async {
  final booked = bookedTimes(session.token ?? '').timeout(const Duration(seconds: 2)).catchError((_) => <String, List<DateTime>>{}); // mạng chậm: vẫn mở bảng ngay
  final g = await GoldenHours.load(), times = [for (final e in (await booked).entries) if (pageIds.contains(e.key)) ...e.value.where((t) => t != initial)];
  if (!context.mounted) return null;
  final slots = nextGoldenSlots(g.minutes, 9); // khung cuối chỉ để biết khung thứ 8 kết thúc lúc nào
  final pick = await showModalBottomSheet<Object>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true, // màn nhỏ / chữ to: cuộn được, không bị cắt nút
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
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
                for (final (k, t) in slots.take(8).indexed)
                  ChoiceChip(
                    avatar: slotTaken(slots, k, times)
                        ? const Icon(Icons.event_busy_outlined, size: 18, color: Bs.text3)
                        : const Icon(Icons.local_fire_department_outlined, size: 18, color: Bs.amberDark),
                    label: Text('${slotLabel(t)}${slotTaken(slots, k, times) ? ' · đã có bài' : ''}'),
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
    return context.mounted ? pickPostTime(context, initial, pageIds: pageIds) : null;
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
  const PostsScreen({super.key, this.scheduled = false, this.asTab = false, this.pageId});
  final String? pageId; // mở sẵn bộ lọc Page này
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
  final working = <String>{}; // bài đang xử lý (nút quay vòng)
  final expanded = <String>{};
  bool loading = false, loaded = false;
  int limit = 25; // số bài đã đăng mỗi Page, Tải thêm thì tăng
  late String? pageFilter = widget.pageId;
  final search = TextEditingController();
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
  Future<void> openThen(Widget screen, {bool Function()? toScheduled}) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    if (!mounted) return;
    if (toScheduled?.call() ?? false) tabs.animateTo(1);
    refresh();
  }

  Future<void> createMenu() async {
    final pick = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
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
              subtitle: const Text('Nhiều bài cho nhiều Page bằng ChatGPT, đăng ngay hoặc hẹn giờ vàng'),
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
        await openThen(PostScreen(page: session.pages.where((p) => p.id == pageFilter).firstOrNull));
      case 1:
        var instant = false;
        await openThen(BulkPostScreen(onInstant: () => instant = true), toScheduled: () => !instant);
      default:
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const GoldenHoursScreen()));
    }
  }

  @override
  void dispose() {
    tabs.dispose();
    search.dispose();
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
        // Page tải lỗi (rớt mạng…): giữ bài đang hiện của Page đó, không để danh sách trống.
        loadPagePosts(p, limit: limit).then(pub.addAll).catchError((e) {
          errs.add('${p.name}: ${friendlyError(e)}');
          pub.addAll(published.where((x) => x.page.id == p.id));
        }),
      ],
      // Bài hẹn giờ: lịch app giữ trên máy chủ bot (không đọc lịch hẹn của Facebook).
      loadServerScheduled(session.token ?? '', pages).then(sch.addAll).catchError((e) {
        errs.add(
          e is ApiError && e.locked
              ? 'Bài đã lên lịch: máy chủ bot đang khoá, bài hẹn tới giờ chưa tự lên cho tới khi máy chủ mở lại. Bài cần gấp thì đăng tay.'
              : 'Bài đã lên lịch: ${friendlyError(e)}',
        );
        sch.addAll(scheduled);
      }),
    ]);
    pub.sort((a, b) => b.at.compareTo(a.at));
    sch.sort((a, b) => a.at.compareTo(b.at));
    if (!mounted) {
      loading = false;
      return;
    }
    setState(() {
      published = uniquePosts(pub);
      scheduled = uniquePosts(sch);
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
      await bsDialog<bool>(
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

  final _unsavedEdits = <String, String>{}; // sửa bài mà lưu lỗi: mở Sửa lại vẫn còn chữ vừa gõ

  Future<void> edit(PagePost p) async {
    final box = TextEditingController(text: _unsavedEdits[p.id] ?? p.message);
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
    if (t == null) return;
    if (t == p.message.trim()) {
      _unsavedEdits.remove(p.id);
      return;
    }
    _unsavedEdits[p.id] = t;
    await act(
      p,
      () async {
        await editPostText(p, t);
        _unsavedEdits.remove(p.id);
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
        if (p.viaServer) await serverCancel(session.token ?? '', p).catchError((Object e) => debugPrint('posts: bỏ lịch máy chủ lỗi: ${friendlyError(e)}'));
      },
      'Đã đăng bài lên ${p.page.name}.',
      log: 'post_now',
    );
  }

  Future<void> changeTime(PagePost p) async {
    final at = await pickPostTime(context, p.at.isAfter(DateTime.now()) ? p.at : null, pageIds: {p.page.id});
    if (at == null || !mounted) return;
    await act(p, () => serverReschedule(session.token ?? '', p, at), 'Đã đổi giờ đăng: ${fmtWhen(at)}', log: 'post_time');
  }

  void open(PagePost p) => launchUrl(Uri.parse(p.link), mode: LaunchMode.externalApplication);

  int pickedTab = 0;
  List<PagePost> get current => visible(tabs.index == 1 ? scheduled : published);

  void startPicking([PagePost? p]) => setState(() {
    pickedTab = tabs.index;
    picked = {if (p != null) p.id};
  });

  void togglePick(PagePost p) => setState(() => picked!.contains(p.id) ? picked!.remove(p.id) : picked!.add(p.id));

  /// Lên đơn Baostar cho các bài đã chọn (tài sản của tôi), xong thì thôi chọn.
  Future<void> orderMany() async {
    final l = current.where((p) => picked?.contains(p.id) ?? false).toList();
    if (l.isEmpty) return;
    final pages = l.map((p) => p.page.id).toSet();
    final done = await openOwnOrder(context, page: pages.length == 1 ? l.first.page : null, links: l.map(postUrl).toList());
    if (done && mounted) setState(() => picked = null);
  }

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
    final task = AppTask('delete', sched ? 'Huỷ $n bài hẹn' : 'Xoá $n bài', n);
    for (final p in l) {
      try {
        await deleteOrCancelPost(session.token ?? '', p);
        task.update(ok: task.ok + 1, note: p.page.name);
        unawaited(ActivityLog.add('post_delete', p.page.name, '${sched ? 'Đã huỷ bài hẹn' : 'Đã xoá bài'} ${activityPostText(p.message, 0, null)}'.trim()));
      } catch (e) {
        fails.add('${p.page.name}: ${postsError(e)}');
        task.update(fail: fails.length, note: fails.last);
      }
      if (mounted) setState(() => deleting++);
    }
    task.end(fails.firstOrNull);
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
    final q = foldVi(search.text.trim());
    return l.where((p) => ids.contains(p.page.id) && (pageFilter == null || p.page.id == pageFilter) && (q.isEmpty || foldVi(p.message).contains(q))).toList();
  }

  /// Số liệu sâu một bài: lượt xem, người xem, bấm theo loại, cảm xúc theo loại.
  void stats(PagePost p) {
    final detail = loadPostDetail(p); // tạo một lần: bảng vẽ lại (xoay máy, bàn phím) không gọi Facebook lại
    showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (c) => FutureBuilder(
      future: detail,
      builder: (c, snap) {
        final d = snap.data;
        Widget line(String k, int v) => ListTile(dense: true, title: Text(k), trailing: Text(compactCount(v), style: const TextStyle(fontWeight: FontWeight.w700)));
        return ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('Số liệu chi tiết', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
            if (p.views >= 0) line('Lượt xem', p.views),
            if (p.reach >= 0) line('Người xem', p.reach),
            line('Bình luận', p.comments),
            line('Chia sẻ', p.shares),
            if (d == null)
              const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator(minHeight: 2))
            else ...[
              for (final e in clickNames.entries)
                if ((d.clicks[e.key] ?? 0) > 0) line(e.value, d.clicks[e.key]!),
              for (final e in reactionNames.entries)
                if ((d.reactions[e.key] ?? 0) > 0) line(e.value, d.reactions[e.key]!),
              if (d.clicks.isEmpty && d.reactions.isEmpty)
                const Padding(padding: EdgeInsets.all(16), child: Text('Facebook chưa cho đọc lượt bấm và cảm xúc theo loại của bài này.', style: TextStyle(color: Bs.text3))),
            ],
          ],
        );
      },
    ),
  );
  }

  Widget menu(PagePost p) => PopupMenuButton<String>(
    onSelected: (v) => switch (v) {
      'edit' => edit(p),
      'time' => changeTime(p),
      'now' => publishNow(p),
      'copy' => Clipboard.setData(ClipboardData(text: p.message)).then((_) => toast('Đã chép nội dung bài.')),
      'open' => open(p),
      'pick' => startPicking(p),
      'order' => openOwnOrder(context, page: p.page, links: [postUrl(p)]),
      'stats' => stats(p),
      _ => remove(p),
    },
    itemBuilder: (_) => [
      if (p.scheduled) const PopupMenuItem(value: 'now', child: Text('Đăng ngay')),
      if (p.scheduled) const PopupMenuItem(value: 'time', child: Text('Đổi giờ đăng')),
      const PopupMenuItem(value: 'edit', child: Text('Sửa nội dung')),
      const PopupMenuItem(value: 'copy', child: Text('Chép nội dung')),
      if (!p.scheduled) const PopupMenuItem(value: 'stats', child: Text('Số liệu chi tiết')),
      if (!p.scheduled) const PopupMenuItem(value: 'order', child: Text('Lên đơn Baostar')),
      if (!p.scheduled) const PopupMenuItem(value: 'open', child: Text('Xem trên Facebook')),
      const PopupMenuItem(value: 'pick', child: Text('Chọn nhiều bài')),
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
                        frameBuilder: Motion.fadeInFrame,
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
                      if (p.serverError.isNotEmpty) BsTag('Máy chủ đăng lỗi: ${p.serverError}', color: Bs.red, bg: Bs.redSoft),
                    ],
                  ),
                  if (!p.scheduled) ...[
                    const SizedBox(height: 4),
                    Wrap(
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
                            late ? const BsTag('Quá giờ, chưa đăng', color: Bs.amberDark, bg: Bs.amberSoft) : BsTag(untilLabel(p.at)),
                          ],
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
            Pressable(child: GestureDetector(
              onTap: p.scheduled ? null : () => open(p),
              child: Image.network(
                p.picture,
                height: 180,
                fit: BoxFit.cover,
                // Giải mã theo bề ngang màn hình, không phải ảnh gốc: cuộn danh sách bài mượt, đỡ tốn bộ nhớ.
                cacheWidth: (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context)).round(),
                frameBuilder: Motion.fadeInFrame,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            )),
          if (!p.scheduled)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: Row(
                children: [
                  // Chữ to / nhiều số: thu nhỏ cho vừa thay vì tràn khỏi thẻ.
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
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
                        ],
                      ),
                    ),
                  ),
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
          if (!loaded) () => const SkeletonList(count: 4, card: true),
          if (loaded && all.isNotEmpty) () => searchBox(search, 'Tìm chữ trong bài', () => setState(() {})),
          if (loaded && shown.isEmpty && search.text.trim().isNotEmpty)
            () => const EmptyState(icon: Icons.search_off, text: 'Không có bài khớp trong các bài đã tải.')
          else if (loaded && shown.isEmpty)
            () => EmptyState(
              icon: sched ? Icons.event_available_outlined : Icons.article_outlined,
              text: sched ? 'Chưa có bài nào đang hẹn giờ.\nHẹn giờ ở màn Đăng bài.' : 'Chưa có bài đã đăng.',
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
                // Bài đã đăng: lên đơn Baostar cho các bài đã chọn (mỗi bài 1 đơn, ghi là tài sản của tôi).
                if (tabs.index == 0)
                  IconButton(
                    tooltip: 'Lên đơn Baostar cho các bài đã chọn',
                    onPressed: nSel == 0 || deleting >= 0 ? null : orderMany,
                    icon: const Icon(Icons.rocket_launch_outlined),
                  ),
                IconButton(
                  tooltip: tabs.index == 1 ? 'Huỷ hẹn các bài đã chọn' : 'Xoá các bài đã chọn',
                  onPressed: nSel == 0 || deleting >= 0 ? null : removeMany,
                  icon: const Icon(Icons.delete_outline, color: Bs.red),
                ),
              ]
            : [
                IconButton(tooltip: 'Chọn nhiều bài', onPressed: loaded ? () => startPicking() : null, icon: const Icon(Icons.checklist)),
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
          ? Pressable(scale: .93, child: FloatingActionButton.extended(heroTag: null, onPressed: createMenu, icon: const Icon(Icons.edit_outlined), label: const Text('Tạo bài')))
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
