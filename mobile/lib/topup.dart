// Nạp tiền Baostar ngay trong app: mở trang Baostar (đăng nhập 1 lần, WebView nhớ phiên), vào mục Nạp tiền,
// chuyển khoản theo hướng dẫn trên trang. Đóng màn → nơi gọi tải lại số dư.
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'baostar.dart' show BaostarStore;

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

class BaostarTopupScreen extends StatefulWidget {
  final Uri home;
  const BaostarTopupScreen(this.home, {super.key});
  @override
  State<BaostarTopupScreen> createState() => _BaostarTopupScreenState();
}

class _BaostarTopupScreenState extends State<BaostarTopupScreen> {
  int progress = 0;
  late final WebViewController c = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setNavigationDelegate(
      NavigationDelegate(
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
        title: const Text('Nạp tiền Baostar'),
        leading: IconButton(icon: const Icon(Icons.close), tooltip: 'Đóng, tải lại số dư', onPressed: () => Navigator.pop(context)),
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
    ),
  );
}
