// Tự nhận khách đã chuyển khoản: đọc thông báo biến động số dư của app ngân hàng (BankListener.kt đưa sang),
// tìm mã thanh toán DV… trong nội dung + số tiền, khớp báo giá → đánh dấu đã nhận tiền, tuỳ chọn tạo đơn Baostar luôn.
// Chạy ở luồng nền riêng (bankMain), cả khi app đã tắt.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'baostar.dart';
import 'cloud.dart';
import 'notify.dart';

const bankChannel = MethodChannel('quanlypage/bank');

/// Mã thanh toán (newPayCode) trong nội dung. Ngân hàng hay viết hoa, chèn/bỏ dấu cách → bỏ khoảng trắng rồi tìm.
/// Tìm chồng lấn: "thanh toan DV DV28SGHQ" → "DVDV28SG" không được nuốt mất mã thật DV28SGHQ.
List<String> payCodesIn(String text) =>
    RegExp(r'(?=(DV[A-Z2-9]{6}))').allMatches(text.toUpperCase().replaceAll(RegExp(r'\s'), '')).map((m) => m[1]!).toSet().toList();

/// Số tiền vào: "+10,000 VND", "+ 10.000đ", "PS:+10,000". Không có dấu + (tiền ra / không rõ) → null.
num? bankAmount(String text) {
  final m = RegExp(r'\+\s*(\d[\d.,]*)').firstMatch(text);
  if (m == null) return null;
  final raw = m[1]!.replaceFirst(RegExp(r'[.,]\d{2}$'), '').replaceAll(RegExp(r'[.,]'), ''); // bỏ phần lẻ "10,000.00"
  return num.tryParse(raw);
}

/// Chỉ tin thông báo của app ngân hàng / ví: khách nhắn Messenger "DV… +10.000" không được tính là đã trả.
bool isBankApp(String pkg, String app) {
  final s = '$pkg $app'.toLowerCase();
  if (RegExp(r'facebook|orca|messenger|zalo(?!pay)|telegram|whatsapp|viber|messaging|\bsms\b|mms|gmail|mail|quanlypage').hasMatch(s)) return false;
  return RegExp(
    r'bank|ngân hàng|acb|vcb|vietcom|techcom|tcb|bidv|vietin|ipay|agri|mbmobile|\bmb\b|tpb|vpb|sacom|vib|hdb|shb|ocb|msb|seab|lpb|lienviet|exim|namabank|'
    r'abbank|bvb|kienlong|pvcom|scb|baoviet|ncb|cake|timo|ubank|momo|zalopay|vnpay|viettelmoney|shinhan|woori|hsbc|uob|cimb',
  ).hasMatch(s);
}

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
Future<void> processBank() => _running = (_running ?? Future.value()).then((_) => _process()).catchError((_) {});

Future<void> _process() async {
  final raw = await bankChannel.invokeMethod<String>('take') ?? '[]';
  final items = (jsonDecode(raw) as List).whereType<Map>().where((i) => isBankApp('${i['pkg']}', '${i['app']}')).toList();
  if (items.isEmpty) return;
  await initNotify();
  final user = await const FlutterSecureStorage().read(key: 'fbToken') ?? '';
  if (user.isEmpty) return bankAlert('Có tiền vào nhưng app chưa đăng nhập', 'Mở app đăng nhập để tự nhận chuyển khoản.');
  await Cloud.load(user);
  final auto = (await SharedPreferences.getInstance()).getBool(bankAutoRunKey) ?? true;
  for (final i in items) {
    final m = matchBank('${i['text']}', Cloud.items('quotes'));
    if (m == null) continue;
    final q = m.quote, from = '${i['app']}'.isEmpty ? '${i['pkg']}' : '${i['app']}';
    if (q == null) {
      await bankAlert('Nhận ${money(m.amount)} · ${m.code}', 'Không thấy báo giá chờ trả có mã này (đã tạo đơn hoặc huỷ?). Theo thông báo $from.');
      continue;
    }
    if (q['state'] == 'paid') continue; // thông báo lặp lại / đã xác nhận tay
    final name = '${q['customer']?['name'] ?? 'khách'}', due = quoteDue(q);
    if (m.amount < due) {
      await bankAlert('Khách chuyển thiếu: $name', 'Nhận ${money(m.amount)}, báo giá ${m.code} cần ${money(due)}. Kiểm tra rồi xác nhận tay.');
      continue;
    }
    q
      ..['state'] = 'paid'
      ..['paidAmount'] = q['sell']
      ..['paidAt'] = now()
      ..['paidVia'] = 'bank';
    await Cloud.saveList('quotes', upsert: [q]);
    if (!auto || scheduledLater(q)) {
      await bankAlert(
        'Đã nhận ${money(m.amount)} · $name',
        scheduledLater(q) ? 'Báo giá ${m.code} sẽ lên đơn lúc ${whenText(scheduleOf(q))}.' : 'Báo giá ${m.code} đã thu. Mở app bấm Tạo đơn.',
      );
      continue;
    }
    try {
      final cost = linesOf(q).fold<num>(0, (s, l) => s + ((l['cost'] ?? 0) as num));
      final (bal, cur) = await (await BaostarStore.load()).balanceInfo();
      if (!enoughBalance(bal, cur, cost, usdRate)) {
        await bankAlert('Đã nhận ${money(m.amount)} · $name', 'Số dư Baostar không đủ (còn $bal $cur, cần ~${money(cost)}). Nạp tiền rồi mở app bấm Tạo đơn.');
        continue;
      }
      final ids = await placeQuote(q);
      final told = await sendAsPage('${q['pageKey'] ?? ''}', '${q['psid'] ?? ''}', orderDoneText(q, ids));
      await bankAlert(
        'Đã nhận ${money(m.amount)} · $name',
        'Đã tạo đơn ${ids.map((i) => '#$i').join(', ')}${told ? ' và nhắn khách' : ' (chưa nhắn được khách)'}.',
      );
    } catch (e) {
      await bankAlert('Đã nhận ${money(m.amount)} · $name', 'Tạo đơn lỗi: $e. Mở app tạo lại.');
    }
  }
}

/// Đã cho app đọc thông báo chưa (Cài đặt).
final bankOk = ValueNotifier<bool?>(null);
const _main = MethodChannel('quanlypage/update');
Future<void> checkBank() async => bankOk.value = await _main.invokeMethod<bool>('bankOk').catchError((_) => false) ?? false;
Future<void> askBank() => _main.invokeMethod('bankAsk').catchError((_) => null);
