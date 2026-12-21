import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/pageextra.dart';

void main() {
  test('đánh giá: đề xuất / không đề xuất, thiếu tên và nội dung vẫn đọc được', () {
    final r = parseReviews({
      'data': [
        {'created_time': '2026-12-20T03:00:00+0000', 'recommendation_type': 'positive', 'review_text': ' Shop uy tín ', 'reviewer': {'name': 'Lan'}, 'open_graph_story': {'id': '9'}},
        {'created_time': '2026-12-19T03:00:00+0000', 'recommendation_type': 'negative', 'rating': 2},
      ],
    });
    expect(r.map((x) => (x.text, x.who, x.positive, x.stars, x.story)), [('Shop uy tín', 'Lan', true, null, '9'), ('', '', false, 2, '')]);
  });

  test('quảng cáo tuần: chỉ của Page này, bỏ quảng cáo đã tắt không tiêu, đếm tin nhắn, xếp theo tiền tiêu', () {
    Map ad(String name, String story, String status, Object? spend, [List actions = const []]) => {
      'name': name,
      'effective_status': status,
      'creative': {'effective_object_story_id': story},
      if (spend != null) 'insights': {'data': [{'spend': spend, 'reach': '120', 'actions': actions}]},
    };
    final l = parseAdsWeek({
      'data': [
        ad('A', 'P_1', 'ACTIVE', '50000', [{'action_type': 'onsite_conversion.messaging_conversation_started_7d', 'value': '4'}]),
        ad('B', 'Q_1', 'ACTIVE', '90000'), // Page khác
        ad('C', 'P_2', 'PAUSED', null), // đã tắt, tuần này không tiêu
        ad('D', 'P_3', 'PAUSED', '80000'),
        {'name': 'E', 'effective_status': 'ACTIVE', 'creative': {'object_story_spec': {'page_id': 'P'}}},
      ],
    }, 'P');
    expect(l.map((x) => (x.name, x.spend, x.messages)), [('D', 80000.0, 0), ('A', 50000.0, 4), ('E', 0.0, 0)]);
    expect(spendText(50000, 'VND'), '50.000đ');
    expect(spendText(1.5, 'USD'), '1.50 USD');
  });
}
