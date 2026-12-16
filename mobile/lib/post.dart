import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import 'api.dart';
import 'main.dart';
import 'theme.dart';

/// Link mở Messenger của Page (khách bấm là nhắn được ngay).
String messengerLink(String pageId) => 'https://m.me/${Uri.encodeComponent(pageId)}';

/// Bài có ảnh: Graph API bỏ ảnh khi gắn nút Gửi tin nhắn, nên thêm dòng link m.me ở cuối (giống bản PC).
String withMessengerLine(String pageId, String text) {
  final link = messengerLink(pageId), t = text.trimRight();
  return t.contains(link) ? t : '$t${t.isEmpty ? '' : '\n\n'}💬 Nhắn tin cho Page: $link';
}

/// Lỗi thiếu quyền đăng bài (token cũ chưa có pages_manage_posts) → câu dễ hiểu.
String postError(Object e) {
  final m = '$e';
  return RegExp(r'pages_manage_posts|#200|permission', caseSensitive: false).hasMatch(m)
      ? 'Chưa có quyền đăng bài. Vào Cài đặt › Đăng xuất rồi đăng nhập Facebook lại, cho phép "Đăng bài" (pages_manage_posts).'
      : m;
}

/// Đăng 1 bài lên Page. Bài chữ + [button]: nút "Gửi tin nhắn" thật (call_to_action MESSAGE_PAGE).
/// Bài ảnh + [button]: ảnh + dòng link m.me. Trả về mã bài.
Future<String> publishPost(FbPage p, String text, {List<int>? image, String filename = 'bai-viet.jpg', bool button = true}) async {
  if (image != null) {
    final req = http.MultipartRequest('POST', Uri.parse('$graph/${p.id}/photos').replace(queryParameters: {'access_token': p.token}))
      ..fields['message'] = button ? withMessengerLine(p.id, text) : text
      ..files.add(http.MultipartFile.fromBytes('source', image, filename: filename));
    final r = await http.Response.fromStream(await client.send(req).timeout(const Duration(seconds: 90)));
    final j = graphResult(r);
    return '${j['post_id'] ?? j['id'] ?? ''}';
  }
  if (!button) return '${(await fbPost('/${p.id}/feed', p.token, {'message': text}))['id'] ?? ''}';
  final link = messengerLink(p.id);
  try {
    final r = await fbPost('/${p.id}/feed', p.token, {
      'message': text,
      'link': link,
      'call_to_action': {
        'type': 'MESSAGE_PAGE',
        'value': {'app_destination': 'MESSENGER', 'link': link},
      },
    });
    return '${r['id'] ?? ''}';
  } on ApiError catch (e) {
    if (e.tokenExpired || RegExp(r'pages_manage_posts|#200', caseSensitive: false).hasMatch(e.message)) rethrow;
    // Facebook không nhận nút cho bài này: đăng kèm link m.me thay vì báo lỗi.
    return '${(await fbPost('/${p.id}/feed', p.token, {'message': withMessengerLine(p.id, text)}))['id'] ?? ''}';
  }
}

class PostScreen extends StatefulWidget {
  const PostScreen({super.key});
  @override
  State<PostScreen> createState() => _PostScreenState();
}

class _PostScreenState extends State<PostScreen> {
  final text = TextEditingController();
  final chosen = <String>{};
  Uint8List? image;
  String imageName = 'bai-viet.jpg';
  bool button = true, busy = false;

  @override
  void initState() {
    super.initState();
    if (session.pages.isNotEmpty) chosen.add(session.pages.first.id);
  }

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  Future<void> pick() async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85, maxWidth: 2048);
    if (f == null) return;
    final bytes = await f.readAsBytes();
    if (mounted) {
      setState(() {
        image = bytes;
        imageName = f.name;
      });
    }
  }

  Future<void> post() async {
    if (busy) return;
    final pages = session.pages.where((p) => chosen.contains(p.id)).toList();
    if (pages.isEmpty || (text.text.trim().isEmpty && image == null)) return;
    setState(() => busy = true);
    final results = <String>[];
    var ok = 0;
    for (final p in pages) {
      try {
        await publishPost(p, text.text.trim(), image: image, filename: imageName, button: button);
        ok++;
        results.add('✅ ${p.name}');
      } catch (e) {
        results.add('❌ ${p.name}: ${postError(e)}');
      }
    }
    if (!mounted) return;
    setState(() => busy = false);
    if (ok == pages.length) {
      text.clear();
      setState(() => image = null);
    }
    await showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(ok == pages.length ? 'Đã đăng bài' : 'Đăng xong $ok/${pages.length} Page'),
        content: Text(results.join('\n')),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Đóng'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final can = chosen.isNotEmpty && !busy;
    return Scaffold(
      appBar: AppBar(title: const Text('Đăng bài')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Đăng lên Page', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final p in session.pages)
                FilterChip(
                  label: Text(p.name, overflow: TextOverflow.ellipsis),
                  selected: chosen.contains(p.id),
                  onSelected: busy ? null : (v) => setState(() => v ? chosen.add(p.id) : chosen.remove(p.id)),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: text,
            minLines: 4,
            maxLines: 12,
            enabled: !busy,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'Nội dung bài viết…', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 10),
          if (image != null)
            Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.memory(image!, height: 180, width: double.infinity, fit: BoxFit.cover),
                ),
                Positioned(
                  right: 6,
                  top: 6,
                  child: IconButton.filledTonal(onPressed: busy ? null : () => setState(() => image = null), icon: const Icon(Icons.close)),
                ),
              ],
            )
          else
            OutlinedButton.icon(onPressed: busy ? null : pick, icon: const Icon(Icons.image_outlined), label: const Text('Thêm ảnh')),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: button,
            onChanged: busy ? null : (v) => setState(() => button = v),
            title: const Text('Nút "Gửi tin nhắn"'),
            subtitle: Text(
              image == null
                  ? 'Bài chữ: có nút Gửi tin nhắn thật, khách bấm là mở Messenger của Page.'
                  : 'Bài có ảnh: Facebook không cho gắn nút qua app, nên thêm dòng "💬 Nhắn tin cho Page: m.me/…" ở cuối bài.',
              style: const TextStyle(color: Bs.text2, fontSize: 13),
            ),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: can ? post : null,
            icon: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send_rounded),
            label: Text(busy ? 'Đang đăng…' : 'Đăng ${chosen.length > 1 ? 'lên ${chosen.length} Page' : 'bài'}'),
          ),
        ],
      ),
    );
  }
}
