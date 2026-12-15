import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'baostar.dart';
import 'cloud.dart';

// Nhóm cảm xúc (máy chủ gốc + con like/love/care…) chỉ có trên web Baostar (API không trả, web chặn bot bằng Cloudflare),
// nên app tự mở web trong WebView như app Windows, đọc các trang /dich-vu/<nhóm> rồi lưu trên máy.

/// Nhóm cảm xúc trên máy (app tự đọc) — mới hơn kho chung (app Windows đọc) thì dùng cái của máy.
class SvcWeb {
  static SvcTree device = {};
  static int at = 0;
  static Future<void> load() async {
    final j = jsonDecode((await SharedPreferences.getInstance()).getString('svcWebTree') ?? '{}') as Map;
    at = (j['at'] as num?)?.toInt() ?? 0;
    device = treeOf(j);
  }

  static Future<void> save(List list) async {
    at = DateTime.now().millisecondsSinceEpoch;
    device = treeOf({'list': list});
    await (await SharedPreferences.getInstance()).setString('svcWebTree', jsonEncode({'at': at, 'list': list}));
  }

  static SvcTree get tree {
    final v = Cloud.part('svcweb');
    return ((v['at'] as num?) ?? 0) > at || device.isEmpty ? treeOf(v) : device;
  }

  static bool get stale => DateTime.now().millisecondsSinceEpoch - at > 3 * 864e5;
}

// Chạy trong trang web Baostar: lấy link nhóm, đọc 3 trang một lúc, gửi {id, parent, child} về app qua kênh Rx.
const _js = r'''(async () => {
  const send = o => Rx.postMessage(JSON.stringify(o));
  const seen = new Set(), q = [];
  const add = d => { for (const a of d.querySelectorAll('a[href*="/dich-vu/"]')) { try { const u = new URL(a.getAttribute('href'), location.href);
    if (u.origin === location.origin && /^\/dich-vu\/[a-z0-9-]+$/i.test(u.pathname) && !seen.has(u.pathname)) { seen.add(u.pathname); q.push(u.pathname); } } catch (e) {} } };
  add(document);
  if (!q.length) return send({ error: /đăng nhập|login|verify|xác minh/i.test(document.body.innerText) ? 'login' : 'empty' });
  const out = [];
  const one = async p => {
    const d = new DOMParser().parseFromString(await (await fetch(p, { credentials: 'include' })).text(), 'text/html');
    add(d);
    for (const i of d.querySelectorAll('input[data-services-child]')) {
      let k; try { k = JSON.parse(i.dataset.servicesChild || '{}'); if (typeof k === 'string') k = JSON.parse(k); } catch (e) { continue; }
      const id = String(i.dataset.id || i.value || '');
      for (const c of Object.values(k || {})) {
        if (!id || !c || !c.id) continue;
        const child = String(c.name || '').replace(/[()]/g, '').trim();
        out.push(String(c.id) === id ? { id, parent: '', child } : { id: String(c.id), parent: id, child });
      }
    }
  };
  await Promise.all([0, 1, 2].map(async () => { for (let p; (p = q.shift());) { try { await one(p); } catch (e) {} } }));
  send({ list: out, pages: seen.size });
})()''';

/// WebView đọc nhóm cảm xúc. hidden: chạy ngầm (1×1), gọi onDone(false) nếu web đòi đăng nhập / xác minh.
class SvcWebSync extends StatefulWidget {
  final bool hidden;
  final void Function(bool ok) onDone;
  const SvcWebSync({super.key, this.hidden = false, required this.onDone});
  @override
  State<SvcWebSync> createState() => _SvcWebSyncState();
}

class _SvcWebSyncState extends State<SvcWebSync> {
  late final WebViewController web;
  bool running = false, done = false;
  String msg = 'Đang mở web Baostar…';
  Timer? limit;

  @override
  void initState() {
    super.initState();
    web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('Rx', onMessageReceived: (m) => _got(m.message))
      ..setNavigationDelegate(NavigationDelegate(onPageFinished: (_) => _run()));
    BaostarStore.load().then((b) => web.loadRequest(Uri.parse('${Uri.parse(b.url).origin}/bang-gia')));
    if (widget.hidden) limit = Timer(const Duration(seconds: 90), () => _finish(false));
  }

  @override
  void dispose() {
    limit?.cancel();
    super.dispose();
  }

  Future<void> _run() async {
    if (running || done) return;
    running = true;
    await Future.delayed(const Duration(seconds: 2)); // Cloudflare có thể tự tải lại trang sau khi kiểm tra
    if (mounted) setState(() => msg = 'Đang đọc các nhóm dịch vụ…');
    await web.runJavaScript(_js).catchError((_) => running = false);
  }

  Future<void> _got(String raw) async {
    running = false;
    final j = jsonDecode(raw) as Map;
    final list = j['list'] as List? ?? [];
    if (list.isNotEmpty) {
      await SvcWeb.save(list);
      return _finish(true);
    }
    if (widget.hidden) return _finish(false);
    if (mounted)
      setState(
        () =>
            msg = j['error'] == 'login' ? 'Đăng nhập / xác minh trên web bên dưới, app sẽ tự đọc tiếp.' : 'Chưa thấy nhóm dịch vụ, mở trang Dịch vụ trên web.',
      );
  }

  void _finish(bool ok) {
    if (done) return;
    done = true;
    limit?.cancel();
    widget.onDone(ok);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.hidden) return SizedBox(width: 1, height: 1, child: WebViewWidget(controller: web));
    return Scaffold(
      appBar: AppBar(title: const Text('Đọc nhóm cảm xúc')),
      body: Column(
        children: [
          Padding(padding: const EdgeInsets.all(12), child: Text(msg)),
          Expanded(child: WebViewWidget(controller: web)),
        ],
      ),
    );
  }
}
