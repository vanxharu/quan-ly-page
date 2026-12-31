import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_facebook_auth/flutter_facebook_auth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'activity.dart' show ActivityLog;
import 'bulkpost.dart' show bulkDraftSaving;
import 'api.dart';
import 'baostar.dart';
import 'bank.dart';
import 'botsettings.dart';
import 'cloud.dart';
import 'automation.dart' show AutomationScreen, automationKey;
import 'comments.dart';
import 'goldtime.dart' show resyncPostReminders, syncPromoReminders;
import 'more.dart';
import 'assets.dart' show AssetsScreen, orderAskedPost;
import 'notify.dart' show initNotify, launchData, launchNewPost, onBankTap, onNewPostTap, onPostReminderTap, onPromoTap, onVipTap;
import 'post.dart' show PostScreen, loadZaloPhone;
import 'posts.dart' show PostsScreen, postsKey;
import 'pricelist.dart';
import 'inbox.dart';
import 'push.dart';
import 'testsend.dart';
import 'taskbar.dart';
import 'theme.dart';
import 'update.dart';
import 'vipposts.dart' show openVipPosts, scheduleVipNight, vipPostsPref;
import 'watch.dart';

const storage = FlutterSecureStorage();
final navKey = GlobalKey<NavigatorState>();

/// Trạng thái chung: token Facebook + danh sách Page.
class Session extends ChangeNotifier {
  String? token;
  List<FbPage> allPages = []; // mọi Page tài khoản quản lý trên Facebook
  Set<String> hiddenPages = {}; // Page người dùng bỏ chọn ở Cài đặt (app không hiện, không xoá dữ liệu)
  Vault? vault;

  /// Page app làm việc: mọi Page trừ Page đã bỏ chọn (bỏ chọn hết thì vẫn dùng tất cả).
  List<FbPage> get pages => _pages ??= () {
    final l = allPages.where((p) => !hiddenPages.contains(p.id)).toList();
    return l.isEmpty ? allPages : l;
  }();
  List<FbPage>? _pages;

  /// Page theo mã, tìm cả Page đã bỏ chọn ở Cài đặt: đơn / báo giá của khách trên Page đó vẫn phải nhắn được khách.
  FbPage? pageById(String id) => allPages.where((p) => p.id == id).firstOrNull;
  set pages(List<FbPage> v) {
    allPages = v;
    _pages = null;
  }

  /// Lưu lựa chọn Page ở Cài đặt › Page đang quản lý.
  Future<void> setHiddenPages(Set<String> ids) async {
    hiddenPages = ids;
    _pages = null;
    await (await SharedPreferences.getInstance()).setStringList('hiddenPages', ids.toList());
    notifyListeners();
    Push.pagesChanged();
  }

  bool loading = true;
  String error = '';

  /// Mở app: dùng ngay danh sách Page đã lưu (có token Page), tải lại từ Facebook ở nền.
  Future<void> restore() async {
    // Đọc song song: mỗi lần đọc kho bảo mật Android mất vài chục ms, màn đầu chờ cả hai.
    final saved = storage.read(key: 'pages');
    token = await storage.read(key: 'fbToken');
    hiddenPages = ((await SharedPreferences.getInstance()).getStringList('hiddenPages') ?? []).toSet();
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

  /// Tải lại kho (tin mẫu…). Máy chủ lỗi / bị khoá (402) thì vẫn dùng bản đã lưu trên máy, không để app mất hết tin mẫu.
  Future<void> refreshVault() async {
    try {
      await Cloud.load(token!);
    } on ApiError catch (e) {
      if (e.locked) await Cloud.seedTemplates().catchError((_) {}); // không tải được thì lần sau thử lại
      rethrow;
    } finally {
      if (Cloud.data.isNotEmpty) {
        vault = Vault.fromData(Cloud.data);
        notifyListeners();
      }
    }
  }

  Future<void> _loadVault() async {
    try {
      await refreshVault();
      // API key Baostar đã nhập trên web → tự điền nếu app chưa có.
      final b = await BaostarStore.load();
      if (b.key.isEmpty && vault!.baostarKey.isNotEmpty) {
        await BaostarStore.save(vault!.baostarKey, vault!.baostarUrl.isEmpty ? baostarDefaultUrl : vault!.baostarUrl);
      }
      await seedShopPrices().catchError((_) {});
      notifyListeners();
      checkPackageServers().catchError((_) {});
    } catch (_) {
    } finally {
      if (token != null) scheduleVipNight().ignore(); // máy chủ bot khoá vẫn hẹn: việc này chạy ngay trên máy
    }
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
          for (final p in allPages) {'id': p.id, 'name': p.name, 'token': p.token, 'picture': p.picture},
        ]),
      );
      if (allPages.isEmpty) error = 'Tài khoản này chưa quản lý Page nào (hoặc chưa cấp quyền Page khi đăng nhập).';
    } on ApiError catch (e) {
      error = e.tokenExpired ? 'Phiên đăng nhập hết hạn, đăng nhập lại.' : e.message;
      if (e.tokenExpired) await signOut(notify: false, keepBaostar: true);
    } catch (e) {
      error = 'Không tải được Page: ${friendlyError(e)}';
    }
  }

  /// keepBaostar: phiên hết hạn (cùng người đăng nhập lại) thì giữ API key Baostar.
  Future<void> signOut({bool notify = true, bool keepBaostar = false}) async {
    token = null;
    pages = [];
    TestSend.forget();
    AppTask.list.value = const []; // có tên khách / Page của tài khoản cũ
    // Đóng các màn đang mở (Cài đặt…) để thấy màn đăng nhập; xoá dữ liệu tài khoản cũ để tài khoản sau không dùng nhầm.
    navKey.currentState?.popUntil((r) => r.isFirst);
    vault = null;
    Cloud.data = {};
    Cloud.clearCache();
    Cloud.token = null;
    await Push.unregister();
    await Watch.signedOut();
    for (final k in [
      'fbToken',
      'pages',
      if (!keepBaostar) ...['baostarKey', 'baostarUrl'],
    ]) {
      await storage.delete(key: k);
    }
    final prefs = await SharedPreferences.getInstance();
    // Phiên hết hạn (keepBaostar: true, tự đăng xuất) chỉ xoá bộ nhớ đệm hộp thư như trước: người dùng thường đăng nhập
    // lại đúng tài khoản cũ, không được mất nháp bài, nháp đăng hàng loạt, lịch sử nhận tiền, nhật ký.
    // Chỉ khi người dùng tự bấm Đăng xuất mới xoá hết dữ liệu của tài khoản trên máy.
    final wipe = !keepBaostar;
    for (final k in prefs.getKeys().where((k) => wipe ? isAccountPrefKey(k) : isCachePrefKey(k)).toList()) {
      // Đơn đã ghi rõ của tài khoản nào thì giữ chờ người đó đăng nhập lại (đơn của mình đã lưu xong mới cho đăng xuất).
      if (k.startsWith(orderUnsavedKey) && unsavedOwner(prefs.getString(k)).isNotEmpty) continue;
      await prefs.remove(k);
    }
    clearPicCache();
    if (wipe) {
      ChatDrafts.all.clear();
      ChatUnsent.all.clear();
      await ActivityLog.clear(); // xếp sau các lần ghi nhật ký đang chờ, không bị ghi lại
      await clearAccountFiles();
      await prefs.remove(bankLogKey); // luồng nghe thông báo ngân hàng có thể vừa ghi ở isolate khác
    }
    await FacebookAuth.instance.logOut().catchError((_) {});
    if (notify) notifyListeners();
    // Màn Đăng bài (post.dart, ngoài phạm vi sửa) lưu nháp trong dispose(), chạy sau khi hiệu ứng đóng màn xong
    // nên có thể ghi lại nháp vừa xoá: dọn lần nữa sau khi các màn đã đóng hẳn (nếu chưa đăng nhập lại).
    if (wipe) {
      Future.delayed(const Duration(seconds: 2), () async {
        if (token != null) return;
        await (await SharedPreferences.getInstance()).remove('postDraft');
        await clearAccountFiles();
      });
    }
  }
}

final session = Session();

/// Khoá SharedPreferences thuộc tài khoản Facebook đang đăng nhập, xoá khi đăng xuất để người sau không thấy:
/// hộp thư (convCache, msgs_*, chatx_*), người nhận gửi thử, nháp bài đăng (postDraft), lịch sử nhận tiền
/// (bankLog), tên tài khoản ChatGPT đang hiện, nhật ký hoạt động.
/// GIỮ LẠI (cài đặt chung của máy, không chắc gắn với tài khoản FB): openaiKey (kho bảo mật) và cài đặt GPT,
/// giờ vàng / nhắc lên bài, giao diện, seenNotes/skipUpdate, askedBattery, postsCompact.
/// Phiên đăng nhập ChatGPT trong WebView (cookie) cũng giữ: là tài khoản riêng, không thuộc Facebook.
/// Bộ nhớ đệm hộp thư (tải lại được từ Facebook): xoá cả khi phiên hết hạn.
bool isCachePrefKey(String k) => k == 'convCache' || k.startsWith('msgs_') || k.startsWith('testTo_');

bool isAccountPrefKey(String k) =>
    const {'convCache', 'postDraft', 'postDraftMeta', 'postBsSent', 'socialDraft', bankLogKey, 'gptAccount', 'adAccountId', ActivityLog.prefsKey}.contains(k) ||
    k.startsWith('msgs_') ||
    k.startsWith('chatx_') ||
    k.startsWith(vipPostsPref) ||
    k.startsWith(orderUnsavedKey) ||
    k == Cloud.waitKey ||
    k.startsWith('testTo_');

/// Tệp nháp trên máy của tài khoản: ảnh nháp bài đăng (post.dart) và thư mục nháp đăng hàng loạt.
Future<void> clearAccountFiles() async {
  await bulkDraftSaving.catchError((_) {}); // lần lưu nháp đang dở xong rồi mới xoá, không để nó ghi lại sau
  try {
    final dir = (await getApplicationSupportDirectory()).path;
    // post-draft.img (ảnh đầu) và post-draft-2.img … post-draft-10.img (đăng nhiều ảnh).
    for (final n in ['post-draft.img', for (var i = 2; i <= 10; i++) 'post-draft-$i.img']) {
      final img = File('$dir/$n');
      if (await img.exists()) await img.delete();
    }
    for (final n in ['bulk-draft', 'bulk-draft.tmp', 'bulk-draft.old', 'social-draft']) {
      final bulk = Directory('$dir/$n');
      if (await bulk.exists()) await bulk.delete(recursive: true);
    }
  } catch (e) {
    debugPrint('signOut: không xoá được tệp nháp: $e');
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Bản phát hành: lỗi khi vẽ màn hình chỉ hiện ô xám trống. Hiện lý do để người dùng chụp gửi, biết ngay chỗ nào lỗi.
  ErrorWidget.builder = (d) => Material(
    color: Bs.bg,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Text(
        '⚠️ Màn hình này bị lỗi, chụp màn hình gửi để sửa:\n${d.exceptionAsString()}\n${d.stack.toString().split('\n').take(4).join('\n')}',
        style: const TextStyle(fontSize: 12, color: Bs.text),
      ),
    ),
  );
  onTokenExpired = () {
    // Đang đăng nhập / mở app thì _loadPages tự xử lý; chỉ đăng xuất một lần.
    if (session.token == null || session.loading) return;
    session.error = 'Phiên đăng nhập hết hạn, đăng nhập lại.';
    session.signOut(keepBaostar: true);
  };
  onPostReminderTap = () => navKey.currentState?.push(MaterialPageRoute(builder: (_) => const PostScreen()));
  onPromoTap = () => navKey.currentState?.push(MaterialPageRoute(builder: (_) => const PostScreen(promo: true)));
  Watch.init(() => session.token);
  loadZaloPhone();
  onBankTap = () => navKey.currentState?.push(MaterialPageRoute(builder: (_) => const BankLogScreen()));
  onVipTap = (d) => openVipPosts(d).ignore();
  onNewPostTap = (d, order) =>
      order ? orderAskedPost(d).catchError((_) {}) : navKey.currentState?.push(MaterialPageRoute(builder: (_) => const AssetsScreen()));
  session.restore().then((_) async {
    if (session.token != null) Push.register(session.token!);
    // Mở app bằng thông báo nhắc lên bài (khi app đang tắt hẳn).
    try {
      await initNotify();
      final data = session.token == null ? null : await launchData(), type = data?['type'];
      if (type == 'postReminder') onPostReminderTap?.call();
      if (type == 'promo') onPromoTap?.call();
      if (type == 'bankLog') onBankTap?.call();
      if (type == 'vipShort') onVipTap?.call(data!);
      final np = session.token == null ? null : await launchNewPost();
      if (np != null) onNewPostTap?.call(np.$1, np.$2);
    } catch (_) {}
    // Hẹn lại nhắc giờ vàng theo múi giờ hiện tại của máy (đổi múi giờ / giờ mùa hè từ lần hẹn trước).
    await resyncPostReminders().catchError((e) => debugPrint('main: hẹn lại nhắc giờ vàng lỗi: $e'));
    await syncPromoReminders();
    Updater.whatsNew().whenComplete(() => Updater.check(silent: true));
  });
  runApp(const App());
}

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: navKey,
    title: 'Quản lý Page',
    theme: Bs.theme(),
    builder: (_, child) => TaskDock(child: KeyboardInsetFix(child: child!)),
    home: ListenableBuilder(
      listenable: session,
      // Mở app / đăng nhập / đăng xuất: đổi màn bằng hiện mờ dần thay vì nhảy cái rụp.
      builder: (_, __) => FadeSwitch(
        child: session.loading
            ? const SplashScreen(key: ValueKey('splash'))
            : session.token == null
            ? const LoginScreen(key: ValueKey('login'))
            : const Home(key: ValueKey('home')),
      ),
    ),
  );
}

/// Màn chờ lúc mở app / đang đăng nhập: logo phập phồng nhẹ + thanh tải mảnh.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});
  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> with SingleTickerProviderStateMixin {
  late final c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    Motion.off(context) ? c.stop() : c.repeat(reverse: true);
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Bs.surface,
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ScaleTransition(
            scale: Tween(begin: .94, end: 1.04).animate(CurvedAnimation(parent: c, curve: Curves.easeInOut)),
            child: const AppLogo(),
          ),
          const SizedBox(height: 20),
          const Text(
            'Quản lý Page',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Bs.text),
          ),
          const SizedBox(height: 16),
          SizedBox(width: 120, child: LinearProgressIndicator(minHeight: 3, borderRadius: BorderRadius.circular(2))),
        ],
      ),
    ),
  );
}

/// Logo app: ô vuông bo góc nền xanh chuyển màu, có bóng.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 64});
  final double size;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      gradient: const LinearGradient(colors: Bs.gradBlue, begin: Alignment.topLeft, end: Alignment.bottomRight),
      borderRadius: BorderRadius.circular(size / 4),
      boxShadow: [BoxShadow(color: Bs.blue.withValues(alpha: .3), blurRadius: 16, offset: const Offset(0, 6))],
    ),
    child: Icon(Icons.storefront_rounded, size: size * .56, color: Colors.white),
  );
}

/// Sửa lỗi Android: bàn phím đã ẩn mà Flutter vẫn giữ khoảng chừa cho bàn phím (ô nhắn tin kẹt giữa màn hình,
/// danh sách hộp thư bị cắt nửa dưới), hay gặp khi bàn phím đóng lúc đang mở tấm trượt / chuyển màn.
/// Không có ô chữ nào đang được chọn thì không thể có bàn phím: bỏ khoảng chừa đó.
class KeyboardInsetFix extends StatefulWidget {
  final Widget child;
  const KeyboardInsetFix({super.key, required this.child});
  @override
  State<KeyboardInsetFix> createState() => _KeyboardInsetFixState();
}

class _KeyboardInsetFixState extends State<KeyboardInsetFix> {
  bool typing = false;

  void _focus() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    final t = ctx != null && ctx.mounted && (ctx.widget is EditableText || ctx.findAncestorWidgetOfExactType<EditableText>() != null);
    if (t != typing && mounted) setState(() => typing = t);
  }

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_focus);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_focus);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    if (typing || mq.viewInsets.bottom == 0) return widget.child;
    return MediaQuery(
      data: mq.copyWith(viewInsets: mq.viewInsets.copyWith(bottom: 0)),
      child: widget.child,
    );
  }
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final tokenBox = TextEditingController();
  String msg = '';
  bool busy = false; // đang chờ cửa sổ đăng nhập Facebook

  Future<void> fbLogin() async {
    setState(() {
      msg = '';
      busy = true;
    });
    try {
      await _fbLogin();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _fbLogin() async {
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
        'pages_manage_posts', // Đăng bài lên Page (tab Đăng bài)
        'read_insights', // Lượt xem / tiếp cận của bài đã đăng
        'ads_management', // Bài ảnh / hẹn giờ có nút Gửi tin nhắn thật (tạo qua tài khoản quảng cáo, như bản PC)
      ],
    );
    if (r.status == LoginStatus.success && r.accessToken != null) {
      await session.signIn(r.accessToken!.tokenString);
    } else if (mounted) {
      setState(() => msg = r.status == LoginStatus.cancelled ? 'Đã huỷ đăng nhập.' : 'Đăng nhập lỗi: ${r.message ?? r.status.name}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final err = msg.isNotEmpty ? msg : session.error;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(16),
              children: [
                const FadeSlideIn(child: Center(child: AppLogo())),
                const SizedBox(height: 16),
                FadeSlideIn(
                  index: 1,
                  child: Text('Quản lý Page', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineMedium),
                ),
                const SizedBox(height: 6),
                const FadeSlideIn(
                  index: 2,
                  child: Text(
                    'Tin nhắn, bình luận và đơn hàng của mọi Page ở một nơi',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 15, color: Bs.text2),
                  ),
                ),
                const SizedBox(height: 24),
                FadeSlideIn(
                  index: 3,
                  child: BsGroup(
                    margin: EdgeInsets.zero,
                    padding: const EdgeInsets.all(16),
                    children: [
                      const Text('Đăng nhập', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      const Text('Dùng tài khoản Facebook đang quản lý Page của bạn.', style: TextStyle(color: Bs.text2)),
                      const SizedBox(height: 16),
                      Pressable(
                        child: FilledButton.icon(
                          onPressed: busy ? null : fbLogin,
                          icon: busy
                              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Bs.text3))
                              : const Icon(Icons.facebook),
                          label: Text(busy ? 'Đang mở Facebook…' : 'Tiếp tục với Facebook'),
                        ),
                      ),
                      AnimatedSize(
                        duration: Motion.fast,
                        curve: Motion.curve,
                        child: err.isEmpty
                            ? const SizedBox(width: double.infinity)
                            : Padding(
                                padding: const EdgeInsets.only(top: 12),
                                child: Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(color: Bs.redSoft, borderRadius: BorderRadius.circular(6)),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Icon(Icons.error_outline, size: 18, color: Bs.red),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(err, style: const TextStyle(color: Bs.red)),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                FadeSlideIn(
                  index: 4,
                  child: BsGroup(
                    margin: EdgeInsets.zero,
                    children: [
                      ExpansionTile(
                        leading: const Icon(Icons.key_outlined),
                        title: const Text('Dán token thủ công', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        children: [
                          TextField(
                            controller: tokenBox,
                            decoration: const InputDecoration(labelText: 'Token người dùng Facebook'),
                            maxLines: 3,
                          ),
                          const SizedBox(height: 8),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton(
                              onPressed: () => tokenBox.text.trim().isEmpty ? null : session.signIn(tokenBox.text.trim()),
                              child: const Text('Dùng token này'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with SingleTickerProviderStateMixin {
  int tab = 0;
  final opened = <int>{0}; // thẻ đã mở ít nhất một lần
  // Đổi tab: tab mới hiện dần + trượt lên rất nhẹ (vẫn giữ trạng thái từng tab nhờ IndexedStack).
  late final fade = AnimationController(vsync: this, duration: Motion.normal, value: 1);

  @override
  void dispose() {
    fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Nút Back ở thẻ khác: về Hộp thư trước, ở Hộp thư mới thoát app.
    canPop: tab == 0,
    onPopInvokedWithResult: (did, _) {
      if (did || tab == 0) return;
      if (tab == 2 && postsKey.currentState?.picked != null) return; // đang chọn nhiều bài: Back chỉ thôi chọn
      setState(() => tab = 0);
    },
    child: Scaffold(
    body: AnimatedBuilder(
      animation: fade,
      builder: (_, child) {
        final v = Motion.curve.transform(fade.value);
        return Opacity(
          opacity: .4 + .6 * v,
          child: Transform.translate(offset: Offset(0, 10 * (1 - v)), child: child),
        );
      },
      // Thẻ chưa mở lần nào thì chưa dựng (mở app chỉ dựng Hộp thư, không tải Đơn hàng / số dư Baostar ngầm);
      // mở rồi thì IndexedStack giữ nguyên trạng thái như trước.
      // RepaintBoundary: hiệu ứng đổi tab chỉ di chuyển lớp đã vẽ, không vẽ lại cả màn từng khung hình.
      child: RepaintBoundary(
        child: IndexedStack(
          index: tab,
          children: [
            for (final (i, screen) in [
              const InboxScreen(),
              opened.contains(1) ? AutomationScreen(key: automationKey) : const SizedBox.shrink(),
              opened.contains(2) ? PostsScreen(key: postsKey, asTab: true) : const SizedBox.shrink(),
              opened.contains(3) ? OrdersScreen() : const SizedBox.shrink(),
              opened.contains(4) ? const MoreScreen() : const SizedBox.shrink(),
            ].indexed)
              TickerMode(enabled: i == tab, child: screen), // tab đang ẩn: dừng hiệu ứng chạy lặp (khung xương, vòng tải, ô trống)
          ],
        ),
      ),
    ), // OrdersScreen không const: đổi tab là vẽ lại từ Cloud.items
    // Thanh dưới mềm: bo góc trên, bóng nhẹ thay cho đường kẻ, biểu tượng bo tròn.
    bottomNavigationBar: Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Bs.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .06), blurRadius: 16, offset: const Offset(0, -2))],
      ),
      child: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) {
          if (i == tab) return;
          if (!Motion.off(context)) fade.forward(from: 0);
          final first = opened.add(i);
          setState(() => tab = i);
          void open() {
            if (i == 1) automationKey.currentState?.opened();
            if (i == 2) postsKey.currentState?.opened();
          }

          // Thẻ vừa dựng lần đầu: Tự động tự tải khi dựng; Đăng bài đợi khung hình này dựng xong mới có State để gọi opened().
          if (!first) {
            open();
          } else if (i == 2) {
            WidgetsBinding.instance.addPostFrameCallback((_) => open());
          }
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.chat_bubble_outline_rounded), selectedIcon: Icon(Icons.chat_bubble_rounded), label: 'Hộp thư'),
          NavigationDestination(icon: Icon(Icons.bolt_outlined), selectedIcon: Icon(Icons.bolt_rounded), label: 'Tự động'),
          NavigationDestination(icon: Icon(Icons.edit_note_outlined), selectedIcon: Icon(Icons.edit_note_rounded), label: 'Đăng bài'),
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long_rounded), label: 'Đơn hàng'),
          NavigationDestination(icon: Icon(Icons.grid_view_rounded), selectedIcon: Icon(Icons.grid_view_rounded), label: 'Menu'),
        ],
      ),
    ),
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
  bool autoRun = true;

  // Quay lại từ hộp thoại pin của Android: xem lại đã được chạy nền chưa.
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) {
      Push.batteryOk();
      checkBank();
    }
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
    checkBank();
    SharedPreferences.getInstance().then((p) => mounted ? setState(() => autoRun = p.getBool(bankAutoRunKey) ?? true) : null);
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
        await Cloud.updatePart('svc', (svc) => '${svc['apiKey'] ?? ''}'.isEmpty ? {...svc, 'apiKey': store.key, 'apiUrl': store.url} : null);
      }
    } catch (e) {
      if (mounted) setState(() => msg = friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Cài đặt')),
    body: ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        const SectionHeader('Baostar'),
        BsGroup(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              controller: key,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'API key'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: url,
              decoration: const InputDecoration(labelText: 'URL API'),
            ),
            const SizedBox(height: 12),
            FilledButton(onPressed: save, child: const Text('Lưu và kiểm tra')),
            if (msg.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(msg, style: const TextStyle(color: Bs.text2)),
              ),
          ],
        ),
        const SectionHeader('Thông báo'),
        BsGroup(
          children: [
            ValueListenableBuilder(
              valueListenable: Push.status,
              builder: (_, s, _) => ListTile(
                leading: const BsIcon(Icons.notifications_none, color: Bs.blue),
                title: const Text('Trạng thái'),
                subtitle: Text(s),
              ),
            ),
            ValueListenableBuilder(
              valueListenable: Push.battery,
              builder: (_, ok, _) => ListTile(
                leading: BsIcon(Icons.battery_charging_full, color: ok == true ? Bs.green : Bs.amber),
                title: const Text('Chạy nền không giới hạn pin'),
                subtitle: Text(ok == true ? 'Đã bật: tắt màn hình vẫn nhận tin khách ngay' : 'Chưa bật: máy có thể chặn thông báo khi app chạy nền'),
                trailing: ok == true
                    ? const Icon(Icons.check_circle, color: Bs.green)
                    : FilledButton(
                        style: FilledButton.styleFrom(minimumSize: const Size(56, 36)),
                        onPressed: () async {
                          await Push.askBattery();
                        },
                        child: const Text('Bật'),
                      ),
              ),
            ),
            ValueListenableBuilder(
              valueListenable: Watch.off,
              builder: (_, off, _) => SwitchListTile(
                secondary: const BsIcon(Icons.sync, color: Bs.blue),
                title: const Text('Tự báo tin khi máy chủ bot khoá'),
                subtitle: const Text('Chạy nền, hỏi Facebook mỗi phút, tốn pin hơn. Máy chủ mở lại thì tự dừng.'),
                value: !off,
                onChanged: (v) => Watch.setOff(!v),
              ),
            ),
            ValueListenableBuilder(
              valueListenable: bankOk,
              builder: (_, ok, _) => ListTile(
                leading: BsIcon(Icons.account_balance, color: ok == true ? Bs.green : Bs.amber),
                title: const Text('Tự nhận khách chuyển khoản'),
                subtitle: Text(
                  ok == true
                      ? 'Đang bật: thông báo biến động số dư có đúng mã DV… và đủ tiền thì tự xác nhận đã nhận tiền'
                      : 'Cho app đọc thông báo của app ngân hàng để tự nhận tiền theo mã báo giá',
                ),
                trailing: ok == true
                    ? const Icon(Icons.check_circle, color: Bs.green)
                    : FilledButton(
                        style: FilledButton.styleFrom(minimumSize: const Size(56, 36)),
                        onPressed: askBank,
                        child: const Text('Bật'),
                      ),
              ),
            ),
            ListTile(
              leading: const BsIcon(Icons.receipt_long, color: Bs.teal),
              title: const Text('Lịch sử nhận tiền'),
              subtitle: const Text('50 thông báo ngân hàng gần nhất: đã khớp, thiếu tiền, không có mã… Gán tay tiền không mã cho báo giá'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BankLogScreen())),
            ),
            SwitchListTile(
              secondary: const BsIcon(Icons.bolt, color: Bs.blue),
              title: const Text('Nhận đủ tiền thì tự tạo đơn Baostar'),
              subtitle: const Text('Tắt: chỉ đánh dấu đã nhận tiền, bạn tự bấm Tạo đơn'),
              value: autoRun,
              onChanged: (v) async {
                setState(() => autoRun = v);
                await (await SharedPreferences.getInstance()).setBool(bankAutoRunKey, v);
              },
            ),
            ListTile(
              leading: const BsIcon(Icons.sell_outlined, color: Bs.green),
              title: const Text('Bảng giá bán'),
              subtitle: const Text('Gói bot bán cho khách: dịch vụ, VIP/thường, giá, máy chủ'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PriceListScreen())),
            ),
            ListTile(
              leading: const BsIcon(Icons.alarm, color: Bs.amber),
              title: const Text('Nhắc khách chưa chuyển khoản'),
              subtitle: const Text('Bot tự nhắn 1 lần khi khách im sau báo giá'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const FollowupScreen())),
            ),
            ListTile(
              leading: const BsIcon(Icons.task_alt, color: Bs.green),
              title: const Text('Báo khách khi đơn hoàn thành'),
              subtitle: const Text('Máy chủ theo dõi đơn qua API, xong thì tự nhắn khách'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DoneNotifyScreen())),
            ),
            ListTile(
              leading: const BsIcon(Icons.troubleshoot, color: Bs.teal),
              title: const Text('Kiểm tra nhận tin nhắn'),
              subtitle: const Text('Xem tin khách mắc ở đâu: Facebook → máy chủ → điện thoại'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DiagScreen())),
            ),
          ],
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text('Chỉ báo tin của Page đã "Kết nối Page" với máy chủ bot trên trang web.', style: TextStyle(fontSize: 12, color: Bs.text2)),
        ),
        const SectionHeader('Phiên bản'),
        const BsGroup(children: [UpdateTile(), ChangelogTile()]),
        const PagePickerGroup(),
        BsGroup(
          children: [
            ListTile(
              leading: const BsIcon(Icons.logout, color: Bs.red),
              title: const Text(
                'Đăng xuất Facebook',
                style: TextStyle(color: Bs.red, fontWeight: FontWeight.w600),
              ),
              onTap: () async {
                await flushOrders().catchError((_) {});
                final synced = await Cloud.flushWaiting() && !await ordersUnsaved();
                if (!context.mounted) return;
                if (!synced) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('🔒 Chưa đăng xuất được: máy đang giữ đơn / báo giá / tin mẫu chưa đồng bộ, đăng xuất là mất. Có mạng / máy chủ mở lại rồi thử lại.')),
                  );
                  return;
                }
                if (await confirm(context, 'Đăng xuất?', 'Phải đăng nhập Facebook lại; API key Baostar trên máy sẽ bị xoá.')) session.signOut();
              },
            ),
          ],
        ),
      ],
    ),
  );
}

/// Cài đặt › Page đang quản lý: tick chọn Page muốn làm việc rồi bấm Áp dụng.
/// Page bỏ chọn chỉ bị ẩn khỏi app (hộp thư, bình luận, đăng bài…), không xoá dữ liệu; chọn lại là hiện lại.
class PagePickerGroup extends StatefulWidget {
  const PagePickerGroup({super.key});
  @override
  State<PagePickerGroup> createState() => _PagePickerGroupState();
}

class _PagePickerGroupState extends State<PagePickerGroup> {
  late Set<String> picked = saved, _base = saved;
  bool _touched = false; // người dùng đã tick / bỏ tick (chưa Áp dụng)

  Set<String> get saved => {for (final p in session.pages) p.id};

  /// Danh sách Page tải xong sau khi mở Cài đặt (mở lúc đang tải, hoặc có Page mới trên Facebook) mà người dùng chưa tick gì:
  /// theo danh sách mới, không để Page đang dùng hiện ô trống (bấm Áp dụng sẽ ẩn nhầm Page đó).
  void _sync() {
    final s = saved;
    if (_touched || (s.length == _base.length && s.containsAll(_base))) return;
    picked = {...s};
    _base = s;
  }

  void _onSession() => mounted ? setState(() {}) : null;

  @override
  void initState() {
    super.initState();
    session.addListener(_onSession);
  }

  @override
  void dispose() {
    session.removeListener(_onSession);
    super.dispose();
  }

  void _edit(VoidCallback f) => setState(() {
    _touched = true;
    f();
  });
  bool get changed => picked.length != saved.length || !picked.containsAll(saved);

  Future<void> apply() async {
    await session.setHiddenPages({
      for (final p in session.allPages)
        if (!picked.contains(p.id)) p.id,
    });
    // Đang lọc theo một Page vừa bỏ chọn → về Tất cả Page.
    final ids = {for (final p in session.pages) p.id};
    final posts = postsKey.currentState, comments = commentsKey.currentState;
    if (posts != null && posts.pageFilter != null && !ids.contains(posts.pageFilter)) posts.pageFilter = null;
    if (comments != null && comments.pageFilter != null && !ids.contains(comments.pageFilter)) comments.pageFilter = null;
    posts?.refresh();
    comments?.refresh();
    automationKey.currentState?.refresh();
    if (!mounted) return;
    setState(() {
      _touched = false;
      picked = saved;
      _base = saved;
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Đã áp dụng: quản lý ${session.pages.length} Page.')));
  }

  @override
  Widget build(BuildContext context) {
    _sync();
    final all = session.allPages;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader('Page đang quản lý (${session.pages.length}/${all.length})'),
        BsGroup(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text('Đã chọn ${picked.length}/${all.length}', style: const TextStyle(color: Bs.text2)),
                  ),
                  TextButton(
                    onPressed: () => _edit(() => picked = picked.length == all.length ? {} : {for (final p in all) p.id}),
                    child: Text(picked.length == all.length ? 'Bỏ chọn hết' : 'Chọn hết'),
                  ),
                  FilledButton(onPressed: changed && picked.isNotEmpty ? apply : null, child: const Text('Áp dụng')),
                ],
              ),
            ),
            if (picked.isEmpty)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Text('Chọn ít nhất 1 Page.', style: TextStyle(color: Bs.red, fontSize: 12)),
              ),
            for (final p in all)
              CheckboxListTile(
                value: picked.contains(p.id),
                onChanged: (v) => _edit(() => v == true ? picked.add(p.id) : picked.remove(p.id)),
                secondary: avatar(p.picture, p.name),
                title: Text(p.name),
                controlAffinity: ListTileControlAffinity.trailing,
              ),
          ],
        ),
      ],
    );
  }
}

Widget avatar(String url, String name, {double r = 18, VoidCallback? onBroken}) => CircleAvatar(
  radius: r,
  backgroundColor: Bs.tint(name).withValues(alpha: .16),
  foregroundColor: Bs.tint(name),
  // ảnh lỗi/hết hạn → vẫn thấy chữ cái đầu. Giải mã ở cỡ hiển thị (×3 cho màn nét): ảnh khách gốc tới vài trăm px, cuộn hộp thư khỏi giật.
  foregroundImage: url.isEmpty ? null : ResizeImage(NetworkImage(url), width: (r * 6).round(), height: (r * 6).round(), policy: ResizeImagePolicy.fit),
  onForegroundImageError: url.isEmpty ? null : (_, _) => onBroken?.call(),
  child: Text(
    name.isEmpty ? '?' : name.characters.first.toUpperCase(),
    style: TextStyle(fontSize: r * .8, fontWeight: FontWeight.w600),
  ),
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
    Future.microtask(run); // Push.register đổi status ngay: không được chạy giữa lúc đang dựng màn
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
      if (mounted) setState(() => error = friendlyError(e));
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
    leading: Icon(ok ? Icons.check_circle : Icons.error, color: ok ? Bs.green : Bs.red),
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
          ? const BsLoading()
          : ListView(
              padding: const EdgeInsets.only(top: 12, bottom: 24),
              children: [
                BsGroup(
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
                  ],
                ),
                const SectionHeader('Từng Page'),
                BsGroup(
                  children: [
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
                  ],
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
      if (mounted) snack(context, 'Chưa lưu được: ${friendlyError(e)}');
    }
    if (mounted) setState(() => saving = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Nhắc khách chưa chuyển khoản')),
    body: loading
        ? const BsLoading()
        : ListView(
            padding: const EdgeInsets.only(top: 12, bottom: 24),
            children: [
              BsGroup(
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
                    style: TextStyle(fontSize: 13, color: Bs.text2),
                    'Facebook chỉ cho Page nhắn trong 24 giờ kể từ tin cuối của khách, nên chỉ nhắc khi còn trong khoảng đó. Mỗi báo giá nhắc tối đa 1 lần.',
                  ),
                  const SizedBox(height: 16),
                  FilledButton(onPressed: saving ? null : save, child: Text(saving ? 'Đang lưu…' : 'Lưu')),
                ],
              ),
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
      if (mounted) snack(context, 'Chưa lưu được: ${friendlyError(e)}');
    }
    if (mounted) setState(() => saving = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Báo khách khi đơn hoàn thành')),
    body: loading
        ? const BsLoading()
        : ListView(
            padding: const EdgeInsets.only(top: 12, bottom: 24),
            children: [
              BsGroup(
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
                        style: TextStyle(color: Bs.amber),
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
            ],
          ),
  );
}
