# release/

APK build ngày 17/12/2026 bởi đội 3 agent (bản 1.0.900, build 900), từ commit cuối của nhánh `claude/project-thread-n7bckd`:

| Tệp | Cỡ | SHA-256 (16 ký tự đầu) |
|---|---|---|
| QuanLyPage-1.0.900-20261217-arm64-v8a.apk | 22,5 MB | f0c9ea8abad38714 |
| QuanLyPage-1.0.900-20261217-armeabi-v7a.apk | 20,5 MB | 4e94e5a8d942af3e |
| QuanLyPage-1.0.900-20261217-x86_64.apk | 23,9 MB | 68625649d99911dc |

**Đợt 2 — bản cuối 1.0.902** (build 902, từ commit `82fc2aa`, dùng bản này):

| Tệp | Cỡ | SHA-256 (16 ký tự đầu) |
|---|---|---|
| QuanLyPage-1.0.902-20261217-arm64-v8a.apk | 22,6 MB | f9d1ad175e10cd6a |
| QuanLyPage-1.0.902-20261217-armeabi-v7a.apk | 20,5 MB | 1914a3bb3ce3d520 |
| QuanLyPage-1.0.902-20261217-x86_64.apk | 23,9 MB | 8e492f5ea48b6cdd |

Đợt 2 — bản giữa đợt (bản 1.0.901, build 901, cùng ngày, từ commit `cdcb973` của nhánh `claude/project-thread-mrgqib`):

| Tệp | Cỡ | SHA-256 (16 ký tự đầu) |
|---|---|---|
| QuanLyPage-1.0.901-20261217-arm64-v8a.apk | 22,6 MB | c79e771574f64dea |
| QuanLyPage-1.0.901-20261217-armeabi-v7a.apk | 20,5 MB | c0b1e32affc9d023 |
| QuanLyPage-1.0.901-20261217-x86_64.apk | 23,9 MB | 98bf0124357ea200 |

Kiểm bằng `aapt2`: package `com.vanxharu.quanlypage`, versionName 1.0.901, minSdk 24 (Flutter 3.50 tự nâng từ 23 lúc build, CI cũng vậy), targetSdk 36. `apksigner`: chữ ký hợp lệ, khoá **Android Debug**.

Tệp APK không đưa vào Git (quá lớn); bản sao nằm trong thư mục dự án `release/`.

**Lưu ý quan trọng:** máy build không có keystore phát hành, nên các APK này **ký bằng khoá debug** và không có Firebase / Client Token Facebook. Vì vậy:
- Không cài đè được lên app đang cài từ GitHub Releases (khác chữ ký); muốn thử phải gỡ app cũ, và mất dữ liệu trên máy.
- Đăng nhập Facebook sẽ báo sai key hash.
Bản dùng thật: gộp PR vào main, workflow Android sẽ build bản ký đúng khoá (tag `android-1.0.<số lượt>`), app tự cập nhật như mọi lần.
