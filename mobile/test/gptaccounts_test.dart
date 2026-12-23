import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/gptaccounts.dart';

void main() {
  final now = DateTime(2026, 12, 20, 12);
  test('nextGptAccount bỏ tài khoản đang dùng, hết hạn mức hoặc thiếu cookie, đi vòng', () {
    final l = [
      GptAccount('a', 'x'),
      GptAccount('b', 'x', now.subtract(const Duration(hours: 1)).millisecondsSinceEpoch),
      GptAccount('c', ''),
      GptAccount('d', 'x'),
    ];
    expect(nextGptAccount(l, 'a', now)?.email, 'd');
    expect(nextGptAccount(l, 'd', now)?.email, 'a');
    expect(nextGptAccount([GptAccount('a', 'x')], 'a', now), isNull);
    // Hết hạn mức quá 12 giờ thì dùng lại được.
    l[1].limitedAt = now.subtract(const Duration(hours: 13)).millisecondsSinceEpoch;
    expect(nextGptAccount(l, 'a', now)?.email, 'b');
    expect(nextGptAccount(l, '', now)?.email, 'a');
  });

  test('isGptLimit nhận thông báo giới hạn, không nhầm bài viết', () {
    expect(isGptLimit("You've hit the free plan limit for image generation requests. You can create more images in 3 hours."), isTrue);
    expect(isGptLimit('You have reached our limit of messages. Try again after 5:20 PM.'), isTrue);
    expect(isGptLimit('Bạn đã đạt giới hạn tạo ảnh của gói miễn phí.'), isTrue);
    expect(isGptLimit('Tăng tương tác cho Page của bạn hôm nay! Ưu đãi có hạn, đừng bỏ lỡ.'), isFalse);
    expect(isGptLimit('hit the limit ' * 100), isFalse); // dài như bài viết thì không xét
    expect(isGptLimit(''), isFalse);
    expect(isGptLimit('Đã xảy ra lỗi. Vui lòng thử lại sau.'), isFalse); // lỗi chung, không phải hết lượt
    expect(isGptLimit('Vui lòng thử lại sau 5 giờ.'), isTrue);
  });
}
