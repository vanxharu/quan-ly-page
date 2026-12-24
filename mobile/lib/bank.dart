// Tự nhận khách đã chuyển khoản: đọc thông báo biến động số dư của app ngân hàng (BankListener.kt đưa sang),
// tìm mã thanh toán DV… trong nội dung + số tiền, khớp báo giá → đánh dấu đã nhận tiền, tuỳ chọn tạo đơn Baostar luôn.
// Chạy ở luồng nền riêng (bankMain), cả khi app đã tắt.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart' show ApiError, friendlyError;
import 'baostar.dart';
import 'cloud.dart';
import 'notify.dart';
import 'theme.dart';
import 'ticket.dart';

const bankChannel = MethodChannel('quanlypage/bank');

/// Mã thanh toán (newPayCode) trong nội dung. Ngân hàng hay viết hoa, chèn/bỏ dấu cách → bỏ khoảng trắng rồi tìm.
/// Tìm chồng lấn: "thanh toan DV DV28SGHQ" → "DVDV28SG" không được nuốt mất mã thật DV28SGHQ.
List<String> payCodesIn(String text) =>
    RegExp(r'(?=(DV[A-Z2-9]{6}))').allMatches(text.toUpperCase().replaceAll(RegExp(r'\s'), '')).map((m) => m[1]!).toSet().toList();

/// Số điện thoại quốc tế "+84 901 234 567" / "+84901234567" (ví hay ghi người gửi): không phải số tiền.
/// Sau 84 là đầu số 1–9 (số tiền "+84.000.000.000" có 0 sau 84 nên không bị bỏ nhầm).
final _intlPhone = RegExp(r'\+\s*84[\s.\-]?[1-9](?:[\s.\-]?\d){7,9}(?![\d.,]*\d)');

/// Số tiền vào: "+10,000 VND", "+ 10.000đ", "PS:+10,000". Không có dấu + (tiền ra / không rõ) → null.
num? bankAmount(String text) {
  num? least;
  for (final m in RegExp(r'\+\s*(\d[\d.,]*)').allMatches(text.replaceAll(_intlPhone, ' '))) {
    // "+50,000.00.": dấu chấm cuối câu không phải của số tiền.
    final raw = m[1]!.replaceFirst(RegExp(r'[.,]+$'), '').replaceFirst(RegExp(r'[.,]\d{2}$'), '').replaceAll(RegExp(r'[.,]'), ''); // bỏ phần lẻ "10,000.00"
    final v = num.tryParse(raw);
    // Nhiều số "+": lấy số nhỏ nhất. Khách tự gõ nội dung chuyển khoản, ghi "+9.000.000" không được tính là đã trả.
    if (v != null && (least == null || v < least)) least = v;
  }
  return least;
}

/// Mã ngân hàng ngắn: chỉ khớp khi đứng thành nguyên một từ ("com.vib.myvib2" có, "com.vibe.chat" không).
const _bankExact = {
  'acb', 'vcb', 'tcb', 'bidv', 'mb', 'tpb', 'vpb', 'vib', 'hdb', 'shb', 'ocb', 'msb', 'lpb', 'bvb', 'scb', 'ncb', 'uob', 'cake', 'timo', //
  'ipay', 'seab', 'exim', 'agri', 'hsbc', 'cimb',
};

/// Tên dài, đặc trưng: từ bắt đầu bằng tên này là đủ ("vietcombank", "momotransfer", "agribank3g").
const _bankPrefix = [
  'vietcom', 'techcom', 'vietin', 'mbmobile', 'sacom', 'lienviet', 'kienlong', 'pvcom', 'baoviet', 'ubank', 'momo', 'zalopay', 'vnpay', //
  'viettelmoney', 'shinhan', 'woori',
];

/// Chỉ tin thông báo của app ngân hàng / ví: khách nhắn Messenger "DV… +10.000" không được tính là đã trả.
/// So theo từ nguyên (tách tên gói / nhãn theo . _ - khoảng trắng), không theo chuỗi con: "com.vibe.chat" không phải VIB.
bool isBankApp(String pkg, String app) {
  final s = '$pkg $app'.toLowerCase();
  if (RegExp(r'facebook|orca|messenger|zalo(?!pay)|telegram|whatsapp|viber|messaging|\bsms\b|mms|gmail|mail|quanlypage').hasMatch(s)) return false;
  if (s.contains('ngân hàng')) return true;
  final ws = s.split(RegExp(r'[.\s_\-]+')).where((t) => t.isNotEmpty).toList();
  // Nhãn nhiều từ ("Viettel Money"): xét thêm cặp từ liền nhau ghép lại.
  for (final t in [...ws, for (var i = 0; i + 1 < ws.length; i++) ws[i] + ws[i + 1]]) {
    // "bank" trong từ: vietinbank, mbanking, smartbanking, vpbankonline…
    if (t.contains('bank') || _bankExact.contains(t) || _bankPrefix.any(t.startsWith)) return true;
  }
  return false;
}

/// Ví có trò chuyện: tin nhắn của người lạ cũng hiện thành thông báo của ví, gõ "+500.000 DV…" là giả được tiền vào.
bool isChatWallet(String pkg, String app) => RegExp(r'momo|zalopay').hasMatch('$pkg $app'.toLowerCase());

/// Kết quả khớp 1 thông báo: báo giá (null = không thấy), mã, số tiền.
typedef BankMatch = ({Map? quote, String code, num amount});

BankMatch? matchBank(String text, List<Map> quotes) {
  final codes = payCodesIn(text);
  if (codes.isEmpty) return null;
  final amount = bankAmount(text);
  if (amount == null) return null;
  for (final c in codes) {
    final q = quotes.where((q) => '${q['payCode']}'.toUpperCase() == c && ['quote', 'paid'].contains(q['state'] ?? 'quote')).firstOrNull;
    if (q != null) return (quote: q, code: c, amount: amount);
  }
  return (quote: null, code: codes.first, amount: amount);
}

/// Số dư Baostar (VND hoặc USD theo tỉ giá) đủ trả giá gốc báo giá.
bool enoughBalance(num bal, String cur, num cost, num rate) => (cur.toUpperCase() == 'USD' ? bal * rate : bal) >= cost;

/// Kết quả xử lý 1 thông báo (ghi vào Lịch sử nhận tiền). kind: ok | check | short | dup | nomatch | nocode | out
/// (+ 'error': chưa xử lý được, xem bankErrorLog).
typedef BankResult = ({String kind, String label, Map? quote, String code, num? amount, List<String> codes});

BankResult classifyBank(String text, List<Map> quotes) {
  final codes = payCodesIn(text), amount = bankAmount(text);
  BankResult r(String kind, String label, [Map? q, String? code]) =>
      (kind: kind, label: label, quote: q, code: code ?? codes.firstOrNull ?? '', amount: amount, codes: codes);
  if (amount == null) return r('out', 'Tiền ra / không rõ số tiền');
  if (codes.isEmpty) return r('nocode', 'Không thấy mã DV…');
  final m = matchBank(text, quotes)!, q = m.quote;
  if (q == null) return r('nomatch', 'Mã không khớp báo giá nào');
  final who = '${q['customer']?['name'] ?? 'khách'} · ${m.code}', due = quoteDue(q);
  if (q['state'] == 'paid') return r('dup', 'Báo giá $who đã thu từ trước', q, m.code);
  if (amount < due) return r('short', 'Thiếu tiền (cần ${money(due)}, nhận ${money(amount)})', q, m.code);
  return r('ok', 'Đã khớp báo giá $who', q, m.code);
}

/// Ghi báo giá đã nhận tiền qua ngân hàng (luồng nền và gán tay trong Lịch sử nhận tiền dùng chung).
Future<void> markBankPaid(Map q) async {
  final p = paidQuote(q)..['paidVia'] = 'bank';
  await Cloud.saveList('quotes', upsert: [p]);
  q.addAll(p); // chỉ đổi sau khi lưu được: lưu lỗi mà đã đổi thì lần thử lại tưởng "đã thu từ trước" và bỏ qua khoản tiền
}

/// Lịch sử nhận tiền: 50 thông báo ngân hàng gần nhất trên máy, mới nhất trước.
const bankLogKey = 'bankLog';
List<Map> pushBankLog(List<Map> log, Map e) => [e, ...log].take(50).toList();

Future<List<Map>> readBankLog() async {
  final p = await SharedPreferences.getInstance();
  await p.reload(); // luồng nền ghi ở isolate khác: bỏ bản nhớ đệm cũ
  try {
    return (jsonDecode(p.getString(bankLogKey) ?? '[]') as List).whereType<Map>().toList();
  } catch (_) {
    return [];
  }
}

Future<void> saveBankLog(List<Map> log) async => (await SharedPreferences.getInstance()).setString(bankLogKey, jsonEncode(log));
Future<void> addBankLog(Map e) async => saveBankLog(pushBankLog(await readBankLog(), e));

/// Bật tự tạo đơn Baostar sau khi khớp đủ tiền.
const bankAutoRunKey = 'bankAutoRun';

Future<void>? _running;

/// Luồng nền (BankListener.kt chạy hàm này khi có thông báo ngân hàng đầu tiên, sau đó gọi 'wake').
@pragma('vm:entry-point')
Future<void> bankMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  bankChannel.setMethodCallHandler((c) async {
    if (c.method == 'wake') await processBank();
  });
  await processBank();
}

/// Xử lý lần lượt (2 thông báo sát nhau không chạy song song).
Future<void> processBank() => _running = (_running ?? Future.value()).then((_) => _process()).catchError((Object e) {
  debugPrint('bank: lỗi xử lý thông báo ngân hàng: ${friendlyError(e)}');
});

/// Xử lý từng thông báo riêng: một mục lỗi (Cloud/máy chủ/Baostar) không làm mất các mục còn lại của hàng chờ
/// (hàng chờ bên Kotlin đã bị lấy ra, không có lần sau). Mục lỗi → [failed] (ghi lịch sử + báo người dùng).
Future<void> processBankItems(List<Map> items, Future<void> Function(Map i) handle, Future<void> Function(Map i, Object e) failed) async {
  for (final i in items) {
    try {
      await handle(i);
    } catch (e) {
      await failed(i, e);
    }
  }
}

/// Dòng Lịch sử nhận tiền cho thông báo chưa xử lý được (kind 'error'): vẫn gán tay được cho báo giá.
Map bankErrorLog(Map i, Object e, Object at) {
  final text = '${i['text']}';
  return {
    'at': at,
    'app': '${i['app']}'.isEmpty ? '${i['pkg']}' : '${i['app']}',
    'pkg': '${i['pkg']}',
    'amount': bankAmount(text),
    'codes': payCodesIn(text),
    'kind': 'error',
    'label': 'Chưa xử lý được: ${friendlyError(e)}',
  };
}

Future<void> _failed(Map i, Object e) async {
  debugPrint('bank: không xử lý được thông báo của ${i['pkg']}: ${friendlyError(e)}');
  final entry = bankErrorLog(i, e, now());
  try {
    await addBankLog(entry);
  } catch (err) {
    debugPrint('bank: không ghi được lịch sử nhận tiền: $err');
  }
  final amount = entry['amount'] as num?;
  if (amount == null) return; // tiền ra / không rõ số tiền: không cần báo
  try {
    await bankAlert(
      'Có tiền vào, chưa khớp báo giá',
      'Nhận ${money(amount)} theo thông báo ${entry['app']}. Bấm vào đây để gán cho báo giá. (${e is ApiError && e.locked ? 'Máy chủ đang bị khoá' : friendlyError(e)})',
      openLog: true,
    );
  } catch (err) {
    debugPrint('bank: không hiện được thông báo: $err'); // không chặn các mục sau trong hàng chờ
  }
}

Future<void> _process() async {
  final raw = await bankChannel.invokeMethod<String>('take') ?? '[]';
  final items = (jsonDecode(raw) as List).whereType<Map>().where((i) => isBankApp('${i['pkg']}', '${i['app']}')).toList();
  if (items.isEmpty) return;
  await initNotify();
  final user = await const FlutterSecureStorage().read(key: 'fbToken') ?? '';
  Object? loadError;
  try {
    if (user.isEmpty) throw ApiError('App chưa đăng nhập, mở app đăng nhập để tự nhận chuyển khoản.');
    await Cloud.load(user);
  } catch (e) {
    loadError = e; // không có báo giá để khớp: từng mục vào Lịch sử nhận tiền dạng lỗi, không bỏ mất
  }
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload(); // luồng nền sống lâu: Văn vừa tắt "tự tạo đơn" ở màn Cài đặt thì phải thấy ngay
  final auto = prefs.getBool(bankAutoRunKey) ?? true;
  await processBankItems(items, (i) async {
    if (loadError != null) throw loadError;
    await _handle(i, auto);
  }, _failed);
}

Future<void> _handle(Map i, bool auto) async {
  var r = classifyBank('${i['text']}', Cloud.items('quotes'));
  if (r.kind == 'ok' && isChatWallet('${i['pkg']}', '${i['app']}')) {
    r = (kind: 'check', label: 'Ví báo có tiền, mở ví kiểm tra rồi gán tay', quote: r.quote, code: r.code, amount: r.amount, codes: r.codes);
  }
  final from = '${i['app']}'.isEmpty ? '${i['pkg']}' : '${i['app']}';
  await addBankLog({'at': now(), 'app': from, 'pkg': '${i['pkg']}', 'amount': r.amount, 'codes': r.codes, 'kind': r.kind, 'label': r.label})
      .catchError((_) {}); // lỗi ghi lịch sử không được chặn nhận tiền
  final q = r.quote, amount = r.amount ?? 0, code = r.code;
  if (r.kind == 'nomatch') {
    await bankAlert('Nhận ${money(amount)} · $code', 'Không thấy báo giá chờ trả có mã này (đã tạo đơn hoặc huỷ?). Theo thông báo $from.');
    return;
  }
  if (q == null || r.kind == 'dup') return; // tiền ra / không mã / thông báo lặp lại, đã xác nhận tay
  final name = '${q['customer']?['name'] ?? 'khách'}';
  if (r.kind == 'short') {
    await bankAlert('Khách chuyển thiếu: $name', 'Nhận ${money(amount)}, báo giá $code cần ${money(quoteDue(q))}. Kiểm tra rồi xác nhận tay.');
    return;
  }
  if (r.kind == 'check') {
    await bankAlert('$from báo nhận ${money(amount)} · $name', 'Mở ví xem tiền đã vào thật chưa, rồi bấm vào đây để gán cho báo giá $code.', openLog: true);
    return;
  }
  await markBankPaid(q);
  if (!auto || scheduledLater(q)) {
    await bankAlert(
      'Đã nhận ${money(amount)} · $name',
      scheduledLater(q) ? 'Báo giá $code sẽ lên đơn lúc ${whenText(scheduleOf(q))}.' : 'Báo giá $code đã thu. Mở app bấm Tạo đơn.',
    );
    return;
  }
  try {
    final cost = linesOf(q).where((l) => lineOrderId(l).isEmpty).fold<num>(0, (s, l) => s + ((l['cost'] ?? 0) as num));
    final (bal, cur) = await (await BaostarStore.load()).balanceInfo();
    if (!enoughBalance(bal, cur, cost, usdRate)) {
      // Ghi lỗi để báo giá có trong "Chạy lại báo giá lỗi" sau khi nạp tiền.
      await Cloud.saveList('quotes', upsert: [{...q, 'lastError': 'Số dư Baostar không đủ (cần ~${money(cost)})'}]).catchError((_) {});
      await bankAlert('Đã nhận ${money(amount)} · $name', 'Số dư Baostar không đủ (còn $bal $cur, cần ~${money(cost)}). Nạp tiền rồi mở app bấm Tạo đơn.');
      return;
    }
    final ids = await placeQuote(q);
    final told = await sendAsPage('${q['pageKey'] ?? ''}', '${q['psid'] ?? ''}', await orderDoneMsg(q, ids));
    await bankAlert(
      'Đã nhận ${money(amount)} · $name',
      'Đã tạo đơn ${ids.map((i) => '#$i').join(', ')}${told ? ' và nhắn khách' : ' (chưa nhắn được khách)'}.',
    );
    if (told) await sendOrderTicket(await savedPage('${q['pageKey'] ?? ''}'), '${q['psid'] ?? ''}', TicketKind.paid, [q], ids: ids);
  } catch (e) {
    // Mất kết nối lúc tạo đơn: Baostar có thể đã tạo, không bảo "tạo lại" (tránh trừ tiền 2 lần).
    final unsure = '$e'.contains(uncertainMsg);
    // Lỗi trước khi tạo dòng nào (không hỏi được số dư, mạng rớt): vẫn phải có trong "Chạy lại báo giá lỗi".
    final cur = Cloud.items('quotes').where((x) => x['id'] == q['id']).firstOrNull;
    if (cur != null && '${cur['lastError'] ?? ''}'.isEmpty) {
      await Cloud.saveList('quotes', upsert: [{...cur, 'lastError': 'Tạo đơn lỗi: ${friendlyError(e)}'}]).catchError((_) {});
    }
    await bankAlert(
      'Đã nhận ${money(amount)} · $name',
      unsure ? 'Tạo đơn chưa rõ kết quả (mất kết nối). Kiểm tra Lịch sử đơn trên Baostar trước khi tạo lại.' : 'Tạo đơn lỗi: ${friendlyError(e)}. Mở app tạo lại.',
    );
  }
}

/// Đã cho app đọc thông báo chưa (Cài đặt).
final bankOk = ValueNotifier<bool?>(null);
const _main = MethodChannel('quanlypage/update');
Future<void> checkBank() async => bankOk.value = await _main.invokeMethod<bool>('bankOk').catchError((_) => false) ?? false;
Future<void> askBank() => _main.invokeMethod('bankAsk').catchError((_) => null);

/// Lịch sử nhận tiền: xem luồng nền đã đọc được gì từ thông báo ngân hàng, gán tay tiền không mã cho báo giá.
class BankLogScreen extends StatefulWidget {
  const BankLogScreen({super.key});
  @override
  State<BankLogScreen> createState() => _BankLogScreenState();
}

class _BankLogScreenState extends State<BankLogScreen> {
  List<Map>? log;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    final l = await readBankLog();
    if (mounted) setState(() => log = l);
  }

  void snack(String m) => mounted ? ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m))) : null;

  static Color color(String kind) => switch (kind) {
    'ok' || 'dup' => Bs.green,
    'short' || 'check' => Bs.amber,
    'nocode' || 'nomatch' || 'error' => Bs.red,
    _ => Bs.text2,
  };

  bool busy = false; // chạm 2 lần "Gán cho báo giá…" lúc đang tải: chỉ mở 1 bảng chọn

  Future<void> assign(Map e) async {
    if (busy) return;
    busy = true;
    try {
      await _assign(e);
    } finally {
      busy = false;
    }
  }

  Future<void> _assign(Map e) async {
    final amount = e['amount'] as num;
    try {
      await Cloud.load(Cloud.token!);
    } catch (err) {
      if (err is! ApiError || !err.locked) return snack('Không đọc được báo giá: ${friendlyError(err)}');
    }
    if (!mounted) return;
    final waiting = Cloud.items('quotes').where((q) => (q['state'] ?? 'quote') == 'quote').toList()
      ..sort((a, b) => (quoteDue(a) - amount).abs().compareTo((quoteDue(b) - amount).abs())); // gần số tiền nhất lên đầu
    if (waiting.isEmpty) return snack('Không có báo giá nào đang chờ trả');
    final q = await showModalBottomSheet<Map>(
      context: context,
      showDragHandle: true,
      builder: (c) => ListView(
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('Gán ${money(amount)} cho báo giá', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
          for (final q in waiting)
            ListTile(
              title: Text('${q['customer']?['name'] ?? 'khách'} · ${q['payCode']}'),
              subtitle: Text('Cần trả ${money(quoteDue(q))}'),
              trailing: quoteDue(q) == amount ? const BsTag('Đúng số tiền', color: Bs.green) : null,
              onTap: () => Navigator.pop(c, q),
            ),
        ],
      ),
    );
    if (q == null || !mounted) return;
    final due = quoteDue(q), name = '${q['customer']?['name'] ?? 'khách'}';
    final ok = await confirm(
      context,
      'Gán ${money(amount)} cho $name?',
      amount < due
          ? 'Số nhận ít hơn số cần trả (${money(due)}). Báo giá ${q['payCode']} vẫn được ghi là đã thu đủ.'
          : 'Báo giá ${q['payCode']} được ghi là đã nhận tiền qua ngân hàng.',
    );
    if (!ok) return;
    try {
      final f = await freshQuote(q); // bảng chọn mở lâu: báo giá có thể đã đổi
      if (f['state'] == 'paid') return snack('Báo giá ${q['payCode']} vừa được ghi đã thu ở nơi khác. Khoản ${money(amount)} này CHƯA gán, xem lại rồi gán cho báo giá đúng.');
      await markBankPaid(f);
    } catch (err) {
      return snack('Chưa ghi được, thử lại: ${friendlyError(err)}');
    }
    final l = await readBankLog(), i = l.indexWhere((x) => x['at'] == e['at'] && x['pkg'] == e['pkg']);
    if (i >= 0) l[i] = {...l[i], 'kind': 'ok', 'label': 'Đã gán tay cho báo giá $name · ${q['payCode']}'};
    await saveBankLog(l);
    snack(scheduledLater(q) ? 'Đã ghi nhận, đơn lên lúc ${whenText(scheduleOf(q))}' : 'Đã ghi nhận. Vào tab Đơn hàng bấm Tạo đơn.');
    reload();
  }

  @override
  Widget build(BuildContext context) {
    final l = log;
    return Scaffold(
      appBar: AppBar(title: const Text('Lịch sử nhận tiền')),
      body: l == null
          ? const BsLoading()
          : RefreshIndicator(
              onRefresh: reload,
              child: l.isEmpty
                  ? ListView(
                      children: const [
                        Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            'Chưa có thông báo ngân hàng nào. Khi app ngân hàng báo biến động số dư, app sẽ ghi lại ở đây (50 lần gần nhất).',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Bs.text2),
                          ),
                        ),
                      ],
                    )
                  : ListView(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      children: [
                        BsGroup(
                          children: [
                            for (final e in l)
                              ListTile(
                                title: Text(e['amount'] == null ? '${e['app']}' : '+${money(e['amount'] as num)} · ${e['app']}'),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${whenText((e['at'] as num).toInt())}'
                                      '${(e['codes'] as List? ?? []).isEmpty ? '' : ' · ${(e['codes'] as List).join(', ')}'}',
                                    ),
                                    const SizedBox(height: 4),
                                    Wrap(
                                      spacing: 8,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        BsTag('${e['label']}', color: color('${e['kind']}')),
                                        if (['nocode', 'nomatch', 'error', 'check'].contains(e['kind']) && e['amount'] != null)
                                          TextButton(onPressed: () => assign(e), child: const Text('Gán cho báo giá…')),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
            ),
    );
  }
}
