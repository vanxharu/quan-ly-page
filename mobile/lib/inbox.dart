import 'package:flutter/material.dart';

import 'api.dart';
import 'main.dart';

/// Hộp thư chung mọi Page (lọc theo Page), mới nhất lên đầu.
class InboxScreen extends StatefulWidget {
  const InboxScreen({super.key});
  @override
  State<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends State<InboxScreen> {
  List<Conversation> convs = [];
  final errors = <String>[];
  String? pageFilter;
  bool loading = false;

  @override
  void initState() {
    super.initState();
    session.addListener(_onSession);
    refresh();
  }

  @override
  void dispose() {
    session.removeListener(_onSession);
    super.dispose();
  }

  void _onSession() {
    if (convs.isEmpty && session.pages.isNotEmpty && !loading) refresh();
  }

  Future<void> refresh() async {
    if (loading) return;
    setState(() => loading = true);
    errors.clear();
    final all = <Conversation>[];
    // Mỗi Page một lời gọi, chạy song song; Page lỗi không chặn Page khác.
    await Future.wait(
      session.pages.map(
        (p) => loadConversations(p).then(all.addAll).catchError((e) {
          errors.add('${p.name}: $e');
        }),
      ),
    );
    all.sort((a, b) => b.updated.compareTo(a.updated));
    if (mounted)
      setState(() {
        convs = all;
        loading = false;
      });
  }

  @override
  Widget build(BuildContext context) {
    final shown = pageFilter == null ? convs : convs.where((c) => c.page.id == pageFilter).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tin nhắn'),
        actions: [
          PopupMenuButton<String?>(
            icon: const Icon(Icons.filter_list),
            onSelected: (v) => setState(() => pageFilter = v),
            itemBuilder: (_) => [
              const PopupMenuItem(value: null, child: Text('Tất cả Page')),
              for (final p in session.pages) PopupMenuItem(value: p.id, child: Text(p.name)),
            ],
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: ListView(
          children: [
            if (loading && convs.isEmpty) const LinearProgressIndicator(),
            for (final e in errors)
              ListTile(
                dense: true,
                leading: const Icon(Icons.warning_amber, color: Colors.orange),
                title: Text(e),
              ),
            if (!loading && shown.isEmpty)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: Text('Chưa có hội thoại. Kéo xuống để tải lại.')),
              ),
            for (final c in shown)
              ListTile(
                leading: avatar('', c.customerName),
                title: Text(c.customerName, style: TextStyle(fontWeight: c.unread > 0 ? FontWeight.bold : null)),
                subtitle: Text('${c.page.name} · ${c.snippet}', maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(ago(c.updated), style: const TextStyle(fontSize: 12)),
                    if (c.unread > 0) Badge(label: Text('${c.unread}')),
                  ],
                ),
                onTap: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => ChatScreen(c)));
                  refresh();
                },
              ),
          ],
        ),
      ),
    );
  }
}

String ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'vừa xong';
  if (d.inHours < 1) return '${d.inMinutes} phút';
  if (d.inDays < 1) return '${d.inHours} giờ';
  return '${t.day}/${t.month}';
}

class ChatScreen extends StatefulWidget {
  final Conversation conv;
  const ChatScreen(this.conv, {super.key});
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  List<Message> msgs = [];
  final box = TextEditingController();
  String error = '';
  bool sending = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final m = await loadMessages(widget.conv);
      if (mounted) setState(() => msgs = m);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> send() async {
    final text = box.text.trim();
    if (text.isEmpty || sending) return;
    setState(() {
      sending = true;
      error = '';
    });
    try {
      await sendText(widget.conv, text);
      box.clear();
      await load();
    } catch (e) {
      setState(() => error = '$e');
    }
    if (mounted) setState(() => sending = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.conv;
    return Scaffold(
      appBar: AppBar(
        title: ListTile(contentPadding: EdgeInsets.zero, title: Text(c.customerName), subtitle: Text(c.page.name)),
      ),
      body: Column(
        children: [
          Expanded(
            child: RefreshIndicator(
              onRefresh: load,
              child: ListView.builder(
                reverse: true,
                padding: const EdgeInsets.all(12),
                itemCount: msgs.length,
                itemBuilder: (_, i) {
                  final m = msgs[msgs.length - 1 - i], mine = m.fromId == c.page.id;
                  return Align(
                    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      margin: const EdgeInsets.symmetric(vertical: 3),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * .75),
                      decoration: BoxDecoration(color: mine ? const Color(0xFF6D28D9) : Colors.grey.shade200, borderRadius: BorderRadius.circular(16)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final u in m.images) Padding(padding: const EdgeInsets.only(bottom: 4), child: Image.network(u, height: 180)),
                          if (m.text.isNotEmpty) SelectableText(m.text, style: TextStyle(color: mine ? Colors.white : null)),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          if (error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(error, style: const TextStyle(color: Colors.red)),
            ),
          SafeArea(
            child: Row(
              children: [
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: box,
                    minLines: 1,
                    maxLines: 4,
                    decoration: const InputDecoration(hintText: 'Nhập tin nhắn…'),
                  ),
                ),
                IconButton(onPressed: sending ? null : send, icon: const Icon(Icons.send)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
