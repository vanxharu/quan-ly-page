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

  test('reels: lượt phát / người xem từ video_insights, thiếu số thì -1, link tương đối thành link đầy đủ', () {
    final l = parseReels({
      'data': [
        {
          'id': '1',
          'description': 'Reel A',
          'created_time': '2026-12-20T03:00:00+0000',
          'permalink_url': '/reel/1/',
          'video_insights': {
            'data': [
              {'name': 'blue_reels_play_count', 'values': [{'value': 1500}]},
              {'name': 'post_impressions_unique', 'values': [{'value': 900}]},
            ],
          },
        },
        {'id': '2', 'updated_time': 1766199600},
      ],
    });
    expect(l.map((x) => (x.id, x.text, x.plays, x.viewers, x.link)), [
      ('1', 'Reel A', 1500, 900, 'https://www.facebook.com/reel/1/'),
      ('2', '', -1, -1, 'https://www.facebook.com/reel/2'),
    ]);
    expect(l[1].at.year, 2025);
  });

  test('bài gắn thẻ Page', () {
    final l = parseTagged({
      'data': [
        {'id': 'U_1', 'message': ' Mua ở shop này ', 'from': {'name': 'Hà'}, 'created_time': '2026-12-20T03:00:00+0000'},
      ],
    });
    expect(l.map((x) => (x.who, x.text, x.link)), [('Hà', 'Mua ở shop này', 'https://www.facebook.com/U_1')]);
  });

  test('video Live: đang phát, đã phát, thiếu số', () {
    final l = parseLives({
      'data': [
        {'id': 'L1', 'title': 'Live sale', 'status': 'LIVE', 'live_views': 42, 'creation_time': '2026-12-20T03:00:00+0000', 'permalink_url': '/P/videos/1/', 'comments': {'summary': {'total_count': 7}}},
        {
          'id': 'L2',
          'description': ' Mô tả ',
          'status': 'VOD',
          'video': {
            'video_insights': {
              'data': [
                {'name': 'total_video_views', 'values': [{'value': 1300}]},
              ],
            },
          },
        },
      ],
    });
    expect(l.map((x) => (x.title, x.status, x.liveViews, x.views, x.comments, x.link)), [
      ('Live sale', 'LIVE', 42, -1, 7, 'https://www.facebook.com/P/videos/1/'),
      ('Mô tả', 'VOD', -1, 1300, -1, 'https://www.facebook.com/L2'),
    ]);
    expect(liveStatus('VOD'), 'Đã phát');
  });
}
