// Nhiều tài khoản ChatGPT trong app: mỗi tài khoản là một bộ cookie đăng nhập của chatgpt.com (lưu mã hoá trên máy).
// Tài khoản đang dùng hết hạn mức (tạo ảnh / tin nhắn) thì app tự chuyển sang tài khoản khác chưa hết hạn mức.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'gpt.dart' show GptSettings;
import 'gptweb.dart' show GptWebScreen, saveGptAccount, savedGptAccount;
import 'theme.dart';

const _native = MethodChannel('quanlypage/update');
const _store = FlutterSecureStorage();
const _key = 'gptAccounts';

/// Tài khoản báo hết hạn mức thì nghỉ chừng này rồi mới thử lại (ChatGPT miễn phí thường mở lại sau vài giờ đến 1 ngày).
const gptLimitRest = Duration(hours: 12);

class GptAccount {
  final String email;
  String cookies;
  int limitedAt; // ms, 0 = chưa hết hạn mức
  GptAccount(this.email, this.cookies, [this.limitedAt = 0]);
  bool limited(DateTime now) => limitedAt > 0 && now.millisecondsSinceEpoch - limitedAt < gptLimitRest.inMilliseconds;

  /// Số giờ còn phải nghỉ, làm tròn lên (hết hạn mức 9 giờ trước → còn 3 giờ).
  int hoursLeft(DateTime now) => ((gptLimitRest.inMilliseconds - (now.millisecondsSinceEpoch - limitedAt)) / 3600000).ceil();
  Map<String, dynamic> toJson() => {'email': email, 'cookies': cookies, 'limitedAt': limitedAt};
  static GptAccount? fromJson(Object? j) =>
      j is Map && '${j['email'] ?? ''}'.isNotEmpty ? GptAccount('${j['email']}', '${j['cookies'] ?? ''}', (j['limitedAt'] as num?)?.toInt() ?? 0) : null;
}

/// Tài khoản kế tiếp để chuyển khi [current] hết hạn mức: tài khoản sau nó trong danh sách (vòng lại), chưa hết hạn mức, có cookie.
GptAccount? nextGptAccount(List<GptAccount> list, String current, DateTime now) {
  final i = list.indexWhere((a) => a.email == current);
  for (var k = 1; k <= list.length; k++) {
    final a = list[(i + k) % list.length];
    if (a.email != current && a.cookies.isNotEmpty && !a.limited(now)) return a;
  }
  return null;
}

Future<List<GptAccount>> loadGptAccounts() async {
  try {
    final l = jsonDecode(await _store.read(key: _key) ?? '[]');
    return [for (final j in l is List ? l : const []) ?GptAccount.fromJson(j)];
  } catch (_) {
    return [];
  }
}

Future<void> saveGptAccounts(List<GptAccount> l) => _store.write(key: _key, value: jsonEncode([for (final a in l) a.toJson()]));

/// Lưu (hoặc cập nhật) cookie của tài khoản đang đăng nhập trong WebView, để sau này chuyển qua lại.
Future<void> rememberGptAccount(String email) async {
  if (email.isEmpty) return;
  final cookies = '${await _native.invokeMethod('gptCookies').catchError((_) => '') ?? ''}';
  if (!cookies.contains('session-token')) return; // chưa thấy cookie phiên đăng nhập: không lưu bộ cookie hỏng
  final l = await loadGptAccounts();
  final a = l.where((a) => a.email == email).firstOrNull;
  if (a == null) {
    l.add(GptAccount(email, cookies));
  } else {
    a.cookies = cookies;
  }
  await saveGptAccounts(l);
}

/// Dùng tài khoản [a]: lưu cookie tài khoản đang dùng (phiên có thể vừa được làm mới) rồi thay bằng cookie của [a].
Future<void> useGptAccount(GptAccount a) async {
  final cur = await savedGptAccount();
  if (cur.isNotEmpty && cur != a.email) await rememberGptAccount(cur);
  await _native.invokeMethod('gptSetCookies', {'cookies': a.cookies});
  await saveGptAccount(a.email);
}

/// Đăng xuất ChatGPT trong app: xoá cookie đăng nhập của chatgpt.com. Tài khoản vẫn nằm trong danh sách để chọn lại
/// ([forget] = true thì bỏ khỏi danh sách luôn).
Future<void> gptSignOut({bool forget = false}) async {
  final cur = await savedGptAccount();
  if (cur.isNotEmpty && !forget) await rememberGptAccount(cur);
  await _native.invokeMethod('gptSetCookies', {'cookies': ''}).catchError((_) => null);
  await saveGptAccount('');
  if (forget && cur.isNotEmpty) await saveGptAccounts((await loadGptAccounts())..removeWhere((a) => a.email == cur));
}

/// Tài khoản đang dùng hết hạn mức: đánh dấu, rồi chuyển sang tài khoản khác còn dùng được. Trả về email đã chuyển sang, null = hết tài khoản.
Future<String?> switchOnGptLimit({DateTime? now}) async {
  final t = now ?? DateTime.now(), cur = await savedGptAccount(), l = await loadGptAccounts();
  for (final a in l) {
    if (a.email == cur) a.limitedAt = t.millisecondsSinceEpoch;
  }
  await saveGptAccounts(l);
  final next = nextGptAccount(l, cur, t);
  if (next == null) return null;
  await useGptAccount(next);
  return next.email;
}

/// Trang ChatGPT báo hết lượt / đạt giới hạn (tạo ảnh hoặc tin nhắn). Chỉ xét câu ngắn (thông báo), không xét bài viết dài.
bool isGptLimit(String text) {
  final t = text.trim();
  if (t.isEmpty || t.length > 800) return false;
  return RegExp(
    r"(hit|reached|exceeded) (the |your |our )?(free plan |daily |usage )?limit|usage cap|limit for (image|message)|"
    r"you'?ve hit|upgrade to (chatgpt )?(plus|go|pro) to (keep|continue|create)|try again (tomorrow|after|in \d)|"
    r'đạt (đến )?giới hạn|hết lượt|vượt (quá )?giới hạn|hạn mức (tạo|sử dụng)|thử lại (vào |sau )*(\d|ngày mai)',
    caseSensitive: false,
  ).hasMatch(t);
}

class GptLimit implements Exception {
  final String message;
  GptLimit(this.message);
  @override
  String toString() => 'Tài khoản ChatGPT hết hạn mức: $message';
}

/// Khối tài khoản ChatGPT trong Cài đặt ChatGPT: danh sách tài khoản (bấm để dùng), thêm tài khoản, đăng xuất, xoá.
class GptAccountsBox extends StatefulWidget {
  const GptAccountsBox({super.key, required this.settings, this.onChanged});
  final GptSettings settings;
  final VoidCallback? onChanged;
  @override
  State<GptAccountsBox> createState() => _GptAccountsBoxState();
}

class _GptAccountsBoxState extends State<GptAccountsBox> {
  List<GptAccount> list = [];
  String cur = '';
  bool busy = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final c = await savedGptAccount(), l = await loadGptAccounts();
    if (mounted) {
      setState(() {
        cur = c;
        list = l;
      });
    }
    widget.onChanged?.call();
  }

  Future<void> act(Future<void> Function() f) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await f();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lỗi: $e')));
    }
    if (mounted) setState(() => busy = false);
    await load();
  }

  Future<void> openLogin() => Navigator.push(context, MaterialPageRoute(builder: (_) => GptWebScreen(settings: GptSettings()))); // luôn mở ChatGPT, kể cả khi đang chọn Qwen viết bài

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final others = list.where((a) => a.email != cur).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(color: cur.isEmpty ? Bs.amberSoft : Bs.greenSoft, borderRadius: BorderRadius.circular(8)),
          child: Text(
            cur.isEmpty ? 'Chưa đăng nhập ChatGPT' : '✓ Đang dùng: $cur',
            style: TextStyle(color: cur.isEmpty ? Bs.amberDark : Bs.greenDark, fontWeight: FontWeight.w600),
          ),
        ),
        for (final a in others)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.account_circle_outlined),
            title: Text(a.email, overflow: TextOverflow.ellipsis),
            subtitle: Text(a.limited(now) ? 'Hết hạn mức, tự dùng lại sau khoảng ${a.hoursLeft(now)} giờ' : 'Bấm để dùng tài khoản này'),
            onTap: busy ? null : () => act(() => useGptAccount(a)),
            trailing: IconButton(
              tooltip: 'Xoá khỏi app',
              icon: const Icon(Icons.close, size: 18),
              onPressed: busy ? null : () => act(() => saveGptAccounts(list..removeWhere((x) => x.email == a.email))),
            ),
          ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            OutlinedButton.icon(
              onPressed: busy
                  ? null
                  : () => act(() async {
                      // Thêm tài khoản: đăng xuất tài khoản đang dùng (vẫn giữ trong danh sách) rồi mở trang đăng nhập.
                      if (cur.isNotEmpty) await gptSignOut();
                      await openLogin();
                    }),
              icon: Icon(cur.isEmpty ? Icons.login : Icons.person_add_alt),
              label: Text(cur.isEmpty ? 'Đăng nhập ChatGPT' : 'Thêm tài khoản'),
            ),
            if (cur.isNotEmpty) TextButton(onPressed: busy ? null : () => act(openLogin), child: const Text('Mở ChatGPT')),
            if (cur.isNotEmpty) TextButton(onPressed: busy ? null : () => act(() => gptSignOut(forget: true)), child: const Text('Đăng xuất')),
          ],
        ),
        if (list.length > 1)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text('Tài khoản đang dùng hết hạn mức thì app tự chuyển sang tài khoản khác.', style: TextStyle(fontSize: 12, color: Bs.text2)),
          ),
      ],
    );
  }
}
