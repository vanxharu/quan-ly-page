import 'package:flutter/material.dart';

import 'api.dart';
import 'inbox.dart';
import 'main.dart';

/// Bình luận mới trên các bài gần đây của mọi Page: trả lời, thích, ẩn, nhắn riêng.
class CommentsScreen extends StatefulWidget {
  const CommentsScreen({super.key});
  @override
  State<CommentsScreen> createState() => CommentsScreenState();
}

/// Home gọi refresh() khi chọn thẻ Bình luận (IndexedStack giữ màn từ lúc mở app).
final commentsKey = GlobalKey<CommentsScreenState>();

class CommentsScreenState extends State<CommentsScreen> {
  List<FbComment> list = [];
  final errors = <String>[];
  bool loading = false, loaded = false;
  String? pageFilter;

  Future<void> refresh() async {
    if (loading || session.pages.isEmpty) return;
    setState(() => loading = true);
    errors.clear();
    final all = <FbComment>[];
    await Future.wait(session.pages.map((p) => loadComments(p).then(all.addAll).catchError((e) => errors.add('${p.name}: $e'))));
    all.sort((a, b) => b.at.compareTo(a.at));
    if (mounted) {
      setState(() {
        list = all;
        loading = false;
        loaded = true;
      });
    }
  }

  String lastError = ''; // lỗi lần gửi trước, hiện trong bảng trả lời mở lại (bảng che mất snack)

  Future<bool> act(FbComment c, Future<void> Function() f, String done) async {
    try {
      await f();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
      if (mounted) setState(() {});
      return true;
    } catch (e) {
      // (#200) thiếu quyền: tài khoản đăng nhập từ bản cũ chưa cấp quyền bình luận.
      final hint = '$e'.contains('(#200)') ? '\nĐăng xuất rồi đăng nhập lại để cấp quyền bình luận.' : '';
      lastError = 'Lỗi: $e$hint';
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(lastError)));
      return false;
    }
  }

  /// initial: chữ đã gõ khi gửi lỗi (mở lại để gửi tiếp, không phải gõ lại).
  Future<void> reply(FbComment c, {bool private = false, String? initial, String? error}) async {
    final box = TextEditingController(text: initial ?? (private ? 'Chào ${c.fromName}, shop nhắn riêng cho bạn nè ❤️' : ''));
    final text = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.of(ctx).viewInsets.bottom + 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(private ? 'Nhắn riêng cho ${c.fromName}' : 'Trả lời ${c.fromName}', style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 8),
            TextField(
              controller: box,
              autofocus: true,
              minLines: 2,
              maxLines: 6,
              decoration: InputDecoration(errorText: error, errorMaxLines: 4),
            ),
            const SizedBox(height: 8),
            FilledButton(onPressed: () => Navigator.pop(ctx, box.text.trim()), child: const Text('Gửi')),
          ],
        ),
      ),
    );
    if (text == null || text.isEmpty) return;
    final ok = private
        ? await act(c, () async {
            try {
              await privateReply(c, text);
            } on ApiError catch (e) {
              // Facebook chỉ cho nhắn riêng 1 lần mỗi bình luận.
              if (e.code != 10900 && !e.message.contains('already')) rethrow;
              c.privateSent = true;
              throw ApiError('Mỗi bình luận chỉ nhắn riêng được 1 lần', e.code);
            }
            c.privateSent = true;
          }, 'Đã nhắn riêng cho ${c.fromName}')
        : await act(c, () async {
            await replyComment(c, text);
            c.replies++; // lỗi thì không tăng số trả lời
          }, 'Đã trả lời');
    if (ok || !mounted) return;
    if (private && c.privateSent) return setState(() {}); // đã nhắn riêng trước đó: khoá nút
    if (lastError.contains('(#200)')) return; // thiếu quyền: gửi lại vẫn lỗi, để snack hướng dẫn hiện ra
    await reply(c, private: private, initial: text, error: lastError);
  }

  @override
  Widget build(BuildContext context) {
    if (!loaded && !loading && session.pages.isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => refresh());
    final shown = list.where((c) => pageFilter == null || c.page.id == pageFilter).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bình luận'),
        actions: [
          if (session.pages.length > 1)
            PopupMenuButton<String>(
              icon: const Icon(Icons.filter_list),
              // '' = tất cả: Flutter coi kết quả null là huỷ chọn nên không gọi onSelected.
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
                        Flexible(child: Text(p.name)),
                      ],
                    ),
                  ),
              ],
            ),
        ],
        bottom: loading ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2)) : null,
      ),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: ListView(
          children: [
            for (final e in errors)
              ListTile(
                dense: true,
                leading: const Icon(Icons.warning_amber, color: Colors.orange),
                title: Text(e),
              ),
            if (loaded && shown.isEmpty)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: Text('Chưa có bình luận mới.')),
              ),
            for (final c in shown)
              Card(
                margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 4, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          avatar(c.page.picture, c.page.name, r: 10),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '${c.page.name} · ${c.postText.isEmpty ? 'bài viết' : c.postText}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12, color: Colors.black54),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          avatar(c.fromId.isEmpty ? '' : '$graph/${c.fromId}/picture?type=small&access_token=${c.page.token}', c.fromName, r: 16),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text('${c.fromName} · ${ago(c.at)}', style: const TextStyle(fontWeight: FontWeight.w600)),
                          ),
                        ],
                      ),
                      Text(c.message, style: TextStyle(color: c.hidden ? Colors.black38 : null)),
                      Row(
                        children: [
                          if (c.hidden) const Text('Đã ẩn', style: TextStyle(fontSize: 12, color: Colors.orange)),
                          if (c.hidden && c.replies > 0) const SizedBox(width: 8),
                          if (c.replies > 0) Text('${c.replies} trả lời', style: const TextStyle(fontSize: 12, color: Colors.black54)),
                          const Spacer(),
                          IconButton(
                            tooltip: 'Thích',
                            icon: Icon(c.liked ? Icons.thumb_up : Icons.thumb_up_outlined, size: 20),
                            onPressed: c.liked
                                ? null
                                : () => act(c, () async {
                                    await likeComment(c);
                                    c.liked = true;
                                  }, 'Đã thích'),
                          ),
                          IconButton(tooltip: 'Trả lời', icon: const Icon(Icons.reply, size: 20), onPressed: () => reply(c)),
                          IconButton(
                            tooltip: c.privateSent ? 'Đã nhắn riêng' : 'Nhắn riêng',
                            icon: const Icon(Icons.send_outlined, size: 20),
                            onPressed: c.privateSent ? null : () => reply(c, private: true),
                          ),
                          IconButton(
                            tooltip: c.hidden ? 'Hiện lại' : 'Ẩn',
                            icon: Icon(c.hidden ? Icons.visibility : Icons.visibility_off_outlined, size: 20),
                            onPressed: () => act(c, () async {
                              await hideComment(c, !c.hidden);
                              c.hidden = !c.hidden;
                            }, c.hidden ? 'Đã hiện lại' : 'Đã ẩn'),
                          ),
                        ],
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
}
