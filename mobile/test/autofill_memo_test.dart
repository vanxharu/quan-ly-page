import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/baostar.dart';

void main() {
  test('linkKind: link trang cá nhân / kênh là theo dõi, bài viết không đoán', () {
    expect(linkKind('https://www.instagram.com/pauline_ellis10k?hl=vi'), 'Theo dõi');
    expect(linkKind('https://www.instagram.com/p/Cabc123/'), isNull);
    expect(linkKind('https://www.instagram.com/reel/Cabc123/'), isNull);
    expect(linkKind('https://www.tiktok.com/@shop'), 'Theo dõi');
    expect(linkKind('https://www.tiktok.com/@shop/video/123'), isNull);
    expect(linkKind('https://youtube.com/@kenh'), 'Theo dõi');
    expect(linkKind('https://youtube.com/watch?v=1'), isNull);
    expect(linkKind('https://facebook.com/someone'), isNull);
  });

  test('parseAsk: tin hỏi cũ hơn (sau tin mới không nói gì) vẫn đoán được', () {
    expect(parseAsk(['https://www.instagram.com/pauline_ellis10k', 'Cho m stk nha', '70k 1k follow nha B']), ('Theo dõi', 1000));
  });

  test('lastBuy: nhớ số lượng + giá lần trước của chính khách, gộp cảm xúc, không cộng trùng đơn và báo giá', () {
    final tree = {'like-love': ('like', 'love')};
    final rows = [
      {'serviceId': 'like', 'qty': 600, 'sell': 30000, 'grp': 'A', 'lineId': 'l1', 'link': 'x', 'at': 10, 'psid': 'me'},
      {'serviceId': 'like-love', 'qty': 400, 'sell': 20000, 'grp': 'A', 'lineId': 'l2', 'link': 'x', 'at': 10, 'psid': 'me'},
      {'serviceId': 'like', 'qty': 600, 'sell': 30000, 'grp': 'A', 'lineId': 'l1', 'link': 'x', 'at': 11, 'psid': 'me'}, // đơn của dòng l1
      {'serviceId': 'like', 'qty': 5000, 'sell': 99000, 'grp': 'B', 'lineId': 'z', 'link': 'y', 'at': 5, 'psid': 'me'},
      {'serviceId': 'like', 'qty': 100, 'sell': 1000, 'grp': 'C', 'lineId': 'k', 'link': 'y', 'at': 50, 'psid': 'other'},
    ];
    expect(lastBuy(rows, 'like', tree, psid: 'me'), (1000, 50000));
    expect(lastBuy(rows, 'like', tree, psid: 'nobody'), isNull);
    expect(lastBuy(rows, 'follow', tree, psid: 'me'), isNull);
  });
}
