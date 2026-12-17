# PROJECT_ANALYSIS — App Android "Quản lý Page"

Phạm vi: chỉ app Android (`mobile/`, Flutter). App PC (`desktop/`, `extension/`) và máy chủ bot (`server/`) không đổi.

## Môi trường
- Flutter 3.50.3 (đúng bản CI), Dart ^3.14, Android SDK 36/37, NDK 28.2, JDK 21 (CI dùng 17).
- Không có điện thoại hay máy ảo Android: **không cài/chạy được APK thật**. Chỉ có `flutter analyze`, `flutter test`, `flutter build apk`, `aapt2`/`apksigner`.
- Maven Central trả 429 cho máy build (giống ghi chú trong CI): dùng mirror Google `maven-central.storage-download.googleapis.com` qua init script Gradle **trên máy build** (không sửa repo).

## Kiến trúc
- ~16,6 nghìn dòng Dart trong `lib/` (lúc bắt đầu), 1 activity Flutter + Kotlin: `KeepAliveService` (FGS dataSync), `BankListener` (NotificationListener).
- Không có database SQL: dữ liệu ở SharedPreferences, `flutter_secure_storage` (token), tệp trong app support dir, và "kho" đồng bộ với PC qua máy chủ (`cloud.dart`, gộp theo id + mốc giờ).
- Mạng: `http` + Graph API (`api.dart`, timeout 20s, mã 190 → đăng xuất), máy chủ bot (Supabase), Baostar, OpenAI (tuỳ chọn), WebView chatgpt.com / fb.com.
- Thông báo: Firebase Messaging (nếu có cấu hình) + flutter_local_notifications.

## Rủi ro chính tìm thấy lúc đầu (chi tiết ở BUG_TRACKER.md)
1. Token Facebook lộ qua chuỗi lỗi mạng hiển thị trên màn hình/thông báo (HIGH).
2. Luồng tự nhận chuyển khoản: mất thông báo khi lỗi, nhận diện app ngân hàng quá lỏng (HIGH).
3. "Hẹn tất cả" có thể hẹn trùng bài khi rời màn (HIGH).
4. Nhiều chỗ setState sau await, Timer không huỷ, lời gọi không timeout (MEDIUM).

## Danh sách ưu tiên đã chọn
Sửa HIGH → MEDIUM có ảnh hưởng dữ liệu → tính năng Fanpage bằng Graph API chính thức với quyền đã có (Tổng quan, Nhật ký, Xoá bình luận, Nhiều ảnh) → LOW.

## Đợt 2
- Rủi ro chính tìm thấy: gửi lại yêu cầu không idempotent khi rớt mạng (máy chủ bot), tranh chấp bất đồng bộ (tải chat, hẹn nhắc, nháp), dữ liệu tài khoản cũ còn sau đăng xuất. Đã sửa, xem BUG_TRACKER.md.
