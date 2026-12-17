import 'package:flutter/material.dart';

import 'api.dart';
import 'main.dart';
import 'pageapi.dart';
import 'posts.dart';
import 'theme.dart';

/// Bảng tổng quan nhiều Page: lịch đăng, bài gần nhất, bình luận 24h, người theo dõi, cảnh báo.
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});
  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final stats = <String, PageStats>{};
  final errors = <String, Object>{};
  final loadingIds = <String>{};
  int _gen = 0; // lần tải: kết quả của lần tải cũ đến muộn thì bỏ

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final gen = ++_gen;
    final pages = List.of(session.pages);
    setState(() => loadingIds.addAll(pages.map((p) => p.id)));
    await runLimited(pages, 3, (p) => loadOne(p, gen));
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
      appBar: AppBar(title: const Text('Tổng quan các Page'), bottom: loadingBar(loadingIds.isNotEmpty)),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          padding: const EdgeInsets.only(top: 8, bottom: 24),
          children: [
            if (pages.isEmpty) const EmptyState(icon: Icons.storefront_outlined, text: 'Chưa có Page nào.'),
            if (pages.isNotEmpty) _totals(dashTotals(pages.map((p) => p.id), stats, errors, now), pages.length),
            if (pages.isNotEmpty && warn > 0 && loadingIds.isEmpty)
              errorBanner('$warn/${pages.length} Page cần chú ý', margin: const EdgeInsets.fromLTRB(12, 4, 12, 4)),
            for (final (i, p) in pages.indexed) FadeSlideIn(id: 'dash${p.id}', index: i, child: _card(p, now)),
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

  Widget _card(FbPage p, DateTime now) {
    final s = stats[p.id];
    final err = errors[p.id];
    final busy = loadingIds.contains(p.id);
    final alerts = pageAlerts(s, err, now);
    return Pressable(
      child: Card(
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        child: InkWell(
          onTap: () => open(const PostsScreen()),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    avatar(p.picture, p.name, r: 18),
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
                    s.scheduledCount == 0
                        ? 'Chưa có bài lên lịch'
                        : '${s.scheduledCount} bài đã lên lịch'
                              '${s.nextScheduled == null ? '' : ' · kế tiếp ${fmtWhen(s.nextScheduled!, now)} (${untilLabel(s.nextScheduled!, now)})'}',
                    onTap: () => open(const PostsScreen(scheduled: true)),
                  ),
                  _row(
                    Icons.article_outlined,
                    Bs.green,
                    s.lastPublished == null
                        ? 'Chưa có bài đã đăng'
                        : 'Bài gần nhất: ${agoLabel(s.lastPublished!, now)}'
                              '${s.lastText.trim().isEmpty ? '' : ' · ${s.lastText.trim().replaceAll(RegExp(r'\s+'), ' ')}'}',
                    onTap: () => open(const PostsScreen()),
                  ),
                  _row(Icons.mode_comment_outlined, Bs.cyan, '${s.comments24h} bình luận trong 24 giờ (5 bài gần nhất)'),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
