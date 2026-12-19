package com.madar.tayar

import android.content.pm.PackageManager
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.MessageDigest

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tayar/maps")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "key" -> result.success(mapsHeaders())
                    "routes" -> result.success(builtIn("com.madar.tayar.ROUTES_KEY"))
                    "awake" -> {
                        if (call.arguments == true) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * From maps.xcconfig, through the manifest; null when the build has none. A
     * key locked to this app wants its package and signing certificate beside it.
     */
    private fun mapsHeaders(): Map<String, String>? {
        val key = builtIn("com.google.android.geo.API_KEY") ?: return null
        return mapOf(
            "X-Goog-Api-Key" to key,
            "X-Android-Package" to packageName,
            "X-Android-Cert" to signedWith(),
        )
    }

    private fun builtIn(name: String): String? = packageManager
        .getApplicationInfo(packageName, PackageManager.GET_META_DATA)
        .metaData
        ?.getString(name)
        ?.takeIf { it.isNotBlank() }

    @Suppress("DEPRECATION")
    private fun signedWith(): String {
        val signature = packageManager
            .getPackageInfo(packageName, PackageManager.GET_SIGNATURES)
            .signatures
            ?.firstOrNull() ?: return ""
        return MessageDigest.getInstance("SHA-1")
            .digest(signature.toByteArray())
            .joinToString("") { "%02X".format(it) }
    }
}
