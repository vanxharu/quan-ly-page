/// Đánh giá Page (/{page}/ratings, trả lời được) và quảng cáo tuần này (/{act}/ads kèm insights)
/// cho màn Chi tiết Page.
library;

import 'api.dart';
import 'baostar.dart' show money;
import 'main.dart';
import 'msgbutton.dart' show adAccount;

typedef Review = ({String text, String who, bool positive, int? stars, DateTime at, String story});

List<Review> parseReviews(Map r) => [
  for (final j in (r['data'] as List? ?? const []).whereType<Map>())
    (
      text: '${j['review_text'] ?? ''}'.trim(),
      who: '${j['reviewer'] is Map ? j['reviewer']['name'] ?? '' : ''}',
      positive: j['recommendation_type'] != 'negative',
      stars: (j['rating'] as num?)?.toInt(),
      at: DateTime.tryParse('${j['created_time'] ?? ''}')?.toLocal() ?? DateTime(2000),
      story: '${j['open_graph_story'] is Map ? j['open_graph_story']['id'] ?? '' : ''}',
    ),
];

Future<List<Review>> loadReviews(FbPage p) async => parseReviews(
  await fbGet('/${p.id}/ratings', p.token, {
    'fields': 'created_time,recommendation_type,review_text,rating,reviewer{name},open_graph_story{id}',
    'limit': '10',
  }),
);

/// Trả lời đánh giá = bình luận vào bài đánh giá (open_graph_story) bằng tên Page.
Future<void> replyReview(FbPage p, Review r, String text) => fbPost('/${r.story}/comments', p.token, {'message': text});

typedef AdWeek = ({String name, String status, double spend, int reach, int messages});

/// Quảng cáo của Page [pageId] trong tài khoản quảng cáo, kèm số tuần này (tuần bắt đầu Chủ nhật như Business Suite).
/// Bỏ quảng cáo đã tắt mà tuần này không tiêu đồng nào.
List<AdWeek> parseAdsWeek(Map r, String pageId) {
  final out = <AdWeek>[];
  for (final j in (r['data'] as List? ?? const []).whereType<Map>()) {
    final c = j['creative'] is Map ? j['creative'] as Map : const {};
    final spec = c['object_story_spec'] is Map ? c['object_story_spec'] as Map : const {};
    if (!'${c['effective_object_story_id'] ?? ''}'.startsWith('${pageId}_') && '${spec['page_id'] ?? ''}' != pageId) continue;
    final ins = j['insights'] is Map && j['insights']['data'] is List && (j['insights']['data'] as List).isNotEmpty
        ? (j['insights']['data'] as List).first as Map
        : const {};
    var messages = 0;
    for (final a in (ins['actions'] as List? ?? const []).whereType<Map>()) {
      if (a['action_type'] == 'onsite_conversion.messaging_conversation_started_7d') messages = int.tryParse('${a['value']}') ?? 0;
    }
    final spend = double.tryParse('${ins['spend'] ?? 0}') ?? 0, status = '${j['effective_status'] ?? ''}';
    if (spend <= 0 && status != 'ACTIVE') continue;
    out.add((name: '${j['name'] ?? ''}', status: status, spend: spend, reach: int.tryParse('${ins['reach'] ?? 0}') ?? 0, messages: messages));
  }
  return out..sort((a, b) => b.spend.compareTo(a.spend));
}

Future<({List<AdWeek> ads, String currency})> loadAdsWeek(FbPage p) async {
  final t = session.token ?? '', act = await adAccount(t);
  final r = await fbGet('/$act/ads', t, {
    'fields':
        'name,effective_status,creative{effective_object_story_id,object_story_spec},insights.date_preset(this_week_sun_today){spend,reach,actions}',
    'limit': '200',
  });
  final cur = await fbGet('/$act', t, {'fields': 'currency'}).then((a) => '${a['currency'] ?? ''}', onError: (_) => '');
  return (ads: parseAdsWeek(r, p.id), currency: cur);
}

String spendText(double v, String currency) => currency.isEmpty || currency == 'VND' ? money(v) : '${v.toStringAsFixed(2)} $currency';
