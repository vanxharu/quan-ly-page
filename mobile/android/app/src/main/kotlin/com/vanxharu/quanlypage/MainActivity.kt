package com.vanxharu.quanlypage

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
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
                else -> result.notImplemented()
            }
        }
    }
}
