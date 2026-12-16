import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/post.dart';

void main() {
  test('withMessengerLine adds the m.me link once', () {
    expect(messengerLink('123'), 'https://m.me/123');
    expect(withMessengerLine('123', 'Giảm giá  '), 'Giảm giá\n\n💬 Nhắn tin cho Page: https://m.me/123');
    expect(withMessengerLine('123', ''), '💬 Nhắn tin cho Page: https://m.me/123');
    final once = withMessengerLine('123', 'A');
    expect(withMessengerLine('123', once), once);
  });
  test('postError explains missing permission', () {
    expect(postError('(#200) Requires pages_manage_posts permission'), contains('đăng nhập Facebook lại'));
    expect(postError('Lỗi mạng'), 'Lỗi mạng');
  });
}
