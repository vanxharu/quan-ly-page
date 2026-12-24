import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/bank.dart';

void main() {
  const acb = 'ACB: TK 83301(VND) + 10,000 luc 07:25 16/12/2026. So du 1,234,567. GD: MBVCB.1234.NGUYEN HOAI DOAN chuyen tien DV28SGHQ.CT tu 0123';
  test('finds pay code and incoming amount', () {
    expect(payCodesIn(acb), ['DV28SGHQ']);
    expect(payCodesIn('noi dung dv28 sghq'), ['DV28SGHQ']);
    expect(payCodesIn('thanh toan DV DV28SGHQ'), contains('DV28SGHQ'));
    expect(bankAmount(acb), 10000);
    expect(bankAmount('PS:+10.000đ'), 10000);
    expect(bankAmount('+150,000.00 VND'), 150000);
    expect(bankAmount('TK -10,000 DV28SGHQ'), isNull);
    // Khách tự gõ số tiền giả trong nội dung chuyển khoản: tính số nhỏ nhất.
    expect(bankAmount('ND: +9,000,000 DV28SGHQ. TK 123 +1,000 VND'), 1000);
    expect(bankAmount('TK 123 +1,000 VND. ND: +9,000,000 DV28SGHQ'), 1000);
    // Ví có trò chuyện: không tự nhận tiền theo thông báo.
    expect(isChatWallet('com.mservice.momotransfer', 'MoMo'), isTrue);
    expect(isChatWallet('com.VCB', 'Vietcombank'), isFalse);
  });
  test('only bank apps count', () {
    expect(isBankApp('mobile.acb.com.vn', 'ACB ONE'), isTrue);
    expect(isBankApp('com.VCB', 'Vietcombank'), isTrue);
    expect(isBankApp('com.mservice.momotransfer', 'MoMo'), isTrue);
    expect(isBankApp('com.facebook.orca', 'Messenger'), isFalse);
    expect(isBankApp('com.zing.zalo', 'Zalo'), isFalse);
    expect(isBankApp('com.google.android.apps.messaging', 'Tin nhắn'), isFalse);
  });
  test('matchBank picks the waiting quote', () {
    final qs = <Map>[
      {'payCode': 'DVAAAAAA', 'state': 'quote'},
      {'payCode': 'DV28SGHQ', 'state': 'quote', 'sell': 10000},
    ];
    final m = matchBank(acb, qs)!;
    expect(m.quote?['payCode'], 'DV28SGHQ');
    expect(m.amount, 10000);
    expect(matchBank(acb.replaceFirst('DV28SGHQ', 'DVZZZZZZ'), qs)!.quote, isNull);
    expect(matchBank('ACB: + 10,000 chuyen tien', qs), isNull);
  });
  test('enoughBalance converts USD', () {
    expect(enoughBalance(1, 'USD', 20000, 27000), isTrue);
    expect(enoughBalance(0.5, 'USD', 20000, 27000), isFalse);
    expect(enoughBalance(15000, 'VND', 20000, 27000), isFalse);
    expect(enoughBalance(25000, '', 20000, 27000), isTrue);
  });
  test('classifyBank labels each notification for the history', () {
    final qs = <Map>[
      {
        'payCode': 'DV28SGHQ',
        'state': 'quote',
        'sell': 10000,
        'customer': {'name': 'Lan'},
      },
      {'payCode': 'DVPAIDXX', 'state': 'paid', 'sell': 10000},
    ];
    final ok = classifyBank(acb, qs);
    expect((ok.kind, ok.label, ok.code, ok.amount), ('ok', 'Đã khớp báo giá Lan · DV28SGHQ', 'DV28SGHQ', 10000));
    expect(classifyBank(acb.replaceFirst('+ 10,000', '+ 5,000'), qs).label, 'Thiếu tiền (cần 10.000đ, nhận 5.000đ)');
    expect(classifyBank(acb.replaceFirst('DV28SGHQ', 'DVPAIDXX'), qs).kind, 'dup');
    expect(classifyBank(acb.replaceFirst('DV28SGHQ', 'DVZZZZZZ'), qs).kind, 'nomatch');
    expect(classifyBank('ACB: + 10,000 chuyen tien', qs).kind, 'nocode');
    final out = classifyBank('ACB: TK -10,000 DV28SGHQ', qs);
    expect((out.kind, out.quote), ('out', null));
  });
  test('bank log keeps newest 50', () {
    var log = <Map>[];
    for (var i = 0; i < 60; i++) {
      log = pushBankLog(log, {'at': i});
    }
    expect(log.length, 50);
    expect(log.first['at'], 59);
    expect(log.last['at'], 10);
  });
}
