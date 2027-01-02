import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'baostar.dart';
import 'botsettings.dart' show QuickRepliesScreen;
import 'cloud.dart';
import 'crm.dart';
import 'flows.dart' show flowsCall, stepLabel;
import 'main.dart';
import 'notify.dart' show clearChatNotif, plainAlert;
import 'orderdetail.dart' show OrderDetailScreen;
import 'pageextra.dart' show blockOnPage;
import 'taskbar.dart';
import 'theme.dart';
import 'push.dart';
import 'ticket.dart';
import 'vipposts.dart' show refreshVip;
import 'warranty.dart';
import 'watch.dart';

/// Ảnh khách đã hỏi Graph trong phiên chạy app (khoá Conversation.key → link, '' = Facebook không có ảnh).
/// Đăng xuất xoá (clearPicCache).
final picCache = <String, String>{};
DateTime picPausedUntil = DateTime(2000);
void clearPicCache() {
  picCache.clear();
  picPausedUntil = DateTime(2000);
}

/// Điền ảnh cho [todo]: dùng picCache trước, còn lại hỏi [fetch] (mặc định profilePic) tối đa [parallel] khách
/// cùng lúc. Gặp lỗi giới hạn tần suất thì ngừng hẳn (không mở lượt mới) và đặt picPausedUntil.
/// Trả số khách vừa có ảnh.
Future<int> fillPics(
  List<Conversation> todo, {
  int parallel = 4,
  Future<String> Function(Conversation)? fetch,
  void Function()? onBatch,
  Duration pause = const Duration(minutes: 10),
}) async {
  var got = 0;
  final ask = <Conversation>[];
  for (final c in todo) {
    final hit = picCache[c.key];
    if (hit == null) {
      ask.add(c);
    } else if (hit.isNotEmpty) {
      c.pic = hit;
      got++;
    }
  }
  if (got > 0) onBatch?.call();
  for (var i = 0; i < ask.length; i += parallel) {
    if (DateTime.now().isBefore(picPausedUntil)) break;
    await Future.wait(
      ask.skip(i).take(parallel).map((c) async {
        try {
          final p = await (fetch ?? profilePic)(c);
          picCache[c.key] = p;
          if (p.isNotEmpty) {
            c.pic = p;
            got++;
          }
        } on ApiError catch (e) {
          if (rateLimitCodes.contains(e.code)) picPausedUntil = DateTime.now().add(pause);
        } catch (_) {
          // Lỗi khác (mạng…): không nhớ, lượt sau hỏi lại.
        }
      }),
    );
    onBatch?.call();
  }
  return got;
}

/// Tin đang gõ dở của từng khách (khoá Conversation.key): thoát khung chat hay tắt app rồi mở lại vẫn còn.
/// Khoá lưu bắt đầu bằng chatx_ nên đăng xuất xoá cùng dữ liệu chat.
class ChatDrafts {
  static final all = <String, String>{};
  static const prefsKey = 'chatx_drafts';

  static Future<void> load() async {
    try {
      final m = jsonDecode((await SharedPreferences.getInstance()).getString(prefsKey) ?? '{}') as Map;
      m.forEach((k, v) => all.putIfAbsent('$k', () => '$v'));
    } catch (_) {}
  }

  static void put(String key, String text) {
    if ((all[key] ?? '') == text.trim()) return;
    text.trim().isEmpty ? all.remove(key) : all[key] = text.trim();
    final raw = jsonEncode(all);
    SharedPreferences.getInstance().then((p) => p.setString(prefsKey, raw)).catchError((_) => false);
  }
}

/// Một tin chữ đã bấm gửi mà chưa chắc tới khách. [m] giữ nguyên một đối tượng dù đổi màn (khung chat so theo đối tượng).
class Unsent {
  final Message m;
  final String? replyId, tplTitle;
  Template? _tpl;
  int? had; // số tin cùng chữ của Page trước lúc gửi (null: lúc đó chưa tải tin từ Facebook)
  bool sending = false;
  bool unsure; // rớt mạng, hoặc app bị tắt khi đang gửi: Facebook có thể đã nhận
  Unsent(this.m, {this.replyId, this._tpl, String? tplTitle, this.had, this.unsure = false}) : tplTitle = tplTitle ?? _tpl?.title;

  /// Tin mẫu kèm ảnh. App tắt rồi mở lại thì tìm lại trong kho mẫu (ảnh lớn, không lưu vào bộ nhớ cài đặt).
  Template? get tpl =>
      _tpl ??= tplTitle == null ? null : session.vault?.templates.where((t) => t.title == tplTitle && t.imageBytes != null).firstOrNull;

  /// Tin này đã nằm trong khung chat tải từ Facebook.
  bool arrived(List<Message> list, String pageId) => had == null
      ? list.any((x) => x.fromId == pageId && x.text.trim() == m.text.trim() && !x.at.isBefore(m.at.subtract(const Duration(seconds: 2))))
      : sameTextCount(list, m, pageId) > had!;

  Map toJson() => {'m': m.toJson(), 'r': ?replyId, 'i': ?tplTitle, 'h': ?had, 'u': unsure || sending};
  static Unsent fromJson(Map j) =>
      Unsent(Message.fromJson(j['m'] as Map), replyId: j['r'] as String?, tplTitle: j['i'] as String?, had: j['h'] as int?, unsure: j['u'] == true);
}

/// Tin đang gửi / gửi lỗi của từng khách (khoá Conversation.key): còn nguyên khi thoát khung chat, mở lại, tắt app.
/// Không bao giờ tự gửi lại: chỉ hiện lại trong khung chat để người dùng chạm.
class ChatUnsent {
  static final all = <String, List<Unsent>>{};
  static const prefsKey = 'chatx_unsent';

  static Future<void> load() async {
    try {
      final j = jsonDecode((await SharedPreferences.getInstance()).getString(prefsKey) ?? '{}') as Map;
      j.forEach((k, v) {
        final list = all['$k'] ?? [];
        for (final u in [for (final x in v as List) Unsent.fromJson(x as Map)]) {
          if (!list.any((o) => o.m.text == u.m.text && o.m.at.millisecondsSinceEpoch == u.m.at.millisecondsSinceEpoch)) list.add(u);
        }
        if (list.isNotEmpty) all['$k'] = list;
      });
    } catch (_) {}
  }

  static void add(String key, Unsent u) {
    (all[key] ??= []).add(u);
    save();
  }

  static void remove(String key, Unsent u) {
    all[key]?.remove(u);
    if (all[key]?.isEmpty ?? false) all.remove(key);
    save();
  }

  /// Lưu và báo cho hộp thư, khung chat đang mở của khách đó.
  static void save() {
    final raw = jsonEncode({for (final e in all.entries) e.key: [for (final u in e.value) u.toJson()]});
    SharedPreferences.getInstance().then((p) => p.setString(prefsKey, raw)).catchError((_) => false);
    ChatOpen.tell();
  }

  /// Tin lỗi gần nhất của khách (hiện ở hộp thư), không tính tin đang gửi.
  static Unsent? failedOf(String key) => all[key]?.where((u) => !u.sending).lastOrNull;
}

/// Mốc ngày giữa các tin: "Hôm nay", "Hôm qua", "T2 14/12" (khác năm thì thêm năm).
String dayLabel(DateTime t, [DateTime? today]) {
  final n = today ?? DateTime.now();
  final days = DateTime.utc(n.year, n.month, n.day).difference(DateTime.utc(t.year, t.month, t.day)).inDays;
  if (days == 0) return 'Hôm nay';
  if (days == 1) return 'Hôm qua';
  return '${t.weekday == 7 ? 'CN' : 'T${t.weekday + 1}'} ${t.day}/${t.month}${t.year == n.year ? '' : '/${t.year}'}';
}

/// Xem ảnh to (bill chuyển khoản, ảnh chụp bài…): kéo hai ngón để phóng, chạm để đóng.
void showImageFull(BuildContext context, String url) => bsDialog<void>(
  context: context,
  barrierColor: Colors.black87,
  builder: (c) => GestureDetector(
    onTap: () => Navigator.pop(c),
    child: SafeArea(
      child: InteractiveViewer(
        maxScale: 6,
        child: Center(
          child: Image.network(
            url,
            errorBuilder: (_, _, _) => const Text('Ảnh đã hết hạn, kéo xuống để tải lại tin.', style: TextStyle(color: Colors.white, fontSize: 15, decoration: TextDecoration.none)),
            loadingBuilder: (_, w, p) => p == null ? w : const CircularProgressIndicator(),
          ),
        ),
      ),
    ),
  ),
);

/// App đang hiện trên màn hình. Ở nền (tắt màn hình / sang app khác) thì thôi hỏi máy chủ định kỳ cho đỡ tốn pin, 4G:
/// tin mới vẫn báo qua thông báo đẩy, quay lại app thì hộp thư tải lại ngay.
bool get appVisible => switch (WidgetsBinding.instance.lifecycleState) {
  AppLifecycleState.paused || AppLifecycleState.hidden || AppLifecycleState.detached => false,
  _ => true,
};

/// Đọc danh sách hội thoại đã lưu (convCache). Bộ nhớ đệm hỏng (JSON lỗi / sai kiểu) → null (ghi log);
/// dòng lẻ hỏng thì bỏ qua dòng đó.
List<Conversation>? convsFromCache(String raw, Map<String, FbPage> pages) {
  final Object? rows;
  try {
    rows = jsonDecode(raw);
  } catch (e) {
    debugPrint('inbox: convCache hỏng: $e');
    return null;
  }
  if (rows is! List) {
    debugPrint('inbox: convCache không phải danh sách');
    return null;
  }
  final out = <Conversation>[];
  for (final r in rows.whereType<Map>()) {
    final p = pages['${r['page_id']}'];
    if (p == null) continue;
    try {
      out.add(Conversation.fromRow(p, r));
    } catch (e) {
      debugPrint('inbox: bỏ dòng convCache hỏng: $e');
    }
  }
  return out;
}

/// Hộp thư chung mọi Page. Hiện ngay bản lưu trên máy + máy chủ bot, rồi cập nhật từ Facebook ở nền.
class InboxScreen extends StatefulWidget {
  const InboxScreen({super.key});
  @override
  State<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends State<InboxScreen> with WidgetsBindingObserver {
  List<Conversation> convs = [];
  final errors = <String>[];
  String? pageFilter, labelFilter;
  String mode = 'all'; // all | unread | unanswered | open24
  String search = '';
  final _searchBox = TextEditingController();
  bool loading = false;

  bool get _filtered => search.isNotEmpty || mode != 'all' || labelFilter != null || pageFilter != null;
  void _clearFilters() => setState(() {
    _searchBox.clear();
    search = '';
    mode = 'all';
    labelFilter = pageFilter = null;
  });

  @override
  void initState() {
    super.initState();
    session.addListener(_onSession);
    _pageIds = session.pages.map((p) => p.id).join(',');
    Push.incoming.addListener(_onIncoming);
    ChatOpen.changed.addListener(_onChat);
    WidgetsBinding.instance.addObserver(this);
    // Bộ nhớ đệm hỏng / lỗi đọc vẫn phải tự tải hộp thư (trước đây lỗi làm then() không chạy).
    _loadCache().whenComplete(refresh);
    Future.wait([ChatDrafts.load(), ChatUnsent.load()]).then((_) => mounted ? setState(() {}) : null);
    // Đang mở app: hỏi máy chủ bot mỗi 15 giây (một lời gọi CSDL, không tốn hạn mức Facebook).
    _poll = Timer.periodic(const Duration(seconds: 15), (_) {
      if (appVisible && session.token != null && !loading) _tick();
    });
  }

  /// Một lượt hỏi định kỳ: máy chủ bot trước; máy chủ khoá / lỗi thì hỏi thẳng Facebook 30 giây một lần (tốn hạn mức nên thưa hơn).
  Future<void> _tick() async {
    final n = ++_polls;
    if (n % 20 == 1) _renewVip().ignore();
    // Đang khoá: 5 phút mới thử lại máy chủ một lần.
    if (!serverLocked.value || n % 20 == 0) {
      try {
        return await _pull(full: n % 20 == 0);
      } catch (_) {}
    }
    // Lượt thường chỉ hỏi 10 hội thoại mới nhất cho nhẹ (đỡ chạm giới hạn của Facebook), 5 phút một lần hỏi đủ.
    if (n.isEven) await _direct(limit: n % 20 == 0 ? 25 : 10);
  }

  bool _renewing = false;

  /// Nhắc khách gia hạn gói VIP tới hạn (lượt đầu rồi 5 phút một lần khi mở app), chỉ khách còn trong 24 giờ Facebook cho nhắn.
  Future<void> _renewVip() async {
    if (_renewing || Cloud.token == null) return;
    _renewing = true;
    try {
      await autoVipRenew(Cloud.items('orders'), (page, psid) => convs.where((c) => c.page.id == page && c.customerId == psid).firstOrNull);
    } catch (_) {
    } finally {
      _renewing = false;
    }
  }

  bool _asking = false;
  Future<void> _direct({int limit = 25}) async {
    if (_asking || fbPaused || !mounted) return;
    _asking = true;
    try {
      await Future.wait(session.pages.map((p) => _fromGraph(p, limit: limit).catchError((_) {})));
      _saveCache();
    } finally {
      _asking = false;
    }
  }

  /// Hội thoại mới nhất của một Page, thẳng từ Facebook. Máy chủ khoá: báo luôn tin khách mới (không còn thông báo đẩy).
  Future<void> _fromGraph(FbPage p, {int limit = 25}) async {
    final list = await loadConversations(p, limit: limit, messages: true);
    _merge(list);
    if (!serverLocked.value) return;
    for (final d in await takeFresh(p, list)) {
      await Push.deliver(d);
    }
  }

  int _polls = 0;
  DateTime? _newest; // tin mới nhất máy chủ đã trả (giờ máy chủ)

  /// Hỏi máy chủ bot. Lượt thường chỉ lấy hội thoại có tin mới; lượt đủ (5 phút/lần, mở lại app, tải lại) lấy cả danh sách
  /// để cập nhật cả chỗ đã đọc / tạm dừng bot ở máy khác.
  Future<void> _pull({bool full = true}) async {
    final list = await serverConversations(session.token!, session.pages, since: full ? null : _newest?.subtract(const Duration(minutes: 1)));
    for (final c in list) {
      if (_newest == null || c.updated.isAfter(_newest!)) _newest = c.updated;
    }
    _merge(list);
  }

  Timer? _poll;

  void _onIncoming() {
    final c = Push.conversationOf(Push.incoming.value ?? const {});
    if (c == null) return;
    final old = convs.where((x) => x.key == c.key).firstOrNull;
    if (old != null && ChatOpen.key != c.key) c.unread = old.unread + 1;
    if (ChatOpen.key == c.key) c.unread = 0;
    _merge([c]);
    _saveCache();
  }

  /// Mở / đóng khung chat ở bất kỳ đâu (cả từ thông báo): khách đang xem không còn "chưa đọc", tin nháp hiện ngay.
  void _onChat() {
    if (!mounted) return;
    final c = convs.where((x) => x.key == ChatOpen.key).firstOrNull;
    if ((c?.unread ?? 0) > 0) _saveCache();
    setState(() => c?.unread = 0);
  }

  @override
  void dispose() {
    session.removeListener(_onSession);
    Push.incoming.removeListener(_onIncoming);
    ChatOpen.changed.removeListener(_onChat);
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _searchBox.dispose();
    if (_saveTimer != null) _writeCache();
    super.dispose();
  }

  // Quay lại app (từ nền / màn khoá): lấy tin mới ngay, khỏi phải bấm tải lại.
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.paused && _saveTimer != null) _writeCache(); // sắp vào nền: lưu ngay, máy có thể tắt app
    if (s == AppLifecycleState.resumed) Push.batteryOk(); // quay về từ bảng cho phép chạy nền
    if (s == AppLifecycleState.resumed && session.token != null && !loading) _pull().catchError((_) => _direct());
  }

  String _pageIds = '';
  void _onSession() {
    // Đổi Page đang quản lý (Cài đặt › Áp dụng): bỏ ngay hội thoại của Page đã bỏ chọn, tải lại để có Page mới chọn.
    final ids = session.pages.map((p) => p.id).join(',');
    final changed = _pageIds.isNotEmpty && ids != _pageIds;
    _pageIds = ids;
    if (changed) {
      final keep = _pages;
      if (pageFilter != null && !keep.containsKey(pageFilter)) pageFilter = null;
      setState(() => convs = convs.where((c) => keep.containsKey(c.page.id)).toList());
    }
    if (changed && loading) _again = true; // đang tải theo danh sách Page cũ: tải xong thì tải lại cho Page mới chọn
    if ((changed || convs.isEmpty) && session.pages.isNotEmpty && !loading) refresh();
  }

  Map<String, FbPage> get _pages => {for (final p in session.pages) p.id: p};

  Future<void> _loadCache() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('convCache');
    if (raw == null) return;
    final list = convsFromCache(raw, _pages);
    if (list == null) {
      await prefs.remove('convCache'); // hỏng: bỏ đi, lần tải sau ghi lại bản mới
      return;
    }
    if (mounted && convs.isEmpty) setState(() => convs = list);
  }

  // Gom các lần lưu sát nhau (mỗi tin đẩy về, mỗi lượt ảnh khách) thành một lần mã hoá 300 hội thoại.
  Timer? _saveTimer;
  void _saveCache() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), _writeCache);
  }

  Future<void> _writeCache() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    final prefs = await SharedPreferences.getInstance();
    // Đăng xuất đóng hộp thư sau khi đã xoá convCache: không ghi lại danh sách khách của tài khoản cũ.
    if (session.token == null) return;
    await prefs.setString('convCache', jsonEncode([for (final c in convs.take(300)) c.toRow()]));
  }

  String _sig = '';
  DateTime _drawn = DateTime(2000);
  void _merge(Iterable<Conversation> fresh) {
    if (!mounted) return;
    // Lần tải bắt đầu trước khi đổi Page ở Cài đặt về muộn: bỏ hội thoại của Page vừa bỏ chọn.
    final keep = _pages;
    final next = mergeConversations(convs, fresh.where((c) => keep.containsKey(c.page.id))), sig = convSignature(next);
    // Hỏi lại 15 giây/lần mà không có gì mới: khỏi vẽ lại cả hộp thư (vẫn vẽ mỗi phút để "x phút" đúng giờ).
    if (sig == _sig && DateTime.now().difference(_drawn) < const Duration(minutes: 1)) return;
    _sig = sig;
    _drawn = DateTime.now();
    setState(() => convs = next);
  }

  Future<void> refresh() async {
    if (!mounted || loading || session.token == null) return;
    if (session.pages.isEmpty) {
      // Chưa có Page (lần đầu lỗi mạng / chưa cấp quyền): kéo xuống thì tải lại danh sách Page.
      setState(() => loading = true);
      try {
        await session.reloadPages();
      } finally {
        if (mounted) setState(() => loading = false);
      }
      if (session.pages.isNotEmpty && mounted) return refresh();
      return;
    }
    setState(() => loading = true);
    errors.clear();
    try {
      // 1) Máy chủ bot: một lời gọi, có tên + ảnh khách. 2) Facebook: từng Page song song, Page lỗi không chặn Page khác.
      final fromServer = _pull().catchError((_) {});
      final fromGraph = Future.wait(
        session.pages.map(
          (p) => _fromGraph(p).catchError((e) {
            errors.add('${p.name}: ${friendlyError(e)}');
          }),
        ),
      );
      await Future.wait([fromServer, fromGraph]);
      _saveCache();
    } finally {
      // Lỗi gì cũng phải mở khoá, không thì tự tải lại (15 giây / khi quay lại app) dừng hẳn.
      if (mounted) setState(() => loading = false);
    }
    if (_again) {
      _again = false;
      return refresh();
    }
    _fillPics();
  }

  bool _again = false;

  // Hội thoại lấy từ Facebook không kèm ảnh khách: hỏi Graph (tối đa 4 khách cùng lúc, 100 khách một lượt),
  // nhớ kết quả trong picCache để mở lại hộp thư không hỏi lại; Facebook báo giới hạn tần suất thì ngừng 10 phút.
  final _picTried = <String>{}, _picRetried = <String>{};
  bool _filling = false;
  Future<void> _fillPics() async {
    if (_filling || DateTime.now().isBefore(picPausedUntil)) return;
    _filling = true;
    try {
      final todo = convs.where((c) => c.pic.isEmpty && _picTried.add(c.key)).take(100).toList();
      final n = await fillPics(
        todo,
        onBatch: () {
          if (mounted) setState(() {});
        },
      );
      if (n > 0) _saveCache();
      // Bị giới hạn giữa chừng: khách chưa hỏi được để lượt sau (sau thời gian ngừng) hỏi lại.
      for (final c in todo) {
        if (c.pic.isEmpty && !picCache.containsKey(c.key)) _picTried.remove(c.key);
      }
    } finally {
      _filling = false;
    }
  }

  // Link ảnh Facebook hết hạn sau vài ngày → lấy link mới (một lần mỗi khách).
  void _picBroken(Conversation c) {
    if (!_picRetried.add(c.key)) return;
    c.pic = '';
    picCache.remove(c.key);
    _picTried.remove(c.key);
    _fillPics();
  }

  @override
  Widget build(BuildContext context) {
    final q = foldVi(search), labels = Crm.all();
    // Nhãn đang lọc vừa bị gỡ khỏi khách cuối cùng: không còn chip để bỏ chọn, bỏ lọc luôn (không kẹt danh sách trống).
    if (labelFilter != null && !labels.contains(labelFilter)) labelFilter = null;
    final shown = convs
        .where(
          (c) =>
              (pageFilter == null || c.page.id == pageFilter) &&
              _modeOk(c) &&
              (labelFilter == null || Crm.of(c).labels.contains(labelFilter)) &&
              (q.isEmpty || foldVi('${c.customerName} ${c.snippet}').contains(q)),
        )
        .toList();
    final unread = convs.where((c) => c.unread > 0).length;
    return Scaffold(
      backgroundColor: Bs.surface,
      appBar: AppBar(
        title: Row(
          children: [
            const Text('Hộp thư'),
            // Số chưa đọc: nảy nhẹ khi đổi.
            AnimatedSwitcher(
              duration: Motion.fast,
              transitionBuilder: (w, a) => ScaleTransition(
                scale: CurvedAnimation(parent: a, curve: Curves.easeOutBack),
                child: w,
              ),
              child: unread > 0
                  ? Padding(
                      key: ValueKey(unread),
                      padding: const EdgeInsets.only(left: 8),
                      child: Badge(label: Text('$unread'), largeSize: 20, padding: const EdgeInsets.symmetric(horizontal: 7)),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
        actions: [if (session.pages.length > 1) _pagePicker()],
        bottom: loadingBar(loading),
      ),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                child: SearchBar(
                  controller: _searchBox,
                  hintText: 'Tìm khách hoặc nội dung',
                  leading: const Icon(Icons.search, color: Bs.text2, size: 20),
                  trailing: [
                    if (search.isNotEmpty)
                      IconButton(
                        tooltip: 'Xoá tìm kiếm',
                        icon: const Icon(Icons.close, size: 20),
                        onPressed: () => setState(() {
                          _searchBox.clear();
                          search = '';
                        }),
                      ),
                  ],
                  onChanged: (v) => setState(() => search = v),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 36,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: [
                    for (final e in modes.entries)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Center(
                          child: colorChip(
                            e.key == 'unread' && unread > 0 ? '${e.value} ($unread)' : e.value,
                            modeColors[e.key] ?? Bs.blue,
                            mode == e.key,
                            () => setState(() => mode = e.key),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (labels.isNotEmpty)
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 44,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    children: [
                      for (final l in labels)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: FilterChip(
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            avatar: const Icon(Icons.sell_outlined, size: 14),
                            label: Text(l),
                            selected: labelFilter == l,
                            onSelected: (v) => setState(() => labelFilter = v ? l : null),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 8)),
            for (final e in errors) SliverToBoxAdapter(child: errorBanner(e, margin: const EdgeInsets.fromLTRB(12, 0, 12, 8))),
            const SliverToBoxAdapter(child: Divider()),
            // Lần đầu tải (chưa có hội thoại nào): khung xương thay cho chữ "Đang tải…".
            if (shown.isEmpty && loading && convs.isEmpty)
              const SkeletonList(count: 9, sliver: true)
            else if (shown.isEmpty && convs.isNotEmpty && _filtered)
              // Có hội thoại nhưng bộ lọc / tìm kiếm không khớp: không bảo "Chưa có hội thoại".
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const EmptyState(icon: Icons.search_off, text: 'Không có hội thoại khớp bộ lọc.'),
                      TextButton.icon(onPressed: _clearFilters, icon: const Icon(Icons.filter_alt_off_outlined), label: const Text('Bỏ lọc')),
                    ],
                  ),
                ),
              )
            else if (shown.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: EmptyState(
                    icon: Icons.forum_outlined,
                    text: loading
                        ? 'Đang tải…'
                        : '${session.pages.isEmpty && session.error.isNotEmpty ? '${session.error}\n' : ''}Chưa có hội thoại. Kéo xuống để tải lại.',
                  ),
                ),
              ),
            SliverList.builder(
              itemCount: shown.length,
              itemBuilder: (_, i) => FadeSlideIn(id: 'conv${shown[i].page.id}:${shown[i].customerId}', index: i < 14 ? i : 0, child: _tile(shown[i])),
            ),
          ],
        ),
      ),
    );
  }

  static const modeColors = {'all': Bs.blue, 'unread': Bs.red, 'unanswered': Bs.amber, 'open24': Bs.green};
  static const modes = {'all': 'Tất cả', 'unread': 'Chưa đọc', 'unanswered': 'Chưa trả lời', 'open24': 'Còn nhắn được (24h)'};
  bool _modeOk(Conversation c) => switch (mode) {
    'unread' => c.unread > 0,
    // tin cuối là của khách: mốc khách nhắn gần như trùng mốc cập nhật hội thoại
    'unanswered' => c.lastCustomer != null && !c.lastCustomer!.isBefore(c.updated.subtract(const Duration(seconds: 5))),
    'open24' => c.lastCustomer != null && DateTime.now().difference(c.lastCustomer!) < const Duration(hours: 24),
    _ => true,
  };

  /// Ô nhỏ trên cùng: Page đang lọc, bấm để chọn Page.
  Widget _pagePicker() {
    final cur = session.pages.where((p) => p.id == pageFilter).firstOrNull;
    return PopupMenuButton<String>(
      tooltip: 'Lọc theo Page',
      onSelected: (v) => setState(() => pageFilter = v.isEmpty ? null : v),
      itemBuilder: (_) => [
        const PopupMenuItem(value: '', child: Text('Tất cả Page')),
        for (final p in session.pages)
          PopupMenuItem(
            value: p.id,
            child: Row(
              children: [
                avatar(p.picture, p.name, r: 12),
                const SizedBox(width: 8),
                Flexible(child: Text(p.name, overflow: TextOverflow.ellipsis)),
              ],
            ),
          ),
      ],
      child: Container(
        margin: const EdgeInsets.only(right: 12),
        padding: const EdgeInsets.fromLTRB(4, 4, 6, 4),
        decoration: BoxDecoration(color: cur == null ? Bs.bg : Bs.blueSoft, borderRadius: BorderRadius.circular(20)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            cur == null ? const Icon(Icons.layers_outlined, size: 20) : avatar(cur.picture, cur.name, r: 10),
            const SizedBox(width: 4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 90),
              child: Text(cur?.name ?? 'Tất cả', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
            ),
            const Icon(Icons.arrow_drop_down, size: 18),
          ],
        ),
      ),
    );
  }

  Widget _tile(Conversation c) {
    final bold = c.unread > 0;
    final bad = ChatUnsent.failedOf(c.key);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      tileColor: bold ? const Color(0xFFF5F9FF) : null,
      leading: customerAvatar(c, onBroken: () => _picBroken(c)),
      title: Row(
        children: [
          Expanded(
            child: Text(
              c.customerName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 15, fontWeight: bold ? FontWeight.w700 : FontWeight.w500),
            ),
          ),
          Text(
            ago(c.updated),
            style: TextStyle(fontSize: 12, fontWeight: bold ? FontWeight.w600 : null, color: bold ? Bs.blue : Bs.text3),
          ),
        ],
      ),
      subtitle: Row(
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  if (!bold && (bad != null || ChatDrafts.all[c.key] != null))
                    TextSpan(
                      text: bad == null ? 'Tin nháp: ' : (bad.unsure ? 'Chưa chắc đã gửi: ' : 'Chưa gửi được: '),
                      style: const TextStyle(color: Bs.red),
                    ),
                  TextSpan(text: bold ? c.snippet : bad?.m.text ?? ChatDrafts.all[c.key] ?? c.snippet),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: bold ? FontWeight.w600 : null, color: bold ? Bs.text : Bs.text2),
            ),
          ),
          for (final l in Crm.of(c).labels.take(2))
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: BsTag(l, color: Bs.tint(l)),
            ),
          if (bold)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Badge(backgroundColor: Bs.blue, label: Text('${c.unread}')),
            ),
        ],
      ),
      onTap: () async {
        setState(() => c.unread = 0);
        await Navigator.push(context, MaterialPageRoute(builder: (_) => ChatScreen(c)));
        if (mounted) setState(() {}); // tin nháp, tin vừa gửi
        _saveCache();
      },
    );
  }
}

Widget? tplThumb(Template t, {double size = 44}) => t.imageBytes == null
    ? null
    : ClipRRect(
        borderRadius: BorderRadius.circular(8),
        // cacheWidth: giải mã ảnh ở cỡ hiển thị (ảnh tin mẫu gốc vài MB).
        child: Image.memory(t.imageBytes!, width: size, height: size, fit: BoxFit.cover, cacheWidth: (size * 3).round(), gaplessPlayback: true),
      );

/// Ảnh khách + ảnh Page nhỏ ở góc (biết tin thuộc Page nào).
Widget customerAvatar(Conversation c, {double r = 24, VoidCallback? onBroken}) => SizedBox(
  width: r * 2 + 4,
  height: r * 2 + 4,
  child: Stack(
    children: [
      avatar(c.pic, c.customerName, r: r, onBroken: onBroken),
      if (session.pages.length > 1)
        Positioned(
          right: 0,
          bottom: 0,
          child: CircleAvatar(radius: 10, backgroundColor: Bs.surface, child: avatar(c.page.picture, c.page.name, r: 8.5)),
        ),
    ],
  ),
);

String ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'vừa xong';
  if (d.inHours < 1) return '${d.inMinutes} phút';
  if (d.inDays < 1) return '${d.inHours} giờ';
  if (d.inDays < 7) return '${d.inDays} ngày';
  return '${t.day}/${t.month}';
}

/// Khách đang mở trong khung chat (thông báo của khách đó không bật thanh báo, không tăng số chưa đọc).
class ChatOpen {
  static String? key;
  static final changed = ValueNotifier(0);

  /// Báo hộp thư (sau khung hình đang dựng: gọi được trong initState / dispose).
  static void tell() => scheduleMicrotask(() => changed.value++);
}

/// Hạn 24 giờ của Messenger tính từ tin cuối của khách: còn dưới 3 giờ hoặc đã quá thì nhắc trên ô nhắn, còn lại null.
String? windowNote(DateTime? lastCustomer, [DateTime? now]) {
  if (lastCustomer == null) return null;
  final left = const Duration(hours: 24) - (now ?? DateTime.now()).difference(lastCustomer);
  if (left <= Duration.zero) return 'Đã quá 24 giờ từ tin cuối của khách, Facebook không cho nhắn. Chờ khách nhắn lại.';
  if (left > const Duration(hours: 3)) return null;
  final h = left.inHours, m = left.inMinutes % 60;
  return 'Còn ${h > 0 ? '$h giờ ' : ''}$m phút để nhắn khách này (hạn 24 giờ của Facebook).';
}

String hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// Số tin của Page (mã [pageId]) có cùng chữ với [m] trong [list], chỉ tính tin từ 10 phút trước lúc gửi [m] trở đi
/// (danh sách cũ ngắn / dài khác nhau không làm sai phép so). Tin chỉ có ảnh không so được: luôn 0.
int sameTextCount(List<Message> list, Message m, String pageId) {
  if (m.text.isEmpty) return 0;
  final since = m.at.subtract(const Duration(minutes: 10));
  return list.where((x) => x.fromId == pageId && !x.at.isBefore(since) && x.text.trim() == m.text.trim()).length;
}

class ChatScreen extends StatefulWidget {
  final Conversation conv;
  const ChatScreen(this.conv, {super.key});
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  List<Message> msgs = [];
  List<Message> older = []; // tin cũ hơn đã bấm xem (trước msgs)
  String? _olderNext; // link trang tin cũ hơn (null: hết)
  bool _loadingOlder = false;
  final _sentImages = <Message>{}; // ảnh vừa gửi xong, chưa tải lại từ Facebook (chưa có link ảnh để hiện)
  final pending = <Message>[]; // tin đang gửi: hiện ngay
  final failed = <Message, Future<void> Function()>{}; // gửi lỗi: chạm để gửi lại
  DateTime? readAt, lastCustomer, deliveredAt; // khách đã xem tới mốc nào / lần cuối khách nhắn
  final box = TextEditingController();
  final boxFocus = FocusNode();
  Message? replyTo; // đang trả lời tin này (bấm giữ tin › Trả lời)
  // Lưu trên máy theo mid: cảm xúc Page đã thả, và tin trả lời trích tin nào (Facebook không trả lại khi tải tin).
  final reactions = <String, String>{}, quotes = <String, String>{};
  String error = '';
  bool fromGraph = false;

  // Hiệu ứng tin mới: nhận diện tin theo nội dung (tin máy chủ chưa có mã, tải từ Facebook mới có mã) để
  // đổi nguồn tải không làm cả khung chat nháy lại. Chỉ tin xuất hiện sau lần tải đầu mới có hiệu ứng.
  final _seenSig = <String>{}, _animSig = <String>{};
  bool _settled = false;
  String _sig(Message m) {
    final t = m.text.trim();
    return '${m.fromId == c.page.id ? 'p' : 'k'}|${t.length > 60 ? t.substring(0, 60) : t}|${m.images.length}';
  }

  void _settle() {
    if (_settled) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _settled = true);
  }

  /// Ghi nhận tin đang hiện; tin mới (sau lần tải đầu) được đánh dấu chạy hiệu ứng một lần.
  void _markNew(List<Message> all) {
    for (final m in all) {
      final k = _sig(m);
      if (_seenSig.add(k) && _settled) {
        _animSig.add(k);
        Future.delayed(const Duration(seconds: 2), () => _animSig.remove(k));
      }
    }
  }

  Conversation get c => widget.conv;
  String? _below; // khung chat nằm dưới (mở chat này từ thông báo): đóng chat này thì khách đó lại đang được xem

  @override
  void initState() {
    super.initState();
    Push.incoming.addListener(_onIncoming);
    _below = ChatOpen.key;
    ChatOpen.key = c.key;
    ChatOpen.tell();
    clearChatNotif(c.key);
    box.text = ChatDrafts.all[c.key] ?? '';
    ChatOpen.changed.addListener(_onUnsent);
    _syncUnsent();
    ChatUnsent.load().then((_) => _onUnsent()); // mở từ thông báo: hộp thư chưa kịp đọc tin lỗi lưu trên máy
    SentBot.load(); // đọc trước, thường xong trước khi Facebook trả tin (chờ ở load() làm chậm lượt tải đầu)
    _fromCache();
    load();
    // Mở từ thông báo / bình luận, hoặc khách mới mà hộp thư chưa kịp hỏi ảnh: tự hỏi Graph, không để đầu khung chat chỉ có chữ cái.
    if (c.pic.isEmpty) {
      fillPics(
        [c],
        onBatch: () {
          if (mounted) setState(() {});
        },
      );
    }
    // Quay lại app khi đang mở khung chat: tải tin ngay, không đợi lượt hỏi 10 giây (tin khách gửi lúc app ở nền hiện liền).
    _life = AppLifecycleListener(
      onResume: () {
        if (ChatOpen.key == c.key) clearChatNotif(c.key);
        if (mounted && pending.every(failed.containsKey)) load();
      },
      onPause: () => ChatDrafts.put(c.key, box.text), // sắp vào nền: máy có thể tắt app
    );
    // Phòng khi thông báo không tới: 10 giây hỏi máy chủ bot một lần, có tin mới hơn thì tải lại.
    _poll = Timer.periodic(const Duration(seconds: 10), (_) async {
      // Chỉ chờ khi đang gửi; tin gửi lỗi (vẫn nằm trong pending để chạm gửi lại) không được chặn việc tải tin mới.
      if (!appVisible || session.token == null || pending.any((m) => !failed.containsKey(m))) return;
      // Máy chủ bot khoá: 20 giây tải thẳng từ Facebook một lần.
      if (serverLocked.value) {
        if ((++_directPolls).isEven && !fbPaused) load();
        return;
      }
      try {
        final r = await serverMessages(session.token!, c, last: _serverLast);
        // So với lần hỏi máy chủ trước (giờ máy chủ lưu luôn trễ hơn giờ Facebook nên không so giờ được).
        if (!mounted || r.messages.isEmpty) return;
        _serverLast = r.messages.last.at;
        if (_mark(r.messages) == _serverMark) return;
        _serverMark = _mark(r.messages);
        load();
      } catch (_) {}
    });
    // Tiến độ đơn: hỏi Baostar lúc mở (chờ kho đơn tải xong) rồi mỗi phút khi app đang mở.
    Future.delayed(const Duration(seconds: 3), () {
      if (!mounted) return;
      _syncOrders();
      refreshVip(trackedOrders(c), () => !mounted).ignore();
    });
    _orderPoll = Timer.periodic(const Duration(minutes: 1), (_) => appVisible && mounted ? _syncOrders() : null);
  }

  Timer? _poll, _orderPoll;
  int _directPolls = 0;
  bool _syncingOrders = false;

  /// Hỏi Baostar tiến độ các đơn đang chạy của khách (mở chat, mỗi phút khi đang mở, hoặc bấm nút làm mới).
  Future<void> _syncOrders({bool manual = false}) async {
    if (_syncingOrders || session.token == null) return;
    final todo = trackedOrders(c);
    if (todo.isEmpty) return;
    if (manual) {
      refreshVip(todo, () => !mounted, force: true).catchError((e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Chưa đọc được bài của khách: ${friendlyError(e)}')));
      });
    }
    setState(() => _syncingOrders = true);
    try {
      final n = await syncOrderStatus(todo);
      if (n > 0 && mounted) load(); // đơn vừa xong có thể đã nhắn khách: tải lại tin
      if (manual && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(n == 0 ? 'Tiến độ đơn chưa đổi.' : 'Đã cập nhật tiến độ $n đơn.')));
      }
    } catch (e) {
      if (manual && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Chưa cập nhật được tiến độ đơn: ${friendlyError(e)}')));
      }
    }
    if (mounted) setState(() => _syncingOrders = false);
  }

  List<Message> srv = []; // tin máy chủ bot trả lần trước: có chữ + tên nút của tin bot gửi dạng nút / thẻ
  AppLifecycleListener? _life;
  DateTime? _serverLast;
  String? _serverMark; // tin cuối máy chủ trả lần trước
  String _mark(List<Message> m) => '${m.length}|${m.last.at.millisecondsSinceEpoch}|${m.last.text}';

  // Mở hội thoại: hiện ngay tin đã lưu lần trước (hoặc tin cuối trong danh sách), tải mới ở nền.
  bool loaded = false;
  Future<void> _fromCache() async {
    // Tin cuối trong danh sách: chưa biết ai gửi (có thể là tin shop) → fromId rỗng, không tính là tin khách khi tạo đơn.
    // Hộp thư hỏi thẳng Facebook thì đã có sẵn vài tin cuối kèm người gửi: hiện luôn các tin đó.
    final few = c.lastFew.where((m) => m.text.isNotEmpty).toList();
    if (few.isNotEmpty) {
      msgs = few;
    } else if (c.snippet.isNotEmpty) {
      msgs = [Message(c.snippet, '', c.updated, const [])];
    }
    final prefs = await SharedPreferences.getInstance();
    try {
      final x = jsonDecode(prefs.getString('chatx_${c.key}') ?? '{}') as Map;
      reactions.addAll({for (final e in (x['r'] as Map? ?? {}).entries) '${e.key}': '${e.value}'});
      quotes.addAll({for (final e in (x['q'] as Map? ?? {}).entries) '${e.key}': '${e.value}'});
    } catch (_) {}
    final raw = prefs.getString('msgs_${c.key}');
    if (mounted) setState(() {});
    if (raw == null || !mounted || loaded) return;
    try {
      final had = [for (final j in jsonDecode(raw) as List) Message.fromJson(j as Map)];
      setState(() => msgs = [...had, ...few.where((m) => had.isEmpty || m.at.isAfter(had.last.at))]);
    } catch (_) {}
  }

  Future<void> _saveExtras() async {
    // Giữ gọn: chỉ 200 mục mới nhất mỗi loại.
    Map<String, String> tail(Map<String, String> m) => m.length > 200 ? Map.fromEntries(m.entries.skip(m.length - 200)) : m;
    (await SharedPreferences.getInstance()).setString('chatx_${c.key}', jsonEncode({'r': tail(reactions), 'q': tail(quotes)}));
  }

  static const reactEmojis = ['❤️', '👍', '😆', '😮', '😢', '😠'];
  static String quoteOf(Message m) => m.text.isNotEmpty ? m.text : '[ảnh]';

  /// Thả / đổi / gỡ cảm xúc ([emoji] null = gỡ). Hiện ngay, lỗi thì trả lại như cũ.
  Future<void> react(Message m, String? emoji) async {
    final before = reactions[m.id];
    setState(() => emoji == null ? reactions.remove(m.id) : reactions[m.id] = emoji);
    try {
      await reactTo(c, m.id, emoji);
      _saveExtras();
    } catch (e) {
      if (!mounted) return;
      setState(() => before == null ? reactions.remove(m.id) : reactions[m.id] = before);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Chưa thả cảm xúc được: ${friendlyError(e)}')));
    }
  }

  void startReply(Message m) {
    setState(() => replyTo = m);
    boxFocus.requestFocus();
  }

  /// Bấm giữ một tin: hàng cảm xúc như Messenger, rồi Trả lời / Sao chép.
  Future<void> messageActions(Message m) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final ok = m.id.isNotEmpty, cur = reactions[m.id];
    final v = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true, // màn nhỏ / chữ to: không cắt mất nút dưới cùng
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (ok)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    for (final e in reactEmojis)
                      InkWell(
                        borderRadius: BorderRadius.circular(24),
                        onTap: () => Navigator.pop(ctx, 'r:$e'),
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(color: e == cur ? Bs.bubbleIn : null, shape: BoxShape.circle),
                          child: Text(e, style: const TextStyle(fontSize: 30)),
                        ),
                      ),
                  ],
                ),
              )
            else
              const ListTile(
                dense: true,
                leading: Icon(Icons.hourglass_empty),
                title: Text('Đang tải tin từ Facebook, lát nữa mới thả cảm xúc / trả lời được tin này'),
              ),
            if (ok && cur != null) ListTile(leading: const Icon(Icons.close), title: Text('Gỡ cảm xúc $cur'), onTap: () => Navigator.pop(ctx, 'unreact')),
            if (ok) ListTile(leading: const Icon(Icons.reply), title: const Text('Trả lời'), onTap: () => Navigator.pop(ctx, 'reply')),
            if (linksIn(m.text).firstOrNull case final l?)
              ListTile(
                leading: const Icon(Icons.open_in_new),
                title: const Text('Mở link'),
                subtitle: Text(l, maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => Navigator.pop(ctx, 'link'),
              ),
            if (m.text.isNotEmpty) ListTile(leading: const Icon(Icons.copy), title: const Text('Sao chép'), onTap: () => Navigator.pop(ctx, 'copy')),
          ],
        ),
      ),
    );
    if (v == null || !mounted) return;
    if (v == 'reply') return startReply(m);
    if (v == 'unreact') return react(m, null);
    if (v == 'link') {
      final l = linksIn(m.text).first;
      final fb = RegExp(r'(^|\.)(facebook\.com|fb\.com|fb\.watch|fb\.me)$').hasMatch(Uri.tryParse(l)?.host ?? '');
      final ok = fb ? await openInFacebook(l) : await launchUrl(Uri.parse(l), mode: LaunchMode.externalApplication).catchError((_) => false);
      if (!ok && mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Không mở được link')));
      return;
    }
    if (v == 'copy') {
      await Clipboard.setData(ClipboardData(text: m.text));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã sao chép')));
      return;
    }
    // Chạm lại cảm xúc đang thả = gỡ, như Messenger.
    final e = v.substring(2);
    react(m, e == cur ? null : e);
  }

  Future<void> _saveMsgs() async {
    final last = msgs.length > 40 ? msgs.sublist(msgs.length - 40) : msgs;
    (await SharedPreferences.getInstance()).setString('msgs_${c.key}', jsonEncode([for (final m in last) m.toJson()]));
  }

  void _onIncoming() {
    final d = Push.incoming.value;
    if (d == null || '${d['pageId']}_${d['psid']}' != c.key) return;
    final m = Message('${d['text'] ?? ''}', c.customerId, DateTime.tryParse('${d['at']}')?.toLocal() ?? DateTime.now(), const []);
    // Máy chủ lưu tin trước khi đẩy thông báo: lần tải/hỏi máy chủ có thể đã đưa tin này vào rồi.
    if (msgs.any((x) => x.fromId != c.page.id && x.text == m.text && x.at.difference(m.at).abs() < const Duration(minutes: 2))) return;
    setState(() => msgs = [...msgs, m]);
    // Bot trả lời ngay sau tin khách (có 1–3 giây "đang soạn"): tải lại sớm, không chờ vòng 10 giây.
    for (final sec in [3, 8]) {
      Future.delayed(Duration(seconds: sec), () => mounted ? load() : null);
    }
  }

  @override
  void dispose() {
    Push.incoming.removeListener(_onIncoming);
    _life?.dispose();
    _poll?.cancel();
    _retry?.cancel();
    _orderPoll?.cancel();
    if (ChatOpen.key == c.key) ChatOpen.key = _below;
    ChatOpen.changed.removeListener(_onUnsent);
    ChatDrafts.put(c.key, box.text);
    ChatOpen.tell();
    box.dispose();
    boxFocus.dispose();
    super.dispose();
  }

  // Thứ tự lần tải: chỉ áp kết quả mới hơn kết quả đã áp (kết quả cũ về muộn không ghi đè tin vừa gửi,
  // nhưng tải chồng liên tục vẫn hiện được kết quả, không bỏ hết).
  int _loadGen = 0, _srvApplied = 0, _graphApplied = 0;

  // Rớt mạng lúc tải tin: tự thử lại sau 2, 5, 10 giây, không bắt chờ lượt hỏi định kỳ.
  Timer? _retry;
  int _tries = 0;

  Future<void> load() async {
    final gen = ++_loadGen;
    _retry?.cancel();
    // Báo giá bot vừa tạo cho khách nằm ở kho chung: tải lại để hiện thanh "Đã nhận tiền".
    if (session.token != null) Cloud.load(session.token!).then((_) => mounted ? setState(() {}) : null).catchError((_) {});
    // Máy chủ bot trả nhanh (chỉ chữ) → hiện trước; Facebook có đủ ảnh/tệp → thay vào khi về.
    if (session.token != null) {
      serverMessages(session.token!, c)
          .then((r) {
            if (!mounted || gen < _srvApplied) return;
            _srvApplied = gen;
            if (r.messages.isNotEmpty) {
              _serverMark = _mark(r.messages);
              _serverLast = r.messages.last.at;
            }
            srv = r.messages;
            setState(() {
              if (fromGraph) msgs = withBotText(msgs, [...srv, ...SentBot.of(c)], c.page.id);
              if (!fromGraph && r.messages.isNotEmpty) {
                msgs = r.messages;
                loaded = true;
              }
              readAt = r.readAt;
              deliveredAt = r.deliveredAt;
              lastCustomer = r.lastCustomer;
            });
          })
          .catchError((_) {});
    }
    try {
      final (page, next) = await loadMessages(c);
      final m = withBotText(page, [...srv, ...SentBot.of(c)], c.page.id);
      if (gen < _graphApplied) return; // đã áp kết quả của lần tải mới hơn
      _graphApplied = gen;
      _tries = 0;
      if (mounted)
        setState(() {
          _settleUnsure(m);
          if (older.isEmpty) _olderNext = next;
          older = keepOlder(older, msgs, m);
          msgs = m;
          fromGraph = true;
          loaded = true;
          error = '';
        });
      _settle();
      _saveMsgs();
      if (mounted) _syncLabels();
    } catch (e) {
      if (gen < _graphApplied) return;
      if (mounted) setState(() => error = friendlyError(e));
      if (mounted && e is! ApiError && _tries < 3) _retry = Timer(Duration(seconds: const [2, 5, 10][_tries++]), load);
      _settle();
    }
  }

  Future<void> loadOlder() async {
    final next = _olderNext;
    if (next == null || _loadingOlder) return;
    setState(() => _loadingOlder = true);
    try {
      final (page, more) = await loadMessages(c, next: next);
      if (!mounted) return;
      final have = {for (final m in [...older, ...msgs]) if (m.id.isNotEmpty) m.id};
      setState(() {
        older = [...withBotText(page, [...srv, ...SentBot.of(c)], c.page.id).where((m) => !have.contains(m.id)), ...older];
        _olderNext = more;
      });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Chưa tải được tin cũ: ${friendlyError(e)}')));
    } finally {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  Unsent? _unsentOf(Message m) => ChatUnsent.all[c.key]?.where((u) => identical(u.m, m)).firstOrNull;

  Future<void> Function() _textAction(Unsent u) => () async {
    final mid = await sendTextTo(c, u.m.text, replyTo: u.replyId);
    if (u.m.replyText != null && mid.isNotEmpty) {
      quotes[mid] = u.m.replyText!;
      _saveExtras();
    }
  };

  /// Lấy tin đang gửi / gửi lỗi của khách này vào khung chat (kể cả tin gửi từ lần mở trước, nay mới báo lỗi hay báo xong).
  /// Trả true: cần tải lại tin.
  bool _syncUnsent() {
    final list = ChatUnsent.all[c.key] ?? const <Unsent>[];
    var reload = false;
    for (final u in list) {
      if (!pending.contains(u.m)) pending.add(u.m);
      if (u.sending) {
        failed.remove(u.m);
      } else if (!failed.containsKey(u.m)) {
        failed[u.m] = _textAction(u);
        reload |= u.unsure;
      }
    }
    // Tin chữ không còn trong kho: lần mở trước đã gửi xong.
    pending.removeWhere((m) {
      if (m.text.isEmpty || list.any((u) => identical(u.m, m))) return false;
      failed.remove(m);
      return reload = true;
    });
    return reload;
  }

  void _onUnsent() {
    if (!mounted) return;
    var reload = false;
    setState(() => reload = _syncUnsent());
    if (reload) load();
  }

  /// Tin mẫu có ảnh: ảnh gửi sau khi chữ tới khách (kể cả chữ gửi lỗi rồi chạm gửi lại).
  void _sendImageAfter(Unsent u) {
    if (u.tplTitle == null) return;
    final bytes = u.tpl?.imageBytes;
    if (bytes == null) {
      plainAlert('Chưa gửi ảnh kèm cho ${c.customerName}', 'Không còn ảnh của tin mẫu "${u.tplTitle}". Gửi ảnh bằng tay giúp.').catchError((_) {});
    } else {
      _send(Message('', c.page.id, DateTime.now(), const []), () => sendImage(c, bytes, 'mau.jpg'));
    }
  }

  /// Chạm tin gửi lỗi. Chưa chắc khách đã nhận chưa thì hỏi trước, khỏi gửi hai lần.
  Future<void> _resend(Message m) async {
    if (_unsentOf(m)?.unsure ?? false) {
      final ok = await bsDialog<bool>(
        context: context,
        builder: (x) => AlertDialog(
          title: const Text('Có thể khách đã nhận tin này'),
          content: const Text('Mạng rớt đúng lúc gửi và chưa thấy tin trong hội thoại. Gửi lại thì khách có thể nhận hai lần. Nên xem lại hội thoại trước.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(x, false), child: const Text('Để sau')),
            FilledButton(onPressed: () => Navigator.pop(x, true), child: const Text('Vẫn gửi lại')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    // Trong lúc hỏi, lần tải tin có thể đã thấy tin tới khách.
    if (failed[m] case final action?) _send(m, action);
  }

  /// Bấm giữ tin gửi lỗi: bỏ tin đó, chữ (và ảnh mẫu đi kèm) trả về ô nhập để sửa rồi gửi lại.
  void _dropFailed(Message m) {
    final u = _unsentOf(m);
    if (box.text.trim().isEmpty) {
      box.text = m.text;
      tplImage ??= u?.tpl;
    }
    setState(() {
      failed.remove(m);
      pending.remove(m);
      error = '';
    });
    if (u != null) ChatUnsent.remove(c.key, u);
  }

  Future<void> _send(Message shown, Future<void> Function() action) async {
    // Rời khung chat rồi vẫn gửi cho xong (ảnh của tin mẫu đi sau chữ).
    void update(VoidCallback f) => mounted ? setState(f) : f();
    update(() {
      failed.remove(shown);
      if (!pending.contains(shown)) pending.add(shown);
      error = '';
    });
    final u = _unsentOf(shown);
    if (u != null) {
      if (!u.unsure) u.had = fromGraph ? sameTextCount(msgs, shown, c.page.id) : null;
      u.sending = true;
      ChatUnsent.save();
    }
    try {
      await action();
      c.snippet = shown.text.isEmpty ? '[ảnh]' : shown.text;
      c.updated = DateTime.now();
      // Đã gửi: đưa ngay vào khung chat, tải lại ở nền (tải lỗi vẫn giữ tin, không còn "Đang gửi…" chờ tải).
      if (mounted) {
        setState(() {
          msgs = [...msgs, shown];
          if (shown.text.isEmpty) _sentImages.add(shown);
          pending.remove(shown);
        });
      }
      if (u != null) ChatUnsent.remove(c.key, u);
      // Lần tải bắt đầu trước khi gửi (chưa có tin này) về sau thì bỏ, chỉ nhận từ lần tải dưới đây trở đi.
      _srvApplied = _graphApplied = _loadGen + 1;
      if (mounted) load();
      if (u != null) _sendImageAfter(u);
    } catch (e) {
      if (u != null) {
        u.sending = false;
        // Rớt mạng / hết giờ chờ: Facebook có thể đã nhận tin, tải lại xem tin đã tới chưa.
        // Tin dài chia nhiều phần: phần đầu có thể đã tới (chỉ nhớ 15 phút trong bộ nhớ, tắt app là quên).
        if (isNetworkError(e) || splitMessage(shown.text).length > 1) u.unsure = true;
        ChatUnsent.save();
      }
      if (!mounted) {
        if (u == null && session.token != null) {
          plainAlert('Chưa gửi được ảnh cho ${c.customerName}', friendlyError(e)).catchError((_) {});
        }
        return;
      }
      if (u?.unsure ?? false) Future.delayed(const Duration(seconds: 3), () => mounted ? load() : null);
      setState(() {
        failed[shown] = action;
        error = 'Chưa gửi được: ${friendlyError(e)}';
      });
    }
  }

  /// Lần tải từ Facebook thấy tin "gửi lỗi vì rớt mạng": tin đã tới khách, bỏ dấu lỗi.
  void _settleUnsure(List<Message> loaded) {
    for (final u in [...?ChatUnsent.all[c.key]]) {
      if (!u.unsure || u.sending || !u.arrived(loaded, c.page.id)) continue;
      failed.remove(u.m);
      pending.remove(u.m);
      ChatUnsent.remove(c.key, u);
      // Ảnh mẫu đi kèm: vừa gửi thì gửi nốt; để lâu rồi thì đưa vào ô nhập cho người dùng quyết.
      if (DateTime.now().difference(u.m.at) < const Duration(minutes: 2)) {
        _sendImageAfter(u);
      } else {
        tplImage ??= u.tpl;
      }
    }
  }

  /// Trong bong bóng tin của Page: chỉ đang gửi / lỗi.
  /// [onBlue]: dấu nằm trên bong bóng xanh (chữ trắng); ảnh không bong bóng thì dùng màu xám / xanh.
  /// Nút của tin bot (như Messenger): viền mảnh, chữ nhỏ; trên bong bóng xanh thì màu trắng.
  Widget _botChips(List<String> titles, {bool onBlue = false}) {
    final color = onBlue ? Colors.white : Bs.blue;
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final t in titles)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              border: Border.all(color: color),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(t, style: TextStyle(color: color, fontSize: 12)),
          ),
      ],
    );
  }

  Widget _status(Message m, {bool onBlue = true}) {
    // Như Messenger: trong bong bóng chỉ báo đang gửi / lỗi; đã gửi / đã nhận / đã xem hiện dưới tin mới nhất (_delivery).
    if (!failed.containsKey(m) && !pending.contains(m)) return const SizedBox.shrink();
    final bad = failed.containsKey(m);
    final (IconData icon, Color color, String tip) = bad
        ? (Icons.error_outline, onBlue ? const Color(0xFFFFCDD5) : Bs.red, 'Chưa gửi được, chạm để gửi lại')
        : (Icons.schedule, onBlue ? Colors.white70 : Bs.text3, 'Đang gửi');
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      transitionBuilder: (w, a) => ScaleTransition(scale: a, child: w),
      child: Tooltip(
        key: ValueKey(tip),
        message: tip,
        child: Icon(icon, size: 14, color: color),
      ),
    );
  }

  /// Dưới tin mới nhất của Page (khách chưa xem): vòng tròn rỗng ✓ = đã gửi, vòng tròn đặc ✓ = đã nhận (Facebook báo đã tới máy khách).
  Widget _delivery(Message m) {
    final got = deliveredAt != null && !m.at.isAfter(deliveredAt!);
    return Tooltip(
      message: got ? 'Đã nhận' : 'Đã gửi',
      child: Icon(got ? Icons.check_circle : Icons.check_circle_outline, size: 15, color: got ? Theme.of(context).colorScheme.primary : Bs.text3),
    );
  }

  bool tools = false; // đang gõ mà bấm › : hiện lại các nút ảnh / mẫu / kịch bản

  /// Nút gọn cạnh ô nhập (như Messenger): icon tròn đặc màu chủ đạo, vùng chạm 40px.
  Widget _tool(IconData icon, String tip, VoidCallback? onTap) => IconButton(
    onPressed: onTap,
    tooltip: tip,
    icon: Icon(icon, size: 24),
    color: Theme.of(context).colorScheme.primary,
    disabledColor: Bs.text3,
    visualDensity: VisualDensity.compact,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints(minWidth: 38, minHeight: 40),
  );

  Template? tplImage; // mẫu vừa chọn có ảnh: gửi ảnh sau chữ
  DateTime? _lastFromCustomer; // tin mới nhất của khách trong khung chat (tính một lần mỗi lần vẽ)
  DateTime? _seenMark; // khách đã xem tới đâu: mốc "đã xem" của Facebook, hoặc lần khách nhắn lại (đã trả lời là đã đọc tin trước đó)

  static DateTime? _later(DateTime? a, DateTime? b) => a == null ? b : (b == null || a.isAfter(b) ? a : b);

  Future<void> sendText() async {
    final text = box.text.trim(), img = tplImage, reply = text.isEmpty ? null : replyTo;
    if (text.isEmpty && img == null) return;
    box.clear();
    setState(() {
      tplImage = null;
      tools = false; // gửi xong: lần gõ sau lại thu các nút về ›
      if (reply != null) replyTo = null;
    });
    final quote = reply == null ? null : quoteOf(reply);
    final shown = Message(text, c.page.id, DateTime.now(), const [], replyText: quote);
    final u = Unsent(shown, replyId: reply?.id, tpl: img);
    if (text.isEmpty) return _sendImageAfter(u);
    ChatUnsent.add(c.key, u);
    await _send(shown, _textAction(u));
  }

  Future<void> pickImage() async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85, maxWidth: 2048);
    if (f == null) return;
    final bytes = await f.readAsBytes();
    if (!mounted) return;
    _send(Message('', c.page.id, DateTime.now(), const []), () => sendImage(c, bytes, f.name));
  }

  List<Template> get _templates => session.vault?.templates ?? const [];

  String _fill(Template t) => fillTemplate(t.content, c.customerName, session.vault?.vars ?? const {}, pageName: c.page.name);

  void _useTemplate(Template t) {
    setState(() => tplImage = t.imageBytes != null ? t : null);
    box.text = _fill(t);
    box.selection = TextSelection.collapsed(offset: box.text.length);
  }

  /// Gửi kịch bản bot cho khách này: máy chủ bot chạy kịch bản như khách vừa bấm nút (khách bấm tiếp các nút trong đó).
  bool _sendingFlow = false; // chạm 2 lần lúc đang tải kịch bản: chỉ mở 1 bảng, không gửi 2 lần

  Future<void> sendFlow() async {
    if (_sendingFlow) return;
    _sendingFlow = true;
    try {
      await _sendFlow();
    } finally {
      _sendingFlow = false;
    }
  }

  Future<void> _sendFlow() async {
    final messenger = ScaffoldMessenger.of(context);
    List<Map> list;
    try {
      list = await flowsCall();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Không tải được kịch bản: ${friendlyError(e)}')));
      return;
    }
    if (!mounted) return;
    if (list.isEmpty) {
      messenger.showSnackBar(const SnackBar(content: Text('Chưa có kịch bản. Tạo ở Tự động › Kịch bản bot.')));
      return;
    }
    // Chọn cả kịch bản (chạy từ bước đầu) hoặc một block con bên trong.
    final pick = await showModalBottomSheet<(Map, Map?)>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true, // nhiều kịch bản / mở nhiều block: không lấn lên thanh trạng thái
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Gửi kịch bản cho khách', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
            for (final f in list)
              ExpansionTile(
                leading: const Icon(Icons.account_tree_outlined),
                title: Text('${f['name']}'),
                subtitle: Text('${(f['steps'] as List? ?? []).length} bước · chạm để chọn block'),
                children: [
                  ListTile(
                    contentPadding: const EdgeInsets.only(left: 56, right: 16),
                    leading: const Icon(Icons.play_arrow_rounded),
                    title: const Text('Gửi từ đầu'),
                    onTap: () => Navigator.pop(c, (f, null)),
                  ),
                  for (final st in (f['steps'] as List? ?? []).whereType<Map>())
                    ListTile(
                      contentPadding: const EdgeInsets.only(left: 56, right: 16),
                      dense: true,
                      leading: const Icon(Icons.subdirectory_arrow_right_rounded, size: 20),
                      title: Text(stepLabel(st), maxLines: 2, overflow: TextOverflow.ellipsis),
                      onTap: () => Navigator.pop(c, (f, st)),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
    if (pick == null) return;
    final (f, st) = pick;
    try {
      await server('run_flow', {'userToken': session.token, 'pageId': c.page.id, 'psid': c.customerId, 'flowId': f['id'], if (st != null) 'stepId': st['id']});
      messenger.showSnackBar(SnackBar(content: Text(st == null ? 'Đã gửi kịch bản "${f['name']}"' : 'Đã gửi block "${stepLabel(st)}"')));
      Future.delayed(const Duration(seconds: 3), () => mounted ? load() : null);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Chưa gửi được: ${friendlyError(e)}')));
    }
  }

  Future<void> openTemplates() async {
    if (_templates.isEmpty) {
      // Mẫu vừa tạo trên web sau lúc mở app, hoặc lần tải lúc mở app bị lỗi: hỏi lại máy chủ một lần rồi mới báo.
      final messenger = ScaffoldMessenger.of(context)..showSnackBar(const SnackBar(content: Text('Đang tải tin mẫu từ web…')));
      Object? err;
      try {
        await session.refreshVault();
      } catch (e) {
        err = e;
      }
      if (!mounted) return;
      messenger.hideCurrentSnackBar();
      if (_templates.isEmpty && err != null && !serverLocked.value) {
        messenger.showSnackBar(SnackBar(duration: const Duration(seconds: 6), content: Text('Chưa tải được tin mẫu: ${friendlyError(err)}')));
        return;
      }
    }
    final t = await showModalBottomSheet<Template>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => TemplatePicker(_templates, canAdd: true),
    );
    if (t != null) _useTemplate(t);
  }

  /// Mở báo giá / tạo đơn; [pick] = link vừa bấm 'Tạo đơn' cạnh link trong tin (điền sẵn, chọn sẵn nền tảng).
  String payStep = ''; // đang tạo đơn từ báo giá trong hội thoại: "Đang tạo 3/10 đơn…"

  /// Đã nhận tiền báo giá ngay trong hội thoại → tạo đơn Baostar (hẹn giờ thì chỉ ghi đã thu, đơn lên đúng giờ) và nhắn khách.
  Future<void> payQuote(Map q) async {
    // Như tab Đơn hàng: chỉ báo giá CHƯA thu mới "ghi nhận, chờ giờ hẹn". Đã thu (nút "Tạo đơn") thì tạo đơn ngay;
    // trước đây bấm "Tạo đơn" ở báo giá đã thu có hẹn giờ chỉ ghi nhận lại, không bao giờ tạo đơn.
    if (serverLocked.value && serverWillPlace(q)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(serverWillPlaceMsg)));
      return;
    }
    final paid = q['state'] == 'paid', later = !paid && scheduledLater(q) && !serverLocked.value;
    if (!await confirm(
      context,
      paid ? 'Tạo đơn cho ${q['payCode']}?' : 'Đã nhận ${money(quoteDue(q))} từ ${c.customerName}?',
      later
          ? 'Báo giá hẹn lên lúc ${whenText(scheduleOf(q))}: app ghi đã thu, đơn tự lên đúng giờ.'
          : scheduledLater(q)
          ? 'Báo giá đang hẹn lên lúc ${whenText(scheduleOf(q))}. Tạo đơn ngay bây giờ, không chờ giờ hẹn?'
          : 'App tạo đơn Baostar cho ${q['payCode']} rồi nhắn khách đơn đã chạy.',
    )) {
      return;
    }
    if (!mounted) return;
    void say(String t) => mounted ? ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t))) : null;
    setState(() => payStep = 'Đang ghi nhận…');
    try {
      if (later) {
        await Cloud.saveList('quotes', upsert: [paidQuote(await freshQuote(q))]);
        say('Đã ghi nhận, đơn lên lúc ${whenText(scheduleOf(q))}');
      } else {
        final ids = await placeWithProgress(context, q, onProgress: (d, n) => mounted ? setState(() => payStep = 'Đang tạo đơn $d/$n…') : null);
        var told = '';
        try {
          await sendTextTo(c, await orderDoneMsg(q, ids));
          unawaited(sendOrderTicket(c.page, c.customerId, TicketKind.paid, [q], ids: ids));
        } catch (e) {
          told = ' (nhắn khách lỗi: ${friendlyError(e)})';
          AppTask.find('order:${q['id']}')?.update(note: 'Đã tạo đơn$told');
        }
        say('Đã tạo đơn ${ids.map((i) => '#$i').join(', ')}$told');
      }
    } catch (e) {
      say('Lỗi tạo đơn: ${friendlyError(e)}');
    }
    if (mounted) setState(() => payStep = '');
  }

  /// Thanh báo giá đang chờ của khách: chờ trả / đã thu, gợi ý khi khách báo đã chuyển, nút xác nhận + chạy đơn.
  Widget _quoteBar() {
    final qs = openQuotesOf(c);
    if (qs.isEmpty) return const SizedBox.shrink();
    final q = qs.first;
    final paid = q['state'] == 'paid';
    final hint = !paid && customerSaysPaid(q, msgs.where((m) => m.fromId != c.page.id));
    return Material(
      color: hint ? Bs.greenSoft : Bs.amberSoft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
        child: Row(
          children: [
            Icon(hint ? Icons.payments : Icons.receipt_long, color: hint ? Bs.greenDark : Bs.amberDark),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${q['payCode']} · ${money(quoteDue(q))}${qs.length > 1 ? ' · +${qs.length - 1} báo giá' : ''}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    payStep.isNotEmpty
                        ? payStep
                        : paid
                        ? 'Đã thu, chưa tạo đơn'
                        : hint
                        ? 'Khách có vẻ đã chuyển khoản (nhắn / gửi ảnh), kiểm tra tài khoản'
                        : 'Chờ khách chuyển khoản',
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
            payStep.isNotEmpty
                ? const Padding(
                    padding: EdgeInsets.all(8),
                    child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : FilledButton(
                    onPressed: () => payQuote(q),
                    style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                    child: Text(paid ? 'Tạo đơn' : 'Đã nhận tiền'),
                  ),
          ],
        ),
      ),
    );
  }

  /// Thanh tiến độ đơn của khách (đang chạy / vừa xong): mỗi đơn một thẻ có thanh tiến độ, chạm mở chi tiết đơn.
  bool _ordersOpen = false; // thanh tiến độ: đang xổ hết các đơn của khách

  Widget _orderBar() {
    final os = leadFirst(trackedOrders(c));
    if (os.isEmpty) return const SizedBox.shrink();
    Future<void> open(Map o) async {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => OrderDetailScreen(o, c.pic)));
      if (mounted) setState(() {});
    }

    final many = os.length > 1, showAll = many && _ordersOpen;
    // Nhiều đơn: nút "N đơn ▾" cạnh thẻ đại diện (đơn đang chạy), chạm xổ / thu danh sách.
    final toggle = !many
        ? null
        : Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Material(
              color: showAll ? Bs.blueSoft : Bs.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: showAll ? Bs.blue : Bs.border),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => setState(() => _ordersOpen = !_ordersOpen),
                child: Tooltip(
                  message: showAll ? 'Thu gọn' : 'Xem cả ${os.length} đơn',
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.layers_outlined, size: 16, color: showAll ? Bs.blue : Bs.text2),
                            const SizedBox(width: 3),
                            Text(
                              '${os.length}',
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: showAll ? Bs.blue : Bs.text),
                            ),
                          ],
                        ),
                        Icon(showAll ? Icons.expand_less : Icons.expand_more, size: 18, color: showAll ? Bs.blue : Bs.text2),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
    return Material(
      color: Bs.surface,
      child: Container(
        decoration: const BoxDecoration(
          color: Bs.bg,
          border: Border(bottom: BorderSide(color: Bs.divider)),
        ),
        padding: const EdgeInsets.fromLTRB(10, 5, 0, 5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(child: OrderProgressCard(os.first, onTap: () => open(os.first))),
                ?toggle,
                IconButton(
                  tooltip: 'Cập nhật tiến độ đơn và like từng bài VIP',
                  visualDensity: VisualDensity.compact,
                  onPressed: _syncingOrders ? null : () => _syncOrders(manual: true),
                  icon: _syncingOrders
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.sync, size: 20),
                ),
              ],
            ),
            // Xổ xuống: các đơn còn lại, dài quá thì cuộn trong khung (không đẩy mất khung chat).
            if (showAll)
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .3),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(right: 10),
                  child: Column(
                    children: [
                      for (final o in os.skip(1))
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: OrderProgressCard(o, onTap: () => open(o)),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  final picked = <String>{}; // link khách gửi đã tick để tạo đơn hàng loạt

  /// Thanh dưới khi đã tick link: tạo đơn hàng loạt cho các link đã chọn.
  Widget _pickedBar() => picked.isEmpty
      ? const SizedBox.shrink()
      : Material(
          color: Bs.blueSoft,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text('Đã chọn ${picked.length} link', style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
                TextButton(onPressed: () => setState(picked.clear), child: const Text('Bỏ chọn')),
                FilledButton(
                  onPressed: () => createOrder(null, picked.toList()),
                  style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                  child: Text('Tạo đơn ${picked.length} link'),
                ),
              ],
            ),
          ),
        );

  Future<void> createOrder([String? pick, List<String>? picks]) async {
    // Link trong hội thoại (bài viết, trang cá nhân, video…): link khách gửi trước, rồi link Page đã nhắn; mới nhất trước.
    final links = [
      for (final mine in [false, true])
        for (final m in msgs.reversed.where((m) => (m.fromId == c.page.id) == mine)) ...orderLinksIn(m.text).take(1),
    ].toSet().toList();
    if (pick != null)
      links
        ..remove(pick)
        ..insert(0, pick);
    // Lượt nhắn gần nhất của khách (6 giờ quanh tin cuối): tin để đoán dịch vụ + số lượng, link để điền sẵn mỗi link 1 dòng.
    // Chỉ tin của khách (fromId = PSID khách), không lấy tin shop / tin chưa rõ người gửi (bảng giá shop nhắn không phải khách hỏi).
    bool fromCust(Message m) => m.fromId == c.customerId || (m.fromId.isNotEmpty && m.fromId != c.page.id && !looksLikePriceList(m.text));
    final mineAt = msgs.where(fromCust).map((m) => m.at).fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
    final recent = mineAt == null ? <Message>[] : msgs.where((m) => fromCust(m) && mineAt.difference(m.at).inHours < 6).toList();
    // Tin cũ hơn (khách hỏi giá hôm trước, hôm sau mới gửi link): thêm sau tin gần nhất để vẫn đoán được dịch vụ + số lượng,
    // nhưng chỉ trong 3 ngày và sau đơn gần nhất của khách (tin trước đó thuộc đơn cũ).
    final lastOrder = Cloud.items('orders')
        .where((o) => '${o['psid'] ?? ''}' == c.customerId)
        .fold<num>(0, (a, o) => ((o['at'] ?? 0) as num) > a ? (o['at'] as num) : a);
    final older = mineAt == null
        ? <Message>[]
        : msgs.where(
            (m) =>
                fromCust(m) &&
                !recent.contains(m) &&
                mineAt.difference(m.at).inDays < 3 &&
                m.at.millisecondsSinceEpoch > lastOrder,
          );
    final asks = [
      ...[for (final m in recent.reversed) m.text].where((t) => t.trim().isNotEmpty).take(20),
      ...[for (final m in older.toList().reversed) m.text].where((t) => t.trim().isNotEmpty).take(20),
    ];
    final batch = picks ?? (pick != null ? [pick] : [for (final m in recent) ...orderLinksIn(m.text).take(1)].toSet().toList());
    FocusManager.instance.primaryFocus?.unfocus(); // đóng bàn phím của ô nhắn trước khi mở tấm trượt
    // Báo giá ngay trong hội thoại: mở dạng tấm trượt lên, khung chat vẫn ở phía sau.
    // Không vuốt xuống để đóng (dễ mất các dòng đã thêm); chạm ra ngoài / nút back vẫn hỏi trước khi bỏ.
    final r = await showModalBottomSheet<OrderResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => FractionallySizedBox(
        heightFactor: .92,
        child: NewOrderScreen(conv: c, link: batch.isNotEmpty ? batch.last : (links.firstOrNull ?? ''), links: links, batch: batch, asks: asks),
      ),
    );
    FocusManager.instance.primaryFocus?.unfocus(); // đóng tấm trượt: không để con trỏ / bàn phím sót lại
    if (picks != null && r != null && mounted) setState(picked.clear);
    if (r == null || !mounted) return;
    final note = r.error ?? r.note ?? (r.orderId != null ? 'Đã tạo đơn ${r.orderId}' : (r.quote != null ? 'Đã gửi báo giá ${r.quote!['payCode']}' : null));
    if (note != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(note)));
    await load();
  }

  /// Bảo hành đơn cũ của khách ngay trong hội thoại.
  Future<void> warranty() async {
    FocusManager.instance.primaryFocus?.unfocus();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false,
      isDismissible: false, // chạm nhầm ra ngoài lúc đang gửi: không mất kết quả
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => FractionallySizedBox(heightFactor: .92, child: WarrantySheet(c)),
    );
    if (mounted) await load();
  }

  Future<void> openDetail() async {
    FocusManager.instance.primaryFocus?.unfocus();
    await Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerDetailScreen(c)));
    if (mounted) setState(() {});
  }

  bool _marking = false, _thanking = false, _renewing = false;

  /// Gói VIP gần nhất của khách này (các đơn cùng lần mua), chưa huỷ và chưa mua gói mới thay. [] = không có.
  List<Map> _vipOf() {
    final all = Cloud.items('orders');
    final mine = all.where((o) => '${o['pageKey']}' == c.page.id && '${o['psid'] ?? ''}' == c.customerId && isVipOrder(o) && o['status'] != 'cancelled' && !vipRenewed(o, all)).toList();
    if (mine.isEmpty) return [];
    final last = mine.reduce((a, b) => ((a['at'] ?? 0) as num) >= ((b['at'] ?? 0) as num) ? a : b), code = '${last['payCode'] ?? ''}';
    return code.isEmpty ? [last] : mine.where((o) => '${o['payCode'] ?? ''}' == code).toList();
  }

  /// Bấm tay: gửi khách tin nhắc gia hạn + báo giá + QR cho gói VIP gần nhất (không chờ tới hạn).
  Future<void> renewVip() async {
    final g = _vipOf(), m = ScaffoldMessenger.of(context);
    if (g.isEmpty) return;
    if (!await ensureBank(context) || !mounted) return;
    final sum = g.fold<num>(0, (s, o) => s + orderSell(o));
    if (!await confirm(context, 'Gửi nhắc gia hạn cho ${c.customerName}?', '${g.map((o) => '• ${custLabel(o)} · ${vipFull(o)}').join('\n')}\n\nBáo giá + QR ${money(sum)}, khách chuyển khoản là tự lên gói mới.') || !mounted) return;
    setState(() => _renewing = true);
    try {
      final q = await sendVipRenew(c, g);
      m.showSnackBar(SnackBar(content: Text('Đã gửi nhắc gia hạn + QR ${money(quoteDue(q))}')));
      if (mounted) await load();
    } catch (e) {
      m.showSnackBar(SnackBar(content: Text('Chưa gửi được nhắc gia hạn: ${friendlyError(e)}')));
    } finally {
      _renewing = false;
      if (mounted) setState(() {});
    }
  }

  /// Gửi ảnh cảm ơn + nhờ giới thiệu (mẫu ngẫu nhiên trong 8 mẫu), số liệu lấy từ các đơn đã xong của khách này.
  Future<void> thanks() async {
    final m = ScaffoldMessenger.of(context);
    setState(() => _thanking = true);
    try {
      await sendThanks(c.page, c.customerId, c.customerName, doneOf(c.page.id, c.customerId));
      m.showSnackBar(const SnackBar(content: Text('Đã gửi ảnh cảm ơn và nhờ giới thiệu')));
      if (mounted) await load();
    } catch (e) {
      m.showSnackBar(SnackBar(content: Text('Chưa gửi được ảnh cảm ơn: ${friendlyError(e)}')));
    } finally {
      _thanking = false;
      if (mounted) setState(() {});
    }
  }

  /// [messenger]: bấm Hoàn tác sau khi đã rời khung chat (thanh báo vẫn hiện ở màn trước) thì màn này đã đóng,
  /// không còn context / setState: dùng lại thanh báo cũ và vẫn gỡ / gắn lại nhãn.
  Future<void> markCustomer(bool on, [ScaffoldMessengerState? messenger]) async {
    if (_marking) return;
    final m = messenger ?? ScaffoldMessenger.of(context);
    _marking = true;
    if (mounted) setState(() {});
    try {
      await toggleLabel(c, customerLabel, on);
      m.showSnackBar(
        SnackBar(
          content: Text(on ? 'Đã đánh dấu ${c.customerName} là khách hàng' : 'Đã bỏ đánh dấu khách hàng'),
          action: SnackBarAction(label: 'Hoàn tác', onPressed: () => markCustomer(!on, m)),
        ),
      );
    } catch (e) {
      m.showSnackBar(SnackBar(content: Text('Chưa lưu được: ${friendlyError(e)}')));
    } finally {
      _marking = false;
      if (mounted) setState(() {});
    }
  }

  /// Hàng nút nhanh trên ô nhắn tin, như Meta Business Suite: Tạo đơn đặt hàng, Đánh dấu là khách hàng.
  Widget _quickActions(List<String> labels) {
    final marked = labels.contains(customerLabel);
    Widget chip(IconData icon, String text, VoidCallback? onTap, {bool on = false}) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: on ? Bs.blueSoft : Bs.bg,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 20, color: on ? Bs.blue : Bs.text),
                const SizedBox(width: 8),
                Text(
                  text,
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: on ? Bs.blue : Bs.text),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 6),
      child: Row(
        children: [
          chip(Icons.receipt_long_rounded, 'Tạo đơn đặt hàng', () => createOrder()),
          chip(Icons.shield_outlined, 'Bảo hành', warranty),
          chip(Icons.favorite_border_rounded, 'Cảm ơn', _thanking ? null : thanks),
          if (_vipOf().isNotEmpty) chip(Icons.autorenew_rounded, 'Gia hạn VIP', _renewing ? null : renewVip),
          marked
              ? chip(Icons.how_to_reg_rounded, 'Khách hàng', _marking ? null : () => markCustomer(false), on: true)
              : chip(Icons.badge_outlined, 'Đánh dấu là khách hàng', _marking ? null : () => markCustomer(true)),
          chip(Icons.sell_outlined, labels.isEmpty ? 'Thêm nhãn' : 'Nhãn (${labels.length})', openDetail),
        ],
      ),
    );
  }

  bool _labelsSynced = false;

  /// Mở hội thoại: tự gắn nhãn theo lời khách + khớp nhãn với Meta Business Suite (một lần, sau khi tải tin Facebook).
  void _syncLabels() {
    if (_labelsSynced) return;
    _labelsSynced = true;
    syncLabels(
      c,
      customerTexts: msgs.where((m) => m.fromId != c.page.id).map((m) => m.text),
    ).then((changed) => changed && mounted ? setState(() {}) : null).catchError((_) {});
  }

  Future<void> block() async {
    final ok = await bsDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Chặn ${c.customerName}?'),
        content: const Text('Người này không nhắn tin, bình luận hay thích bài trên Page được nữa. Bỏ chặn trong cài đặt Page trên Facebook.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Huỷ')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), style: TextButton.styleFrom(foregroundColor: Bs.red), child: const Text('Chặn')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await blockOnPage(c.page, psid: c.customerId);
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Đã chặn ${c.customerName}')));
  }

  Future<void> menu(String v) async {
    try {
      if (v == 'history') return await showCustomerHistory(context, c);
      if (v == 'crm') return await openDetail();
      if (v == 'block') return await block();
      final minutes = v == 'pause' ? 60 : (v == 'pause24' ? 1440 : 0);
      await server('bot', {'userToken': session.token, 'pageId': c.page.id, 'psid': c.customerId, 'minutes': minutes});
      if (mounted) setState(() => c.botPaused = minutes == 0 ? null : DateTime.now().add(Duration(minutes: minutes)));
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(minutes == 0 ? 'Đã bật lại bot cho khách này' : 'Đã tạm dừng bot với khách này')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lỗi: ${friendlyError(e)}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = [...older, ...msgs, ...pending];
    _markNew([...msgs, ...pending]);
    final primary = Theme.of(context).colorScheme.primary, maxW = MediaQuery.sizeOf(context).width * .78;
    final imgH = (200 * MediaQuery.devicePixelRatioOf(context)).round();
    // Tính một lần thay vì quét cả danh sách cho từng bong bóng (cuộn khung chat dài khỏi giật).
    _lastFromCustomer = latestAt(msgs.where((x) => x.fromId != c.page.id));
    _seenMark = _later(_later(readAt, _lastFromCustomer), lastCustomer);
    final newestMine = all
        .where((x) => x.fromId == c.page.id && !pending.contains(x))
        .fold<Message?>(null, (b, x) => b == null || !x.at.isBefore(b.at) ? x : b);
    final labels = Crm.of(c).labels;
    final window = loaded ? windowNote(_later(lastCustomer, latestAt(msgs.where((x) => x.fromId == c.customerId)))) : null;
    final seenAt = _seenMark == null ? null : latestAt(all.where((x) => x.fromId == c.page.id && !pending.contains(x) && !x.at.isAfter(_seenMark!)));
    return Scaffold(
      backgroundColor: Bs.surface,
      appBar: AppBar(
        titleSpacing: 0,
        // Như Meta Business Suite: chạm tên khách mở trang Chi tiết (giới thiệu, nhãn, ghi chú).
        title: InkWell(
          onTap: openDetail,
          borderRadius: BorderRadius.circular(8),
          child: Row(
            children: [
              customerAvatar(c, r: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      c.customerName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      labels.isEmpty ? '+ Thêm chi tiết và nhãn' : labels.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: labels.isEmpty ? Bs.text2 : Bs.blue),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          PopupMenuButton<String>(
            onSelected: menu,
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'history', child: Text('Lịch sử đơn của khách')),
              const PopupMenuItem(value: 'crm', child: Text('Chi tiết, nhãn & ghi chú')),
              const PopupMenuItem(value: 'block', child: Text('Chặn người này', style: TextStyle(color: Bs.red))),
              if (c.botPaused?.isAfter(DateTime.now()) ?? false)
                const PopupMenuItem(value: 'resume', child: Text('Bật lại bot'))
              else ...[
                const PopupMenuItem(value: 'pause', child: Text('Tạm dừng bot 1 giờ')),
                const PopupMenuItem(value: 'pause24', child: Text('Tạm dừng bot 24 giờ')),
              ],
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          loadingBar(!loaded && error.isEmpty),
          AnimatedSize(duration: Motion.fast, curve: Motion.curve, child: _quoteBar()),
          AnimatedSize(duration: Motion.fast, curve: Motion.curve, child: _orderBar()),
          AnimatedSize(duration: Motion.fast, curve: Motion.curve, child: _pickedBar()),
          Expanded(
            child: !loaded && error.isEmpty && all.isEmpty
                ? const SkeletonChat()
                : RefreshIndicator(
                    onRefresh: load,
                    child: ListView.builder(
                      reverse: true,
                      padding: const EdgeInsets.all(12),
                      itemCount: all.length + (_olderNext == null ? 0 : 1),
                      itemBuilder: (_, i) {
                        if (i == all.length) {
                          return Center(
                            child: TextButton(
                              onPressed: _loadingOlder ? null : loadOlder,
                              child: Text(_loadingOlder ? 'Đang tải tin cũ…' : 'Xem tin cũ hơn'),
                            ),
                          );
                        }
                        final m = all[all.length - 1 - i], mine = m.fromId == c.page.id, sending = pending.contains(m), bad = failed.containsKey(m);
                        // Tin mới nhất khách đã xem: hiện ảnh nhỏ của khách bên dưới như Messenger.
                        final seenHere = mine && !sending && seenAt != null && m.at == seenAt;
                        final lastMine = mine && !sending && !seenHere && m == newestMine;
                        // Tin chỉ có ảnh: hiện ảnh bo góc trơn như Messenger, không bọc bong bóng màu.
                        final bare = m.images.isNotEmpty && m.text.isEmpty && (m.replyText ?? quotes[m.id]) == null;
                        final bp = mine ? botParts(m.text) : (text: m.text, buttons: const <String>[], cards: const <({String title, List<String> buttons})>[]);
                        final bubble = Align(
                          alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                          child: Opacity(
                            opacity: sending && !bad ? .75 : 1,
                            child: Container(
                              margin: const EdgeInsets.symmetric(vertical: 3),
                              padding: bare ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              constraints: BoxConstraints(maxWidth: maxW),
                              decoration: bare ? null : BoxDecoration(color: mine ? primary : Bs.bubbleIn, borderRadius: BorderRadius.circular(18)),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  if (m.replyText ?? quotes[m.id] case final q?)
                                    Container(
                                      margin: const EdgeInsets.only(bottom: 6),
                                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                                      decoration: BoxDecoration(
                                        color: (mine ? Colors.white : Colors.black).withValues(alpha: .12),
                                        border: Border(left: BorderSide(color: mine ? Colors.white70 : Bs.blue, width: 3)),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        q,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 13, color: mine ? Colors.white70 : Bs.text2),
                                      ),
                                    ),
                                  for (final u in m.images)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 4),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(12),
                                        child: Pressable(child: GestureDetector(
                                          onTap: () => showImageFull(context, u),
                                          child: Image.network(
                                            u,
                                            height: 200,
                                            cacheHeight: imgH, // giải mã ở cỡ hiển thị, không phải ảnh gốc vài nghìn px
                                            // Link ảnh Facebook hết hạn sau vài ngày (tin lưu trên máy): hiện chỗ trống nhỏ thay vì ảnh vỡ.
                                            errorBuilder: (_, _, _) => Text('[ảnh]', style: TextStyle(color: mine && !bare ? Colors.white70 : Bs.text3)),
                                            loadingBuilder: (_, w, p) => p == null
                                                ? w
                                                : const SizedBox(width: 150, height: 200, child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
                                          ),
                                        )),
                                      ),
                                    ),
                                  // Chữ thường (SelectableText nuốt cú chạm / bấm giữ): bấm giữ tin có mục Sao chép.
                                  if (bp.text.isNotEmpty) Text(bp.text, style: TextStyle(color: mine ? Colors.white : null, fontSize: 15)),
                                  // Tin bot có nút / thẻ: hiện như khách thấy trên Messenger (bấm giữ vẫn sao chép chữ gốc).
                                  if (bp.buttons.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: _botChips(bp.buttons, onBlue: true)),
                                  if (bp.cards.isNotEmpty)
                                    SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      child: Row(
                                        children: [
                                          for (final (i, card) in bp.cards.indexed)
                                            Container(
                                              width: 150,
                                              margin: EdgeInsets.only(left: i == 0 ? 0 : 6),
                                              padding: const EdgeInsets.all(8),
                                              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    card.title,
                                                    maxLines: 2,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: const TextStyle(fontWeight: FontWeight.w600),
                                                  ),
                                                  if (card.buttons.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: _botChips(card.buttons)),
                                                ],
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  // Như PC: link khách gửi có nút Tạo đơn ngay cạnh, bấm là mở tạo đơn với link đó.
                                  if (!mine)
                                    for (final l in orderLinksIn(m.text).take(1))
                                      // Link đã chạy Baostar: chip xanh ✓ #mã; đang trong báo giá: vàng; chưa làm: nút Tạo đơn.
                                      for (final (st, ref) in [linkState(l)])
                                        // Đơn đã chạy: chip ghi luôn trạng thái + tiến độ (🚀 Đang chạy 340/1.000 #mã).
                                        for (final ord in [st == 'done' ? orderOfLink(l, ref) : null])
                                          // Nhãn nhỏ (link đã hiện trong tin): ✓ #mã đã chạy · báo giá chưa chạy · + Tạo đơn.
                                          Padding(
                                            padding: const EdgeInsets.only(top: 4),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                // Ô tick: chọn nhiều link rồi tạo đơn hàng loạt ở thanh dưới.
                                                SizedBox(
                                                  width: 24,
                                                  height: 22,
                                                  child: Checkbox(
                                                    value: picked.contains(l),
                                                    visualDensity: VisualDensity.compact,
                                                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                                    onChanged: (v) => setState(() => v == true ? picked.add(l) : picked.remove(l)),
                                                  ),
                                                ),
                                                const SizedBox(width: 4),
                                                InkWell(
                                                  // Đơn đã chạy: chạm mở chi tiết đơn (xem tiến độ, nhắn khách); chưa chạy: tạo đơn.
                                                  onTap: ord != null
                                                      ? () => Navigator.push(
                                                          context,
                                                          MaterialPageRoute(builder: (_) => OrderDetailScreen(ord, c.pic)),
                                                        ).then((_) => mounted ? setState(() {}) : null)
                                                      : () => createOrder(l),
                                                  borderRadius: BorderRadius.circular(10),
                                                  child: ord != null
                                                      ? orderStatusPill(
                                                          ord,
                                                          text: '${orderProgressLabel(ord)}${ref.isNotEmpty ? ' · #$ref' : ''}',
                                                          fontSize: 11,
                                                        )
                                                      : Container(
                                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                                          decoration: BoxDecoration(
                                                            color: st == 'done' ? Bs.greenSoft : (st == 'quote' ? Bs.amberSoft : Bs.blueSoft),
                                                            borderRadius: BorderRadius.circular(10),
                                                          ),
                                                          child: Text(
                                                            st == 'done'
                                                                ? '✓ Đã chạy${ref.isNotEmpty ? ' #$ref' : ''}'
                                                                : (st == 'quote' ? '⏳ Báo giá $ref' : '+ Tạo đơn'),
                                                            style: TextStyle(
                                                              fontSize: 11,
                                                              fontWeight: FontWeight.w600,
                                                              color: st == 'done' ? Bs.greenDark : (st == 'quote' ? Bs.amberDark : Bs.blue),
                                                            ),
                                                          ),
                                                        ),
                                                ),
                                              ],
                                            ),
                                          ),
                                  if (sending && m.text.isEmpty) Text('Đang gửi ảnh…', style: TextStyle(color: bare ? Bs.text2 : Colors.white)),
                                  // Tin bot gửi dạng nút bấm / thẻ: Facebook không trả chữ → ghi nhãn thay vì bong bóng trống.
                                  if (!sending && m.text.isEmpty && m.images.isEmpty)
                                    Text(
                                      _sentImages.contains(m) ? 'Đã gửi ảnh' : '🔘 Tin có nút bấm / thẻ',
                                      style: TextStyle(color: mine ? Colors.white70 : Colors.black54, fontStyle: FontStyle.italic),
                                    ),
                                  const SizedBox(height: 2),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          bad ? '${_unsentOf(m)?.unsure ?? false ? 'Chưa chắc đã gửi' : 'Chưa gửi được'} · chạm để gửi lại, giữ để bỏ' : (sending ? 'Đang gửi…' : hm(m.at)),
                                          style: TextStyle(fontSize: 11, color: mine && !bare ? Colors.white70 : Bs.text2),
                                        ),
                                      ),
                                      if (mine) ...[const SizedBox(width: 4), _status(m, onBlue: !bare)],
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                        final item = Column(
                          crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                          children: [
                            if (i == all.length - 1 || !DateUtils.isSameDay(m.at, all[all.length - 2 - i].at))
                              Center(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 8),
                                  child: Text(dayLabel(m.at), style: const TextStyle(fontSize: 12, color: Bs.text3)),
                                ),
                              ),
                            bad
                                ? Pressable(child: GestureDetector(onTap: () => _resend(m), onLongPress: () => _dropFailed(m), child: bubble))
                                : sending
                                ? bubble
                                : Pressable(child: GestureDetector(onLongPress: () => messageActions(m), child: bubble)),
                            // Cảm xúc Page đã thả: nằm đè mép dưới bong bóng như Messenger; chạm để đổi / gỡ.
                            if (reactions[m.id] case final r? when m.id.isNotEmpty)
                              Transform.translate(
                                offset: const Offset(0, -8),
                                child: Pressable(child: GestureDetector(
                                  onTap: () => messageActions(m),
                                  child: Container(
                                    margin: const EdgeInsets.symmetric(horizontal: 10),
                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(color: Bs.divider),
                                    ),
                                    child: Text(r, style: const TextStyle(fontSize: 14)),
                                  ),
                                )),
                              ),
                            if (lastMine) Padding(padding: const EdgeInsets.only(top: 1, bottom: 4, right: 2), child: _delivery(m)),
                            if (seenHere)
                              Padding(
                                padding: const EdgeInsets.only(top: 1, bottom: 4, right: 2),
                                child: Tooltip(message: 'Đã xem', child: avatar(c.pic, c.customerName, r: 8)),
                              ),
                          ],
                        );
                        // Tin vừa gửi / tin mới đến: bật lên từ góc bong bóng như Messenger. Tin cũ đứng yên.
                        if (!sending && !_animSig.contains(_sig(m))) return item;
                        return BubbleIn(key: ObjectKey(m), mine: mine, child: item);
                      },
                    ),
                  ),
          ),
          if (error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                children: [
                  Expanded(child: Text(error, style: const TextStyle(color: Bs.red))),
                  TextButton(onPressed: load, child: const Text('Tải lại')),
                ],
              ),
            ),
          // Gõ phím chỉ vẽ lại gợi ý mẫu + nút gửi, không vẽ lại cả khung chat.
          ValueListenableBuilder(
            valueListenable: box,
            builder: (_, v, _) {
              final slash = v.text.startsWith('/') && !v.text.contains('\n') ? foldVi(v.text.substring(1)) : null;
              if (slash == null) return const SizedBox.shrink();
              return Column(
                children: [
                  for (final t in _templates.where((t) => foldVi('${t.shortcut} ${t.title}').contains(slash)).take(5))
                    ListTile(
                      dense: true,
                      leading: tplThumb(t, size: 36) ?? const Icon(Icons.bolt),
                      title: Text(t.shortcut.isEmpty ? t.title : '/${t.shortcut} · ${t.title}'),
                      subtitle: Text(t.content, maxLines: 1, overflow: TextOverflow.ellipsis),
                      onTap: () => _useTemplate(t),
                    ),
                ],
              );
            },
          ),
          if (replyTo case final r?)
            Container(
              padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Bs.divider)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.reply, color: Bs.blue, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          r.fromId == c.page.id ? 'Đang trả lời chính mình' : 'Đang trả lời ${c.customerName}',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                        Text(
                          quoteOf(r),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, color: Bs.text2),
                        ),
                      ],
                    ),
                  ),
                  IconButton(tooltip: 'Bỏ trả lời', icon: const Icon(Icons.close, size: 20), onPressed: () => setState(() => replyTo = null)),
                ],
              ),
            ),
          if (tplImage != null)
            ListTile(
              dense: true,
              leading: tplThumb(tplImage!, size: 40),
              title: const Text('Ảnh kèm tin mẫu, gửi sau chữ'),
              trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => tplImage = null)),
            ),
          if (window != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: Row(
                children: [
                  const Icon(Icons.schedule, size: 16, color: Bs.amberDark),
                  const SizedBox(width: 6),
                  Expanded(child: Text(window, style: const TextStyle(fontSize: 12, color: Bs.amberDark))),
                ],
              ),
            ),
          _quickActions(labels),
          DecoratedBox(
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: Bs.divider)),
            ),
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(2, 6, 2, 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    // Như Messenger: đang gõ thì thu các nút về 1 nút ›, chạm để mở lại.
                    ValueListenableBuilder(
                      valueListenable: box,
                      builder: (_, v, _) => v.text.isNotEmpty && !tools
                          ? _tool(Icons.chevron_right, 'Thêm', () => setState(() => tools = true))
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _tool(Icons.image_rounded, 'Gửi ảnh', pickImage),
                                _tool(Icons.bolt_rounded, 'Tin mẫu', openTemplates),
                                _tool(Icons.account_tree_rounded, 'Gửi kịch bản', sendFlow),
                              ],
                            ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: TextField(
                        controller: box,
                        focusNode: boxFocus,
                        minLines: 1,
                        maxLines: 2, // Văn: tự cao lên tối đa 2 dòng, dài hơn thì cuộn trong ô
                        onTap: () => setState(() => tools = false),
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(
                          hintText: 'Nhắn tin… (/ để chọn mẫu)',
                          hintMaxLines: 1,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          fillColor: Bs.bg,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide.none),
                          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide.none),
                          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide.none),
                        ),
                      ),
                    ),
                    ValueListenableBuilder(
                      valueListenable: box,
                      builder: (_, v, _) => _tool(Icons.send_rounded, 'Gửi', v.text.trim().isEmpty && tplImage == null ? null : sendText),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class TemplatePicker extends StatefulWidget {
  final List<Template> all;
  final bool canAdd; // có nút tạo mẫu mới, tạo xong hiện ngay trong danh sách
  const TemplatePicker(this.all, {super.key, this.canAdd = false});
  @override
  State<TemplatePicker> createState() => TemplatePickerState();
}

class TemplatePickerState extends State<TemplatePicker> {
  String q = '';
  late List<Template> all = widget.all;

  Future<void> _add() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const QuickRepliesScreen(add: true)));
    if (mounted) setState(() => all = session.vault?.templates ?? const []);
  }

  @override
  Widget build(BuildContext context) {
    final list = all.where((t) => foldVi('${t.title} ${t.shortcut} ${t.content}').contains(q)).toList();
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .7,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              autofocus: all.isNotEmpty,
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Tìm tin mẫu'),
              onChanged: (v) => setState(() => q = foldVi(v.trim())),
            ),
          ),
          if (widget.canAdd)
            ListTile(
              leading: const Icon(Icons.add, color: Bs.blue),
              title: const Text('Tạo mẫu mới', style: TextStyle(color: Bs.blue, fontWeight: FontWeight.w600)),
              onTap: _add,
            ),
          if (all.isEmpty)
            EmptyState(
              icon: Icons.bolt,
              text: serverLocked.value
                  ? 'Máy chủ bot đang bị khoá nên chưa lấy được mẫu từ máy tính. Mẫu tạo ở đây dùng được ngay, máy chủ mở lại thì tự gộp.'
                  : 'Chưa có tin mẫu.',
            )
          else if (list.isEmpty)
            const EmptyState(icon: Icons.search_off, text: 'Không có tin mẫu khớp.'),
          Expanded(
            child: ListView.builder(
              itemCount: list.length,
              itemBuilder: (_, i) => ListTile(
                leading: tplThumb(list[i]),
                title: Text(list[i].shortcut.isEmpty ? list[i].title : '${list[i].title}  /${list[i].shortcut}'),
                subtitle: Text(list[i].content, maxLines: 2, overflow: TextOverflow.ellipsis),
                onTap: () => Navigator.pop(context, list[i]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
