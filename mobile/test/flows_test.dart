import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/flows.dart';

void main() {
  test('sample flows are valid and send the approved templates', () {
    final price = {'name': 'Bảng giá theo nền tảng', 'steps': priceSteps('s1')};
    final all = [price, ...sampleFlows('11111111-1111-1111-1111-111111111111')];
    expect(all.map(flowProblem), everyElement(isNull));
    final steps = (price['steps'] as List).cast<Map>();
    expect(steps.where((s) => s['tpl'] != null).map((s) => s['tpl']), ['bgfb', 'bgtt', 'bgig', 'bgyt', 'combo', 'live']);
    final cards = (steps.first['cards'] as List).cast<Map>();
    expect(cards.length, 7);
    expect(cards.every((c) => (c['buttons'] as List).length <= 3 && '${c['image']}'.endsWith('.jpg')), isTrue);
    expect((cards.first['buttons'] as List)[1], {'title': 'Đặt đơn', 'order': true, 'platform': 'Facebook'});
    expect(((all[1]['steps'] as List).first as Map)['tpl'], 'chao');
  });
  test('stepLabel names a block for the chat picker', () {
    expect(stepLabel({'id': 'bg1', 'tpl': 'bgfb'}), 'Tin mẫu /bgfb');
    expect(
      stepLabel({
        'id': 's1',
        'text': 'Chào bạn\nDòng 2',
        'cards': [
          {'title': 'Facebook'},
          {'title': 'TikTok'},
        ],
      }),
      'Chào bạn · 🃏 Facebook · TikTok',
    );
    expect(stepLabel({'id': 'x'}), 'Bước x');
  });
  test('flowProblem catches broken targets', () {
    expect(flowProblem({'name': '', 'steps': []}), isNotNull);
    expect(
      flowProblem({
        'name': 'x',
        'steps': [
          {
            'id': 's1',
            'text': 'hi',
            'buttons': [
              {'title': 'a', 'next': 's9'},
            ],
          },
        ],
      }),
      contains('đã xoá'),
    );
    expect(
      flowProblem({
        'name': 'x',
        'steps': [
          {
            'id': 's1',
            'text': 'hi',
            'buttons': [
              {'title': 'a'},
            ],
          },
        ],
      }),
      contains('chưa chọn'),
    );
  });
}
