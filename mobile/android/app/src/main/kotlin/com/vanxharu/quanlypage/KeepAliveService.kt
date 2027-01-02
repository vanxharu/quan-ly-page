package com.vanxharu.quanlypage

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat

/// Giữ app chạy khi người dùng thoát ra ngoài lúc ChatGPT đang tạo bài / ảnh: dịch vụ chạy nền kèm thông báo "Đang tạo bài…".
/// Android không tắt app đang có dịch vụ này; Dart bật khi bắt đầu, tắt khi xong (kèm thông báo "Đã xong" nếu app đang ở nền).
class KeepAliveService : Service() {
    companion object {
        const val CHANNEL = "gpt_work"
        const val ID = 7301
        const val DONE_ID = 7302

        fun channel(ctx: Context) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                ctx.getSystemService(NotificationManager::class.java).createNotificationChannel(
                    NotificationChannel(CHANNEL, "Tạo bài bằng ChatGPT", NotificationManager.IMPORTANCE_LOW)
                )
            }
        }

        fun openApp(ctx: Context): PendingIntent = PendingIntent.getActivity(
            ctx, 0,
            Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        /// Thông báo "Đang tạo / đăng bài…" của dịch vụ; đổi chữ khi đang chạy thì gửi lại cùng ID, không cần bật lại dịch vụ.
        fun notice(ctx: Context, text: String): Notification = NotificationCompat.Builder(ctx, CHANNEL)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Đang tạo / đăng bài")
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openApp(ctx))
            .build()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    // Tắt màn hình: máy có thể cho CPU / Wi-Fi ngủ, trang ChatGPT ngừng chạy. Giữ thức trong lúc tạo (tối đa 30 phút).
    private var wake: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null

    override fun onCreate() {
        super.onCreate()
        try {
            wake = getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "quanlypage:gpt").apply { acquire(30 * 60 * 1000L) }
        } catch (e: Exception) {
        }
        try {
            @Suppress("DEPRECATION")
            wifi = (applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager)
                .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "quanlypage:gpt").apply { setReferenceCounted(false); acquire() }
        } catch (e: Exception) {
        }
    }

    override fun onDestroy() {
        try { if (wake?.isHeld == true) wake?.release() } catch (e: Exception) {}
        try { if (wifi?.isHeld == true) wifi?.release() } catch (e: Exception) {}
        super.onDestroy()
    }

    // Android 15+: dịch vụ dataSync chạy quá hạn mức (6 giờ/ngày) → hệ thống gọi hàm này; phải dừng trong vài giây,
    // không thì app bị coi là lỗi (ANR / RemoteServiceException).
    override fun onTimeout(startId: Int, fgsType: Int) {
        stopSelf()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        channel(this)
        val n = notice(this, intent?.getStringExtra("text") ?: "Đang tạo bài…")
        try {
            ServiceCompat.startForeground(
                this, ID, n,
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC else 0
            )
        } catch (e: Exception) {
            stopSelf()
        }
        return START_NOT_STICKY
    }
}
