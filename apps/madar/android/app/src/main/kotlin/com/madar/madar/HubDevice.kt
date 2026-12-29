package com.madar.madar

import android.content.Context
import android.content.Intent
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * The branch hub's part of Android (`hub_device.dart`): the secret that opens
 * this device's key, encrypted by a key that never leaves the Keystore, and the
 * service that keeps a till reachable with its screen off ([HubService]).
 *
 * `read` answers null only when there is no secret, or one that can never be
 * opened again. A Keystore that fails for now is an error, so that Dart never
 * makes a new secret over a good one.
 */
class HubDevice(private val context: Context) {
    private val prefs = context.getSharedPreferences("hub_device", Context.MODE_PRIVATE)

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "read" -> result.success(read())
                "write" -> {
                    write(call.arguments as String)
                    result.success(null)
                }
                "keepAwake" -> {
                    keepAwake(call.arguments as Boolean)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            // The class only: a message could hold what was being written.
            result.error("hub_device", e.javaClass.simpleName, null)
        }
    }

    private fun key(): SecretKey? =
        KeyStore.getInstance(KEYSTORE).apply { load(null) }.getKey(ALIAS, null) as SecretKey?

    private fun newKey(): SecretKey =
        KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE).run {
            init(
                KeyGenParameterSpec.Builder(
                    ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
                )
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build(),
            )
            generateKey()
        }

    private fun read(): String? {
        val kept = prefs.getString(KEPT, null) ?: return null
        val key = key() ?: return null
        val (iv, sealed) = kept.split(':').map { Base64.decode(it, Base64.NO_WRAP) }
        return try {
            val cipher = Cipher.getInstance(CIPHER)
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, iv))
            String(cipher.doFinal(sealed), Charsets.UTF_8)
        } catch (_: AEADBadTagException) {
            null
        } catch (_: KeyPermanentlyInvalidatedException) {
            null
        }
    }

    private fun write(secret: String) {
        val cipher = Cipher.getInstance(CIPHER)
        cipher.init(Cipher.ENCRYPT_MODE, key() ?: newKey())
        val sealed = cipher.doFinal(secret.toByteArray(Charsets.UTF_8))
        val kept = listOf(cipher.iv, sealed)
            .joinToString(":") { Base64.encodeToString(it, Base64.NO_WRAP) }
        check(prefs.edit().putString(KEPT, kept).commit())
    }

    private fun keepAwake(on: Boolean) {
        val service = Intent(context, HubService::class.java)
        if (on) ContextCompat.startForegroundService(context, service) else context.stopService(service)
    }

    companion object {
        const val CHANNEL = "madar/hub_device"
        private const val KEYSTORE = "AndroidKeyStore"
        private const val ALIAS = "hub_device_key"
        private const val KEPT = "sealed"
        private const val CIPHER = "AES/GCM/NoPadding"
    }
}
