import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/social.dart';

void main() {
  test('fillSocialPrompt: điền chỗ trống và luôn thêm khung BÀI / BÌNH LUẬN n', () {
    final p = fillSocialPrompt(defaultSocialPrompts.first.text, topic: 'đề N5', link: 'https://drive.google.com/x', nets: ['threads', 'facebook'], parts: 2);
    expect(p, contains('về: đề N5'));
    expect(p, contains('Threads, Facebook'));
    expect(p, contains('Viết 2 bình luận'));
    expect(p, contains('BÀI:\n<nội dung bài>\nBÌNH LUẬN 1:\n<nội dung bình luận 1>\nBÌNH LUẬN 2:'));
    expect(p.contains('{'), isFalse);
    expect(fillSocialPrompt('x {số bình luận}'), isNot(contains('BÌNH LUẬN')));
  });
  test('parseSocialAnswer: tách bài + bình luận, chịu Markdown, bỏ lời dẫn', () {
    var r = parseSocialAnswer('Đây là bài cho bạn:\n**BÀI:**\nTặng mn đề N5 nha\nhttps://drive.google.com/x\n\n### Bình luận 1:\nWeb luyện dịch\nhttps://momo.app\nBÌNH LUẬN 2: Phần ba');
    expect(r.post, 'Tặng mn đề N5 nha\nhttps://drive.google.com/x');
    expect(r.comments, ['Web luyện dịch\nhttps://momo.app', 'Phần ba']);
    r = parseSocialAnswer('Bài đăng: một dòng\nBÌNH LUẬN:\n');
    expect(r.post, 'một dòng');
    expect(r.comments, isEmpty);
    expect(parseSocialAnswer('Chỉ có chữ').post, 'Chỉ có chữ');
  });
  test('viết riêng từng nơi: phong cách riêng, tách theo nhãn nơi, Instagram không còn địa chỉ link', () {
    const nets = ['facebook', 'threads', 'instagram'];
    final q = fillSocialPrompt('x', nets: nets, parts: 1);
    for (final n in nets) {
      expect(q, contains('=== ${n.toUpperCase()} ===\nBÀI:'));
      expect(q, contains(socialStyle[n]!));
    }
    expect(fillSocialPrompt('x', nets: ['threads']), isNot(contains('===')));
    final o = parseSocialNets('Đây nhé\n**=== FACEBOOK ===**\nBÀI:\nA\n#threads\nBÌNH LUẬN 1:\nhttps://a.vn\n### Threads:\nBÀI:\nB\nINSTAGRAM\nBÀI:\nC https://a.vn/x', nets);
    expect(o['facebook']!.post, 'A\n#threads');
    expect(o['facebook']!.comments, ['https://a.vn']);
    expect(o['threads']!.post, 'B');
    expect(o['instagram']!.post, 'C link ở trang cá nhân');
    expect(parseSocialNets('BÀI:\nchung', nets), isEmpty);
    expect(parseSocialNets('BÀI:\nmột', ['threads'])['threads']!.post, 'một');
  });
  test('checkSocialPost: giới hạn từng nền tảng', () {
    final now = DateTime(2026, 12, 27, 9);
    final jpg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]), png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0]);
    String c({Set<String> nets = const {'threads'}, String text = 'hi', List<String> cm = const [], List<Uint8List> img = const [], int pages = 1, DateTime? at, bool story = false}) =>
        checkSocialPost(nets: nets, text: text, comments: cm, images: img, fbPages: pages, at: at, story: story, now: now);
    expect(c(), '');
    expect(c(nets: {}), contains('Chọn ít nhất'));
    expect(c(text: 'x' * 501), contains('500 ký tự'));
    expect(c(cm: ['x' * 501]), contains('bình luận 1 dài 501'));
    expect(c(cm: List.filled(6, 'a')), contains('Tối đa 5'));
    expect(c(nets: {'instagram'}), contains('bắt buộc có ảnh'));
    expect(c(nets: {'instagram'}, img: [png]), contains('chỉ nhận ảnh JPG'));
    expect(c(nets: {'instagram'}, img: [jpg]), '');
    expect(c(nets: {'instagram'}, img: [jpg, jpg], story: true), contains('Story'));
    expect(c(nets: {'facebook'}, pages: 0), contains('chọn ít nhất một Page'));
    expect(c(nets: {'facebook'}, at: now.add(const Duration(minutes: 5))), contains('10 phút'));
    expect(c(nets: {'facebook'}, at: now.add(const Duration(hours: 1))), '');
  });
  test('splitIdea + pickTemplate: tách link, tự chọn kiểu bài', () {
    final i = splitIdea('tặng đề N5 https://drive.google.com/x nha');
    expect(i.link, 'https://drive.google.com/x');
    expect(i.topic, 'tặng đề N5 nha');
    const ids = ['tang', 'ban', 'hoi'];
    expect(pickTemplate('Áo thun cotton giá 99k', ids, 'tang'), 'ban');
    expect(pickTemplate('Mọi người học tiếng Nhật bằng app gì', ids, 'tang'), 'hoi');
    expect(pickTemplate('Học N5 mất bao lâu?', ids, 'tang'), 'hoi');
    expect(pickTemplate('Tài liệu N5 https://x.y', ids, 'hoi'), 'tang');
    expect(pickTemplate('Mẹo học kanji', ids, 'hoi'), 'hoi');
    expect(pickTemplate('bánh mì ngon', ids, 'tang'), 'tang');
    expect(pickTemplate('giá rẻ', ['tang'], 'tang'), 'tang');
  });
  test('nhiều link: link 1 vào bài, link 2 vào bình luận', () {
    final i = splitIdea('tặng đề N5 https://a.vn/x và web luyện dịch https://b.vn/y');
    expect(i.link, 'https://a.vn/x https://b.vn/y');
    expect(i.topic, 'tặng đề N5 và web luyện dịch');
    final p = fillSocialPrompt(defaultSocialPrompts.first.text, topic: i.topic, link: i.link, parts: 1);
    expect(p, contains('link 1: https://a.vn/x; link 2: https://b.vn/y'));
  });
}
