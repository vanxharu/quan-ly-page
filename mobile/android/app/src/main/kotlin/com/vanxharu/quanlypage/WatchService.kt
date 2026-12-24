package com.vanxharu.quanlypage

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/// Báo tin khách khi máy chủ bot bị khoá: chạy watchMain (lib/watch.dart) ở luồng Flutter riêng, nên app bị vuốt tắt vẫn chạy.
/// Loại specialUse vì dataSync bị Android 15 giới hạn 6 giờ/ngày.
class WatchService : Service() {
    private var engine: FlutterEngine? = null
    private var wake: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel("watch", "Tự hỏi tin khi máy chủ khoá", NotificationManager.IMPORTANCE_LOW)
            )
        }
        val n = NotificationCompat.Builder(this, "watch")
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Đang tự báo tin khách")
            .setContentText("Máy chủ bot đang khoá, app hỏi thẳng Facebook mỗi phút.")
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(KeepAliveService.openApp(this))
            .build()
        try {
            ServiceCompat.startForeground(
                this, 7303, n,
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE else 0
            )
        } catch (e: Exception) {
            stopSelf() // Android không cho chạy từ nền: lần mở app sau bật lại
            return START_NOT_STICKY
        }
        if (engine == null) start()
        return START_STICKY
    }

    private fun start() {
        // Tắt màn hình: không giữ CPU thức thì hẹn giờ mỗi phút dừng theo.
        wake = getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "quanlypage:watch").apply { acquire() }
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(applicationContext)
        loader.ensureInitializationComplete(applicationContext, null)
        engine = FlutterEngine(applicationContext).also {
            MethodChannel(it.dartExecutor.binaryMessenger, "quanlypage/watch").setMethodCallHandler { _, result ->
                result.success(true)
                stopSelf()
            }
            it.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "package:quanlypage/watch.dart", "watchMain")
            )
        }
    }

    override fun onDestroy() {
        engine?.destroy()
        engine = null
        if (wake?.isHeld == true) wake?.release()
        super.onDestroy()
    }
}
