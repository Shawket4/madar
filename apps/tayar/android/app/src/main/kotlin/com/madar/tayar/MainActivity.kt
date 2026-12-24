package com.madar.tayar

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ContentResolver
import android.media.AudioAttributes
import android.media.Ringtone
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val highRefresh = HighRefreshRate(this)
    private var ringing: Ringtone? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        highRefresh.start()
        makeChannel()
    }

    override fun onResume() {
        super.onResume()
        highRefresh.apply()
    }

    override fun onDestroy() {
        highRefresh.stop()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // lib/platform/phone.dart
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tayar/phone")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "awake" -> {
                        if (call.arguments == true) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                        result.success(null)
                    }
                    "ring" -> {
                        ring()
                        result.success(null)
                    }
                    "about" -> result.success(mapOf("model" to model, "version" to version))
                    else -> result.notImplemented()
                }
            }
    }

    /** "Samsung SM-A155F", "Redmi Note 12": the maker once. */
    private val model: String
        get() = if (Build.MODEL.startsWith(Build.MANUFACTURER, ignoreCase = true)) {
            Build.MODEL
        } else {
            "${Build.MANUFACTURER.replaceFirstChar(Char::uppercase)} ${Build.MODEL}"
        }

    private val version: String?
        get() = packageManager.getPackageInfo(packageName, 0).versionName

    private val sound: Uri
        get() = Uri.parse("${ContentResolver.SCHEME_ANDROID_RESOURCE}://$packageName/raw/order")

    private val attributes: AudioAttributes
        get() = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()

    /**
     * The channel the server's pushes ring on: its id is a constant of theirs
     * (MadarRust push/rider.rs). Android keeps the first sound a channel was
     * made with, and at every later start only takes over a new name, in the
     * phone's language.
     */
    private fun makeChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channel = NotificationChannel(
            "rider_orders",
            getString(R.string.channel_orders),
            NotificationManager.IMPORTANCE_HIGH,
        )
        channel.description = getString(R.string.channel_orders_what)
        channel.setSound(sound, attributes)
        channel.enableVibration(true)
        channel.vibrationPattern = longArrayOf(0, 600, 300, 600, 300, 600)
        getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
    }

    /** With the app open Android shows no notification, and rings for none. */
    private fun ring() {
        ringing?.stop()
        ringing = RingtoneManager.getRingtone(this, sound)?.apply {
            audioAttributes = attributes
            play()
        }
    }
}
