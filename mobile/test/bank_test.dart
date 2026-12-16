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
}
