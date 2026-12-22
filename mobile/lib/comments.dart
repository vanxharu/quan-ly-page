import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'activity.dart';
import 'api.dart';
import 'baostar.dart' show foldVi;
import 'inbox.dart';
import 'main.dart';
import 'pageapi.dart';
import 'pageextra.dart' show blockOnPage;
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
  bool onlyUnanswered = false; // chỉ hiện bình luận chưa ai trả lời / chưa nhắn riêng
  DateTime? loadedAt;

  /// Chọn thẻ Bình luận: giữ danh sách cũ, chỉ tải lại khi đã quá 2 phút (trước đây lần nào chuyển thẻ cũng tải lại).
  void opened() {
    if (!loaded || loadedAt == null || DateTime.now().difference(loadedAt!) > const Duration(minutes: 2)) refresh();
  }

  bool _again = false; // có yêu cầu tải lại lúc đang tải (vd đổi Page ở Cài đặt): tải xong thì tải lại một lần

  Future<void> refresh() async {
    if (loading) {
      _again = true;
      return;
    }
    if (session.pages.isEmpty) return;
    setState(() => loading = true);
    errors.clear();
    final all = <FbComment>[];
    // Bình luận máy chủ bot lưu qua webhook: thấy cả bình luận ở bài cũ mà app không đọc tới. Máy chủ lỗi / chưa kết nối thì bỏ qua.
    final tok = session.token;
    final saved = tok == null ? Future.value(<FbComment>[]) : serverComments(tok, session.pages).catchError((_) => <FbComment>[]);
    await Future.wait(
      session.pages.map(
        (p) => loadComments(p).then(all.addAll).catchError((e) {
          errors.add('${p.name}: ${cleanErr(e)}');
          all.addAll(list.where((c) => c.page.id == p.id)); // rớt mạng: giữ bình luận đang hiện của Page đó
        }),
      ),
    );
    final have = {for (final c in all) c.id};
    all.addAll(await withPostTexts(await withCommentState([for (final c in await saved) if (!have.contains(c.id)) c])));
    // Bình luận đã nhắn riêng từ app: tải lại vẫn nhớ, không quay về "Chưa trả lời".
    final sent = {...?(await SharedPreferences.getInstance()).getStringList(_privateKey)};
    for (final c in all) {
      if (sent.contains(c.id)) c.privateSent = true;
    }
    all.sort((a, b) => b.at.compareTo(a.at));
    if (mounted) {
      setState(() {
        list = all;
        loading = false;
        loaded = true;
        loadedAt = DateTime.now();
      });
    } else {
      loading = false;
    }
    if (_again && mounted) {
      _again = false;
      refresh();
    }
  }

  static const _privateKey = 'commentsPrivateSent';

  /// Nhớ bình luận đã nhắn riêng (500 bình luận gần nhất).
  Future<void> _markPrivate(FbComment c) async {
    c.privateSent = true;
    final prefs = await SharedPreferences.getInstance();
    final l = [...?prefs.getStringList(_privateKey)?.where((x) => x != c.id), c.id];
    await prefs.setStringList(_privateKey, l.length > 500 ? l.sublist(l.length - 500) : l);
  }

  final search = TextEditingController();

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  String lastError = ''; // lỗi lần gửi trước, hiện trong bảng trả lời mở lại (bảng che mất snack)

  /// log: (loại, nội dung) ghi vào Nhật ký hoạt động khi thao tác thành công.
  final busy = <String>{}; // bình luận đang có thao tác (Thích / Ẩn / Xoá) chạy: chặn bấm lặp gửi 2 lần

  Future<bool> act(FbComment c, Future<void> Function() f, String done, {(String, String)? log}) async {
    if (busy.contains(c.id)) {
      // Bảng trả lời mở lại kèm chữ đã gõ và lời nhắc này (không mất câu trả lời, không gửi chồng).
      lastError = 'Bình luận này đang có thao tác khác chạy, đợi vài giây rồi gửi lại.';
      return false;
    }
    busy.add(c.id);
    if (mounted) setState(() {});
    try {
      await f();
      if (log != null) ActivityLog.add(log.$1, c.page.name, log.$2);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
      if (mounted) setState(() {});
      return true;
    } catch (e) {
      // (#200) thiếu quyền: tài khoản đăng nhập từ bản cũ chưa cấp quyền bình luận.
      final hint = '$e'.contains('(#200)') ? '\nĐăng xuất rồi đăng nhập lại để cấp quyền bình luận.' : '';
      lastError = 'Lỗi: ${cleanErr(e)}$hint';
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(lastError)));
      return false;
    } finally {
      busy.remove(c.id);
      if (mounted) setState(() {});
    }
  }

  final opening = <String>{}; // bình luận đang tìm hội thoại (nút nhắn tin quay vòng)

  /// Nhắn tin cho người bình luận: khách đã có hội thoại thì mở khung chat như Hộp thư,
  /// chưa có thì nhắn riêng từ bình luận (Facebook: 1 lần, trong 7 ngày) rồi mở hội thoại mới.
  Future<void> message(FbComment c) async {
    if (opening.contains(c.id)) return;
    setState(() => opening.add(c.id));
    Conversation? conv;
    String? lookupError;
    try {
      conv = await commentConversation(c);
    } catch (e) {
      lookupError = cleanErr(e);
    }
    if (!mounted) return;
    setState(() => opening.remove(c.id));
    final canPrivate = c.canPrivate && !c.privateSent;
    if (conv != null && canPrivate) {
      // Quá 24 giờ từ tin cuối của khách thì khung chat không gửi được, nhắn riêng vẫn được: cho chọn.
      final pick = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.chat_outlined),
                title: const Text('Mở hội thoại'),
                subtitle: Text('Khách ${c.fromName} đã nhắn Page'),
                onTap: () => Navigator.pop(ctx, 'chat'),
              ),
              ListTile(
                leading: const Icon(Icons.send_outlined),
                title: const Text('Nhắn riêng từ bình luận'),
                subtitle: const Text('Gửi được cả khi khách nhắn đã quá 24 giờ'),
                onTap: () => Navigator.pop(ctx, 'private'),
              ),
            ],
          ),
        ),
      );
      if (pick == null || !mounted) return;
      if (pick == 'chat') {
        openChat(conv);
        return;
      }
    } else if (conv != null) {
      openChat(conv);
      return;
    }
    if (!canPrivate) {
      final why = c.privateSent
          ? 'Bình luận này đã nhắn riêng rồi (Facebook chỉ cho 1 lần). Khách trả lời thì hội thoại hiện ở Hộp thư.'
          : 'Khách ${c.fromName} chưa nhắn Page, và Facebook chỉ cho nhắn riêng từ bình luận trong 7 ngày. Hãy trả lời bình luận để mời khách nhắn tin.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(lookupError == null ? why : 'Lỗi: $lookupError')));
      return;
    }
    final psid = await reply(c, private: true);
    if (psid == null || !mounted) return;
    if (psid.isEmpty) return; // Facebook không trả mã khách: tin đã gửi, hội thoại sẽ hiện ở Hộp thư
    openChat(conv ?? Conversation(c.page, '', '', psid, c.fromName, DateTime.now(), 0));
  }

  /// Xoá hẳn bình luận trên Facebook (hỏi lại trước).
  Future<void> remove(FbComment c) async {
    final ok = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xoá bình luận?'),
        content: Text('Xoá bình luận của ${c.fromName} khỏi Facebook. Không khôi phục được (muốn giữ lại thì dùng Ẩn).\n\n"${short(c.message)}"'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Huỷ')),
          if (c.fromId.isNotEmpty && c.fromId != c.page.id)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'block'),
              style: TextButton.styleFrom(foregroundColor: Bs.red),
              child: const Text('Xoá + chặn người này'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'del'),
            style: TextButton.styleFrom(foregroundColor: Bs.red),
            child: const Text('Xoá'),
          ),
        ],
      ),
    );
    if (ok == null || !mounted) return;
    final block = ok == 'block';
    final done = await act(
      c,
      () async {
        // Chặn trước: chặn lỗi thì chưa xoá gì (bấm lại được); xoá lỗi thì chặn lại lần nữa cũng không sao.
        if (block) await blockOnPage(c.page, userId: c.fromId);
        await deleteComment(c);
      },
      block ? 'Đã xoá bình luận và chặn ${c.fromName}' : 'Đã xoá bình luận',
      log: ('delete', '${block ? 'Xoá + chặn' : 'Xoá bình luận của'} ${c.fromName}: ${short(c.message)}'),
    );
    if (!done || !mounted) return;
    // Thẻ thu lại mượt rồi mới bỏ khỏi danh sách (không giật cả danh sách lên).
    setState(() => _gone.add(c.id));
    await Future<void>.delayed(Motion.normal);
    if (mounted) setState(() => list.remove(c));
  }

  final _gone = <String>{}; // bình luận vừa xoá: đang thu lại

  Widget _collapse(FbComment c, Widget card) => AnimatedSize(
    duration: Motion.off(context) ? Duration.zero : Motion.normal,
    curve: Motion.curve,
    child: AnimatedOpacity(
      opacity: _gone.contains(c.id) ? 0 : 1,
      duration: Motion.fast,
      child: _gone.contains(c.id) ? const SizedBox(width: double.infinity) : card,
    ),
  );

  static String short(String s) => cutText(s, 80);

  void openChat(Conversation conv) => Navigator.push(context, MaterialPageRoute(builder: (_) => ChatScreen(conv)));

  /// initial: chữ đã gõ khi gửi lỗi (mở lại để gửi tiếp, không phải gõ lại).
  /// Nhắn riêng gửi được thì trả PSID khách ('' nếu Facebook không trả), còn lại trả null.
  Future<String?> reply(FbComment c, {bool private = false, String? initial, String? error}) async {
    final box = TextEditingController(text: initial ?? (private ? 'Chào ${c.fromName}, shop nhắn riêng cho bạn nè ❤️' : ''));
    // Chỉ mẫu có chữ: bình luận gửi chữ, không kèm ảnh của mẫu.
    final tpls = [...?session.vault?.templates.where((t) => t.content.trim().isNotEmpty)];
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
            Row(
              children: [
                Expanded(child: Text(private ? 'Nhắn riêng cho ${c.fromName}' : 'Trả lời ${c.fromName}', style: Theme.of(ctx).textTheme.titleMedium)),
                if (tpls.isNotEmpty)
                  TextButton.icon(
                    onPressed: () async {
                      final t = await showModalBottomSheet<Template>(context: ctx, isScrollControlled: true, showDragHandle: true, builder: (_) => TemplatePicker(tpls));
                      if (t != null) box.text = fillTemplate(t.content, c.fromName, session.vault?.vars ?? const {}, pageName: c.page.name);
                    },
                    icon: const Icon(Icons.bolt, size: 18),
                    label: const Text('Tin mẫu'),
                  ),
              ],
            ),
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
    if (text == null || text.isEmpty) return null;
    String? psid;
    final ok = private
        ? await act(
            c,
            () async {
              try {
                psid = await privateReply(c, text);
              } on ApiError catch (e) {
                // Facebook chỉ cho nhắn riêng 1 lần mỗi bình luận.
                if (e.code != 10900 && !e.message.contains('already')) rethrow;
                await _markPrivate(c);
                throw ApiError('Mỗi bình luận chỉ nhắn riêng được 1 lần', e.code);
              }
              await _markPrivate(c);
            },
            'Đã nhắn riêng cho ${c.fromName}',
            log: ('private', 'Nhắn riêng ${c.fromName}: $text'),
          )
        : await act(
            c,
            () async {
              await replyComment(c, text);
              c.replies++; // lỗi thì không tăng số trả lời
            },
            'Đã trả lời',
            log: ('reply', 'Trả lời ${c.fromName}: $text'),
          );
    if (ok) return psid;
    if (!mounted) return null;
    if (private && c.privateSent) {
      setState(() {}); // đã nhắn riêng trước đó
      return null;
    }
    if (lastError.contains('(#200)')) return null; // thiếu quyền: gửi lại vẫn lỗi, để snack hướng dẫn hiện ra
    return reply(c, private: private, initial: text, error: lastError);
  }

  @override
  Widget build(BuildContext context) {
    if (!loaded && !loading && session.pages.isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => refresh());
    // Chỉ Page đang quản lý (Page vừa bỏ chọn ở Cài đặt không còn hiện, kể cả khi danh sách chưa tải lại xong).
    final visible = {for (final p in session.pages) p.id};
    // Page đang lọc vừa bỏ khỏi Page đang quản lý (còn 1 Page thì nút lọc ẩn): bỏ lọc, không kẹt danh sách trống.
    if (pageFilter != null && !visible.contains(pageFilter)) pageFilter = null;
    final q = foldVi(search.text.trim());
    final inPages = list
        .where((c) => visible.contains(c.page.id) && (pageFilter == null || c.page.id == pageFilter) && (q.isEmpty || foldVi('${c.fromName} ${c.message} ${c.postText}').contains(q)))
        .toList();
    final waiting = inPages.where(needsReply).length;
    final shown = onlyUnanswered ? inPages.where(needsReply).toList() : inPages;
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
        bottom: loadingBar(loading),
      ),
      body: RefreshIndicator(
        onRefresh: refresh,
        // Dựng dần theo chỗ đang cuộn tới: hàng trăm bình luận không dựng (và không hỏi ảnh người bình luận) cùng lúc.
        child: LazyListView([
          for (final e in errors) () => errorBanner(e),
          if (loaded && list.isNotEmpty) () => searchBox(search, 'Tìm tên khách, chữ trong bình luận, bài viết', () => setState(() {})),
          if (loaded && q.isNotEmpty && inPages.isEmpty)
            () => const EmptyState(icon: Icons.search_off, text: 'Không có bình luận khớp.')
          else if (loaded && inPages.isEmpty && session.pages.isNotEmpty && errors.length >= session.pages.length)
            () => const EmptyState(icon: Icons.cloud_off_outlined, text: 'Không tải được bình luận. Kéo xuống để thử lại.')
          else if (loaded && inPages.isEmpty)
            () => const EmptyState(icon: Icons.mode_comment_outlined, text: 'Chưa có bình luận mới.'),
          if (loaded && inPages.isNotEmpty)
            () => Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FilterChip(
                  avatar: const Icon(Icons.mark_chat_unread_outlined, size: 18),
                  label: Text('Chưa trả lời ($waiting)'),
                  selected: onlyUnanswered,
                  onSelected: (v) => setState(() => onlyUnanswered = v),
                ),
              ),
            ),
          if (loaded && onlyUnanswered && shown.isEmpty && inPages.isNotEmpty)
            () => const EmptyState(icon: Icons.done_all, text: 'Đã trả lời hết bình luận.'),
          () => const SizedBox(height: 6),
          // Lần đầu tải: khung xương thẻ bình luận.
          if (!loaded && list.isEmpty && session.pages.isNotEmpty) () => const SkeletonList(count: 5, card: true),
          for (final (i, c) in shown.indexed)
            () => FadeSlideIn(
                id: 'cmt${c.id}',
                index: i < 10 ? i : 0,
                child: _collapse(c, Card(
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
                            CommenterAvatar(c),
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
                                child: BsTag('Đã ẩn', color: Bs.amber),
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
                            // Thêm nút Xoá: hàng nút chật trên máy hẹp, chữ số trả lời co lại thay vì tràn.
                            if (c.replies > 0)
                              Flexible(
                                child: Text(
                                  '${c.replies} trả lời',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12, color: Bs.text2),
                                ),
                              ),
                            const Spacer(),
                            IconButton(
                              tooltip: 'Thích',
                              icon: Icon(c.liked ? Icons.thumb_up : Icons.thumb_up_outlined, size: 20, color: Bs.blue),
                              onPressed: c.liked || busy.contains(c.id)
                                  ? null
                                  : () => act(
                                      c,
                                      () async {
                                        await likeComment(c);
                                        c.liked = true;
                                      },
                                      'Đã thích',
                                      log: ('like', 'Thích bình luận của ${c.fromName}: ${short(c.message)}'),
                                    ),
                            ),
                            IconButton(
                              tooltip: 'Trả lời',
                              icon: const Icon(Icons.reply, size: 20, color: Bs.green),
                              onPressed: () => reply(c),
                            ),
                            IconButton(
                              tooltip: 'Nhắn tin',
                              icon: opening.contains(c.id)
                                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                                  : const Icon(Icons.send_outlined, size: 20, color: Bs.cyan),
                              onPressed: () => message(c),
                            ),
                            IconButton(
                              tooltip: c.hidden ? 'Hiện lại' : 'Ẩn',
                              icon: Icon(c.hidden ? Icons.visibility : Icons.visibility_off_outlined, size: 20, color: Bs.amber),
                              onPressed: busy.contains(c.id)
                                  ? null
                                  : () {
                                      final target = !c.hidden; // giữ đích trước khi chờ mạng: không lật 2 lần
                                      act(
                                        c,
                                        () async {
                                          await hideComment(c, target);
                                          c.hidden = target;
                                        },
                                        target ? 'Đã ẩn' : 'Đã hiện lại',
                                        log: ('hide', '${target ? 'Ẩn' : 'Hiện lại'} bình luận của ${c.fromName}: ${short(c.message)}'),
                                      );
                                    },
                            ),
                            IconButton(
                              tooltip: 'Xoá',
                              icon: const Icon(Icons.delete_outline, size: 20, color: Bs.red),
                              onPressed: busy.contains(c.id) ? null : () => remove(c),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                )),
              ),
        ]),
      ),
    );
  }
}

/// Ảnh người bình luận: URL ảnh thật lấy qua Graph (không gắn access_token vào URL ảnh).
class CommenterAvatar extends StatefulWidget {
  const CommenterAvatar(this.c, {super.key});
  final FbComment c;
  @override
  State<CommenterAvatar> createState() => _CommenterAvatarState();
}

class _CommenterAvatarState extends State<CommenterAvatar> {
  String url = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(CommenterAvatar old) {
    super.didUpdateWidget(old);
    if (old.c.fromId != widget.c.fromId || old.c.page.id != widget.c.page.id) {
      url = '';
      _load();
    }
  }

  void _load() {
    final c = widget.c;
    commenterPicture(c).then((u) {
      if (mounted && widget.c == c && u != url) setState(() => url = u);
    });
  }

  @override
  Widget build(BuildContext context) => avatar(url, widget.c.fromName, r: 18);
}

/// Bình luận còn chờ Page: chưa có ai trả lời dưới bình luận và chưa nhắn riêng.
bool needsReply(FbComment c) => !c.byPage && c.replies == 0 && !c.privateSent;
