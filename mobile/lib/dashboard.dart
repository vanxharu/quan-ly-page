import 'dart:math';

import 'package:flutter/material.dart';

import 'api.dart';
import 'assets.dart';
import 'insights.dart';
import 'main.dart';
import 'pageapi.dart';
import 'posts.dart';
import 'theme.dart';

/// Một chỉ số tin nhắn trên biểu đồ.
enum Metric {
  inbound('Tin khách gửi', 'tin khách', Icons.chat_bubble_outline, Bs.gradBlue),
  customers('Khách nhắn', 'khách', Icons.person_outline, Bs.gradTeal),
  outbound('Page trả lời', 'tin trả lời', Icons.reply, Bs.gradGreen);

  const Metric(this.label, this.unit, this.icon, this.grad);
  final String label, unit;
  final IconData icon;
  final List<Color> grad;
  Color get color => grad.first;
}

/// Số liệu tin nhắn một Page (máy chủ bot): tổng, theo ngày, theo giờ.
class MsgStats {
  final Map<Metric, int> total;
  final Map<Metric, List<int>> daily; // rỗng khi máy chủ cũ chưa trả theo ngày
  final List<int>? hours;
  const MsgStats(this.total, this.daily, this.hours);

  static List<int> _ints(Object? v) => v is List ? [for (final x in v) (x as num? ?? 0).toInt()] : const [];

  factory MsgStats.fromJson(Map m, int nDays) {
    final d = m['daily'] is Map ? m['daily'] as Map : const {};
    final daily = <Metric, List<int>>{};
    for (final k in Metric.values) {
      final l = _ints(d[k.name]);
      if (nDays > 0 && l.length == nDays) daily[k] = l;
    }
    final h = _ints(m['hours']);
    return MsgStats({for (final k in Metric.values) k: ((m[k.name] ?? 0) as num).toInt()}, daily, h.length == 24 ? h : null);
  }
}

/// Số liệu đã lọc theo các Page đang quản lý.
class MsgReport {
  final List<String> days; // 'YYYY-MM-DD', cũ → mới
  final Map<String, MsgStats> pages;
  final List<int> hours;
  const MsgReport(this.days, this.pages, this.hours);

  /// [ids]: Page đang quản lý; Page khác máy chủ trả về thì bỏ.
  factory MsgReport.fromJson(Map r, Iterable<String> ids) {
    final days = [for (final d in (r['days'] is List ? r['days'] as List : const [])) '$d'];
    final raw = r['pages'] is Map ? r['pages'] as Map : const {};
    final pages = <String, MsgStats>{
      for (final id in ids.toSet())
        if (raw[id] is Map) id: MsgStats.fromJson(raw[id] as Map, days.length),
    };
    // Giờ đông khách: cộng giờ từng Page đã chọn; máy chủ cũ chỉ có giờ chung thì dùng giờ chung.
    var hours = List.filled(24, 0);
    if (pages.values.every((p) => p.hours != null)) {
      for (final p in pages.values) {
        for (var h = 0; h < 24; h++) {
          hours[h] += p.hours![h];
        }
      }
    } else {
      final hs = MsgStats._ints(r['hours']);
      if (hs.length == 24) hours = hs;
    }
    return MsgReport(days, pages, hours);
  }

  int total(Metric m) => pages.values.fold(0, (s, p) => s + (p.total[m] ?? 0));
  bool get hasDaily => days.isNotEmpty && pages.values.every((p) => p.daily.length == Metric.values.length);

  /// Cột theo ngày của một chỉ số, cộng các Page.
  List<int> daySum(Metric m) => [for (var i = 0; i < days.length; i++) pages.values.fold(0, (s, p) => s + (p.daily[m]?[i] ?? 0))];
}

/// Nhãn ngắn của một ngày 'YYYY-MM-DD': (thứ, ngày/tháng).
(String, String) dayLabel(String ymd) {
  final d = DateTime.tryParse(ymd);
  if (d == null) return ('', ymd);
  return (d.weekday == DateTime.sunday ? 'CN' : 'T${d.weekday + 1}', '${d.day}/${d.month}');
}

/// Màu riêng của từng Page trên biểu đồ (theo thứ tự trong danh sách Page).
Color pageColor(int i) => Bs.palette[i % Bs.palette.length];

/// Tổng quan & số liệu các Page đang quản lý: chỉ số 7 ngày có biểu đồ (chung, theo từng chỉ số, theo từng Page),
/// giờ đông khách, và thẻ từng Page (lịch đăng, bài gần nhất, bình luận 24h, người theo dõi, cảnh báo).
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});
  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  // Giữ số lần mở trước: mở lại hiện ngay thẻ cũ, số mới về thì thay (không trắng màn hình mỗi lần vào).
  static final _stats = <String, PageStats>{};
  static (String?, MsgReport)? _report; // theo tài khoản: đổi tài khoản không hiện số liệu tài khoản cũ
  final stats = _stats;
  final errors = <String, Object>{};
  final loadingIds = <String>{};
  int _gen = 0; // lần tải: kết quả của lần tải cũ đến muộn thì bỏ
  MsgReport? report = _report?.$1 == session.token ? _report!.$2 : null;
  String reportError = '';
  bool reportLoading = false;
  Metric metric = Metric.inbound;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final gen = ++_gen;
    final pages = List.of(session.pages);
    // Thay hẳn (không cộng dồn): lần tải cũ bị bỏ không tự gỡ Page của nó, Page đã bỏ khỏi danh sách giữa hai lần tải
    // sẽ nằm mãi trong loadingIds → thanh tải chạy mãi, dòng "Page cần chú ý" không hiện.
    setState(
      () => loadingIds
        ..clear()
        ..addAll(pages.map((p) => p.id)),
    );
    await Future.wait([runLimited(pages, 3, (p) => loadOne(p, gen)), loadReport(gen)]);
  }

  Future<void> loadReport(int gen) async {
    setState(() => reportLoading = true);
    MsgReport? r;
    var err = '';
    try {
      r = MsgReport.fromJson(await server('stats', {'userToken': session.token}), session.pages.map((p) => p.id));
    } catch (e) {
      err = friendlyError(e);
    }
    if (!mounted || gen != _gen) return;
    setState(() {
      reportLoading = false;
      reportError = err;
      if (r != null) _report = (session.token, report = r);
    });
  }

  Future<void> loadOne(FbPage p, [int? gen]) async {
    gen ??= _gen;
    if (mounted && !loadingIds.contains(p.id)) setState(() => loadingIds.add(p.id));
    PageStats? s;
    Object? err;
    try {
      s = await loadPageStats(p);
    } catch (e) {
      err = e;
    }
    if (!mounted || gen != _gen) return;
    setState(() {
      loadingIds.remove(p.id);
      if (err != null) {
        errors[p.id] = err;
      } else {
        errors.remove(p.id);
        stats[p.id] = s!;
      }
    });
  }

  void open(Widget w) => Navigator.push(context, MaterialPageRoute(builder: (_) => w));

  @override
  Widget build(BuildContext context) {
    final pages = session.pages;
    final now = DateTime.now();
    final warn = pages.where((p) => pageAlerts(stats[p.id], errors[p.id], now).isNotEmpty).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Tổng quan & số liệu'), bottom: loadingBar(loadingIds.isNotEmpty || reportLoading)),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          padding: const EdgeInsets.only(top: 8, bottom: 24),
          children: [
            if (pages.isEmpty) const EmptyState(icon: Icons.storefront_outlined, text: 'Chưa có Page nào.'),
            if (pages.isNotEmpty) ...[
              if (reportError.isNotEmpty) errorBanner('Số liệu tin nhắn: $reportError', margin: const EdgeInsets.fromLTRB(12, 0, 12, 8)),
              // Kế hoạch hàng tuần, Kết quả (lượt xem, người xem…) giống Business Suite nằm ở màn Thông tin chi tiết.
              BsGroup(
                margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                children: [
                  ListTile(
                    leading: const BsIcon(Icons.bar_chart, color: Bs.green),
                    title: const Text('Kế hoạch hàng tuần & Kết quả'),
                    subtitle: const Text('Lượt xem, tương tác, nhắn tin, bài hàng đầu (giống Business Suite)'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => open(const InsightsScreen()),
                  ),
                ],
              ),
              _kpis(),
              _totals(dashTotals(pages.map((p) => p.id), stats, errors, now), pages.length),
              if (warn > 0 && loadingIds.isEmpty) errorBanner('$warn/${pages.length} Page cần chú ý', margin: const EdgeInsets.fromLTRB(12, 4, 12, 4)),
              SectionHeader('${metric.label} · 7 ngày'),
              _metricChips(),
              const SizedBox(height: 8),
              _trend(pages),
              if (pages.length > 1) ...[SectionHeader('So sánh các Page · ${metric.unit}'), _compare(pages)],
              const SectionHeader('Giờ đông khách'),
              _hours(),
              const SectionHeader('Từng Page'),
            ],
            for (final (i, p) in pages.indexed) FadeSlideIn(id: 'dash${p.id}', index: i, child: _card(p, now, i)),
          ],
        ),
      ),
    );
  }

  /// Dòng tổng đầu màn: bài lên lịch 24h tới, bình luận 24h, số Page cần chú ý.
  Widget _totals(DashTotals t, int total) {
    Widget cell(IconData icon, Color color, String value, String label) => Expanded(
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 4),
              Text(
                value,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: color),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: Bs.text2),
          ),
        ],
      ),
    );
    final partial = t.loadedPages < total ? ' (${t.loadedPages}/$total Page)' : '';
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 5),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
        child: Row(
          children: [
            cell(Icons.schedule, Bs.blue, '${t.scheduled24h}', 'bài lên lịch 24h tới$partial'),
            cell(Icons.mode_comment_outlined, Bs.cyan, '${t.comments24h}', 'bình luận 24h$partial'),
            cell(Icons.warning_amber_rounded, t.warnPages > 0 ? Bs.amberDark : Bs.green, '${t.warnPages}', 'Page cần chú ý'),
          ],
        ),
      ),
    );
  }

  Widget _row(IconData icon, Color color, String text, {VoidCallback? onTap}) => InkWell(
    onTap: onTap,
    borderRadius: Bs.radius,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14)),
          ),
          if (onTap != null) const Icon(Icons.chevron_right, size: 18, color: Bs.text3),
        ],
      ),
    ),
  );

  Widget _card(FbPage p, DateTime now, int index) {
    final s = stats[p.id];
    final m = report?.pages[p.id];
    final err = errors[p.id];
    final busy = loadingIds.contains(p.id);
    final alerts = pageAlerts(s, err, now);
    return Pressable(
      child: Card(
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        child: InkWell(
          onTap: () => open(PostsScreen(pageId: p.id)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: pageColor(index), width: 2)),
                      child: avatar(p.picture, p.name, r: 18),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            pageLabel(p, session.pages),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                          ),
                          if (s?.followers != null) Text('${s!.followers} người theo dõi', style: const TextStyle(fontSize: 12, color: Bs.text2)),
                        ],
                      ),
                    ),
                    if (busy)
                      const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    else if (err != null)
                      IconButton(tooltip: 'Tải lại Page này', icon: const Icon(Icons.refresh, size: 20), onPressed: () => loadOne(p)),
                    // Lên đơn Baostar cho Page này (tăng like / theo dõi), ghi là tài sản của tôi.
                    IconButton(
                      tooltip: 'Lên đơn Baostar cho Page',
                      icon: const Icon(Icons.rocket_launch_outlined, size: 20),
                      onPressed: () => openOwnOrder(context, page: p, links: [pageUrl(p)]),
                    ),
                  ],
                ),
                for (final a in alerts)
                  Container(
                    margin: const EdgeInsets.only(top: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(color: a.severe ? Bs.redSoft : Bs.amberSoft, borderRadius: Bs.radius),
                    child: Row(
                      children: [
                        Icon(
                          a.kind == AlertKind.token ? Icons.key_off_outlined : Icons.warning_amber_rounded,
                          size: 18,
                          color: a.severe ? Bs.red : Bs.amberDark,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(a.text, style: TextStyle(fontSize: 13, color: a.severe ? Bs.red : Bs.amberDark)),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 6),
                if (s == null && err == null) const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: LinearProgressIndicator(minHeight: 2)),
                if (s != null) ...[
                  _row(
                    Icons.schedule,
                    Bs.blue,
                    !s.scheduleKnown
                        ? 'Chưa đọc được bài hẹn giờ, kéo xuống để thử lại'
                        : s.scheduledCount == 0
                        ? 'Chưa có bài hẹn giờ nào (hẹn ở màn Đăng bài)'
                        : '${s.scheduledCount} bài đã lên lịch'
                              '${s.nextScheduled == null ? '' : ' · kế tiếp ${fmtWhen(s.nextScheduled!, now)} (${untilLabel(s.nextScheduled!, now)})'}',
                    onTap: () => open(PostsScreen(scheduled: true, pageId: p.id)),
                  ),
                  _row(
                    Icons.article_outlined,
                    Bs.green,
                    s.lastPublished == null
                        ? 'Chưa có bài đã đăng'
                        : 'Bài gần nhất: ${agoLabel(s.lastPublished!, now)}'
                              '${s.lastText.trim().isEmpty ? '' : ' · ${s.lastText.trim().replaceAll(RegExp(r'\s+'), ' ')}'}',
                    onTap: () => open(PostsScreen(pageId: p.id)),
                  ),
                  _row(Icons.mode_comment_outlined, Bs.cyan, '${s.comments24h} bình luận trong 24 giờ (5 bài gần nhất)'),
                ],
                if (report != null) _pageMsgs(m, index),
              ],
            ),
          ),
        ),
      ),
    );
  }


  Widget _box({required Widget child}) => BsGroup(padding: const EdgeInsets.fromLTRB(14, 14, 14, 12), children: [child]);

  /// Ba ô chỉ số 7 ngày (chỉ Page đang quản lý), có đường xu hướng; chạm để xem biểu đồ của chỉ số đó.
  Widget _kpis() {
    final r = report;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Row(
        children: [
          for (final (i, k) in Metric.values.indexed) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(
              child: Pressable(
                child: GestureDetector(
                  onTap: () => setState(() => metric = k),
                  child: AnimatedContainer(
                    duration: Motion.fast,
                    padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: k.grad, begin: Alignment.topLeft, end: Alignment.bottomRight),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: metric == k ? Bs.text.withValues(alpha: .55) : Colors.transparent, width: 2),
                      boxShadow: metric == k ? [BoxShadow(color: k.color.withValues(alpha: .35), blurRadius: 10, offset: const Offset(0, 4))] : const [],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(k.icon, size: 18, color: Colors.white),
                        const SizedBox(height: 6),
                        Text(
                          r == null ? '…' : '${r.total(k)}',
                          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: Colors.white),
                        ),
                        Text(
                          k.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: .92)),
                        ),
                        const SizedBox(height: 6),
                        SizedBox(
                          height: 22,
                          width: double.infinity,
                          child: r != null && r.hasDaily ? CustomPaint(painter: SparklinePainter(r.daySum(k), Colors.white)) : null,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _metricChips() => SizedBox(
    height: 36,
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      children: [
        for (final k in Metric.values)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: colorChip(k.label, k.color, metric == k, () => setState(() => metric = k)),
          ),
      ],
    ),
  );

  Widget _placeholder(String text) => SizedBox(
    height: 120,
    child: Center(
      child: report == null && reportError.isEmpty
          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
          : Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13, color: Bs.text2)),
    ),
  );

  /// Biểu đồ cột theo ngày của chỉ số đang chọn, mỗi cột chia màu theo Page.
  Widget _trend(List<FbPage> pages) {
    final r = report;
    if (r == null || !r.hasDaily) {
      return _box(child: _placeholder(r == null ? 'Chưa tải được số liệu.' : 'Máy chủ chưa có số liệu theo ngày. Kéo xuống để tải lại sau ít phút.'));
    }
    final sums = r.daySum(metric);
    final total = sums.fold(0, (a, b) => a + b);
    final peak = sums.reduce(max);
    final stacks = [
      for (var d = 0; d < r.days.length; d++) [for (final p in pages) r.pages[p.id]?.daily[metric]?[d] ?? 0],
    ];
    Widget stat(String v, String label) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            v,
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: metric.color),
          ),
          Text(label, style: const TextStyle(fontSize: 12, color: Bs.text2)),
        ],
      ),
    );
    return _box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              stat('$total', 'tổng 7 ngày'),
              stat((total / r.days.length).toStringAsFixed(total % r.days.length == 0 ? 0 : 1), 'trung bình/ngày'),
              stat('${sums.last}', 'hôm nay'),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 150,
            child: CustomPaint(
              painter: StackedBarsPainter(stacks, [for (var i = 0; i < pages.length; i++) pageColor(i)]),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              for (var d = 0; d < r.days.length; d++)
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        dayLabel(r.days[d]).$1,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: sums[d] == peak && peak > 0 ? FontWeight.w700 : FontWeight.w500,
                          color: d == r.days.length - 1 ? Bs.blue : Bs.text,
                        ),
                      ),
                      Text(dayLabel(r.days[d]).$2, style: const TextStyle(fontSize: 10, color: Bs.text3)),
                    ],
                  ),
                ),
            ],
          ),
          if (pages.length > 1) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                for (final (i, p) in pages.indexed)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(color: pageColor(i), borderRadius: BorderRadius.circular(3)),
                      ),
                      const SizedBox(width: 4),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 140),
                        child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Bs.text2)),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// Thanh ngang so sánh các Page theo chỉ số đang chọn (nhiều → ít), có đường xu hướng 7 ngày của từng Page.
  Widget _compare(List<FbPage> pages) {
    final r = report;
    if (r == null) return _box(child: _placeholder('Chưa tải được số liệu.'));
    final rows = [for (final (i, p) in pages.indexed) (i: i, p: p, v: r.pages[p.id]?.total[metric] ?? 0)]..sort((a, b) => b.v.compareTo(a.v));
    final top = rows.isEmpty ? 0 : rows.first.v;
    final all = r.total(metric);
    return _box(
      child: Column(
        children: [
          for (final x in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  avatar(x.p.picture, x.p.name, r: 13),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(x.p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                            ),
                            Text(
                              '${x.v}${all > 0 ? ' · ${(100 * x.v / all).round()}%' : ''}',
                              style: const TextStyle(fontSize: 12, color: Bs.text2),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: Container(
                            height: 8,
                            color: Bs.field,
                            alignment: Alignment.centerLeft,
                            child: FractionallySizedBox(
                              widthFactor: top == 0 ? 0 : x.v / top,
                              child: Container(color: pageColor(x.i)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (r.hasDaily) ...[
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 56,
                      height: 24,
                      child: CustomPaint(painter: SparklinePainter(r.pages[x.p.id]?.daily[metric] ?? List.filled(r.days.length, 0), pageColor(x.i))),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// Tin khách theo giờ trong ngày (7 ngày, Page đang quản lý).
  Widget _hours() {
    final r = report;
    if (r == null) return _box(child: _placeholder('Chưa tải được số liệu.'));
    final hours = r.hours;
    final top = hours.reduce(max);
    final busiest = top == 0 ? -1 : hours.indexOf(top);
    return _box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            busiest < 0 ? 'Chưa có tin khách trong 7 ngày' : 'Đông nhất: ${busiest}h–${busiest + 1}h ($top tin)',
            style: const TextStyle(fontSize: 13, color: Bs.text2),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 110,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var h = 0; h < 24; h++)
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Container(
                          height: top == 0 ? 2 : max(2, 88 * hours[h] / top),
                          margin: const EdgeInsets.symmetric(horizontal: 1.5),
                          decoration: BoxDecoration(
                            color: h == busiest ? Bs.blue : const Color(0xFF9EC2FF),
                            borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(h % 3 == 0 ? '$h' : '', style: const TextStyle(fontSize: 10, color: Bs.text2)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Dòng tin nhắn 7 ngày trong thẻ một Page: ba chỉ số + xu hướng của chỉ số đang chọn.
  Widget _pageMsgs(MsgStats? m, int index) {
    Widget n(Metric k) => Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(k.icon, size: 15, color: k.color),
          const SizedBox(width: 3),
          Text(
            '${m?.total[k] ?? 0}',
            style: TextStyle(fontSize: 14, fontWeight: metric == k ? FontWeight.w700 : FontWeight.w500, color: metric == k ? k.color : Bs.text),
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(height: 12),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      m == null ? 'Chưa có tin nhắn qua máy chủ bot 7 ngày qua' : 'Tin nhắn 7 ngày',
                      style: const TextStyle(fontSize: 12, color: Bs.text2),
                    ),
                    if (m != null) ...[const SizedBox(height: 4), Row(children: [for (final k in Metric.values) n(k)])],
                  ],
                ),
              ),
              if (m != null && m.daily[metric] != null)
                SizedBox(
                  width: 96,
                  height: 34,
                  child: CustomPaint(painter: SparklinePainter(m.daily[metric]!, pageColor(index))),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Đường xu hướng nhỏ có nền mờ phía dưới, chấm ở điểm cuối.
class SparklinePainter extends CustomPainter {
  SparklinePainter(this.values, this.color);
  final List<int> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final top = max(1, values.reduce(max));
    final pad = 3.0;
    Offset at(int i) => Offset(pad + (size.width - 2 * pad) * i / (values.length - 1), pad + (size.height - 2 * pad) * (1 - values[i] / top));
    final line = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < values.length; i++) {
      line.lineTo(at(i).dx, at(i).dy);
    }
    final area = Path.from(line)
      ..lineTo(at(values.length - 1).dx, size.height)
      ..lineTo(at(0).dx, size.height)
      ..close();
    canvas.drawPath(
      area,
      Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color.withValues(alpha: .35), color.withValues(alpha: 0)]).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(at(values.length - 1), 3, Paint()..color = color);
  }

  @override
  bool shouldRepaint(SparklinePainter old) => old.color != color || !_same(old.values, values);
}

/// Cột chồng theo ngày: mỗi cột là một ngày, mỗi đoạn là một Page; số tổng ghi trên đầu cột.
class StackedBarsPainter extends CustomPainter {
  StackedBarsPainter(this.stacks, this.colors);
  final List<List<int>> stacks; // [ngày][Page]
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    if (stacks.isEmpty) return;
    const labelH = 16.0;
    final sums = [for (final s in stacks) s.fold(0, (a, b) => a + b)];
    final top = max(1, sums.reduce(max));
    final chartH = size.height - labelH;
    final grid = Paint()
      ..color = Bs.divider
      ..strokeWidth = 1;
    for (final f in [0.0, .5, 1.0]) {
      final y = labelH + chartH * (1 - f);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final slot = size.width / stacks.length;
    final barW = min(28.0, slot * .6);
    for (var d = 0; d < stacks.length; d++) {
      final x = slot * d + (slot - barW) / 2;
      final h = chartH * sums[d] / top;
      if (h > 0) {
        canvas.save();
        canvas.clipRRect(RRect.fromRectAndCorners(Rect.fromLTWH(x, labelH + chartH - h, barW, h), topLeft: const Radius.circular(5), topRight: const Radius.circular(5)));
        var y = labelH + chartH;
        for (var p = 0; p < stacks[d].length; p++) {
          final seg = chartH * stacks[d][p] / top;
          if (seg <= 0) continue;
          canvas.drawRect(Rect.fromLTWH(x, y - seg, barW, seg), Paint()..color = colors[p % colors.length]);
          y -= seg;
        }
        canvas.restore();
      }
      final tp = TextPainter(
        text: TextSpan(
          text: '${sums[d]}',
          style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: sums[d] == 0 ? Bs.text3 : Bs.text),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(slot * d + (slot - tp.width) / 2, labelH + chartH - h - tp.height - 1));
      tp.dispose();
    }
  }

  @override
  bool shouldRepaint(StackedBarsPainter old) =>
      old.stacks.length != stacks.length || old.colors.length != colors.length || [for (var i = 0; i < stacks.length; i++) !_same(old.stacks[i], stacks[i])].any((x) => x);
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
