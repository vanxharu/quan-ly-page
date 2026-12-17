import 'dart:math';

import 'package:flutter/material.dart';

import 'activity.dart';
import 'api.dart';
import 'baostar.dart';
import 'botsettings.dart';
import 'flows.dart';
import 'crm.dart';
import 'dashboard.dart';
import 'inbox.dart';
import 'main.dart';
import 'bulkpost.dart';
import 'goldtime.dart';
import 'post.dart';
import 'posts.dart';
import 'theme.dart';

class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key});
  @override
  Widget build(BuildContext context) {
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
                item(Icons.dashboard_outlined, Bs.blue, 'Tổng quan các Page', 'Lịch đăng, bài gần nhất, bình luận 24h, cảnh báo', const DashboardScreen()),
                item(Icons.insights_outlined, Bs.blue, 'Số liệu Page', 'Tin khách, khách mới, giờ đông khách (7 ngày)', const StatsScreen()),
                item(
                  Icons.post_add_outlined,
                  Bs.blue,
                  'Đăng bài',
                  'Tạo bài + ảnh bằng ChatGPT, đăng ngay, hẹn giờ hoặc qua Business Suite',
                  const PostScreen(),
                ),
                item(Icons.library_add_outlined, Bs.blue, 'Tạo nhiều bài', 'Nhiều bài cho nhiều Page một lần, tự xếp vào giờ vàng', const BulkPostScreen()),
                item(Icons.view_list_outlined, Bs.blue, 'Bài đã đăng / đã lên lịch', 'Xem tương tác, sửa, xoá, đổi giờ, đăng ngay', const PostsScreen()),
                item(Icons.alarm, Bs.amber, 'Giờ vàng & nhắc lên bài', 'Sửa giờ vàng, thông báo nhắc trước giờ đăng', const GoldenHoursScreen()),
                item(Icons.campaign_outlined, Bs.cyan, 'Gửi tin hàng loạt', 'Cho khách nhắn trong 24 giờ qua', const BulkScreen()),
                item(Icons.bolt, Bs.cyan, 'Tin nhắn nhanh', 'Sửa tin mẫu "/" (dùng chung với PC)', const QuickRepliesScreen()),
                item(Icons.history, Bs.text2, 'Nhật ký hoạt động', 'Trả lời, ẩn, thích, nhắn riêng, xoá bình luận đã làm', const ActivityScreen()),
              ],
            ),
          ),
          const SectionHeader('Tự động hoá'),
          FadeSlideIn(
            index: 2,
            child: BsGroup(
              children: [
                item(Icons.smart_toy_outlined, Bs.green, 'Cài đặt bot', 'Bật/tắt, trả lời theo từ khoá, menu Messenger', const BotSettingsScreen()),
                item(Icons.account_tree_outlined, Bs.blue, 'Kịch bản bot', 'Thẻ bảng giá có ảnh, khách tự đặt đơn', const FlowsScreen()),
              ],
            ),
          ),
          const SectionHeader('Cài đặt'),
          FadeSlideIn(
            index: 3,
            child: BsGroup(children: [item(Icons.settings_outlined, Bs.text2, 'Cài đặt', 'Baostar, thông báo, cập nhật, tài khoản', const SettingsScreen())]),
          ),
        ],
      ),
    );
  }
}

/// Số liệu 7 ngày từ máy chủ bot + người theo dõi từ Facebook.
class StatsScreen extends StatefulWidget {
  const StatsScreen({super.key});
  @override
  State<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends State<StatsScreen> {
  Map pages = {};
  List<int> hours = List.filled(24, 0);
  final followers = <String, int?>{};
  String error = '';
  bool loading = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() => loading = true);
    for (final p in session.pages) {
      pageFollowers(p).then((n) => mounted ? setState(() => followers[p.id] = n) : null).catchError((_) {});
    }
    try {
      final r = await server('stats', {'userToken': session.token});
      pages = r['pages'] as Map? ?? {};
      final hs = r['hours'];
      // Máy chủ cũ trả [] khi chưa có Page: luôn giữ đủ 24 giờ để biểu đồ không lỗi.
      hours = hs is List && hs.length == 24 ? [for (final h in hs) (h as num? ?? 0).toInt()] : List.filled(24, 0);
      error = '';
    } catch (e) {
      error = friendlyError(e);
    }
    if (mounted) setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final top = hours.reduce(max);
    final busiest = top == 0 ? -1 : hours.indexOf(top);
    int sum(String k) => pages.values.fold<int>(0, (s, p) => s + (((p as Map)[k] ?? 0) as num).toInt());
    return Scaffold(
      appBar: AppBar(title: const Text('Số liệu 7 ngày'), bottom: loadingBar(loading)),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            if (error.isNotEmpty) errorBanner(error, margin: const EdgeInsets.only(bottom: 8)),
            const Padding(
              padding: EdgeInsets.fromLTRB(4, 4, 4, 8),
              child: Text('Tổng quan', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            ),
            Row(
              children: [
                _box(Icons.chat_bubble_outline, 'Tin khách gửi', '${sum('inbound')}', Bs.gradBlue),
                const SizedBox(width: 8),
                _box(Icons.person_outline, 'Khách nhắn', '${sum('customers')}', Bs.gradTeal),
                const SizedBox(width: 8),
                _box(Icons.reply, 'Page trả lời', '${sum('outbound')}', Bs.gradGreen),
              ],
            ),
            const SizedBox(height: 12),
            BsGroup(
              margin: EdgeInsets.zero,
              padding: const EdgeInsets.all(16),
              children: [
                Text(busiest < 0 ? 'Giờ đông khách' : 'Giờ đông khách nhất: ${busiest}h–${busiest + 1}h', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 12),
                SizedBox(
                  height: 120,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (var h = 0; h < 24; h++)
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Container(
                                height: top == 0 ? 2 : max(2, 96 * hours[h] / top),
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
            const Padding(
              padding: EdgeInsets.fromLTRB(4, 16, 4, 8),
              child: Text('Theo Page', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            ),
            BsGroup(
              margin: EdgeInsets.zero,
              children: [
                for (final p in session.pages)
                  ListTile(
                    leading: avatar(p.picture, p.name),
                    title: Text(p.name),
                    subtitle: Text(
                      pages[p.id] == null
                          ? 'Chưa có dữ liệu máy chủ bot${followers[p.id] != null ? ' · ${followers[p.id]} người theo dõi' : ''}'
                          : '${pages[p.id]['inbound']} tin khách · ${pages[p.id]['customers']} khách · ${pages[p.id]['outbound']} tin trả lời'
                                '${followers[p.id] != null ? ' · ${followers[p.id]} người theo dõi' : ''}',
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _box(IconData icon, String label, String v, List<Color> colors) => Expanded(
    child: Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: colors, begin: Alignment.topLeft, end: Alignment.bottomRight),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: Colors.white),
          const SizedBox(height: 8),
          Text(
            v,
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: Colors.white),
          ),
          Text(label, style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: .9))),
        ],
      ),
    ),
  );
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
  int done = 0;

  @override
  void initState() {
    super.initState();
    box.addListener(() => setState(() {}));
    load();
  }

  @override
  void dispose() {
    stop = true; // rời màn hình = dừng gửi
    super.dispose();
  }

  Future<void> load() async {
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
    ..addAll(_list.map((c) => c.key));

  Future<void> send() async {
    final targets = _list.where((c) => picked.contains(c.key)).toList();
    final text = box.text.trim(), bytes = image?.imageBytes;
    if (targets.isEmpty || (text.isEmpty && bytes == null)) return;
    if (!await confirm(context, 'Gửi cho ${targets.length} khách?', 'Gửi lần lượt, mỗi khách cách nhau khoảng 2 giây. Có thể bấm Dừng bất cứ lúc nào.')) return;
    setState(() {
      sending = true;
      stop = false;
      done = 0;
      result.clear();
      showList = true;
    });
    var ok = 0, fail = 0;
    for (final c in targets) {
      if (stop || !mounted) break;
      setState(() => result[c.key] = null);
      try {
        if (text.isNotEmpty) await sendToPsid(c.page, c.customerId, fillTemplate(text, c.customerName, session.vault?.vars ?? const {}), test: true);
        // Gắn mã bot (test: true) để máy chủ không coi là nhân viên chat tay rồi cho bot im lặng với cả danh sách.
        if (bytes != null) await sendImage(c, bytes, 'mau.jpg', test: true);
        ok++;
        result[c.key] = true;
        picked.remove(c.key); // bấm gửi lại (sau Dừng) không nhắn trùng khách đã nhận
      } on ApiError catch (e) {
        fail++;
        result[c.key] = false;
        // Meta báo vượt giới hạn: dừng để không bị khoá tính năng nhắn tin.
        if ([4, 17, 32, 613].contains(e.code) || '${e.code}'.startsWith('800')) {
          if (mounted) setState(() => status = 'Dừng vì Meta giới hạn: ${e.message}');
          break;
        }
      } catch (_) {
        fail++;
        result[c.key] = false;
      }
      if (mounted) {
        setState(() {
          done++;
          status = 'Đã gửi $ok / ${targets.length}${fail > 0 ? ' · lỗi $fail' : ''}';
        });
      }
      await Future.delayed(Duration(milliseconds: 1500 + Random().nextInt(1000)));
    }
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
    final preview = fillTemplate(box.text, sample?.customerName ?? 'Khách', session.vault?.vars ?? const {});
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
                  if (sending) LinearProgressIndicator(value: n == 0 ? null : done / n, minHeight: 6, borderRadius: BorderRadius.circular(3)),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(status, style: const TextStyle(fontSize: 13)),
                  ),
                ],
                SizedBox(
                  width: double.infinity,
                  child: sending
                      ? OutlinedButton.icon(
                          onPressed: () => setState(() => stop = true),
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
                    Row(
                      children: [
                        TextButton(
                          onPressed: sending ? null : () => setState(() => n == list.length ? picked.clear() : _selectAll()),
                          child: Text(n == list.length ? 'Bỏ chọn hết' : 'Chọn hết'),
                        ),
                        const Spacer(),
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
