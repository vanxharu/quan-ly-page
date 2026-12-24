// Nạp tiền Baostar ngay trong app: mở trang Baostar (đăng nhập 1 lần, WebView nhớ phiên), vào mục Nạp tiền,
// chuyển khoản theo hướng dẫn trên trang. Đóng màn → nơi gọi tải lại số dư.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'baostar.dart' show BaostarStore;
import 'theme.dart';

/// Trang chủ Baostar từ địa chỉ API đã lưu (vd https://smm.baostar.net/api/v2 → https://smm.baostar.net/).
Uri baostarHome(String apiUrl) {
  final u = Uri.tryParse(apiUrl);
  return u == null || u.host.isEmpty
      ? Uri.parse('https://smm.baostar.net/')
      : Uri(scheme: u.scheme.isEmpty ? 'https' : u.scheme, host: u.host, port: u.hasPort ? u.port : null, path: '/');
}

/// Mở màn nạp tiền; trả về khi Văn đóng (nơi gọi tải lại số dư).
Future<void> openBaostarTopup(BuildContext context) async {
  final home = baostarHome((await BaostarStore.load()).url);
  if (!context.mounted) return;
  await Navigator.push(context, MaterialPageRoute(builder: (_) => BaostarTopupScreen(home)));
}

/// Mở trang Hỗ trợ của Baostar với nội dung soạn sẵn (đã chép vào bộ nhớ tạm). API Baostar không có lệnh gửi hỗ trợ,
/// nên app chỉ điền sẵn, Văn xem lại và bấm gửi trên trang. Trả true khi Văn báo đã gửi.
Future<bool> openBaostarSupport(BuildContext context, String text) async {
  final home = baostarHome((await BaostarStore.load()).url);
  await Clipboard.setData(ClipboardData(text: text)).catchError((_) {});
  if (!context.mounted) return false;
  await Navigator.push(context, MaterialPageRoute(builder: (_) => BaostarTopupScreen(home, support: text)));
  if (!context.mounted) return false;
  return await bsDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Đã gửi hỗ trợ cho Baostar chưa?'),
          content: const Text('Bấm "Đã gửi" để app ghi lại giờ gửi và không nhắc lại đơn này trong 24 giờ.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Chưa gửi')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Đã gửi')),
          ],
        ),
      ) ==
      true;
}

/// Chạy trong trang Baostar: đang ở trang hỗ trợ thì điền [text] vào ô nội dung còn trống ('filled'), không thì tìm link Hỗ trợ
/// cùng trang web trong menu và mở ('go'). Không bao giờ bấm gửi. [force] = Văn bấm nút Điền: điền vào ô đang có dù là trang nào.
String supportJs(String text, {bool force = false}) => '''
(function (text, force) {
  var word = /(h[oỗ]-?\\s*tr[oợ]|ticket|support)/i;
  if (force || word.test(location.pathname)) {
    var box = Array.prototype.find.call(document.querySelectorAll('textarea'), function (t) { return !t.disabled && !t.readOnly && (!t.value.trim() || t.value === text); });
    if (!box) return 'none';
    box.value = text;
    ['input', 'change'].forEach(function (e) { box.dispatchEvent(new Event(e, { bubbles: true })); });
    return 'filled';
  }
  var a = Array.prototype.find.call(document.querySelectorAll('a[href]'), function (x) {
    return x.host === location.host && x.pathname !== location.pathname && (word.test(x.pathname) || /^\\s*(hỗ trợ|ticket|support)\\s*\$/i.test(x.textContent));
  });
  if (!a) return 'none';
  location.href = a.href;
  return 'go';
})(${jsonEncode(text)}, $force)''';

class BaostarTopupScreen extends StatefulWidget {
  final Uri home;
  final String support; // nội dung nhờ hỗ trợ soạn sẵn; '' = màn nạp tiền
  const BaostarTopupScreen(this.home, {this.support = '', super.key});
  @override
  State<BaostarTopupScreen> createState() => _BaostarTopupScreenState();
}

class _BaostarTopupScreenState extends State<BaostarTopupScreen> {
  int progress = 0;
  bool went = false; // chỉ tự mở mục Hỗ trợ một lần, sau đó Văn tự đi trang nào thì để yên

  Future<void> _fill({bool force = false}) async {
    if (widget.support.isEmpty || went && !force && !await _onSupport()) return;
    try {
      final r = '${await c.runJavaScriptReturningResult(supportJs(widget.support, force: force))}'.replaceAll('"', '');
      if (r == 'go') went = true;
      if (!mounted || !force && r != 'filled') return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(content: Text(r == 'filled' ? 'Đã điền nội dung, xem lại rồi bấm gửi trên trang.' : 'Chưa thấy ô nội dung. Mở mục Hỗ trợ, hoặc giữ ô nhập rồi Dán.')),
        );
    } catch (_) {} // trang chặn / đang chuyển trang: nội dung vẫn có sẵn để dán
  }

  Future<bool> _onSupport() async => RegExp(r'ho-?tro|ticket|support', caseSensitive: false).hasMatch(Uri.tryParse(await c.currentUrl() ?? '')?.path ?? '');

  late final WebViewController c = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setNavigationDelegate(
      NavigationDelegate(
        onPageFinished: (_) => _fill(),
        onProgress: (p) => mounted ? setState(() => progress = p) : null,
        // Link ngân hàng / ví (vd mở app ngân hàng để chuyển khoản): giao cho máy mở.
        onNavigationRequest: (r) {
          final u = Uri.tryParse(r.url);
          if (u == null || u.scheme == 'http' || u.scheme == 'https' || u.scheme == 'about' || u.scheme == 'data') return NavigationDecision.navigate;
          launchUrl(u, mode: LaunchMode.externalApplication).catchError((_) => false);
          return NavigationDecision.prevent;
        },
      ),
    )
    ..loadRequest(widget.home);

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (did, _) async {
      if (did) return;
      // Nút back: lùi trang trong Baostar trước, hết trang mới đóng màn.
      if (await c.canGoBack()) return c.goBack();
      if (context.mounted) Navigator.pop(context);
    },
    child: Scaffold(
      appBar: AppBar(
        title: Text(widget.support.isEmpty ? 'Nạp tiền Baostar' : 'Hỗ trợ Baostar'),
        leading: IconButton(icon: const Icon(Icons.close), tooltip: widget.support.isEmpty ? 'Đóng, tải lại số dư' : 'Đóng', onPressed: () => Navigator.pop(context)),
        actions: [
          IconButton(icon: const Icon(Icons.home_outlined), tooltip: 'Trang chủ Baostar', onPressed: () => c.loadRequest(widget.home)),
          IconButton(icon: const Icon(Icons.refresh), tooltip: 'Tải lại trang', onPressed: c.reload),
          IconButton(
            icon: const Icon(Icons.open_in_browser),
            tooltip: 'Mở bằng trình duyệt',
            onPressed: () async {
              final u = await c.currentUrl();
              await launchUrl(Uri.parse(u ?? '${widget.home}'), mode: LaunchMode.externalApplication);
            },
          ),
        ],
        bottom: progress < 100
            ? PreferredSize(
                preferredSize: const Size.fromHeight(2),
                child: LinearProgressIndicator(value: progress / 100, minHeight: 2),
              )
            : null,
      ),
      body: WebViewWidget(controller: c),
      bottomNavigationBar: widget.support.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text('Nội dung đã chép sẵn. Mở mục Hỗ trợ, điền vào ô nội dung rồi bấm gửi trên trang.', style: TextStyle(fontSize: 12.5)),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonal(onPressed: () => _fill(force: true), child: const Text('Điền vào ô')),
                  ],
                ),
              ),
            ),
    ),
  );
}
