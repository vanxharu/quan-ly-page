import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/baostar.dart';
import 'package:quanlypage/cloud.dart';

void main() {
  test('mergeList: newer edit wins, gone removes', () {
    final m = mergeList(
      {
        'items': [
          {'id': 'a', 'v': 1, 'updatedAt': 1},
          {'id': 'b', 'v': 1, 'updatedAt': 1},
        ],
        'gone': {},
      },
      {
        'items': [
          {'id': 'a', 'v': 2, 'updatedAt': 2},
        ],
        'gone': {'b': 5},
      },
    );
    expect((m['items'] as List).map((x) => '${x['id']}${x['v']}'), ['a2']);
  });

  test('qrUrl uses amount due and pay code', () {
    final u = qrUrl({'bin': '970422', 'acc': '0123', 'holder': 'NGUYEN VAN'}, {'sell': 70000, 'paidAmount': 20000, 'payCode': 'DVABC'});
    expect(u, contains('970422-0123-qr_only.png'));
    expect(u, contains('amount=50000'));
    expect(u, contains('addInfo=DVABC'));
    expect(qrUrl({}, {'sell': 1}), '');
  });

  test('parseMoney / crmKey', () {
    expect(parseMoney('70k'), 70000);
    expect(parseMoney('1.200.000'), 1200000);
    expect(crmKey('1', '  Ngọc   Anh '), '1|ngọc anh');
  });
}
