import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'assets.dart' show isOwnOrder;
import 'baostar.dart';
import 'cloud.dart';
import 'fbuid.dart';
import 'lineedit.dart';
import 'main.dart';
import 'theme.dart';
import 'ticket.dart';
import 'vipposts.dart';

/// Hội thoại để nhắn khách của đơn/báo giá (Page + PSID đã lưu); null khi đơn tạo ở PC không có khách Messenger.
Conversation? customerConv(Map o) {
  final page = session.pageById('${o['pageKey'] ?? ''}'), psid = '${o['psid'] ?? ''}';
  return page == null || psid.isEmpty ? null : Conversation(page, '', '', psid, '${o['customer']?['name'] ?? ''}', DateTime.now(), 0);
}

Widget _who(Map o, String pic) {
  final name = '${o['customer']?['name'] ?? ''}'.isEmpty ? 'Khách' : '${o['customer']['name']}';
  final page = '${o['pageName'] ?? ''}';
  return ListTile(
    contentPadding: EdgeInsets.zero,
    leading: avatar(pic, name, r: 26),
    title: Text(name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 17)),
    subtitle: page.isEmpty ? null : Text('Chốt ở $page'),
  );
}

Widget _row(String label, String value, {Widget? trailing, IconData? icon, Color? ink}) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 4),
  child: Row(
    children: [
      if (icon != null) ...[BsIcon(icon, color: ink ?? Bs.blue, size: 28), const SizedBox(width: 10)],
      if (label.isNotEmpty)
        SizedBox(
          width: icon == null ? 96 : 90,
          child: Text(label, style: TextStyle(color: ink ?? Bs.text2)),
        ),
      Expanded(child: SelectableText(value, style: ink == null ? null : TextStyle(color: ink, fontWeight: FontWeight.w600))),
      ?trailing,
    ],
  ),
);

void _copy(BuildContext context, String text) {
  Clipboard.setData(ClipboardData(text: text));
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Đã chép: $text')));
}

Widget _linkRow(BuildContext context, String link) => _row(
  '',
  link,
  icon: Icons.link,
  ink: Bs.blueDark,
  trailing: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(tooltip: 'Chép link', icon: const Icon(Icons.copy, size: 20, color: Bs.blue), onPressed: () => _copy(context, link)),
      if (const {'http', 'https'}.contains(Uri.tryParse(link)?.scheme)) // link do khách gửi: không mở intent:, tel:…
        IconButton(
          tooltip: 'Mở link',
          icon: const Icon(Icons.open_in_new, size: 20, color: Bs.blue),
          onPressed: () => launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication),
        ),
    ],
  ),
);

/// Màu chữ theo màu trạng thái, bản đậm để đọc rõ trên nền trắng.
Color _ink(Color status) => switch (status) {
  Bs.green => Bs.greenDark,
  Bs.red => const Color(0xFFB3152F),
  Bs.amber => Bs.amberDark,
  _ => Bs.blueDark,
};

/// Màu trạng thái một yêu cầu bảo hành.
Color _refillInk(String s) => switch (s.toLowerCase()) {
  'completed' => Bs.greenDark,
  'rejected' || 'canceled' || 'cancelled' || 'error' => Bs.red,
  'in progress' || 'processing' => Bs.blueDark,
  _ => Bs.amberDark,
};

/// Nền đầu màn theo màu trạng thái: đủ đậm cho chữ trắng, riêng vàng thì sáng và dùng chữ đậm.
List<Color> _headGrad(Color status) => switch (status) {
  Bs.green => Bs.gradMoney,
  Bs.red => [_ink(Bs.red), Bs.red],
  Bs.amber => const [Color(0xFFFFD54F), Color(0xFFFFE79A)],
  _ => const [Bs.blueDark, Bs.blue],
};

/// Ô tiền có nền màu (bán, gốc, lãi); số dài thì thu nhỏ chữ, không xuống dòng.
Widget _moneyTile(String label, num v, Color ink, Color bg) => Expanded(
  child: Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
    decoration: BoxDecoration(color: bg, borderRadius: Bs.radius),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 12, color: ink)),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: SelectableText(money(v), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: ink)),
        ),
      ],
    ),
  ),
);

/// Nút phụ nền nhạt có màu riêng, để phân biệt các việc trên cùng màn.
ButtonStyle _tint(Color ink, Color bg) => FilledButton.styleFrom(backgroundColor: bg, foregroundColor: ink);

final refillDone = RegExp(r'^(completed|rejected|canceled|cancelled|error)$', caseSensitive: false);
String refillVi(String s) => switch (s.toLowerCase()) {
  'pending' || '' => 'Chờ xử lý',
  'in progress' || 'processing' => 'Đang bù',
  'completed' => 'Đã bù xong',
  'rejected' => 'Bị từ chối',
  'canceled' || 'cancelled' => 'Đã huỷ',
  _ => s,
};

/// Chi tiết một đơn Baostar: khách, dịch vụ, tiền, trạng thái; cập nhật trạng thái, nhắn khách, bảo hành.
class OrderDetailScreen extends StatefulWidget {
  final Map o;
  final String pic;
  const OrderDetailScreen(this.o, this.pic, {super.key});
  @override
  State<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends State<OrderDetailScreen> {
  bool busy = false;
  Map get o => widget.o;
  String vipLine = ''; // kết quả đo like từng bài lần gần nhất
  bool vipShort = false; // có bài thiếu like: tô đỏ

  @override
  void initState() {
    super.initState();
    if (isVipLike(o)) _loadVip();
  }

  Future<void> _loadVip() async {
    final posts = await savedVipPosts(o).catchError((_) => <VipPost>[]);
    if (!mounted || posts.isEmpty) return;
    final states = vipStates(posts, vipPackages(o));
    setState(() {
      vipLine = '${vipSummary(states)} (đo ${shortDate(posts.map((p) => p.checkedAt).reduce(max))})';
      vipShort = states.containsValue(VipState.short);
    });
  }

  void snack(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> run(Future<String> Function() f) async {
    if (busy) return; // chạm đúp lúc máy giật: chỉ gửi khách một lần
    setState(() => busy = true);
    try {
      snack(await f());
    } catch (e) {
      snack('Lỗi: ${friendlyError(e)}');
    }
    if (mounted) setState(() => busy = false);
  }

  // Đơn đã đổi (có thể đã báo khách) nhưng lưu lên máy chủ lỗi: bấm lại thì lưu tiếp, không nhắn khách lần nữa.
  bool unsaved = false;

  /// Màn mở lâu: máy chủ bot có thể đã cập nhật và báo khách đơn xong. Lấy bản mới nhất trước khi sửa (không ghi bản cũ đè lên, không nhắn khách lần 2).
  Future<void> _fresh() async {
    if (unsaved) return;
    final f = (await freshOrders([o])).first;
    if (!identical(f, o)) {
      o
        ..clear()
        ..addAll(f);
    }
  }

  Future<String> updateStatus() async {
    final b = await BaostarStore.load();
    await _fresh();
    var told = 0;
    // Yêu cầu bảo hành đang chờ: hỏi luôn đã bù xong chưa (không thì dùng riêng điện thoại sẽ kẹt ở "chưa xong", không gửi lại được).
    final last = (o['refills'] as List?)?.lastOrNull;
    var refillMsg = '';
    if (last is Map && !refillDone.hasMatch('${last['status'] ?? ''}')) {
      final st = await b.refillStatus('${last['id']}').catchError((_) => '');
      if (st.isNotEmpty && st != last['status']) {
        o['refills'] = [...(o['refills'] as List).take((o['refills'] as List).length - 1), {...last, 'status': st, 'updatedAt': now()}];
        refillMsg = ' · bảo hành: ${refillVi(st).toLowerCase()}';
        unsaved = true;
      }
    }
    if (applyStatus(o, await b.statusInfo('${o['providerOrderId']}'))) {
      told = await tellDoneOrders([o]);
      unsaved = true;
    } else if (!unsaved) {
      return 'Trạng thái chưa đổi.';
    }
    try {
      await Cloud.saveList('orders', upsert: [o]);
      unsaved = false;
    } catch (e) {
      // Không báo "Lỗi" chung chung: khách có thể đã được nhắn, chỉ còn bước lưu.
      return '${told > 0 ? 'Đã báo khách nhưng ' : ''}chưa lưu được trạng thái lên máy chủ (${friendlyError(e)}). Bấm Cập nhật lại để lưu, không nhắn khách lần nữa.';
    }
    return 'Đã cập nhật: ${orderStatusVi(o)}${told > 0 ? ' · đã báo khách' : ''}$refillMsg';
  }

  Future<void> tell() async {
    final c = customerConv(o)!;
    await loadUids([o]);
    var posts = '';
    if (mounted && vipLive(o)) {
      // Số like mới nhất cho khách; quét quá lâu hoặc lỗi thì dùng lần đo trước.
      setState(() => busy = true);
      await refreshVip([o], () => !mounted).timeout(const Duration(seconds: 40)).catchError((_) {});
      posts = vipReport(await savedVipPosts(o).catchError((_) => <VipPost>[]), vipPackages(o));
      if (mounted) setState(() => busy = false);
      _loadVip().ignore();
    }
    if (!mounted) return;
    final text = TextEditingController(text: orderStatusMsg(o, vipPosts: posts));
    final ok = await bsDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Nhắn khách'),
        content: TextField(controller: text, maxLines: 12, minLines: 3),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Gửi')),
        ],
      ),
    );
    if (ok != true) return;
    await run(() async {
      await sendTextTo(c, text.text);
      // Đơn huỷ / chạy thiếu / gói VIP (không có tiến độ x/y): chỉ nhắn chữ, không gửi ảnh tiến độ.
      if (o['status'] != 'cancelled' && !isPartial(o) && !isVipOrder(o)) {
        unawaited(sendOrderTicket(c.page, c.customerId, o['status'] == 'done' ? TicketKind.done : TicketKind.progress, [Map.of(o)]));
      }
      // Đã tự báo khách đơn xong: máy chủ không nhắn tin hoàn thành lần nữa.
      if (o['status'] == 'done' && (o['doneSentAt'] ?? 0) == 0) {
        await _fresh();
        o['doneSentAt'] = DateTime.now().millisecondsSinceEpoch;
        o['doneWaitAt'] = 0;
        await Cloud.saveList('orders', upsert: [o]).then((_) => unsaved = false).catchError((_) => unsaved = true);
      }
      return 'Đã nhắn khách.';
    });
  }

  // Như requestRefill của PC: không gửi khi yêu cầu trước chưa xong; lưu refills[] để PC theo dõi kết quả.
  bool get _refilling {
    final last = (o['refills'] as List?)?.lastOrNull;
    return last is Map && !refillDone.hasMatch('${last['status'] ?? ''}');
  }

  Future<void> refill() async {
    const wait = 'Đơn này đang có yêu cầu bảo hành chưa xong. Bấm Cập nhật trạng thái để xem Baostar bù tới đâu.';
    if (_refilling) return snack(wait);
    final again = _refillUnsure
        ? '\n\nLần gửi trước mất kết nối: Baostar có thể đã nhận yêu cầu. Xem Lịch sử bảo hành trên Baostar trước khi gửi lại.'
        : '';
    if (!await confirm(context, 'Bảo hành đơn #${o['providerOrderId']}?', 'Gửi yêu cầu Baostar bù số lượng tụt (miễn phí).\n\n${o['link'] ?? ''}$again')) return;
    await run(() async {
      await _fresh();
      if (_refilling) return wait; // máy tính vừa gửi yêu cầu cho chính đơn này
      final String id;
      try {
        id = await (await BaostarStore.load()).refill('${o['providerOrderId']}');
      } catch (e) {
        // Mất kết nối / phản hồi hỏng sau khi gửi: Baostar có thể đã nhận. Không mời gửi lại như lỗi thường.
        if (placeUnsure(e)) {
          _refillUnsure = true;
          return 'Chưa rõ Baostar đã nhận yêu cầu bảo hành chưa (mất kết nối). Xem Lịch sử bảo hành trên Baostar trước khi gửi lại.';
        }
        rethrow;
      }
      _refillUnsure = false;
      o['refills'] = [
        ...(o['refills'] as List? ?? []),
        {'id': id, 'at': now(), 'status': 'Pending'},
      ];
      try {
        await Cloud.saveList('orders', upsert: [o]);
        unsaved = false;
      } catch (e) {
        unsaved = true; // Cập nhật trạng thái thì lưu tiếp, không lấy bản trên máy chủ (chưa có yêu cầu này) đè lên
        // Yêu cầu đã gửi: báo rõ để PC / lần sau còn biết (đơn này đang có yêu cầu chưa xong ngay trên máy này).
        return 'Đã gửi yêu cầu bảo hành (mã $id) nhưng chưa lưu được lên máy chủ (${friendlyError(e)}): PC chưa thấy yêu cầu này.';
      }
      return 'Đã gửi yêu cầu bảo hành (mã $id).';
    });
  }

  bool _refillUnsure = false; // lần gửi bảo hành trước mất kết nối, chưa rõ Baostar đã nhận

  /// Đầu màn: khách và trạng thái trên nền màu của trạng thái.
  Widget _head(Color color, String? vip) {
    final name = '${o['customer']?['name'] ?? ''}'.isEmpty ? 'Khách' : '${o['customer']['name']}', page = '${o['pageName'] ?? ''}';
    final light = color == Bs.amber, ink = light ? Bs.text : Colors.white;
    final grad = _headGrad(color), dur = Motion.off(context) ? Duration.zero : Motion.normal;
    // Gói VIP: "bắt đầu / còn" của Baostar không có nghĩa, mỗi bài mới tính riêng.
    final note = vip != null
        ? const {'Chờ kích hoạt': 'Baostar chưa báo gói đã chạy', 'Đang chạy gói': 'tự tăng khi có bài mới'}[vip] ?? ''
        : [if (o['startCount'] != null) 'bắt đầu ${o['startCount']}', if (o['remains'] != null) 'còn ${o['remains']}'].join(' · ');
    // Đổi trạng thái thì màu nền chuyển dần, không nháy.
    return AnimatedContainer(
      duration: dur,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(gradient: LinearGradient(colors: grad), borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(2),
                decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                child: avatar(widget.pic, name, r: 26),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18, color: ink)),
                    if (page.isNotEmpty) Text('Chốt ở $page', style: TextStyle(fontSize: 13, color: ink)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                child: AnimatedDefaultTextStyle(
                  duration: dur,
                  style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: light ? Bs.amberDark : grad.first, fontWeight: FontWeight.w700),
                  child: Text(orderStatusVi(o)),
                ),
              ),
              if (note.isNotEmpty) Text(note, style: TextStyle(color: ink)),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = '${o['svcStatus'] ?? o['status'] ?? ''}', color = statusColor(st), ink = _ink(color), sell = orderSell(o), cost = orderCost(o);
    final service = '${o['displayName'] ?? o['serviceName'] ?? (o['items'] as List?)?.firstOrNull?['name'] ?? 'Đơn'}';
    final vip = vipStatus(o), end = vip == null ? 0 : vipEndOf(o), days = ((end - now()) / 86400000).ceil();
    final hasId = o['providerOrderId'] != null, conv = customerConv(o), refills = (o['refills'] as List? ?? []).whereType<Map>();
    return Scaffold(
      appBar: AppBar(title: Text(hasId ? 'Đơn #${o['providerOrderId']}' : 'Chi tiết đơn', style: TextStyle(color: ink)), bottom: loadingBar(busy)),
      // Kéo xuống để cập nhật trạng thái đơn (như nút Cập nhật trạng thái).
      body: RefreshIndicator(
        notificationPredicate: (n) => hasId && n.depth == 0,
        onRefresh: () => busy ? Future<void>.value() : run(updateStatus),
        child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          _head(color, vip),
          const SizedBox(height: 12),
          BsGroup(
            margin: EdgeInsets.zero,
            padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
            children: [
              Row(
                children: [
                  platformLogo('$service ${o['serviceName'] ?? ''} ${o['link'] ?? ''}', size: 28),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(service, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: ink)),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              if ('${o['link'] ?? ''}'.isNotEmpty) _linkRow(context, '${o['link']}'),
              if (isVipOrder(o))
                _row('Gói', vipFull(o, months: false), icon: Icons.inventory_2_outlined, ink: ink)
              else
                _row('Số lượng', count(orderQty(o)), icon: Icons.tag, ink: ink),
              if (end > 0)
                _row(
                  'Hạn gói',
                  '${shortDate(end)}${days > 0 ? ' · còn $days ngày' : ''}',
                  icon: Icons.event_outlined,
                  ink: days > 3 ? Bs.greenDark : Bs.red,
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (isOwnOrder(o))
                _moneyTile('Tiền gốc · tài sản của tôi', cost, Bs.amberDark, Bs.amberSoft)
              else ...[
                _moneyTile('Bán', sell, Bs.blueDark, Bs.blueSoft),
                const SizedBox(width: 8),
                _moneyTile('Gốc', cost, Bs.amberDark, Bs.amberSoft),
                const SizedBox(width: 8),
                _moneyTile('Lãi', sell - cost, sell < cost ? Bs.red : Bs.greenDark, sell < cost ? Bs.redSoft : Bs.greenSoft),
              ],
            ],
          ),
          const SizedBox(height: 12),
          BsGroup(
            margin: EdgeInsets.zero,
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
            children: [
              if (hasId)
                _row(
                  'Mã Baostar',
                  '#${o['providerOrderId']}',
                  icon: Icons.receipt_long_outlined,
                  ink: ink,
                  trailing: IconButton(
                    tooltip: 'Chép mã',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.copy, size: 20, color: Bs.blue),
                    onPressed: () => _copy(context, '${o['providerOrderId']}'),
                  ),
                ),
              if ('${o['payCode'] ?? ''}'.isNotEmpty) _row('Mã CK', '${o['payCode']}', icon: Icons.payments_outlined, ink: ink),
              _row('Ngày tạo', shortDate(o['at']), icon: Icons.schedule, ink: ink),
              if (doneNote(o) != null) _row('Báo khách', doneNote(o)!, icon: Icons.mark_chat_read_outlined, ink: ((o['doneSentAt'] ?? 0) as num) > 0 ? Bs.greenDark : Bs.amberDark),
              for (final r in refills)
                _row('Bảo hành', 'Mã ${r['id']} · ${refillVi('${r['status'] ?? ''}')} · ${shortDate(r['at'])}', icon: Icons.shield_outlined, ink: _refillInk('${r['status'] ?? ''}')),
              if (o['supportAt'] != null) _row('Hỗ trợ', 'Đã gửi Baostar lúc ${shortDate(o['supportAt'])}', icon: Icons.support_agent, ink: Bs.amberDark),
              if (vipLine.isNotEmpty)
                _row(
                  'Like từng bài',
                  vipLine,
                  icon: Icons.thumb_up_outlined,
                  ink: vipShort ? Bs.red : Bs.greenDark,
                ),
            ],
          ),
          const SizedBox(height: 16),
          if (hasId && vip != null && isVipLike(o)) ...[
            FilledButton.icon(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => VipPostsScreen(o))).then((_) => _loadVip()),
              icon: const Icon(Icons.thumb_up_outlined),
              label: const Text('Thống kê like từng bài'),
            ),
            const SizedBox(height: 8),
          ],
          if (hasId)
            FilledButton.tonalIcon(
              style: _tint(Bs.blueDark, const Color(0xFFD6E6FF)),
              onPressed: busy ? null : () => run(updateStatus).then((_) => mounted ? setState(() {}) : null),
              icon: const Icon(Icons.sync),
              label: const Text('Cập nhật trạng thái'),
            ),
          const SizedBox(height: 8),
          FilledButton.icon(
            style: _tint(Colors.white, Bs.greenDark),
            onPressed: busy || conv == null ? null : tell,
            icon: const Icon(Icons.send),
            label: const Text('Nhắn khách trạng thái đơn'),
          ),
          if (conv == null) const Text('Đơn không có khách Messenger (tạo ở PC hoặc khách lẻ).', style: TextStyle(fontSize: 12, color: Bs.text2)),
          if (hasId && o['status'] != 'cancelled') ...[
            const SizedBox(height: 8),
            FilledButton.icon(
              style: _tint(Bs.amberDark, const Color(0xFFFFEBA8)),
              onPressed: busy
                  ? null
                  : () => askSupport(context, [o])
                        .then((_) => mounted ? setState(() {}) : null)
                        .catchError((e) => snack('Chưa lưu được giờ gửi hỗ trợ: ${friendlyError(e)}')),
              icon: const Icon(Icons.support_agent),
              label: Text(isStuck(o) ? 'Đơn chờ lâu: gửi hỗ trợ Baostar' : 'Gửi hỗ trợ Baostar'),
            ),
          ],
          if (hasId && o['refillable'] == true && o['status'] != 'cancelled') ...[
            const SizedBox(height: 8),
            FilledButton.icon(
              style: _tint(Bs.greenDark, const Color(0xFFCDEBD5)),
              onPressed: busy ? null : refill,
              icon: const Icon(Icons.shield_outlined),
              label: const Text('Bảo hành (refill)'),
            ),
          ],
        ],
      ),
      ),
    );
  }
}

/// Chi tiết báo giá: các dòng, tổng, mã CK, QR to để gửi lại; nhận tiền / gia hạn / huỷ dùng hàm của tab Đơn hàng.
class QuoteDetailScreen extends StatefulWidget {
  final Map q;
  final String pic;
  final Future<void> Function(Map) onPaid, onExtend, onCancel;
  const QuoteDetailScreen(this.q, this.pic, {required this.onPaid, required this.onExtend, required this.onCancel, super.key});
  @override
  State<QuoteDetailScreen> createState() => _QuoteDetailScreenState();
}

class _QuoteDetailScreenState extends State<QuoteDetailScreen> {
  bool busy = false;

  Future<void> resend(Conversation c) async {
    if (busy) return; // chạm đúp lúc máy giật: chỉ gửi khách một lần
    if (!await ensureBank(context) || !mounted || busy) return;
    setState(() => busy = true);
    try {
      await loadUids(linesOf(widget.q));
      await sendTextTo(c, quoteText(widget.q));
      await sendQuoteTicket(c, widget.q);
      await sendPayCopy(c, widget.q);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã gửi lại báo giá cho khách.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Gửi lỗi: ${friendlyError(e)}')));
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _fix(Map l) async {
    if (await editLine(context, widget.q, l) && mounted) act(widget.onPaid);
  }

  void act(Future<void> Function(Map) f) {
    Navigator.pop(context);
    f(widget.q);
  }

  @override
  Widget build(BuildContext context) {
    final q = widget.q, qr = qrUrl(invoice, q), conv = customerConv(q);
    final lines = linesOf(q); // báo giá cũ 1 dịch vụ của PC không có lines
    return Scaffold(
      appBar: AppBar(title: Text('Báo giá ${q['payCode'] ?? ''}'), bottom: loadingBar(busy)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _who(q, widget.pic),
          for (final l in lines)
            Card(
              child: ListTile(
                leading: platformLogo('${l['displayName']} ${l['serviceName']} ${l['link']}'),
                title: Text('${l['displayName'] ?? l['serviceName']}'),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('SL ${count((l['qty'] ?? 0) as num)} · ${l['link'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis),
                    if (lineOrderId(l).isNotEmpty)
                      Text('Đã tạo đơn #${lineOrderId(l)}', style: const TextStyle(color: Bs.greenDark))
                    else if ('${l['error'] ?? ''}'.isNotEmpty)
                      Text('${l['error']}', style: const TextStyle(color: Bs.red)),
                    if (canFix(q) && lineOrderId(l).isEmpty)
                      TextButton.icon(
                        onPressed: busy ? null : () => _fix(l),
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: const Text('Sửa rồi lên lại'),
                      ),
                  ],
                ),
                trailing: Text(money((l['sell'] ?? 0) as num), style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            ),
          const SizedBox(height: 8),
          _row('Cần trả', money(quoteDue(q))),
          if (((q['paidAmount'] ?? 0) as num) > 0) _row('Đã trả', money(q['paidAmount'] as num)),
          _row(
            'Mã CK',
            '${q['payCode']}',
            trailing: IconButton(icon: const Icon(Icons.copy, size: 20), onPressed: () => _copy(context, '${q['payCode']}')),
          ),
          _row('Hết hạn', quoteExpired(q) ? 'Đã hết hạn' : shortDate(q['expiresAt'])),
          if (qr.isNotEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Image.network(qr, width: 280, height: 280, errorBuilder: (_, _, _) => const Text('Không tải được ảnh QR.')),
              ),
            )
          else
            TextButton(onPressed: () async => await editBank(context) && mounted ? setState(() {}) : null, child: const Text('Chưa có tài khoản ngân hàng để tạo QR · Nhập')),
          FilledButton.icon(
            onPressed: busy || conv == null ? null : () => resend(conv),
            icon: const Icon(Icons.send),
            label: const Text('Gửi lại báo giá + QR cho khách'),
          ),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            onPressed: busy ? null : () => act(widget.onPaid),
            icon: const Icon(Icons.payments_outlined),
            label: const Text('Đã nhận tiền → tạo đơn'),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(onPressed: busy ? null : () => act(widget.onExtend), child: const Text('Gia hạn 24h')),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: busy ? null : () => act(widget.onCancel),
                  style: OutlinedButton.styleFrom(foregroundColor: Bs.red),
                  child: const Text('Huỷ báo giá'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
