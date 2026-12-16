package com.vanxharu.quanlypage

import android.app.Notification
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject

// Tự nhận chuyển khoản: thông báo có mã thanh toán DV… → đưa sang Dart (bank.dart bankMain, chạy nền kể cả khi app tắt).
// Dart lọc app ngân hàng, khớp báo giá, đánh dấu đã nhận tiền.
class BankListener : NotificationListenerService() {
    companion object {
        private var queue = JSONArray()
        private var channel: MethodChannel? = null
        private val code = Regex("DV[A-Z2-9]{6}")

        // shortcut: hàng chờ chỉ ở bộ nhớ, máy giết app giữa chừng thì mất thông báo đó (xác nhận tay); cần thì lưu ra file.
        @Synchronized fun take(): String = queue.toString().also { queue = JSONArray() }
        @Synchronized fun add(o: JSONObject) { queue.put(o) }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        if (sbn.packageName == packageName) return
        val ex = sbn.notification.extras
        val text = listOf(Notification.EXTRA_TITLE, Notification.EXTRA_TEXT, Notification.EXTRA_BIG_TEXT)
            .mapNotNull { ex.getCharSequence(it)?.toString() }.distinct().joinToString("\n")
        if (!code.containsMatchIn(text.uppercase().replace(Regex("\\s"), ""))) return
        val app = try {
            packageManager.getApplicationLabel(packageManager.getApplicationInfo(sbn.packageName, 0)).toString()
        } catch (e: Exception) { "" }
        add(JSONObject().put("pkg", sbn.packageName).put("app", app).put("text", text).put("at", sbn.postTime))
        wake()
    }

    private fun wake() {
        channel?.let { it.invokeMethod("wake", null); return }
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(applicationContext)
        loader.ensureInitializationComplete(applicationContext, null)
        val engine = FlutterEngine(applicationContext)
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "quanlypage/bank").apply {
            setMethodCallHandler { call, result -> if (call.method == "take") result.success(take()) else result.notImplemented() }
        }
        engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "bankMain"))
    }
}
