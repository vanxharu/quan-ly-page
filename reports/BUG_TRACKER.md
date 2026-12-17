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
| QA-010 | MEDIUM | Release tự ký debug khi thiếu keystore | KHÔNG SỬA: đổi cấu hình ký là thay đổi quan trọng, để chủ dự án quyết |
| QA-011 | MEDIUM | Giờ hẹn chỉ kiểm 1 lần trước xác nhận | ĐÃ SỬA (kiểm trước mỗi Page/bài) |
| QA-012 | MEDIUM | Bình luận không phân trang | ĐÃ SỬA (paging.next có giới hạn), test |
| QA-013 | MEDIUM | Lỗi giới hạn tần suất Graph không báo rõ; _fillPics ~200 request | ĐÃ SỬA, test |
| QA-014 | LOW | Tranh chấp đăng xuất / tải kho | ĐÃ SỬA (thế hệ), test |
| QA-015 | LOW | Đăng xuất không xoá hết dữ liệu tài khoản | ĐÃ SỬA; Tech Lead chỉnh: phiên hết hạn KHÔNG xoá nháp/lịch sử (tránh mất dữ liệu) |
| QA-016 | LOW | Đăng ảnh có thể trùng khi timeout | TỒN (post.dart; cần dò bài trùng như nhánh chữ) |
| QA-017 | LOW | Nhắc giờ vàng theo UTC | ĐÃ SỬA, test |
| QA-018 | LOW | Không xin POST_NOTIFICATIONS khi không có Firebase | ĐÃ SỬA |
| QA-019 | LOW | Push.register khởi tạo lại | ĐÃ SỬA |
| QA-020 | LOW | Rò TextEditingController (bulkpost) | ĐÃ SỬA |
| QA-021 | LOW | Ép kiểu `as num` dữ liệu đồng bộ | ĐÃ SỬA, test |
| QA-022 | LOW | Tải APK cập nhật không so SHA-256 | TỒN (không có thư viện SHA-256 sẵn, không thêm thư viện) |
| QA-023 | LOW | KeepAliveService thiếu onTimeout (Android 15) | ĐÃ SỬA (build Kotlin thành công) |
| QA-024 | LOW | Hộp thư không phân trang | TỒN (máy chủ bot bù một phần) |
| QA-101 | LOW | mergeList ném TypeError khi `items` không phải List | ĐÃ SỬA, test QA |
| QA-102 | MEDIUM | Nhật ký: 1 dòng mốc giờ hỏng → mất toàn bộ nhật ký | ĐÃ SỬA, test QA |
| QA-103 | LOW | Cắt chuỗi giữa emoji (hộp thoại xoá, nhật ký) | ĐÃ SỬA (`cutText`), test QA |
| QA-104 | LOW | Xoá nhật ký khi đang lọc → kẹt bộ lọc | ĐÃ SỬA, widget test QA |
| QA-105 | MEDIUM | isTokenError khớp "access token" quá rộng → báo nhầm token hết hạn | ĐÃ SỬA, test QA |
| QA-106 | LOW | Nhãn "Viettel Money" không được nhận | ĐÃ SỬA, test QA |
| TL-001 | HIGH | (Tech Lead rà) QA-015 làm phiên hết hạn xoá nháp bài/lịch sử nhận tiền/nhật ký | ĐÃ SỬA trước khi phát hành |

Tổng: 31 lỗi phát hiện · 27 đã sửa · 4 tồn (QA-010, 016, 022, 024; không có CRITICAL/HIGH tồn).
