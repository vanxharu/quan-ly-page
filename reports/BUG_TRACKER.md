# BUG_TRACKER

Trạng thái: ĐÃ SỬA = có commit + test (hoặc lý do không test được), QA xác nhận = Agent 2 kiểm lại độc lập ở vòng 2.

| Mã | Mức | Mô tả | Trạng thái |
|---|---|---|---|
| QA-001 | HIGH | Token trong URL lộ ra chuỗi lỗi `ClientException` hiện trên màn hình / thông báo | ĐÃ SỬA (`friendlyError` áp dụng toàn app, test) – QA xác nhận |
| QA-002 | HIGH | Mất thông báo chuyển khoản khi Cloud.load/máy chủ lỗi | ĐÃ SỬA (từng mục try, ghi lịch sử "error" + thông báo, test) – QA xác nhận |
| QA-003 | HIGH | Nhận diện app ngân hàng theo chuỗi con ("com.vibe.chat" = VIB) → có thể tự tạo đơn | ĐÃ SỬA (khớp theo từ, test 25 ca) – QA xác nhận |
| QA-004 | HIGH | "Hẹn tất cả" vỡ vòng lặp khi rời màn → hẹn trùng | ĐÃ SỬA (scheduleEach, saveDraft sau mỗi bài, test) – QA xác nhận |
| QA-005 | MEDIUM | Cache hộp thư hỏng → không bao giờ tự tải | ĐÃ SỬA, test |
| QA-006 | MEDIUM | Timer gptweb tạo sau dispose | ĐÃ SỬA (không test được: WebView) |
| QA-007 | MEDIUM | Baostar services/refill không timeout | ĐÃ SỬA (30s), test |
| QA-008 | MEDIUM | Token trong URL ảnh người bình luận | ĐÃ SỬA (redirect=0 lấy URL CDN), test |
| QA-009 | MEDIUM | allowBackup mặc định true | ĐÃ SỬA (`allowBackup=false`) |
| QA-010 | MEDIUM | Release tự ký debug khi thiếu keystore | GIỮ NGUYÊN theo quyết định của Văn (17/12, đợt 2): CI đã cảnh báo khi thiếu khoá |
| QA-011 | MEDIUM | Giờ hẹn chỉ kiểm 1 lần trước xác nhận | ĐÃ SỬA (kiểm trước mỗi Page/bài) |
| QA-012 | MEDIUM | Bình luận không phân trang | ĐÃ SỬA (paging.next có giới hạn), test |
| QA-013 | MEDIUM | Lỗi giới hạn tần suất Graph không báo rõ; _fillPics ~200 request | ĐÃ SỬA, test |
| QA-014 | LOW | Tranh chấp đăng xuất / tải kho | ĐÃ SỬA (thế hệ), test |
| QA-015 | LOW | Đăng xuất không xoá hết dữ liệu tài khoản | ĐÃ SỬA; Tech Lead chỉnh: phiên hết hạn KHÔNG xoá nháp/lịch sử (tránh mất dữ liệu) |
| QA-016 | LOW | Đăng ảnh có thể trùng khi timeout | ĐÃ SỬA (đợt 1: hết giờ; đợt 2: thêm rớt mạng SocketException/ClientException) – QA xác nhận |
| QA-017 | LOW | Nhắc giờ vàng theo UTC | ĐÃ SỬA, test |
| QA-018 | LOW | Không xin POST_NOTIFICATIONS khi không có Firebase | ĐÃ SỬA |
| QA-019 | LOW | Push.register khởi tạo lại | ĐÃ SỬA |
| QA-020 | LOW | Rò TextEditingController (bulkpost) | ĐÃ SỬA |
| QA-021 | LOW | Ép kiểu `as num` dữ liệu đồng bộ | ĐÃ SỬA, test |
| QA-022 | LOW | Tải APK cập nhật không so SHA-256 | ĐÃ SỬA đợt 2 (`sha256.dart` tự viết, so với `digest` của tệp trên GitHub; test vector chuẩn + so `sha256sum`) – QA xác nhận |
| QA-023 | LOW | KeepAliveService thiếu onTimeout (Android 15) | ĐÃ SỬA (build Kotlin thành công) |
| QA-024 | LOW | Hộp thư không phân trang | TỒN (máy chủ bot bù một phần) |
| QA-101 | LOW | mergeList ném TypeError khi `items` không phải List | ĐÃ SỬA, test QA |
| QA-102 | MEDIUM | Nhật ký: 1 dòng mốc giờ hỏng → mất toàn bộ nhật ký | ĐÃ SỬA, test QA |
| QA-103 | LOW | Cắt chuỗi giữa emoji (hộp thoại xoá, nhật ký) | ĐÃ SỬA (`cutText`), test QA |
| QA-104 | LOW | Xoá nhật ký khi đang lọc → kẹt bộ lọc | ĐÃ SỬA, widget test QA |
| QA-105 | MEDIUM | isTokenError khớp "access token" quá rộng → báo nhầm token hết hạn | ĐÃ SỬA, test QA |
| QA-106 | LOW | Nhãn "Viettel Money" không được nhận | ĐÃ SỬA, test QA |
| TL-001 | HIGH | (Tech Lead rà) QA-015 làm phiên hết hạn xoá nháp bài/lịch sử nhận tiền/nhật ký | ĐÃ SỬA trước khi phát hành |


Tổng đợt 1: 31 lỗi phát hiện · 28 đã sửa · 3 tồn.

## Đợt 2 (17/12/2026, 19:02–19:40 giờ VN)

| Mã | Mức | Mô tả | Trạng thái |
|---|---|---|---|
| QA-201 | HIGH | `server()` tự gửi lại MỌI thao tác khi rớt kết nối → chạy kịch bản cho khách 2 lần, lưu kịch bản ra 2 bản | ĐÃ SỬA (`serverRetryable`: chỉ thao tác chỉ đọc / upsert), test – QA xác nhận (lần 2, sau khi bổ sung `flows` save/remove) |
| QA-202 | MEDIUM | Lỗi mạng ở trang bình luận sau → cả Page lỗi, mất bình luận đã tải | ĐÃ SỬA, test – QA xác nhận |
| QA-203 | MEDIUM | Bấm 2 lần Ẩn/Thích → trạng thái sai, nhật ký ghi đôi | ĐÃ SỬA (khoá `busy` theo bình luận, giữ đích trước khi chờ) – QA xác nhận |
| QA-204 | MEDIUM | Nháp Tạo nhiều bài: ghi không nguyên tử, rời màn sớm xoá nháp, bài của Page vắng bị xoá | ĐÃ SỬA (ghi .tmp rồi đổi tên, `_draftLoaded`, giữ bài Page vắng), test – QA xác nhận |
| QA-205 | MEDIUM | Kết quả tải khung chat cũ về muộn ghi đè tin vừa gửi | ĐÃ SỬA (thứ tự tải) – QA xác nhận sau QA-403 |
| QA-206 | LOW | Hẹn nhắc giờ vàng chạy chồng → nhắc sót khi đã tắt | ĐÃ SỬA (xếp hàng) – QA xác nhận |
| QA-207 | LOW | Lỗi Xoá nhật ký làm hỏng hàng đợi → không ghi nhật ký nữa, màn quay mãi | ĐÃ SỬA – QA xác nhận |
| QA-208 | LOW | Mất mạng mọi Page vẫn hiện "Chưa có bình luận mới" | ĐÃ SỬA – QA xác nhận |
| QA-301 | MEDIUM | Hẹn bài ảnh có nút: rớt mạng sau khi máy chủ nhận lịch → hẹn thêm bài thường → 2 bài | ĐÃ SỬA (hỏi lại `list`), test – QA xác nhận |
| QA-302 | MEDIUM | `adAccountId` của tài khoản cũ còn sau đăng xuất → bài có nút lỗi mãi | ĐÃ SỬA, test – QA xác nhận |
| QA-303 | LOW | (phát sinh từ QA-202) mất mạng → đọc tiếp các bài sau, quay ~200 giây/Page | ĐÃ SỬA, test – QA xác nhận |
| QA-304 | LOW | (phát sinh từ QA-205) tải chồng liên tục → không bao giờ áp kết quả | ĐÃ SỬA (áp kết quả mới hơn kết quả đã áp) – QA xác nhận |
| QA-305 | MEDIUM | Đăng xuất lúc đang bật thông báo → vẫn nhận tin tài khoản cũ | ĐÃ SỬA – QA xác nhận |
| QA-306 | LOW | Nhãn bị xoá trên Business Suite → gắn lỗi mãi; tạo nhãn trùng | ĐÃ SỬA (thử lại khi mã 100, gộp lần tạo) – QA xác nhận |
| QA-307 | LOW | Đơn xong: đã nhắn khách nhưng lưu lỗi → khách bị nhắn lại, bấm lại không lưu | ĐÃ SỬA (`unsaved`) – QA xác nhận |
| QA-308 | LOW | Thoát/mở lại Tạo nhiều bài thật nhanh đọc bản .old; đăng xuất lúc đang lưu để lại nháp | ĐÃ SỬA (hàng đợi lưu dùng chung) – QA xác nhận |
| QA-401 | LOW | (phát sinh từ QA-201) gửi lại `cancel` → báo "Không tìm thấy bài hẹn" dù đã huỷ | ĐÃ SỬA, test |
| QA-402 | MEDIUM | Máy chủ chậm ghi lịch sau lần hỏi `list` → vẫn có thể ra 2 bài | ĐÃ SỬA (xoá bài ẩn trước khi hẹn cách thường; không xoá được thì báo lỗi), test |
| QA-403 | MEDIUM | (phát sinh từ QA-304) lần tải bắt đầu trước khi gửi che mất tin vừa gửi | ĐÃ SỬA (`_send` bỏ mọi lần tải cũ hơn) |

Tổng đợt 2 chu kỳ 1–2: 19 lỗi mới phát hiện · 19 đã sửa (+ 2 lỗi tồn đợt 1: QA-016, QA-022) · QA-401..403 được Tech Lead sửa sau lượt QA cuối, có test cho 401/402, QA-403 chỉ kiểm bằng đọc code.
| QA-501 | HIGH | Tạo đơn Baostar: rớt kết nối sau khi Baostar nhận `add` → app mời thử lại → đơn thứ 2, trừ tiền 2 lần | ĐÃ SỬA (cờ `uncertain`, hỏi trước khi tạo lại; tự động khi nhận tiền không bảo "tạo lại"), test – QA xác nhận |
| QA-502 | MEDIUM | Tải kịch bản lỗi rồi bấm Tạo kịch bản mẫu → bộ mẫu trùng | ĐÃ SỬA (đọc lại danh sách trước) – QA xác nhận |
| QA-503 | MEDIUM | Trả lời trên thông báo hết giờ chờ → mời gửi lại → khách nhận 2 lần | ĐÃ SỬA – QA xác nhận |
| QA-601 | HIGH | PC và máy chủ bot không biết cờ `uncertain` → vẫn có thể tạo lại đơn | PHÍA APP: bỏ giờ hẹn máy chủ khi đánh dấu chưa rõ. PHÍA PC/MÁY CHỦ: TỒN (ngoài phạm vi Android) |
| QA-602 | LOW | Hỏi "có thể đã tạo đơn" nhầm khi PC đã tạo dòng đó | ĐÃ SỬA (xét cả `done.providerOrderId`) |
| QA-603 | LOW | Hộp thoại đọc bản báo giá của nơi gọi, không phải bản mới từ kho | TỒN (chưa gặp được với các nơi gọi hiện tại) |
| QA-604 | LOW | Lỗi trên máy trước khi gửi lệnh cũng bị coi là "chưa rõ" | ĐÃ SỬA (chỉ lỗi mạng / phản hồi hỏng mới là chưa rõ) |

Chu kỳ 3: 7 lỗi phát hiện · 5 sửa hẳn · QA-601 sửa phía app · QA-603 tồn.
Còn tồn: QA-601 phía PC/máy chủ, QA-603, QA-010 (giữ nguyên theo quyết định), QA-024 (hộp thư không phân trang). Ghi chú nhỏ QA nêu, chưa làm: APK đã tải từ trước không so lại mã; gỡ nhãn chưa thử lại khi mã 100; cờ `unsaved` ở đơn chỉ nhớ trong màn hình đang mở.

## Đợt ổn định 3 — 17/12/2026, 23:06–02:06 (giờ VN), nhánh `claude/project-thread-e2jvm4`, PR 161

| Mã | Mức | Mô tả | Trạng thái |
|---|---|---|---|
| R4-01 | HIGH | Page bỏ chọn ở Cài đặt (tính năng mới #156/#157): đơn / báo giá của khách trên Page đó không nhắn được khách (nhận tiền tự tạo đơn báo "chưa nhắn khách", đơn xong không báo, nút Nhắn khách mờ, thẻ đơn mất tên/ảnh Page) | ĐÃ SỬA (`session.pageById` tìm cả Page ẩn), test |
| R4-02 | MEDIUM | Đăng ngay bài chữ / bài nhiều ảnh rớt mạng → báo "thử lại", bấm lại ra 2 bài (bài 1 ảnh đã có dò từ QA-016) | ĐÃ SỬA (`guardDuplicate`: dò /feed; chưa thấy thì báo "có thể đã lên", không phải ApiError nên không đăng lại cách khác), test |
| R4-03 | MEDIUM | Khung chat: tin "Chưa gửi được" vì rớt mạng dù khách đã nhận → chạm gửi lại, khách nhận 2 lần | ĐÃ SỬA (tải lại sau 3 giây, có thêm tin cùng chữ trong 10 phút quanh lúc gửi thì bỏ dấu lỗi), test hàm so |
| R4-04 | MEDIUM | Trả lời bình luận rớt mạng → bảng mở lại kèm lỗi, gửi lại ra 2 trả lời giống nhau | ĐÃ SỬA (dò trả lời của Page dưới bình luận trước khi báo lỗi), test |
| R4-05 | MEDIUM | Cài đặt › Page đang quản lý mở lúc Page chưa tải xong / có Page mới: ô trống dù Page đang dùng, tick 1 Page rồi Áp dụng là ẩn nhầm các Page khác | ĐÃ SỬA (theo danh sách mới khi chưa tick dở, nghe `session`), widget test |
| R4-06 | LOW | Bình luận: Áp dụng đổi Page lúc đang tải → bình luận Page vừa bỏ chọn còn hiện, lần tải mới bị bỏ qua | ĐÃ SỬA (lọc theo Page đang quản lý, tải lại sau khi lần đang chạy xong) |
| R4-07 | LOW | Hộp thư: như R4-06 (hội thoại Page bỏ chọn hiện lại do lần tải cũ về muộn; Page mới chọn chưa có hội thoại) | ĐÃ SỬA (lọc trong `_merge`, cờ tải lại) – chỉ kiểm bằng đọc code |
| R4-08 | LOW | Gửi tin hàng loạt kèm ảnh: chữ tới, ảnh lỗi → khách còn được chọn, gửi lại nhận chữ lần 2 | ĐÃ SỬA (nhớ khách đã nhận chữ trong màn) – chỉ kiểm bằng đọc code |
| R4-09 | MEDIUM | Hẹn giờ đăng (1 bài, nhiều ảnh, Hẹn tất cả) rớt mạng → bấm lại ra 2 bài hẹn cùng giờ | ĐÃ SỬA (dò `scheduled_posts` đúng giờ + cùng nội dung), test |
| R4-10 | LOW | `flutter analyze` trên main có 1 warning (biến `r` thừa ở push.dart, từ #157) | ĐÃ SỬA |
| R4-11 | HIGH | Kho dùng chung (đơn, báo giá, cài đặt): 2 lần lưu cùng lúc trong app (vd đang tạo đơn thì cập nhật trạng thái đơn) gộp từ cùng bản cũ, máy chủ thay cả phần → mất đơn vừa tạo khỏi danh sách (app/PC/máy chủ không theo dõi, không báo khách) | ĐÃ SỬA (`Cloud._serial`: saveList/saveMap/savePart chạy lần lượt), test (đỏ trước khi sửa) |
| R4-12 | MEDIUM | Kết quả `vault_get` bắt đầu trước một lần lưu mà về sau đè bản mới hơn trên máy → lần lưu kế tiếp gộp từ bản cũ | ĐÃ SỬA (chỉ nhận phần có mốc `at` ≥ bản đang có, như máy chủ), test |
| R4-13 | LOW | Cập nhật trạng thái đơn: đã nhắn khách "đơn xong" nhưng lưu lỗi vẫn báo "Đã cập nhật" → lần sau khách có thể bị báo lại | ĐÃ SỬA (báo rõ, mời kéo xuống thử lại) |
| R4-14 | MEDIUM | Bài có nút Gửi tin nhắn đăng ngay: rớt mạng ở bước bật bài (`is_published`) → báo thử lại, bấm lại tạo bài có nút thứ hai | ĐÃ SỬA (bật lại đúng bài đó một lần; vẫn rớt thì báo "có thể vẫn đã lên"), test |
| R4-15 | LOW | Bài đã đăng / đã lên lịch: như R4-06 khi đổi Page lúc đang tải | ĐÃ SỬA (lọc theo Page đang quản lý, tải lại sau) |

Ghi nhận, chưa sửa (thấp / cần thiết bị để chắc): luồng nền nhận chuyển khoản (isolate riêng) và app đang mở vẫn có thể lưu báo giá cùng lúc (R4-11 chỉ xếp hàng trong cùng một luồng; cùng loại với PC sửa cùng lúc). `bankAmount` lấy số đầu tiên sau dấu "+", thông báo ví có số điện thoại "+84…" đứng trước số tiền có thể đọc sai số tiền (chưa có mẫu thật; báo giá sai số tiền chỉ ra "thiếu tiền", không tự tạo đơn sai). Bảng giá bán lưu danh sách gói từ bản đang mở, có thể đè thay đổi PC làm cùng lúc. Bảo hành (refill) rớt mạng rồi bấm lại có thể gửi 2 yêu cầu (miễn phí, Baostar thường từ chối trùng).

## Đợt ổn định 4 — 18/12/2026, từ 06:30 (giờ VN), nhánh `claude/project-thread-mshtz4`

| Mã | Mức | Mô tả | Trạng thái |
|---|---|---|---|
| R5-01 | HIGH | Tự nhận chuyển khoản: `bankAmount` lấy số đầu tiên sau dấu "+", thông báo ví có "+84…" (số người gửi) bị đọc số điện thoại thành số tiền (~84 tỉ) → báo giá coi là trả đủ dù khách chuyển thiếu, có thể tự tạo đơn Baostar | ĐÃ SỬA (bỏ số điện thoại +84 trước khi tìm số tiền; số tiền bắt đầu bằng 84 vẫn đọc đúng), test (đỏ trước khi sửa) |
| R5-02 | MEDIUM | Bảng giá bán: lưu (sửa / xoá / dán thêm) dựng danh sách từ bản đang hiện trên màn, không từ bản vừa tải → gói PC thêm / sửa trong lúc màn mở bị xoá (ghi nhận ở đợt 3) | ĐÃ SỬA (áp thay đổi lên danh sách vừa tải, xoá theo id) – kiểm bằng đọc code |
| R5-03 | LOW | Chọn nhiều bài để xoá (#158): "Đã chọn N" và "Đang xoá x/N" đếm cả bài đã chọn nhưng không còn hiện (đổi lọc Page / tải lại), trong khi chỉ bài đang hiện bị xoá | ĐÃ SỬA (đếm bài đang hiện, tổng lúc xoá lưu riêng) – kiểm bằng đọc code |
| R5-04 | LOW | Đang chọn nhiều bài, nút Back của máy thoát màn / app thay vì thôi chọn | ĐÃ SỬA (`PopScope`) – kiểm bằng đọc code |
| R5-05 | LOW | Dán bảng giá đọc giá bằng `parseMoney` ("12,5" → 125), ô Sửa gói dùng `parsePrice` (12,5) | ĐÃ SỬA (dùng `parsePrice`), test |
| R5-06 | LOW | Khung chat › Đánh dấu khách hàng › Hoàn tác sau khi đã rời khung chat: `setState`/`context` của màn đã đóng ném lỗi → nhãn không được gỡ | ĐÃ SỬA (dùng lại ScaffoldMessenger cũ, chỉ setState khi còn mở) – kiểm bằng đọc code |
| R5-08 | LOW | Chi tiết đơn › Bảo hành: rớt mạng sau khi gửi → báo "Lỗi", bấm lại gửi yêu cầu thứ hai; lưu `refills` lỗi bị bỏ qua im lặng (báo "Đã gửi" nhưng PC không thấy) (ghi nhận ở đợt 3) | ĐÃ SỬA (lỗi mạng: báo "chưa rõ", lần bấm sau hỏi kèm cảnh báo; lưu lỗi: báo rõ) – kiểm bằng đọc code |
| R5-07 | LOW | Tổng quan & số liệu (#160): `loadingIds` cộng dồn, lần tải cũ bị bỏ không gỡ Page của nó → Page đã bỏ khỏi danh sách giữa hai lần tải làm thanh tải chạy mãi, ẩn dòng "Page cần chú ý" | ĐÃ SỬA (mỗi lần tải thay hẳn tập đang tải) |

Tổng đợt 4: 8 lỗi phát hiện · 8 đã sửa. Ghi nhận, chưa sửa: xoá bài / bình luận rớt mạng rồi xoá lại báo lỗi "không tồn tại" dù đã xoá (Facebook dùng cùng câu lỗi cho thiếu quyền nên không tự coi là thành công); thông báo ví chỉ ghi "Nhận 50.000đ" không có dấu "+" vẫn coi là "không rõ số tiền" (cần gán tay).

### Đợt 4 – thêm 15 phút (18/12/2026, từ 07:06 giờ VN)

| Mã | Mức | Mô tả | Trạng thái |
|---|---|---|---|
| R5-09 | MEDIUM | Huỷ bài có nút (lịch trên máy chủ bot): app xoá bài trên Facebook trước rồi mới bỏ lịch. Bài đã mất trên Facebook (xoá ở Business Suite, hoặc lần trước xoá xong mà bỏ lịch lỗi) → mọi lần huỷ sau báo lỗi, lịch máy chủ không bao giờ bị bỏ, bài nằm mãi trong "Đã lên lịch" (cả huỷ 1 bài và huỷ hàng loạt) | ĐÃ SỬA (`deleteOrCancelPost`: bỏ lịch trước; Facebook báo mã 100 sau khi đã bỏ lịch = đã xoá), test |

### Đợt 4 – thêm 15 phút lần 2 (18/12/2026, từ 08:08 giờ VN)

| Mã | Mức | Mô tả | Trạng thái |
|---|---|---|---|
| R5-10 | MEDIUM | Chi tiết khách: thêm / gỡ nhãn, thêm / xoá ghi chú dựng danh sách từ bản đang hiện rồi mới tải kho → nhãn / ghi chú PC hoặc tự gắn nhãn vừa thêm trong lúc mở màn bị đè mất (cùng loại R5-02) | ĐÃ SỬA (`_save` áp thay đổi lên bản vừa tải; `applyLabelEdit`, `withoutNote`), test |

Không đụng phần bình luận (PR 164 đang mở ở thread khác).

### Đợt 4 – thêm 30 phút (18/12/2026, từ 09:58 giờ VN)

Rà phần mới gộp (PR 164 bình luận mọi bài, PR 166 tăng tốc, PR 167 luồng đặt đơn): không thấy lỗi cần sửa (xoá / ẩn bình luận được webhook cập nhật; thẻ chưa mở không gọi `opened()` sai; hẹn giờ đã qua được chặn). Không đụng 3 điểm Văn chưa quyết (STK ACB, menu Đặt đơn, kiểm số dư Baostar).

| Mã | Mức | Mô tả | Trạng thái |
|---|---|---|---|
| R5-11 | MEDIUM | `savePart(k, {...Cloud.part(k), …})` đọc phần hiện có NGOÀI hàng chờ ghi (`_serial`): hai lần sửa cùng phần 'svc' (bảng giá + API key / nạp bảng giá mẫu lúc mở app) hay 'tpl' sát nhau thì lần sau gộp từ bản cũ, xoá mất thay đổi lần trước (cùng loại R4-11 nhưng cho phần dạng bảng) | ĐÃ SỬA (`Cloud.updatePart`: tải + sửa + ghi trong hàng chờ; dùng cho Bảng giá, API key, nạp bảng giá mẫu, Tin mẫu), test |

### Đợt 4 – thêm 60 phút (18/12/2026, 10:20–11:20 giờ VN)

Rà phần mới gộp PR 169 (điền đơn tự động: lần mua trước, loại link, hỏi cũ) và các màn Đơn hàng, Hộp thư, Thông báo, Gửi hàng loạt, Kịch bản bot, Đăng bài hàng loạt, Bình luận. Không đụng 3 điểm Văn chưa quyết (STK ACB, menu Đặt đơn, kiểm số dư Baostar) và QA-010.

| Mã | Mức | Mô tả | Trạng thái |
|---|---|---|---|
| R5-12 | HIGH | `parseAsk` đọc số "2.500.000 view" thành 500.000 (regex chỉ nhận một nhóm nghìn), "1.000.000" không điền | ĐÃ SỬA (nhận nhiều nhóm nghìn, không cắt giữa số), test |
| R5-13 | LOW | Thông báo › Đã đọc lúc mất mạng bật thông báo "Chưa gửi được cho …" dù không gửi gì | ĐÃ SỬA (lỗi Đã đọc bỏ qua im lặng, chỉ ô Trả lời mới báo) |
| R5-14 | HIGH | Hai hàm chuẩn hoá link khác nhau: m./www./mã chia sẻ ?mibextid làm lỡ cảnh báo trùng; còn mọi link YouTube watch?v= bị coi là một (bỏ query) nên link sau bị bỏ khi tạo đơn hàng loạt | ĐÃ SỬA (một `normLink` chung, giữ v/id/story_fbid/fbid/list), test |
| R5-15 | LOW | Huỷ báo giá đã thu tiền / đã tạo đơn một phần không cảnh báo | ĐÃ SỬA (hộp xác nhận nói rõ số tiền đã thu, số dòng đã tạo) |
| R5-16 | MEDIUM | Khung chat › báo giá đã thu có hẹn giờ › Tạo đơn chỉ ghi lại "đã thu", không bao giờ tạo đơn | ĐÃ SỬA (hỏi "Tạo đơn ngay, không chờ giờ hẹn?" rồi tạo) |
| R5-17 | MEDIUM | Tin > 2000 ký tự (báo giá, đơn nhiều link) bị Facebook từ chối | ĐÃ SỬA (`splitMessage` chia tin ở xuống dòng / khoảng trắng, cả trả lời từ thông báo), test |
| R5-18 | MEDIUM | Cập nhật trạng thái đơn dùng bản cũ trên màn hình: máy chủ bot đã báo khách "đơn xong" thì app báo lần 2 | ĐÃ SỬA (`freshOrders` lấy bản mới nhất trước khi báo và trước khi ghi), test |
| R5-19 | LOW | Giờ hẹn bài Graph trả dạng chuỗi thì đọc sai (phòng ngừa) | ĐÃ SỬA (`graphTime` đọc số / chuỗi số / chuỗi giờ), test |
| R5-20 | MEDIUM | Gửi tin hàng loạt: mất mạng giữa chừng, bấm Gửi lại thì khách đã nhận có thể nhận 2 lần | ĐÃ SỬA (khách lỗi mạng được bỏ chọn, nhắc xem hội thoại trước) |
| R5-21 | LOW | Lưu kịch bản bot mới rớt mạng (máy chủ đã ghi), bấm Lưu lại ra 2 kịch bản trùng | ĐÃ SỬA (`savedFlowId` dò bản giống hệt trên máy chủ), test |
| R5-22 | LOW | Bài hẹn qua máy chủ › Đăng ngay: bài đã lên Facebook nhưng bỏ lịch máy chủ lỗi thì app báo "Lỗi", không tải lại | ĐÃ SỬA (bỏ lịch lỗi chỉ ghi log; máy chủ tới giờ chỉ đặt lại is_published, không ra bài mới) |
| R5-23 | MEDIUM | Hộp thư lọc theo nhãn, gỡ nhãn đó khỏi khách cuối cùng: chip biến mất, bộ lọc kẹt, hộp thư trống tới khi mở lại app | ĐÃ SỬA (nhãn không còn thì tự bỏ lọc) |
| R5-24 | MEDIUM | Bình luận / Bài viết lọc theo Page, bỏ Page đó ở Cài đặt còn 1 Page: nút lọc ẩn, danh sách trống, không bỏ lọc được | ĐÃ SỬA (Page không còn quản lý thì tự bỏ lọc; Hộp thư đã làm vậy từ trước) |

Cải tiến thêm: Bình luận có nút lọc "Chưa trả lời (số)" (`needsReply`); Đơn hàng tìm theo link, so cả dạng `normLink`. Test.

Ghi nhận, chưa sửa (cần máy chủ / không thuộc app): bảng `flows` trên máy chủ chưa tách theo tài khoản; APK dựng tay 1.0.90x có số bản lớn hơn bản CI nên máy cài bản đó sẽ không được nhắc cập nhật tự động (cài lại APK mới một lần).
