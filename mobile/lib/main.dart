import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_facebook_auth/flutter_facebook_auth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'baostar.dart';
import 'botsettings.dart';
import 'cloud.dart';
import 'comments.dart';
import 'more.dart';
import 'inbox.dart';
import 'push.dart';
import 'testsend.dart';
import 'update.dart';

const storage = FlutterSecureStorage();
final navKey = GlobalKey<NavigatorState>();

/// Trạng thái chung: token Facebook + danh sách Page.
class Session extends ChangeNotifier {
  String? token;
  List<FbPage> pages = [];
  Vault? vault;
  bool loading = true;
  String error = '';

  /// Mở app: dùng ngay danh sách Page đã lưu (có token Page), tải lại từ Facebook ở nền.
  Future<void> restore() async {
    // Đọc song song: mỗi lần đọc kho bảo mật Android mất vài chục ms, màn đầu chờ cả hai.
    final saved = storage.read(key: 'pages');
    token = await storage.read(key: 'fbToken');
    try {
      pages = [for (final p in jsonDecode(await saved ?? '[]') as List) FbPage(p['id'], p['name'], p['token'], p['picture'])];
    } catch (_) {}
    if (token != null && pages.isEmpty) await _loadPages();
    loading = false;
    notifyListeners();
    if (token != null) {
      _loadPages().then((_) => notifyListeners());
      _loadVault();
    }
  }

  Future<void> _loadVault() async {
    try {
      await Cloud.load(token!);
      vault = Vault.fromData(Cloud.data);
      // API key Baostar đã nhập trên web → tự điền nếu app chưa có.
      final b = await BaostarStore.load();
      if (b.key.isEmpty && vault!.baostarKey.isNotEmpty) {
        await BaostarStore.save(vault!.baostarKey, vault!.baostarUrl.isEmpty ? baostarDefaultUrl : vault!.baostarUrl);
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> signIn(String shortToken) async {
    loading = true;
    error = '';
    notifyListeners();
    token = await longToken(shortToken);
    await storage.write(key: 'fbToken', value: token);
    await _loadPages();
    loading = false;
    notifyListeners();
    if (token == null) return; // _loadPages đã đăng xuất (token sai / hết hạn)
    Push.register(token!);
    _loadVault();
  }

  /// Kéo xuống ở hộp thư khi chưa có Page: tải lại danh sách Page (lần đầu lỗi mạng / chưa có Page).
  Future<void> reloadPages() async {
    error = '';
    await _loadPages();
    notifyListeners();
  }

  Future<void> _loadPages() async {
    try {
      pages = await loadPages(token!);
      await storage.write(
        key: 'pages',
        value: jsonEncode([
          for (final p in pages) {'id': p.id, 'name': p.name, 'token': p.token, 'picture': p.picture},
        ]),
      );
      if (pages.isEmpty) error = 'Tài khoản này chưa quản lý Page nào (hoặc chưa cấp quyền Page khi đăng nhập).';
    } on ApiError catch (e) {
      error = e.tokenExpired ? 'Phiên đăng nhập hết hạn, đăng nhập lại.' : e.message;
      if (e.tokenExpired) await signOut(notify: false, keepBaostar: true);
    } catch (e) {
      error = 'Không tải được Page: $e';
    }
  }

  /// keepBaostar: phiên hết hạn (cùng người đăng nhập lại) thì giữ API key Baostar.
  Future<void> signOut({bool notify = true, bool keepBaostar = false}) async {
    token = null;
    pages = [];
    TestSend.forget();
    // Đóng các màn đang mở (Cài đặt…) để thấy màn đăng nhập; xoá dữ liệu tài khoản cũ để tài khoản sau không dùng nhầm.
    navKey.currentState?.popUntil((r) => r.isFirst);
    vault = null;
    Cloud.data = {};
    Cloud.clearCache();
    Cloud.token = null;
    await Push.unregister();
    for (final k in [
      'fbToken',
      'pages',
      if (!keepBaostar) ...['baostarKey', 'baostarUrl'],
    ]) {
      await storage.delete(key: k);
    }
    final prefs = await SharedPreferences.getInstance();
    for (final k in prefs.getKeys().where((k) => k == 'convCache' || k.startsWith('msgs_') || k.startsWith('testTo_')).toList()) {
      await prefs.remove(k);
    }
    await FacebookAuth.instance.logOut().catchError((_) {});
    if (notify) notifyListeners();
  }
}

final session = Session();

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  onTokenExpired = () {
    // Đang đăng nhập / mở app thì _loadPages tự xử lý; chỉ đăng xuất một lần.
    if (session.token == null || session.loading) return;
    session.error = 'Phiên đăng nhập hết hạn, đăng nhập lại.';
    session.signOut(keepBaostar: true);
  };
  session.restore().then((_) {
    if (session.token != null) Push.register(session.token!);
    Updater.check(silent: true);
  });
  runApp(const App());
}

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: navKey,
    title: 'Quản lý Page',
    theme: ThemeData(
      colorSchemeSeed: const Color(0xFF1877F2),
      useMaterial3: true,
      scaffoldBackgroundColor: Colors.white,
      appBarTheme: const AppBarTheme(backgroundColor: Colors.white, surfaceTintColor: Colors.white, centerTitle: false),
      navigationBarTheme: const NavigationBarThemeData(backgroundColor: Colors.white, indicatorColor: Color(0xFFE7F0FD)),
    ),
    home: ListenableBuilder(
      listenable: session,
      builder: (_, __) => session.loading
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : session.token == null
          ? const LoginScreen()
          : const Home(),
    ),
  );
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final tokenBox = TextEditingController();
  String msg = '';

  Future<void> fbLogin() async {
    setState(() => msg = '');
    // LoginTracking.enabled: bản "limited" chỉ trả token OIDC, không gọi được Graph API.
    final r = await FacebookAuth.instance.login(
      loginTracking: LoginTracking.enabled,
      permissions: const [
        'public_profile',
        'pages_show_list',
        'pages_messaging',
        'pages_read_engagement',
        'pages_manage_metadata',
        'business_management',
        'pages_manage_engagement',
        'pages_read_user_content',
      ],
    );
    if (r.status == LoginStatus.success && r.accessToken != null) {
      await session.signIn(r.accessToken!.tokenString);
    } else {
      setState(() => msg = r.status == LoginStatus.cancelled ? 'Đã huỷ đăng nhập.' : 'Đăng nhập lỗi: ${r.message ?? r.status.name}');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 48),
          const Icon(Icons.forum, size: 72, color: Color(0xFF6D28D9)),
          const SizedBox(height: 12),
          Text('Quản lý Page', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 32),
          FilledButton.icon(onPressed: fbLogin, icon: const Icon(Icons.facebook), label: const Text('Đăng nhập Facebook')),
          if (msg.isNotEmpty || session.error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(msg.isNotEmpty ? msg : session.error, style: const TextStyle(color: Colors.red)),
            ),
          const SizedBox(height: 32),
          ExpansionTile(
            title: const Text('Dán token thủ công'),
            children: [
              TextField(
                controller: tokenBox,
                decoration: const InputDecoration(labelText: 'Token người dùng Facebook'),
                maxLines: 3,
              ),
              const SizedBox(height: 8),
              OutlinedButton(onPressed: () => tokenBox.text.trim().isEmpty ? null : session.signIn(tokenBox.text.trim()), child: const Text('Dùng token này')),
            ],
          ),
        ],
      ),
    ),
  );
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int tab = 0;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: IndexedStack(
      index: tab,
      children: [
        const InboxScreen(),
        CommentsScreen(key: commentsKey),
        OrdersScreen(),
        const MoreScreen(),
      ],
    ), // OrdersScreen không const: đổi tab là vẽ lại từ Cloud.items
    bottomNavigationBar: NavigationBar(
      selectedIndex: tab,
      onDestinationSelected: (i) {
        if (i == 1 && tab != 1) commentsKey.currentState?.refresh();
        setState(() => tab = i);
      },
      destinations: const [
        NavigationDestination(icon: Icon(Icons.chat_bubble_outline), label: 'Tin nhắn'),
        NavigationDestination(icon: Icon(Icons.comment_outlined), label: 'Bình luận'),
        NavigationDestination(icon: Icon(Icons.receipt_long_outlined), label: 'Đơn hàng'),
        NavigationDestination(icon: Icon(Icons.menu), label: 'Thêm'),
      ],
    ),
  );
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> with WidgetsBindingObserver {
  final key = TextEditingController(), url = TextEditingController();
  String msg = '';

  // Quay lại từ hộp thoại pin của Android: xem lại đã được chạy nền chưa.
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) Push.batteryOk();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Push.batteryOk();
    BaostarStore.load().then((b) {
      if (mounted) {
        setState(() {
          key.text = b.key;
          url.text = b.url;
        });
      }
    });
  }

  Future<void> save() async {
    await BaostarStore.save(key.text.trim(), url.text.trim().isEmpty ? baostarDefaultUrl : url.text.trim());
    if (!mounted) return;
    setState(() => msg = 'Đã lưu. Đang kiểm tra số dư…');
    try {
      final store = await BaostarStore.load(), b = await store.balance();
      if (mounted) setState(() => msg = 'API key đúng · số dư $b');
      // Máy chủ cần API key trong kho chung để tự theo dõi đơn và báo khách khi xong. PC đã có key thì giữ của PC.
      if (session.token != null) {
        await Cloud.load(session.token!);
        final svc = Cloud.part('svc');
        if ('${svc['apiKey'] ?? ''}'.isEmpty) await Cloud.savePart('svc', {...svc, 'apiKey': store.key, 'apiUrl': store.url});
      }
    } catch (e) {
      if (mounted) setState(() => msg = '$e');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Cài đặt')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Baostar', style: Theme.of(context).textTheme.titleMedium),
        TextField(
          controller: key,
          obscureText: true,
          decoration: const InputDecoration(labelText: 'API key'),
        ),
        TextField(
          controller: url,
          decoration: const InputDecoration(labelText: 'URL API'),
        ),
        const SizedBox(height: 8),
        FilledButton(onPressed: save, child: const Text('Lưu và kiểm tra')),
        if (msg.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(msg)),
        const Divider(height: 32),
        Text('Thông báo', style: Theme.of(context).textTheme.titleMedium),
        ValueListenableBuilder(valueListenable: Push.status, builder: (_, s, __) => Text(s)),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.alarm),
          title: const Text('Nhắc khách chưa chuyển khoản'),
          subtitle: const Text('Bot tự nhắn 1 lần khi khách im sau báo giá'),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const FollowupScreen())),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.task_alt),
          title: const Text('Báo khách khi đơn hoàn thành'),
          subtitle: const Text('Máy chủ theo dõi đơn qua API, xong thì tự nhắn khách'),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DoneNotifyScreen())),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.troubleshoot),
          title: const Text('Kiểm tra nhận tin nhắn'),
          subtitle: const Text('Xem tin khách mắc ở đâu: Facebook → máy chủ → điện thoại'),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DiagScreen())),
        ),
        ValueListenableBuilder(
          valueListenable: Push.battery,
          builder: (_, ok, _) => ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Chạy nền không giới hạn pin'),
            subtitle: Text(ok == true ? 'Đã bật: tắt màn hình vẫn nhận tin khách ngay' : 'Chưa bật: máy có thể chặn thông báo khi app chạy nền'),
            trailing: ok == true
                ? const Icon(Icons.check_circle, color: Colors.green)
                : FilledButton(
                    onPressed: () async {
                      await Push.askBattery();
                    },
                    child: const Text('Bật'),
                  ),
          ),
        ),
        const SizedBox(height: 4),
        const Text('Chỉ báo tin của Page đã "Kết nối Page" với máy chủ bot trên trang web.', style: TextStyle(color: Colors.black54)),
        const Divider(height: 32),
        Text('Phiên bản', style: Theme.of(context).textTheme.titleMedium),
        const UpdateTile(),
        const Divider(height: 32),
        Text('${session.pages.length} Page', style: Theme.of(context).textTheme.titleMedium),
        for (final p in session.pages) ListTile(dense: true, leading: avatar(p.picture, p.name), title: Text(p.name)),
        const SizedBox(height: 16),
        OutlinedButton(
          onPressed: () async {
            if (await confirm(context, 'Đăng xuất?', 'Phải đăng nhập Facebook lại; API key Baostar trên máy sẽ bị xoá.')) session.signOut();
          },
          child: const Text('Đăng xuất Facebook'),
        ),
      ],
    ),
  );
}

Widget avatar(String url, String name, {double r = 18, VoidCallback? onBroken}) => CircleAvatar(
  radius: r,
  // ảnh lỗi/hết hạn → vẫn thấy chữ cái đầu. Giải mã ở cỡ hiển thị (×3 cho màn nét): ảnh khách gốc tới vài trăm px, cuộn hộp thư khỏi giật.
  foregroundImage: url.isEmpty ? null : ResizeImage(NetworkImage(url), width: (r * 6).round(), height: (r * 6).round(), policy: ResizeImagePolicy.fit),
  onForegroundImageError: url.isEmpty ? null : (_, _) => onBroken?.call(),
  child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase(), style: TextStyle(fontSize: r * .8)),
);

/// Kiểm tra từng mắt xích nhận tin: webhook của app trên Facebook, đăng ký từng Page, tin khách cuối máy chủ lưu, máy nhận thông báo.
class DiagScreen extends StatefulWidget {
  const DiagScreen({super.key});
  @override
  State<DiagScreen> createState() => _DiagScreenState();
}

class _DiagScreenState extends State<DiagScreen> {
  Map<String, dynamic>? r;
  String error = '';

  @override
  void initState() {
    super.initState();
    run();
  }

  Future<void> run() async {
    setState(() {
      r = null;
      error = '';
    });
    try {
      // Đăng ký lại thông báo trước (tự kết nối Page còn thiếu), rồi mới kiểm tra.
      await Push.register(session.token!);
      final x = await server('diag', {'userToken': session.token});
      if (mounted) setState(() => r = x);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  String _ago(String? iso) {
    final t = DateTime.tryParse(iso ?? '');
    if (t == null) return 'chưa có';
    final d = DateTime.now().difference(t.toLocal());
    return d.inMinutes < 1
        ? 'vừa xong'
        : d.inHours < 1
        ? '${d.inMinutes} phút trước'
        : d.inDays < 1
        ? '${d.inHours} giờ trước'
        : '${d.inDays} ngày trước';
  }

  Widget _row(bool ok, String title, String sub) => ListTile(
    leading: Icon(ok ? Icons.check_circle : Icons.error, color: ok ? Colors.green : Colors.red),
    title: Text(title),
    subtitle: Text(sub),
  );

  @override
  Widget build(BuildContext context) {
    final app = (r?['app'] as Map?) ?? {};
    final fields = (app['fields'] as List? ?? []).map((f) => '$f').toList();
    final devices = (r?['devices'] as List? ?? []).whereType<Map>().toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Kiểm tra nhận tin'),
        actions: [IconButton(onPressed: run, icon: const Icon(Icons.refresh))],
      ),
      body: error.isNotEmpty
          ? Padding(padding: const EdgeInsets.all(16), child: Text('Lỗi: $error'))
          : r == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                _row(
                  app['active'] == true && fields.contains('messages'),
                  'Webhook của app trên Facebook',
                  app['error'] != null
                      ? 'Lỗi: ${app['error']}'
                      : app['active'] == true
                      ? 'Đang bật: ${fields.join(', ')}${fields.contains('messages') ? '' : ' (THIẾU messages)'}'
                      : 'Đang TẮT: vào developers.facebook.com › app VNPAGE › Webhooks › Page, bật lại',
                ),
                _row(
                  devices.isNotEmpty,
                  'Máy nhận thông báo',
                  devices.isEmpty
                      ? 'Chưa có máy nào: bật quyền thông báo cho app'
                      : '${devices.length} máy, mới nhất đăng ký ${_ago('${devices.first['updated_at']}')}',
                ),
                _row(
                  Push.battery.value != false,
                  'Chạy nền không giới hạn pin',
                  Push.battery.value == false ? 'Chưa bật: máy có thể chặn thông báo' : 'Đã bật',
                ),
                const Divider(),
                for (final p in (r?['pages'] as List? ?? []).whereType<Map>())
                  _row(
                    p['token'] == true && p['fields'] is List && (p['fields'] as List).contains('messages'),
                    '${p['name']}',
                    [
                      p['token'] != true
                          ? 'Máy chủ chưa có quyền Page'
                          : (p['fields'] is List ? 'Đăng ký: ${(p['fields'] as List).join(', ')}' : '${p['fields']}'),
                      'Tin khách cuối máy chủ nhận: ${_ago(p['lastCustomerAt'] as String?)}',
                      if (p['lastError'] is Map)
                        'Lỗi gần nhất (${_ago('${p['lastError']['created_at']}')}): ${(p['lastError']['detail'] as Map?)?['message'] ?? ''}',
                    ].join('\n'),
                  ),
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Thử: dùng nick khác nhắn vào Page rồi bấm ⟳. "Tin khách cuối" phải thành "vừa xong". Nếu không đổi: Facebook không gửi tin về máy chủ (xem dòng webhook / đăng ký Page).',
                  ),
                ),
              ],
            ),
    );
  }
}

/// Nhắc khách đã báo giá mà chưa chuyển khoản: máy chủ tự gửi 1 tin sau N giờ khách im (còn trong 24 giờ Facebook cho nhắn).
class FollowupScreen extends StatefulWidget {
  const FollowupScreen({super.key});
  @override
  State<FollowupScreen> createState() => _FollowupScreenState();
}

class _FollowupScreenState extends State<FollowupScreen> {
  static const defText = 'Chào {tên}, shop gửi lại báo giá {mã}: {tiền}đ. Bạn chuyển khoản giúp shop để shop chạy đơn ngay nhé ạ!';
  bool enabled = false, saving = false, loading = true;
  int hours = 3;
  final text = TextEditingController(text: defText);

  @override
  void initState() {
    super.initState();
    Cloud.load(session.token!).catchError((_) {}).whenComplete(() {
      if (!mounted) return;
      final v = Cloud.part('followup');
      setState(() {
        loading = false;
        enabled = v['enabled'] == true;
        hours = (v['hours'] as num?)?.toInt() ?? 3;
        if ('${v['text'] ?? ''}'.trim().isNotEmpty) text.text = '${v['text']}';
      });
    });
  }

  Future<void> save() async {
    if (enabled && text.text.trim().isEmpty) text.text = defText; // chữ trống: máy chủ bỏ qua, không nhắc ai
    setState(() => saving = true);
    try {
      await Cloud.load(session.token!);
      await Cloud.savePart('followup', {'enabled': enabled, 'hours': hours, 'text': text.text.trim()});
      if (mounted) snack(context, enabled ? 'Đã bật nhắc khách sau $hours giờ' : 'Đã tắt nhắc khách');
    } catch (e) {
      if (mounted) snack(context, 'Chưa lưu được: $e');
    }
    if (mounted) setState(() => saving = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Nhắc khách chưa chuyển khoản')),
    body: loading
        ? const Center(child: CircularProgressIndicator())
        : ListView(
            padding: const EdgeInsets.all(16),
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Bật nhắc tự động'),
                subtitle: const Text('Báo giá chưa thanh toán, khách không nhắn gì thêm → bot gửi 1 tin nhắc'),
                value: enabled,
                onChanged: (v) => setState(() => enabled = v),
              ),
              Row(
                children: [
                  const Expanded(child: Text('Nhắc sau khi báo giá')),
                  DropdownButton<int>(
                    value: hours,
                    items: [
                      for (final h in [1, 2, 3, 6, 12]) DropdownMenuItem(value: h, child: Text('$h giờ')),
                    ],
                    onChanged: (v) => setState(() => hours = v ?? 3),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: text,
                maxLines: 4,
                maxLength: 600,
                decoration: const InputDecoration(
                  labelText: 'Nội dung nhắc',
                  helperText: '{tên} = tên khách, {mã} = mã báo giá, {tiền} = số tiền còn thiếu',
                  helperMaxLines: 2,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Facebook chỉ cho Page nhắn trong 24 giờ kể từ tin cuối của khách, nên chỉ nhắc khi còn trong khoảng đó. Mỗi báo giá nhắc tối đa 1 lần.',
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: saving ? null : save, child: Text(saving ? 'Đang lưu…' : 'Lưu')),
            ],
          ),
  );
}

/// Báo khách khi đơn dịch vụ hoàn thành: máy chủ hỏi API Baostar 3 phút/lần (kể cả khi PC và điện thoại tắt),
/// đơn xong thì tự nhắn khách 1 lần (phần kho 'donenotify'; chưa lưu = bật, tin mặc định).
class DoneNotifyScreen extends StatefulWidget {
  const DoneNotifyScreen({super.key});
  @override
  State<DoneNotifyScreen> createState() => _DoneNotifyScreenState();
}

class _DoneNotifyScreenState extends State<DoneNotifyScreen> {
  bool enabled = true, saving = false, loading = true, hasKey = true;
  final text = TextEditingController();

  @override
  void initState() {
    super.initState();
    Cloud.load(session.token!).catchError((_) {}).whenComplete(() {
      if (!mounted) return;
      final v = Cloud.part('donenotify');
      setState(() {
        loading = false;
        enabled = v['enabled'] != false;
        text.text = '${v['text'] ?? ''}';
        hasKey = '${Cloud.part('svc')['apiKey'] ?? ''}'.isNotEmpty;
      });
    });
  }

  Future<void> save() async {
    setState(() => saving = true);
    try {
      await Cloud.load(session.token!);
      await Cloud.savePart('donenotify', {'enabled': enabled, 'text': text.text.trim()});
      if (mounted) snack(context, enabled ? 'Đã bật báo khách khi đơn hoàn thành' : 'Đã tắt báo khách khi đơn hoàn thành');
    } catch (e) {
      if (mounted) snack(context, 'Chưa lưu được: $e');
    }
    if (mounted) setState(() => saving = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Báo khách khi đơn hoàn thành')),
    body: loading
        ? const Center(child: CircularProgressIndicator())
        : ListView(
            padding: const EdgeInsets.all(16),
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Tự nhắn khách khi đơn xong'),
                subtitle: const Text('Máy chủ hỏi API dịch vụ 3 phút/lần, kể cả khi PC và điện thoại tắt'),
                value: enabled,
                onChanged: (v) => setState(() => enabled = v),
              ),
              if (!hasKey)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'Máy chủ chưa có API key dịch vụ: nhập ở PC (tab Dịch vụ › Cài đặt) để máy chủ tự hỏi trạng thái đơn.',
                    style: TextStyle(color: Colors.deepOrange),
                  ),
                ),
              const SizedBox(height: 8),
              TextField(
                controller: text,
                maxLines: 5,
                maxLength: 1000,
                decoration: const InputDecoration(
                  labelText: 'Nội dung riêng (để trống = tin mặc định)',
                  hintText: 'Dạ đơn {đơn} của mình đã HOÀN THÀNH ✅ …',
                  helperText: '{tên} = tên khách, {đơn} = danh sách dịch vụ đã xong (kèm số lượng, link), {mã} = mã chuyển khoản',
                  helperMaxLines: 3,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Mỗi đơn báo 1 lần; báo giá nhiều dịch vụ chờ xong hết rồi báo 1 tin. Đơn chạy thiếu (partial), bị huỷ hay gói VIP không tự báo. '
                'Facebook chỉ cho Page nhắn trong 24 giờ từ tin cuối của khách: quá hạn thì chờ khách nhắn lại (trong 7 ngày) rồi tự báo. '
                'PC đã gửi tin hoàn thành hoặc bạn đã bấm "Nhắn khách trạng thái đơn" thì máy chủ không gửi nữa.',
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: saving ? null : save, child: Text(saving ? 'Đang lưu…' : 'Lưu')),
            ],
          ),
  );
}
