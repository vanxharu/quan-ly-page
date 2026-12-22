// Số liệu từng Page cho màn Tài sản của tôi: thẻ Page (2 dòng số) và màn Chi tiết Page (4 nhóm).
// Theo dõi / thích / sao đọc từ Graph; ▲▼ so với hôm qua nhờ ảnh chụp số mỗi ngày lưu trên máy (Graph không trả
// lượt thích theo ngày). Tăng theo dõi trong tháng lấy từ Page Insights (page_follows), không được thì từ ảnh chụp.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'assets.dart';
import 'baostar.dart';
import 'cloud.dart';
import 'inbox.dart' show convsFromCache;
import 'insights.dart' show InsightsScreen, dayKey, pickAndPostStory, insightSeries, responseRate;
import 'main.dart';
import 'msgbutton.dart' show serverScheduleRows;
import 'orderdetail.dart' show OrderDetailScreen;
import 'pageapi.dart' show isTokenError, serverScheduledAt;
import 'pageextra.dart';
import 'posts.dart' show compactCount;
import 'theme.dart';

const orange = Color(0xFFF57C00); // tin chưa đọc (Văn chọn màu cam)

/// Số liệu một Page. null = Facebook không trả / chưa có.
class PageNums {
  int? followers, fans, ratings, followDay, fanDay, followMonth;
  double? stars;
  String error = '';
  bool tokenBad = false;
  int schedErr = 0; // bài hẹn máy chủ đăng lỗi
}

/// Ghi số hôm nay vào [hist] (ngày → [theo dõi, thích], giữ 40 ngày) rồi tính chênh lệch với ngày gần nhất trước hôm nay,
/// và tăng theo dõi trong tháng (so với ngày cuối tháng trước, chưa có thì ngày sớm nhất trong tháng).
({int? followDay, int? fanDay, int? followMonth}) snapshotDeltas(
  Map<String, dynamic> hist,
  DateTime now,
  int? followers,
  int? fans,
) {
  final today = dayKey(now), monthStart = dayKey(DateTime(now.year, now.month));
  hist[today] = [followers, fans];
  final days = hist.keys.toList()..sort();
  while (days.length > 40) {
    hist.remove(days.removeAt(0));
  }
  int? at(String d, int i) => (hist[d] is List && (hist[d] as List).length > i)
      ? ((hist[d] as List)[i] as num?)?.toInt()
      : null;
  int? diff(int? cur, int? old) =>
      cur == null || old == null ? null : cur - old;
  final before = days.where((d) => d.compareTo(today) < 0).toList();
  final y = before.isEmpty ? null : before.last;
  final base =
      before.where((d) => d.compareTo(monthStart) < 0).lastOrNull ??
      days.where((d) => d.compareTo(monthStart) >= 0 && d != today).firstOrNull;
  return (
    followDay: y == null ? null : diff(followers, at(y, 0)),
    fanDay: y == null ? null : diff(fans, at(y, 1)),
    followMonth: base == null ? null : diff(followers, at(base, 0)),
  );
}

/// Tải số liệu thẻ của một Page. Không ném lỗi: lỗi ghi vào [PageNums.error] / [PageNums.tokenBad].
Future<PageNums> loadPageNums(FbPage p, {DateTime? now}) async {
  final n = PageNums(), t = now ?? DateTime.now();
  try {
    final r = await fbGet('/${p.id}', p.token, {
      'fields': 'followers_count,fan_count,overall_star_rating,rating_count',
    });
    n.followers = (r['followers_count'] as num?)?.toInt();
    n.fans = (r['fan_count'] as num?)?.toInt();
    n.stars = (r['overall_star_rating'] as num?)?.toDouble();
    n.ratings = (r['rating_count'] as num?)?.toInt();
    n.schedErr = await serverScheduleRows(session.token ?? '')
        .then((l) => l.where((x) => '${x['page_id']}' == p.id && x['status'] == 'error').length)
        .catchError((_) => 0);
  } catch (e) {
    n.tokenBad = isTokenError(e);
    n.error = friendlyError(e);
    return n;
  }
  try {
    final prefs = await SharedPreferences.getInstance(),
        key = 'pageSnap_${p.id}';
    final hist = Map<String, dynamic>.from(
      jsonDecode(prefs.getString(key) ?? '{}') as Map,
    );
    final d = snapshotDeltas(hist, t, n.followers, n.fans);
    await prefs.setString(key, jsonEncode(hist));
    n
      ..followDay = d.followDay
      ..fanDay = d.fanDay
      ..followMonth = d.followMonth;
  } catch (_) {}
  try {
    // page_follows (period day) = tổng người theo dõi mỗi ngày, từ ngày cuối tháng trước đến nay.
    final since = DateTime(t.year, t.month).subtract(const Duration(days: 1));
    final s = insightSeries(
      'page_follows',
      await fbGet('/${p.id}/insights', p.token, {
        'metric': 'page_follows',
        'period': 'day',
        'since': '${unixSeconds(since)}',
        'until': '${unixSeconds(t)}',
      }),
    );
    if (s.length >= 2) {
      n.followMonth = s.last - s.first;
      n.followDay ??= s.last - s[s.length - 2];
    }
  } catch (_) {}
  return n;
}

/// Đơn tài sản đã lên cho Page (mới nhất trước).
List<Map> ownOrdersOf(FbPage p) => [
  for (final o in Cloud.items('orders'))
    if (isOwnOrder(o) && '${o['pageKey'] ?? ''}' == p.id) o,
]..sort((a, b) => ((b['at'] ?? 0) as num).compareTo((a['at'] ?? 0) as num));
bool orderRunning(Map o) => o['status'] == 'new' || o['status'] == 'shipping';

/// Số hội thoại chưa đọc theo Page, từ danh sách hộp thư lưu trên máy.
Future<Map<String, int>> unreadByPage() async {
  final raw = (await SharedPreferences.getInstance()).getString('convCache');
  final convs = raw == null
      ? null
      : convsFromCache(raw, {for (final p in session.allPages) p.id: p});
  final out = <String, int>{};
  for (final c in convs ?? const []) {
    if (c.unread > 0) out[c.page.id] = (out[c.page.id] ?? 0) + 1;
  }
  return out;
}

String _num(int? v) => v == null ? '—' : compactCount(v);

/// ▲12 xanh / ▼3 đỏ / không đổi thì không hiện.
Widget delta(int? d, {double size = 12}) => d == null || d == 0
    ? const SizedBox.shrink()
    : Text(
        ' ${d > 0 ? '▲' : '▼'}${compactCount(d.abs())}',
        style: TextStyle(
          fontSize: size,
          fontWeight: FontWeight.w700,
          color: d > 0 ? Bs.green : Bs.red,
        ),
      );

/// Trạng thái Page: chữ + màu (token hết hạn đỏ, lỗi khác vàng, ổn xanh).
(String, Color) pageState(PageNums? n) => n == null
    ? ('Đang tải…', Bs.text3)
    : n.tokenBad
    ? ('Token hết hạn', Bs.red)
    : n.schedErr > 0
    ? ('${n.schedErr} bài hẹn đăng lỗi', Bs.red)
    : n.error.isNotEmpty
    ? ('Lỗi tải số liệu', Bs.amberDark)
    : ('Hoạt động tốt', Bs.green);

/// 2 dòng số liệu dưới tên Page trên thẻ.
Widget pageNumsLines(FbPage p, PageNums? n, int unread) {
  const s = TextStyle(fontSize: 12.5, color: Bs.text2),
      b = TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w700,
        color: Bs.text,
      );
  Widget item(IconData i, String v, String label, [int? d]) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(i, size: 14, color: Bs.text2),
      Text(' $v', style: b),
      Text(' $label', style: s),
      delta(d),
    ],
  );
  final running = ownOrdersOf(p).where(orderRunning).length;
  final (state, stateColor) = pageState(n);
  return Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 14,
          runSpacing: 4,
          children: [
            item(
              Icons.people_alt_outlined,
              _num(n?.followers),
              'follow',
              n?.followDay,
            ),
            item(Icons.thumb_up_alt_outlined, _num(n?.fans), 'like', n?.fanDay),
            item(
              Icons.star_rounded,
              n?.stars == null
                  ? '—'
                  : n!.stars!.toStringAsFixed(1).replaceAll('.', ','),
              n?.ratings == null ? 'sao' : 'sao (${compactCount(n!.ratings!)})',
            ),
          ],
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              n?.followMonth == null
                  ? 'Tháng này: —'
                  : 'Tháng này ${n!.followMonth! >= 0 ? '+' : ''}${compactCount(n.followMonth!)} follow',
              style: s,
            ),
            const Text('·', style: s),
            Text('$running đơn đang chạy', style: s),
            const Text('·', style: s),
            Text(
              '$unread tin chưa đọc',
              style: unread > 0
                  ? const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: orange,
                    )
                  : s,
            ),
            const Text('·', style: s),
            Text(
              state,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: stateColor,
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

// ── Màn Chi tiết Page ──

class PageDetailScreen extends StatefulWidget {
  const PageDetailScreen({
    super.key,
    required this.page,
    this.nums,
    this.unread = 0,
  });
  final FbPage page;
  final PageNums? nums;
  final int unread;
  @override
  State<PageDetailScreen> createState() => _PageDetailScreenState();
}

class _PageDetailScreenState extends State<PageDetailScreen> {
  PageNums? nums;
  List<PagePost>? posts;
  List<DateTime>? scheduled; // giờ các bài đã hẹn (lịch máy chủ)
  Map<String, dynamic>? msg;
  List<Review>? reviews;
  ({List<AdWeek> ads, String currency})? ads;
  List<Reel>? reels;
  List<Tagged>? tagged;
  List<Live>? lives;
  Uint8List? newPic; // ảnh đại diện vừa đổi: hiện ngay ở đầu trang (link ảnh cũ Facebook còn giữ một lúc)
  String postErr = '', msgErr = '', reviewErr = '', adsErr = '', reelErr = '', taggedErr = '', liveErr = '';

  FbPage get p => widget.page;

  /// Lỗi một khối: Facebook từ chối (thiếu quyền / không hỗ trợ) thì nói rõ bằng tiếng Việt thay cho lời Facebook tiếng Anh.
  static String sectionError(Object e, String what) =>
      e is ApiError && !e.tokenExpired && const {3, 10, 100, 200}.contains(e.code)
          ? 'Facebook chưa cho app đọc $what của Page này (mã ${e.code}).'
          : friendlyError(e);

  // Lần mở trước của từng Page: mở lại hiện ngay các khối cũ, số mới về thì thay từng khối (mất mạng vẫn thấy số cũ).
  static final _memo = <String, List<Object?>>{};

  @override
  void initState() {
    super.initState();
    nums = widget.nums;
    if (_memo[p.id] case [final List<PagePost>? a, final List<DateTime>? b, final Map<String, dynamic>? c, final List<Review>? d, final ({List<AdWeek> ads, String currency})? e, final List<Reel>? f, final List<Tagged>? g, final List<Live>? h]) {
      posts = a;
      scheduled = b;
      msg = c;
      reviews = d;
      ads = e;
      reels = f;
      tagged = g;
      lives = h;
    }
    load();
  }

  @override
  void dispose() {
    _memo[p.id] = [posts, scheduled, msg, reviews, ads, reels, tagged, lives];
    super.dispose();
  }

  Future<void> load() async {
    await Future.wait([
      loadPageNums(p).then((n) => mounted ? setState(() => nums = n) : null),
      serverScheduledAt(p.id)
          .then((l) => mounted ? setState(() => scheduled = l ?? scheduled) : null),
      loadPagePosts(p, limit: 30)
          .then((l) => mounted ? setState(() => posts = l) : null)
          .catchError(
            (Object e) =>
                mounted ? setState(() => postErr = friendlyError(e)) : null,
          ),
      loadReviews(p)
          .then((l) => mounted ? setState(() => reviews = l) : null)
          .catchError((Object e) => mounted ? setState(() => reviewErr = sectionError(e, 'đánh giá')) : null),
      loadReels(p)
          .then((l) => mounted ? setState(() => reels = l) : null)
          .catchError((Object e) => mounted ? setState(() => reelErr = sectionError(e, 'danh sách reel')) : null),
      loadLives(p)
          .then((l) => mounted ? setState(() => lives = l) : null)
          .catchError((Object e) => mounted ? setState(() => liveErr = sectionError(e, 'video Live')) : null),
      loadTagged(p)
          .then((l) => mounted ? setState(() => tagged = l) : null)
          .catchError((Object e) => mounted ? setState(() => taggedErr = sectionError(e, 'bài nhắc tới Page')) : null),
      loadAdsWeek(p)
          .then((a) => mounted ? setState(() => ads = a) : null)
          .catchError((Object e) => mounted ? setState(() => adsErr = sectionError(e, 'quảng cáo')) : null),
      server('msg_insights', {
            'userToken': session.token,
            'pageId': p.id,
            'days': 7,
          })
          .then((r) => mounted ? setState(() => msg = r) : null)
          .catchError(
            (Object e) =>
                mounted ? setState(() => msgErr = friendlyError(e)) : null,
          ),
    ]);
  }

  Widget row(String label, String value, {Widget? extra, Color? color}) =>
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Row(
          children: [
            Expanded(
              child: Text(label, style: const TextStyle(color: Bs.text2)),
            ),
            Text(
              value,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: color ?? Bs.text,
              ),
            ),
            ?extra,
          ],
        ),
      );

  // Đang tải: khung xương nhấp nháy thay cho dòng chữ (thấy rõ đang tải, khối không nhảy cao khi có số).
  Widget note(String t) => t == 'Đang tải…'
      ? const SkeletonList(count: 2)
      : Padding(
    padding: const EdgeInsets.all(16),
    child: Text(t, style: const TextStyle(color: Bs.text3, fontSize: 13)),
  );

  List<Widget> pageGroup() {
    final n = nums;
    final (state, color) = pageState(n);
    return [
      const SectionHeader('Chỉ số Page'),
      BsGroup(
        children: [
          row(
            'Người theo dõi',
            _num(n?.followers),
            extra: delta(n?.followDay, size: 13),
          ),
          row('Lượt thích', _num(n?.fans), extra: delta(n?.fanDay, size: 13)),
          row(
            'Đánh giá',
            n?.stars == null
                ? '—'
                : '${n!.stars!.toStringAsFixed(1).replaceAll('.', ',')} ★ · ${compactCount(n.ratings ?? 0)} lượt',
          ),
          row(
            'Tăng follow tháng này',
            n?.followMonth == null
                ? '—'
                : '${n!.followMonth! >= 0 ? '+' : ''}${compactCount(n.followMonth!)}',
          ),
          row('Tình trạng', state, color: color),
          if (n != null && n.error.isNotEmpty) note(n.error),
        ],
      ),
    ];
  }

  List<Widget> contentGroup() {
    final from = DateTime.now().subtract(const Duration(days: 7));
    final l = posts?.where((x) => x.at.isAfter(from)).toList();
    int sum(int Function(PagePost) f) => l!.fold(0, (s, x) => s + f(x));
    final views = l == null || l.every((x) => x.views < 0)
        ? null
        : sum((x) => x.views < 0 ? 0 : x.views);
    final best = l == null || l.isEmpty
        ? null
        : (l.toList()..sort(
                (a, b) => (b.reactions + b.comments + b.shares).compareTo(
                  a.reactions + a.comments + a.shares,
                ),
              ))
              .first;
    return [
      const SectionHeader('Nội dung 7 ngày'),
      BsGroup(
        children: [
          if (l == null)
            postErr.isEmpty ? note('Đang tải…') : note(postErr)
          else ...[
            row('Bài đã đăng', '${l.length}'),
            if (scheduled != null)
              row(
                'Bài đã hẹn sắp đăng',
                '${scheduled!.where((t) => t.isAfter(DateTime.now())).length}',
              ),
            row('Cảm xúc', compactCount(sum((x) => x.reactions))),
            row('Bình luận', compactCount(sum((x) => x.comments))),
            row('Chia sẻ', compactCount(sum((x) => x.shares))),
            if (views != null) row('Lượt xem', compactCount(views)),
            if (best != null)
              ListTile(
                dense: true,
                title: const Text(
                  'Bài nổi bật nhất',
                  style: TextStyle(color: Bs.text2),
                ),
                subtitle: Text(
                  best.message.trim().isEmpty
                      ? '(Bài chỉ có ảnh)'
                      : best.message.trim().split('\n').first,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Bs.text),
                ),
                trailing: Text(
                  '👍 ${compactCount(best.reactions)}  💬 ${compactCount(best.comments)}',
                ),
                onTap: () => launchUrl(
                  Uri.parse(postUrl(best)),
                  mode: LaunchMode.externalApplication,
                ),
              ),
          ],
        ],
      ),
    ];
  }

  List<Widget> msgGroup() {
    List<int> ints(Object? v) => [
      for (final x in (v is List ? v : const [])) (x as num? ?? 0).toInt(),
    ];
    final started = ints(msg?['started']), replied = ints(msg?['replied']);
    final rate = responseRate(
      started,
      replied,
      started.length - 7,
      started.length,
    );
    final newConvs = started.length < 7
        ? null
        : started.sublist(started.length - 7).fold<int>(0, (s, x) => s + x);
    return [
      const SectionHeader('Tin nhắn'),
      BsGroup(
        children: [
          row(
            'Tin chưa đọc',
            '${widget.unread}',
            color: widget.unread > 0 ? orange : null,
          ),
          if (msg == null)
            msgErr.isEmpty ? note('Đang tải…') : note(msgErr)
          else ...[
            row(
              'Người liên hệ nhắn tin (7 ngày)',
              compactCount((msg!['contactsCur'] as num? ?? 0).toInt()),
            ),
            row(
              'Cuộc trò chuyện mới',
              newConvs == null ? '—' : compactCount(newConvs),
            ),
            row(
              'Tỷ lệ phản hồi trong 24 giờ',
              rate == null ? '—' : '${rate.round()}%',
            ),
          ],
        ],
      ),
    ];
  }

  Future<void> reply(Review r) async {
    final box = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Trả lời ${r.who.isEmpty ? 'đánh giá' : r.who}'),
        content: TextField(controller: box, autofocus: true, minLines: 2, maxLines: 5, decoration: const InputDecoration(hintText: 'Cảm ơn bạn đã ủng hộ shop…')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(c, box.text.trim()), child: const Text('Gửi')),
        ],
      ),
    );
    if (text == null || text.isEmpty || !mounted) return;
    final m = ScaffoldMessenger.of(context);
    try {
      await replyReview(p, r, text);
      m.showSnackBar(const SnackBar(content: Text('Đã trả lời đánh giá.')));
    } catch (e) {
      m.showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  List<Widget> reviewGroup() => [
    const SectionHeader('Đánh giá mới'),
    BsGroup(
      children: [
        if (reviews == null)
          note(reviewErr.isEmpty ? 'Đang tải…' : reviewErr)
        else if (reviews!.isEmpty)
          note('Chưa có đánh giá nào.')
        else
          for (final r in reviews!.take(5))
            ListTile(
              leading: Icon(r.positive ? Icons.thumb_up_alt_outlined : Icons.thumb_down_alt_outlined, color: r.positive ? Bs.green : Bs.red),
              title: Text(
                '${r.who.isEmpty ? 'Ẩn danh' : r.who}${r.stars == null ? '' : ' · ${r.stars} ★'} · ${r.at.day}/${r.at.month}',
                style: const TextStyle(fontSize: 13, color: Bs.text2),
              ),
              subtitle: Text(r.text.isEmpty ? (r.positive ? 'Đề xuất Page' : 'Không đề xuất Page') : r.text, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Bs.text)),
              trailing: r.story.isEmpty ? null : TextButton(onPressed: () => reply(r), child: const Text('Trả lời')),
            ),
      ],
    ),
  ];

  /// long: đăng video thường lên Page (không giới hạn 90 giây như reel).
  Future<void> postReel({bool long = false}) async {
    final kind = long ? 'video' : 'reel';
    final f = await ImagePicker().pickVideo(source: ImageSource.gallery, maxDuration: long ? null : const Duration(seconds: 90));
    if (f == null || !mounted) return;
    final box = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Đăng $kind lên ${p.name}?'),
        content: TextField(
          controller: box,
          minLines: 2,
          maxLines: 5,
          decoration: InputDecoration(hintText: 'Nội dung $kind (có thể thêm #hashtag)', helperText: long ? 'Video dài, tải lên có thể mất vài phút.' : 'Video dọc 9:16, dài 3–90 giây.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text('Đăng $kind')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final m = ScaffoldMessenger.of(context);
    m.showSnackBar(const SnackBar(content: Text('Đang tải video lên…'), duration: Duration(minutes: 15)));
    try {
      if (long) {
        await publishVideo(p, f.path, box.text.trim());
      } else {
        await publishReel(p, await f.readAsBytes(), box.text.trim());
      }
      m
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('Đã gửi $kind, Facebook xử lý video vài phút rồi mới hiện.')));
      if (mounted) load();
    } catch (e) {
      m
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('Chưa đăng được $kind: ${friendlyError(e)}')));
    }
  }

  List<Widget> reelGroup() => [
    const SectionHeader('Reels'),
    BsGroup(
      children: [
        if (reels == null)
          note(reelErr.isEmpty ? 'Đang tải…' : reelErr)
        else if (reels!.isEmpty)
          note('Page chưa có reel nào.')
        else
          for (final r in reels!.take(5))
            ListTile(
              dense: true,
              leading: const Icon(Icons.movie_outlined),
              title: Text(r.text.isEmpty ? '(Reel không có nội dung)' : r.text.split('\n').first, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                '${r.at.day}/${r.at.month}${r.plays >= 0 ? ' · ${compactCount(r.plays)} lượt phát' : ''}${r.viewers >= 0 ? ' · ${compactCount(r.viewers)} người xem' : ''}',
              ),
              onTap: () => launchUrl(Uri.parse(r.link), mode: LaunchMode.externalApplication),
            ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
          child: Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(onPressed: postReel, icon: const Icon(Icons.video_call_outlined, size: 18), label: const Text('Đăng reel')),
              OutlinedButton.icon(onPressed: () => postReel(long: true), icon: const Icon(Icons.movie_creation_outlined, size: 18), label: const Text('Đăng video dài')),
              OutlinedButton.icon(onPressed: () => pickAndPostStory(context, p), icon: const Icon(Icons.amp_stories_outlined, size: 18), label: const Text('Đăng tin')),
            ],
          ),
        ),
      ],
    ),
  ];

  List<Widget> liveGroup() => [
    const SectionHeader('Video Live'),
    BsGroup(
      children: [
        if (lives == null)
          note(liveErr.isEmpty ? 'Đang tải…' : liveErr)
        else if (lives!.isEmpty)
          note('Page chưa có video Live nào.')
        else
          for (final l in lives!.take(5))
            ListTile(
              dense: true,
              leading: Icon(Icons.live_tv_outlined, color: l.status == 'LIVE' ? Bs.red : null),
              title: Text(l.title.isEmpty ? '(Live không có tiêu đề)' : l.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                [
                  '${liveStatus(l.status)} ${l.at.day}/${l.at.month}',
                  if (l.status == 'LIVE' && l.liveViews >= 0) '${compactCount(l.liveViews)} đang xem',
                  if (l.views >= 0) '${compactCount(l.views)} lượt xem',
                  if (l.comments >= 0) '${compactCount(l.comments)} bình luận',
                ].join(' · '),
              ),
              onTap: () => liveComments(l),
            ),
      ],
    ),
  ];

  Future<void> liveComments(Live l) {
    final list = loadLiveComments(p, l.id); // tạo một lần: kéo bảng lên xuống không tải lại
    return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (c) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: .6,
      builder: (c, sc) => FutureBuilder<List<LiveComment>>(
        future: list,
        builder: (c, s) => ListView(
          controller: sc,
          children: [
            ListTile(
              title: Text(l.title.isEmpty ? 'Video Live' : l.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
              trailing: IconButton(
                tooltip: 'Mở trên Facebook',
                icon: const Icon(Icons.open_in_new),
                onPressed: () => launchUrl(Uri.parse(l.link), mode: LaunchMode.externalApplication),
              ),
            ),
            if (s.hasError)
              note('Chưa tải được bình luận: ${friendlyError(s.error!)}')
            else if (!s.hasData)
              note('Đang tải…')
            else if (s.data!.isEmpty)
              note('Chưa có bình luận.')
            else
              for (final x in s.data!)
                ListTile(
                  dense: true,
                  title: Text('${x.who.isEmpty ? 'Ai đó' : x.who} · ${x.at.hour}:${x.at.minute.toString().padLeft(2, '0')} ${x.at.day}/${x.at.month}', style: const TextStyle(color: Bs.text2)),
                  subtitle: Text(x.text, style: const TextStyle(color: Bs.text)),
                ),
          ],
        ),
      ),
    ),
  );
  }

  List<Widget> taggedGroup() => [
    const SectionHeader('Bài nhắc tới Page'),
    BsGroup(
      children: [
        if (tagged == null)
          note(taggedErr.isEmpty ? 'Đang tải…' : taggedErr)
        else if (tagged!.isEmpty)
          note('Chưa có ai gắn thẻ Page gần đây.')
        else
          for (final t in tagged!.take(5))
            ListTile(
              dense: true,
              title: Text('${t.who.isEmpty ? 'Ai đó' : t.who} · ${t.at.day}/${t.at.month}', style: const TextStyle(color: Bs.text2)),
              subtitle: Text(t.text.isEmpty ? '(Không có nội dung)' : t.text, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Bs.text)),
              trailing: const Icon(Icons.open_in_new, size: 18),
              onTap: () => launchUrl(Uri.parse(t.link), mode: LaunchMode.externalApplication),
            ),
      ],
    ),
  ];

  Future<void> changePhoto({required bool cover}) async {
    final what = cover ? 'ảnh bìa' : 'ảnh đại diện';
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 2048, imageQuality: 90);
    if (f == null || !mounted) return;
    final bytes = await f.readAsBytes();
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Đổi $what của ${p.name}?'),
        content: ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.memory(bytes, height: 200, fit: BoxFit.cover)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Đổi')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final m = ScaffoldMessenger.of(context);
    try {
      await (cover ? setPageCover : setPagePicture)(p, bytes, f.name);
      if (!cover && mounted) setState(() => newPic = bytes);
      m.showSnackBar(SnackBar(content: Text('Đã đổi $what.')));
    } catch (e) {
      m.showSnackBar(SnackBar(content: Text('Chưa đổi được $what: ${friendlyError(e)}')));
    }
  }

  Future<void> editInfo() async {
    final m = ScaffoldMessenger.of(context);
    final Map<String, String> old;
    try {
      old = await loadPageInfo(p);
    } catch (e) {
      m.showSnackBar(SnackBar(content: Text('Không đọc được thông tin Page: ${friendlyError(e)}')));
      return;
    }
    if (!mounted) return;
    final boxes = {for (final e in old.entries) e.key: TextEditingController(text: e.value)};
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Sửa thông tin Page'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final e in pageInfoFields.entries)
                TextField(
                  controller: boxes[e.key],
                  minLines: 1,
                  maxLines: e.key == 'about' ? 4 : 1,
                  keyboardType: e.key == 'phone' ? TextInputType.phone : e.key == 'website' ? TextInputType.url : TextInputType.text,
                  decoration: InputDecoration(labelText: e.value),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Lưu')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await savePageInfo(p, old, {for (final e in boxes.entries) e.key: e.value.text});
      m.showSnackBar(const SnackBar(content: Text('Đã lưu thông tin Page.')));
    } catch (e) {
      m.showSnackBar(SnackBar(content: Text('Chưa lưu được: ${friendlyError(e)}')));
    }
  }

  List<Widget> adsGroup() {
    final a = ads;
    final total = a?.ads.fold<double>(0, (s, x) => s + x.spend) ?? 0;
    return [
      const SectionHeader('Quảng cáo tuần này'),
      BsGroup(
        children: [
          if (a == null)
            note(adsErr.isEmpty ? 'Đang tải…' : adsErr)
          else if (a.ads.isEmpty)
            note('Tuần này Page chưa có quảng cáo nào chạy.')
          else ...[
            row('Đã tiêu', spendText(total, a.currency)),
            row('Tin nhắn mới từ quảng cáo', '${a.ads.fold<int>(0, (s, x) => s + x.messages)}'),
            for (final x in a.ads)
              ListTile(
                dense: true,
                title: Text(x.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  '${x.status == 'ACTIVE' ? 'Đang chạy' : 'Đã dừng'} · ${compactCount(x.reach)} người tiếp cận · ${x.messages} tin nhắn',
                ),
                trailing: Text(spendText(x.spend, a.currency), style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
          ],
        ],
      ),
    ];
  }

  List<Widget> orderGroup() {
    final all = ownOrdersOf(p),
        t = DateTime.now(),
        month = DateTime(t.year, t.month).millisecondsSinceEpoch;
    final m = all
        .where(
          (o) => ((o['at'] ?? 0) as num) >= month && o['status'] != 'cancelled',
        )
        .toList();
    return [
      SectionHeader(
        'Đơn đã lên',
        trailing: TextButton.icon(
          onPressed: () => openOwnOrder(context, page: p, links: [pageUrl(p)]),
          icon: const Icon(Icons.rocket_launch_outlined, size: 16),
          label: const Text('Lên đơn'),
        ),
      ),
      BsGroup(
        children: [
          row(
            'Tháng này',
            '${m.length} đơn · gốc ${money(m.fold<num>(0, (s, o) => s + orderCost(o)))}',
          ),
          row('Đang chạy', '${all.where(orderRunning).length}', color: Bs.blue),
          row(
            'Hoàn thành',
            '${all.where((o) => o['status'] == 'done').length}',
            color: Bs.green,
          ),
          for (final o in all.take(5))
            ListTile(
              dense: true,
              title: Text(
                '${o['displayName'] ?? o['serviceName'] ?? (o['items'] as List?)?.firstOrNull?['name'] ?? 'Đơn'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '${shortDate(o['at'])} · gốc ${money(orderCost(o))}${o['providerOrderId'] == null ? '' : ' · #${o['providerOrderId']}'}',
              ),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => OrderDetailScreen(o, p.picture))).then((_) => mounted ? setState(() {}) : null),
              trailing: BsTag(
                statusVi('${o['status'] ?? ''}'),
                color: statusColor('${o['status'] ?? ''}'),
              ),
            ),
          if (all.isEmpty) note('Chưa lên đơn nào cho Page này.'),
        ],
      ),
    ];
  }

  // Các khối hiện dần lần lượt từ trên xuống lần đầu mở Page này (cuộn / mở lại không chạy lại).
  List<Widget> fade(List<Widget> l, int i) => [for (final (j, w) in l.indexed) FadeSlideIn(id: 'pd${p.id}|$i|$j', index: i, child: w)];

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Row(
        children: [
          newPic == null ? avatar(p.picture, p.name, r: 15) : CircleAvatar(radius: 15, backgroundImage: MemoryImage(newPic!)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
      actions: [
        PopupMenuButton<String>(
          icon: const Icon(Icons.edit_outlined),
          tooltip: 'Sửa Page',
          onSelected: (v) => v == 'info' ? editInfo() : changePhoto(cover: v == 'cover'),
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'info', child: Text('Sửa thông tin Page')),
            PopupMenuItem(value: 'pic', child: Text('Đổi ảnh đại diện')),
            PopupMenuItem(value: 'cover', child: Text('Đổi ảnh bìa')),
          ],
        ),
      ],
    ),
    body: RefreshIndicator(
      onRefresh: load,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          ...pageGroup(),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: OutlinedButton.icon(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => InsightsScreen(page: p))),
              icon: const Icon(Icons.insights_outlined, size: 18),
              label: const Text('Kế hoạch hàng tuần & Thông tin chi tiết'),
            ),
          ),
          ...fade(contentGroup(), 1),
          ...fade(msgGroup(), 2),
          ...fade(reelGroup(), 3),
          ...fade(liveGroup(), 4),
          ...fade(taggedGroup(), 5),
          ...fade(reviewGroup(), 6),
          ...fade(adsGroup(), 7),
          ...fade(orderGroup(), 8),
        ],
      ),
    ),
  );
}
