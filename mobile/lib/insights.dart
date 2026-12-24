import 'dart:math';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'botsettings.dart';
import 'dashboard.dart';
import 'inbox.dart' show hm;
import 'main.dart';
import 'msgbutton.dart' show adAccount;
import 'pageapi.dart' show publishPhotoStory;
import 'pageextra.dart' show publishVideoStory;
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
  'page_daily_follows_unique': 'Lượt theo dõi',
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

/// Đầu tuần (Chủ nhật 0 giờ) theo giờ máy, giống Kế hoạch hàng tuần của Business Suite.
DateTime weekStart(DateTime now) => DateTime(now.year, now.month, now.day).subtract(Duration(days: now.weekday % 7));

/// Điểm của bài để xếp "nội dung hàng đầu": lượt xem, Page không cho đọc lượt xem thì theo tương tác.
int postScore(PagePost p) => p.views >= 0 ? p.views : p.reactions + p.comments + p.shares;

/// Tỷ lệ phản hồi (%) của các cuộc trò chuyện bắt đầu trong ngày [from, to): đã có tin của Page trong 24 giờ / số cuộc. null = không có cuộc nào.
double? responseRate(List<int> started, List<int> replied, int from, int to) {
  var s = 0, r = 0;
  for (var i = from.clamp(0, started.length); i < to.clamp(0, started.length); i++) {
    s += started[i];
    r += i < replied.length ? replied[i] : 0;
  }
  return s == 0 ? null : r / s * 100;
}

/// Số ngày còn lại của tuần (tính cả hôm nay), như "Còn 6 ngày" của Business Suite.
int daysLeftInWeek(DateTime now) => 7 - now.weekday % 7;

/// Vạch "Mục tiêu hàng tuần" trên thanh kế hoạch: khoảng 2/3 số nhiệm vụ (Business Suite: 4/6).
int weeklyTarget(int tasks) => (tasks * 2 / 3).ceil().clamp(1, tasks);

/// Một nhiệm vụ của Kế hoạch hàng tuần. [known] = false: Facebook không cho app đọc số này.
/// [note]: dòng giải thích dưới tên nhiệm vụ (vd tỷ lệ phản hồi thật của tuần).
typedef PlanTask = ({String id, String title, int done, int goal, String unit, bool known, String note});
/// goal 0 = mục tiêu do Facebook đặt mà app không đọc được: không tính là xong hay chưa.
bool taskDone(PlanTask t) => t.known && t.goal > 0 && t.done >= t.goal;

/// Tỷ lệ phản hồi các cuộc trò chuyện bắt đầu trong tuần [from] từ msg_insights (mảng theo ngày 'days').
/// known = false khi chưa có số liệu nhắn tin; rate null = tuần đó không có cuộc nào (coi như đạt, như Business Suite).
({bool known, double? rate}) weekReply(Map<String, dynamic>? msg, DateTime from) {
  final days = msg?['days'];
  if (days is! List) return (known: false, rate: null);
  final a = dayKey(from), b = dayKey(from.add(const Duration(days: 7)));
  final idx = [for (var i = 0; i < days.length; i++) if ('${days[i]}'.compareTo(a) >= 0 && '${days[i]}'.compareTo(b) < 0) i];
  if (idx.isEmpty) return (known: false, rate: null);
  List<int> ints(Object? v) => [for (final x in (v is List ? v : const [])) (x as num? ?? 0).toInt()];
  return (known: true, rate: responseRate(ints(msg!['started']), ints(msg['replied']), idx.first, idx.last + 1));
}

String dayKey(DateTime t) => '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

/// 6 nhiệm vụ của tuần bắt đầu [from], theo thứ tự Business Suite. [ads] / [stories] null = không đọc được.
List<PlanTask> weekTasks({
  required DateTime from,
  required List<PagePost>? posts,
  List<DateTime>? ads,
  List<DateTime>? stories,
  bool? instagram,
  ({bool known, double? rate}) reply = (known: false, rate: null),
  required bool visited,
}) {
  final to = from.add(const Duration(days: 7));
  int inWeek(Iterable<DateTime> l) => l.where((t) => !t.isBefore(from) && t.isBefore(to)).length;
  return [
    (id: 'ad', title: 'Đăng một quảng cáo', done: inWeek(ads ?? const []), goal: 1, unit: 'quảng cáo', known: ads != null, note: ''),
    // Số bài mục tiêu do Facebook giao (Business Suite), Graph API không có chỗ đọc: chỉ đếm bài đã đăng.
    (
      id: 'post',
      title: 'Đăng bài viết trên Facebook',
      done: inWeek((posts ?? const []).map((p) => p.at)),
      goal: 0,
      unit: 'bài viết',
      known: posts != null,
      note: 'Đã đăng ${inWeek((posts ?? const []).map((p) => p.at))} bài · số bài mục tiêu do Facebook giao, xem trong Business Suite',
    ),
    (id: 'story', title: 'Đăng một tin trên Facebook', done: inWeek(stories ?? const []), goal: 1, unit: 'tin', known: stories != null, note: ''),
    (id: 'ig', title: 'Kết nối với Instagram', done: instagram == true ? 1 : 0, goal: 1, unit: '', known: instagram != null, note: ''),
    (
      id: 'reply',
      title: 'Duy trì tỷ lệ phản hồi từ 90%',
      done: reply.rate == null || reply.rate! >= 90 ? 1 : 0,
      goal: 1,
      unit: '',
      known: reply.known,
      // Chỉ tính cuộc trò chuyện bắt đầu trong tuần này, nên có thể khác số ở mục Nhắn tin (cả kỳ 7 / 28 ngày).
      note: reply.rate == null ? 'Tuần này chưa có cuộc trò chuyện mới' : 'Tuần này: ${reply.rate!.round()}%',
    ),
    (id: 'visit', title: 'Truy cập vào phần thông tin chi tiết', done: visited ? 1 : 0, goal: 1, unit: '', known: true, note: ''),
  ];
}

/// Một con số có so với kỳ trước.
typedef Change = ({int cur, int prev, double? pct});

class _Data {
  final Map<String, List<int>> daily = {};
  List<int> viewersRolling = const [];
  final errors = <String>[];
  List<PagePost> posts = const [];
  bool postsLoaded = false;
  bool? instagram; // null = không đọc được
  List<DateTime>? stories, ads; // tin / quảng cáo của Page (null = Facebook không cho đọc)
  Map<String, dynamic>? msgWeeks; // msg_insights 6 tuần cho lịch sử kế hoạch
  Set<String> visits = {}; // ngày đã mở màn này (lưu trên máy)
  DateTime updated = DateTime.now();
  Map<String, dynamic>? msg; // số liệu nhắn tin từ máy chủ bot (msg_insights)
  int pending = 0; // số lượt đọc còn chờ: phần nào về trước thì hiện trước
}

/// Thông tin chi tiết một Page, bố cục như Business Suite: tiêu đề lượt xem tăng/giảm, 4 ô tổng quan, nội dung hàng đầu,
/// Kế hoạch hàng tuần (thanh có vạch mục tiêu), Nhắn tin, Nội dung, Đối tượng, Đề xuất.
/// Số liệu Facebook: Page Insights. Nhắn tin: tự tính từ tin nhắn máy chủ bot đã lưu (Graph không còn cho lấy).
class InsightsScreen extends StatefulWidget {
  const InsightsScreen({super.key, this.page});
  final FbPage? page; // mở sẵn Page này (từ Chi tiết Page), null = Page đầu tiên
  @override
  State<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends State<InsightsScreen> {
  late FbPage? page = widget.page ?? session.pages.firstOrNull;
  int days = 28;
  _Data? data;
  bool loading = false, byViews = true;
  String error = '';
  int _gen = 0;
  // Số lần mở trước (theo Page + số ngày): mở lại hiện ngay số cũ, tải xong mới thay (không trắng màn hình mỗi lần vào).
  static final _last = <String, _Data>{};

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final p = page;
    if (p == null) return;
    final gen = ++_gen, n = days, key = '${p.id}|$n';
    final d = _Data(), old = _last[key];
    setState(() {
      loading = true;
      error = '';
      data = old ?? d; // chưa có số cũ: hiện ngay các mục, số nào về thì điền vào
    });
    final now = DateTime.now(), until = unixSeconds(now);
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
          // Lần tải lỗi hết (mất mạng) thì giữ số cũ đang hiện.
          if (old == null || d.daily.isNotEmpty) {
            data = d;
            _last[key] = d;
          }
        }
      });
    }

    await Future.wait([
      // Gọi từng chỉ số riêng: một chỉ số bị Meta bỏ thì các chỉ số khác vẫn hiện.
      for (final m in insightMetrics.keys)
        part(
          ins(m, 'day', 2 * n).then((r) => d.daily[m] = insightSeries(m, r)).catchError((Object e) {
            if (m != 'page_daily_follows_unique') d.errors.add('${insightMetrics[m]}: ${friendlyError(e)}');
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
        loadPagePosts(p, limit: 100)
            .then((l) => d.posts = l)
            .catchError((Object e) {
              d.errors.add('Bài viết: ${friendlyError(e)}');
              return const <PagePost>[];
            })
            .whenComplete(() => d.postsLoaded = true),
      ),
      part(fbGet('/${p.id}', p.token, {'fields': 'instagram_business_account'}).then((r) => d.instagram = r['instagram_business_account'] != null)),
      part(server('msg_insights', {'userToken': session.token, 'pageId': p.id, 'days': n}).then((r) => d.msg = r)),
      part(server('msg_insights', {'userToken': session.token, 'pageId': p.id, 'days': 21}).then((r) => d.msgWeeks = r)),
      part(_stories(p, now).then((l) => d.stories = l)),
      part(_ads(p, now).then((l) => d.ads = l)),
      part(_visit(p, now).then((v) => d.visits = v)),
    ]);
  }

  /// Tin (story) của Page trong 5 tuần qua. Facebook không cho đọc → lỗi (nhiệm vụ hiện "app chưa đọc được").
  Future<List<DateTime>> _stories(FbPage p, DateTime now) async {
    final r = await fbGet('/${p.id}/stories', p.token, {'since': '${unixSeconds(now.subtract(const Duration(days: 36)))}', 'limit': '100'});
    return [
      for (final j in (r['data'] as List? ?? const []).whereType<Map>())
        if (graphTime(j['creation_time'] ?? j['created_time']) case final t?) t,
    ];
  }

  /// Quảng cáo của Page (200 quảng cáo mới nhất của tài khoản quảng cáo app dùng, cần quyền ads_management).
  /// shortcut: không lọc theo ngày trên Facebook (không chắc edge /ads nhận lọc created_time), tài khoản có >200 quảng cáo thì tuần cũ có thể thiếu.
  Future<List<DateTime>> _ads(FbPage p, DateTime now) async {
    final act = await adAccount(session.token ?? '');
    final r = await fbGet('/$act/ads', session.token ?? '', {
      'fields': 'created_time,creative{effective_object_story_id,object_story_spec}',
      'limit': '200',
    });
    return [
      for (final j in (r['data'] as List? ?? const []).whereType<Map>())
        if ('${j['creative']?['effective_object_story_id'] ?? ''}'.startsWith('${p.id}_') || '${j['creative']?['object_story_spec']?['page_id'] ?? ''}' == p.id)
          if (DateTime.tryParse('${j['created_time']}')?.toLocal() case final t?) t,
    ];
  }

  /// Ghi hôm nay đã mở Thông tin chi tiết của Page (nhiệm vụ "Truy cập vào phần thông tin chi tiết"), giữ 60 ngày.
  Future<Set<String>> _visit(FbPage p, DateTime now) async {
    final prefs = await SharedPreferences.getInstance(), key = 'insightsVisits_${p.id}';
    final l = {...prefs.getStringList(key) ?? const <String>[], dayKey(now)}.toList()..sort();
    await prefs.setStringList(key, l.length > 60 ? l.sublist(l.length - 60) : l);
    return l.toSet();
  }

  Future<void> pickPage() async {
    final picked = await showPagePicker(context, pages: session.pages, initial: {?page?.id}, single: true, title: 'Xem số liệu Page');
    if (!mounted || picked == null || picked.isEmpty) return;
    setState(() => page = session.pages.firstWhere((p) => p.id == picked.first, orElse: () => page!));
    load();
  }

  void open(Widget w) => Navigator.push(context, MaterialPageRoute(builder: (_) => w));

  // ── Số liệu đã tính ──
  List<int> _shown(List<int>? l) => l == null ? const [] : (l.length > days ? l.sublist(l.length - days) : l);
  Change? _sum(_Data d, String m) => d.daily[m] == null || d.daily[m]!.isEmpty ? null : periodChange(d.daily[m]!, days);
  Change? _viewers(_Data d) => d.viewersRolling.isNotEmpty ? uniqueChange(d.viewersRolling, days) : _sum(d, 'page_total_media_view_unique');

  /// Lượt theo dõi mới: page_daily_follows_unique nếu Facebook còn trả, không thì chênh lệch tổng người theo dõi.
  (Change, List<int>)? _follows(_Data d) {
    final daily = d.daily['page_daily_follows_unique'];
    if (daily != null && daily.isNotEmpty) return (periodChange(daily, days), _shown(daily));
    final total = d.daily['page_follows'];
    if (total == null || total.length < 2) return null;
    final diffs = [for (var i = 1; i < total.length; i++) max(0, total[i] - total[i - 1])];
    return (periodChange(total, days, total: true), _shown(diffs));
  }

  List<int> _msgList(_Data d, String k) => [for (final x in (d.msg?[k] as List? ?? const [])) (x as num? ?? 0).toInt()];
  Change? _msgSum(_Data d, String k) => d.msg == null ? null : periodChange(_msgList(d, k), days);
  Change? _contacts(_Data d) {
    final m = d.msg;
    if (m == null) return null;
    final cur = (m['contactsCur'] as num? ?? 0).toInt(), prev = (m['contactsPrev'] as num? ?? 0).toInt();
    return (cur: cur, prev: prev, pct: prev == 0 ? null : (cur - prev) / prev * 100);
  }

  ({double? cur, double? prev})? _rate(_Data d) {
    if (d.msg == null) return null;
    final s = _msgList(d, 'started'), r = _msgList(d, 'replied'), n2 = s.length;
    return (cur: responseRate(s, r, n2 - days, n2), prev: responseRate(s, r, n2 - 2 * days, n2 - days));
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
                        Pressable(child: SegmentedButton<int>(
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
                        )),
                      ],
                    ),
                  ),
                  if (error.isNotEmpty) errorBanner(error),
                  if (d != null) ...[
                    _headline(d),
                    _overview(d),
                    SectionHeader('Nội dung hàng đầu theo ${byViews ? 'lượt xem' : 'lượt tương tác'}'),
                    _top(d),
                    const SectionHeader('Kế hoạch hàng tuần'),
                    _plan(d),
                    const SectionHeader('Lịch sử kế hoạch'),
                    _history(d),
                    const SectionHeader('Nhắn tin'),
                    _messaging(d),
                    const SectionHeader('Nội dung'),
                    _card([
                      _row('Lượt xem', _sum(d, 'page_media_view'), _shown(d.daily['page_media_view'])),
                      _row('Lượt tương tác với nội dung', _sum(d, 'page_post_engagements'), _shown(d.daily['page_post_engagements'])),
                      _row(
                        'Lượt click vào liên kết',
                        _sum(d, 'page_consumptions_by_consumption_type'),
                        _shown(d.daily['page_consumptions_by_consumption_type']),
                      ),
                    ], d),
                    const SectionHeader('Đối tượng'),
                    _card([
                      _row('Lượt theo dõi', _follows(d)?.$1, _follows(d)?.$2 ?? const []),
                      _row('Người xem', _viewers(d), _shown(d.daily['page_total_media_view_unique'])),
                    ], d),
                    ..._tips(d),
                    if (d.errors.isNotEmpty && d.pending == 0)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                        child: Text(
                          'Facebook không trả: ${d.errors.join(' · ')}${d.daily.isEmpty ? '. Nếu báo thiếu quyền: Cài đặt › Đăng xuất rồi đăng nhập Facebook lại.' : ''}',
                          style: const TextStyle(fontSize: 12, color: Bs.text2),
                        ),
                      ),
                  ],
                ],
              ),
            ),
    );
  }

  static String _pct(double p) => '${p.abs().toStringAsFixed(1).replaceAll('.', ',').replaceAll(RegExp(r',0$'), '')}%';

  Widget _delta(double? pct, {double size = 13}) => pct == null
      ? const SizedBox.shrink()
      : Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(pct >= 0 ? Icons.arrow_upward : Icons.arrow_downward, size: size + 2, color: pct >= 0 ? Bs.green : Bs.red),
            Text(
              _pct(pct),
              style: TextStyle(fontSize: size, fontWeight: FontWeight.w600, color: pct >= 0 ? Bs.green : Bs.red),
            ),
          ],
        );

  Widget _headline(_Data d) {
    final v = _sum(d, 'page_media_view');
    final pct = v?.pct;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Text.rich(
        TextSpan(
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Bs.text),
          children: v == null
              ? [TextSpan(text: d.pending > 0 ? 'Đang đọc số liệu…' : 'Chưa có số lượt xem')]
              : pct == null
              ? [TextSpan(text: '${compactCount(v.cur)} lượt xem trên Facebook trong $days ngày qua')]
              : [
                  TextSpan(text: 'Lượt xem trên Facebook đã ${pct >= 0 ? 'tăng' : 'giảm'} '),
                  TextSpan(
                    text: _pct(pct),
                    style: TextStyle(color: pct >= 0 ? Bs.green : Bs.red),
                  ),
                  TextSpan(text: ' trong $days ngày qua'),
                ],
        ),
        textAlign: TextAlign.center,
      ),
    );
  }

  Widget _tile(String title, Change? c, List<int> line, Color color) => Container(
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
    decoration: BoxDecoration(
      color: Bs.surface,
      borderRadius: Bs.radius,
      border: Border.all(color: Bs.divider),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 36,
          child: Text(title, maxLines: 2, style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
        SizedBox(
          height: 34,
          child: line.length > 1 ? CustomPaint(size: Size.infinite, painter: SparklinePainter(line, color)) : null,
        ),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            children: [
              Text(c == null ? '–' : compactCount(c.cur), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
              const SizedBox(width: 6),
              _delta(c?.pct),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _overview(_Data d) {
    final f = _follows(d);
    final tiles = [
      _tile('Lượt xem', _sum(d, 'page_media_view'), _shown(d.daily['page_media_view']), Bs.blue),
      _tile('Lượt tương tác với nội dung', _sum(d, 'page_post_engagements'), _shown(d.daily['page_post_engagements']), Bs.blue),
      _tile('Người liên hệ nhắn tin', _contacts(d), _shown(_msgList(d, 'contacts')), Bs.blue),
      _tile('Lượt theo dõi', f?.$1, f?.$2 ?? const [], Bs.blue),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        children: [
          for (var i = 0; i < tiles.length; i += 2)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(child: tiles[i]),
                  const SizedBox(width: 8),
                  Expanded(child: tiles[i + 1]),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _top(_Data d) {
    final from = DateTime.now().subtract(Duration(days: days));
    int score(PagePost x) => byViews ? postScore(x) : x.reactions + x.comments + x.shares;
    final list = d.posts.where((x) => x.at.isAfter(from)).toList()..sort((a, b) => score(b).compareTo(score(a)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Wrap(
            spacing: 8,
            children: [
              for (final (v, t) in [(true, 'Lượt xem'), (false, 'Lượt tương tác')])
                ChoiceChip(label: Text(t), selected: byViews == v, onSelected: (_) => setState(() => byViews = v)),
            ],
          ),
        ),
        if (!d.postsLoaded)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Đang tải bài viết…', style: TextStyle(color: Bs.text2)),
          )
        else if (list.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Chưa có bài nào trong khoảng thời gian này.', style: TextStyle(color: Bs.text2)),
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
              children: [for (final x in list.take(6)) _postTile(x, score(x))],
            ),
          ),
      ],
    );
  }

  Widget _postTile(PagePost x, int n) => InkWell(
    borderRadius: BorderRadius.circular(8),
    onTap: () => launchUrl(Uri.parse(x.link), mode: LaunchMode.externalApplication),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Stack(
        fit: StackFit.expand,
        children: [
          x.picture.isEmpty
              ? Container(
                  color: Bs.bg,
                  padding: const EdgeInsets.all(6),
                  child: Text(x.message, maxLines: 5, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                )
              : Image.network(
                  x.picture,
                  fit: BoxFit.cover,
                  cacheWidth: (MediaQuery.sizeOf(context).width / 2 * MediaQuery.devicePixelRatioOf(context)).round(), // ô lưới 3 cột
                  errorBuilder: (_, _, _) => const Icon(Icons.image_outlined, color: Bs.text2),
                ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
              child: Text(compactCount(n), style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      ),
    ),
  );

  List<PlanTask> _tasksFor(_Data d, DateTime from, {required bool current}) => weekTasks(
    from: from,
    posts: d.postsLoaded && d.errors.every((e) => !e.startsWith('Bài viết')) ? d.posts : null,
    ads: d.ads,
    stories: d.stories,
    instagram: current ? d.instagram : null, // trạng thái Instagram các tuần trước không đọc được
    reply: weekReply(d.msgWeeks ?? d.msg, from),
    visited: d.visits.any((k) => k.compareTo(dayKey(from)) >= 0 && k.compareTo(dayKey(from.add(const Duration(days: 7)))) < 0),
  );

  /// Nút làm nhanh của nhiệm vụ chưa xong.
  (String, VoidCallback)? _action(PlanTask t) {
    final id = Uri.encodeComponent(page?.id ?? '');
    void web(String u) => launchUrl(Uri.parse(u), mode: LaunchMode.externalApplication);
    return switch (t.id) {
      'ad' => ('Tạo quảng cáo', () => web('https://adsmanager.facebook.com/adsmanager/manage/campaigns')),
      'post' => ('Tạo bài viết', () => open(PostScreen(page: page))),
      'story' => ('Tạo tin', postStory),
      'ig' => ('Kết nối tài khoản', () => web('https://business.facebook.com/latest/settings/instagram_account?asset_id=$id')),
      'reply' => ('Cài trả lời tự động', () => open(const BotSettingsScreen())),
      _ => null,
    };
  }

  /// Đăng tin ngay từ app, xong thì tải lại để nhiệm vụ "Đăng một tin" cập nhật.
  Future<void> postStory() async {
    final p = page;
    if (p != null && await pickAndPostStory(context, p) && mounted) load();
  }

  Widget _taskRow(PlanTask t) {
    final ok = taskDone(t), act = _action(t);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(ok ? Icons.check_circle : Icons.radio_button_unchecked, size: 22, color: ok ? Bs.green : Bs.text3),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                if (t.known && t.note.isNotEmpty) Text(t.note, style: const TextStyle(fontSize: 12, color: Bs.text2)),
                if (!t.known)
                  const Text('Facebook chưa cho app đọc số này', style: TextStyle(fontSize: 12, color: Bs.text3))
                else if (!ok && t.unit.isNotEmpty && t.goal > 0) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Text('${t.done}/${t.goal} ${t.unit}', style: const TextStyle(fontSize: 12, color: Bs.text2)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: LinearProgressIndicator(value: (t.done / t.goal).clamp(0, 1).toDouble(), minHeight: 5, color: Bs.blue, backgroundColor: Bs.bg),
                      ),
                    ],
                  ),
                ] else if (!ok && t.goal > 0)
                  const Text('Đã hoàn tất 0/1', style: TextStyle(fontSize: 12, color: Bs.text2)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (ok)
            const BsTag('✓ Đã hoàn tất', color: Bs.greenDark, bg: Bs.greenSoft)
          else if (act != null)
            OutlinedButton(
              style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 10)),
              onPressed: act.$2,
              child: Text(act.$1, style: const TextStyle(fontSize: 13)),
            ),
        ],
      ),
    );
  }

  Widget _plan(_Data d) {
    final now = DateTime.now(), from = weekStart(now);
    final tasks = _tasksFor(d, from, current: true);
    final done = tasks.where(taskDone).length, target = weeklyTarget(tasks.length);
    return BsGroup(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      children: [
        Row(
          children: [
            const Flexible(child: Text('Kế hoạch hàng tuần', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
            const SizedBox(width: 8),
            BsTag('Còn ${daysLeftInWeek(now)} ngày', color: Bs.text, bg: Bs.bg),
          ],
        ),
        Text('Hãy hoàn thành ít nhất $target nhiệm vụ để hoàn tất kế hoạch này.', style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (_, box) {
            final x = box.maxWidth * target / tasks.length;
            return SizedBox(
              height: 52,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 6,
                    child: LinearProgressIndicator(value: done / tasks.length, minHeight: 14, color: Bs.green, backgroundColor: Bs.bg),
                  ),
                  Positioned(
                    left: x - 1,
                    top: 0,
                    child: Container(width: 2, height: 26, color: Bs.text),
                  ),
                  Positioned(left: 0, top: 30, child: Text('Đã hoàn tất $done/${tasks.length} nhiệm vụ', style: const TextStyle(fontSize: 13))),
                  Positioned(
                    left: min(x - 50, box.maxWidth - 130),
                    top: 30,
                    child: const BsTag('Mục tiêu hàng tuần', color: Bs.text, bg: Bs.bg),
                  ),
                ],
              ),
            );
          },
        ),
        Text('Lần cập nhật gần đây nhất: ${hm(d.updated)}${d.pending > 0 ? ' · đang tải…' : ''}', style: const TextStyle(fontSize: 12, color: Bs.text3)),
        const Divider(height: 16),
        for (final t in tasks) _taskRow(t),
      ],
    );
  }

  /// Lịch sử kế hoạch: 4 tuần trước, mỗi tuần một dòng mở ra xem từng nhiệm vụ.
  Widget _history(_Data d) {
    final cur = weekStart(DateTime.now());
    String day(DateTime t) => '${t.weekday == 7 ? 'CN' : 'T${t.weekday + 1}'}, ${t.day}/${t.month}';
    return BsGroup(
      children: [
        for (var i = 1; i <= 4; i++)
          Builder(
            builder: (_) {
              final from = DateTime(cur.year, cur.month, cur.day - 7 * i), tasks = _tasksFor(d, from, current: false);
              final done = tasks.where(taskDone).length;
              return ExpansionTile(
                title: Text('${day(from)} - ${day(from.add(const Duration(days: 6)))}', style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Row(
                  children: [
                    Text('$done/${tasks.length} nhiệm vụ  '),
                    Expanded(child: LinearProgressIndicator(value: done / tasks.length, minHeight: 5, color: Bs.blue, backgroundColor: Bs.bg)),
                  ],
                ),
                childrenPadding: const EdgeInsets.only(bottom: 10),
                children: [
                  SizedBox(
                    height: MediaQuery.textScalerOf(context).scale(92),
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      children: [
                        for (final t in tasks)
                          Container(
                            width: 150,
                            margin: const EdgeInsets.only(right: 8),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(border: Border.all(color: Bs.divider), borderRadius: Bs.radius),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(t.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                                const Spacer(),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(!t.known ? '—' : t.goal > 0 ? '${t.done}/${t.goal}' : '${t.done}', maxLines: 1, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                                    ),
                                    taskDone(t)
                                        ? const BsTag('Đã hoàn tất', color: Bs.greenDark, bg: Bs.greenSoft)
                                        : BsTag(t.known && t.goal > 0 ? 'Chưa hoàn tất' : 'Không rõ', color: Bs.text2, bg: Bs.bg),
                                  ],
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
      ],
    );
  }

  Widget _messaging(_Data d) {
    final r = _rate(d);
    return _card(
      [
        _row('Người liên hệ nhắn tin', _contacts(d), _shown(_msgList(d, 'contacts'))),
        _row(
          'Tỷ lệ phản hồi ($days ngày)',
          null,
          const [],
          text: r?.cur == null ? '–' : _pct(r!.cur!),
          pct: r?.cur != null && r?.prev != null && r!.prev! > 0 ? (r.cur! - r.prev!) / r.prev! * 100 : null,
        ),
        _row('Lượt bắt đầu cuộc trò chuyện', _msgSum(d, 'started'), _shown(_msgList(d, 'started'))),
      ],
      d,
      note: d.msg == null && d.pending == 0 ? 'Chưa đọc được tin nhắn từ máy chủ bot.' : 'Tính từ tin nhắn máy chủ bot đã nhận (Page đã kết nối bot).',
    );
  }

  Widget _card(List<Widget> rows, _Data d, {String? note}) => BsGroup(
    padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
    children: [
      ...rows,
      if (note != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(note, style: const TextStyle(fontSize: 11, color: Bs.text2)),
        ),
    ],
  );

  Widget _row(String title, Change? c, List<int> line, {String? text, double? pct}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      children: [
        Expanded(flex: 5, child: Text(title, style: const TextStyle(fontSize: 15))),
        SizedBox(width: 90, height: 34, child: line.length > 1 ? CustomPaint(painter: SparklinePainter(line, Bs.blue)) : null),
        const SizedBox(width: 10),
        SizedBox(
          width: 76,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(text ?? (c == null ? '–' : compactCount(c.cur)), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              _delta(pct ?? c?.pct, size: 12),
            ],
          ),
        ),
      ],
    ),
  );

  List<Widget> _tips(_Data d) {
    final eng = _sum(d, 'page_post_engagements'), rate = _rate(d)?.cur;
    final tips = <(IconData, String, String, VoidCallback)>[
      if (eng?.pct != null)
        (
          Icons.auto_graph,
          'Lượt tương tác với nội dung của bạn ${eng!.pct! >= 0 ? 'tăng' : 'giảm'} ${_pct(eng.pct!)} trong $days ngày qua.',
          'Đăng bài mới',
          () => open(PostScreen(page: page)),
        ),
      if (rate != null && rate < 90)
        (
          Icons.forum_outlined,
          'Tỷ lệ phản hồi tin nhắn ${_pct(rate)}: bật trả lời tự động để không bỏ sót khách.',
          'Cài đặt bot',
          () => open(const BotSettingsScreen()),
        ),
    ];
    if (tips.isEmpty) return const [];
    return [
      const SectionHeader('Đề xuất'),
      SizedBox(
        height: 150,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          itemCount: tips.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (_, i) {
            final t = tips[i];
            return Container(
              width: 280,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Bs.surface,
                borderRadius: Bs.radius,
                border: Border.all(color: Bs.divider),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      BsIcon(t.$1, color: Bs.green),
                      const SizedBox(width: 10),
                      Expanded(child: Text(t.$2, maxLines: 4, overflow: TextOverflow.ellipsis)),
                    ],
                  ),
                  const Spacer(),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(onPressed: t.$4, child: Text(t.$3)),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    ];
  }
}

/// Chọn ảnh hoặc video trong máy rồi đăng thành tin (story) của Page, hiện 24 giờ. Trả true khi đăng xong.
Future<bool> pickAndPostStory(BuildContext context, FbPage p) async {
  final video = await showModalBottomSheet<bool>(
    context: context,
    builder: (c) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(leading: const Icon(Icons.photo_outlined), title: const Text('Tin ảnh'), onTap: () => Navigator.pop(c, false)),
          ListTile(leading: const Icon(Icons.videocam_outlined), title: const Text('Tin video'), subtitle: const Text('Video dọc, 3–60 giây'), onTap: () => Navigator.pop(c, true)),
        ],
      ),
    ),
  );
  if (video == null || !context.mounted) return false;
  final f = video
      ? await ImagePicker().pickVideo(source: ImageSource.gallery, maxDuration: const Duration(seconds: 60))
      : await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 90, maxWidth: 1440);
  if (f == null || !context.mounted) return false;
  final ok = await bsDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Đăng tin lên ${p.name}?'),
      content: Text('${video ? 'Video' : 'Ảnh'} đã chọn sẽ lên tin của Page ngay, hiện 24 giờ.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Đăng tin')),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  final msg = ScaffoldMessenger.of(context);
  msg.showSnackBar(const SnackBar(content: Text('Đang đăng tin…'), duration: Duration(minutes: 15)));
  try {
    final bytes = await f.readAsBytes();
    video ? await publishVideoStory(p, bytes) : await publishPhotoStory(p, bytes, f.name);
    msg
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(video ? 'Đã gửi tin video, Facebook xử lý vài phút rồi tin mới hiện.' : 'Đã đăng tin lên Page.')));
    return true;
  } catch (e) {
    msg
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text('Chưa đăng được tin: ${friendlyError(e)}')));
    return false;
  }
}
