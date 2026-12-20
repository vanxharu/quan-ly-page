import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'dashboard.dart';
import 'main.dart';
import 'post.dart';
import 'posts.dart';
import 'theme.dart';

/// Chỉ số Page Insights còn dùng được sau đợt Meta bỏ page_impressions* (giống bản PC js/stats.js).
/// Lượt click liên kết đọc từ page_consumptions_by_consumption_type; Meta bỏ chỉ số nào thì ô đó tự ẩn.
const insightMetrics = {
  'page_media_view': 'Lượt xem',
  'page_total_media_view_unique': 'Người xem',
  'page_post_engagements': 'Lượt tương tác với nội dung',
  'page_consumptions_by_consumption_type': 'Lượt click vào liên kết',
  'page_follows': 'Người theo dõi',
};

/// Giá trị một ngày: số, hoặc bảng theo loại (click liên kết lấy riêng 'link clicks').
int insightValue(String metric, Object? v) {
  if (v is num) return v.toInt();
  if (v is! Map) return 0;
  if (metric == 'page_consumptions_by_consumption_type') return (v['link clicks'] as num? ?? 0).toInt();
  return v.values.fold<int>(0, (s, x) => s + (x is num ? x.toInt() : 0));
}

/// Các giá trị theo thứ tự thời gian của chỉ số đầu tiên trong phản hồi /insights.
List<int> insightSeries(String metric, Map<String, dynamic> res) {
  final d = res['data'] is List ? res['data'] as List : const [];
  final m = d.whereType<Map>().firstOrNull;
  final values = m?['values'] is List ? m!['values'] as List : const [];
  return [for (final v in values.whereType<Map>()) insightValue(metric, v['value'])];
}

/// Tổng kỳ này (n ngày cuối) và kỳ trước (n ngày ngay trước đó), kèm % thay đổi (null khi kỳ trước = 0).
/// [total] = true: chỉ số là tổng tích luỹ (người theo dõi) → lấy chênh lệch đầu/cuối kỳ thay vì cộng.
({int cur, int prev, double? pct}) periodChange(List<int> daily, int n, {bool total = false}) {
  int part(int from, int to) {
    from = from.clamp(0, daily.length);
    to = to.clamp(0, daily.length);
    if (to <= from) return 0;
    if (total) return daily[to - 1] - (from > 0 ? daily[from - 1] : daily[from]);
    return daily.sublist(from, to).fold(0, (s, x) => s + x);
  }

  final cur = part(daily.length - n, daily.length), prev = part(daily.length - 2 * n, daily.length - n);
  return (cur: cur, prev: prev, pct: prev == 0 ? null : (cur - prev) / prev.abs() * 100);
}

/// Số người xem không trùng của cả kỳ: giá trị cuối (period week / days_28) và giá trị n ngày trước.
({int cur, int prev, double? pct}) uniqueChange(List<int> rolling, int n) {
  if (rolling.isEmpty) return (cur: 0, prev: 0, pct: null);
  final cur = rolling.last, prev = rolling.length > n ? rolling[rolling.length - 1 - n] : 0;
  return (cur: cur, prev: prev, pct: prev == 0 ? null : (cur - prev) / prev * 100);
}

/// Đầu tuần (thứ Hai 0 giờ) theo giờ máy.
DateTime weekStart(DateTime now) => DateTime(now.year, now.month, now.day).subtract(Duration(days: now.weekday - 1));

/// Điểm của bài để xếp "nội dung hàng đầu": lượt xem, Page không cho đọc lượt xem thì theo tương tác.
int postScore(PagePost p) => p.views >= 0 ? p.views : p.reactions + p.comments + p.shares;

class _Data {
  final Map<String, List<int>> daily = {};
  List<int> viewersRolling = const [];
  final errors = <String>[];
  List<PagePost> posts = const [];
  bool postsLoaded = false;
  bool? instagram; // null = không đọc được
  int pending = 0; // số lượt đọc còn chờ: phần nào về trước thì hiện trước
}

/// Thông tin chi tiết một Page, giống Business Suite: Kết quả (biểu đồ, so với kỳ trước), Tổng quan nội dung
/// (nội dung hàng đầu theo lượt xem) và Kế hoạch hàng tuần tự tính từ bài đã đăng.
class InsightsScreen extends StatefulWidget {
  const InsightsScreen({super.key});
  @override
  State<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends State<InsightsScreen> {
  int weekGoal = 6; // mục tiêu số bài mỗi tuần (Business Suite: "Đăng 6 bài viết"), sửa được, lưu trên máy
  FbPage? page = session.pages.firstOrNull;
  int days = 28;
  _Data? data;
  bool loading = false;
  String error = '';
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((pr) => mounted ? setState(() => weekGoal = pr.getInt('insightsWeekGoal') ?? 6) : null);
    load();
  }

  Future<void> editGoal() async {
    final box = TextEditingController(text: '$weekGoal');
    final v = await showDialog<int>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Mục tiêu đăng bài mỗi tuần'),
        content: TextField(
          controller: box,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(suffixText: 'bài / tuần'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(c, int.tryParse(box.text.trim())), child: const Text('Lưu')),
        ],
      ),
    );
    if (v == null || v < 1 || v > 100 || !mounted) return;
    setState(() => weekGoal = v);
    (await SharedPreferences.getInstance()).setInt('insightsWeekGoal', v);
  }

  Future<void> load() async {
    final p = page;
    if (p == null) return;
    final gen = ++_gen, n = days;
    setState(() {
      loading = true;
      error = '';
    });
    final d = _Data();
    final now = DateTime.now(), until = unixSeconds(now);
    setState(() => data = d); // hiện ngay các mục (Kế hoạch hàng tuần, Kết quả…), số nào về thì điền vào
    Future<Map<String, dynamic>> ins(String metric, String period, int back) => fbGet('/${p.id}/insights', p.token, {
      'metric': metric,
      'period': period,
      'since': '${unixSeconds(now.subtract(Duration(days: back)))}',
      'until': '$until',
    });
    Future<void> part(Future<void> f) async {
      d.pending++;
      try {
        await f;
      } catch (_) {}
      d.pending--;
      if (!mounted || gen != _gen) return;
      setState(() {
        if (d.pending == 0) {
          loading = false;
          if (d.daily.isEmpty && d.errors.isNotEmpty) error = d.errors.first;
        }
      });
    }

    await Future.wait([
      // Gọi từng chỉ số riêng: một chỉ số bị Meta bỏ thì các chỉ số khác vẫn hiện.
      for (final m in insightMetrics.keys)
        part(
          ins(m, 'day', 2 * n).then((r) => d.daily[m] = insightSeries(m, r)).catchError((Object e) {
            d.errors.add('${insightMetrics[m]}: ${friendlyError(e)}');
            return const <int>[];
          }),
        ),
      part(
        ins(
          'page_total_media_view_unique',
          n == 7 ? 'week' : 'days_28',
          n + 2,
        ).then((r) => d.viewersRolling = insightSeries('page_total_media_view_unique', r)),
      ),
      part(
        loadPagePosts(p, limit: 50)
            .then((l) => d.posts = l)
            .catchError((Object e) {
              d.errors.add('Bài viết: ${friendlyError(e)}');
              return const <PagePost>[];
            })
            .whenComplete(() => d.postsLoaded = true),
      ),
      part(fbGet('/${p.id}', p.token, {'fields': 'instagram_business_account'}).then((r) => d.instagram = r['instagram_business_account'] != null)),
    ]);
  }

  Future<void> pickPage() async {
    final picked = await showPagePicker(context, pages: session.pages, initial: {?page?.id}, single: true, title: 'Xem số liệu Page');
    if (!mounted || picked == null || picked.isEmpty) return;
    setState(() => page = session.pages.firstWhere((p) => p.id == picked.first, orElse: () => page!));
    load();
  }

  @override
  Widget build(BuildContext context) {
    final p = page, d = data;
    return Scaffold(
      appBar: AppBar(title: const Text('Thông tin chi tiết'), bottom: loadingBar(loading)),
      body: p == null
          ? const EmptyState(icon: Icons.storefront_outlined, text: 'Chưa có Page nào.')
          : RefreshIndicator(
              onRefresh: load,
              child: ListView(
                padding: const EdgeInsets.only(top: 8, bottom: 24),
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: PageSelectField(selected: [p], onTap: loading ? null : pickPage),
                        ),
                        const SizedBox(width: 8),
                        SegmentedButton<int>(
                          segments: const [
                            ButtonSegment(value: 7, label: Text('7 ngày')),
                            ButtonSegment(value: 28, label: Text('28 ngày')),
                          ],
                          selected: {days},
                          showSelectedIcon: false,
                          onSelectionChanged: loading
                              ? null
                              : (s) {
                                  setState(() => days = s.first);
                                  load();
                                },
                        ),
                      ],
                    ),
                  ),
                  if (error.isNotEmpty) errorBanner(error),
                  if (d != null) ...[
                    const SectionHeader('Kế hoạch hàng tuần'),
                    _plan(d),
                    SectionHeader(
                      'Kết quả · $days ngày qua',
                      trailing: const Text('so với kỳ trước', style: TextStyle(fontSize: 12, color: Bs.text2)),
                    ),
                    ..._results(d),
                    if (d.daily.isEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        child: Text(
                          d.pending > 0
                              ? 'Đang tải số liệu từ Facebook…'
                              : 'Facebook chưa trả số liệu cho Page này${d.errors.isEmpty ? '' : ' (${d.errors.first})'}. '
                                    'Nếu báo thiếu quyền: vào Cài đặt › Đăng xuất rồi đăng nhập Facebook lại, cho phép xem số liệu Page.',
                          style: const TextStyle(fontSize: 13, color: Bs.text2),
                        ),
                      ),
                    const SectionHeader('Nội dung hàng đầu theo lượt xem'),
                    _top(d),
                    if (d.errors.isNotEmpty && d.daily.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                        child: Text('Facebook không trả: ${d.errors.join(' · ')}', style: const TextStyle(fontSize: 12, color: Bs.text2)),
                      ),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _plan(_Data d) {
    final from = weekStart(DateTime.now()), posted = d.posts.where((x) => !x.at.isBefore(from)).length;
    final tasks = <(String, int, int)>[
      ('Đăng $weekGoal bài viết', posted.clamp(0, weekGoal), weekGoal),
      ('Kết nối Instagram', d.instagram == true ? 1 : 0, 1),
      ('Xem thông tin chi tiết', 1, 1),
    ];
    final done = tasks.where((t) => t.$2 >= t.$3).length;
    return BsGroup(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Đã xong $done/${tasks.length} việc tuần này', style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            Text(d.postsLoaded ? 'Bài tuần này: $posted' : 'Đang đếm bài…', style: const TextStyle(fontSize: 12, color: Bs.text2)),
            IconButton(visualDensity: VisualDensity.compact, tooltip: 'Đổi mục tiêu', icon: const Icon(Icons.edit_outlined, size: 18), onPressed: editGoal),
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(value: done / tasks.length, minHeight: 6),
        ),
        const SizedBox(height: 6),
        for (final t in tasks)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                Icon(t.$2 >= t.$3 ? Icons.check_circle : Icons.radio_button_unchecked, size: 20, color: t.$2 >= t.$3 ? Bs.green : Bs.text2),
                const SizedBox(width: 8),
                Expanded(child: Text(t.$1)),
                Text('${t.$2}/${t.$3}', style: const TextStyle(color: Bs.text2)),
              ],
            ),
          ),
      ],
    );
  }

  List<Widget> _results(_Data d) => [
    for (final (i, m) in insightMetrics.keys.indexed)
      if (d.daily[m] != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: _metricCard(m, d, Bs.palette[i % Bs.palette.length])),
  ];

  Widget _metricCard(String m, _Data d, Color color) {
    final daily = d.daily[m]!;
    final follows = m == 'page_follows';
    final c = m == 'page_total_media_view_unique' && d.viewersRolling.isNotEmpty
        ? uniqueChange(d.viewersRolling, days)
        : periodChange(daily, days, total: follows);
    final shown = daily.length > days ? daily.sublist(daily.length - days) : daily;
    final pct = c.pct;
    return BsGroup(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      children: [
        Text(follows ? 'Người theo dõi mới' : insightMetrics[m]!, style: const TextStyle(fontSize: 13, color: Bs.text2)),
        const SizedBox(height: 2),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text('${follows && c.cur > 0 ? '+' : ''}${compactCount(c.cur)}', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
            const SizedBox(width: 8),
            if (pct != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '${pct >= 0 ? '↑' : '↓'}${pct.abs().toStringAsFixed(1).replaceAll('.', ',')}%',
                  style: TextStyle(fontWeight: FontWeight.w600, color: pct >= 0 ? Bs.green : Bs.red),
                ),
              ),
            if (follows && shown.isNotEmpty) ...[
              const Spacer(),
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('Tổng ${compactCount(shown.last)}', style: const TextStyle(fontSize: 12, color: Bs.text2)),
              ),
            ],
          ],
        ),
        if (!follows && shown.length > 1) ...[
          const SizedBox(height: 8),
          SizedBox(height: 70, child: CustomPaint(painter: SparklinePainter(shown, color))),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _day(DateTime.now().subtract(Duration(days: shown.length))),
                style: const TextStyle(fontSize: 11, color: Bs.text2),
              ),
              Text(_day(DateTime.now()), style: const TextStyle(fontSize: 11, color: Bs.text2)),
            ],
          ),
        ],
      ],
    );
  }

  static String _day(DateTime t) => '${t.day}/${t.month}';

  Widget _top(_Data d) {
    final from = DateTime.now().subtract(Duration(days: days));
    final list = d.posts.where((x) => x.at.isAfter(from)).toList()..sort((a, b) => postScore(b).compareTo(postScore(a)));
    if (list.isEmpty) return const EmptyState(icon: Icons.article_outlined, text: 'Chưa có bài trong kỳ này.');
    final views = list.where((x) => x.views >= 0).fold<int>(0, (s, x) => s + x.views);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Text('${list.length} bài · ${compactCount(views)} lượt xem bài', style: const TextStyle(fontSize: 13, color: Bs.text2)),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 210,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: list.length.clamp(0, 10),
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (_, i) => _postCard(list[i]),
          ),
        ),
      ],
    );
  }

  Widget _postCard(PagePost x) => SizedBox(
    width: 140,
    child: InkWell(
      borderRadius: Bs.radius,
      onTap: () => launchUrl(Uri.parse(x.link), mode: LaunchMode.externalApplication),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Bs.surface,
          borderRadius: Bs.radius,
          border: Border.all(color: Bs.divider),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 120,
              width: double.infinity,
              child: x.picture.isEmpty
                  ? Container(
                      color: Bs.bg,
                      padding: const EdgeInsets.all(8),
                      child: Text(x.message, maxLines: 6, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                    )
                  : Image.network(x.picture, fit: BoxFit.cover, errorBuilder: (_, _, _) => const Icon(Icons.image_outlined)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    x.views >= 0 ? '${compactCount(x.views)} lượt xem' : '${compactCount(postScore(x))} tương tác',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  if (x.reach >= 0) Text('${compactCount(x.reach)} người xem', style: const TextStyle(fontSize: 12, color: Bs.text2)),
                  Text('${x.at.day}/${x.at.month} · ❤ ${x.reactions} · 💬 ${x.comments}', style: const TextStyle(fontSize: 11, color: Bs.text2)),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
