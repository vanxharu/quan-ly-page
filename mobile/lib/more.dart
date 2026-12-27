import 'dart:math';

import 'package:flutter/material.dart';

import 'activity.dart';
import 'api.dart';
import 'assets.dart';
import 'baostar.dart';
import 'botsettings.dart';
import 'crm.dart';
import 'dashboard.dart';
import 'inbox.dart';
import 'insights.dart';
import 'main.dart';
import 'social.dart';
import 'taskbar.dart';
import 'theme.dart';

class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key});
  // Dựng lại khi đổi Page đang quản lý (Cài đặt › Áp dụng) để thẻ đầu đếm đúng số Page đã chọn.
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: session, builder: (context, _) => _build(context));

  Widget _build(BuildContext context) {
    void open(Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    Widget item(IconData i, Color c, String t, String sub, Widget page) => ListTile(
      leading: BsIcon(i, color: c),
      title: Text(t),
      subtitle: Text(sub),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => open(page),
    );
    final pages = session.pages;
    return Scaffold(
      appBar: AppBar(title: const Text('Menu')),
      body: ListView(
        padding: const EdgeInsets.only(top: 12, bottom: 24),
        children: [
          // Thẻ tài khoản: các Page đang quản lý (giống ô chọn tài khoản doanh nghiệp).
          FadeSlideIn(
            child: Pressable(
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 12),
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(colors: Bs.gradBlue, begin: Alignment.topLeft, end: Alignment.bottomRight),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [BoxShadow(color: Bs.blue.withValues(alpha: .25), blurRadius: 10, offset: const Offset(0, 4))],
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: ListTile(
                    textColor: Colors.white,
                    iconColor: Colors.white,
                    contentPadding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
                    leading: SizedBox(
                      width: 52,
                      height: 40,
                      child: Stack(
                        children: [
                          for (var i = 0; i < pages.length && i < 3; i++)
                            Positioned(
                              left: i * 12.0,
                              child: CircleAvatar(radius: 20, backgroundColor: Bs.surface, child: avatar(pages[i].picture, pages[i].name, r: 18)),
                            ),
                          if (pages.isEmpty) const BsIcon(Icons.storefront_outlined, color: Colors.white, size: 40),
                        ],
                      ),
                    ),
                    title: Text(
                      pages.length == 1 ? pages.first.name : '${pages.length} Page',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      pages.length > 1 ? pages.map((p) => p.name).join(', ') : 'Trang đang quản lý',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white.withValues(alpha: .9)),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => open(const SettingsScreen()),
                  ),
                ),
              ),
            ),
          ),
          const SectionHeader('Công cụ'),
          FadeSlideIn(
            index: 1,
            child: BsGroup(
              children: [
                item(
                  Icons.insights_outlined,
                  Bs.blue,
                  'Tổng quan & số liệu Page',
                  'Biểu đồ tin khách 7 ngày, từng Page, lịch đăng, cảnh báo',
                  const DashboardScreen(),
                ),
                item(
                  Icons.bar_chart,
                  Bs.green,
                  'Thông tin chi tiết Page',
                  'Lượt xem, người xem, tương tác 7/28 ngày, bài hàng đầu, kế hoạch tuần',
                  const InsightsScreen(),
                ),
                item(Icons.send_outlined, Bs.blue, 'Đăng 3 nền tảng', 'Một bài lên Facebook, Threads, Instagram, tự bình luận nối tiếp', const SocialScreen()),
                item(Icons.campaign_outlined, Bs.cyan, 'Gửi tin hàng loạt', 'Cho khách nhắn trong 24 giờ qua', const BulkScreen()),
                item(Icons.bolt, Bs.cyan, 'Tin nhắn nhanh', 'Sửa tin mẫu "/" (dùng chung với PC)', const QuickRepliesScreen()),
                item(Icons.rocket_launch_outlined, Bs.amber, 'Tài sản của tôi', 'Lên đơn Baostar cho Page, bài viết; tự lên đơn bài mới', const AssetsScreen()),
                item(Icons.history, Bs.text2, 'Nhật ký hoạt động', 'Trả lời, ẩn, thích, nhắn riêng, xoá bình luận đã làm', const ActivityScreen()),
              ],
            ),
          ),
          const SectionHeader('Cài đặt'),
          FadeSlideIn(
            index: 2,
            child: BsGroup(children: [item(Icons.settings_outlined, Bs.text2, 'Cài đặt', 'Baostar, thông báo, cập nhật, tài khoản', const SettingsScreen())]),
          ),
        ],
      ),
    );
  }
}

/// Gửi một tin cho nhiều khách của một Page. Chỉ khách nhắn trong 24 giờ qua (chính sách Messenger).
class BulkScreen extends StatefulWidget {
  const BulkScreen({super.key});
  @override
  State<BulkScreen> createState() => _BulkScreenState();
}

/// Gửi tin hàng loạt cho khách còn trong 24 giờ: chọn Page (ô nhỏ trên cùng), lọc nhãn, chọn người nhận có ảnh,
/// soạn từ tin mẫu (kèm ảnh), xem trước, gửi lần lượt có thanh tiến độ và trạng thái từng khách.
class _BulkScreenState extends State<BulkScreen> {
  String? pageId; // null = mọi Page
  String? label;
  List<Conversation> all = [];
  final picked = <String>{};
  final result = <String, bool?>{}; // key → null đang gửi, true xong, false lỗi
  final box = TextEditingController();
  Template? image; // tin mẫu có ảnh: gửi ảnh sau chữ
  String status = '';
  bool loading = false, sending = false, stop = false, showList = true;
  int done = 0, total = 0; // đã xử lý / tổng khách của lượt đang gửi
  static AppTask? _task; // lượt gửi đang chạy, kể cả khi đã rời màn hình
  static final _got = <String>{}; // khách đã nhận (hoặc có thể đã nhận) từ lúc mở màn: tải lại danh sách không tự tick lại

  @override
  void initState() {
    super.initState();
    if (_task?.ended ?? true) {
      _got.clear();
      _textSent.clear();
    }
    box.addListener(() => setState(() {}));
    load();
  }

  Future<void> load() async {
    if (sending) return;
    setState(() => loading = true);
    try {
      all = (await serverConversations(session.token!, session.pages)).where(_open).toList();
      status = '';
    } catch (e) {
      status = 'Không tải được khách: ${friendlyError(e)}';
    }
    if (mounted) {
      setState(() {
        loading = false;
        _selectAll();
      });
    }
  }

  /// Còn trong 24 giờ được nhắn (chừa 10 phút); xét lại theo giờ hiện tại, màn mở lâu thì khách hết hạn tự rời danh sách.
  static bool _open(Conversation c) => c.lastCustomer != null && DateTime.now().difference(c.lastCustomer!) < const Duration(hours: 23, minutes: 50);
  List<Conversation> get _list =>
      all.where((c) => _open(c) && (pageId == null || c.page.id == pageId) && (label == null || Crm.of(c).labels.contains(label))).toList();
  void _selectAll() => picked
    ..clear()
    ..addAll(_list.map((c) => c.key).where((k) => !_got.contains(k)));

  static final _textSent = <String, String>{}; // khách → chữ đã gửi được từ lúc mở màn

  Future<void> send() async {
    final targets = _list.where((c) => picked.contains(c.key)).toList();
    final text = box.text.trim(), bytes = image?.imageBytes;
    if (targets.isEmpty || (text.isEmpty && bytes == null)) return;
    // Lượt trước còn chạy ở nền: không chạy song song, tránh một khách nhận 2 lần.
    if (_task?.ended == false) return setState(() => status = 'Lượt gửi trước chưa xong, xem thanh tiến trình trên đầu.');
    if (!await confirm(
      context,
      'Gửi cho ${targets.length} khách?',
      'Gửi lần lượt, mỗi khách cách nhau khoảng 2 giây. Rời màn hình vẫn gửi tiếp, bấm Dừng bất cứ lúc nào.',
    )) {
      return;
    }
    if (!mounted || sending || _task?.ended == false) return;
    final token = session.token;
    final task = _task = AppTask('bulk', 'Nhắn ${targets.length} khách', targets.length, onStop: () => mounted ? setState(() => stop = true) : stop = true);
    setState(() {
      sending = true;
      stop = false;
      done = 0;
      total = targets.length;
      result.clear();
      showList = true;
    });
    var ok = 0, fail = 0, unsure = 0;
    for (final c in targets) {
      if (stop || session.token != token) break; // đăng xuất thì thôi
      task.update(note: 'Đang gửi: ${c.customerName}');
      result[c.key] = null;
      if (mounted) setState(() {});
      try {
        // Chữ đã tới khách ở lần trước (lần đó ảnh lỗi): gửi lại chỉ gửi ảnh, khách không nhận chữ 2 lần.
        if (text.isNotEmpty && _textSent[c.key] != text) {
          await sendToPsid(c.page, c.customerId, fillTemplate(text, c.customerName, session.vault?.vars ?? const {}, pageName: c.page.name), test: true);
          _textSent[c.key] = text;
        }
        // Gắn mã bot (test: true) để máy chủ không coi là nhân viên chat tay rồi cho bot im lặng với cả danh sách.
        if (bytes != null) await sendImage(c, bytes, 'mau.jpg', test: true);
        task.update(ok: ++ok);
        result[c.key] = true;
        _got.add(c.key);
        picked.remove(c.key); // bấm gửi lại (sau Dừng) không nhắn trùng khách đã nhận
      } on ApiError catch (e) {
        task.update(fail: ++fail, note: '${c.customerName}: ${friendlyError(e)}');
        result[c.key] = false;
        // Meta báo vượt giới hạn: dừng để không bị khoá tính năng nhắn tin.
        if ([4, 17, 32, 613].contains(e.code) || '${e.code}'.startsWith('800')) {
          status = 'Dừng vì Meta giới hạn: ${e.message}';
          task.end(status);
          break;
        }
      } catch (e) {
        task.update(fail: ++fail, note: '${c.customerName}: ${friendlyError(e)}');
        result[c.key] = false;
        // Rớt mạng / hết giờ chờ: Facebook có thể đã nhận tin. Bỏ chọn khách này để bấm Gửi lại không nhắn trùng;
        // muốn gửi lại thì mở hội thoại xem tin đã tới chưa rồi tick lại.
        if (isNetworkError(e)) {
          unsure++;
          _got.add(c.key);
          picked.remove(c.key);
        }
      }
      if (mounted) {
        setState(() {
          done++;
          status =
              'Đã gửi $ok / ${targets.length}${fail > 0 ? ' · lỗi $fail' : ''}'
              '${unsure > 0 ? ' ($unsure khách mất mạng lúc gửi, có thể đã nhận: đã bỏ chọn, xem hội thoại trước khi gửi lại)' : ''}';
        });
      }
      await Future.delayed(Duration(milliseconds: 1500 + Random().nextInt(1000)));
    }
    if (!task.ended) task.end(unsure > 0 ? '$unsure khách mất mạng lúc gửi, có thể đã nhận: xem hội thoại trước khi gửi lại' : null);
    if (mounted) setState(() => sending = false);
  }

  Future<void> pickTemplate() async {
    final t = await showModalBottomSheet<Template>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => TemplatePicker(session.vault!.templates),
    );
    if (t == null) return;
    setState(() {
      box.text = t.content;
      image = t.imageBytes != null ? t : null;
    });
  }

  Widget _pagePill() {
    final cur = session.pages.where((p) => p.id == pageId).firstOrNull;
    return PopupMenuButton<String>(
      enabled: !sending,
      onSelected: (v) => setState(() {
        pageId = v.isEmpty ? null : v;
        _selectAll();
      }),
      itemBuilder: (_) => [
        PopupMenuItem(value: '', child: Text('Tất cả Page (${all.length})')),
        for (final p in session.pages)
          PopupMenuItem(
            value: p.id,
            child: Row(
              children: [
                avatar(p.picture, p.name, r: 12),
                const SizedBox(width: 8),
                Flexible(child: Text('${p.name} (${all.where((c) => c.page.id == p.id).length})', overflow: TextOverflow.ellipsis)),
              ],
            ),
          ),
      ],
      child: Container(
        margin: const EdgeInsets.only(right: 12),
        padding: const EdgeInsets.fromLTRB(4, 4, 6, 4),
        decoration: BoxDecoration(color: Bs.bg, borderRadius: BorderRadius.circular(20)),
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

  Widget _section(IconData icon, String title, Widget child, {Widget? action}) => Card(
    margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              BsIcon(icon, size: 28),
              const SizedBox(width: 10),
              Expanded(
                child: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              ),
              ?action,
            ],
          ),
          const SizedBox(height: 6),
          child,
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final list = _list;
    final n = picked.where((k) => list.any((c) => c.key == k)).length;
    final labels = {for (final c in all.where((c) => pageId == null || c.page.id == pageId)) ...Crm.of(c).labels}.toList()..sort();
    final cs = Theme.of(context).colorScheme;
    final sample = list.where((c) => picked.contains(c.key)).firstOrNull;
    final preview = fillTemplate(box.text, sample?.customerName ?? 'Khách', session.vault?.vars ?? const {}, pageName: sample?.page.name ?? '');
    return Scaffold(
      appBar: AppBar(title: const Text('Gửi hàng loạt'), actions: [if (session.pages.length > 1) _pagePill()], bottom: loadingBar(loading)),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: Bs.surface,
          border: Border(top: BorderSide(color: Bs.divider)),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (sending || status.isNotEmpty) ...[
                  if (sending) LinearProgressIndicator(value: total == 0 ? null : done / total, minHeight: 6, borderRadius: BorderRadius.circular(3)),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(status, style: const TextStyle(fontSize: 13)),
                  ),
                ],
                SizedBox(
                  width: double.infinity,
                  child: sending
                      ? OutlinedButton.icon(
                          onPressed: stop ? null : () => _task?.stop(),
                          icon: const Icon(Icons.stop_circle_outlined),
                          label: const Text('Dừng'),
                        )
                      : FilledButton.icon(
                          onPressed: n == 0 || (box.text.trim().isEmpty && image == null) ? null : send,
                          icon: const Icon(Icons.send),
                          label: Text(n == 0 ? 'Chọn người nhận' : 'Gửi cho $n khách'),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          padding: const EdgeInsets.only(top: 6, bottom: 12),
          children: [
            _section(
              Icons.edit_note,
              'Nội dung',
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: box,
                    enabled: !sending,
                    minLines: 3,
                    maxLines: 8,
                    decoration: const InputDecoration(hintText: 'Nhập tin, {tên_khách} sẽ thay bằng tên từng khách'),
                  ),
                  if (image != null)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: tplThumb(image!, size: 40),
                      title: const Text('Gửi kèm ảnh của tin mẫu'),
                      trailing: IconButton(icon: const Icon(Icons.close), onPressed: sending ? null : () => setState(() => image = null)),
                    ),
                  if (box.text.trim().isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text('Xem trước (${sample?.customerName ?? 'khách'} sẽ thấy):', style: const TextStyle(fontSize: 12, color: Bs.text2)),
                    const SizedBox(height: 4),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Container(
                        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * .75),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(color: cs.primary, borderRadius: BorderRadius.circular(18)),
                        child: Text(preview, style: const TextStyle(color: Colors.white)),
                      ),
                    ),
                  ],
                ],
              ),
              action: (session.vault?.templates ?? const []).isEmpty
                  ? null
                  : TextButton.icon(onPressed: sending ? null : pickTemplate, icon: const Icon(Icons.bolt, size: 18), label: const Text('Tin mẫu')),
            ),
            _section(
              Icons.people_alt_outlined,
              'Người nhận · $n / ${list.length} khách còn trong 24 giờ',
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (labels.isNotEmpty)
                    SizedBox(
                      height: 34,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (final l in [null, ...labels])
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                visualDensity: VisualDensity.compact,
                                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                labelStyle: const TextStyle(fontSize: 12),
                                showCheckmark: false,
                                label: Text(l ?? 'Mọi khách'),
                                selected: label == l,
                                onSelected: sending
                                    ? null
                                    : (_) => setState(() {
                                        label = l;
                                        _selectAll();
                                      }),
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (!loading && list.isEmpty)
                    const Padding(padding: EdgeInsets.all(12), child: Text('Không có khách nào nhắn trong 24 giờ qua (theo máy chủ bot).')),
                  if (list.isNotEmpty)
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        TextButton(
                          onPressed: sending ? null : () => setState(() => n == list.length ? picked.clear() : picked.addAll(list.map((c) => c.key))),
                          child: Text(n == list.length ? 'Bỏ chọn hết' : 'Chọn hết'),
                        ),
                        TextButton.icon(
                          onPressed: () => setState(() => showList = !showList),
                          icon: Icon(showList ? Icons.expand_less : Icons.expand_more),
                          label: Text(showList ? 'Thu gọn' : 'Xem danh sách'),
                        ),
                      ],
                    ),
                  if (showList)
                    for (final c in list)
                      InkWell(
                        onTap: sending ? null : () => setState(() => picked.contains(c.key) ? picked.remove(c.key) : picked.add(c.key)),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Checkbox(
                                value: picked.contains(c.key),
                                onChanged: sending ? null : (v) => setState(() => v == true ? picked.add(c.key) : picked.remove(c.key)),
                              ),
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
                                      style: const TextStyle(fontWeight: FontWeight.w500),
                                    ),
                                    Text(
                                      c.snippet,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12, color: Bs.text2),
                                    ),
                                  ],
                                ),
                              ),
                              if (result.containsKey(c.key))
                                result[c.key] == null
                                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                                    : Icon(result[c.key]! ? Icons.check_circle : Icons.error, color: result[c.key]! ? Bs.green : Bs.red, size: 20)
                              else
                                _hoursLeft(c),
                            ],
                          ),
                        ),
                      ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Còn bao lâu hết 24 giờ được nhắn (đỏ khi dưới 2 giờ).
  Widget _hoursLeft(Conversation c) {
    final left = const Duration(hours: 24) - DateTime.now().difference(c.lastCustomer!);
    final h = left.inHours, urgent = left < const Duration(hours: 2);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: urgent ? Bs.redSoft : Bs.greenSoft, borderRadius: BorderRadius.circular(10)),
      child: Text(
        left <= Duration.zero ? 'hết hạn' : (h > 0 ? 'còn ${h}g' : 'còn ${left.inMinutes}p'),
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: urgent ? Bs.red : Bs.green),
      ),
    );
  }
}
