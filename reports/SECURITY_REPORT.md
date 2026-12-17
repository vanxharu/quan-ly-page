# SECURITY_REPORT (Agent 3)

## Đã kiểm, đạt
- Token Facebook/Page, khoá Baostar, khoá OpenAI lưu bằng `flutter_secure_storage` (Keystore).
- Không có `print`/`debugPrint` in token. Manifest không cho cleartext; FileProvider, receiver `exported=false`; BankListener có `BIND_NOTIFICATION_LISTENER_SERVICE`.
- Không có token, mật khẩu hay khoá nào trong các commit của đợt này. Không đổi package / applicationId / cấu hình ký.

## Đã sửa
- **QA-001**: token lộ qua thông báo lỗi mạng → `friendlyError` ở mọi chỗ hiện lỗi (47 chỗ, 11 file + các file Agent 3 sửa).
- **QA-008**: token trong URL ảnh (có thể vào logcat) → URL CDN qua `redirect=0`.
- **QA-003**: app bất kỳ có tên chứa "vib/acb/scb…" giả thông báo chuyển khoản → có thể tự tạo đơn Baostar (mất tiền). Giờ khớp theo từ nguyên.
- **QA-009**: `allowBackup=false` (dữ liệu khách, lịch sử nhận tiền không còn sao lưu qua adb/Drive).
- **QA-015 + TL-001**: tự đăng xuất xoá dữ liệu tài khoản; phiên hết hạn giữ nháp.

## Tồn / khuyến nghị
- **QA-010**: build release tự ký debug khi thiếu keystore (CI chỉ cảnh báo). Nên cho build lỗi — để chủ dự án quyết.
- **QA-022**: cập nhật APK trong app chưa so SHA-256 (Android vẫn kiểm chữ ký khi cài).
- Token vẫn đi trong query `access_token=` (chuẩn Graph); chuyển sang header `Authorization: Bearer` sẽ giảm rủi ro log, chưa làm vì đụng mọi lời gọi.
- Graph API: chỉ dùng quyền app đã xin (pages_read_engagement, pages_manage_posts, pages_read_user_content, pages_manage_engagement, pages_messaging…), không thêm quyền mới, không tự động hoá spam.

## Đợt 2
- QA-022 đã sửa: APK cập nhật được so SHA-256 với `digest` GitHub công bố; sai thì xoá, không mở trình cài. Bản phát hành cũ không có digest thì bỏ qua bước so.
- QA-305: đăng xuất giữa lúc đăng ký thông báo không còn để máy nhận tin tài khoản cũ.
- QA-302: `adAccountId` thuộc dữ liệu tài khoản, xoá khi đăng xuất.
- QA-010: giữ nguyên theo quyết định của chủ dự án.
- Không có token / khoá nào được ghi vào repo hay báo cáo.
