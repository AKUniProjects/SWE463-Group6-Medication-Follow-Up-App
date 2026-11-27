package com.example.medication_follow_up_app

import android.app.NotificationManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "medfollow/notification_tray")
            .setMethodCallHandler { call, result ->
                if (call.method == "dismiss") {
                    val id = call.arguments as Int
                    getSystemService(NotificationManager::class.java).cancel(id)
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
    }
}
