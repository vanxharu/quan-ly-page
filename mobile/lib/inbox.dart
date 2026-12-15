import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'baostar.dart';
import 'cloud.dart';
import 'crm.dart';
import 'main.dart';
import 'push.dart';

/// Hộp thư chung mọi Page. Hiện ngay bản lưu trên máy + máy chủ bot, rồi cập nhật từ Facebook ở nền.
class InboxScreen extends StatefulWidget {
  const InboxScreen({super.key});
  @override
  State<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends State<InboxScreen> {
  List<Conversation> convs = [];
  final errors = <String>[];
  String? pageFilter, labelFilter;
  String search = '';
  bool loading = false;

  @override
  void initState() {
    super.initState();
    session.addListener(_onSession);
    Push.incoming.addListener(_onIncoming);
    _loadCache().then((_) => refresh());
    // Đang mở app: hỏi máy chủ bot mỗi 15 giây (một lời gọi CSDL, không tốn hạn mức Facebook).
    _poll = Timer.periodic(const Duration(seconds: 15), (_) {
      if (session.token != null && !loading) serverConversations(session.token!, session.pages).then(_merge).catchError((_) {});
    });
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

  @override
  void dispose() {
    session.removeListener(_onSession);
    Push.incoming.removeListener(_onIncoming);
    _poll?.cancel();
    super.dispose();
  }

  void _onSession() {
    if (convs.isEmpty && session.pages.isNotEmpty && !loading) refresh();
  }

  Map<String, FbPage> get _pages => {for (final p in session.pages) p.id: p};

  Future<void> _loadCache() async {
    final raw = (await SharedPreferences.getInstance()).getString('convCache');
    if (raw == null) return;
    final pages = _pages;
    final list = [
      for (final r in (jsonDecode(raw) as List).whereType<Map>())
        if (pages['${r['page_id']}'] != null) Conversation.fromRow(pages['${r['page_id']}']!, r),
    ];
    if (mounted && convs.isEmpty) setState(() => convs = list);
  }

  Future<void> _saveCache() async => (await SharedPreferences.getInstance()).setString('convCache', jsonEncode([for (final c in convs.take(300)) c.toRow()]));

  void _merge(Iterable<Conversation> fresh) {
    if (mounted) setState(() => convs = mergeConversations(convs, fresh));
  }

  Future<void> refresh() async {
    if (loading || session.token == null || session.pages.isEmpty) return;
    setState(() => loading = true);
    errors.clear();
    // 1) Máy chủ bot: một lời gọi, có tên + ảnh khách. 2) Facebook: từng Page song song, Page lỗi không chặn Page khác.
    final fromServer = serverConversations(session.token!, session.pages).then(_merge).catchError((_) {});
    final fromGraph = Future.wait(
      session.pages.map(
        (p) => loadConversations(p).then(_merge).catchError((e) {
          errors.add('${p.name}: $e');
        }),
      ),
    );
    await Future.wait([fromServer, fromGraph]);
    await _saveCache();
    if (mounted) setState(() => loading = false);
    _fillPics();
  }

  // Hội thoại lấy từ Facebook không kèm ảnh khách: hỏi Graph từng khách (6 khách một lượt), mỗi khách một lần.
  final _picTried = <String>{}, _picRetried = <String>{};
  Future<void> _fillPics() async {
    final todo = convs.where((c) => c.pic.isEmpty && _picTried.add(c.key)).take(100).toList();
    for (var i = 0; i < todo.length; i += 6) {
      await Future.wait(
        todo.skip(i).take(6).map((c) async {
          final p = await profilePic(c);
          if (p.isNotEmpty) c.pic = p;
        }),
      );
      if (mounted) setState(() {});
    }
    if (todo.isNotEmpty) _saveCache();
  }

  // Link ảnh Facebook hết hạn sau vài ngày → lấy link mới (một lần mỗi khách).
  void _picBroken(Conversation c) {
    if (!_picRetried.add(c.key)) return;
    c.pic = '';
    _picTried.remove(c.key);
    _fillPics();
  }

  @override
  Widget build(BuildContext context) {
    final q = search.toLowerCase();
    final shown = convs
        .where(
          (c) =>
              (pageFilter == null || c.page.id == pageFilter) &&
              (labelFilter == null || Crm.of(c).labels.contains(labelFilter)) &&
              (q.isEmpty || '${c.customerName} ${c.snippet}'.toLowerCase().contains(q)),
        )
        .toList();
    final unread = convs.where((c) => c.unread > 0).length;
    return Scaffold(
      appBar: AppBar(
        title: Text(unread > 0 ? 'Tin nhắn ($unread chưa đọc)' : 'Tin nhắn'),
        bottom: loading ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2)) : null,
      ),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: SearchBar(
                  hintText: 'Tìm khách hoặc nội dung',
                  leading: const Icon(Icons.search),
                  elevation: const WidgetStatePropertyAll(0),
                  onChanged: (v) => setState(() => search = v),
                ),
              ),
            ),
            if (session.pages.length > 1)
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 48,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    children: [
                      _chip(null, 'Tất cả'),
                      for (final p in session.pages) _chip(p.id, p.name, pic: p.picture),
                    ],
                  ),
                ),
              ),
            if (Crm.all().isNotEmpty)
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 44,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    children: [
                      for (final l in Crm.all())
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: FilterChip(label: Text(l), selected: labelFilter == l, onSelected: (v) => setState(() => labelFilter = v ? l : null)),
                        ),
                    ],
                  ),
                ),
              ),
            for (final e in errors)
              SliverToBoxAdapter(
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.warning_amber, color: Colors.orange),
                  title: Text(e),
                ),
              ),
            if (shown.isEmpty)
              SliverFillRemaining(hasScrollBody: false, child: Center(child: Text(loading ? 'Đang tải…' : 'Chưa có hội thoại. Kéo xuống để tải lại.'))),
            SliverList.builder(itemCount: shown.length, itemBuilder: (_, i) => _tile(shown[i])),
          ],
        ),
      ),
    );
  }

  Widget _chip(String? id, String label, {String pic = ''}) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: ChoiceChip(
      avatar: pic.isEmpty ? null : CircleAvatar(backgroundImage: NetworkImage(pic)),
      label: Text(label, overflow: TextOverflow.ellipsis),
      selected: pageFilter == id,
      onSelected: (_) => setState(() => pageFilter = id),
    ),
  );

  Widget _tile(Conversation c) {
    final bold = c.unread > 0;
    return ListTile(
      leading: customerAvatar(c, onBroken: () => _picBroken(c)),
      title: Row(
        children: [
          Expanded(
            child: Text(
              c.customerName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: bold ? FontWeight.bold : null),
            ),
          ),
          Text(ago(c.updated), style: TextStyle(fontSize: 12, color: bold ? Theme.of(context).colorScheme.primary : Colors.black54)),
        ],
      ),
      subtitle: Row(
        children: [
          Expanded(
            child: Text(
              c.snippet,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: bold ? FontWeight.w600 : null, color: bold ? Colors.black87 : null),
            ),
          ),
          for (final l in Crm.of(c).labels.take(2))
            Container(
              margin: const EdgeInsets.only(left: 4),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(color: Colors.blue.shade50, borderRadius: BorderRadius.circular(8)),
              child: Text(l, style: const TextStyle(fontSize: 11)),
            ),
          if (bold) Badge(label: Text('${c.unread}')),
        ],
      ),
      onTap: () async {
        setState(() => c.unread = 0);
        await Navigator.push(context, MaterialPageRoute(builder: (_) => ChatScreen(c)));
        _saveCache();
      },
    );
  }
}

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
          child: CircleAvatar(radius: 10, backgroundColor: Colors.white, child: avatar(c.page.picture, c.page.name, r: 8.5)),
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
}

String hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

class ChatScreen extends StatefulWidget {
  final Conversation conv;
  const ChatScreen(this.conv, {super.key});
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  List<Message> msgs = [];
  final pending = <Message>[]; // tin đang gửi: hiện ngay
  final box = TextEditingController();
  String error = '';
  bool fromGraph = false;

  Conversation get c => widget.conv;

  @override
  void initState() {
    super.initState();
    box.addListener(() => setState(() {}));
    Push.incoming.addListener(_onIncoming);
    ChatOpen.key = c.key;
    load();
  }

  void _onIncoming() {
    final d = Push.incoming.value;
    if (d == null || '${d['pageId']}_${d['psid']}' != c.key) return;
    setState(() => msgs = [...msgs, Message('${d['text'] ?? ''}', c.customerId, DateTime.tryParse('${d['at']}')?.toLocal() ?? DateTime.now(), const [])]);
  }

  @override
  void dispose() {
    Push.incoming.removeListener(_onIncoming);
    if (ChatOpen.key == c.key) ChatOpen.key = null;
    super.dispose();
  }

  Future<void> load() async {
    // Máy chủ bot trả nhanh (chỉ chữ) → hiện trước; Facebook có đủ ảnh/tệp → thay vào khi về.
    if (!fromGraph && session.token != null) {
      serverMessages(session.token!, c)
          .then((m) {
            if (mounted && !fromGraph && m.isNotEmpty) setState(() => msgs = m);
          })
          .catchError((_) {});
    }
    try {
      final m = await loadMessages(c);
      if (mounted)
        setState(() {
          msgs = m;
          fromGraph = true;
          error = '';
        });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> _send(Message shown, Future<void> Function() action) async {
    setState(() {
      pending.add(shown);
      error = '';
    });
    try {
      await action();
      c.snippet = shown.text.isEmpty ? '[ảnh]' : shown.text;
      c.updated = DateTime.now();
      await load();
    } catch (e) {
      if (mounted) setState(() => error = 'Chưa gửi được: $e');
    }
    if (mounted) setState(() => pending.remove(shown));
  }

  void sendText() {
    final text = box.text.trim();
    if (text.isEmpty) return;
    box.clear();
    _send(Message(text, c.page.id, DateTime.now(), const []), () => sendTextTo(c, text));
  }

  Future<void> pickImage() async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85, maxWidth: 2048);
    if (f == null) return;
    final bytes = await f.readAsBytes();
    _send(Message('', c.page.id, DateTime.now(), const []), () => sendImage(c, bytes, f.name));
  }

  List<Template> get _templates => session.vault?.templates ?? const [];

  String _fill(Template t) => fillTemplate(t.content, c.customerName, session.vault?.vars ?? const {});

  void _useTemplate(Template t) {
    box.text = _fill(t);
    box.selection = TextSelection.collapsed(offset: box.text.length);
  }

  Future<void> openTemplates() async {
    if (_templates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Chưa có tin mẫu. Tạo ở tab Mẫu tin trên web, app tự đồng bộ.')));
      return;
    }
    final t = await showModalBottomSheet<Template>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => TemplatePicker(_templates),
    );
    if (t != null) _useTemplate(t);
  }

  Future<void> createOrder() async {
    // Link khách gửi gần nhất trong hội thoại (bài viết, trang cá nhân, video…).
    final link =
        msgs.reversed.where((m) => m.fromId != c.page.id).map((m) => RegExp(r'https?://\S+').firstMatch(m.text)?[0]).whereType<String>().firstOrNull ?? '';
    final r = await Navigator.push<OrderResult>(
      context,
      MaterialPageRoute(
        builder: (_) => NewOrderScreen(conv: c, link: link),
      ),
    );
    if (r == null || !mounted) return;
    if (r.orderId != null) box.text = 'Shop đã tạo đơn #${r.orderId} cho bạn rồi ạ, đơn đang chạy, bạn để ý giúp shop nhé ❤️';
    final q = r.quote;
    if (q == null) return;
    try {
      await sendTextTo(c, quoteText(q));
      final qr = qrUrl(invoice, q);
      if (qr.isNotEmpty) await sendImageUrl(c, qr);
      await load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Đã lưu báo giá nhưng gửi khách lỗi: $e')));
    }
  }

  Future<void> menu(String v) async {
    try {
      if (v == 'crm') {
        if (await editCrm(context, c) && mounted) setState(() {});
        return;
      }
      final minutes = v == 'pause' ? 60 : (v == 'pause24' ? 1440 : 0);
      await server('bot', {'userToken': session.token, 'pageId': c.page.id, 'psid': c.customerId, 'minutes': minutes});
      setState(() => c.botPaused = minutes == 0 ? null : DateTime.now().add(Duration(minutes: minutes)));
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(minutes == 0 ? 'Đã bật lại bot cho khách này' : 'Đã tạm dừng bot với khách này')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lỗi: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = [...msgs, ...pending];
    final slash = box.text.startsWith('/') && !box.text.contains('\n') ? box.text.substring(1).toLowerCase() : null;
    final suggest = slash == null ? const <Template>[] : _templates.where((t) => '${t.shortcut} ${t.title}'.toLowerCase().contains(slash)).take(5).toList();
    final primary = Theme.of(context).colorScheme.primary;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(
          children: [
            customerAvatar(c, r: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(c.customerName, maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(c.page.name, style: const TextStyle(fontSize: 12, color: Colors.black54)),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(onPressed: createOrder, tooltip: 'Báo giá / tạo đơn', icon: const Icon(Icons.add_shopping_cart)),
          PopupMenuButton<String>(
            onSelected: menu,
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'crm', child: Text('Nhãn & ghi chú')),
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
          Expanded(
            child: RefreshIndicator(
              onRefresh: load,
              child: ListView.builder(
                reverse: true,
                padding: const EdgeInsets.all(12),
                itemCount: all.length,
                itemBuilder: (_, i) {
                  final m = all[all.length - 1 - i], mine = m.fromId == c.page.id, sending = pending.contains(m);
                  return Align(
                    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                    child: Opacity(
                      opacity: sending ? .6 : 1,
                      child: Container(
                        margin: const EdgeInsets.symmetric(vertical: 3),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * .78),
                        decoration: BoxDecoration(color: mine ? primary : const Color(0xFFF0F0F3), borderRadius: BorderRadius.circular(18)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            for (final u in m.images)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.network(u, height: 200)),
                              ),
                            if (m.text.isNotEmpty) SelectableText(m.text, style: TextStyle(color: mine ? Colors.white : null, fontSize: 15)),
                            if (sending && m.text.isEmpty) const Text('Đang gửi ảnh…', style: TextStyle(color: Colors.white)),
                            const SizedBox(height: 2),
                            Text(sending ? 'đang gửi…' : hm(m.at), style: TextStyle(fontSize: 11, color: mine ? Colors.white70 : Colors.black45)),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          if (error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Text(error, style: const TextStyle(color: Colors.red)),
            ),
          for (final t in suggest)
            ListTile(
              dense: true,
              leading: const Icon(Icons.bolt),
              title: Text(t.shortcut.isEmpty ? t.title : '/${t.shortcut} · ${t.title}'),
              subtitle: Text(t.content, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () => _useTemplate(t),
            ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  IconButton(onPressed: pickImage, tooltip: 'Gửi ảnh', icon: const Icon(Icons.image_outlined)),
                  IconButton(onPressed: openTemplates, tooltip: 'Tin mẫu', icon: const Icon(Icons.bolt)),
                  Expanded(
                    child: TextField(
                      controller: box,
                      minLines: 1,
                      maxLines: 5,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        hintText: 'Nhắn tin, gõ / để chọn mẫu',
                        filled: true,
                        isDense: true,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: box.text.trim().isEmpty ? null : sendText,
                    icon: Icon(Icons.send, color: primary),
                  ),
                ],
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
  const TemplatePicker(this.all, {super.key});
  @override
  State<TemplatePicker> createState() => TemplatePickerState();
}

class TemplatePickerState extends State<TemplatePicker> {
  String q = '';
  @override
  Widget build(BuildContext context) {
    final list = widget.all.where((t) => '${t.title} ${t.shortcut} ${t.content}'.toLowerCase().contains(q)).toList();
    return SizedBox(
      height: MediaQuery.of(context).size.height * .7,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              autofocus: true,
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Tìm tin mẫu'),
              onChanged: (v) => setState(() => q = v.toLowerCase()),
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: list.length,
              itemBuilder: (_, i) => ListTile(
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
