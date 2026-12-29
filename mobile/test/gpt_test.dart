import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/gpt.dart';
import 'package:quanlypage/post.dart';
import 'package:quanlypage/social.dart';

void main() {
  test('cleanPostText strips code fences', () {
    expect(cleanPostText('```\nXin chào #shop\n```'), 'Xin chào #shop');
    expect(cleanPostText('  Bài viết  '), 'Bài viết');
  });
  test('prompts include topic and page', () {
    final s = GptSettings();
    expect(postMessages(s, 'Giảm giá Tết', 'Shop A'), allOf(contains('Giảm giá Tết'), contains('Shop A')));
    expect(postMessages(s, '', ''), contains('Tự chọn một chủ đề'));
    expect(imageMessage(s, 'Nội dung'), allOf(contains('0899779488'), contains('Nội dung')));
    expect(imageMessage(s, 'Nội dung', followUp: true), contains('vừa viết ở trên'));
  });
  test('content rules are always sent, even with a custom prompt, and only once', () {
    final s = GptSettings(postPrompt: 'Lệnh riêng', imagePrompt: 'Ảnh riêng');
    expect(postMessages(s, 'x', ''), contains(safePostRules));
    expect(imageMessage(s, 'x'), contains(safeImageRules));
    expect(safePostRules.allMatches(fillSocialPrompt(postMessages(s, 'x', ''), nets: ['threads'])).length, 1);
    expect(fillSocialPrompt('mẫu riêng', nets: ['facebook', 'threads'], parts: 2), contains(safePostRules));
  });
  test('image size near 5:4 when the model allows it', () {
    expect(imageSize('gpt-image-2'), '1280x1024');
    expect(imageSize('gpt-image-1'), '1536x1024');
  });
  test('friendly OpenAI errors', () {
    expect(gptErrorText(401, '{}'), contains('Khoá API'));
    expect(gptErrorText(429, '{"error":{"message":"You exceeded your current quota"}}'), contains('hạn mức'));
    expect(gptErrorText(400, '{"error":{"message":"Bad model"}}'), 'Bad model');
  });
  test('isPng detects PNG header', () {
    expect(isPng([0x89, 0x50, 0x4E, 0x47, 0x0D]), isTrue);
    expect(isPng([0xFF, 0xD8, 0xFF, 0xE0, 0x00]), isFalse);
  });
  test('postLink: full post link, not just the id', () {
    expect(postLink('123_456'), 'https://www.facebook.com/123/posts/456');
    expect(postLink('789'), 'https://www.facebook.com/photo.php?fbid=789');
  });
  test('samePostId: finds a post that already went up, so it is not posted twice', () {
    final now = DateTime.utc(2026, 12, 17, 6, 25);
    final feed = [
      {'id': '1_old', 'message': 'Bài A #x', 'created_time': '2026-12-17T06:00:00+0000'},
      {'id': '1_new', 'message': 'Bài A #x\n\nNhắn tin: m.me/1', 'created_time': '2026-12-17T06:24:30+0000'},
    ];
    expect(samePostId(feed, 'Bài A  #x', now), '1_new');
    expect(samePostId(feed, 'Bài B', now), isNull);
    expect(samePostId(feed.sublist(0, 1), 'Bài A #x', now), isNull);
  });
  test('hashtags with Vietnamese accents; each image gets a different look, never a random subject', () {
    final s = GptSettings();
    expect(s.postPrompt, contains('có dấu'));
    expect(postMessages(s, '', ''), contains('CÓ DẤU'));
    final a = {for (var i = 0; i < 20; i++) imageMessage(s, 'Bài', rnd: Random(i))};
    expect(a.length, greaterThan(15));
    expect(imageMessage(s, 'Bài mẫu'), allOf(contains(imageMatchRules), isNot(contains('chủ thể:')), isNot(contains('bối cảnh:'))));
  });
}
