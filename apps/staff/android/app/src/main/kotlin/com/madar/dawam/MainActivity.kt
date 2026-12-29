package com.madar.dawam

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        highRefresh.start()
    }

    private val highRefresh = HighRefreshRate(this)

    override fun onResume() {
        super.onResume()
        highRefresh.apply()
    }

    override fun onDestroy() {
        answerAlways()
        highRefresh.stop()
        super.onDestroy()
    }

    private var always: MethodChannel.Result? = null
    private var askAgain = false

    private fun hasAlways(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.Q ||
            checkSelfPermission(Manifest.permission.ACCESS_BACKGROUND_LOCATION) ==
            PackageManager.PERMISSION_GRANTED

    /**
     * "Allow all the time" (CL-4), after "While using the app". From Android
     * 11 the background permission has to be asked alone: together with the
     * foreground ones, Android refuses the request without showing anything.
     * Android 11 and later open the app's location page in Settings.
     */
    private fun requestAlways(result: MethodChannel.Result) {
        answerAlways()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || hasAlways()) {
            result.success(true)
            return
        }
        always = result
        requestPermissions(arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION), ALWAYS_CODE)
    }

    private fun answerAlways() {
        askAgain = false
        always?.success(hasAlways())
        always = null
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<String>,
        grantResults: IntArray,
    ) {
        if (requestCode != ALWAYS_CODE) {
            super.onRequestPermissionsResult(requestCode, permissions, grantResults)
            return
        }
        // No results: another prompt (notifications) was up, and Android takes
        // one at a time. Ask again once that one is gone.
        if (grantResults.isEmpty() && !hasAlways()) askAgain = always != null else answerAlways()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus || !askAgain) return
        always?.let {
            always = null
            requestAlways(it)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // On shift or not (CL-4, CL-17): the app starts and stops the native
        // location service, with its notification in the app's language.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.madar.dawam/tracking")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        DawamTrackingService.start(
                            this,
                            call.argument<String>("title"),
                            call.argument<String>("text"),
                        )
                        result.success(null)
                    }
                    "stop" -> {
                        DawamTrackingService.stop(this)
                        result.success(null)
                    }
                    "requestAlways" -> requestAlways(result)
                    else -> result.notImplemented()
                }
            }
    }

    private companion object {
        const val ALWAYS_CODE = 4712
    }
}
