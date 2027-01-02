import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'assets.dart';
import 'cloud.dart';
import 'fbuid.dart';
import 'lineedit.dart';
import 'flows.dart' show sampleFlows;
import 'main.dart';
import 'taskbar.dart';
import 'theme.dart';
import 'vipposts.dart' show VipPostsNote, isVipLike, vipLive;
import 'notify.dart' show bankAlert;
import 'inbox.dart' show dayLabel;
import 'orderdetail.dart';
import 'ticket.dart';
import 'topup.dart';

/// Danh sách máy chủ Baostar tải lần gần nhất, giữ trên máy theo API key: mở màn tạo đơn không phải chờ tải cả danh sách.
Map? _svcRaw; // {'key', 'at', 'raw'}
Future<File> _svcFile() async => File('${(await getApplicationSupportDirectory()).path}/baostar_services.json');

Future<List<SmmService>> cachedServices(String key, {Duration maxAge = const Duration(days: 7)}) async {
  try {
    final c = _svcRaw ??= await decodeJson(await (await _svcFile()).readAsString()) as Map;
    return c['key'] == key.hashCode && now() - (c['at'] as num) < maxAge.inMilliseconds ? parseServices(c['raw'], usdRate: usdRate) : [];
  } catch (_) {
    return [];
  }
}

Future<List<SmmService>> freshServices(Baostar b) async {
  final raw = await b.rawServices(), list = parseServices(raw, usdRate: usdRate);
  if (list.isEmpty) throw ApiError('Baostar không trả về dịch vụ nào. Kiểm tra lại API key.');
  final c = _svcRaw = {'key': b.key.hashCode, 'at': now(), 'raw': raw};
  unawaited(_svcFile().then((f) async => f.writeAsString(await encodeJsonOff(c))).then((_) {}, onError: (_) {}));
  return list;
}

/// API key Baostar lưu mã hoá trên máy (tự lấy từ web nếu đã nhập ở PC).
class BaostarStore {
  static Future<Baostar> load() async =>
      Baostar(await storage.read(key: 'baostarKey') ?? '', await storage.read(key: 'baostarUrl') ?? baostarDefaultUrl);
  static Future<void> save(String key, String url) async {
    await storage.write(key: 'baostarKey', value: key);
    await storage.write(key: 'baostarUrl', value: url);
  }
}

/// Gói bán (PC › Dịch vụ › Gói bán) có máy chủ gốc không còn trong danh sách Baostar (đã đóng).
List<Map> closedPackages(List<Map> pkgs, Set<String> ids) => [
  for (final p in pkgs)
    if ('${p['serviceId'] ?? ''}'.isNotEmpty && !ids.contains('${p['serviceId']}')) p,
];

/// Mở app: tối đa 6 giờ/lần kiểm tra máy chủ gốc của gói bán; đóng thì báo Văn đổi máy chủ (bot vẫn bán gói đó).
Future<void> checkPackageServers() async {
  final prefs = await SharedPreferences.getInstance();
  if (now() - (prefs.getInt('pkgCheckAt') ?? 0) < 6 * 3600 * 1000) return;
  final b = await BaostarStore.load();
  if (b.key.isEmpty) return;
  final ids = {for (final s in await b.services(usdRate: usdRate)) s.id};
  await prefs.setInt('pkgCheckAt', now());
  final bad = closedPackages([for (final p in Cloud.part('svc')['packages'] as List? ?? []) p as Map], ids);
  if (bad.isEmpty) return;
  await bankAlert(
    '${bad.length} gói bán có máy chủ đã đóng',
    '${bad.map((p) => '${p['name']} (MC ${p['serviceId']})').join(', ')}. Đổi máy chủ gốc ở PC › Dịch vụ › Gói bán.',
  );
}

/// Giá gốc 1 đơn vị từ giá /1.000 của Baostar: 6620 → "6,62đ", 450 → "0,45đ", 250000 → "250đ".
String unitCost(num per1000) {
  final v = per1000 / 1000;
  if (v >= 100) return money(v);
  final t = v.toStringAsFixed(v < 1 ? 3 : 2).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  return '${t.replaceAll('.', ',')}đ';
}

String money(num v) => '${v.round().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.')}đ';

/// "70k" → 70000, "1,5k" → 1500, "1tr"/"1.2tr"/"2m"/"2 triệu" → triệu, "1tr2" → 1200000, "500 nghìn" → 500000,
/// "1.200.000đ" → 1200000. Chữ khác (không phải đơn vị tiền) → 0 để ô giá báo thiếu, không gửi giá sai cho khách.
int parseMoney(String s) {
  final t = s.toLowerCase().replaceAll(RegExp(r'\s|vn[dđ]|đ'), '');
  final mix = RegExp(r'^(\d+)tr(\d{1,3})$').firstMatch(t); // 1tr2 = 1,2 triệu; 1tr25 = 1,25 triệu
  if (mix != null) return int.parse(mix[1]!) * 1000000 + (int.parse(mix[2]!) * pow(10, 6 - mix[2]!.length)).toInt();
  final m = RegExp(r'^(\d+(?:[.,]\d+)?)(k|n|nghìn|ngàn|tr|triệu|m)$').firstMatch(t);
  if (m == null) return RegExp(r'[^\d.,]').hasMatch(t) ? 0 : int.tryParse(t.replaceAll(RegExp(r'\D'), '')) ?? 0;
  // "1.500k" = 1.500 nghìn (dấu chia nghìn); "1,5k" / "1.2tr" = số thập phân.
  final n = RegExp(r'^\d{1,3}([.,]\d{3})+$').hasMatch(m[1]!) ? m[1]!.replaceAll(RegExp('[.,]'), '') : m[1]!.replaceAll(',', '.');
  return (double.parse(n) * (['tr', 'triệu', 'm'].contains(m[2]) ? 1000000 : 1000)).round();
}

const banks = {
  '970436': 'Vietcombank', '970415': 'VietinBank', '970418': 'BIDV', '970405': 'Agribank', '970422': 'MBBank', '970407': 'Techcombank', //
  '970416': 'ACB', '970432': 'VPBank', '970423': 'TPBank', '970403': 'Sacombank', '970437': 'HDBank', '970441': 'VIB', '970443': 'SHB',
  '970431': 'Eximbank', '970426': 'MSB', '970448': 'OCB', '970440': 'SeABank', '970449': 'LPBank', '963388': 'Timo', '546034': 'CAKE',
};

/// Tài khoản nhận tiền: của máy tính (kho chung) trước, kho chưa có thì bản nhập trên điện thoại.
Map get invoice {
  final v = Cloud.part('svc')['invoice'] as Map? ?? {};
  return _bankOk(v) ? v : {...v, ...Cloud.bank};
}

bool _bankOk(Map v) => '${v['bin'] ?? ''}'.isNotEmpty && '${v['acc'] ?? ''}'.isNotEmpty;
bool get hasBank => _bankOk(invoice);

/// Đang dùng tài khoản cài trên máy tính: sửa ở máy tính, không sửa trên điện thoại.
bool get bankFromPc => _bankOk(Cloud.part('svc')['invoice'] as Map? ?? {});

/// Tài khoản ghi trong kịch bản mẫu "Hướng dẫn chuyển khoản" ("ACB · STK … · TÊN"): chỉ để điền sẵn vào bảng, chưa bấm Lưu thì không dùng.
Map bankInText(String t) {
  final m = RegExp(r'^(.+?) · STK (\w+) · (.+)$', multiLine: true).firstMatch(t);
  final bin = banks.entries.where((e) => e.value == m?[1]).firstOrNull?.key;
  return bin == null ? {} : {'bin': bin, 'acc': m![2], 'holder': m[3]};
}
const noBankMsg = 'Chưa có tài khoản ngân hàng nên ảnh báo giá không có mã QR. Nhập tài khoản rồi gửi lại';

/// Gọi trước khi gửi báo giá: chưa có tài khoản ngân hàng thì hỏi ngay. false = chưa nhập, không gửi gì cho khách.
Future<bool> ensureBank(BuildContext context) async => hasBank || await editBank(context);
Future<bool> editBank(BuildContext context) async =>
    await showModalBottomSheet<bool>(context: context, isScrollControlled: true, builder: (_) => const _BankSheet()) ?? false;

class _BankSheet extends StatefulWidget {
  const _BankSheet();
  @override
  State<_BankSheet> createState() => _BankSheetState();
}

class _BankSheetState extends State<_BankSheet> {
  final Map had = hasBank ? invoice : bankInText('${sampleFlows('')}');
  late String? bin = banks.containsKey(had['bin']) ? '${had['bin']}' : null;
  late final acc = TextEditingController(text: '${had['acc'] ?? ''}'), holder = TextEditingController(text: '${had['holder'] ?? ''}');
  String err = '';
  bool saving = false;

  @override
  void dispose() {
    acc.dispose();
    holder.dispose();
    super.dispose();
  }

  Future<void> save() async {
    final a = acc.text.replaceAll(RegExp(r'\s+'), '');
    if (bin == null) return setState(() => err = 'Chọn ngân hàng.');
    if (!RegExp(r'^[0-9A-Za-z]{4,19}$').hasMatch(a)) return setState(() => err = 'Số tài khoản gồm 4 đến 19 chữ số, không có dấu.');
    setState(() => saving = true);
    try {
      await Cloud.saveBank({'bin': bin, 'acc': a, 'holder': holder.text.trim().toUpperCase()});
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          saving = false;
          err = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Tài khoản nhận tiền', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          const Text('Khách sẽ chuyển tiền vào đây khi quét mã QR. Xem đúng tài khoản rồi bấm Lưu, các báo giá sau không hỏi lại.', style: TextStyle(color: Bs.text2)),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: bin,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Ngân hàng'),
            items: [for (final e in banks.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => setState(() => bin = v),
          ),
          const SizedBox(height: 10),
          TextField(controller: acc, keyboardType: TextInputType.visiblePassword, autocorrect: false, decoration: const InputDecoration(labelText: 'Số tài khoản')),
          const SizedBox(height: 10),
          TextField(controller: holder, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Tên chủ tài khoản (không dấu)')),
          if (err.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(err, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          const SizedBox(height: 14),
          FilledButton(onPressed: saving ? null : save, child: const Text('Lưu tài khoản')),
        ],
      ),
    ),
  );
}

/// Tỉ giá USD trong cài đặt dịch vụ của PC (phần 'svc' trong kho); trống/0 → 27000 như PC.
num get usdRate {
  final r = num.tryParse('${Cloud.part('svc')['usdRate']}') ?? 0;
  return r > 0 ? r : 27000;
}

/// Số dư Baostar quy ra đồng (tài khoản USD nhân tỉ giá PC), để so với tiền gốc đơn.
num balanceVnd(num bal, String cur) => cur.toUpperCase() == 'USD' ? bal * usdRate : bal;

/// Câu cảnh báo khi số dư Baostar không đủ tiền gốc [cost]; đủ / chưa biết số dư → null. Vẫn cho đặt: đơn lỗi chờ chạy lại sau.
String? shortBalanceNote(num? balVnd, num cost) => balVnd == null || cost <= 0 || balVnd >= cost
    ? null
    : 'Số dư Baostar ${money(balVnd)}, đơn cần ~${money(cost)} (thiếu ${money(cost - balVnd)}). '
          'Vẫn đặt được: đơn nào lỗi vì thiếu tiền sẽ nằm ở "Đã thu, chưa tạo đơn", nạp thêm (nút thẻ cạnh số dư) rồi bấm chạy lại.';

/// Tạo đơn Baostar cho một dòng và lưu đơn vào dữ liệu chung với PC. Trả mã đơn Baostar.
Future<String> placeLine(Map quote, Map line) async {
  await Cloud.needOwner();
  final id = await _addLine(quote, line);
  await flushOrders().catchError((_) {});
  return id;
}

/// Như [placeLine] nhưng đơn mới chỉ giữ trên máy: [placeQuote] tự lưu chung ở nền.
Future<String> _addLine(Map quote, Map line) async {
  final owner = Cloud.uid; // trước mọi await: đăng xuất trong lúc chờ Baostar thì đơn vẫn ghi đúng chủ
  final b = await BaostarStore.load();
  final svc = SmmService('${line['serviceId']}', '${line['serviceName']}', '', 0, 0, 0);
  final link = '${line['link']}';
  // Gửi link. Chỉ máy chủ cần UID mới gửi UID, và chỉ UID Văn đã bấm dùng (sai UID là mất tiền).
  final must = needsUid(svc.id, svc.name), had = '${line['uid'] ?? ''}';
  final target = !must ? link : (had.isNotEmpty ? had : ownUid(link));
  if (target.isEmpty) throw ApiError('Máy chủ #${svc.id} cần UID. Bấm tạo đơn lại ở tab Đơn hàng để lấy hoặc dán UID');
  final String id;
  try {
    id = await b.add(svc, target, (line['qty'] as num).toInt(), comments: '${line['comments'] ?? ''}');
  } catch (e) {
    if (uidError(e)) {
      uidCache.remove(link);
      uidPicked.remove(link);
    } // UID vừa bị chê thì đừng điền lại
    if (!must && uidError(e)) await setNeedsUid([svc.id], true).catchError((_) {}); // lần sau hỏi UID trước
    rethrow;
  }
  await keepOrder(orderRecord(providerOrderId: id, provider: Uri.parse(b.url).host, line: line, quote: quote), owner: owner);
  return id;
}

const orderUnsavedKey = 'orderUnsaved:';
const _ownerKey = '_uid'; // chỉ ở bản giữ trên máy, bỏ đi trước khi lưu chung

/// Tài khoản Facebook đã tạo đơn giữ trên máy [raw], '' = bản cũ chưa ghi.
String unsavedOwner(String? raw) => '${(jsonDecode(raw ?? '{}') as Map)[_ownerKey] ?? ''}';
bool _myUnsaved(SharedPreferences p, String k) => k.startsWith(orderUnsavedKey) && ['', Cloud.uid].contains(unsavedOwner(p.getString(k)));

/// Giữ đơn vừa tạo trên Baostar ở máy này; [flushOrders] đưa vào dữ liệu chung ngay sau đó (chạy nền, đơn kế tiếp không phải chờ)
/// hoặc lần sau nếu rớt mạng / app bị tắt. Không ghi được vào máy thì lưu thẳng vào dữ liệu chung.
Future<void> keepOrder(Map rec, {String? owner}) async {
  owner ??= Cloud.uid;
  var kept = false;
  try {
    kept = await (await SharedPreferences.getInstance()).setString('$orderUnsavedKey${rec['id']}', jsonEncode({...rec, if (owner.isNotEmpty) _ownerKey: owner}));
  } catch (_) {}
  if (!kept && owner == Cloud.uid) await Cloud.saveList('orders', upsert: [rec]).catchError((_) {});
}

Future<void> _flushing = Future.value();

/// Lưu lại các đơn lần trước chưa lưu được. Gọi sau khi vừa tải kho (đơn đã có trong kho thì chỉ bỏ bản giữ trên máy).
/// Lần lượt từng lượt: lượt sau thấy đơn lượt trước đã lưu, không gửi lại.
Future<void> flushOrders() => _flushing = _flushing.catchError((_) {}).then((_) => _flushOrders());

/// Còn đơn giữ trên máy chưa vào dữ liệu chung (đăng xuất là mất).
Future<bool> ordersUnsaved() async {
  final p = await SharedPreferences.getInstance();
  return p.getKeys().any((k) => _myUnsaved(p, k));
}

Future<void> _flushOrders() async {
  final p = await SharedPreferences.getInstance();
  await p.reload(); // luồng nhận chuyển khoản ghi ở isolate khác
  final keys = p.getKeys().where((k) => _myUnsaved(p, k)).toList(); // đơn của tài khoản Facebook khác nằm yên chờ đúng chủ
  if (keys.isEmpty) return;
  final have = {for (final o in Cloud.items('orders')) '${o['id']}'};
  final recs = [for (final k in keys) (jsonDecode(p.getString(k) ?? '{}') as Map)..remove(_ownerKey)].where((o) => o['id'] != null && !have.contains('${o['id']}')).toList();
  if (recs.isNotEmpty) await Cloud.saveList('orders', upsert: recs);
  for (final k in keys) {
    await p.remove(k);
  }
}

/// Hỏi Baostar trạng thái [orders], 5 đơn một lượt cho nhanh. Trả các đơn có đổi, số đơn hỏi lỗi và lỗi cuối.
Future<({List<Map> changed, int failed, Object? error})> askStatuses(Baostar b, List<Map> orders) async {
  final changed = <Map>[];
  Object? error;
  var failed = 0;
  for (var i = 0; i < orders.length; i += 5) {
    await Future.wait(
      orders.skip(i).take(5).map((o) async {
        try {
          if (applyStatus(o, await b.statusInfo('${o['providerOrderId']}'))) changed.add(o);
        } catch (e) {
          failed++;
          error = e;
        }
      }),
    );
  }
  return (changed: changed, failed: failed, error: error);
}

/// Mã đơn Baostar ghi trong dòng báo giá (app ghi providerOrderId, PC ghi done); '' = chưa tạo đơn.
String lineOrderId(Map l) => '${(l['done'] as Map?)?['providerOrderId'] ?? l['providerOrderId'] ?? ''}';

/// Dòng báo giá đã tạo đơn trong lần mở app này (mã dòng → mã đơn): lưu chung lỗi hết thì bấm lại vẫn không tạo trùng đơn.
final _placed = <String, String>{};

/// Dòng của báo giá. Báo giá cũ 1 dịch vụ của PC không có lines → 1 dòng 'l1' dựng từ các trường của báo giá, như linesOf của PC.
List<Map> linesOf(Map q) {
  final ls = (q['lines'] as List? ?? const []).whereType<Map>().toList();
  if (ls.isNotEmpty) return ls;
  return [
    {
      'id': 'l1',
      for (final k in ['serviceId', 'serviceName', 'displayName', 'packageId', 'link', 'qty', 'sell', 'cost']) k: q[k],
      'comments': q['comments'] ?? '',
    },
  ];
}

/// Lý do không được tạo đơn cho báo giá (bản mới nhất trên kho), null = được.
String? quoteBlock(Map? fresh, int t) {
  if (fresh == null) return 'Báo giá này đã được tạo đơn hoặc huỷ ở máy khác.';
  if (!['quote', 'paid'].contains(fresh['state'] ?? 'quote')) return 'Báo giá này không còn chờ tạo đơn.';
  if (t - ((fresh['creatingAt'] ?? 0) as num) < 180000) return 'PC đang tạo đơn cho báo giá này. Đợi vài phút rồi tải lại tab Đơn hàng.';
  return null;
}

/// Bản mới nhất của báo giá trước khi sửa: màn mở lâu thì máy tính / máy chủ có thể đã ghi thu tiền, tạo đơn; ghi bản cũ là xoá mất.
/// Báo giá không còn sửa được / đang tạo đơn → ném lỗi nói lý do. Máy chủ khoá thì dùng bản trên máy.
Future<Map> freshQuote(Map q) async {
  try {
    await Cloud.load(Cloud.token!);
  } on ApiError catch (e) {
    if (!e.locked) rethrow;
  }
  final f = Cloud.items('quotes').where((x) => x['id'] == q['id']).firstOrNull, why = quoteBlock(f, now());
  if (why != null) throw ApiError(why);
  return f!;
}

/// Mã đơn Baostar đã có cho dòng (PC ghi l.done; app cũ ghi providerOrderId; hoặc đơn cùng mã thanh toán + dòng), null = chưa có.
/// multi = báo giá có lines từ đầu; báo giá cũ 1 dịch vụ thì mọi đơn cùng mã thanh toán là của nó (như PC).
String? placedId(Map q, Map l, List<Map> orders, {required bool multi}) {
  final had = lineOrderId(l);
  if (had.isNotEmpty) return had;
  final code = '${q['payCode'] ?? ''}';
  if (code.isEmpty) return null;
  final o = orders.where((o) => o['payCode'] == code && (!multi || '${o['quoteLineId']}' == '${l['id']}')).firstOrNull;
  return o == null ? null : '${o['providerOrderId']}';
}

/// Số đơn gửi Baostar cùng lúc khi báo giá có nhiều dòng.
/// shortcut: 4 là ước lượng vì chưa biết giới hạn của Baostar, giảm nếu Baostar báo gửi quá nhanh.
const placeParallel = 4;

/// Tạo đơn còn lỗi một phần: ids = mã đơn đã có (kể cả lần trước).
const uncertainMsg = 'Chưa rõ Baostar đã tạo đơn chưa (mất kết nối lúc tạo). Xem Lịch sử đơn trên Baostar trước khi tạo lại để tránh trừ tiền 2 lần';

/// Khoá tạo đơn còn sót quá 3 phút: lần trước app (hoặc PC) bị tắt giữa chừng, dòng chưa có mã đơn thì chưa rõ Baostar đã tạo chưa.
bool _cutOff(Map q) => ((q['creatingAt'] ?? 0) as num) > 0 && now() - ((q['creatingAt'] ?? 0) as num) >= 180000;

/// Dòng báo giá lần trước mất kết nối khi tạo đơn (có thể Baostar đã tạo) và chưa có mã đơn.
List<Map> uncertainLines(Map quote) => [
  for (final l in linesOf(quote))
    if ((l['uncertain'] != null || _cutOff(quote)) && lineOrderId(l).isEmpty) l,
];

/// Lỗi mạng / đọc phản hồi sau khi gửi lệnh: Baostar có thể đã nhận. Trả lời không báo lỗi mà thiếu mã đơn (vd máy chủ web lỗi 500 giữa chừng)
/// cũng là chưa rõ. ApiError khác = Baostar đã trả lời là không nhận.
bool placeUnsure(Object e) =>
    (e is ApiError && RegExp('không phải JSON|không trả mã đơn').hasMatch(e.message)) || e is http.ClientException || e is SocketException || e is TimeoutException;

class PlaceError implements Exception {
  final List<String> ids;
  final String message;
  PlaceError(this.ids, this.message);
  @override
  String toString() => message;
}

/// Hỏi trước khi tạo đơn lúc máy chủ khoá cho báo giá đã có từ trước: máy này không biết PC đã tạo đơn chưa.
const lockedAsk = 'Máy chủ đang bị khoá nên điện thoại không biết máy tính đã tạo đơn cho báo giá này chưa. Chỉ tạo khi chắc chắn máy tính CHƯA tạo, không thì bị trừ tiền 2 lần';

/// Báo giá đã thu, máy chủ đã nhận giờ hẹn mà CHƯA tới giờ: máy chủ mở lại kịp thì tự lên đơn, trước khi biết điện thoại đã tạo hay huỷ.
/// Tới giờ thì điện thoại tạo được: đơn trễ quá 15 phút máy chủ không tự lên nữa (LATE_MS trong fb-admin.ts).
bool serverWillPlace(Map q) => q['state'] == 'paid' && scheduledLater(q) && !Cloud.isMine('quotes', q['id']);

/// Báo giá đã thu mà chưa lên đủ đơn: sửa được dòng còn thiếu rồi lên lại.
bool canFix(Map q) => q['state'] == 'paid' && !scheduledLater(q) && linesOf(q).any((l) => lineOrderId(l).isEmpty);
const serverWillPlaceMsg = 'Báo giá này đã hẹn giờ trên máy chủ. Máy chủ đang khoá, tới giờ hẹn thì nút Tạo đơn sẽ mở để bấm tay (tránh trừ tiền 2 lần)';

/// Báo giá đang ở bước khoá (chưa lưu xong creatingAt) trong app này.
final _locking = <String>{};

const _leftMsg = 'Đã đăng xuất giữa chừng, chưa tạo đơn này';

/// Bước đầu của [placeQuote]: đối chiếu kho, chuẩn bị các dòng rồi lưu khoá creatingAt. Trả (báo giá, các dòng, có lines từ đầu).
Future<(Map, List<Map>, bool)> _lockQuote(Map quote, {required Map<String, String> uids, required bool isNew, required bool lockedOk}) async {
  final ses = Cloud.session;
  var locked = false;
  if (!isNew) {
    try {
      await Cloud.load(Cloud.token!);
    } on ApiError catch (e) {
      if (!e.locked) rethrow; // rớt mạng: PC / máy chủ vẫn có thể đang tạo đơn này
      locked = true;
    }
    await flushOrders(); // đơn lần trước chưa lưu được phải có trong kho trước khi xét dòng nào đã tạo (không tạo trùng)
  }
  await Cloud.needOwner();
  final fresh = isNew ? quote : Cloud.items('quotes').where((x) => x['id'] == quote['id']).firstOrNull;
  final why = quoteBlock(fresh, now());
  if (why != null) throw ApiError(why);
  final q = fresh!;
  if (locked && serverWillPlace(q)) throw ApiError(serverWillPlaceMsg);
  if (locked && !lockedOk && !Cloud.isMine('quotes', q['id'])) throw ApiError(lockedAsk);
  var multi = (q['lines'] as List?)?.isNotEmpty == true, lines = linesOf(q);
  for (final l in lines) {
    if (_cutOff(q) && lineOrderId(l).isEmpty) l['uncertain'] ??= now();
    if (uids['${l['id']}'] case final u?) l['uid'] = u;
  }
  // Báo giá bot tạo khi gói chưa chọn máy chủ: lấy máy chủ Văn đã gắn cho gói (Bảng giá bán) lúc tạo đơn.
  final pkgs = {for (final p in Cloud.part('svc')['packages'] as List? ?? []) '${(p as Map)['id']}': p};
  for (final l in lines) {
    if ('${l['serviceId'] ?? ''}'.isEmpty) l['serviceId'] = '${pkgs['${l['packageId']}']?['serviceId'] ?? ''}';
  }
  // Gói VIP "tự tách cảm xúc" (Bảng giá bán): máy chủ có cảm xúc → mỗi cảm xúc 1 dòng / 1 đơn, chia tự nhiên như Tạo đơn.
  bool wantsSplit(Map l) {
    final p = pkgs['${l['packageId']}'];
    return p != null && '${p['name']}'.endsWith(' · VIP') && p['kind'] != 'fixed' && p['splitRx'] != false && l['reaction'] == null;
  }

  if (lines.any(wantsSplit)) {
    final b = await BaostarStore.load(), had = await cachedServices(b.key, maxAge: const Duration(days: 1));
    final all = had.isNotEmpty ? had : await b.services(usdRate: usdRate);
    final placed = Cloud.items('orders');
    lines = splitRxLines(
      lines,
      all,
      svcTreeOf(all, Cloud.part('svcweb')),
      want: (l) => wantsSplit(l) && placedId(q, l, placed, multi: multi) == null,
    );
    multi = true;
  }
  final noServer = lines.where((l) => '${l['serviceId']}'.isEmpty).map((l) => l['displayName'] ?? l['serviceName']).toList();
  if (noServer.isNotEmpty) throw ApiError('Gói ${noServer.join(', ')} chưa chọn máy chủ. Vào Cài đặt › Bảng giá bán chọn máy chủ rồi tạo đơn.');
  final before = Map<String, dynamic>.of(q.cast<String, dynamic>());
  q['lines'] = lines;
  if (q['state'] != 'paid') {
    q['state'] = 'paid';
    q['paidAmount'] = q['sell'];
    q['paidAt'] = now();
  }
  if (locked) q['scheduleAt'] = 0; // tạo ngay, máy chủ mở lại không lên theo giờ hẹn nữa
  q['creatingAt'] = now(); // khoá như PC: PC không tạo đơn cùng lúc
  try {
    if (ses != Cloud.session) throw ApiError(_leftMsg);
    await Cloud.saveList('quotes', upsert: [q]);
  } catch (_) {
    // Chưa lưu được khoá, chưa tạo đơn nào: trả báo giá trong bộ nhớ về như cũ, không thì bấm lại bị báo "đang tạo đơn" suốt 3 phút.
    q
      ..clear()
      ..addAll(before);
    rethrow;
  }
  if (!Cloud.items('quotes').any((x) => x['id'] == q['id'])) throw ApiError(quoteBlock(null, 0)!); // bị huỷ đúng lúc lưu
  return (q, lines, multi);
}

/// Khách đã trả tiền: đọc lại báo giá trên kho (PC có thể đã huỷ / đã tạo đơn / đang tạo), tạo đơn cho mọi dòng chưa có,
/// (tối đa [placeParallel] đơn cùng lúc) rồi bỏ báo giá khỏi danh sách chờ. Trả mã đơn của mọi dòng. Dòng lỗi → báo giá ở "Đã thu, chưa tạo đơn" để thử lại.
/// [onProgress] (đã xong, tổng) sau mỗi dòng, để hiện tiến trình khi tạo hàng loạt.
/// [isNew] = báo giá vừa lập, chưa có trong kho: lưu kèm khoá một lần, khỏi tải kho đối chiếu.
Future<List<String>> placeQuote(
  Map quote, {
  Future<String> Function(Map quote, Map line) place = _addLine,
  void Function(int done, int total)? onProgress,
  void Function(List<Map> lines, Set<Map> running)? onLines, // các dòng đang gửi Baostar; dòng xong có providerOrderId / error
  bool retryUncertain = false, // Văn đã xác nhận: dòng "chưa rõ" (mất kết nối lần trước) vẫn tạo lại
  Map<String, String> uids = const {}, // mã dòng → UID (askUids) cho máy chủ cần UID
  bool isNew = false,
  bool lockedOk = false, // Văn đã xác nhận [lockedAsk]
}) async {
  // Từ lúc bấm tới lúc lưu xong khoá creatingAt có thể lâu (mạng chậm, tải danh sách máy chủ): bấm lần nữa không được tạo thêm loạt đơn thứ hai.
  final id = '${quote['id']}';
  if (!_locking.add(id)) throw ApiError('Báo giá này đang được tạo đơn. Chờ xong rồi xem lại tab Đơn hàng.');
  final ses = Cloud.session;
  final Map q;
  final List<Map> lines;
  final bool multi;
  try {
    (q, lines, multi) = await _lockQuote(quote, uids: uids, isNew: isNew, lockedOk: lockedOk);
  } finally {
    _locking.remove(id);
  }
  // Đăng xuất giữa chừng: báo giá này không được ghi vào kho của người đăng nhập sau.
  Future<void> save({List<Map> upsert = const [], List<String> remove = const []}) async {
    if (ses == Cloud.session) await Cloud.saveList('quotes', upsert: upsert, remove: remove).catchError((_) {});
  }

  final errors = <String>[];
  String? orderIdOf(String pid) => Cloud.items('orders').where((o) => '${o['providerOrderId']}' == pid).firstOrNull?['id']?.toString();
  for (final l in lines) {
    if (lineOrderId(l).isEmpty) l['error'] = ''; // lỗi lần trước, không hiện cho dòng đang chờ tới lượt
  }
  Future<void> run(Map l) async {
    if (ses != Cloud.session) return errors.add(l['error'] = _leftMsg);
    final key = '${q['payCode']}|${l['id']}';
    var id = placedId(q, l, Cloud.items('orders'), multi: multi) ?? _placed[key];
    if (id == null && l['uncertain'] != null && !retryUncertain) {
      // Lần trước mất kết nối sau khi gửi lệnh tạo đơn: Baostar có thể đã tạo và trừ tiền. Không tự tạo lại.
      l['error'] = uncertainMsg;
      errors.add(uncertainMsg);
      return;
    }
    if (id == null) {
      // Loạt dài: gia hạn khoá trước khi quá 3 phút, không thì PC / máy chủ tưởng lần tạo này đã đứt.
      if (now() - (q['creatingAt'] as num) > 60000) {
        q['creatingAt'] = now();
        await save(upsert: [q]);
      }
      try {
        id = _placed[key] = await place(q, l);
        unawaited(flushOrders().catchError((_) {})); // lưu đơn ở nền, không bắt dòng sau chờ
      } catch (e) {
        // ApiError = Baostar đã trả lời là không tạo (thiếu số dư…): thử lại an toàn. Lỗi mạng / đọc phản hồi: chưa rõ.
        final sure = !placeUnsure(e);
        if (!sure) {
          l['uncertain'] = now();
          q['scheduleAt'] = 0; // máy chủ bot không tự tạo lại đúng giờ hẹn (QA-601: máy chủ chưa biết cờ "chưa rõ")
        }
        l['error'] = sure ? friendlyError(e) : '${friendlyError(e)} · $uncertainMsg';
        errors.add(l['error']);
        if (!sure) await save(upsert: [q]);
        return;
      }
    }
    l.remove('uncertain');
    // Như PC: l.done = dòng đã có đơn (PC bỏ qua dòng này khi bấm Tạo đơn).
    l['providerOrderId'] = id;
    l['done'] = {...?(l['done'] as Map?), 'providerOrderId': id};
    l['error'] = '';
  }

  // Gửi nhiều đơn cùng lúc; các dòng cùng link vẫn lần lượt (Baostar hay chặn link đang có đơn, và tránh trừ tiền trùng).
  final groups = <String, List<Map>>{};
  for (final l in lines) {
    groups.putIfAbsent(normLink('${l['link'] ?? ''}'), () => []).add(l);
  }
  final queue = groups.values.toList(), running = <Map>{};
  var done = 0;
  onProgress?.call(0, lines.length);
  Future<void> worker() async {
    while (queue.isNotEmpty) {
      for (final l in queue.removeAt(0)) {
        running.add(l);
        onLines?.call(lines, running);
        await run(l);
        running.remove(l);
        onProgress?.call(++done, lines.length);
        onLines?.call(lines, running);
      }
    }
  }

  await Future.wait([for (var i = 0; i < placeParallel; i++) worker()]);
  final ids = [for (final l in lines) if ('${l['error'] ?? ''}'.isEmpty) lineOrderId(l)];
  await flushOrders().catchError((_) {}); // đơn phải vào kho trước khi báo giá được bỏ / mở khoá
  for (final l in lines) {
    if (l['done'] case final Map d) d['orderId'] ??= orderIdOf('${d['providerOrderId']}');
  }
  q['creatingAt'] = 0;
  if (errors.isEmpty) {
    // Đơn đã chạy hết: lỗi bỏ báo giá không được báo là lỗi tạo đơn.
    await save(remove: ['${q['id']}']);
    return ids;
  }
  q['lastError'] = 'Đã tạo ${ids.length}/${lines.length} đơn · ${errors.length} dòng lỗi chờ thử lại';
  await save(upsert: [q]);
  throw PlaceError(
    ids,
    '${ids.isEmpty ? '' : 'Đã tạo đơn ${ids.map((i) => '#$i').join(', ')}. '}Còn ${errors.length} dòng lỗi: ${errors.toSet().join('; ')}. '
    'Báo giá ở "Đã thu, chưa tạo đơn" trong tab Đơn hàng: bấm vào để sửa link, UID, máy chủ rồi lên lại; thiếu tiền thì nạp xong bấm "Chạy lại báo giá lỗi".',
  );
}

/// Chép bản mới nhất của báo giá vào [q]: nơi gọi báo khách đúng link / dịch vụ vừa sửa.
void _copyQuote(Map from, Map q) {
  if (!identical(from, q)) from.forEach((k, v) => q['$k'] = v);
}

/// Sửa một dòng lỗi của báo giá đã thu (link, UID, máy chủ, số lượng) rồi lưu. Giữ nguyên mã báo giá, mã dòng và tiền khách trả;
/// tiền gốc tính lại. Dòng đã có đơn thì không cho sửa. [svc] null = giữ máy chủ cũ.
Future<void> saveLineEdit(Map quote, String lineId, {required String link, String uid = '', SmmService? svc, required int qty, String comments = ''}) async {
  final f = await freshQuote(quote);
  await flushOrders().catchError((_) {});
  final multi = (f['lines'] as List?)?.isNotEmpty == true, lines = linesOf(f), l = lines.where((x) => '${x['id']}' == lineId).firstOrNull;
  if (l == null) throw ApiError('Dòng này không còn trong báo giá. Tải lại tab Đơn hàng.');
  final placed = placedId(f, l, Cloud.items('orders'), multi: multi) ?? _placed['${f['payCode']}|$lineId'];
  if (placed != null) throw ApiError('Dòng này đã có đơn #$placed trên Baostar, không lên lại nữa.');
  final moved = svc != null && svc.id != lineServer(l);
  final next = {
    ...withQty(l, qty),
    'sell': l['sell'],
    if (svc != null) 'cost': svc.cost(qty).round(),
    if (moved) ...{'serviceId': svc.id, 'serviceName': svc.name, 'reaction': l['reaction'] ?? ''}, // gói VIP không tự tách lại theo máy chủ Văn vừa chọn
    'link': link,
    'uid': uid,
    'comments': comments,
    'error': '',
  }..remove('uidShow');
  final ls = [for (final x in lines) identical(x, l) ? next : x], first = ls.first;
  num sum(String k) => ls.fold<num>(0, (t, x) => t + ((x[k] ?? 0) as num));
  final q = {
    ...f,
    'lines': ls,
    for (final k in const ['link', 'serviceId', 'serviceName', 'comments']) k: first[k],
    'qty': sum('qty'),
    'cost': sum('cost'),
  };
  await Cloud.saveList('quotes', upsert: [q]);
  if (uid.isNotEmpty) {
    uidCache[link] = uidPicked[link] = uid;
    if (!needsUid(lineServer(next), '${next['serviceName'] ?? ''}')) await setNeedsUid([lineServer(next)], true);
  }
  _copyQuote(q, quote);
}

/// Tạo đơn cho báo giá và hiện danh sách từng đơn: chờ / đang tạo / đã tạo #mã / lỗi. Xong hết thì tự đóng,
/// có lỗi thì để Văn xem rồi bấm Đóng (lỗi vẫn ném ra cho nơi gọi). Bấm Thu nhỏ: vẫn tạo tiếp, xem ở thanh trên đầu ([onHide]: nơi gọi tự đóng màn của mình).
Future<List<String>> placeWithProgress(
  BuildContext context,
  Map quote, {
  void Function(int done, int total)? onProgress,
  bool isNew = false,
  VoidCallback? onHide,
  Map<String, String> pressed = const {}, // {link: UID} vừa bấm "Dùng UID … rồi lên lại"
  bool lockedYes = false, // đã trả lời [lockedAsk] ở lần lên trước đó
}) async {
  // Dòng "chưa rõ" (QA-501): hỏi Văn trước khi tạo lại, vì Baostar có thể đã tạo và trừ tiền.
  final unsure = uncertainLines(quote);
  var retryUncertain = false;
  if (unsure.isNotEmpty) {
    final names = unsure.map((l) => '${l['displayName'] ?? l['serviceName'] ?? ''}').where((n) => n.isNotEmpty).join(', ');
    retryUncertain =
        await bsDialog<bool>(
          context: context,
          builder: (d) => AlertDialog(
            title: const Text('Có thể đã tạo đơn rồi'),
            content: Text(
              'Lần trước mất kết nối đúng lúc tạo đơn${names.isEmpty ? '' : ' ($names)'}, Baostar có thể đã tạo và trừ tiền.\n\n'
              'Mở Lịch sử đơn trên Baostar kiểm tra link này trước. Chỉ bấm "Vẫn tạo lại" khi chắc chắn chưa có đơn.',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Bỏ qua dòng này')),
              TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Vẫn tạo lại')),
            ],
          ),
        ) ==
        true;
    if (!context.mounted) throw PlaceError(const [], uncertainMsg);
  }
  final lockedOk = serverLocked.value && !isNew;
  if (lockedOk && !lockedYes && !serverWillPlace(quote) && !Cloud.isMine('quotes', quote['id'])) {
    if (!await confirm(context, 'Máy tính chưa tạo đơn này?', '$lockedAsk.') || !context.mounted) throw PlaceError(const [], 'Chưa tạo đơn');
  }
  final uids = await askUids(context, linesOf(quote), pressed: pressed);
  if (uids == null || !context.mounted) throw PlaceError(const [], 'Chưa tạo đơn: máy chủ này cần UID');
  final tick = ValueNotifier(0);
  var lines = linesOf(quote), running = <Map>{};
  Object? err;
  var finished = false;
  Route? route; // bảng đang hiện, null = đã thu nhỏ / đã đóng
  var hidden = false;
  // Trả về: {link: UID} (dùng UID này), {} (hỏi UID), dòng cần sửa (String mã dòng); null = đóng.
  Future<Object?> show(BuildContext at) => showModalBottomSheet<Object>(
    context: at,
    isDismissible: false,
    enableDrag: false,
    builder: (c) {
      route = ModalRoute.of(c);
      return PopScope(
        canPop: false,
        child: ValueListenableBuilder(
          valueListenable: tick,
          builder: (c, _, _) => _PlaceList(
            lines,
            running,
            finished,
            err,
            onClose: () => Navigator.pop(c),
            // Đã thu nhỏ / đã đóng: nơi gọi không còn chờ, sửa ở tab Đơn hàng.
            onUid: hidden ? null : (m) => Navigator.pop(c, m),
            onEdit: hidden ? null : (l) => Navigator.pop(c, '${l['id']}'),
            onHide: () {
              hidden = true;
              Navigator.pop(c);
              if (context.mounted) onHide?.call();
            },
          ),
        ),
      );
    },
  ).whenComplete(() => route = null);
  final task = AppTask('order:${quote['id']}', 'Tạo ${lines.length} đơn · ${quote['customer']?['name'] ?? quote['payCode'] ?? 'Khách'}', lines.length);
  task.onOpen = () {
    final at = navKey.currentContext;
    if (route == null && at != null) show(at);
  };
  final sheet = show(context);
  void bump() {
    tick.value++;
    final now = running.firstOrNull;
    task.update(
      ok: lines.where((l) => lineOrderId(l).isNotEmpty).length,
      fail: lines.where((l) => lineOrderId(l).isEmpty && !running.contains(l) && '${l['error'] ?? ''}'.isNotEmpty).length,
      total: lines.length,
      note: now == null ? null : 'Đang tạo: ${now['displayName']} · ${_shortLink('${now['link']}')}',
    );
  }

  try {
    final ids = await placeQuote(
      quote,
      retryUncertain: retryUncertain,
      uids: uids,
      isNew: isNew,
      lockedOk: lockedOk,
      onProgress: onProgress,
      onLines: (ls, now) {
        lines = ls;
        running = now;
        bump();
      },
    );
    finished = true;
    bump();
    task
      ..onOpen = null
      ..end('Đã tạo đơn ${ids.map((i) => '#$i').join(', ')}');
    await Future.delayed(const Duration(milliseconds: 600));
    // Có thể đã mở màn khác đè lên bảng: bỏ đúng bảng này, không đóng nhầm màn đang xem.
    if (route case final r?) r.isCurrent ? r.navigator?.pop() : r.navigator?.removeRoute(r);
    if (!hidden && lines.length == 1) task.close(); // 1 đơn, vừa xem xong trên bảng: không để lại thanh
    return ids;
  } catch (e) {
    finished = true;
    err = e;
    bump();
    task.end(friendlyError(e));
    if (hidden) rethrow;
    final act = await sheet; // để Văn xem dòng nào lỗi
    hidden = true;
    if (act == null || !context.mounted) rethrow;
    // Chạy lại các dòng chưa có đơn, theo báo giá mới nhất trên kho (cùng mã báo giá).
    if (Cloud.items('quotes').where((q) => q['id'] == quote['id']).firstOrNull case final f?) _copyQuote(f, quote);
    if (act is String) {
      final l = linesOf(quote).where((l) => '${l['id']}' == act).firstOrNull;
      if (l == null || !await editLine(context, quote, l) || !context.mounted) rethrow;
    }
    return placeWithProgress(
      context,
      quote,
      onProgress: onProgress,
      onHide: onHide,
      pressed: act is Map ? act.cast<String, String>() : const {},
      lockedYes: lockedOk,
    );
  }
}

/// Bảng tạo đơn: vòng tiến trình đếm số đơn, dòng đang tạo sáng xanh và tự cuộn tới, dòng xong chuyển xanh lá với dấu ✓ nảy ra,
/// máy rung nhẹ mỗi đơn xong; xong cả loạt thì vòng thành dấu ✓ (lỗi: dấu ! đỏ).
class _PlaceList extends StatefulWidget {
  final List<Map> lines;
  final Set<Map> running;
  final bool finished;
  final Object? err;
  final VoidCallback onClose, onHide;
  final void Function(Map<String, String> pressed)? onUid;
  final void Function(Map line)? onEdit;
  const _PlaceList(this.lines, this.running, this.finished, this.err, {required this.onClose, required this.onHide, this.onUid, this.onEdit});

  @override
  State<_PlaceList> createState() => _PlaceListState();
}

class _PlaceListState extends State<_PlaceList> {
  final rowKeys = <int, GlobalKey>{};
  int _lastOk = 0, _lastAt = -1;
  bool _lastFinished = false;

  int get ok => widget.lines.where((l) => '${l['providerOrderId'] ?? ''}'.isNotEmpty).length;

  @override
  void didUpdateWidget(_PlaceList old) {
    super.didUpdateWidget(old);
    final n = ok;
    if (widget.finished && !_lastFinished) {
      widget.err == null ? HapticFeedback.mediumImpact() : HapticFeedback.heavyImpact();
    } else if (n > _lastOk) {
      HapticFeedback.selectionClick();
    }
    _lastOk = n;
    _lastFinished = widget.finished;
    // Nhiều đơn: tự cuộn tới dòng đầu tiên đang tạo.
    final at = widget.lines.indexWhere(widget.running.contains);
    if (at != _lastAt && at >= 0) {
      _lastAt = at;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final c = rowKeys[at]?.currentContext;
        if (c != null && c.mounted) Scrollable.ensureVisible(c, duration: Motion.normal, curve: Motion.curve, alignment: .5);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final lines = widget.lines, finished = widget.finished, err = widget.err, n = ok;
    final title = finished
        ? (err == null ? 'Đã tạo $n/${lines.length} đơn' : 'Tạo xong $n/${lines.length} đơn, có lỗi')
        : 'Đang tạo ${lines.length} đơn, xong $n…';
    return SafeArea(
      child: AnimatedSize(
        duration: Motion.normal,
        curve: Motion.curve,
        alignment: Alignment.topCenter,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Row(
                children: [
                  ProgressRing(done: n, total: lines.length, finished: finished, failed: finished && err != null, size: 56),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AnimatedSwitcher(
                          duration: Motion.fast,
                          layoutBuilder: (cur, prev) => Stack(alignment: Alignment.centerLeft, children: [...prev, ?cur]),
                          child: Text(
                            title,
                            key: ValueKey(title),
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: finished ? (err == null ? Bs.greenDark : Bs.red) : Bs.text,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        SmoothProgress(
                          value: lines.isEmpty ? null : (finished ? 1 : (n + widget.running.length * .4) / lines.length),
                          color: finished ? (err == null ? Bs.green : Bs.red) : Bs.blue,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                children: [for (var i = 0; i < lines.length; i++) FadeSlideIn(index: i, child: _row(lines[i], i))],
              ),
            ),
            if (!finished) TextButton.icon(onPressed: widget.onHide, icon: const Icon(Icons.close_fullscreen, size: 18), label: const Text('Thu nhỏ (vẫn tạo tiếp)')),
            if (finished && err != null)
              FadeSlideIn(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text('$err', style: const TextStyle(color: Bs.red, fontSize: 12)),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: _failButtons(lines),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Nút khi có dòng lỗi: dùng UID có sẵn trong link (một chạm), sửa dòng lỗi, đóng.
  Widget _failButtons(List<Map> lines) {
    final bad = [for (final l in lines) if (lineOrderId(l).isEmpty) l], need = uidLines(lines);
    final links = {for (final l in need) '${l['link'] ?? ''}'}, one = links.length == 1 ? sureUid(links.first) : '';
    final use = one.isNotEmpty && need.every((l) => '${l['uid'] ?? ''}' != one); // UID này vừa bị chê thì để Văn nhập số khác
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.onUid case final f? when need.isNotEmpty)
          FilledButton(
            onPressed: () => f(use ? {links.first: one} : const {}),
            child: Text(use ? 'Dùng UID $one rồi lên lại' : 'Lấy UID rồi tạo lại'),
          ),
        if (widget.onEdit case final f? when bad.isNotEmpty)
          FilledButton.tonalIcon(
            onPressed: () => f(bad.first),
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: Text(bad.length > 1 ? 'Sửa dòng lỗi đầu tiên rồi lên lại' : 'Sửa link, UID, máy chủ rồi lên lại'),
          ),
        TextButton(onPressed: widget.onClose, child: const Text('Đóng')),
      ],
    );
  }

  Widget _row(Map l, int i) {
    final id = '${l['providerOrderId'] ?? ''}', e = '${l['error'] ?? ''}';
    final running = widget.running.contains(l) && !widget.finished;
    final done = id.isNotEmpty, bad = !done && !running && e.isNotEmpty;
    return AnimatedContainer(
      key: rowKeys.putIfAbsent(i, GlobalKey.new),
      duration: Motion.normal,
      curve: Motion.curve,
      margin: const EdgeInsets.symmetric(vertical: 2),
      decoration: BoxDecoration(
        color: running && !done
            ? Bs.blueSoft
            : done
            ? Bs.greenSoft.withValues(alpha: .6)
            : bad
            ? Bs.redSoft
            : Colors.transparent,
        borderRadius: Bs.radius,
        border: Border.all(color: running ? Bs.blue.withValues(alpha: .35) : Colors.transparent),
      ),
      child: AnimatedOpacity(
        duration: Motion.normal,
        opacity: !done && !bad && !running && !widget.finished ? .55 : 1, // dòng chờ mờ đi
        child: Material(
          type: MaterialType.transparency,
          child: ListTile(
            dense: true,
            onTap: widget.finished && bad && widget.onEdit != null ? () => widget.onEdit!(l) : null, // chạm dòng lỗi để sửa
            leading: platformLogo('${l['displayName']} ${l['serviceName']} ${l['link']}', size: 24),
            title: Text('${l['displayName']} · SL ${count((l['qty'] ?? 0) as num)}', maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(_shortLink('${l['link']}'), maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: StatusSwap(
              child: done
                  ? Row(
                      key: const ValueKey('ok'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.check_circle_rounded, color: Bs.green, size: 18),
                        const SizedBox(width: 4),
                        Text(
                          '#$id',
                          style: const TextStyle(color: Bs.greenDark, fontWeight: FontWeight.w600),
                        ),
                      ],
                    )
                  : bad
                  ? const Row(
                      key: ValueKey('bad'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.error_rounded, color: Bs.red, size: 18),
                        SizedBox(width: 4),
                        Text(
                          'Lỗi',
                          style: TextStyle(color: Bs.red, fontWeight: FontWeight.w600),
                        ),
                      ],
                    )
                  : running
                  ? const SizedBox(
                      key: ValueKey('run'),
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2.2, strokeCap: StrokeCap.round),
                    )
                  : const Text(
                      'Chờ',
                      key: ValueKey('wait'),
                      style: TextStyle(color: Bs.text3),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

// Trạng thái Baostar → trạng thái đơn chung, giống mapStatus của PC (js/services.js).
final _final = RegExp(r'^(completed|partial|canceled|cancelled|refunded)$', caseSensitive: false);
String mapStatus(String s) => RegExp(r'^(completed|partial)$', caseSensitive: false).hasMatch(s)
    ? 'done'
    : RegExp(r'^(canceled|cancelled|refunded)$', caseSensitive: false).hasMatch(s)
    ? 'cancelled'
    : RegExp('progress|processing', caseSensitive: false).hasMatch(s)
    ? 'shipping'
    : 'new';
Map setSvcStatus(Map o, String st) {
  o['svcStatus'] = st;
  o['status'] = mapStatus(st);
  if (_final.hasMatch(st) && o['status'] == 'done' && (o['completedAt'] ?? 0) == 0) o['completedAt'] = DateTime.now().millisecondsSinceEpoch;
  return o;
}

/// Ghi kết quả action=status vào đơn như PC (start_count, remains). Trả true nếu có gì đổi.
bool applyStatus(Map o, Map st) {
  String sig() => '${o['svcStatus']}|${o['startCount']}|${o['remains']}';
  final before = sig();
  if (st['start_count'] != null) o['startCount'] = st['start_count'];
  if (st['remains'] != null) o['remains'] = st['remains'];
  setSvcStatus(o, '${st['status'] ?? o['svcStatus'] ?? ''}');
  return before != sig();
}

int orderQty(Map o) => (num.tryParse('${(o['items'] as List?)?.firstOrNull?['qty'] ?? o['qty'] ?? 0}') ?? 0).toInt();

/// Bộ lọc tab Đơn hàng. 'quote' = báo giá chờ trả; còn lại theo trạng thái chung của đơn (như PC).
const orderFilters = {'all': 'Tất cả', 'quote': 'Chờ trả', 'run': 'Đang chạy', 'done': 'Xong', 'cancel': 'Huỷ'};
const filterColors = {'all': Bs.blue, 'quote': Bs.amber, 'run': Bs.cyan, 'done': Bs.green, 'cancel': Bs.red};
bool inFilter(Map o, String f, {required bool quote}) => switch (f) {
  'quote' => quote,
  'run' => !quote && ['new', 'shipping'].contains(o['status'] ?? 'new'),
  'done' => !quote && o['status'] == 'done',
  'cancel' => !quote && o['status'] == 'cancelled',
  _ => true,
};

const _vi = {'a': 'àáạảãâầấậẩẫăằắặẳẵ', 'e': 'èéẹẻẽêềếệểễ', 'i': 'ìíịỉĩ', 'o': 'òóọỏõôồốộổỗơờớợởỡ', 'u': 'ùúụủũưừứựửữ', 'y': 'ỳýỵỷỹ', 'd': 'đ'};

/// Chữ thường, bỏ dấu tiếng Việt ("Lân" → "lan") để tìm không cần gõ dấu.
String foldVi(String s) => _fold(s);

// Chạy cho từng khách / đơn mỗi lần gõ tìm: đổi mọi chữ có dấu trong một lượt và nhớ kết quả.
final _fold = memoized((s) => s.toLowerCase().replaceAllMapped(_viRe, (m) => _viBase[m[0]] ?? ''));
final _viBase = {
  for (final e in _vi.entries)
    for (final c in e.value.split('')) c: e.key,
};
final _viRe = RegExp('[\u0300-\u036f${_vi.values.join()}]');

/// Tìm theo tên khách / mã chuyển khoản / mã đơn / link (bỏ dấu #, không cần gõ dấu), mọi từ phải khớp.
bool orderMatches(Map o, String q) {
  if (q.trim().isEmpty) return true; // không tìm gì: khỏi dựng chữ để so cho cả nghìn đơn
  final links = {'${o['link'] ?? ''}', for (final l in (o['lines'] as List? ?? const []).whereType<Map>()) '${l['link'] ?? ''}'};
  final hay = foldVi(
    '${o['customer']?['name'] ?? ''} ${o['payCode'] ?? ''} ${o['providerOrderId'] ?? ''} ${links.join(' ')} ${links.map(normLink).join(' ')}',
  );
  // Dán nguyên link (m./www., mã chia sẻ khác) vẫn khớp: so cả dạng link đã chuẩn hoá.
  bool has(String w) => hay.contains(w) || (w.contains('/') && hay.contains(normLink(w)));
  return foldVi(q).replaceAll('#', ' ').split(RegExp(r'\s+')).where((w) => w.isNotEmpty).every(has);
}

final _platPrefix = RegExp(
  r'^\s*(facebook|fb|instagram|ig|tiktok|tik tok|youtube|yt|shopee|threads|telegram|twitter|google)\b\s*[-|:·]?\s*',
  caseSensitive: false,
);
final _rawName = RegExp(r'\||\bS\d+\b|\bKBH\b|\bBH\b|tài nguyên|server|\bsv\s?\d|#\d|\bmc\s?\d', caseSensitive: false);

/// Đoán tên dịch vụ cho khách từ tên máy chủ: loại (like, follow, view…) + nền tảng. Không lộ tên máy chủ.
/// Loại dịch vụ trong một đoạn chữ (tên máy chủ hoặc tin khách), null = không nhận ra.
String? kindOf(String text) => _kind(text);
final _kind = memoized<String?>((text) {
  final l = text.toLowerCase();
  bool has(String re) => RegExp(re).hasMatch(l);
  return has(r'comment|bình luận|\bcmt\b')
      ? 'Bình luận'
      : has(r'share|chia sẻ')
      ? 'Chia sẻ'
      : has(r'member|thành viên|mem nhóm')
      ? 'Thành viên nhóm'
      : has(r'follow|theo dõi|\bsub|đăng ký|\bfl\b')
      ? 'Theo dõi'
      : has(r'like page|thích trang|like fanpage')
      ? 'Like trang'
      : has(r'mắt|livestream|\blive\b')
      ? 'Mắt xem live'
      : has(r'view|lượt xem')
      ? 'Lượt xem'
      : has(r'like|cảm xúc|\btim\b|love|reaction')
      ? 'Like bài viết'
      : null;
});

/// Đoán tên dịch vụ cho khách từ tên máy chủ: loại (like, follow, view…) + nền tảng. Không lộ tên máy chủ.
String guessService(String text) {
  final p = platformOf(text)?.$1 ?? '';
  var kind = kindOf(text) ?? 'Tương tác';
  if (kind == 'Theo dõi' && p == 'YouTube') kind = 'Đăng ký kênh';
  return p.isEmpty ? kind : '$kind $p';
}

/// Khách nhắn muốn gì: loại dịch vụ + số lượng ("1k like", "follow 500", "2000 view"). texts: tin khách, mới nhất trước.
/// Tin dạng bảng giá (shop gửi khách): từ 3 dòng có giá tiền trở lên. Không dùng để đoán khách cần gì.
bool looksLikePriceList(String t) =>
    t.split('\n').where((l) => RegExp(r'\d\s*(k|đ|vnđ|vnd|nghìn|ngàn)(?![a-zà-ỹ])', caseSensitive: false).hasMatch(l)).length >= 3;

(String?, int?) parseAsk(List<String> texts) {
  const word = r'(like|lai|tim|cảm xúc|follow|fl|theo dõi|sub|đăng ký|view|lượt xem|mắt|cmt|comment|bình luận|share|chia sẻ|thành viên|mem)';
  // Số có nhiều nhóm nghìn ("2.500.000") đọc trọn; không bắt đầu giữa một số (trước đây "2.500.000 view" ra 500.000).
  const n = r'(?<![\d.,])((?:\d{1,3}(?:[.,]\d{3})+|\d+(?:[.,]\d+)?)\s*(?:k|n|nghìn|ngàn|tr)?)';
  final a = RegExp('$n\\s*$word', caseSensitive: false), b = RegExp('$word\\s*$n(?![\\w/])', caseSensitive: false);
  String? kind;
  int? qty;
  for (final raw in texts) {
    if (looksLikePriceList(raw)) continue;
    final t = raw.replaceAll(RegExp(r'\S*https?://\S+|\S+\.(com|net|vn|me|be)/\S*'), ' '); // số trong link không phải số lượng
    final m = a.firstMatch(t), m2 = m == null ? b.firstMatch(t) : null;
    if (qty == null && (m ?? m2) != null) {
      final v = parseMoney((m != null ? m[1] : m2![2])!.replaceAll(RegExp(r'\s*(nghìn|ngàn|n)$'), 'k'));
      if (v > 0) {
        qty = v;
        kind ??= kindOf((m != null ? m[2] : m2![1])!);
      }
    }
    kind ??= kindOf(t);
    if (kind != null && qty != null) break;
  }
  return (kind, qty);
}

/// Chưa có máy chủ dùng lần trước: chọn máy chủ gốc hợp loại + nền tảng, nhận được số lượng khách cần;
/// ưu tiên máy chủ shop đã đặt giá bán ở PC, rồi rẻ nhất. Không có loại → null.
SmmService? suggestServer(List<SmmService> all, SvcTree tree, {String? kind, String? platform, int? qty, Map prices = const {}}) {
  if (kind == null) return null;
  final ids = {for (final s in all) s.id};
  final ok = all.where((s) {
    final t = '${s.category} ${s.name}';
    return !ids.contains(tree[s.id]?.$1 ?? '') && // máy chủ gốc (cảm xúc chọn sau)
        kindOf(t) == kind &&
        (platform == null || platformOf(t)?.$1 == platform) &&
        s.rate > 0 &&
        (qty == null || (qty >= s.min && qty <= s.max));
  }).toList();
  ok.sort((a, b) {
    final pa = prices.containsKey(a.id) ? 0 : 1, pb = prices.containsKey(b.id) ? 0 : 1;
    return pa != pb ? pa - pb : a.rate.compareTo(b.rate);
  });
  return ok.firstOrNull;
}

/// Máy chủ dùng gần nhất cho cùng loại + nền tảng: đơn / báo giá của chính khách này trước, rồi của mọi khách.
/// rows: {serviceId, serviceName, displayName, link, at, psid, customerKey} (đơn + dòng báo giá).
String? lastServerFor(List<Map> rows, {String? kind, String? platform, String psid = '', String key = ''}) {
  bool ok(Map r) {
    final t = '${r['displayName'] ?? ''} ${r['serviceName'] ?? ''}';
    return '${r['serviceId'] ?? ''}'.isNotEmpty &&
        (kind == null || kindOf(t) == kind) &&
        (platform == null || platformOf('$t ${r['link'] ?? ''}')?.$1 == platform);
  }

  final hits = rows.where(ok).toList()..sort((a, b) => ((b['at'] ?? 0) as num).compareTo((a['at'] ?? 0) as num));
  bool mine(Map r) => (psid.isNotEmpty && '${r['psid'] ?? ''}' == psid) || (key.isNotEmpty && '${r['customerKey'] ?? ''}' == key);
  // Khách không nói loại dịch vụ: chỉ lấy máy chủ chính khách này dùng lần trước, không lấy đơn của khách khác.
  final r = hits.where(mine).firstOrNull ?? (kind != null ? hits.firstOrNull : null);
  return r == null ? null : '${r['serviceId']}';
}

/// Ô số lượng / tiền: bàn phím quay số 3×4 có thêm * # +, chỉ nhận chữ số (và dấu chấm phẩy ngăn nghìn).
/// Dán "20k", "1tr2", "20 nghìn" thì đổi luôn ra số (20000), không bỏ chữ thành 20đ.
final qtyInput = [
  TextInputFormatter.withFunction((old, v) {
    final n = RegExp(r'\p{L}', unicode: true).hasMatch(v.text) ? parseMoney(v.text) : 0;
    return n > 0
        ? TextEditingValue(text: '$n', selection: TextSelection.collapsed(offset: '$n'.length))
        : FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')).formatEditUpdate(old, v);
  }),
];

/// Link trang cá nhân / kênh (không phải bài viết) → khách cần theo dõi, không phải like. null = không rõ (bài viết, Facebook…).
String? linkKind(String link) {
  final u = tryLink(link.trim());
  if (u == null || u.host.isEmpty) return null;
  final h = u.host.toLowerCase().replaceFirst(RegExp(r'^(www|m|vt|vm)\.'), '');
  final seg = u.pathSegments.where((x) => x.isNotEmpty).toList();
  if (seg.isEmpty) return null;
  if (h.endsWith('instagram.com')) {
    const post = {'p', 'reel', 'reels', 'tv', 'stories', 'explore', 'share', 's'};
    return seg.length == 1 && !post.contains(seg[0].toLowerCase()) ? 'Theo dõi' : null;
  }
  if (h.endsWith('tiktok.com') || h.endsWith('threads.net') || h.endsWith('threads.com')) {
    return seg.length == 1 && seg[0].startsWith('@') ? 'Theo dõi' : null;
  }
  if (h.endsWith('youtube.com')) {
    return seg[0].startsWith('@') && (seg.length == 1 || const {'videos', 'featured', 'shorts', 'streams'}.contains(seg[1])) ||
            const {'channel', 'c', 'user'}.contains(seg[0])
        ? 'Theo dõi'
        : null;
  }
  return null;
}

/// Lần mua gần nhất của chính khách này với máy chủ [root] (cảm xúc gộp về máy chủ gốc): (số lượng, giá bán) của
/// cả lượt (cùng mã thanh toán + link, cộng các cảm xúc). rows: dòng đơn / báo giá có qty, sell, grp (mã thanh toán),
/// lineId (mã dòng báo giá, để đơn và báo giá cùng dòng không bị cộng 2 lần). Không có → null.
(int, int)? lastBuy(List<Map> rows, String root, SvcTree tree, {String psid = '', String key = ''}) {
  String rootOf(String id) => (tree[id]?.$1 ?? '').isNotEmpty ? tree[id]!.$1 : id;
  bool mine(Map r) => (psid.isNotEmpty && '${r['psid'] ?? ''}' == psid) || (key.isNotEmpty && '${r['customerKey'] ?? ''}' == key);
  final hits = rows.where((r) => mine(r) && rootOf('${r['serviceId'] ?? ''}') == root).toList()
    ..sort((a, b) => ((b['at'] ?? 0) as num).compareTo((a['at'] ?? 0) as num));
  if (hits.isEmpty) return null;
  final top = hits.first, g = '${top['grp'] ?? ''}';
  final same = g.isEmpty ? [top] : hits.where((r) => '${r['grp'] ?? ''}' == g && '${r['link'] ?? ''}' == '${top['link'] ?? ''}');
  final seen = <String>{};
  num qty = 0, sell = 0;
  for (final r in same) {
    final id = '${r['lineId'] ?? ''}';
    if (id.isNotEmpty && !seen.add(id)) continue;
    qty += num.tryParse('${r['qty'] ?? 0}') ?? 0;
    sell += num.tryParse('${r['sell'] ?? 0}') ?? 0;
  }
  return qty > 0 && sell > 0 ? (qty.round(), sell.round()) : null;
}

/// Tên dịch vụ cho khách khi tạo đơn: nhóm dịch vụ (bỏ tên nền tảng đứng đầu) nếu gọn, không thì đoán từ tên máy chủ.
String friendlyName(SmmService s) {
  final cat = s.category.replaceFirst(_platPrefix, '').trim();
  if (cat.length >= 4 && !_rawName.hasMatch(cat)) return cat[0].toUpperCase() + cat.substring(1);
  return guessService('${s.category} ${s.name}');
}

/// Tên hiển thị cho khách của dòng / đơn: đuôi "(love)" thành icon; tên là tên máy chủ (đơn cũ) thì đổi sang tên đoán.
String custLabel(Map o) {
  final raw = '${o['serviceName'] ?? ''}', d = '${o['displayName'] ?? ''}'.trim();
  final tail = RegExp(r'\s*\(\s*([^()]+?)\s*\)\s*$');
  final m = tail.firstMatch(d) ?? tail.firstMatch(raw), emo = m == null ? null : rxEmoji[m[1]!.toLowerCase()];
  var base = d.replaceFirst(tail, '').replaceFirst(_platPrefix, '').trim();
  if (base.isEmpty || d == raw || _rawName.hasMatch(base)) base = guessService('$d $raw');
  return emo == null ? base : '$base $emo';
}

/// VIP like / bình luận (gói theo tháng), cùng luật isVipOrder của PC: mỗi bài MỚI được tăng đủ số, không có lúc "chạy xong".
bool isVipOrder(Map o) =>
    ((o['vipEnd'] ?? 0) as num) > 0 ||
    ((o['termMonths'] ?? 0) as num) > 0 ||
    RegExp(r'vip\s*(like|comment|cmt|bình luận)|theo tháng', caseSensitive: false).hasMatch('${o['displayName'] ?? ''} ${o['serviceName'] ?? ''}');

/// Mọi dịch vụ của báo giá / đơn đều là gói VIP. Nhiều dòng thì xét từng dòng: PC ghi termMonths lớn nhất lên cả báo giá.
bool allVip(Map q) {
  final ls = linesOf(q);
  return ls.length > 1 ? ls.every(isVipOrder) : isVipOrder({...ls.first, 'vipEnd': q['vipEnd'], 'termMonths': q['termMonths'] ?? ls.first['termMonths']});
}

/// "100 like / bài mới"
String vipQty(Map o) =>
    '${count(orderQty(o))} ${RegExp('comment|cmt|bình luận', caseSensitive: false).hasMatch('${o['displayName'] ?? ''} ${o['serviceName'] ?? ''}') ? 'bình luận' : 'like'} / bài mới';

/// Số tháng của gói: đã lưu, không thì đọc từ tên ("2 tháng"; "theo tháng" = 1 tháng, như termOf của PC). 0 = không rõ.
int vipMonths(Map o) {
  final saved = ((o['termMonths'] ?? 0) as num).toInt(), t = '${o['serviceName'] ?? ''} ${o['displayName'] ?? ''}'.toLowerCase();
  if (saved > 0) return saved;
  return int.tryParse(RegExp(r'(\d+)\s*tháng').firstMatch(t)?[1] ?? '') ?? (t.contains('theo tháng') ? 1 : 0);
}

/// Giới hạn ghi trong tên máy chủ ("… | 5 bài / ngày | VN( 1 tháng )"): "tối đa 5 bài / ngày · 1 tháng". '' = không rõ.
String vipLimit(Map o, {bool months = true}) {
  final day = RegExp(r'(\d+)\s*bài\s*/\s*ngày', caseSensitive: false).firstMatch('${o['serviceName'] ?? ''} ${o['displayName'] ?? ''}')?[1];
  // Tin gửi khách: chỉ ghi số tháng khi tên máy chủ nói rõ, không đoán từ chữ "theo tháng".
  final m = RegExp(r'\d+\s*tháng', caseSensitive: false).hasMatch('${o['serviceName'] ?? ''} ${o['displayName'] ?? ''}') || ((o['termMonths'] ?? 0) as num) > 0 ? vipMonths(o) : 0;
  return [if (day != null) 'tối đa $day bài / ngày', if (months && m > 0) '$m tháng'].join(' · ');
}

/// "100 like / bài mới · tối đa 5 bài / ngày · 1 tháng"
String vipFull(Map o, {bool months = true}) => [vipQty(o), vipLimit(o, months: months)].where((s) => s.isNotEmpty).join(' · ');

/// Lúc gói hết hạn (ms), 0 = không rõ. 31/1 + 1 tháng = 28/2, không tràn sang tháng 3.
int vipEndOf(Map o) {
  final end = ((o['vipEnd'] ?? 0) as num).toInt(), m = vipMonths(o), at = ((o['at'] ?? 0) as num).toInt();
  if (end > 0 || m == 0 || at == 0) return end;
  final d = DateTime.fromMillisecondsSinceEpoch(at), last = DateTime(d.year, d.month + m + 1, 0).day;
  return DateTime(d.year, d.month + m, min(d.day, last), d.hour, d.minute).millisecondsSinceEpoch;
}

bool vipExpired(Map o) => vipEndOf(o) > 0 && vipEndOf(o) < now();

/// Trạng thái gói VIP như PC. null = không phải gói VIP, hoặc gói đã huỷ (ghi như đơn thường).
/// Baostar báo "Completed" khi còn hạn thì gói vẫn đang tính cho bài mới.
String? vipStatus(Map o) => !isVipOrder(o) || o['status'] == 'cancelled'
    ? null
    : vipExpired(o)
    ? 'Hết hạn'
    : const ['shipping', 'done'].contains(o['status'])
    ? 'Đang chạy gói'
    : RegExp(r'^(pending|new)?$', caseSensitive: false).hasMatch('${o['svcStatus'] ?? ''}')
    ? 'Chờ kích hoạt'
    : statusVi('${o['svcStatus']}'); // chữ lạ của Baostar: hiện nguyên, không đoán

/// Trạng thái đơn theo chữ Baostar, gói VIP thì theo gói.
String orderStatusVi(Map o) => vipStatus(o) ?? statusVi('${o['svcStatus'] ?? o['status'] ?? ''}');
const vipHow = 'cứ đăng bài bình thường, bài mới sẽ tự lên ạ ❤️';

/// Đơn Baostar chỉ chạy được một phần rồi dừng (status chung vẫn là 'done').
bool isPartial(Map o) => '${o['svcStatus'] ?? ''}'.toLowerCase() == 'partial';

/// Tin báo khách trạng thái một đơn. [vipPosts] = kết quả từng bài của gói VIP like (vipReport).
String orderStatusMsg(Map o, {String vipPosts = ''}) {
  final id = o['providerOrderId'] != null ? ' #${o['providerOrderId']}' : '';
  final what = 'Dạ đơn$id (${custLabel(o)}) của mình';
  final uid = uidRows([o]).map((r) => '\n$r').join();
  final qty = orderQty(o), rem = num.tryParse('${o['remains'] ?? ''}');
  if (o['status'] == 'done' && isPartial(o)) {
    final p = orderProgress(o);
    return '$what chỉ chạy được một phần ạ ⚠️${p == null ? '' : ' Đã lên ${count(p.$1)}/${count(p.$2)}.'} Shop sẽ chạy bù hoặc hoàn phần còn thiếu, bạn chờ shop chút nhé.';
  }
  if (vipStatus(o) != null) {
    if (vipExpired(o)) return 'Dạ gói$id (${custLabel(o)}) của mình đã hết hạn ạ ⏰ Mình muốn gia hạn cứ nhắn shop nhé ❤️';
    final run = vipStatus(o) == 'Đang chạy gói', end = vipEndOf(o);
    final until = !run || end == 0 ? '' : '\n• Hạn gói: đến ${shortDate(end).split(' ').first} (còn ${((end - now()) / 86400000).ceil()} ngày)';
    return 'Dạ gói$id (${custLabel(o)}) của mình ${run ? 'đang chạy ạ 🚀' : 'đang chờ kích hoạt ạ ⏳'}\n• Gói: ${vipFull(o)}$until${vipPosts.isEmpty ? '' : '\n$vipPosts'}\n${run ? 'Mình' : 'Kích hoạt xong mình'} $vipHow$uid';
  }
  return switch (o['status']) {
    'done' => '$what đã HOÀN THÀNH rồi ạ ✅ Bạn kiểm tra giúp shop nhé, cần gì thêm cứ nhắn shop ạ ❤️',
    'cancelled' => '$what bị hệ thống huỷ ạ ⛔ Shop sẽ chạy lại hoặc hoàn tiền cho bạn, bạn chờ shop chút nhé.',
    'shipping' =>
      '$what đang chạy ạ 🚀${rem != null && qty > 0 ? ' Đã lên ${count(max(0, qty - rem))}/${count(qty)}.' : ''} Bạn để ý giúp shop nhé ❤️$uid',
    _ => '$what đã lên hệ thống, đang chờ chạy ạ ⏳ Bạn để ý giúp shop nhé ❤️$uid',
  };
}

/// Máy chủ tự nhắn khách khi đơn hoàn thành (fb-admin orderWatch): đã báo lúc nào / đang chờ khách nhắn lại (quá 24 giờ).
String? doneNote(Map o) {
  final sent = (o['doneSentAt'] ?? 0) as num, wait = (o['doneWaitAt'] ?? 0) as num;
  if (sent > 0) return 'Đã báo khách đơn hoàn thành · ${shortDate(sent)}';
  if (wait > 0 && o['status'] == 'done')
    return 'Chưa báo được: quá 24 giờ từ tin cuối của khách. Khách nhắn lại thì tự báo, hoặc bấm Nhắn khách trạng thái đơn.';
  return null;
}

/// Link trang copy.html: khách bấm là copy đúng số tài khoản, số tiền, nội dung CK (Messenger chỉ cho chép cả tin). '' = chưa có tài khoản.
/// Cùng tham số với copyUrl ở js/services.js, server/fb-webhook.ts.
String copyUrl(Map q) {
  final inv = invoice, acc = '${inv['acc'] ?? ''}'.trim();
  if (acc.isEmpty) return '';
  return Uri.https('vanxharu.github.io', '/quan-ly-page/copy.html', {
    'b': banks['${inv['bin']}'] ?? '', 'n': '${inv['holder'] ?? ''}', 'a': acc, 'm': '${quoteDue(q).round()}', 'c': '${q['payCode']}', //
  }).toString();
}

/// Gửi tin báo giá kèm nút copy. Tin có nút tối đa 640 ký tự: báo giá dài hơn thì để link copy ở cuối tin chữ.
Future<void> sendQuoteText(Conversation c, Map q, {String head = ''}) async {
  final text = '$head${quoteText(q)}', url = copyUrl(q);
  if (url.isEmpty) {
    await sendTextTo(c, text);
  } else if (text.length > 640) {
    await sendTextTo(c, '$text\n📋 Bấm để copy số tài khoản, nội dung: $url');
  } else {
    await sendUrlButton(c, text, '📋 Copy STK + mã CK', url);
  }
}

String quoteText(Map q) {
  final inv = invoice;
  // PC lưu ô trống là '' (không phải null) → kiểm tra rỗng như PC.
  final bank = '${inv['acc'] ?? ''}'.isEmpty
      ? ''
      : '\n🏦 ${banks['${inv['bin']}'] ?? 'Ngân hàng'} · STK ${inv['acc']}${'${inv['holder'] ?? ''}'.isNotEmpty ? ' · ${inv['holder']}' : ''}';
  final lines = (q['lines'] as List? ?? []).whereType<Map>().toList();
  final what = lines.length > 1
      ? '🧾 Báo giá ${lines.length} dịch vụ:\n${lines.map((l) => '• ${custLabel(l)} · SL ${count(l['qty'] as num)} · ${money((l['sell'] ?? 0) as num)}').join('\n')}\n'
      : '🧾 Báo giá: ${custLabel(linesOf(q).first)}\nSố lượng: ${count((q['qty'] ?? 0) as num)}\n';
  return '$what${uidRows(linesOf(q)).map((r) => '$r\n').join()}'
      '💰 Thành tiền: ${money(quoteDue(q))}$bank\n'
      '⚠️ Nội dung chuyển khoản BẮT BUỘC ghi đúng: ${q['payCode']}\n'
      '(ghi sai/thiếu mã shop không tự nhận được tiền)\n'
      '${scheduleOf(q) > 0 ? 'Bạn chuyển khoản xong báo shop, shop lên đơn đúng ${whenText(scheduleOf(q))} ạ ❤️' : 'Bạn chuyển khoản xong shop tự nhận tiền và chạy đơn ngay ạ ❤️'}';
}

/// Tab Đơn hàng: số liệu hôm nay/tháng, báo giá chờ thanh toán, đơn gần đây (chung với PC).
final _cancelled = RegExp('cancel|refund', caseSensitive: false);

/// Như PC: đơn huỷ / hoàn tiền không tính doanh thu, lãi. Đơn tài sản của mình cũng không tính (chỉ là tiền gốc đã chi).
bool countsRevenue(Map o) => o['status'] != 'cancelled' && !_cancelled.hasMatch('${o['svcStatus']}') && !isOwnOrder(o);

/// Số đơn tính doanh thu, tiền khách trả và tiền gốc của các đơn từ mốc [from] (ms).
(int, num, num) orderSums(Iterable<Map> orders, int from) {
  final os = orders.where((o) => ((o['at'] ?? 0) as num) >= from && countsRevenue(o)).toList();
  return (os.length, os.fold<num>(0, (s, o) => s + orderSell(o)), os.fold<num>(0, (s, o) => s + orderCost(o)));
}

/// Nhãn ngày của đơn: "Hôm nay", "Hôm qua", "T2 14/12".
String orderDay(Map o, [DateTime? today]) => dayLabel(DateTime.fromMillisecondsSinceEpoch(((o['at'] ?? 0) as num).toInt()), today);

/// Đơn chia theo ngày (tab Đơn hàng): nhãn ngày → (số đơn, doanh thu ngày đó), theo thứ tự đơn.
Map<String, (int, num)> dayGroups(Iterable<Map> orders, [DateTime? today]) {
  final m = <String, (int, num)>{};
  for (final o in orders) {
    final k = orderDay(o, today);
    final (n, sum) = m[k] ?? (0, 0);
    m[k] = (n + 1, sum + (countsRevenue(o) ? orderSell(o) : 0));
  }
  return m;
}

/// Khoảng xem doanh thu ở đầu tab Đơn hàng: tên và màu ô tiền.
const periods = {'day': 'Hôm nay', 'week': '7 ngày', 'month': 'Tháng này'};
const periodColors = {'day': Bs.gradGreen, 'week': Bs.gradTeal, 'month': Bs.gradMoney};

/// Báo giá đã thu đủ tiền (bản sao: lưu lỗi thì báo giá đang hiện không bị đổi thành "đã thu" trong khi máy chủ chưa biết).
Map<String, dynamic> paidQuote(Map q) => {...q, 'state': 'paid', 'paidAmount': q['sell'], 'paidAt': now()};

/// "29 đơn, 22 báo giá" đang giữ trên máy này; '' = không có.
String waitingWhat() => [
  for (final (k, name) in const [('orders', 'đơn'), ('quotes', 'báo giá')])
    if (Cloud.waiting(k) case final n when n > 0) '$n $name',
].join(', ');

/// Đơn / báo giá đang giữ trên máy này, chưa lên máy chủ (máy tính chưa thấy). '' = đã đồng bộ hết.
String waitingText() {
  if (Cloud.ownerUnknown) return Cloud.ownerMsg;
  final what = waitingWhat();
  return what.isEmpty ? '' : 'Đang giữ trên máy này: $what chưa đồng bộ. Đừng xoá dữ liệu app hay gỡ app; máy chủ mở lại thì tự gửi lên.';
}

class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});
  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  String balance = '', error = '';
  bool balLoading = false; // đang tải số dư: nút ↻ thành vòng quay
  bool loading = false, syncing = false;
  int _cardIndex = 0; // thứ tự thẻ trong lần vẽ này (hiện lần lượt)
  final busy = <String>{};
  final prog = <String, (int, int)>{}; // báo giá đang tạo đơn → (đã xong, tổng)
  String filter = 'all', search = '', period = 'month';
  Map<String, String> pics = {}; // ảnh khách theo psid và theo crmKey, lấy từ hộp thư đã lưu trên máy
  Map<String, String> psids = {}; // PSID theo crmKey (báo giá tạo ở PC không có PSID)

  @override
  void initState() {
    super.initState();
    _loadPics();
    reload();
  }

  Future<void> _loadPics() async {
    try {
      final rows = jsonDecode((await SharedPreferences.getInstance()).getString('convCache') ?? '[]') as List;
      final m = <String, String>{}, ids = <String, String>{};
      for (final r in rows.whereType<Map>()) {
        final key = crmKey('${r['page_id']}', '${r['name'] ?? ''}'), pic = '${r['pic'] ?? ''}';
        if ('${r['psid'] ?? ''}'.isNotEmpty) ids[key] = '${r['psid']}';
        if (pic.isEmpty) continue;
        m['${r['psid']}'] = pic;
        m[key] = pic;
      }
      if (mounted) {
        setState(() {
          pics = m;
          psids = ids;
        });
      }
    } catch (_) {}
  }

  /// Thẻ đơn/báo giá: ảnh khách (góc có ảnh Page chốt đơn), logo nền tảng, màu theo trạng thái.
  String _pic(Map o) => pics['${o['psid'] ?? ''}'] ?? pics['${o['customerKey'] ?? ''}'] ?? '';

  Widget _card(
    Map o, {
    required String amount,
    required String status,
    required Color color,
    String extra = '',
    num? profit,
    Widget? trailing,
    VoidCallback? onTap,
  }) {
    final name = '${o['customer']?['name'] ?? 'Khách'}';
    final page = session.pageById('${o['pageKey'] ?? ''}');
    final pagePic = '${o['pageAvatar'] ?? ''}'.isNotEmpty ? '${o['pageAvatar']}' : page?.picture ?? '';
    final pageName = '${o['pageName'] ?? ''}'.isNotEmpty ? '${o['pageName']}' : page?.name ?? '';
    final pic = _pic(o);
    final service = '${o['displayName'] ?? o['serviceName'] ?? (o['items'] as List?)?.firstOrNull?['name'] ?? 'Đơn'}';
    // Thẻ đơn hiện dần lần đầu xuất hiện (lần lượt theo thứ tự), bấm thì lún nhẹ.
    return FadeSlideIn(
      id: 'order${o['id'] ?? o['payCode'] ?? identityHashCode(o)}',
      index: _cardIndex++,
      child: Pressable(
        scale: .985,
        child: Card(
          margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 48,
                    height: 48,
                    child: Stack(
                      children: [
                        avatar(pic, name, r: 22),
                        if (pagePic.isNotEmpty || pageName.isNotEmpty)
                          Positioned(
                            right: 0,
                            bottom: 0,
                            child: CircleAvatar(radius: 10, backgroundColor: Bs.surface, child: avatar(pagePic, pageName, r: 8.5)),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                              ),
                            ),
                            Text(
                              amount,
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: color),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            platformLogo('$service ${o['serviceName'] ?? ''} ${o['link'] ?? ''}', size: 18),
                            const SizedBox(width: 6),
                            Expanded(child: Text(service, maxLines: 1, overflow: TextOverflow.ellipsis)),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            BsTag(status, color: color),
                            if (profit != null)
                              Text(
                                'lãi ${money(profit)}',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: profit >= 0 ? Bs.green : Bs.red),
                              ),
                            if (extra.isNotEmpty) Text(extra, style: const TextStyle(fontSize: 12, color: Bs.text2)),
                          ],
                        ),
                        if (pageName.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            'Chốt ở $pageName',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11, color: Bs.text3),
                          ),
                        ],
                      ],
                    ),
                  ),
                  ?trailing,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> reload() async {
    if (session.token == null || !mounted) return; // gọi sau await: màn có thể đã đóng
    setState(() => loading = true);
    try {
      await Cloud.load(session.token!);
      error = '';
    } catch (e) {
      error = e is ApiError && e.locked
          ? 'Máy chủ đang bị khoá. Vẫn báo giá và tạo đơn được: lưu trên máy này, máy chủ mở lại thì tự đồng bộ. '
                'Điện thoại và máy tính chưa thấy đơn của nhau, đừng lên cùng một đơn ở cả hai máy.'
          : 'Không đọc được dữ liệu chung: ${friendlyError(e)}';
    }
    if (error.isEmpty || serverLocked.value) await flushOrders().catchError((_) {});
    if (error.isEmpty) await Cloud.flushWaiting(); // máy chủ vừa mở lại: gửi xong mới vẽ, không hiện nhầm "chưa đồng bộ"
    if (mounted) setState(() => loading = false);
    await loadBalance();
  }

  /// Số dư Baostar dạng tiền như mọi chỗ khác (11340.4 VND → 11.340đ; USD quy ra đồng theo tỉ giá PC).
  Future<void> loadBalance() async {
    if (mounted) setState(() => balLoading = true);
    final spin = Future.delayed(const Duration(milliseconds: 600)); // mạng nhanh vẫn thấy vòng quay, biết là đã bấm
    try {
      final (b, cur) = await (await BaostarStore.load()).balanceInfo();
      final c = cur.toUpperCase();
      balance = c.isEmpty || c == 'VND' || c == 'USD' ? money(balanceVnd(b, cur)) : '$b $cur';
    } catch (e) {
      balance = friendlyError(e);
    }
    await spin;
    if (mounted) setState(() => balLoading = false);
  }

  Future<void> paid(Map q) async {
    if (serverLocked.value && serverWillPlace(q)) return snack(serverWillPlaceMsg);
    // Báo giá có hẹn giờ: khách trả tiền thì chỉ ghi nhận, máy chủ tự lên đơn đúng giờ (kể cả khi tắt app).
    if (q['state'] != 'paid' && scheduledLater(q) && !serverLocked.value) {
      if (!await confirm(
        context,
        'Đã nhận ${money(quoteDue(q))} từ ${q['customer']?['name'] ?? 'khách'}?',
        'Đơn sẽ tự lên lúc ${whenText(scheduleOf(q))} (máy chủ tạo, kể cả khi tắt app). Muốn lên ngay thì bấm Tạo đơn sau khi ghi nhận.',
      )) {
        return;
      }
      try {
        await Cloud.saveList('quotes', upsert: [paidQuote(await freshQuote(q))]);
        snack('Đã ghi nhận, đơn lên lúc ${whenText(scheduleOf(q))}');
      } catch (e) {
        snack(friendlyError(e));
      }
      return reload();
    }
    final ok = await confirm(
      context,
      q['state'] == 'paid' ? 'Tạo đơn cho ${q['payCode']}?' : 'Đã nhận ${money(quoteDue(q))} từ ${q['customer']?['name'] ?? 'khách'}?',
      scheduledLater(q)
          ? 'Báo giá đang hẹn lên lúc ${whenText(scheduleOf(q))}. Tạo đơn ngay bây giờ, không chờ giờ hẹn?'
          : 'App sẽ tạo đơn Baostar cho báo giá ${q['payCode']}.${serverLocked.value && q['auto'] == true ? '\n\n⚠️ Đơn này cho bài hẹn giờ: xem bài đã đăng chưa, bài chưa đăng thì mất tiền.' : ''}',
    );
    if (!ok || !mounted) return;
    setState(() => busy.add('${q['id']}'));
    try {
      final ids = await placeWithProgress(context, q, onProgress: (d, n) => mounted ? setState(() => prog['${q['id']}'] = (d, n)) : null);
      var told = '';
      try {
        // Báo giá tạo ở PC không có PSID: tìm hội thoại của khách trong hộp thư đã lưu.
        final psid = '${q['psid'] ?? ''}'.isNotEmpty ? '${q['psid']}' : psids['${q['customerKey'] ?? ''}'] ?? '';
        if (!await tellQuoteCustomer({...q, 'psid': psid}, await orderDoneMsg(q, ids), ids: ids)) told = ' (chưa nhắn khách: không tìm thấy hội thoại)';
      } catch (e) {
        told = ' (nhắn khách lỗi: ${friendlyError(e)})';
      }
      snack('Đã tạo đơn ${ids.map((i) => '#$i').join(', ')}$told');
    } catch (e) {
      snack('Lỗi tạo đơn: ${friendlyError(e)}');
    }
    busy.remove('${q['id']}');
    prog.remove('${q['id']}');
    reload();
  }

  /// Đơn lỗi: sửa link, UID, máy chủ rồi lên lại, vẫn mã báo giá cũ. Nhiều dòng thì mở chi tiết để chọn dòng.
  Future<void> fix(Map q) async {
    final left = [for (final l in linesOf(q)) if (lineOrderId(l).isEmpty) l];
    if (left.length != 1) return _open(q);
    if (await editLine(context, q, left.first) && mounted) await paid(q);
  }

  Future<void> _open(Map q) => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => QuoteDetailScreen(q, _pic(q), onPaid: paid, onExtend: extend, onCancel: cancel),
    ),
  );

  /// Như PC: báo giá hết hạn mà khách vẫn chuyển → gia hạn thêm 24h.
  Future<void> extend(Map q) async {
    try {
      await Cloud.saveList('quotes', upsert: [{...await freshQuote(q), 'expiresAt': now() + 24 * 3600000}]);
    } catch (e) {
      snack(friendlyError(e));
    }
    reload();
  }

  Future<void> cancel(Map q) async {
    try {
      q = await freshQuote(q); // khách có thể vừa chuyển khoản / máy tính đang tạo đơn: cảnh báo đúng, không xoá giữa chừng
    } catch (e) {
      snack(friendlyError(e));
      return reload();
    }
    if (!mounted) return;
    if (serverLocked.value && serverWillPlace(q)) return snack(serverWillPlaceMsg);
    // Khách đã trả / đã có đơn chạy một phần: nói rõ trước khi xoá (xoá rồi không còn dấu vết tiền đã thu, dòng đơn chưa chạy).
    final placed = linesOf(q).where((l) => lineOrderId(l).isNotEmpty).length;
    final warn = [
      if (q['state'] == 'paid')
        'Khách ĐÃ TRẢ ${money(num.tryParse('${q['paidAmount'] ?? q['sell'] ?? 0}') ?? 0)} cho báo giá này: huỷ thì nhớ hoàn tiền hoặc tạo đơn tay.',
      if (placed > 0) 'Đã tạo $placed/${linesOf(q).length} đơn; các dòng còn lại sẽ không được tạo.',
    ].join('\n');
    if (!await confirm(context, 'Huỷ báo giá ${q['payCode']}?', 'Báo giá bị xoá ở cả app và PC.${warn.isEmpty ? '' : '\n\n$warn'}')) return;
    await Cloud.saveList('quotes', remove: ['${q['id']}']).catchError((e) => snack(friendlyError(e)));
    reload();
  }

  int maxShown = 100; // số đơn đang hiện, bấm Xem thêm để tăng

  Future<void> refreshStatus(List<Map> orders) async {
    if (syncing) return;
    setState(() => syncing = true);
    try {
      await _refreshStatus(orders);
    } finally {
      if (mounted) setState(() => syncing = false);
    }
  }

  Future<void> _refreshStatus(List<Map> orders) async {
    final b = await BaostarStore.load();
    // Danh sách trên màn có thể đã cũ (mở lâu): máy chủ bot có thể đã báo khách đơn xong (ghi doneSentAt) trong lúc đó.
    // Dùng bản mới tải để không nhắn khách "đơn xong" lần 2 và không ghi đè doneSentAt của máy chủ bằng bản cũ.
    orders = await freshOrders(orders);
    final (:changed, :failed, error: err) = await askStatuses(
      b,
      orders.where((o) => o['providerOrderId'] != null && !_final.hasMatch('${o['svcStatus']}')).take(40).toList(),
    );
    // Đơn bản cũ của app chỉ ghi svcStatus (PC không xem lại đơn đã xong) → sửa trạng thái chung cho đúng.
    for (final o in orders.where((o) => (o['status'] ?? 'new') == 'new' && _final.hasMatch('${o['svcStatus']}') && !changed.contains(o))) {
      changed.add(setSvcStatus(o, '${o['svcStatus']}'));
    }
    // Cả đơn đã xong trong 23 giờ qua mà chưa báo được khách (máy chủ không tìm thấy hội thoại…).
    final day = DateTime.now().millisecondsSinceEpoch - 23 * 3600000;
    final missed = orders
        .where((o) => !changed.contains(o) && o['status'] == 'done' && ((o['doneSentAt'] ?? 0) as num) == 0 && ((o['completedAt'] ?? 0) as num) > day)
        .toList();
    // Hỏi trạng thái nhiều đơn mất một lúc: xem lại lần nữa ngay trước khi nhắn khách.
    final sentNow = {
      for (final o in await freshOrders(missed))
        if (((o['doneSentAt'] ?? 0) as num) > 0) '${o['id']}',
    };
    missed.removeWhere((o) => sentNow.contains('${o['id']}'));
    final told = await tellDoneOrders([...changed, ...missed], psids: psids);
    for (final o in missed.where((o) => ((o['doneSentAt'] ?? 0) as num) > 0)) {
      changed.add(o);
    }
    var saveErr = '';
    if (changed.isNotEmpty) await Cloud.saveList('orders', upsert: changed).catchError((e) => saveErr = friendlyError(e));
    snack(
      saveErr.isNotEmpty
          // Đã báo khách nhưng chưa lưu "đã báo": nói rõ, tránh tưởng chưa báo rồi nhắn tay thêm lần nữa.
          ? 'Chưa lưu được trạng thái đơn ($saveErr).${told > 0 ? ' Đã báo khách $told đơn xong.' : ''} Kéo xuống để thử lại.'
          : changed.isEmpty
          ? (err == null ? 'Trạng thái đơn chưa đổi.' : 'Chưa hỏi được Baostar $failed đơn: ${friendlyError(err)}')
          : 'Đã cập nhật ${changed.length} đơn${told > 0 ? ', đã báo khách $told đơn xong' : ''}.',
    );
    reload();
  }

  void snack(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  /// Báo giá đã thu nhưng tạo đơn bị lỗi (vd thiếu số dư), chưa hẹn giờ, không đang tạo: chạy lại được.
  /// Bỏ đơn tự lên cho bài hẹn chưa đăng được (máy chủ ghi lỗi này): chạy lại hàng loạt sẽ mất tiền cho bài đang ẩn.
  List<Map> get failedQuotes => [
    for (final q in Cloud.items('quotes'))
      if (q['state'] == 'paid' && !scheduledLater(q) && !busy.contains('${q['id']}') && '${q['lastError'] ?? ''}'.isNotEmpty &&
          !'${q['lastError']}'.startsWith('Bài hẹn chưa đăng được'))
        q,
  ];

  /// Nạp tiền xong: chạy lại mọi đơn lỗi một lượt. Dòng "chưa rõ" (mất mạng lúc tạo) không tự tạo lại, mở từng báo giá để xử lý.
  Future<void> retryFailed() async {
    final qs = failedQuotes;
    if (qs.isEmpty) return;
    final cost = qs.fold<num>(
      0,
      (t, q) => t + linesOf(q).where((l) => lineOrderId(l).isEmpty).fold<num>(0, (a, l) => a + ((l['cost'] ?? 0) as num)),
    );
    num? bal;
    try {
      final (b, cur) = await (await BaostarStore.load()).balanceInfo();
      bal = balanceVnd(b, cur);
    } catch (_) {}
    if (!mounted) return;
    final warn = shortBalanceNote(bal, cost), lockedOk = serverLocked.value;
    if (!await confirm(
      context,
      'Chạy lại ${qs.length} báo giá lỗi?',
      '${qs.map((q) => '• ${q['customer']?['name'] ?? 'Khách'} · ${q['payCode']}').join('\n')}'
          '${warn != null ? '\n\n⚠️ $warn' : ''}${lockedOk ? '\n\n⚠️ $lockedAsk.' : ''}',
    )) {
      return;
    }
    var ok = 0, fail = 0;
    final task = AppTask('retry', 'Chạy lại ${qs.length} báo giá', qs.length);
    for (final q in qs) {
      if (mounted) setState(() => busy.add('${q['id']}'));
      task.update(note: 'Đang tạo đơn cho ${q['customer']?['name'] ?? 'Khách'} · ${q['payCode']}');
      try {
        final uids = mounted ? await askUids(context, linesOf(q)) : null;
        if (uids == null) throw ApiError('Chưa có UID');
        final ids = await placeQuote(q, uids: uids, lockedOk: lockedOk, onProgress: (d, n) => mounted ? setState(() => prog['${q['id']}'] = (d, n)) : null);
        task.update(ok: ++ok);
        final psid = '${q['psid'] ?? ''}'.isNotEmpty ? '${q['psid']}' : psids['${q['customerKey'] ?? ''}'] ?? '';
        await tellQuoteCustomer({...q, 'psid': psid}, await orderDoneMsg(q, ids), ids: ids).catchError((_) => false);
      } catch (_) {
        task.update(fail: ++fail);
      }
      busy.remove('${q['id']}');
      prog.remove('${q['id']}');
      if (mounted) setState(() {});
    }
    task.end(fail > 0 ? 'Mở báo giá lỗi trong tab Đơn hàng để xem lý do' : null);
    snack(fail == 0 ? 'Đã chạy lại xong $ok báo giá' : 'Chạy lại: $ok xong, $fail vẫn lỗi (mở báo giá xem lý do)');
    reload();
  }

  @override
  Widget build(BuildContext context) {
    _cardIndex = 0;
    final allQuotes = Cloud.items('quotes')..sort((a, b) => ((b['at'] ?? 0) as num).compareTo((a['at'] ?? 0) as num));
    final orders = Cloud.items('orders')..sort((a, b) => ((b['at'] ?? 0) as num).compareTo((a['at'] ?? 0) as num));
    final quotes = allQuotes.where((q) => inFilter(q, filter, quote: true) && orderMatches(q, search)).toList();
    final stuck = needSupport(orders);
    final shown = orders.where((o) => inFilter(o, filter, quote: false) && orderMatches(o, search)).toList();
    final t = DateTime.now(), today = DateTime(t.year, t.month, t.day);
    final from = switch (period) {
      'day' => today,
      'week' => today.subtract(const Duration(days: 6)),
      _ => DateTime(t.year, t.month),
    }.millisecondsSinceEpoch;
    final (nOrders, sell, cost) = orderSums(orders, from);
    final groups = dayGroups(shown), days = groups.keys.toList();
    const dayColors = [Bs.blue, Bs.teal, Bs.amber, Bs.green, Bs.cyan];
    const white = TextStyle(color: Colors.white);
    BoxDecoration grad(List<Color> c) => BoxDecoration(
      gradient: LinearGradient(colors: c, begin: Alignment.topLeft, end: Alignment.bottomRight),
      borderRadius: BorderRadius.circular(16),
      boxShadow: [BoxShadow(color: c.first.withValues(alpha: .3), blurRadius: 12, offset: const Offset(0, 5))],
    );
    Widget pill(String s, Color bg, Color fg) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Text(s, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: fg)),
    );
    final colors = periodColors[period]!;
    // Ô tiền: chọn Hôm nay / 7 ngày / Tháng này, mỗi khoảng một màu; doanh thu to, số đơn và lãi thành nhãn nổi.
    final hero = Container(
      margin: const EdgeInsets.all(4),
      padding: const EdgeInsets.all(14),
      decoration: grad(colors),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: .18), borderRadius: BorderRadius.circular(12)),
            child: Row(
              children: [
                for (final e in periods.entries)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: period == e.key,
                      child: Material(
                        color: period == e.key ? Colors.white : Colors.transparent,
                        borderRadius: BorderRadius.circular(10),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => setState(() => period = e.key),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 9),
                            child: Center(
                              child: Text(
                                e.value,
                                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: period == e.key ? colors.first : Colors.white),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text('Doanh thu ${periods[period]!.toLowerCase()}', style: white.copyWith(fontSize: 13, color: Colors.white.withValues(alpha: .9))),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: CountUp(sell, format: money, style: white.copyWith(fontSize: 32, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              pill('$nOrders đơn', Colors.white.withValues(alpha: .22), Colors.white),
              pill('lãi ${money(sell - cost)}', Colors.white, colors.first),
            ],
          ),
        ],
      ),
    );
    final wallet = Container(
      margin: const EdgeInsets.all(4),
      padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
      decoration: grad(Bs.gradBlue),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: .22), borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.account_balance_wallet_outlined, color: Colors.white, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Số dư Baostar', style: white.copyWith(fontSize: 12, color: Colors.white.withValues(alpha: .9))),
                // Lỗi (chưa nhập API key…) dài: chữ nhỏ xuống dòng, không ép số dư thành cột chữ dọc.
                balance.length > 24
                    ? Text(balance, style: white.copyWith(fontSize: 12))
                    : Text(balance, style: white.copyWith(fontSize: 20, fontWeight: FontWeight.w800)),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Nạp tiền Baostar',
            color: Colors.white,
            icon: const Icon(Icons.add_card),
            onPressed: () => openBaostarTopup(context).then((_) => loadBalance()),
          ),
          IconButton(
            tooltip: 'Tải lại số dư',
            color: Colors.white,
            onPressed: balLoading ? null : loadBalance,
            icon: balLoading
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.refresh),
          ),
        ],
      ),
    );
    final waiting = waitingText(), what = waitingWhat();
    // Máy chủ khoá / đơn giữ trên máy: gọn một dòng, bấm Xem đọc đủ (cảnh báo đừng gỡ app vẫn nằm trong đó).
    final alert = error.isEmpty && waiting.isEmpty
        ? null
        : Padding(
            padding: const EdgeInsets.all(4),
            child: Material(
              color: Bs.amberSoft,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => bsDialog<void>(
                  context: context,
                  builder: (c) => AlertDialog(
                    content: Text([error, waiting].where((x) => x.isNotEmpty).join('\n\n')),
                    actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Đã hiểu'))],
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(
                    children: [
                      Icon(serverLocked.value ? Icons.lock_outline : Icons.warning_amber_rounded, size: 20, color: Bs.amberDark),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          [
                            if (error.isNotEmpty) serverLocked.value ? 'Máy chủ đang khoá' : 'Chưa đọc được dữ liệu chung',
                            if (what.isNotEmpty) 'đang giữ $what trên máy này',
                            if (error.isEmpty && what.isEmpty) waiting,
                          ].join(' · '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, color: Bs.amberDark),
                        ),
                      ),
                      const Text('Xem', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Bs.amberDark)),
                      const Icon(Icons.chevron_right, size: 18, color: Bs.amberDark),
                    ],
                  ),
                ),
              ),
            ),
          );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Đơn hàng'),
        actions: [
          IconButton(onPressed: syncing ? null : () => refreshStatus(orders), tooltip: 'Cập nhật trạng thái đơn', icon: const Icon(Icons.sync)),
        ],
        bottom: loadingBar(loading || syncing),
      ),
      // Tạo đơn nằm sát thanh dưới, không đè lên thẻ đơn như nút nổi.
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
          child: Pressable(
            scale: .97,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: _newOrder,
              icon: const Icon(Icons.add),
              label: const Text('Tạo đơn', style: TextStyle(fontSize: 16)),
            ),
          ),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: reload,
        // Phần đầu (số liệu, ô tìm, bộ lọc) dựng luôn; thẻ báo giá / đơn dựng dần theo chỗ cuộn tới,
        // mở thẻ Đơn hàng không phải dựng cả trăm thẻ một lượt.
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    hero,
                    wallet,
                    ?alert,
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                      child: SearchBar(
                        leading: const Icon(Icons.search, color: Bs.text2, size: 20),
                        backgroundColor: const WidgetStatePropertyAll(Bs.surface),
                        side: const WidgetStatePropertyAll(BorderSide(color: Bs.divider)),
                        hintText: 'Tìm tên khách, mã chuyển khoản, mã đơn, link',
                        onChanged: (v) => setState(() => search = v),
                      ),
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                      child: Row(
                        children: [
                          for (final e in orderFilters.entries)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: colorChip(e.value, filterColors[e.key] ?? Bs.blue, filter == e.key, () => setState(() => filter = e.key)),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
              sliver: _lazy([
                if (quotes.isNotEmpty) () => _header('Chờ thanh toán (${quotes.length})', Bs.amber),
                if (failedQuotes.isNotEmpty)
                  () => Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
                    child: FilledButton.tonalIcon(
                      onPressed: retryFailed,
                      icon: const Icon(Icons.replay),
                      label: Text('Chạy lại ${failedQuotes.length} báo giá lỗi'),
                    ),
                  ),
                for (final q in quotes)
                  () => _card(
                    q,
                    amount: money(quoteDue(q) > 0 ? quoteDue(q) : (q['sell'] ?? 0) as num),
                    status: q['state'] == 'paid'
                        ? (scheduledLater(q) ? '⏰ Lên đơn ${whenText(scheduleOf(q))}' : 'Đã thu, chưa tạo đơn')
                        : (quoteExpired(q) ? 'Hết hạn' : 'Chờ chuyển khoản${scheduleOf(q) > 0 ? ' · hẹn ${whenText(scheduleOf(q))}' : ''}'),
                    color: q['state'] == 'paid' ? Bs.blue : (quoteExpired(q) ? Bs.text3 : Bs.amber),
                    extra: '${linesOf(q).length > 1 ? '${linesOf(q).length} dịch vụ' : 'SL ${count((q['qty'] ?? 0) as num)}'} · ${q['payCode']}',
                    onTap: () => _open(q),
                    trailing: busy.contains('${q['id']}')
                        ? Padding(
                            padding: const EdgeInsets.all(8),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox(
                                  width: 22,
                                  height: 22,
                                  // Vòng chạy mượt tới số đơn đã tạo (không nhảy cục).
                                  child: prog['${q['id']}'] == null
                                      ? const CircularProgressIndicator(strokeWidth: 2.4, strokeCap: StrokeCap.round)
                                      : TweenAnimationBuilder<double>(
                                          tween: Tween(end: prog['${q['id']}']!.$1 / prog['${q['id']}']!.$2),
                                          duration: Motion.slow,
                                          curve: Motion.curve,
                                          builder: (_, v, _) => CircularProgressIndicator(strokeWidth: 2.4, strokeCap: StrokeCap.round, value: v),
                                        ),
                                ),
                                if (prog['${q['id']}'] != null)
                                  Text('${prog['${q['id']}']!.$1}/${prog['${q['id']}']!.$2} đơn', style: const TextStyle(fontSize: 11)),
                              ],
                            ),
                          )
                        : PopupMenuButton<String>(
                            onSelected: (v) => v == 'fix' ? fix(q) : v == 'paid' ? paid(q) : (v == 'extend' ? extend(q) : cancel(q)),
                            itemBuilder: (_) => [
                              if (canFix(q)) const PopupMenuItem(value: 'fix', child: Text('Sửa link, UID, máy chủ → lên lại')),
                              PopupMenuItem(
                                value: 'paid',
                                enabled: !(serverLocked.value && serverWillPlace(q)),
                                child: Text(serverLocked.value && serverWillPlace(q) ? '🔒 Tạo đơn: mở lúc ${whenText(scheduleOf(q))}' : 'Đã nhận tiền → tạo đơn'),
                              ),
                              if (quoteExpired(q)) const PopupMenuItem(value: 'extend', child: Text('Gia hạn 24h')),
                              PopupMenuItem(value: 'cancel', enabled: !(serverLocked.value && serverWillPlace(q)), child: const Text('Huỷ báo giá')),
                            ],
                          ),
                  ),
                if (filter != 'quote' && stuck.isNotEmpty)
                  () => Padding(
                    padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
                    child: FilledButton.tonalIcon(
                      onPressed: () => askSupport(context, stuck)
                          .then((_) => mounted ? setState(() {}) : null)
                          .catchError((e) => snack('Chưa lưu được giờ gửi hỗ trợ: ${friendlyError(e)}')),
                      icon: const Icon(Icons.support_agent),
                      label: Text('${stuck.length} đơn chờ lâu chưa chạy · Gửi hỗ trợ Baostar'),
                    ),
                  ),
                if (filter != 'quote' && shown.isEmpty)
                  () => loading && orders.isEmpty
                      ? const SkeletonList(count: 4, card: true)
                      : const EmptyState(icon: Icons.receipt_long_outlined, text: 'Không có đơn.'),
                for (final (i, o) in shown.take(maxShown).indexed) ...[
                  // Đơn chia theo ngày: đầu mỗi ngày ghi số đơn và doanh thu ngày đó.
                  if (i == 0 || orderDay(shown[i - 1]) != orderDay(o))
                    () => _header(
                      orderDay(o),
                      dayColors[days.indexOf(orderDay(o)) % dayColors.length],
                      trailing: Text.rich(
                        TextSpan(
                          text: '${groups[orderDay(o)]!.$1} đơn · ',
                          style: const TextStyle(fontSize: 13, color: Bs.text2),
                          children: [
                            TextSpan(
                              text: money(groups[orderDay(o)]!.$2),
                              style: const TextStyle(fontWeight: FontWeight.w700, color: Bs.greenDark),
                            ),
                          ],
                        ),
                      ),
                    ),
                  () => _card(
                    o,
                    // Đơn tài sản của mình: không bán, hiện tiền gốc đã chi thay cho tiền khách trả / lãi.
                    amount: isOwnOrder(o) ? 'gốc ${money(orderCost(o))}' : money(orderSell(o)),
                    status: '${orderStatusVi(o)}${isStuck(o) ? ' · chờ lâu' : ''}',
                    color: statusColor('${o['svcStatus'] ?? o['status'] ?? ''}'),
                    profit: isOwnOrder(o) ? null : orderSell(o) - orderCost(o),
                    extra: '${o['providerOrderId'] != null ? '#${o['providerOrderId']} · ' : ''}${shortDate(o['at'])}',
                    onTap: () async {
                      await Navigator.push(context, MaterialPageRoute(builder: (_) => OrderDetailScreen(o, _pic(o))));
                      if (mounted) setState(() {});
                    },
                  ),
                ],
                if (shown.length > maxShown)
                  () => TextButton(onPressed: () => setState(() => maxShown += 100), child: Text('Xem thêm (${shown.length - maxShown} đơn cũ hơn)')),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  static Widget _lazy(List<Widget Function()> rows) => SliverList.builder(itemCount: rows.length, itemBuilder: (_, i) => rows[i]());

  Widget _header(String s, Color c, {Widget? trailing}) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 16, 8, 4),
    child: Row(
      children: [
        Container(
          width: 4,
          height: 18,
          decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(2)),
        ),
        const SizedBox(width: 8),
        Expanded(child: Text(s, style: Theme.of(context).textTheme.titleMedium)),
        ?trailing,
      ],
    ),
  );

  Future<void> _newOrder() async {
    final r = await Navigator.push<OrderResult>(context, MaterialPageRoute(builder: (_) => const NewOrderScreen()));
    if (r?.error != null) {
      snack(r!.error!);
    } else if (r?.orderId != null) {
      snack('Đã tạo đơn ${r!.orderId}');
    } else if (r?.note != null) {
      snack(r!.note!);
    }
    reload();
  }
}

/// Trạng thái đơn Baostar → chữ Việt + màu.
String statusVi(String s) => switch (s.toLowerCase()) {
  'completed' || 'done' => 'Hoàn thành',
  'pending' || 'new' => 'Chờ chạy',
  'in progress' || 'processing' || 'shipping' => 'Đang chạy',
  'partial' => 'Chạy một phần',
  'canceled' || 'cancelled' => 'Đã huỷ',
  'refunded' => 'Hoàn tiền',
  '' => 'Đơn',
  _ => s,
};
Color statusColor(String s) => switch (s.toLowerCase()) {
  'completed' || 'done' => Bs.green,
  'in progress' || 'processing' || 'shipping' => Bs.blue,
  'partial' => Bs.amber,
  'canceled' || 'cancelled' || 'refunded' => Bs.red,
  _ => Bs.amber,
};

String shortDate(dynamic ms) {
  if (ms is! num) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms.toInt());
  return '${d.day}/${d.month} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

/// Tham số trong link quyết định link trỏ tới đâu (giữ lại khi so trùng); tham số khác (mibextid, igsh, si, utm_…) là
/// mã theo dõi của app chia sẻ, bỏ đi.
const _keyParams = {'v', 'id', 'story_fbid', 'fbid', 'list'};

/// Khoá so trùng một link: bỏ http(s)://, www./m./web./mbasic., mã theo dõi, #…, dấu / cuối; giữ tham số định danh
/// (youtube.com/watch?v=…, facebook.com/profile.php?id=…). Trước đây dupOf bỏ hết phần ?… (mọi video YouTube
/// thành "cùng link") còn không bỏ www./m. (link m.facebook.com không thấy trùng với www.facebook.com).
String normLink(String l) => _norm(l);
final _norm = memoized((l) {
  var t = l.trim().replaceFirst(RegExp(r'#.*$'), '').replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');
  t = t.replaceFirst(RegExp(r'^(www|m|web|mbasic)\.', caseSensitive: false), '');
  final q = t.indexOf('?');
  var path = q < 0 ? t : t.substring(0, q);
  final keep = <String>[];
  if (q >= 0) {
    for (final kv in t.substring(q + 1).split('&')) {
      final k = kv.split('=').first.toLowerCase();
      if (_keyParams.contains(k)) keep.add(kv);
    }
    keep.sort();
  }
  path = path.replaceFirst(RegExp(r'/+$'), '');
  return (keep.isEmpty ? path : '$path?${keep.join('&')}').toLowerCase();
});

/// Như dupOf của PC: cùng link + máy chủ đã có trong báo giá đang làm, hoặc có đơn / báo giá trong 24 giờ. '' = không trùng.
String dupOf(Map l, {List<Map> cart = const [], required List<Map> orders, required List<Map> quotes}) {
  final key = '${normLink('${l['link'] ?? ''}')}|${l['serviceId']}', dayAgo = now() - 86400000;
  bool same(Map x, [dynamic sid]) => '${normLink('${x['link'] ?? ''}')}|${sid ?? x['serviceId']}' == key;
  if (cart.any((x) => !identical(x, l) && same(x))) return 'dòng khác trong báo giá này';
  for (final o in orders) {
    if (((o['at'] ?? 0) as num) > dayAgo && same(o, o['serviceId'] ?? (o['items'] as List?)?.firstOrNull?['serviceId'])) {
      return 'đơn #${o['providerOrderId'] ?? o['payCode'] ?? ''} lúc ${shortDate(o['at'])}';
    }
  }
  for (final q in quotes) {
    if (((q['at'] ?? 0) as num) > dayAgo && linesOf(q).any((x) => same(x))) return 'báo giá ${q['payCode']} lúc ${shortDate(q['at'])}';
  }
  return '';
}

// Khách báo đã chuyển: "ck rồi", "đã chuyển khoản", "bank r"… hoặc gửi ảnh (thường là ảnh chuyển khoản).
final _paidHint = RegExp(
  r'(^|[\s,.!])(đã |da |e |em )?(ck|chuyển khoản|chuyen khoan|chuyển rồi|chuyển r|chuyen roi|bank|gửi tiền|thanh toán)',
  caseSensitive: false,
);

/// Link khách gửi đã làm chưa: ('done', mã đơn) đã chạy Baostar, ('quote', mã TT) đang trong báo giá chưa chạy, ('', '') chưa làm.
(String, String) linkState(String link, {List<Map>? orders, List<Map>? quotes}) {
  final k = normLink(link);
  for (final o in orders ?? Cloud.items('orders')) {
    if (normLink('${o['link'] ?? ''}') == k) return ('done', '${o['providerOrderId'] ?? ''}');
  }
  for (final q in quotes ?? Cloud.items('quotes')) {
    for (final l in linesOf(q)) {
      if (normLink('${l['link'] ?? ''}') != k) continue;
      final id = '${l['providerOrderId'] ?? ''}';
      return id.isNotEmpty ? ('done', id) : ('quote', '${q['payCode'] ?? ''}');
    }
  }
  return ('', '');
}

/// Đơn đã chạy của link khách gửi: theo mã Baostar [ref] (từ linkState), không có thì theo link. null = chưa có đơn.
Map? orderOfLink(String link, String ref, {List<Map>? orders}) {
  final all = orders ?? Cloud.items('orders');
  if (ref.isNotEmpty) {
    for (final o in all) {
      if ('${o['providerOrderId'] ?? ''}' == ref) return o;
    }
  }
  final k = normLink(link);
  for (final o in all) {
    if (normLink('${o['link'] ?? ''}') == k) return o;
  }
  return null;
}

/// Tiến độ đơn (đã lên, tổng): đơn xong trọn = đủ; đang chạy cần Baostar trả "còn" (remains). null = chưa biết, hoặc gói VIP (không có tiến độ).
(int, int)? orderProgress(Map o) {
  if (isVipOrder(o)) return null;
  final qty = orderQty(o), rem = num.tryParse('${o['remains'] ?? ''}');
  if (qty <= 0) return null;
  final st = '${o['svcStatus'] ?? ''}'.toLowerCase();
  if (o['status'] == 'done' && st != 'partial') return (qty, qty);
  if (rem == null || o['status'] == 'cancelled') return null;
  return ((qty - rem).clamp(0, qty).toInt(), qty);
}

/// Đơn đặt trên Baostar quá 3 giờ mà chưa lên được 10%: "chờ lâu", nên nhờ Baostar kiểm tra. Đơn VIP theo tháng chạy rải ra nên không tính.
/// Quá 30 ngày máy chủ thôi theo dõi trạng thái nên cũng bỏ.
bool isStuck(Map o, [int? at]) {
  final age = (at ?? now()) - ((o['at'] ?? 0) as num), vip = '${o['displayName'] ?? ''}'.endsWith(' · VIP') || isVipOrder(o);
  if ('${o['providerOrderId'] ?? ''}'.isEmpty || const ['done', 'cancelled'].contains(o['status']) || _final.hasMatch('${o['svcStatus']}') || vip) return false;
  return age > 3 * 3600000 && age < 30 * 86400000 && (orderPercent(o) ?? 0) < 10;
}

/// Đơn chờ lâu chưa nhờ Baostar hỗ trợ trong 24 giờ qua (supportAt).
List<Map> needSupport(List<Map> orders, [int? at]) => [
  for (final o in orders)
    if (isStuck(o, at) && (at ?? now()) - ((o['supportAt'] ?? 0) as num) > 86400000) o,
];

/// Nội dung gửi hỗ trợ Baostar: mỗi đơn mã, máy chủ, link, số lượng, tiến độ (không có tên khách, giá bán).
String supportText(List<Map> orders) => [
  orders.any((o) => isStuck(o)) ? 'Nhờ shop kiểm tra / đẩy nhanh giúp ${orders.length > 1 ? '${orders.length} đơn' : 'đơn'} đang chờ lâu chưa chạy:' : 'Nhờ shop kiểm tra giúp đơn:',
  for (final o in orders)
    '#${o['providerOrderId']} · máy chủ ${o['serviceId'] ?? '?'} · ${o['link'] ?? ''} · SL ${orderQty(o)} · trạng thái ${o['svcStatus'] ?? '?'}'
        '${o['startCount'] != null ? ' · bắt đầu ${o['startCount']}' : ''}${o['remains'] != null ? ' · còn ${o['remains']}' : ''} · đặt lúc ${shortDate(o['at'])}',
  'Nhờ shop xử lý sớm giúp, cảm ơn!',
].join('\n');

/// Mở trang Hỗ trợ Baostar cho các đơn; Văn báo đã gửi thì ghi giờ gửi (supportAt).
/// [text] = nội dung riêng (vd các bài VIP thiếu like). Trả true khi Văn báo đã gửi.
Future<bool> askSupport(BuildContext context, List<Map> orders, {String? text}) async {
  if (!await openBaostarSupport(context, text ?? supportText(orders))) return false;
  final at = now();
  // Máy chủ có thể đã cập nhật trạng thái trong lúc đó: ghi trên bản mới nhất.
  final fresh = await freshOrders(orders);
  for (final o in {...orders, ...fresh}) {
    o['supportAt'] = at;
  }
  await Cloud.saveList('orders', upsert: fresh);
  return true;
}

/// Tên trạng thái đơn ngắn gọn cho khung chat: Chờ chạy / Đang chạy / Xong / Chạy một phần / Đã huỷ / Hoàn tiền.
String orderStatusName(Map o) {
  if (vipStatus(o) case final v?) return v;
  final st = '${o['svcStatus'] ?? ''}'.toLowerCase();
  return switch (o['status']) {
    'done' => st == 'partial' ? 'Chạy một phần' : 'Xong',
    'cancelled' => st == 'refunded' ? 'Hoàn tiền' : 'Đã huỷ',
    'shipping' => 'Đang chạy',
    _ => 'Chờ chạy',
  };
}

/// Phần trăm đã lên (0–100), null khi chưa biết.
int? orderPercent(Map o) {
  final p = orderProgress(o);
  return p == null || p.$2 == 0 ? null : (p.$1 * 100 / p.$2).floor();
}

/// Nhãn ngắn trạng thái + tiến độ đơn: "Đang chạy · 23%", "Xong", "Chờ chạy"…
String orderProgressLabel(Map o) {
  final pct = orderPercent(o);
  return o['status'] == 'shipping' && pct != null ? '${orderStatusName(o)} · $pct%' : orderStatusName(o);
}

/// Màu chữ trạng thái (đậm, đọc rõ trên nền nhạt orderProgressSoft).
Color orderProgressColor(Map o) => switch (o['status']) {
  'done' => '${o['svcStatus'] ?? ''}'.toLowerCase() == 'partial' ? Bs.amberDark : Bs.greenDark,
  'cancelled' => Bs.red,
  'shipping' => Bs.blueDark,
  _ => Bs.amberDark,
};

/// Nền nhạt của nhãn trạng thái.
Color orderProgressSoft(Map o) => switch (o['status']) {
  'done' => '${o['svcStatus'] ?? ''}'.toLowerCase() == 'partial' ? Bs.amberSoft : Bs.greenSoft,
  'cancelled' => Bs.redSoft,
  'shipping' => Bs.blueSoft,
  _ => Bs.amberSoft,
};

/// Màu thanh tiến độ (tươi hơn màu chữ).
Color orderBarColor(Map o) => switch (o['status']) {
  'done' => '${o['svcStatus'] ?? ''}'.toLowerCase() == 'partial' ? Bs.amber : Bs.green,
  'cancelled' => Bs.red,
  'shipping' => Bs.blue,
  _ => Bs.amber,
};

/// Nhãn trạng thái đơn: chấm màu + chữ trên nền nhạt cùng màu.
Widget orderStatusPill(Map o, {String? text, double fontSize = 12}) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
  decoration: BoxDecoration(color: orderProgressSoft(o), borderRadius: BorderRadius.circular(20)),
  child: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(color: orderBarColor(o), shape: BoxShape.circle),
      ),
      const SizedBox(width: 5),
      Text(
        text ?? orderStatusName(o),
        style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w700, color: orderProgressColor(o)),
      ),
    ],
  ),
);

/// Thẻ tiến độ một đơn trong khung chat: logo nền tảng, tên dịch vụ, mã đơn, trạng thái, thanh tiến độ + số đã lên.
class OrderProgressCard extends StatelessWidget {
  final Map o;
  final VoidCallback? onTap;
  const OrderProgressCard(this.o, {super.key, this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = orderProgress(o), pct = orderPercent(o), qty = orderQty(o), vip = isVipOrder(o), end = vip ? vipEndOf(o) : 0;
    final service = '${o['displayName'] ?? o['serviceName'] ?? (o['items'] as List?)?.firstOrNull?['name'] ?? 'Đơn'}';
    final id = o['providerOrderId'] != null ? '#${o['providerOrderId']}' : '';
    // Gọn 2 dòng: [logo] tên · #mã ........ [trạng thái] / thanh tiến độ ..... 508/1.000 · 50%
    final figs = p != null ? '${count(p.$1)}/${count(p.$2)}${pct != null ? ' · $pct%' : ''}' : count(qty);
    return Material(
      color: Bs.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: Bs.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 10, 7),
          child: Row(
            children: [
              platformLogo('$service ${o['serviceName'] ?? ''} ${o['link'] ?? ''}', size: 30),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        // Tên dịch vụ ưu tiên hiện đủ; thiếu chỗ thì mã đơn co lại trước.
                        Expanded(
                          child: Text.rich(
                            TextSpan(
                              text: service,
                              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Bs.text),
                              children: [
                                if (id.isNotEmpty)
                                  TextSpan(
                                    text: '  $id',
                                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w400, color: Bs.text3),
                                  ),
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 6),
                        orderStatusPill(o, fontSize: 11),
                      ],
                    ),
                    const SizedBox(height: 5),
                    // Gói VIP không có thanh tiến độ: ghi số like mỗi bài mới và hạn gói.
                    if (vip)
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${vipQty(o)}${end > 0 ? ' · đến ${shortDate(end).split(' ').first}' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Bs.text2),
                            ),
                          ),
                          if (isVipLike(o)) VipPostsNote(o),
                        ],
                      )
                    else Row(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: LinearProgressIndicator(
                              minHeight: 5,
                              // Chưa biết đã lên bao nhiêu: chờ chạy để trống, đang chạy chạy vạch động.
                              value: p != null ? (p.$2 == 0 ? 0 : p.$1 / p.$2) : (o['status'] == 'shipping' ? null : 0),
                              color: orderBarColor(o),
                              backgroundColor: Bs.divider,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          figs,
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: orderProgressColor(o)),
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
    );
  }
}

/// Đơn của khách nên hiện tiến độ trong khung chat: đang chờ / đang chạy (tạo trong 7 ngày), hoặc vừa xong / huỷ trong 24 giờ.
List<Map> trackedOrders(Conversation c, {List<Map>? orders, int? at}) {
  final t = at ?? now(), day = t - 86400000, week = t - 7 * 86400000;
  return customerHistory(c.customerId, crmKey(c.page.id, c.customerName), quotes: const [], orders: orders ?? Cloud.items('orders'))
      .where((o) {
        if (o['warrantyFor'] != null) return false;
        if (vipLive(o)) return true; // gói tháng: còn hạn thì vẫn theo dõi từng bài
        final created = ((o['at'] ?? 0) as num), ended = ((o['completedAt'] ?? 0) as num);
        return ['new', 'shipping'].contains(o['status'] ?? 'new') ? created > week : (ended > 0 ? ended : created) > day;
      })
      .take(10)
      .toList();
}

/// Thứ tự đơn trong khung chat: đang chạy trước, rồi chờ chạy, rồi đơn đã xong / huỷ (giữ thứ tự mới nhất trước trong mỗi nhóm).
/// Đơn đầu là đơn đại diện hiện khi thu gọn.
List<Map> leadFirst(List<Map> os) {
  int rank(Map o) => switch (o['status'] ?? 'new') {
    'shipping' => 0,
    'new' => 1,
    _ => 2,
  };
  final idx = {for (final (i, o) in os.indexed) identityHashCode(o): i};
  return [...os]..sort((a, b) {
    final r = rank(a).compareTo(rank(b));
    return r != 0 ? r : idx[identityHashCode(a)]!.compareTo(idx[identityHashCode(b)]!);
  });
}

/// Hỏi Baostar trạng thái các đơn chưa xong (như nút cập nhật ở tab Đơn hàng): đơn vừa xong thì báo khách, rồi lưu lên máy chủ.
/// Trả số đơn đã đổi.
Future<int> syncOrderStatus(List<Map> orders) async {
  final todo = orders.where((o) => o['providerOrderId'] != null && !_final.hasMatch('${o['svcStatus']}')).toList();
  if (todo.isEmpty) return 0;
  final b = await BaostarStore.load();
  // Lấy bản mới nhất trên máy chủ trước: máy chủ bot có thể đã báo khách đơn xong (không nhắn lần 2).
  final (:changed, failed: _, error: err) = await askStatuses(b, (await freshOrders(todo)).take(10).toList());
  if (changed.isEmpty && err != null) throw err;
  if (changed.isEmpty) return 0;
  await tellDoneOrders(changed).catchError((_) => 0);
  await Cloud.saveList('orders', upsert: changed);
  return changed.length;
}

/// Báo giá chưa tạo đơn của khách trong hội thoại (mới nhất trước).
List<Map> openQuotesOf(Conversation c) => customerHistory(
  c.customerId,
  crmKey(c.page.id, c.customerName),
  quotes: Cloud.items('quotes'),
  orders: const [],
).where((q) => ['quote', 'paid'].contains(q['state'] ?? 'quote')).toList();

/// Khách có vẻ đã chuyển khoản sau khi nhận báo giá: nhắn "ck rồi"… hoặc gửi ảnh (không tính nhãn dán). Chỉ là gợi ý, Văn vẫn xác nhận tay.
bool customerSaysPaid(Map quote, Iterable<Message> fromCustomer) {
  final t = ((quote['sentAt'] ?? quote['at'] ?? 0) as num).toInt();
  return fromCustomer.any((m) => m.at.millisecondsSinceEpoch >= t && (m.images.any((u) => !isSticker(u)) || _paidHint.hasMatch(m.text)));
}

Future<bool> confirm(BuildContext context, String title, String body) async =>
    await bsDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Không')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Đồng ý')),
        ],
      ),
    ) ==
    true;

/// Đổi số lượng một dòng báo giá: giá bán và giá gốc tính lại theo đơn giá cũ của dòng.
Map withQty(Map l, int q) {
  final old = (l['qty'] as num?) ?? 0;
  num scale(String k) => old > 0 ? (((l[k] ?? 0) as num) * q / old).round() : (l[k] ?? 0) as num;
  return {...l, 'qty': q, 'sell': scale('sell'), 'cost': scale('cost')};
}

/// Kết quả khi mở từ hội thoại: báo giá cần gửi cho khách, hoặc mã đơn vừa tạo.
class OrderResult {
  final Map? quote;
  final String? orderId, error, note;
  OrderResult({this.quote, this.orderId, this.error, this.note});
}

/// Giờ hẹn lên đơn của báo giá (ms), 0 = không hẹn. Máy chủ tự tạo đơn Baostar khi tới giờ (báo giá đã thu tiền).
int scheduleOf(Map q) => ((q['scheduleAt'] ?? 0) as num).toInt();
bool scheduledLater(Map q) => scheduleOf(q) > now();

/// "21:30 hôm nay" / "08:00 ngày mai" / "08:00 20/12".
String whenText(int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms), d = DateTime.now();
  final days = DateTime(t.year, t.month, t.day).difference(DateTime(d.year, d.month, d.day)).inDays;
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(t.hour)}:${two(t.minute)} ${days == 0
      ? 'hôm nay'
      : days == 1
      ? 'ngày mai'
      : '${two(t.day)}/${two(t.month)}'}';
}

/// Nền tảng của dịch vụ (đoán theo tên/nhóm) + logo, để chọn dịch vụ bằng mắt.
const platforms = [
  ('Facebook', 'facebook.com', r'facebook|\bfb\b|fanpage'),
  ('Instagram', 'instagram.com', r'instagram|\big\b'),
  ('TikTok', 'tiktok.com', r'tiktok|tik tok'),
  ('YouTube', 'youtube.com', r'youtu|\byt\b'),
  ('Shopee', 'shopee.vn', r'shopee'),
  ('Threads', 'threads.net', r'threads'),
  ('Telegram', 'telegram.org', r'telegram'),
  ('X', 'x.com', r'twitter|\bx\.com'),
  ('Google', 'google.com', r'google|map'),
];
(String, String)? platformOf(String text) => _platform(text);
final _platform = memoized<(String, String)?>((text) {
  for (final (name, domain, re) in platforms) {
    if (RegExp(re, caseSensitive: false).hasMatch(text)) return (name, domain);
  }
  return null;
});

Widget platformLogo(String text, {double size = 28}) {
  final p = platformOf(text);
  return ClipRRect(
    borderRadius: BorderRadius.circular(size / 4),
    child: p == null
        ? Container(
            width: size,
            height: size,
            color: Bs.bg,
            child: Icon(Icons.bolt, size: size * .7, color: Bs.text2),
          )
        : Image.network(
            'https://www.google.com/s2/favicons?domain=${p.$2}&sz=64',
            width: size,
            height: size,
            errorBuilder: (_, _, _) => CircleAvatar(radius: size / 2, child: Text(p.$1[0])),
          ),
  );
}

String count(num v) => money(v).replaceAll('đ', '');

/// Giá bán gợi ý mỗi đơn vị cho máy chủ lẻ, như PC: bảng giá đã đặt › gốc × (1 + lãi% mặc định 600), làm tròn lên 10.000/1.000.
num unitPriceOf(SmmService s) {
  final cfg = Cloud.part('svc'), set = num.tryParse('${(cfg['prices'] as Map?)?[s.id] ?? ''}');
  if (set != null) return set;
  final k = num.tryParse('${cfg['markup'] ?? ''}') ?? 600;
  return s.rate > 0 ? (s.rate * (1 + k / 100) / 10000).ceil() * 10000 / 1000 : 0;
}

/// Tin báo khách khi đơn đã chạy: từng dịch vụ (số lượng, mã đơn), link, số tiền đã nhận, mã thanh toán.
/// ids: mã đơn Baostar theo thứ tự dòng của báo giá (thiếu thì chỉ liệt kê mã).
String orderDoneText(Map q, List<String> ids) {
  final ls = linesOf(q), links = {for (final l in ls) '${l['link'] ?? ''}'}..remove('');
  final paid = ((q['paidAmount'] ?? 0) as num) > 0 ? q['paidAmount'] as num : ((q['sell'] ?? 0) as num);
  final all = allVip(q), vips = [for (final l in ls) all || isVipOrder(l)];
  final rows = [
    for (var i = 0; i < ls.length; i++)
      '• ${custLabel(ls[i])} · ${vips[i] ? vipFull(ls[i]) : count((ls[i]['qty'] ?? 0) as num)}'
          '${ids.length == ls.length ? ' · đơn #${ids[i]}' : ''}${links.length > 1 ? '\n   ${ls[i]['link']}' : ''}',
  ];
  return [
    'Dạ shop đã lên đơn cho mình rồi ạ ✅',
    ...rows,
    if (ids.length != ls.length) 'Mã đơn: ${ids.map((i) => '#$i').join(', ')}',
    if (links.length == 1) '🔗 ${links.first}',
    ...uidRows(ls),
    if (paid > 0) '💰 Đã nhận: ${money(paid)}${'${q['payCode'] ?? ''}'.isNotEmpty ? ' (mã ${q['payCode']})' : ''}',
    if (all) '⏳ Gói đang được kích hoạt. Từ giờ mình $vipHow' else '⏳ Đơn đang chạy, thường bắt đầu sau vài phút. Chạy xong shop báo mình nhé ❤️',
    if (!all && vips.contains(true)) '📌 Riêng gói VIP: mình $vipHow',
  ].join('\n');
}

/// [orderDoneText] kèm UID của link (báo giá của bot / PC chưa có sẵn UID).
Future<String> orderDoneMsg(Map q, List<String> ids) async {
  final ls = linesOf(q);
  await loadUids(ls);
  return orderDoneText({...q, 'lines': ls}, ids);
}

/// Gửi tin cho khách của báo giá (theo Page + PSID lưu trong báo giá). Không có khách/Page → bỏ qua, trả false.
/// Sau tin chữ, ảnh vé gửi ở nền ([kind] + [orders]; mặc định "đã nhận tiền" của báo giá), không bắt màn hình chờ.
Future<bool> tellQuoteCustomer(Map q, String text, {TicketKind kind = TicketKind.paid, List<Map>? orders, List<String> ids = const []}) async {
  final page = session.pageById('${q['pageKey'] ?? ''}'), psid = '${q['psid'] ?? ''}';
  if (page == null || psid.isEmpty) return false;
  await sendToPsid(page, psid, text);
  unawaited(sendOrderTicket(page, psid, kind, orders ?? [q], ids: ids));
  return true;
}

/// Tin hoàn thành gộp các đơn của 1 khách (như doneMessage của máy chủ).
String doneGroupText(List<Map> g) {
  if (g.length == 1) return orderStatusMsg(g.first);
  return [
    'Dạ đơn của mình đã HOÀN THÀNH hết rồi ạ ✅',
    for (final o in g) '• ${custLabel(o)} · +${count(orderQty(o))}${'${o['link'] ?? ''}'.isNotEmpty ? ' · ${o['link']}' : ''}',
    '',
    'Mình kiểm tra giúp shop nha. Cảm ơn mình đã tin tưởng và ủng hộ shop ạ 🙏❤️',
  ].join('\n');
}

/// Cập nhật trạng thái tay mà đơn vừa xong: nhắn khách ngay (gộp theo khách) và ghi doneSentAt để máy chủ không báo lại.
/// send: gửi tin (mặc định tellQuoteCustomer), tách ra để test. Trả số đơn đã báo.
/// Bản mới nhất trong kho của các đơn [orders] (theo id); tải kho lỗi thì giữ bản đang có.
Future<List<Map>> freshOrders(List<Map> orders) async {
  if (Cloud.token == null || orders.isEmpty) return orders;
  try {
    await Cloud.load(Cloud.token!);
  } catch (_) {
    return orders;
  }
  final byId = {for (final o in Cloud.items('orders')) '${o['id']}': o};
  return [for (final o in orders) byId['${o['id']}'] ?? o];
}

Future<int> tellDoneOrders(List<Map> orders, {Map<String, String> psids = const {}, Future<bool> Function(Map o, String text)? send}) async {
  final groups = <String, List<Map>>{};
  for (final o in orders) {
    // Đơn chạy thiếu, gói VIP: không tự nhắn "hoàn thành" (máy chủ cũng vậy), chủ shop xem rồi nhắn tay.
    if (o['status'] != 'done' || isPartial(o) || isVipOrder(o) || ((o['doneSentAt'] ?? 0) as num) > 0 || o['warrantyFor'] != null) continue;
    final psid = '${o['psid'] ?? ''}'.isNotEmpty ? '${o['psid']}' : psids['${o['customerKey'] ?? ''}'] ?? '';
    if (psid.isEmpty) continue;
    groups.putIfAbsent('${o['pageKey']}|$psid', () => []).add({...o, 'psid': psid});
  }
  var n = 0;
  for (final g in groups.values) {
    try {
      final text = doneGroupText(g);
      if (!await (send?.call(g.first, text) ?? tellQuoteCustomer(g.first, text, kind: TicketKind.done, orders: g))) continue;
    } catch (_) {
      continue; // quá 24 giờ / lỗi gửi: để máy chủ chờ khách nhắn lại
    }
    final ids = {for (final o in g) o['id']}, t = DateTime.now().millisecondsSinceEpoch;
    for (final o in orders.where((o) => ids.contains(o['id']))) {
      o['doneSentAt'] = t;
      o['doneWaitAt'] = 0;
      n++;
    }
  }
  return n;
}

// ── Nhắc khách gia hạn gói VIP (Văn chọn 02/01/2027: trước hạn 1 ngày), kèm báo giá + ảnh QR như Tạo đơn. ──
const renewBefore = Duration(days: 1), renewGiveUp = Duration(days: 7); // khách im quá 7 ngày sau hạn: thôi nhắc

/// Khách đã mua gói VIP mới cùng link sau gói này (đã gia hạn rồi, không nhắc nữa).
bool vipRenewed(Map o, List<Map> orders) => orders.any(
  (x) =>
      !identical(x, o) &&
      x['id'] != o['id'] &&
      '${x['psid'] ?? ''}' == '${o['psid'] ?? ''}' &&
      '${x['link'] ?? ''}' == '${o['link'] ?? ''}' &&
      isVipOrder(x) &&
      x['status'] != 'cancelled' &&
      ((x['at'] ?? 0) as num) > ((o['at'] ?? 0) as num),
);

/// Gói VIP tới lúc nhắc gia hạn ([at], mặc định bây giờ), gộp theo khách + lần mua (đơn tách cảm xúc chung mã CK).
List<List<Map>> vipRenewDue(List<Map> orders, {int? at}) {
  final t = at ?? now(), groups = <String, List<Map>>{};
  for (final o in orders) {
    final end = vipEndOf(o), psid = '${o['psid'] ?? ''}';
    if (!isVipOrder(o) || o['status'] == 'cancelled' || isOwnOrder(o) || o['warrantyFor'] != null || psid.isEmpty || end == 0) continue;
    if (((o['renewAskAt'] ?? 0) as num) > 0 || t < end - renewBefore.inMilliseconds || t > end + renewGiveUp.inMilliseconds) continue;
    if (vipRenewed(o, orders)) continue;
    groups.putIfAbsent('${o['pageKey']}|$psid|${'${o['payCode'] ?? ''}'.isEmpty ? o['id'] : o['payCode']}', () => []).add(o);
  }
  return groups.values.toList();
}

/// Báo giá gia hạn: đúng dịch vụ, số lượng, link, giá bán của gói trước.
Map<String, dynamic> renewQuote(List<Map> g, FbPage page) {
  final o = g.first;
  final lines = [
    for (final (i, x) in g.indexed)
      {
        'id': 'l${i + 1}',
        'serviceId': x['serviceId'],
        'serviceName': x['serviceName'],
        'displayName': x['displayName'],
        'qty': orderQty(x),
        'sell': orderSell(x),
        'cost': orderCost(x),
        'link': x['link'],
        'comments': x['comments'] ?? '',
      },
  ];
  final c = Conversation(page, '', '', '${o['psid']}', '${(o['customer'] as Map?)?['name'] ?? ''}', DateTime.now(), 0);
  return newQuote(lines, c)..['renewOf'] = [for (final x in g) x['id']];
}

/// Câu mở đầu tin nhắc, đứng trước báo giá.
String renewHead(List<Map> g, {int? at}) {
  final o = g.first, end = vipEndOf(o), m = vipMonths(o), day = shortDate(end).split(' ').first;
  final when = end < (at ?? now()) ? 'đã hết hạn ngày $day' : 'sẽ hết hạn ngày $day';
  final link = '${o['link'] ?? ''}'.isEmpty ? '' : '\n🔗 ${o['link']}';
  return 'Dạ gói ${custLabel(o)} của mình $when ạ ⏰$link\n'
      'Mình muốn gia hạn thêm${m > 0 ? ' $m tháng' : ''} thì chuyển khoản theo báo giá dưới đây nhé ❤️\n\n';
}

/// Gửi khách tin nhắc gia hạn + báo giá + ảnh QR, lưu báo giá (chuyển khoản là tự lên gói mới) và ghi renewAskAt lên các đơn.
/// Lỗi gửi (quá 24 giờ…) thì bỏ báo giá, ném lỗi: lần sau khách nhắn lại thì gửi.
Future<Map> sendVipRenew(Conversation c, List<Map> g) async {
  final q = renewQuote(g, c.page)..['sentAt'] = now();
  await Cloud.saveList('quotes', upsert: [q]); // lưu trước: khách chuyển ngay thì vẫn khớp được mã CK
  try {
    await sendQuoteText(c, q, head: renewHead(g));
  } catch (_) {
    await Cloud.saveList('quotes', remove: ['${q['id']}']).catchError((_) {});
    rethrow;
  }
  final t = now();
  for (final o in g) {
    o['renewAskAt'] = t;
  }
  await Cloud.saveList('orders', upsert: g).catchError((_) {});
  try {
    await sendQuoteTicket(c, q); // tin chữ đã có đủ STK + mã CK: ảnh lỗi thì thôi
  } catch (_) {}
  return q;
}

/// Tự nhắc các gói tới hạn (app đang mở). [conv] tìm hội thoại của khách; khách im quá 24 giờ thì chờ khách nhắn lại.
/// Trả số khách đã nhắc.
Future<int> autoVipRenew(List<Map> orders, Conversation? Function(String pageKey, String psid) conv, {int? at}) async {
  if ('${invoice['acc'] ?? ''}'.isEmpty) return 0; // chưa có tài khoản ngân hàng: không có QR
  var n = 0;
  for (final g in vipRenewDue(orders, at: at)) {
    final c = conv('${g.first['pageKey']}', '${g.first['psid']}'), last = c?.lastCustomer;
    if (c == null || last == null || (at ?? now()) - last.millisecondsSinceEpoch > 23 * 3600000) continue;
    try {
      await sendVipRenew(c, g);
      n++;
    } catch (_) {}
  }
  return n;
}

// ── Cảm xúc (like/love/care…) như PC: máy chủ gốc + máy chủ con theo cảm xúc (id → parent, child),
// lấy từ kho chung phần 'svcweb' (app Windows đọc web), thiếu thì đoán theo tên máy chủ API ("<tên gốc> Love"). ──
final _reaction = RegExp(r'^(like|love|care|haha|wow|sad|angry|thương thương|tim|thả tim)$', caseSensitive: false);
const rxWeight = {'like': 50, 'love': 25, 'care': 10, 'haha': 8, 'wow': 4, 'sad': 2, 'angry': 1, 'tim': 25, 'thả tim': 25, 'thương thương': 10};

typedef SvcTree = Map<String, (String, String)>; // id → (parent, child)
SvcTree treeOf(Map part) => {
  for (final r in (part['list'] as List? ?? []).whereType<Map>()) '${r['id']}': ('${r['parent'] ?? ''}', '${r['child'] ?? ''}'),
};

final _childName = RegExp(
  r'^(.*\S)\s*(?:[-|:]\s*|\(\s*|\s)(like|love|care|haha|wow|sad|angry|thương thương|tim|thả tim)\s*\)?$',
  caseSensitive: false,
);

/// Tách đuôi cảm xúc khỏi tên máy chủ: "FB Tây - Love" → ("FB Tây", "Love"); không có đuôi → null.
final _childOf = memoized<(String, String)?>((name) {
  final m = _childName.firstMatch(name.trim());
  return m == null ? null : (m[1]!.replaceAll(RegExp(r'[\s|:\-(]+$'), ''), m[2]!);
});

/// Nhóm cảm xúc: kho chung trước; máy chủ chưa có trong kho thì ghép theo tên: "X (Love)" / "X - Love" là con của "X".
SvcTree svcTreeOf(List<SmmService> all, Map part) {
  final t = treeOf(part);
  final byName = {
    for (final s in all)
      if (!t.containsKey(s.id)) s.name.trim().toLowerCase(): s,
  };
  for (final s in all) {
    if (t.containsKey(s.id)) continue;
    final m = _childOf(s.name);
    final root = m == null ? null : byName[m.$1.toLowerCase()];
    if (root != null && root.id != s.id) {
      t[s.id] = (root.id, m!.$2);
      t.putIfAbsent(root.id, () => ('', ''));
    }
  }
  // Không có máy chủ gốc (chỉ có "X (like)", "X (love)"…): gộp các máy chủ cùng tên gốc, lấy bản like (hoặc bản đầu) làm gốc.
  final orphans = <String, List<(SmmService, String)>>{};
  for (final s in all) {
    if (t.containsKey(s.id)) continue;
    final m = _childOf(s.name);
    if (m != null) (orphans[m.$1.toLowerCase()] ??= []).add((s, m.$2));
  }
  for (final g in orphans.values.where((g) => g.length > 1)) {
    final h = g.firstWhere((x) => x.$2.toLowerCase() == 'like', orElse: () => g.first);
    t[h.$1.id] = ('', h.$2);
    for (final x in g.where((x) => x != h)) {
      t[x.$1.id] = (h.$1.id, x.$2);
    }
  }
  return t;
}

/// Tách dòng [want] theo họ cảm xúc của máy chủ (chia tự nhiên, tiền chia theo số lượng, dòng cuối nhận phần lẻ).
/// Máy chủ không có cảm xúc / phần chia dưới mức tối thiểu → giữ nguyên dòng. Dòng đã xét đánh dấu reaction ('' = không tách).
List<Map> splitRxLines(List<Map> lines, List<SmmService> all, SvcTree t, {required bool Function(Map) want}) => [
  for (final l in lines)
    ...() {
      if (!want(l)) return [l];
      final s = all.where((x) => x.id == '${l['serviceId']}').firstOrNull,
          q = ((l['qty'] ?? 0) as num).toInt(),
          sell = ((l['sell'] ?? 0) as num).toInt();
      final fam = s == null ? <SmmService>[] : reactionFamily(all, s, t);
      final ps = splitReactions(fam, q, true, t);
      if (ps.length < 2 || ps.any((p) => p.$2 < p.$1.min))
        return [
          {...l, 'reaction': ''},
        ];
      final shares = [for (final (_, k) in ps) (sell * k / q).round()];
      shares[shares.length - 1] = sell - shares.take(shares.length - 1).fold<int>(0, (a, b) => a + b);
      return [
        for (var i = 0; i < ps.length; i++)
          {
            ...l,
            'id': '${l['id']}-$i',
            'serviceId': ps[i].$1.id,
            'serviceName': ps[i].$1.name,
            'qty': ps[i].$2,
            'sell': shares[i],
            'cost': ps[i].$1.cost(ps[i].$2).round(),
            'reaction': rxLabel(ps[i].$1, t),
            'displayName': '${l['displayName']} (${rxLabel(ps[i].$1, t)})',
          },
      ];
    }(),
];

/// Họ cảm xúc của máy chủ (gốc + con), như reactionFamily của PC; không phải họ cảm xúc → [].
List<SmmService> reactionFamily(List<SmmService> all, SmmService s, SvcTree t) {
  final rootId = (t[s.id]?.$1 ?? '').isNotEmpty ? t[s.id]!.$1 : s.id;
  final root = all.where((x) => x.id == rootId).firstOrNull;
  if (root == null) return [];
  final fam = [root, ...all.where((x) => t[x.id]?.$1 == rootId)];
  final rc = t[root.id]?.$2 ?? '';
  return fam.length > 1 && (rc.isEmpty || _reaction.hasMatch(rc)) && fam.skip(1).every((x) => _reaction.hasMatch(t[x.id]?.$2 ?? '')) ? fam : [];
}

/// Tên hiển thị của máy chủ ở bước chọn: máy chủ gốc có cảm xúc thì bỏ đuôi "(like)" / "- love".
String svcTitle(SmmService s, SvcTree t) {
  if (childCount(t, s.id) == 0) return s.name.trim();
  return _childOf(s.name)?.$1 ?? s.name.trim();
}

/// Số máy chủ con (cảm xúc) của máy chủ [id]. Đếm một lần cho mỗi bảng nhóm (mỗi dòng ở bước chọn dịch vụ đều hỏi).
int childCount(SvcTree t, String id) => (_kids[t] ??= () {
  final n = <String, int>{};
  for (final v in t.values) {
    n[v.$1] = (n[v.$1] ?? 0) + 1;
  }
  return n;
}())[id] ?? 0;
final _kids = Expando<Map<String, int>>();

/// Máy chủ hay dùng: đếm theo đơn + báo giá (chung với PC), nhiều nhất trước.
List<String> usedServiceIds(List<Map> orders, List<Map> quotes, SvcTree t) {
  final n = <String, int>{};
  void add(Object? id) {
    final k = '${id ?? ''}', root = (t[k]?.$1 ?? '').isNotEmpty ? t[k]!.$1 : k;
    if (root.isNotEmpty) n[root] = (n[root] ?? 0) + 1;
  }

  for (final o in orders) {
    add(o['serviceId']);
  }
  for (final q in quotes) {
    for (final l in linesOf(q)) {
      add(l['serviceId']);
    }
  }
  return (n.keys.toList()..sort((a, b) => n[b]!.compareTo(n[a]!)));
}

/// Biểu tượng cảm xúc như Facebook; máy chủ gốc không ghi cảm xúc = Like. Không nhận ra → null (hiện chữ).
const rxEmoji = {
  'like': '👍',
  'mặc định': '👍',
  'love': '❤️',
  'tim': '❤️',
  'thả tim': '❤️',
  'care': '🥰',
  'thương thương': '🥰',
  'haha': '😆',
  'wow': '😮',
  'sad': '😢',
  'angry': '😡',
};
String? rxIcon(SmmService x, SvcTree t) => rxEmoji[rxLabel(x, t).toLowerCase()];

String rxLabel(SmmService x, SvcTree t) => (t[x.id]?.$2 ?? '').isEmpty ? 'Mặc định' : t[x.id]!.$2;

/// Chia số lượng cho các cảm xúc đã chọn: tự nhiên (Like nhiều nhất…) hoặc chia đều; phần dư chia lần lượt, như PC.
List<(SmmService, int)> splitReactions(List<SmmService> picked, int qty, bool natural, SvcTree t) {
  if (picked.isEmpty) return [];
  final w = [for (final x in picked) natural ? rxWeight[rxLabel(x, t).toLowerCase()] ?? 5 : 1];
  final total = w.fold<int>(0, (a, b) => a + b);
  final ks = [for (var i = 0; i < picked.length; i++) qty * w[i] ~/ total];
  var rest = qty - ks.fold<int>(0, (a, b) => a + b);
  for (var i = 0; rest > 0; i = (i + 1) % ks.length, rest--) {
    ks[i]++;
  }
  return [for (var i = 0; i < picked.length; i++) (picked[i], ks[i])];
}

class NewOrderScreen extends StatefulWidget {
  final Conversation? conv; // mở từ hội thoại
  final String link;
  final List<String> links; // link khách đã gửi trong hội thoại, mới nhất trước
  final List<String> batch; // link khách gửi trong lượt nhắn gần nhất (cũ trước): điền sẵn mỗi link 1 dòng
  final List<String> asks; // tin khách gần đây (mới nhất trước): đoán dịch vụ + số lượng để điền sẵn
  final bool pickOnly; // chỉ chọn máy chủ (vd Bảng giá bán): chạm máy chủ là trả về SmmService, không tạo đơn
  final String? platform; // lọc sẵn theo nền tảng này
  final bool own; // lên đơn cho tài sản của mình (Page / bài viết): không giá bán, không khách, nhiều link mỗi dòng 1 link
  final FbPage? ownPage; // Page của tài sản (null = nhiều Page)
  const NewOrderScreen({
    super.key,
    this.conv,
    this.link = '',
    this.links = const [],
    this.batch = const [],
    this.asks = const [],
    this.pickOnly = false,
    this.platform,
    this.own = false,
    this.ownPage,
  });
  @override
  State<NewOrderScreen> createState() => _NewOrderScreenState();
}

Widget _pill(String text, Color color) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
  decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(10)),
  child: Text(
    text,
    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
  ),
);

String _shortLink(String l) => l.replaceFirst(RegExp(r'^https?://(www\.|m\.)?'), '');

class _NewOrderScreenState extends State<NewOrderScreen> {
  List<SmmService> all = [];
  SmmService? svc;
  final cart = <Map>[]; // dòng đã thêm vào báo giá (nhiều link / dịch vụ như PC)
  Conversation? cust;
  SvcTree tree = {};
  List<SmmService> fam = []; // họ cảm xúc của dịch vụ đang chọn
  Set<String> rx = {}; // cảm xúc đã chọn
  bool rxNatural = true;
  DateTime? schedAt; // hẹn giờ lên đơn (null = lên ngay)
  String profile = ''; // link nick Facebook của khách (nếu Facebook trả)
  final search = TextEditingController(), link = TextEditingController(), qty = TextEditingController(), comments = TextEditingController();
  final price = TextEditingController();
  bool priceTouched = false;
  bool more = false; // đã có dòng trong báo giá: ô nhập link lẻ thu gọn, bấm "Thêm link lẻ" mới mở
  String msg = '';
  String? platform;
  bool busy = false, uidBusy = false;

  @override
  void dispose() {
    for (final c in [search, link, qty, comments, price]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    link.text = widget.link;
    platform = platformOf(widget.platform ?? widget.link)?.$1; // nền tảng Baostar không có: vẫn hiện chip để bấm bỏ lọc (xem _picker)
    _setCustomer(widget.conv);
    if (!widget.pickOnly) _loadBalance();
    _loadServices().catchError((e) => mounted && all.isEmpty ? setState(() => msg = friendlyError(e)) : null);
  }

  /// Mỗi lần mở: hiện ngay danh sách máy chủ lần trước, đồng thời tải lại kho chung (giá, nhóm cảm xúc từ PC) và danh sách mới.
  /// Chỉ tự điền theo tin khách khi kho đã tải xong (giá, đơn cũ mới nhất); lỗi mạng kho thì dùng bản trên máy.
  Future<void> _loadServices() async {
    var ready = false;
    void show([List<SmmService>? list]) {
      if (!mounted) return;
      setState(() {
        if (list != null) {
          all = list;
          final byId = {for (final s in all) s.id: s};
          svc = byId[svc?.id] ?? svc;
          fam = [for (final s in fam) byId[s.id] ?? s];
        }
        tree = svcTreeOf(all, Cloud.part('svcweb'));
        if (ready) _autoFill();
      });
    }

    final vault = Cloud.load(session.token!).catchError((_) {}).then((_) {
      ready = true;
      show();
    });
    final b = await BaostarStore.load(), old = await cachedServices(b.key);
    if (old.isNotEmpty) show(old);
    final r = await Future.wait([freshServices(b), vault.then((_) => const <SmmService>[])]);
    show(r.first);
  }

  String filled = ''; // mô tả phần đã điền sẵn từ tin khách
  num? balVnd; // số dư Baostar quy ra đồng; null = đang tải / lỗi
  String balErr = '';
  bool balLoading = false;

  /// Số dư Baostar hiện ở thanh dưới, trước khi bấm tạo đơn.
  Future<void> _loadBalance() async {
    if (balLoading) return;
    setState(() => balLoading = true);
    try {
      final (b, cur) = await (await BaostarStore.load()).balanceInfo();
      if (mounted) {
        setState(() {
          balVnd = balanceVnd(b, cur);
          balErr = '';
        });
      }
    } catch (e) {
      if (mounted) setState(() => balErr = friendlyError(e));
    }
    if (mounted) setState(() => balLoading = false);
  }

  /// Mở từ hội thoại: đoán dịch vụ + số lượng khách nhắn, chọn sẵn máy chủ dùng lần trước (cùng loại + nền tảng),
  /// khách gửi nhiều link thì mỗi link 1 dòng trong báo giá. Không đoán được máy chủ thì chỉ lọc nền tảng như cũ.
  void _autoFill() {
    final c = widget.conv;
    if (c == null || all.isEmpty || svc != null) return;
    final (said, n) = parseAsk(widget.asks);
    final rows = _history();
    final psid = c.customerId, key = crmKey(c.page.id, c.customerName);
    final byId = {for (final s in all) s.id: s};
    // Máy chủ cho 1 nền tảng: dùng lần trước (cùng loại + nền tảng) hoặc tự chọn (khách không nói loại thì like bài viết).
    // Khách không nói loại: link trang cá nhân / kênh thì là theo dõi (không chọn like cho link trang cá nhân).
    (SmmService?, bool) serverFor(String l) {
      final p = platformOf(l)?.$1, kind = said ?? linkKind(l);
      final id = lastServerFor(rows, kind: kind, platform: p, psid: psid, key: key);
      final root = id == null ? null : ((tree[id]?.$1 ?? '').isNotEmpty ? tree[id]!.$1 : id);
      final guess = byId[root] ?? byId[id];
      return (
        guess ??
            suggestServer(
              all,
              tree,
              kind: kind ?? (p != null ? 'Like bài viết' : null),
              platform: p,
              qty: n,
              prices: Cloud.part('svc')['prices'] as Map? ?? const {},
            ),
        guess != null,
      );
    }

    final (s, used) = serverFor(link.text);
    if (s == null) return;
    if (n != null) qty.text = '$n'; // khách không nói số lượng: _pick lấy số lượng lần trước khách mua
    _pick(s);
    var added = 0;
    final names = <String>{};
    // Nhiều link (có thể khác nền tảng): mỗi link 1 dòng, máy chủ theo nền tảng của link đó; số lượng khách nói,
    // ngoài giới hạn máy chủ thì lấy mức gần nhất. Tự điền chỉ chạy 1 lần lúc mở, Văn sửa sau đó thì giữ nguyên.
    if (widget.batch.length > 1) {
      for (final l in widget.batch) {
        final x = serverFor(l).$1;
        if (x == null || dupOf({'link': l, 'serviceId': x.id}, orders: Cloud.items('orders'), quotes: Cloud.items('quotes')).isNotEmpty) continue;
        _pick(x);
        qty.text = '${(n ?? memo?.$2 ?? (x.min > 1000 || x.max < 1000 ? x.min : 1000)).clamp(x.min, x.max)}';
        priceTouched = false;
        _autoPrice();
        link.text = l;
        if (sell <= 0 || check() != null) continue; // chưa có giá / link lỗi: để Văn tự thêm
        cart.addAll(_newLines());
        names.add(friendlyName(x));
        added++;
      }
      if (cart.isNotEmpty) {
        _pick(byId['${cart.first['serviceId']}'] ?? s);
      }
      link.text = added > 0 ? '' : widget.batch.first;
    }
    more = false;
    filled = [
      if (added > 0) '$added link' else if (link.text.trim().isNotEmpty) '1 link',
      added > 0 ? names.join(', ') : friendlyName(s),
      if (n != null) 'SL ${count(n)}' else if (added == 0 && _memoHit) 'SL ${count(q)} như lần trước',
      if (added == 0 && _memoHit) 'giá ${money(memo!.$3)} như lần trước',
      if (added == 0) used ? 'máy chủ #${s.id} dùng lần trước' : 'máy chủ #${s.id} tự chọn (đổi được)',
    ].join(' · ');
  }

  void _setCustomer(Conversation? c) {
    cust = c;
    profile = '';
    if (c == null) return;
    customerProfileLink(c).then((l) => mounted && cust == c ? setState(() => profile = l) : null);
  }

  int get q => parseMoney(qty.text); // 1.000 / 1,000 / 1k
  int get sell => widget.own ? 0 : parseMoney(price.text);

  /// Link của dòng đang nhập: đơn tài sản cho phép nhiều link (mỗi dòng / cách nhau bởi dấu cách), đơn khách 1 link.
  List<String> get _targets =>
      [
        for (final l in widget.own ? link.text.split(RegExp(r'\s+')).where((l) => l.isNotEmpty).toSet() : [link.text.trim()])
          // Dán thẳng UID vào ô link cũng được (lưu thành link mở được).
          svc != null && const [null, 'Facebook'].contains(platformOf('${svc!.category} ${svc!.name}')?.$1) && RegExp(r'^\d{5,30}$').hasMatch(l) ? 'https://www.facebook.com/$l' : l,
      ];
  bool get _needsUid => svc != null && needsUid(svc!.id, svc!.name);

  /// Gắn UID vào các dòng cần UID trước khi lưu báo giá / tạo đơn. false = Văn huỷ.
  /// [wait] = lấy xong UID để hiện mới đi tiếp (báo giá, đơn hẹn giờ); tạo ngay thì lấy ở nền, tin báo khách mới cần.
  Future<bool> _uidsOk(List<Map> lines, {bool wait = true}) async {
    // Số có sẵn trong link đang hiện ngay dưới link: Văn xem rồi bấm tạo đơn là dùng số đó, khỏi hỏi thêm.
    for (final l in uidLines(lines)) {
      final id = sureUid('${l['link'] ?? ''}');
      if (id.isNotEmpty) l['uid'] = id;
    }
    final uids = await askUids(context, lines);
    if (uids == null || !mounted) return false;
    for (final l in lines) {
      if (uids['${l['id']}'] case final u?) l['uid'] = u;
    }
    final uid = loadUids(lines);
    if (wait) await uid; // để tin gửi khách (cả tin máy chủ nhắn lúc lên đơn hẹn giờ) có UID
    return mounted;
  }

  Future<void> _toggleUid(bool on) async {
    setState(() => uidBusy = true);
    try {
      await setNeedsUid({svc!.id, for (final x in fam) x.id}, on);
    } catch (e) {
      if (mounted) setState(() => msg = 'Chưa lưu được: ${friendlyError(e)}');
    }
    if (mounted) setState(() => uidBusy = false);
  }

  num get autoSell => (unitPriceOf(svc!) * q / 5000).ceil() * 5000; // làm tròn lên 5.000đ mỗi dòng

  /// Đơn + dòng báo giá (mọi khách) để nhớ máy chủ / số lượng / giá lần trước.
  List<Map> _history() => [
    for (final o in Cloud.items('orders'))
      {...o, 'qty': orderQty(o), 'sell': orderSell(o), 'grp': o['payCode'] ?? '', 'lineId': o['quoteLineId'] ?? ''},
    for (final q in Cloud.items('quotes'))
      for (final l in linesOf(q))
        {...l, 'at': q['at'], 'psid': q['psid'], 'customerKey': q['customerKey'], 'grp': q['payCode'] ?? '', 'lineId': l['id'] ?? ''},
  ];

  /// Lần trước khách đang chọn mua máy chủ này (gộp cảm xúc về máy chủ gốc): (máy chủ gốc, số lượng, giá bán).
  (String, int, int)? _memoOf(SmmService x) {
    final c = cust;
    if (c == null) return null;
    final root = (tree[x.id]?.$1 ?? '').isNotEmpty ? tree[x.id]!.$1 : x.id;
    final b = lastBuy(_history(), root, tree, psid: c.customerId, key: crmKey(c.page.id, c.customerName));
    return b == null ? null : (root, b.$1, b.$2);
  }

  (String, int, int)? memo; // lần trước khách mua: (máy chủ gốc, số lượng, giá bán)

  /// Đang đúng máy chủ + đúng số lượng lần trước khách mua → dùng lại giá cũ; khác số lượng thì tính theo bảng giá.
  bool get _memoHit {
    final m = memo, s = svc;
    if (m == null || s == null || q != m.$2) return false;
    return ((tree[s.id]?.$1 ?? '').isNotEmpty ? tree[s.id]!.$1 : s.id) == m.$1;
  }

  void _autoPrice() {
    if (!priceTouched && svc != null) price.text = _memoHit ? money(memo!.$3) : (q > 0 && autoSell > 0 ? money(autoSell) : '');
  }

  void _pick(SmmService s) => widget.pickOnly
      ? Navigator.pop(context, s)
      : setState(() {
          svc = s;
          memo = _memoOf(s);
          more = true; // vừa chọn dịch vụ: mở ô nhập để thêm dòng
          fam = reactionFamily(all, s, tree);
          rx = {if (fam.isNotEmpty) s.id};
          priceTouched = false;
          msg = '';
          if (q == 0)
            qty.text = '${memo != null && memo!.$2 >= s.min && memo!.$2 <= s.max ? memo!.$2 : (s.min > 1000 || s.max < 1000 ? s.min : 1000)}';
          _autoPrice();
        });

  String? check() {
    final s = svc!;
    final ts = _targets;
    if (ts.isEmpty) return 'Nhập link cần chạy.';
    for (final l in ts) {
      if (!RegExp(r'^https?://').hasMatch(l)) return 'Link phải bắt đầu bằng http(s)://${ts.length > 1 ? ' ($l)' : ''}';
    }
    if (q < s.min || q > s.max) return 'Số lượng phải từ ${count(s.min)} đến ${count(s.max)}.';
    for (final (x, k) in parts) {
      if (k < x.min) return '${rxLabel(x, tree)}: $k dưới mức tối thiểu ${count(x.min)}.';
    }
    return null;
  }

  /// Chia theo cảm xúc đã chọn (rỗng khi dịch vụ không có cảm xúc).
  List<(SmmService, int)> get parts =>
      fam.isEmpty || rx.length < 2 && rx.contains(svc!.id) ? [] : splitReactions(fam.where((x) => rx.contains(x.id)).toList(), q, rxNatural, tree);

  /// Dòng đang nhập; nhiều cảm xúc → mỗi cảm xúc 1 dòng (1 đơn Baostar), chia tiền theo số lượng như PC.
  List<Map> _newLines() => [for (final l in _targets) ..._linesFor(l)];

  List<Map> _linesFor(String target) {
    final ps = parts;
    if (ps.isEmpty) {
      return [
        newLine(
          svc: svc!,
          link: target,
          qty: q,
          sell: sell,
          comments: svc!.needsComments ? comments.text.trim() : '',
          displayName: friendlyName(svc!), // tên cho khách, không lộ tên máy chủ
        ),
      ];
    }
    final label = friendlyName(svc!);
    final shares = [for (final (_, k) in ps) (sell * k / q).round()];
    shares[shares.length - 1] = sell - shares.take(shares.length - 1).fold<int>(0, (a, b) => a + b); // dòng cuối nhận phần lẻ
    return [
      for (var i = 0; i < ps.length; i++)
        newLine(svc: ps[i].$1, link: target, qty: ps[i].$2, sell: shares[i], displayName: '$label (${rxLabel(ps[i].$1, tree)})')
          ..['reaction'] = rxLabel(ps[i].$1, tree),
    ];
  }

  /// Dòng đang nhập có tính không: đã có dòng thêm trước mà ô link để trống → bỏ qua.
  bool get _draft => cart.isEmpty || (more && link.text.trim().isNotEmpty);

  /// Mọi dòng của báo giá (đã thêm + đang nhập); lỗi → hiện lỗi, trả null.
  List<Map>? _lines() {
    final err = _draft ? check() : null;
    if (err != null) {
      setState(() => msg = err);
      return null;
    }
    return [...cart, if (_draft) ..._newLines()];
  }

  /// Sửa số lượng: [only] = 1 dòng, null = mọi dòng trong báo giá. Giá từng dòng tính lại theo số lượng.
  Future<void> editQty([Map? only]) async {
    _hideKeyboard();
    final c = TextEditingController(text: only != null ? '${only['qty']}' : '');
    final v = await bsDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(only != null ? 'Số lượng · ${_shortLink('${only['link']}')}' : 'Số lượng cho cả ${cart.length} link'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.phone, // bàn phím quay số 3×4 (Samsung: phím số to)
          inputFormatters: qtyInput,
          decoration: const InputDecoration(hintText: 'vd 100 hoặc 1000', helperText: 'Giá bán từng dòng tự tính lại theo số lượng.'),
          onSubmitted: (t) => Navigator.pop(d, t),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('Lưu')),
        ],
      ),
    );
    _hideKeyboard();
    if (v == null || !mounted) return;
    final n = parseMoney(v); // 1k = 1000, 1.000 = 1000
    if (n <= 0) return setState(() => msg = 'Số lượng không hợp lệ.');
    // Hàng loạt: dòng nào máy chủ không nhận số này (khác nền tảng, ngoài min/max) thì giữ nguyên và báo lại.
    final skipped = <String>[];
    setState(() {
      for (final l in only != null ? [only] : [...cart]) {
        final s = all.where((x) => x.id == '${l['serviceId']}').firstOrNull;
        if (s != null && (n < s.min || n > s.max)) {
          skipped.add('${_shortLink('${l['link']}')} (${count(s.min)}–${count(s.max)})');
          continue;
        }
        cart[cart.indexOf(l)] = withQty(l, n);
      }
      msg = skipped.isEmpty ? '' : 'Giữ nguyên số lượng cũ vì ngoài giới hạn máy chủ: ${skipped.join(', ')}.';
    });
  }

  /// Thêm dòng đang nhập vào báo giá, giữ dịch vụ để nhập link tiếp (bấm Đổi để chọn dịch vụ khác).
  Future<void> addLine() async {
    _hideKeyboard();
    final err = check();
    if (err != null) return setState(() => msg = err);
    final ls = _newLines();
    if (!await _dupOk([...cart, ...ls], only: ls) || !mounted) return;
    setState(() {
      cart.addAll(ls);
      msg = '';
      // Tài sản: giữ các link để chọn dịch vụ khác cho cùng bài (vd thêm bình luận); thu gọn cho đến khi chọn dịch vụ mới.
      if (widget.own) {
        more = false;
      } else {
        more = true;
        link.clear();
      }
    });
  }

  /// Cảnh báo trùng như PC (link + dịch vụ đã có đơn / báo giá trong 24 giờ, hoặc lặp trong báo giá). true = vẫn làm.
  Future<bool> _dupOk(List<Map> lines, {List<Map>? only}) async {
    final dups = [
      for (final l in only ?? lines)
        if (dupOf(l, cart: lines, orders: Cloud.items('orders'), quotes: Cloud.items('quotes')) case final d when d.isNotEmpty)
          '• ${l['displayName']} · ${_shortLink('${l['link']}')}: đã có $d',
    ];
    return dups.isEmpty ||
        await confirm(context, 'Link này đã có đơn, vẫn tạo?', '${dups.toSet().join('\n')}\n\nCùng link + dịch vụ: khách có thể bị tính tiền 2 lần.');
  }

  Map _quote(List<Map> lines) {
    if (widget.own) {
      final q = ownQuote(lines, widget.ownPage);
      if (schedAt != null) q['scheduleAt'] = schedAt!.millisecondsSinceEpoch;
      return q;
    }
    final q = newQuote(lines, cust ?? Conversation(FbPage('', '', '', ''), '', '', '', 'Khách lẻ', DateTime.now(), 0));
    if (schedAt != null) q['scheduleAt'] = schedAt!.millisecondsSinceEpoch;
    return q;
  }

  // Các bước đang chạy khi gửi báo giá / tạo đơn (hiện ở thanh dưới thay cho 2 nút).
  List<String> stepNames = [];
  int stepAt = -1;
  bool stepFailed = false;

  void _startSteps(List<String> names) => setState(() {
    busy = true;
    msg = '';
    stepNames = names;
    stepAt = 0;
    stepFailed = false;
  });

  void _advance() {
    if (mounted) setState(() => stepAt++);
  }

  /// Xong hết (✓ cả loạt) hoặc lỗi ở bước đang chạy (đỏ): dừng một chút cho thấy kết quả rồi mới đóng / quay lại.
  Future<void> _finish({bool failed = false}) async {
    if (!mounted) return;
    setState(() {
      if (failed) {
        stepFailed = true;
      } else {
        stepAt = stepNames.length;
      }
    });
    await Future.delayed(Duration(milliseconds: failed ? 1500 : 350));
  }

  void _resetSteps() {
    if (mounted) {
      setState(() {
        busy = false;
        stepNames = [];
        stepAt = -1;
        stepFailed = false;
      });
    }
  }

  /// Số dư Baostar ngay trên nút tạo đơn: đủ thì xanh, thiếu thì cảnh báo đỏ (vẫn bấm đặt được).
  Widget _balanceRow(num need) {
    final warn = shortBalanceNote(balVnd, need);
    final text = balErr.isNotEmpty
        ? 'Số dư Baostar: chưa xem được ($balErr)'
        : balVnd == null
        ? 'Số dư Baostar: đang tải…'
        : warn ?? 'Số dư Baostar ${money(balVnd!)} · đủ cho đơn này';
    final color = warn != null ? Bs.red : (balVnd == null ? Bs.text2 : Bs.green);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Icon(warn != null ? Icons.warning_amber_rounded : Icons.account_balance_wallet_outlined, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 12, color: color)),
          ),
          // Nạp tiền Baostar ngay trong app; đóng trang nạp thì tự tải lại số dư.
          // Chỉ hiện khi số dư không đủ cho đơn này.
          if (warn != null)
            IconButton(
              tooltip: 'Nạp thêm tiền Baostar',
              visualDensity: VisualDensity.compact,
              onPressed: () => openBaostarTopup(context).then((_) => _loadBalance()),
              icon: const Icon(Icons.add_card, size: 20, color: Bs.red),
            ),
          // Nút tải lại số dư (vd vừa nạp tiền xong).
          IconButton(
            tooltip: 'Tải lại số dư',
            visualDensity: VisualDensity.compact,
            onPressed: balLoading ? null : _loadBalance,
            icon: balLoading
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh, size: 20),
          ),
        ],
      ),
    );
  }

  Widget _progressView() => Column(
    key: const ValueKey('steps'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SmoothProgress(
        value: stepNames.isEmpty
            ? null
            : (stepAt.clamp(0, stepNames.length) + (stepAt < stepNames.length && !stepFailed ? .5 : 0)) / stepNames.length,
        color: stepFailed ? Bs.red : (stepAt >= stepNames.length ? Bs.green : Bs.blue),
      ),
      const SizedBox(height: 8),
      for (var i = 0; i < stepNames.length; i++)
        FadeSlideIn(
          index: i,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                SizedBox(
                  width: 20,
                  height: 20,
                  child: StatusSwap(
                    child: i < stepAt
                        ? const Icon(Icons.check_circle, key: ValueKey('ok'), color: Bs.green, size: 20)
                        : i == stepAt && stepFailed
                        ? const Icon(Icons.error, key: ValueKey('err'), color: Bs.red, size: 20)
                        : i == stepAt
                        ? const Padding(key: ValueKey('run'), padding: EdgeInsets.all(2), child: CircularProgressIndicator(strokeWidth: 2.4))
                        : const Icon(Icons.radio_button_unchecked, key: ValueKey('wait'), color: Bs.text3, size: 20),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: AnimatedDefaultTextStyle(
                    duration: Motion.normal,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: i == stepAt ? FontWeight.w600 : FontWeight.normal,
                      color: i == stepAt && stepFailed ? Bs.red : (i > stepAt ? Bs.text3 : Bs.text),
                    ),
                    child: Text(stepNames[i]),
                  ),
                ),
              ],
            ),
          ),
        ),
    ],
  );

  /// Bỏ con trỏ khỏi ô đang gõ trước khi bấm nút: hộp xác nhận đóng lại thì Flutter trả con trỏ về ô cũ (thường là ô giá) và bật bàn phím.
  void _hideKeyboard() => FocusManager.instance.primaryFocus?.unfocus();

  /// Chọn ngày + giờ lên đơn (trong 30 ngày, sau bây giờ ít nhất 2 phút).
  Future<void> pickSchedule() async {
    _hideKeyboard();
    final n = DateTime.now(), init = schedAt ?? n.add(const Duration(hours: 1));
    final d = await showDatePicker(
      context: context,
      initialDate: init,
      firstDate: DateTime(n.year, n.month, n.day),
      lastDate: n.add(const Duration(days: 30)),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(init));
    if (t == null || !mounted) return;
    final at = DateTime(d.year, d.month, d.day, t.hour, t.minute);
    setState(() {
      if (at.isBefore(DateTime.now().add(const Duration(minutes: 2)))) {
        msg = 'Giờ hẹn phải sau bây giờ ít nhất 2 phút.';
      } else {
        schedAt = at;
        msg = '';
      }
    });
  }

  /// Báo giá: lưu (PC cũng thấy) rồi gửi khách tin báo giá + mã QR chuyển khoản cho tổng tiền.
  Future<void> sendQuote() async {
    _hideKeyboard();
    if (cust == null) await pickCustomer(); // báo giá phải gửi cho một khách
    if (cust == null || !mounted) return;
    final lines = _lines();
    if (lines == null) return;
    if (lines.any((l) => (l['sell'] as num) <= 0)) return setState(() => msg = 'Nhập giá bán cho từng dòng.');
    if (!await ensureBank(context)) return mounted ? setState(() => msg = noBankMsg) : null;
    if (!mounted || !await _dupOk(lines) || !mounted || !await _uidsOk(lines)) return;
    final quote = _quote(lines)..['sentAt'] = now();
    _startSteps([
      serverLocked.value ? 'Lưu báo giá trên máy này' : 'Lưu báo giá (PC cũng thấy)',
      'Gửi tin báo giá cho ${cust!.customerName}',
      'Gửi ảnh báo giá + QR ${money(quoteDue(quote))}',
    ]);
    var saved = false;
    try {
      await Cloud.saveList('quotes', upsert: [quote]);
      saved = true;
      _advance();
      await sendQuoteText(cust!, quote);
      _advance();
      await sendQuoteTicket(cust!, quote);
      await _finish();
      if (mounted) Navigator.pop(context, OrderResult(quote: quote));
    } catch (e) {
      await _finish(failed: true);
      // Đã lưu báo giá mà gửi lỗi: đóng màn để không tạo trùng báo giá khi bấm lại.
      if (!mounted) return;
      if (saved) return Navigator.pop(context, OrderResult(quote: quote, error: 'Đã lưu báo giá nhưng gửi khách lỗi: ${friendlyError(e)}'));
      _resetSteps();
      setState(() => msg = 'Chưa lưu được báo giá: ${friendlyError(e)}');
    }
  }

  /// Khách đã trả, hẹn giờ lên đơn: lưu báo giá đã thu kèm giờ hẹn (máy chủ tạo đơn đúng giờ, kể cả khi tắt app), báo khách giờ lên đơn.
  Future<void> scheduleNow(List<Map> lines) async {
    // Chọn giờ xong để lâu mới bấm: giờ hẹn đã qua thì máy chủ lên đơn ngay mà vẫn nhắn khách "lên lúc …" (giờ cũ).
    if (!mounted) return;
    if (schedAt!.isBefore(DateTime.now().add(const Duration(minutes: 1)))) {
      return setState(
        () => msg = 'Giờ hẹn ${whenText(schedAt!.millisecondsSinceEpoch)} đã qua. Chọn lại giờ, hoặc chọn "Ngay khi khách trả" để tạo đơn ngay.',
      );
    }
    final quote = _quote(lines), when = whenText(schedAt!.millisecondsSinceEpoch);
    if (!mounted ||
        !await confirm(
          context,
          'Hẹn lên ${lines.length > 1 ? '${lines.length} đơn' : 'đơn'} lúc $when?',
          '${lines.map((l) => '${l['displayName']} · SL ${count(l['qty'] as num)}').join('\n')}'
              '\n\nMáy chủ tự tạo đơn Baostar đúng giờ, kể cả khi tắt app và PC. Muốn lên sớm: tab Đơn hàng › Tạo đơn.'
              '${cust != null ? '\nApp sẽ nhắn ${cust!.customerName} giờ lên đơn.' : ''}',
        )) {
      return;
    }
    _startSteps(['Lưu hẹn giờ lên đơn lúc $when', if (cust != null) 'Nhắn ${cust!.customerName} giờ lên đơn']);
    quote
      ..['state'] = 'paid'
      ..['paidAmount'] = quote['sell']
      ..['paidAt'] = now()
      ..['sentAt'] = now();
    try {
      await Cloud.saveList('quotes', upsert: [quote]);
      _advance();
    } catch (e) {
      await _finish(failed: true);
      _resetSteps();
      if (mounted) setState(() => msg = 'Chưa lưu được: ${friendlyError(e)}');
      return;
    }
    var told = '';
    try {
      if (cust != null) await sendTextTo(cust!, 'Dạ shop đã nhận ạ, ${allVip(quote) ? 'gói của mình sẽ kích hoạt lúc $when. Sau đó mình $vipHow' : 'đơn của mình sẽ lên lúc $when, chạy xong shop báo mình nhé ❤️'}');
      await _finish();
    } catch (e) {
      told = ' (nhắn khách lỗi: ${friendlyError(e)})';
      await _finish(failed: true);
    }
    if (mounted) Navigator.pop(context, OrderResult(note: 'Đã hẹn lên đơn lúc $when$told'));
  }

  /// Tạo đơn ngay (khách đã trả / chốt riêng), rồi báo khách. Có hẹn giờ → hẹn thay vì tạo ngay.
  Future<void> placeNow() async {
    _hideKeyboard();
    final lines = _lines();
    if (lines == null) return;
    if (!await _dupOk(lines) || !mounted || !await _uidsOk(lines, wait: schedAt != null)) return;
    if (schedAt != null) return scheduleNow(lines);
    final quote = _quote(lines);
    if (!mounted ||
        !await confirm(
          context,
          lines.length > 1 ? 'Tạo ${lines.length} đơn Baostar?' : 'Tạo đơn Baostar?',
          '${lines.map((l) => '${l['displayName']}\n${l['link']}${'${l['uid'] ?? ''}'.isEmpty || l['uid'] == l['link'] ? '' : '\nUID ${l['uid']}'}\nSL ${count(l['qty'] as num)}').join('\n\n')}'
          '\n\nTiền gốc ${money(quote['cost'] as num)}${(quote['sell'] as num) > 0 ? ' · bán ${money(quote['sell'] as num)}' : ''}'
          '${cust != null ? '\nApp sẽ nhắn ${cust!.customerName} là đơn đã chạy.' : ''}'
          '${shortBalanceNote(balVnd, quote['cost'] as num) == null ? '' : '\n\n⚠️ ${shortBalanceNote(balVnd, quote['cost'] as num)}'}',
        )) {
      return;
    }
    _startSteps([
      widget.own ? (serverLocked.value ? 'Lưu đơn tài sản trên máy này' : 'Lưu đơn tài sản (PC cũng thấy)') : 'Lưu báo giá đã thu tiền',
      lines.length > 1 ? 'Tạo ${lines.length} đơn trên Baostar' : 'Tạo đơn trên Baostar',
      if (cust != null) 'Nhắn ${cust!.customerName} đơn đã chạy',
    ]);
    // Lưu như báo giá đã thu rồi tạo đơn qua placeQuote: dòng lỗi còn ở "Đã thu, chưa tạo đơn" (app + PC) để thử lại, đơn giữ mã thanh toán.
    quote
      ..['state'] = 'paid'
      ..['paidAmount'] = quote['sell']
      ..['paidAt'] = now()
      ..['sentAt'] = now();
    try {
      final step = stepNames[1];
      final ids = await placeWithProgress(
        context,
        quote,
        isNew: true,
        onProgress: (d, n) {
          if (stepAt == 0) _advance(); // đã lưu báo giá, bắt đầu tạo đơn
          if (n > 1 && mounted) setState(() => stepNames[1] = '$step ($d/$n)');
        },
        onHide: () => Navigator.pop(context, OrderResult(note: 'Đang tạo đơn, xem thanh tiến trình trên đầu')),
      );
      _advance();
      var told = '';
      try {
        if (cust != null) {
          await sendTextTo(cust!, await orderDoneMsg(quote, ids));
          unawaited(sendOrderTicket(cust!.page, cust!.customerId, TicketKind.paid, [quote], ids: ids));
        }
        await _finish();
      } catch (e) {
        told = ' (nhắn khách lỗi: ${friendlyError(e)})';
        AppTask.find('order:${quote['id']}')?.update(note: 'Đã tạo đơn$told');
        await _finish(failed: true);
      }
      if (mounted)
        Navigator.pop(
          context,
          OrderResult(orderId: ids.map((i) => '#$i').join(', '), error: told.isEmpty ? null : 'Đã tạo đơn ${ids.map((i) => '#$i').join(', ')}$told'),
        );
    } catch (e) {
      // Có thể đã lưu báo giá / đã có đơn chạy (tiền thật): đóng màn để bấm lại không tạo trùng; thử lại ở tab Đơn hàng.
      await _finish(failed: true);
      if (mounted)
        Navigator.pop(
          context,
          OrderResult(error: 'Lỗi tạo đơn: ${friendlyError(e)}. Xem báo giá ${quote['payCode']} ở tab Đơn hàng trước khi tạo lại.'),
        );
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> pickCustomer() async {
    final raw = (await SharedPreferences.getInstance()).getString('convCache') ?? '[]';
    final pages = {for (final p in session.pages) p.id: p};
    final list = [
      for (final r in (jsonDecode(raw) as List).whereType<Map>())
        if (pages['${r['page_id']}'] != null) Conversation.fromRow(pages['${r['page_id']}']!, r),
    ];
    if (!mounted) return;
    final c = await showModalBottomSheet<Conversation>(context: context, isScrollControlled: true, builder: (_) => _CustomerPicker(list));
    if (c != null) setState(() => _setCustomer(c));
  }

  @override
  Widget build(BuildContext context) {
    final inChat = widget.conv != null;
    // Vuốt/nút back ở bước 2 về lại danh sách dịch vụ, không mất link/số lượng/giá đã nhập.
    return PopScope(
      canPop: svc == null && cart.isEmpty,
      onPopInvokedWithResult: (did, _) async {
        if (did) return;
        if (svc != null) return setState(() => svc = null);
        // Đang ở danh sách dịch vụ mà báo giá đã có dòng: hỏi trước khi bỏ.
        if (await confirm(context, 'Bỏ báo giá ${cart.length} dòng?', 'Các link đã thêm sẽ mất.') && mounted) Navigator.pop(this.context);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            svc == null
                ? 'Chọn dịch vụ'
                : widget.own
                ? 'Đơn cho tài sản của tôi'
                : (cust != null ? 'Đơn cho ${cust!.customerName}' : 'Tạo đơn'),
          ),
          leading: svc != null ? IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => setState(() => svc = null)) : null,
          // Đang chọn dịch vụ khác cho báo giá đã có dòng: về lại form.
          actions: [
            if (svc == null && cart.isNotEmpty)
              TextButton(
                onPressed: () => setState(() => svc = all.where((s) => s.id == '${cart.last['serviceId']}').firstOrNull),
                child: Text('Về báo giá (${cart.length})'),
              ),
          ],
        ),
        // Mở từ hội thoại có link khách gửi: chờ tải dịch vụ rồi tự điền, không hiện bước chọn link thoáng qua.
        body: svc == null && all.isEmpty && msg.isEmpty && widget.conv != null && widget.batch.isNotEmpty
            ? BsLoading(label: 'Đang điền sẵn ${widget.batch.length} link…')
            : svc == null
            ? _picker()
            : _form(inChat),
      ),
    );
  }

  // ── Bước 1: chọn dịch vụ: máy chủ Baostar xếp theo nhóm ──
  Widget _picker() {
    final cs = Theme.of(context).colorScheme;
    final words = foldVi(search.text).split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    bool platOk(String text) => platform == null || platformOf(text)?.$1 == platform;
    bool match(SmmService s) => platOk('${s.category} ${s.name}') && (words.isEmpty || words.every(foldVi('${s.id} ${s.name} ${s.category}').contains));
    final groups = <String, List<SmmService>>{};
    final ids = {for (final s in all) s.id};
    // Máy chủ con (cảm xúc) gộp vào máy chủ gốc như PC; chọn cảm xúc ở bước sau.
    bool head(SmmService s) => !ids.contains(tree[s.id]?.$1 ?? '');
    for (final s in all.where((s) => head(s) && match(s))) {
      (groups[s.category.isEmpty ? 'Khác' : s.category] ??= []).add(s);
    }
    // Hay dùng: máy chủ đã lên đơn / báo giá nhiều nhất, chọn 1 chạm khỏi mở nhóm.
    final byId = {for (final s in all) s.id: s};
    final used = [
      for (final id in usedServiceIds(Cloud.items('orders'), Cloud.items('quotes'), tree))
        if (byId[id] case final s? when head(s) && match(s)) s,
    ].take(6).toList();
    final have = {for (final s in all) platformOf('${s.category} ${s.name}')?.$1, platform}.whereType<String>().toSet();
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      children: [
        // Link trong hội thoại ngay ở bước chọn dịch vụ: chạm để lấy link và lọc theo nền tảng của link.
        if (_links.isNotEmpty) ...[_linkChips(onPick: (l) => platform = platformOf(l)?.$1 ?? platform), const SizedBox(height: 8)],
        SizedBox(
          height: MediaQuery.textScalerOf(context).scale(82),
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final (name, _, _) in platforms.where((p) => have.contains(p.$1)))
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => setState(() => platform = platform == name ? null : name),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      width: 74,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: platform == name ? cs.primaryContainer : cs.surfaceContainerHighest.withValues(alpha: .5),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: platform == name ? cs.primary : Colors.transparent, width: 1.5),
                      ),
                      child: Column(
                        children: [
                          platformLogo(name, size: 30),
                          const SizedBox(height: 6),
                          Text(name, style: const TextStyle(fontSize: 12), overflow: TextOverflow.ellipsis),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: search,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: platform == null ? 'Tìm dịch vụ (like, follow, mắt…)' : 'Tìm trong $platform',
            prefixIcon: const Icon(Icons.search),
            filled: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none),
            isDense: true,
          ),
        ),
        if (all.isEmpty && msg.isEmpty) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
        if (msg.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(msg, style: const TextStyle(color: Bs.red)),
          ),
        if (used.isNotEmpty) ...[
          _section('Hay dùng', Icons.history),
          Card(
            margin: const EdgeInsets.only(bottom: 6),
            clipBehavior: Clip.antiAlias,
            child: Column(children: [for (final s in used) _svcTile(s, logo: true)]),
          ),
        ],
        if (groups.isNotEmpty) _section('Máy chủ Baostar (${groups.length} nhóm)', Icons.dns_outlined),
        for (final e in groups.entries.take(80))
          Card(
            margin: const EdgeInsets.only(bottom: 6),
            clipBehavior: Clip.antiAlias,
            child: ExpansionTile(
              key: PageStorageKey('g${e.key}${words.join()}'),
              initiallyExpanded: words.isNotEmpty && groups.length <= 3,
              leading: platformLogo('${e.key} ${e.value.first.name}', size: 30),
              title: Text(
                e.key,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                '${e.value.length} máy chủ · từ ${unitCost(e.value.map((s) => s.rate).reduce(min))}/đv',
                style: const TextStyle(fontSize: 12),
              ),
              // Builder: nhóm đang đóng thì chưa dựng dòng nào (cả nghìn máy chủ), mở ra mới dựng.
              children: [
                Builder(builder: (_) => Column(children: [for (final s in e.value..sort((a, b) => a.rate.compareTo(b.rate))) _svcTile(s)])),
              ],
            ),
          ),
        if (all.isNotEmpty && groups.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: Text('Không có dịch vụ phù hợp.')),
          ),
      ],
    );
  }

  /// Một máy chủ: tên gọn (bỏ đuôi cảm xúc, bỏ tên nhóm lặp lại), số cảm xúc chọn được, giá gốc.
  Widget _svcTile(SmmService s, {bool logo = false}) {
    final nRx = childCount(tree, s.id);
    var name = svcTitle(s, tree);
    if (!logo && s.category.isNotEmpty && name.toLowerCase().startsWith(s.category.toLowerCase()) && name.length > s.category.length + 2) {
      name = name.substring(s.category.length).replaceFirst(RegExp(r'^[\s|:\-]+'), '');
    }
    return ListTile(
      dense: true,
      leading: logo ? platformLogo('${s.category} ${s.name}', size: 28) : null,
      title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14)),
      subtitle: Text('#${s.id} · ${count(s.min)}–${count(s.max)}${nRx > 0 ? ' · ${nRx + 1} cảm xúc' : ''}'),
      trailing: _pill('${unitCost(s.rate)}/đv', Bs.text2),
      onTap: () => _pick(s),
    );
  }

  Widget _section(String t, IconData icon) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
    child: Row(
      children: [
        Icon(icon, size: 18, color: Bs.text2),
        const SizedBox(width: 6),
        Text(t, style: Theme.of(context).textTheme.titleSmall),
      ],
    ),
  );

  /// Trang Facebook của Page khách đang nhắn (theo id Page, luôn mở được).
  String get _pageLink {
    final id = cust?.page.id ?? widget.ownPage?.id ?? '';
    return id.isEmpty ? '' : 'https://www.facebook.com/$id';
  }

  /// Link chọn nhanh: nick khách, link trong hội thoại (khách gửi trước), trang Page khách nhắn.
  List<String> get _links => <String>{if (profile.isNotEmpty) profile, ...widget.links, if (_pageLink.isNotEmpty) _pageLink}.toList();

  Widget _linkChips({void Function(String)? onPick}) {
    final ls = _links, shown = [...ls.where((l) => l != _pageLink).take(8), if (_pageLink.isNotEmpty) _pageLink];
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final l in shown)
          ChoiceChip(
            avatar: platformOf(l) == null || l == profile || l == _pageLink
                ? Icon(l == profile ? Icons.person : (l == _pageLink ? Icons.storefront : Icons.link), size: 16)
                : platformLogo(l, size: 16),
            label: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Text(
                l == profile ? 'Nick khách' : (l == _pageLink ? 'Trang ${(cust?.page ?? widget.ownPage)?.name ?? 'Page'}' : _shortLink(l)),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            selected: link.text.trim() == l,
            onSelected: (_) => setState(() {
              link.text = l;
              onPick?.call(l);
            }),
          ),
      ],
    );
  }

  // ── Bước 2: link, số lượng, giá; gửi báo giá + QR hoặc tạo đơn ──
  /// Tiêu đề từng bước của form: số thứ tự tròn + tên, nút phụ bên phải.
  Widget _step(int i, String t, {Widget? trailing}) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 18, 0, 8),
    child: Row(
      children: [
        CircleAvatar(
          radius: 11,
          backgroundColor: Theme.of(context).colorScheme.primary,
          child: Text(
            '$i',
            style: const TextStyle(fontSize: 12, color: Colors.white, fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(t, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
        ),
        ?trailing,
      ],
    ),
  );

  // ── Bước 2: link, số lượng, cảm xúc, giá; thanh dưới cố định: tổng tiền + gửi báo giá / tạo đơn ──
  Widget _form(bool inChat) {
    final cs = Theme.of(context).colorScheme, s = svc!;
    final quick = {s.min, 100, 500, 1000, 2000, 5000, 10000}.where((n) => n >= s.min && n <= s.max).toList()..sort();
    final cost = s.cost(q) * (widget.own ? max(_targets.length, 1) : 1);
    final n = cart.length + (_draft ? (widget.own ? max(_targets.length, 1) : 1) : 0), sum = cart.fold<num>(0, (t, l) => t + (l['sell'] as num)) + (_draft ? sell : 0);
    final open = cart.isEmpty || more;
    // Cùng 1 link nhiều dịch vụ thì đếm theo dòng, không gọi là "link".
    final unit = {for (final l in cart) l['link'], if (_draft) ..._targets}.length == n ? 'link' : 'dòng';
    final totalCost = cart.fold<num>(0, (t, l) => t + ((l['cost'] ?? 0) as num)) + (_draft ? cost : 0);
    final split = {for (final (x, k) in parts) x.id: k};
    var step = 0;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, // cuộn là ẩn bàn phím
            children: [
              // Dịch vụ đang chọn
              Card(
                margin: EdgeInsets.zero,
                color: cs.primaryContainer.withValues(alpha: .5),
                child: ListTile(
                  leading: platformLogo('${s.category} ${s.name}', size: 36),
                  title: Text(
                    svcTitle(s, tree),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text('Giá gốc ${unitCost(s.rate)}/đv · #${s.id}', style: const TextStyle(fontSize: 12)),
                  trailing: TextButton(onPressed: () => setState(() => svc = null), child: const Text('Đổi')),
                ),
              ),
              if (filled.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    children: [
                      const Icon(Icons.auto_awesome, size: 16, color: Bs.blue),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Điền sẵn từ tin khách: $filled. Kiểm tra lại trước khi gửi.',
                          style: const TextStyle(fontSize: 12, color: Bs.text2),
                        ),
                      ),
                    ],
                  ),
                ),
              if (cart.isNotEmpty) ...[
                _section('Đã có trong báo giá (${cart.length})', Icons.playlist_add_check),
                if (cart.length > 1)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: busy ? null : () => editQty(),
                      icon: const Icon(Icons.edit_note),
                      label: const Text('Sửa số lượng hàng loạt'),
                    ),
                  ),
                for (final l in cart)
                  Card(
                    margin: const EdgeInsets.only(bottom: 4),
                    child: ListTile(
                      dense: true,
                      onTap: busy ? null : () => editQty(l), // chạm dòng để sửa số lượng riêng
                      leading: platformLogo('${l['displayName']} ${l['serviceName']} ${l['link']}', size: 26),
                      title: Text('${l['displayName']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${_shortLink('${l['link']}')} · SL ${count(l['qty'] as num)} ✎', maxLines: 1, overflow: TextOverflow.ellipsis),
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                if (!widget.own) ...[
                                  Expanded(
                                    child: TextFormField(
                                      key: ValueKey('sell-${l['id']}-${l['qty']}'), // đổi số lượng: vẽ lại ô với giá mới
                                      initialValue: (l['sell'] as num) > 0 ? money(l['sell'] as num) : '',
                                      enabled: !busy,
                                      keyboardType: TextInputType.phone, // bàn phím số 3×4
                                      inputFormatters: qtyInput,
                                      onChanged: (v) => setState(() => l['sell'] = parseMoney(v)),
                                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                                      decoration: const InputDecoration(labelText: 'Giá bán', hintText: 'vd 70000', isDense: true),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                Text('Gốc ${money((l['cost'] ?? 0) as num)}', style: const TextStyle(fontSize: 11, color: Bs.text3)),
                              ],
                            ),
                          ),
                          if (isFbLink('${l['link']}'))
                            UidLine(
                              '${l['link']}',
                              onPicked: () => setNeedsUid([lineServer(l)], true).then((_) => mounted ? setState(() {}) : null, onError: (Object e) => mounted ? setState(() => msg = friendlyError(e)) : null),
                            ),
                        ],
                      ),
                      trailing: IconButton(
                        tooltip: 'Bỏ dòng này',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: busy ? null : () => setState(() => cart.remove(l)),
                      ),
                    ),
                  ),
                if (open)
                  Text('Thêm dòng nữa bên dưới, hoặc để trống link nếu đã đủ.', style: Theme.of(context).textTheme.bodySmall)
                else
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => setState(() => more = true),
                      icon: const Icon(Icons.add_link),
                      label: const Text('Thêm link lẻ'),
                    ),
                  ),
              ],
              if (!inChat && !widget.own) ...[
                _step(++step, 'Khách nhận báo giá'),
                Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    leading: cust == null ? const CircleAvatar(child: Icon(Icons.person_add_alt)) : avatar(cust!.pic, cust!.customerName),
                    title: Text(cust == null ? 'Chọn khách' : cust!.customerName),
                    subtitle: Text(cust == null ? 'Không bắt buộc khi tạo đơn ngay' : 'Qua ${cust!.page.name}'),
                    trailing: cust == null
                        ? const Icon(Icons.chevron_right)
                        : IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _setCustomer(null))),
                    onTap: pickCustomer,
                  ),
                ),
              ],
              if (open) ...[
                _step(
                  ++step,
                  widget.own && _targets.length > 1 ? 'Link cần chạy (${_targets.length} link, mỗi link 1 đơn)' : 'Link cần chạy',
                ),
                TextField(
                  controller: link,
                  keyboardType: widget.own ? TextInputType.multiline : TextInputType.url,
                  minLines: 1,
                  maxLines: widget.own ? 6 : 1,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: widget.own ? 'Dán link, mỗi dòng 1 link' : 'Dán link, hoặc chạm link bên dưới',
                    prefixIcon: const Icon(Icons.link),
                    suffixIcon: CopyPaste(link, many: widget.own, onChanged: (_) => setState(() {})),
                  ),
                ),
                for (final l in _targets)
                  if (isFbLink(l)) UidLine(l, onPicked: () => _needsUid ? setState(() {}) : _toggleUid(true)), // tự điền UID = muốn gửi UID
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Máy chủ này cần UID'),
                  subtitle: Text(
                    _needsUid
                        ? (_targets.isNotEmpty && _targets.every((l) => sureUid(l).isNotEmpty)
                              ? 'Sẽ gửi UID ${_targets.length > 1 ? 'của từng link ở trên' : sureUid(_targets.first)} thay cho link. Xem đúng rồi bấm tạo đơn.'
                              : 'Tạo đơn thì app hỏi UID: có nút Lấy UID và Mở thử, hoặc dán tay.')
                        : 'Đang gửi link. Baostar báo cần UID thì app hỏi UID ngay.',
                    style: const TextStyle(fontSize: 12),
                  ),
                  value: _needsUid,
                  onChanged: uidBusy || busy ? null : _toggleUid,
                ),
                // Lên đơn hàng loạt (đã có dòng trong báo giá): không hiện chip link, đỡ rối.
                if (_links.isNotEmpty && cart.isEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: _linkChips()),
                _step(
                  ++step,
                  'Số lượng',
                  trailing: Text('${count(s.min)} – ${count(s.max)}', style: const TextStyle(fontSize: 12, color: Bs.text2)),
                ),
                TextField(
                  controller: qty,
                  keyboardType: TextInputType.phone, // bàn phím quay số 3×4 (Samsung: phím số to)
                  inputFormatters: qtyInput,
                  onChanged: (_) => setState(_autoPrice),
                  decoration: const InputDecoration(prefixIcon: Icon(Icons.numbers)),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 40,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final k in quick)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(count(k)),
                            selected: q == k,
                            onSelected: (_) => setState(() {
                              qty.text = '$k';
                              _autoPrice();
                            }),
                          ),
                        ),
                    ],
                  ),
                ),
                if (fam.isNotEmpty) ...[
                  _step(
                    ++step,
                    'Cảm xúc',
                    trailing: rx.length > 1
                        ? TextButton.icon(
                            onPressed: () => setState(() => rxNatural = !rxNatural),
                            icon: const Icon(Icons.swap_horiz, size: 18),
                            label: Text(rxNatural ? 'Chia tự nhiên' : 'Chia đều'),
                          )
                        : null,
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final x in fam)
                        FilterChip(
                          // Icon cảm xúc thay chữ (không nhận ra thì ghi chữ); số lượng từng cảm xúc hiện ngay trên chip.
                          showCheckmark: false,
                          tooltip: rxLabel(x, tree),
                          label: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: rxIcon(x, tree) ?? rxLabel(x, tree),
                                  style: TextStyle(fontSize: rxIcon(x, tree) != null ? 22 : 14),
                                ),
                                if (split[x.id] != null && q > 0) TextSpan(text: '  ${count(split[x.id]!)}', style: const TextStyle(fontSize: 13)),
                              ],
                            ),
                          ),
                          selected: rx.contains(x.id),
                          onSelected: (on) => setState(() {
                            if (on) {
                              rx.add(x.id);
                            } else if (rx.length > 1) {
                              rx.remove(x.id);
                            }
                          }),
                        ),
                    ],
                  ),
                ],
                if (s.needsComments) ...[
                  _step(++step, 'Bình luận'),
                  TextField(
                    controller: comments,
                    maxLines: 5,
                    decoration: const InputDecoration(hintText: 'Mỗi dòng 1 bình luận'),
                  ),
                ],
                if (!widget.own) _step(++step, cart.isEmpty ? 'Giá bán cho khách' : 'Giá bán cho link này'),
                if (!widget.own)
                  TextField(
                  controller: price,
                  keyboardType: TextInputType.phone, // bàn phím số 3×4
                  inputFormatters: qtyInput,
                  onChanged: (_) => setState(() => priceTouched = price.text.trim().isNotEmpty),
                  decoration: InputDecoration(
                    hintText: 'vd 70000',
                    helperText: priceTouched
                        ? null
                        : _memoHit
                        ? 'Giá khách trả lần trước cho ${count(q)}, sửa được'
                        : autoSell <= 0
                        ? null
                        : 'Tự tính theo bảng giá PC, sửa được',
                    prefixIcon: const Icon(Icons.sell_outlined),
                  ),
                ),
                if (q > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text.rich(
                      TextSpan(
                        style: const TextStyle(fontSize: 13, color: Bs.text2),
                        children: [
                          TextSpan(text: 'Gốc ${money(cost)}'),
                          if (sell > 0) ...[
                            const TextSpan(text: '  ·  Lãi '),
                            TextSpan(
                              text: money(sell - cost),
                              style: TextStyle(fontWeight: FontWeight.w700, color: sell >= cost ? Bs.green : Bs.red),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
              ],
              _step(++step, 'Lên đơn'),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    label: Text(widget.own ? 'Lên ngay' : 'Ngay khi khách trả'),
                    selected: schedAt == null,
                    onSelected: (_) => setState(() => schedAt = null),
                  ),
                  ChoiceChip(
                    avatar: const Icon(Icons.schedule, size: 16),
                    label: Text(schedAt == null ? 'Hẹn giờ…' : whenText(schedAt!.millisecondsSinceEpoch)),
                    selected: schedAt != null,
                    onSelected: serverLocked.value ? null : (_) => pickSchedule(),
                  ),
                ],
              ),
              if (serverLocked.value)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text('🔒 Máy chủ đang bị khoá nên chưa hẹn giờ được.', style: TextStyle(fontSize: 12, color: Bs.text2)),
                )
              else if (schedAt != null)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text('Máy chủ tự tạo đơn đúng giờ, kể cả khi tắt app.', style: TextStyle(fontSize: 12, color: Bs.text2)),
                ),
              if (open) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextButton.icon(
                        onPressed: busy ? null : addLine,
                        icon: const Icon(Icons.add_link),
                        label: const Text('Thêm link / dịch vụ khác vào cùng báo giá'),
                      ),
                    ),
                    if (cart.isNotEmpty)
                      TextButton(
                        onPressed: () => setState(() {
                          more = false;
                          link.clear();
                        }),
                        child: const Text('Thu gọn'),
                      ),
                  ],
                ),
              ],
              if (msg.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(msg, style: const TextStyle(color: Bs.red)),
                ),
            ],
          ),
        ),
        // Thanh dưới cố định: luôn thấy tổng tiền và nút chính, không phải cuộn.
        Material(
          elevation: 8,
          color: Theme.of(context).colorScheme.surface,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.own)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${n > 1 ? 'Tổng $n dòng · ' : ''}tiền gốc (không tính doanh thu)',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Bs.text2),
                          ),
                        ),
                        Text(
                          money(totalCost),
                          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: cs.primary),
                        ),
                      ],
                    )
                  else
                  Row(
                    children: [
                      Text(n > 1 ? 'Tổng $n $unit' : 'Khách trả', style: const TextStyle(color: Bs.text2)),
                      const SizedBox(width: 8),
                      // Tổng tiền lớn: thu nhỏ cho vừa thay vì tràn khỏi màn.
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Row(
                            children: [
                              // Chỉ hiện lại: giá sửa ở mục "Giá bán" / ô giá từng dòng, nên hai số không lệch nhau được.
                              Text(
                                sum > 0 ? money(sum) : '—',
                                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: cs.primary),
                              ),
                              if (sum > 0) ...[const SizedBox(width: 8), _pill('lãi ${money(sum - totalCost)}', sum >= totalCost ? Bs.green : Bs.red)],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (stepNames.isEmpty) _balanceRow(totalCost),
                  const SizedBox(height: 8),
                  // Đang làm: thay 2 nút bằng các bước (xong ✓ / đang chạy / chờ), để biết app đang làm gì.
                  AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 250),
                      child: stepNames.isNotEmpty
                          ? _progressView()
                          : widget.own
                          ? FilledButton.icon(
                              onPressed: busy ? null : placeNow,
                              icon: Icon(schedAt != null ? Icons.schedule : Icons.rocket_launch_outlined, size: 18),
                              label: Text(schedAt != null ? 'Hẹn lên đơn' : (n > 1 ? 'Tạo $n đơn' : 'Tạo đơn')),
                              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                            )
                          : Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: busy ? null : placeNow,
                                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                                    child: Text(
                                      schedAt != null
                                          ? (cust != null ? 'Đã trả, hẹn đơn' : 'Hẹn đơn')
                                          : (cust != null ? 'Đã trả, tạo đơn' : 'Tạo đơn ngay'),
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 3,
                                  child: FilledButton.icon(
                                    onPressed: busy ? null : sendQuote,
                                    icon: const Icon(Icons.send, size: 18),
                                    label: Text(busy ? 'Đang gửi…' : 'Gửi báo giá + QR'),
                                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                  // Tài khoản của máy tính thì sửa ở máy tính; đang dùng bản nhập trên điện thoại (hoặc chưa có) thì sửa ở đây.
                  if (stepNames.isEmpty && !widget.own && !bankFromPc)
                    TextButton(
                      onPressed: busy ? null : () async => await editBank(context) && mounted ? setState(() => msg = '') : null,
                      child: Text(
                        hasBank ? 'Nhận tiền: ${banks[invoice['bin']] ?? ''} · ${invoice['acc']} · Đổi' : 'Chưa có tài khoản ngân hàng để tạo QR · Nhập',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Chọn khách từ hộp thư đã lưu trên máy.
class _CustomerPicker extends StatefulWidget {
  final List<Conversation> list;
  const _CustomerPicker(this.list);
  @override
  State<_CustomerPicker> createState() => _CustomerPickerState();
}

class _CustomerPickerState extends State<_CustomerPicker> {
  String f = '';
  @override
  Widget build(BuildContext context) {
    final shown = widget.list.where((c) => foldVi(c.customerName).contains(f)).take(100).toList();
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .8,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                autofocus: true,
                onChanged: (v) => setState(() => f = foldVi(v.trim())),
                decoration: const InputDecoration(hintText: 'Tìm khách', prefixIcon: Icon(Icons.search)),
              ),
            ),
            Expanded(
              child: shown.isEmpty
                  ? Center(child: Text(widget.list.isEmpty ? 'Mở tab Hộp thư một lần để app nhớ danh sách khách.' : 'Không tìm thấy khách.'))
                  : ListView(
                      children: [
                        for (final c in shown)
                          ListTile(
                            leading: avatar(c.pic, c.customerName),
                            title: Text(c.customerName),
                            subtitle: Text(c.page.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                            onTap: () => Navigator.pop(context, c),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Lịch sử báo giá + đơn của khách đang chat (chung với PC), mới nhất trước.
Future<void> showCustomerHistory(BuildContext context, Conversation c) async {
  // Đang hiện thông báo khác thì "Đang tải đơn…" xếp hàng sau: xoá cả hàng, không đóng nhầm cái đang hiện.
  final msg = ScaffoldMessenger.of(context)..clearSnackBars();
  msg.showSnackBar(const SnackBar(content: Text('Đang tải đơn…'), duration: Duration(minutes: 3)));
  await Cloud.load(session.token!).catchError((_) {}); // lỗi mạng: dùng bản đã lưu trên máy
  msg.clearSnackBars();
  if (!context.mounted) return;
  final all = customerHistory(c.customerId, crmKey(c.page.id, c.customerName), quotes: Cloud.items('quotes'), orders: Cloud.items('orders'));
  final orders = all.where((x) => !x.containsKey('state'));
  final spent = orders
      .where((o) => o['status'] != 'cancelled' && !RegExp('cancel|refund', caseSensitive: false).hasMatch('${o['svcStatus']}'))
      .fold<num>(0, (s, o) => s + orderSell(o));
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (_) => SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .75,
        child: Column(
          children: [
            ListTile(
              title: Text('Đơn của ${c.customerName}', style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text('${orders.length} đơn · đã mua ${money(spent)}'),
            ),
            const Divider(height: 1),
            Expanded(
              child: all.isEmpty
                  ? const Center(child: Text('Khách chưa có báo giá hay đơn nào.'))
                  : ListView(
                      children: [
                        for (final x in all)
                          () {
                            final quote = x.containsKey('state');
                            final st = quote
                                ? (x['state'] == 'paid' ? 'Đã thu, chưa tạo đơn' : (quoteExpired(x) ? 'Báo giá hết hạn' : 'Chờ chuyển khoản'))
                                : orderStatusVi(x);
                            final color = quote
                                ? (x['state'] == 'paid' ? Bs.blue : (quoteExpired(x) ? Bs.text3 : Bs.amber))
                                : statusColor('${x['svcStatus'] ?? x['status'] ?? ''}');
                            final name = '${x['displayName'] ?? x['serviceName'] ?? (x['items'] as List?)?.firstOrNull?['name'] ?? 'Đơn'}';
                            return ListTile(
                              leading: platformLogo('$name ${x['serviceName'] ?? ''} ${x['link'] ?? ''}'),
                              onTap: quote ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) => OrderDetailScreen(x, c.pic))),
                              title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
                              subtitle: Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Wrap(
                                  spacing: 6,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    _pill(st, color),
                                    Text(
                                      '${shortDate(x['at'])}${quote ? ' · ${x['payCode']}' : (x['providerOrderId'] != null ? ' · #${x['providerOrderId']}' : '')}',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ],
                                ),
                              ),
                              trailing: Text(
                                money(quote ? (x['sell'] ?? 0) as num : orderSell(x)),
                                style: TextStyle(fontWeight: FontWeight.w700, color: color),
                              ),
                            );
                          }(),
                      ],
                    ),
            ),
          ],
        ),
      ),
    ),
  );
}
