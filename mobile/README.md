# App Android "Quản lý Page" (Flutter)

Bản đầu: **Tin nhắn** (hộp thư chung mọi Page, lọc theo Page, trả lời trong 24 giờ), **Baostar** (số dư, tạo đơn, theo dõi trạng thái), **thông báo** khi khách nhắn tin mới (qua máy chủ bot).

- Mã: `lib/api.dart` (Graph API, máy chủ bot, Baostar), `lib/inbox.dart`, `lib/baostar.dart`, `lib/push.dart`, `lib/main.dart` (đăng nhập, Cài đặt).
- Kiểm thử: `flutter test`.
- Build: workflow `.github/workflows/android.yml` tự build khi `mobile/` đổi trên main và đăng APK lên Releases (tag `android-1.0.N`, không đánh dấu "mới nhất" để không ảnh hưởng bộ tự cập nhật Windows).

## Cấu hình một lần

1. **Meta (app VNPAGE › Cài đặt › Cơ bản › Thêm nền tảng › Android):** Package `com.vanxharu.quanlypage`, Class `com.vanxharu.quanlypage.MainActivity`, Key hash của khoá ký phát hành.
2. **GitHub secrets:** `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `FB_CLIENT_TOKEN` (VNPAGE › Cài đặt › Nâng cao › Client token), `GOOGLE_SERVICES_JSON`.
3. **Thông báo:** tạo project Firebase, thêm app Android `com.vanxharu.quanlypage`, tải `google-services.json` (dán vào secret trên). Tạo khoá dịch vụ (Project settings › Service accounts › Generate new private key) và dán nội dung JSON vào secret `FCM_SERVICE_ACCOUNT` của Supabase Edge Functions. Chạy lại `server/schema.sql`, triển khai lại `fb-admin` và `fb-webhook`.

## Đăng bài: ChatGPT + Business Suite

Thêm › Đăng bài: ô **Tạo bằng ChatGPT** viết bài và tạo ảnh ngang ~5:4. Mặc định dùng **tài khoản ChatGPT đăng nhập ngay trong app** (`lib/gptweb.dart`: mở chatgpt.com trong WebView, giữ phiên đăng nhập, tự dán lời nhắc, đọc bài / tải ảnh, cùng cách làm với `desktop/gpt-ask.js`). Tuỳ chọn ở nút ⚙: dùng khoá API OpenAI (Chat Completions `gpt-5-mini`, Images `gpt-image-2`, khoá lưu trong bộ nhớ an toàn), sửa được mô hình và prompt. **Cách đăng › Business Suite** có 2 bước vì Business Suite phải chọn Page trước khi điền: (1) mở Business Suite ở đúng Page đã chọn (link `asset_id`; không nhận link thì mở app để tự chọn Page), (2) chép nội dung vào bộ nhớ tạm rồi gửi chữ + ảnh sang Business Suite (ACTION_SEND) để tự điền bài; người dùng bấm Đăng / Lên lịch trong Business Suite. Chưa cài thì mời mở CH Play; Business Suite không nhận chia sẻ thì mở bảng chọn app.

## Bài đã đăng / đã lên lịch

**Đăng từ app** có thêm **Thời gian đăng › Hẹn giờ** (Graph `published=false` + `scheduled_publish_time`, từ 10 phút đến 75 ngày): Facebook tự đăng đúng giờ, kể cả khi tắt app. Màn **Thêm › Bài đã đăng / đã lên lịch** (`lib/posts.dart`, cũng mở bằng nút danh sách trên màn Đăng bài) đọc `published_posts` và `scheduled_posts` của mọi Page, lọc theo Page:

- **Đã đăng:** lượt cảm xúc, bình luận, chia sẻ; xem trên Facebook, sửa nội dung, chép, xoá bài. Tải thêm tới 100 bài mỗi Page.
- **Kiểu xem gọn** (nút trên thanh tiêu đề, nhớ lựa chọn): danh sách như Business Suite › Nội dung, mỗi dòng ảnh nhỏ, tiêu đề, Page, trạng thái + ngày, số liệu.
- **Đã lên lịch:** gồm cả bài hẹn qua Business Suite; còn bao lâu / quá giờ, đăng ngay, đổi giờ, sửa nội dung, huỷ hẹn (xoá bài).

## Tạo nhiều bài, giờ vàng, nhắc lên bài

- **Giờ vàng** (`lib/goldtime.dart`, Thêm › Giờ vàng & nhắc lên bài): điền sẵn 07:00, 11:30, 19:30, 21:00; sửa, thêm, xoá được. Khi hẹn giờ (Đăng bài, Bài đã lên lịch › Đổi giờ, Tạo nhiều bài) app hiện các giờ vàng sắp tới để bấm chọn, kèm **Giờ khác…** chọn ngày giờ tuỳ ý.
- **Nhắc lên bài:** bật ở cùng màn; mỗi ngày thông báo trước mỗi giờ vàng 15 phút (thông báo hẹn sẵn trên máy, tự hẹn lại sau khi khởi động lại máy / cập nhật app). Bấm thông báo mở màn Đăng bài.
- **Tạo nhiều bài** (`lib/bulkpost.dart`, Thêm › Tạo nhiều bài hoặc nút trên màn Đăng bài): chọn nhiều Page, số bài mỗi Page (1–7), chủ đề (mỗi dòng một chủ đề, để trống thì ChatGPT tự chọn), kèm ảnh hay không. ChatGPT viết lần lượt từng bài; bài thứ n của mỗi Page tự xếp vào giờ vàng thứ n sắp tới. Sửa chữ, đổi Page, đổi giờ, thêm/bỏ ảnh từng bài rồi **Hẹn tất cả**; bài đã hẹn rời khỏi danh sách, bài lỗi ở lại kèm lý do. Danh sách được lưu trên máy, thoát màn không mất.

## Nút Gửi tin nhắn cho bài ảnh / bài hẹn giờ

Graph bỏ nút khi đăng bài ảnh hoặc hẹn giờ qua `/feed`, `/photos`. Khi bật nút, app làm như bản PC (`lib/msgbutton.dart`): tải ảnh lên tài khoản quảng cáo, tạo mẫu quảng cáo có nút `MESSAGE_PAGE`, chờ Facebook tạo bài ẩn trên Page, rồi đăng ngay (`is_published`) hoặc gửi máy chủ bot giữ lịch (`post_schedule`, xác minh bằng token Facebook; Facebook không hẹn giờ được loại bài này). Cần quyền `ads_management` (đăng xuất rồi đăng nhập lại một lần) và một tài khoản quảng cáo (không cần nạp tiền). Thiếu thì đăng cách cũ kèm dòng link m.me và báo lý do. Bài này hiện trong Bài viết › Đã lên lịch với nhãn "Nút nhắn tin"; đổi giờ / đăng ngay / huỷ đi qua máy chủ.
