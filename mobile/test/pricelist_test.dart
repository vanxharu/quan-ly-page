import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/pricelist.dart';

void main() {
  test('parsePriceLines: unit per 1.000, fixed with qty, tier from text, bad lines kept aside', () {
    final (pk, bad) = parsePriceLines('Facebook | Tăng like bài viết | VIP | 60.000\nTikTok | Follow | - | 90k | 1000\nsai dòng\n\nYouTube | Sub | thường | 0');
    expect(pk.map((p) => p['name']), ['Facebook · Tăng like bài viết · VIP', 'TikTok · Follow']);
    expect(pk[0]['unitPrice'], 60);
    expect(pk[0]['kind'], 'unit');
    expect([pk[1]['kind'], pk[1]['qty'], pk[1]['price']], ['fixed', 1000, 90000]);
    expect(bad.length, 2);
    expect(pkgPrice(pk[0]), '60.000đ / 1.000');
  });

  test('shop price list parses fully', () {
    final (pk, bad) = parsePriceLines(shopPriceList);
    expect(pk.length, 35);
    expect(bad, isEmpty);
  });
  test('tierOf tách đuôi VIP / thường', () {
    expect(tierOf('Facebook · Like · VIP'), ('Facebook · Like', 'VIP'));
    expect(tierOf('Facebook · Like · thường'), ('Facebook · Like', 'thường'));
    expect(tierOf('Facebook · Comment'), ('Facebook · Comment', ''));
  });
}
