// Mẫu bài khuyến mãi và gợi ý theo dịp. Dữ liệu và lời lệnh giống hệt phần PROMO trong extension/chatgpt-connector/protocol.js
// (extension/tests/promo.test.cjs so sánh).
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'theme.dart';

/// Tên dịp, tháng, ngày cuối của dịp, gợi ý bài, gợi ý ảnh. Tháng 0 = ngày đổi theo năm hoặc theo tháng (xem [promoDays]).
const promoOccasions = [
  ('Tết Nguyên đán', 0, 0, 'dọn nhà, sắm Tết, sum họp, lời chúc đầu xuân, tổng kết một năm làm ăn', 'hoa mai, hoa đào, bao lì xì đỏ, bánh chưng'),
  ('Trung thu', 0, 1, 'đêm trăng rằm, rước đèn, phá cỗ, quây quần cùng gia đình', 'đèn ông sao, trăng tròn, bánh trung thu'),
  ('Black Friday', 0, 2, 'mùa săn ưu đãi cuối tháng 11, danh sách những thứ chờ giảm mới mua', 'hộp quà đen vàng, thẻ treo, dải ruy băng'),
  ('Tết Dương lịch', 1, 1, 'khép lại năm cũ, việc còn dang dở, kế hoạch và khởi đầu năm mới', 'pháo giấy, tờ lịch sang trang, bình minh đầu năm'),
  ('Valentine', 2, 14, 'sự quan tâm, món quà nhỏ, cách nói lời thương với người mình quý', 'trái tim, hoa hồng, hộp sô-cô-la'),
  ('Quốc tế Phụ nữ 8/3', 3, 8, 'lời cảm ơn và sự trân trọng dành cho phụ nữ trong gia đình, công việc', 'bó hoa, thiệp, dải lụa'),
  ('Lễ 30/4 và 1/5', 5, 1, 'kỳ nghỉ dài, niềm vui ngày lễ lớn của đất nước, nghỉ ngơi sau những ngày làm việc', 'cờ đỏ sao vàng, vali du lịch, nắng hè'),
  ('Quốc khánh 2/9', 9, 2, 'niềm tự hào ngày lễ của đất nước, phố treo cờ, kỳ nghỉ bên gia đình', 'cờ đỏ sao vàng, phố xá rực rỡ, bầu trời xanh'),
  ('Phụ nữ Việt Nam 20/10', 10, 20, 'lời cảm ơn mẹ, vợ, chị em và những người phụ nữ Việt Nam quanh mình', 'hoa sen, áo dài, bó hoa'),
  ('Ngày sale 11/11', 11, 11, 'không khí ngày sale đôi, cảm giác chờ đúng ngày để chốt món mình cần', 'giỏ hàng khổng lồ, hộp quà, pháo giấy'),
  ('Ngày sale 12/12', 12, 12, 'đợt sale đôi cuối cùng của năm, chốt nốt những việc còn để dành', 'hộp quà xếp cao, tờ lịch tháng 12, pháo giấy'),
  ('Giáng sinh', 12, 25, 'không khí se lạnh cuối năm, đèn trang trí, quà tặng và những buổi hẹn bên nhau', 'cây thông, tất treo, hộp quà, bông tuyết'),
  ('Cuối tháng lãnh lương', 0, 3, 'cảm giác điện thoại báo lương về, tự thưởng cho mình, sắp xếp chi tiêu tháng mới', 'phong bì lương, tờ lịch cuối tháng, heo đất vui vẻ'),
];

/// Năm, mùng 1 Tết (tháng, ngày), rằm tháng Tám (tháng, ngày) theo lịch Việt Nam.
// shortcut: bảng tới năm 2035, sau đó Tết và Trung thu thôi được gợi ý; lúc đó thêm dòng mới.
const promoMoons = [
  (2027, 2, 6, 9, 15),
  (2028, 1, 26, 10, 3),
  (2029, 2, 13, 9, 22),
  (2030, 2, 2, 9, 12),
  (2031, 1, 23, 10, 1),
  (2032, 2, 11, 9, 19),
  (2033, 1, 31, 9, 8),
  (2034, 2, 19, 9, 26),
  (2035, 2, 8, 9, 16),
];

/// Mã, tên, tiêu đề trên ảnh, câu tả kiểu bài.
const promoKinds = [
  ('dip', 'Theo dịp', '', 'Bài này dành cho dịp {dịp}.'),
  ('giam', 'Giảm giá', 'Ưu đãi dịch vụ', 'Kiểu bài: thông báo giảm giá thật gọn, mức giảm nằm ngay câu đầu.'),
  ('combo', 'Combo', 'Ưu đãi combo', 'Kiểu bài: mức giảm dành cho khách dùng từ 2 dịch vụ trở lên; nói vì sao làm chung một chỗ thì tiện hơn.'),
  ('gio', 'Giờ vàng', 'Giờ vàng', 'Kiểu bài: ưu đãi giờ vàng, câu ngắn, nhịp nhanh, thời hạn đứng riêng một dòng.'),
  ('trian', 'Tri ân khách cũ', 'Tri ân khách cũ', 'Kiểu bài: tri ân khách đã từng dùng dịch vụ; lời cảm ơn chân thành trước, ưu đãi sau.'),
];

const promoPostRules =
    'Viết một bài KHUYẾN MÃI tiếng Việt cho Fanpage. {kiểu}\n- Ưu đãi duy nhất được nói tới: giảm {giảm}% dịch vụ. {thời hạn} Chép đúng con số, không thêm giá tiền, quà tặng, số suất hay điều kiện khác.\n- Chỉ gọi chung là "dịch vụ" hoặc "dịch vụ bên mình": không kể tên dịch vụ, không đoán Page bán gì.\n- Nêu ưu đãi trong ba dòng đầu, kết bằng một lời mời nhắn tin cho Page.\n- Giọng vui, tự nhiên, 60 đến 120 từ, kèm 2 đến 4 hashtag tiếng Việt có dấu.';
const promoDayRules =
    '- Cả bài phải gắn chặt với dịp {dịp}: câu mở đầu là một cảnh hoặc cảm xúc chỉ có ở dịp này ({gợi ý}), rồi dẫn tự nhiên sang ưu đãi. Lời chúc hoặc câu kết và ít nhất một hashtag cũng nói về dịp này. Nếu thay tên dịp khác vào mà bài vẫn đọc được thì phải viết lại.';
const promoAnyDay =
    'những chi tiết ai nghe cũng nhận ra đúng dịp này';
const promoImageRules =
    'Ảnh cho bài khuyến mãi, không khí rực rỡ, vui, như vừa nhận được món quà bất ngờ.';
const promoImageDayRules =
    ' Nhìn vào phải nhận ra ngay dịp {dịp}: ý tưởng chính dùng {gợi ý} ở tỉ lệ hoặc tình huống bất ngờ.';
const everydayRule =
    'Đây là bài thường ngày: chia sẻ điều hữu ích hoặc chuyện nghề, không rao bán, không nhắc giá hay khuyến mãi, trừ khi yêu cầu ở trên hoặc chủ đề nói khác. Bám vào một tình huống cụ thể, đời thường và chỉ ra ít nhất một cách làm áp dụng được ngay, không nói chung chung. Riêng câu cuối trước hashtag phải là lời mời khách nhắn tin cho Page để tham khảo dịch vụ, nối tự nhiên từ chuyện vừa viết, mỗi bài một cách nói (ý mẫu: "Bạn cần tham khảo dịch vụ bên mình thì cứ nhắn tin cho Page nhé"). Trong câu đó chỉ gọi chung là "dịch vụ" hoặc "dịch vụ bên mình", không kể tên hay đoán Page có dịch vụ gì. Không thay bằng câu hỏi suông hay lời mời nhắn tin kể chuyện, tâm sự; không tự ghi link hay số điện thoại.';

typedef PromoDay = ({String name, DateTime start, DateTime end});

/// Các dịp chưa qua, dịp gần nhất trước (ngày lễ đứng trước ngày lãnh lương). Gợi ý từ 3 ngày trước, Tết từ 14 ngày trước.
List<PromoDay> promoDays(DateTime now) {
  final today = DateTime(now.year, now.month, now.day), out = <PromoDay>[];
  void add(String name, DateTime end, [int lead = 3]) {
    if (!end.isBefore(today)) out.add((name: name, start: DateTime(end.year, end.month, end.day - lead), end: end));
  }

  for (var y = now.year; y <= now.year + 1; y++) {
    for (final (name, month, day, _, _) in promoOccasions) {
      if (month > 0) {
        add(name, DateTime(y, month, day));
      } else if (day == 2) {
        // Black Friday: ngày sau thứ Năm thứ tư của tháng 11.
        add(name, DateTime(y, 11, 23 + (DateTime.thursday - DateTime(y, 11, 1).weekday + 7) % 7));
      } else if (day == 3) {
        for (var m = 1; m <= 12; m++) {
          add(name, DateTime(y, m + 1, 0));
        }
      } else {
        for (final (year, tm, td, mm, md) in promoMoons.where((x) => x.$1 == y)) {
          day == 0 ? add(name, DateTime(year, tm, td - 1), 14) : add(name, DateTime(year, mm, md));
        }
      }
    }
  }
  final pay = promoOccasions.last.$1;
  return out..sort((a, b) {
    final byPay = (a.name == pay ? 1 : 0) - (b.name == pay ? 1 : 0), active = (a.start.isAfter(today) ? 1 : 0) - (b.start.isAfter(today) ? 1 : 0);
    return active != 0 ? active : (active == 0 && !a.start.isAfter(today) && byPay != 0 ? byPay : a.end.compareTo(b.end));
  });
}

/// Các dịp đang tới, gợi ý ngay hôm nay.
List<PromoDay> promoNow(DateTime now) => promoDays(now).where((d) => !d.start.isAfter(now)).toList();

/// Ưu đãi người dùng nhập; app chép đúng vào lệnh, AI không tự nghĩ ra.
class Promo {
  final String kind, occasion, until;
  final int percent;
  const Promo({this.kind = 'dip', this.occasion = '', required this.percent, this.until = ''});

  (String, String, String, String) get _kind => promoKinds.firstWhere((k) => k.$1 == kind);
  (String, int, int, String, String)? get _day => promoOccasions.where((o) => o.$1 == occasion).firstOrNull;
  bool get _byDay => kind == 'dip';

  /// Lệnh viết bài.
  String get post => [
    promoPostRules
        .replaceAll('{kiểu}', _kind.$4)
        .replaceAll('{giảm}', '$percent')
        .replaceAll('{thời hạn}', until.isEmpty ? 'Chưa có thời hạn nên không nhắc tới hạn chót.' : 'Thời hạn: $until.'),
    if (_byDay) promoDayRules.replaceAll('{gợi ý}', _day?.$4 ?? promoAnyDay),
  ].join('\n').replaceAll('{dịp}', occasion);

  /// Lời dặn thêm cho ảnh.
  String get image =>
      promoImageRules + (_byDay ? promoImageDayRules.replaceAll('{dịp}', occasion).replaceAll('{gợi ý}', _day?.$5 ?? promoAnyDay) : '');

  /// Tiêu đề in lên ảnh, phần giữa hai dấu sao được tô khối màu. App tự đặt để con số luôn đúng.
  String get title => '${_byDay ? occasion : _kind.$3} *giảm $percent%*';
}

/// Ô chọn loại bài: thường ngày hoặc khuyến mãi (kiểu, dịp, mức giảm, thời hạn).
class PromoForm extends ChangeNotifier {
  bool on = false;
  String kind = 'dip';
  final occasion = TextEditingController(), percent = TextEditingController(), until = TextEditingController();

  PromoForm() {
    SharedPreferences.getInstance().then((p) {
      if (!_gone && percent.text.isEmpty) percent.text = p.getString('promoPercent') ?? '';
    });
  }
  bool _gone = false;

  /// Điền sẵn dịp [d].
  void use(PromoDay d) {
    on = true;
    kind = 'dip';
    occasion.text = d.name;
    until.text = 'đến hết ngày ${d.end.day}/${d.end.month}';
    notifyListeners();
  }

  void set({bool? on, String? kind}) {
    final now = promoNow(DateTime.now());
    if (on == true && !this.on && occasion.text.isEmpty && now.isNotEmpty) return use(now.first);
    // Thời hạn của dịp không dùng cho kiểu khác.
    if (kind != null && kind != this.kind) until.clear();
    this.on = on ?? this.on;
    this.kind = kind ?? this.kind;
    notifyListeners();
  }

  /// Thiếu gì để tạo bài khuyến mãi; null là đủ (hoặc đang chọn bài thường ngày).
  String? get missing {
    if (!on) return null;
    final n = int.tryParse(percent.text.trim()) ?? 0;
    if (n < 1 || n > 90) return 'Nhập mức giảm từ 1 đến 90%.';
    if (kind == 'dip' && occasion.text.trim().isEmpty) return 'Chọn hoặc nhập dịp khuyến mãi.';
    return null;
  }

  /// Ưu đãi để gửi kèm lệnh, null = bài thường ngày. Gọi khi [missing] là null.
  Promo? take() {
    if (!on) return null;
    SharedPreferences.getInstance().then((p) => p.setString('promoPercent', percent.text.trim()));
    return Promo(kind: kind, occasion: occasion.text.trim(), percent: int.parse(percent.text.trim()), until: until.text.trim());
  }

  @override
  void dispose() {
    _gone = true;
    for (final c in [occasion, percent, until]) {
      c.dispose();
    }
    super.dispose();
  }
}

class PromoPicker extends StatelessWidget {
  final PromoForm form;
  final bool lock;
  const PromoPicker(this.form, {super.key, this.lock = false});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: form,
    builder: (context, _) {
      final days = promoNow(DateTime.now());
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Bài thường ngày')),
              ButtonSegment(value: true, label: Text('Khuyến mãi')),
            ],
            selected: {form.on},
            showSelectedIcon: false,
            onSelectionChanged: lock ? null : (v) => form.set(on: v.first),
          ),
          if (days.isNotEmpty && (!form.on || form.kind == 'dip'))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('Sắp tới dịp:', style: TextStyle(color: Bs.text2, fontSize: 13)),
                  for (final d in days)
                    ActionChip(
                      avatar: const Icon(Icons.redeem, size: 18, color: Bs.amberDark),
                      label: Text(d.name),
                      onPressed: lock ? null : () => form.use(d),
                    ),
                ],
              ),
            ),
          if (form.on) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final (id, name, _, _) in promoKinds)
                  ChoiceChip(label: Text(name), selected: form.kind == id, onSelected: lock ? null : (_) => form.set(kind: id)),
              ],
            ),
            const SizedBox(height: 12),
            if (form.kind == 'dip') ...[
              TextField(
                controller: form.occasion,
                enabled: !lock,
                maxLength: 60,
                decoration: const InputDecoration(labelText: 'Dịp', hintText: 'Ví dụ: Sinh nhật shop', counterText: ''),
              ),
              const SizedBox(height: 12),
            ],
            Row(
              children: [
                SizedBox(
                  width: 110,
                  child: TextField(
                    controller: form.percent,
                    enabled: !lock,
                    maxLength: 2,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Giảm', suffixText: '%', counterText: ''),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: form.until,
                    enabled: !lock,
                    maxLength: 60,
                    decoration: const InputDecoration(labelText: 'Thời hạn', hintText: 'Để trống nếu chưa có', counterText: ''),
                  ),
                ),
              ],
            ),
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('Bài chỉ ghi mức giảm chung cho dịch vụ, không kể tên dịch vụ.', style: TextStyle(color: Bs.text2, fontSize: 13)),
            ),
          ],
          const SizedBox(height: 8),
        ],
      );
    },
  );
}
