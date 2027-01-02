package com.vanxharu.quanlypage

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.PowerManager
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var resumed = false
    private var bgActive = false // đang tạo bài bằng ChatGPT (dịch vụ nền đang chạy)

    override fun onResume() {
        super.onResume()
        resumed = true
        NotificationManagerCompat.from(this).cancel(KeepAliveService.DONE_ID)
    }

    override fun onPause() {
        resumed = false
        super.onPause()
        if (bgActive) keepWebViewsRunning()
    }

    override fun onStop() {
        super.onStop()
        if (bgActive) keepWebViewsRunning()
    }

    /// Trang ChatGPT (WebView) phải chạy tiếp khi app ở nền / tắt màn hình: không để WebView bị tạm dừng,
    /// và không để Android hạ ưu tiên (tắt) tiến trình hiển thị trang khi trang không còn hiện trên màn hình.
    private fun keepWebViewsRunning() {
        fun walk(v: android.view.View) {
            if (v is android.webkit.WebView) {
                try {
                    v.onResume()
                    v.resumeTimers()
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) v.setRendererPriorityPolicy(android.webkit.WebView.RENDERER_PRIORITY_IMPORTANT, false)
                } catch (e: Exception) {
                }
            } else if (v is android.view.ViewGroup) {
                for (i in 0 until v.childCount) walk(v.getChildAt(i))
            }
        }
        try {
            walk(window.decorView)
        } catch (e: Exception) {
        }
    }

    // Cập nhật trong app: Dart tải APK vào filesDir/updates (giữ lại để lần sau khỏi tải), ở đây mở trình cài đặt.
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Kênh "Tin nhắn khách" mức cao: thông báo hiện nổi trên màn hình (kênh mặc định của FCM thì không).
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel("messages", "Tin nhắn khách", NotificationManager.IMPORTANCE_HIGH)
            )
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "quanlypage/update").setMethodCallHandler { call, result ->
            when (call.method) {
                "dir" -> result.success(File(filesDir, "updates").apply { mkdirs() }.absolutePath)
                // Nhiều tài khoản ChatGPT: đọc / thay bộ cookie đăng nhập của chatgpt.com trong WebView (gồm cookie HttpOnly
                // mà JavaScript không đọc được). cookies = "" → chỉ xoá (đăng xuất).
                "gptCookies" -> result.success(android.webkit.CookieManager.getInstance().getCookie("https://chatgpt.com") ?: "")
                "gptSetCookies" -> {
                    val cm = android.webkit.CookieManager.getInstance()
                    val url = "https://chatgpt.com"
                    (cm.getCookie(url) ?: "").split(";").map { it.substringBefore("=").trim() }.filter { it.isNotEmpty() }.forEach { n ->
                        cm.setCookie(url, "$n=; Max-Age=0; Path=/; Secure")
                        if (!n.startsWith("__Host-")) cm.setCookie(url, "$n=; Max-Age=0; Path=/; Secure; Domain=.chatgpt.com")
                    }
                    (call.argument<String>("cookies") ?: "").split(";").map { it.trim() }.filter { it.contains("=") }.forEach { c ->
                        val n = c.substringBefore("=")
                        // Cookie phiên đăng nhập vốn là HttpOnly: đặt lại phải giữ, không để JavaScript trong trang đọc được.
                        val attrs = "; Max-Age=2592000; Path=/; Secure" + (if (n.startsWith("__Host-")) "" else "; Domain=.chatgpt.com") + (if (n.contains("session-token")) "; HttpOnly" else "")
                        cm.setCookie(url, c + attrs)
                    }
                    cm.flush()
                    result.success(true)
                }
                // Tên múi giờ của máy (vd Asia/Ho_Chi_Minh) để hẹn nhắc giờ vàng theo giờ địa phương.
                "timeZone" -> result.success(java.util.TimeZone.getDefault().id)
                "install" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
                        startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                        result.success("permission")
                    } else try {
                        val uri = FileProvider.getUriForFile(this, "$packageName.update_provider", File(call.arguments as String))
                        startActivity(
                            Intent(Intent.ACTION_VIEW)
                                .setDataAndType(uri, "application/vnd.android.package-archive")
                                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                        result.success("ok")
                    } catch (e: Exception) {
                        result.error("install", e.toString(), null)
                    }
                }
                // Tiết kiệm pin của máy có thể chặn thông báo khi app chạy nền: xin "không giới hạn pin".
                "batteryOk" -> result.success(
                    Build.VERSION.SDK_INT < Build.VERSION_CODES.M || getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(packageName)
                )
                "batteryAsk" -> try {
                    startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")))
                    result.success(true)
                } catch (e: Exception) {
                    startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                    result.success(false)
                }
                // Tự nhận chuyển khoản: đã cho app đọc thông báo chưa / mở bảng cho phép.
                "bankOk" -> result.success(NotificationManagerCompat.getEnabledListenerPackages(this).contains(packageName))
                "bankAsk" -> {
                    startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                    result.success(true)
                }
                // Mở link bằng đúng một app (vd Meta Business Suite), không để app Facebook bắt link rồi chỉ hiện Bảng feed.
                // "ok": app đó mở link; "nolink": app có cài nhưng không nhận link này; "missing": máy chưa cài.
                "openIn" -> {
                    val pkg = call.argument<String>("package") ?: ""
                    val view = Intent(Intent.ACTION_VIEW, Uri.parse(call.argument<String>("url") ?: "")).setPackage(pkg).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    if (packageManager.getLaunchIntentForPackage(pkg) == null) result.success("missing")
                    else if (view.resolveActivity(packageManager) == null) result.success("nolink")
                    else try {
                        startActivity(view)
                        result.success("ok")
                    } catch (e: Exception) {
                        result.success("nolink")
                    }
                }
                // Đăng bài bằng app khác (Meta Business Suite): gửi chữ + ảnh qua ACTION_SEND để app đó tự điền bài.
                // "ok" / "missing" (chưa cài) / "nolink" (app không nhận chia sẻ) / "error".
                "shareTo" -> {
                    val pkg = call.argument<String>("package") ?: ""
                    val text = call.argument<String>("text") ?: ""
                    val path = call.argument<String>("path")
                    val send = Intent(Intent.ACTION_SEND).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    // Chữ gửi kèm cả khi có ảnh: Business Suite có thể tự điền ô chữ; bỏ qua thì người dùng dán (đã chép sẵn).
                    if (text.isNotEmpty()) send.putExtra(Intent.EXTRA_TEXT, text)
                    try {
                        if (path.isNullOrEmpty()) send.type = "text/plain" else {
                            // Business Suite từ chối ảnh từ FileProvider ("Không hỗ trợ chia sẻ loại nội dung này") dù đúng kiểu ảnh:
                            // gửi như app Thư viện ảnh, tức ảnh nằm trong MediaStore.
                            val file = File(path)
                            val mime = if (file.extension.equals("png", true)) "image/png" else "image/jpeg"
                            val uri = galleryUri(file, mime) ?: FileProvider.getUriForFile(this, "$packageName.update_provider", file)
                            send.type = mime
                            send.putExtra(Intent.EXTRA_STREAM, uri)
                            send.clipData = android.content.ClipData("", arrayOf(mime), android.content.ClipData.Item(uri))
                            send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        if (pkg.isNotEmpty()) send.setPackage(pkg)
                        if (pkg.isNotEmpty() && packageManager.getLaunchIntentForPackage(pkg) == null) result.success("missing")
                        else if (send.resolveActivity(packageManager) == null) result.success("nolink")
                        else {
                            startActivity(if (pkg.isEmpty()) Intent.createChooser(send, "Đăng bài bằng").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) else send)
                            call.argument<String>("hint")?.takeIf { it.isNotEmpty() }?.let {
                                android.widget.Toast.makeText(applicationContext, it, android.widget.Toast.LENGTH_LONG).show()
                            }
                            result.success("ok")
                        }
                    } catch (e: Exception) {
                        result.success("error")
                    }
                }
                // Mở màn hình chính của một app.
                "launchApp" -> {
                    val main = packageManager.getLaunchIntentForPackage(call.arguments as String)
                    if (main == null) result.success(false) else {
                        startActivity(main.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        result.success(true)
                    }
                }
                // Máy chủ bot bị khoá: dịch vụ nền tự hỏi Facebook để báo tin khách.
                "watchStart" -> try {
                    val i = Intent(this, WatchService::class.java)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(i) else startService(i)
                    result.success(true)
                } catch (e: Exception) {
                    result.success(false)
                }
                "watchStop" -> result.success(stopService(Intent(this, WatchService::class.java)))
                // Tự quét like từng bài VIP lúc 22:00.
                "vipSchedule" -> {
                    if (!VipScanService.running) VipScanService.schedule(this, (call.arguments as Number).toLong())
                    result.success(true)
                }
                // Tạo bài bằng ChatGPT: giữ app chạy khi thoát ra ngoài (dịch vụ nền + thông báo "Đang tạo bài…").
                "bgStart" -> try {
                    val text = call.argument<String>("text") ?: "Đang tạo bài…"
                    if (bgActive) {
                        // Dịch vụ đang chạy: chỉ đổi chữ thông báo. Bật lại dịch vụ lúc app đang ở nền (Android 12+) bị máy từ chối.
                        try {
                            NotificationManagerCompat.from(this).notify(KeepAliveService.ID, KeepAliveService.notice(this, text))
                        } catch (e: SecurityException) {
                        }
                    } else {
                        val i = Intent(this, KeepAliveService::class.java).putExtra("text", text)
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(i) else startService(i)
                    }
                    bgActive = true
                    // Không để màn hình tự tắt trong lúc tạo: tắt màn hình thì máy dễ cho trang ChatGPT / mạng ngủ, tạo bài lỗi.
                    // Chỉ chặn tự tắt theo thời gian chờ; bấm nút nguồn vẫn tắt được (khi đó dịch vụ nền vẫn cố chạy tiếp).
                    window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    keepWebViewsRunning()
                    result.success(true)
                } catch (e: Exception) {
                    result.success(false)
                }
                "bgStop" -> {
                    stopService(Intent(this, KeepAliveService::class.java))
                    bgActive = false
                    window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    val done = call.argument<String>("done")
                    // Xong lúc người dùng đang ở ngoài app: báo một thông báo, bấm vào mở lại app.
                    if (!done.isNullOrEmpty() && !resumed) try {
                        KeepAliveService.channel(this)
                        NotificationManagerCompat.from(this).notify(
                            KeepAliveService.DONE_ID,
                            androidx.core.app.NotificationCompat.Builder(this, "messages")
                                .setSmallIcon(R.mipmap.ic_launcher)
                                .setContentTitle(call.argument<String>("title") ?: "Tạo bài bằng ChatGPT")
                                .setContentText(done)
                                .setAutoCancel(true)
                                .setContentIntent(KeepAliveService.openApp(this))
                                .build()
                        )
                    } catch (e: SecurityException) {
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Lưu ảnh vào Thư viện ảnh (Pictures/QuanLyPage) và trả địa chỉ MediaStore của nó; Android 9 trở xuống hoặc lỗi thì null. */
    // shortcut: mỗi lần bấm Điền bài thêm một ảnh vào Thư viện, chưa dọn ảnh cũ; dọn nếu người dùng thấy rối.
    private fun galleryUri(file: File, mime: String): Uri? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, file.name)
            put(MediaStore.Images.Media.MIME_TYPE, mime)
            put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/QuanLyPage")
        }
        val uri = try {
            contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
        } catch (e: Exception) {
            null
        } ?: return null
        return try {
            contentResolver.openOutputStream(uri)!!.use { out -> file.inputStream().use { it.copyTo(out) } }
            uri
        } catch (e: Exception) {
            contentResolver.delete(uri, null, null)
            null
        }
    }
}
