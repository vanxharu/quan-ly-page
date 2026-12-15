import 'package:flutter/material.dart';

import 'api.dart';
import 'inbox.dart';
import 'main.dart';
import 'theme.dart';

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
            for (final e in errors) errorBanner(e),
            if (loaded && shown.isEmpty)
              const Padding(
                padding: EdgeInsets.all(48),
                child: Column(
                  children: [
                    BsIcon(Icons.mode_comment_outlined, size: 56),
                    SizedBox(height: 12),
                    Text('Chưa có bình luận mới.', style: TextStyle(color: Bs.text2)),
                  ],
                ),
              ),
            const SizedBox(height: 6),
            for (final c in shown)
              Card(
                margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 6, 4),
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
                              style: const TextStyle(fontSize: 12, color: Bs.text2),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          avatar(c.fromId.isEmpty ? '' : '$graph/${c.fromId}/picture?type=small&access_token=${c.page.token}', c.fromName, r: 18),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(c.fromName, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                                Text(ago(c.at), style: const TextStyle(fontSize: 12, color: Bs.text3)),
                              ],
                            ),
                          ),
                          if (c.hidden)
                            const Padding(
                              padding: EdgeInsets.only(right: 8),
                              child: BsTag('Đã ẩn', color: Bs.orange),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Text(c.message, style: TextStyle(fontSize: 15, color: c.hidden ? Bs.text3 : null)),
                      ),
                      const SizedBox(height: 4),
                      const Divider(endIndent: 8),
                      Row(
                        children: [
                          if (c.replies > 0) Text('${c.replies} trả lời', style: const TextStyle(fontSize: 12, color: Bs.text2)),
                          const Spacer(),
                          IconButton(
                            tooltip: 'Thích',
                            icon: Icon(c.liked ? Icons.thumb_up : Icons.thumb_up_outlined, size: 20, color: Bs.blue),
                            onPressed: c.liked
                                ? null
                                : () => act(c, () async {
                                    await likeComment(c);
                                    c.liked = true;
                                  }, 'Đã thích'),
                          ),
                          IconButton(
                            tooltip: 'Trả lời',
                            icon: const Icon(Icons.reply, size: 20, color: Bs.green),
                            onPressed: () => reply(c),
                          ),
                          IconButton(
                            tooltip: c.privateSent ? 'Đã nhắn riêng' : 'Nhắn riêng',
                            icon: Icon(Icons.send_outlined, size: 20, color: c.privateSent ? Bs.text3 : Bs.purple),
                            onPressed: c.privateSent ? null : () => reply(c, private: true),
                          ),
                          IconButton(
                            tooltip: c.hidden ? 'Hiện lại' : 'Ẩn',
                            icon: Icon(c.hidden ? Icons.visibility : Icons.visibility_off_outlined, size: 20, color: Bs.orange),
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
