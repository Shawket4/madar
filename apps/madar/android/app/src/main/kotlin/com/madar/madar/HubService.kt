package com.madar.madar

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
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat

/**
 * Keeps a till that stays in the shop running and reachable on the Wi-Fi while
 * its screen is off or another app is in front: the branch's other devices may
 * be working through it. It does no work of its own; the core does, in this
 * process.
 *
 * Runs only where the branch hub is switched on and this till stays in the shop
 * (`HubSetupView.keepAwake`). Ends with the app: swiped away, the till is off,
 * and the next device in line takes over.
 */
class HubService : Service() {
    private var multicast: WifiManager.MulticastLock? = null
    private var wifi: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
        } else {
            0
        }
        ServiceCompat.startForeground(this, ID, notice(), type)
        hold()
        // Not started again by the system without the app: the core lives in it.
        return START_NOT_STICKY
    }

    private fun hold() {
        val manager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        if (multicast == null) {
            multicast = manager.createMulticastLock(TAG).apply {
                setReferenceCounted(false)
                acquire()
            }
        }
        if (wifi == null) {
            @Suppress("DEPRECATION")
            wifi = manager.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, TAG).apply {
                setReferenceCounted(false)
                acquire()
            }
        }
    }

    private fun notice() = NotificationCompat.Builder(this, channel())
        .setSmallIcon(R.mipmap.ic_launcher)
        .setContentTitle(getString(R.string.app_name))
        .setContentText(getString(R.string.hub_service_notice))
        .setOngoing(true)
        .setSilent(true)
        .setContentIntent(
            PendingIntent.getActivity(
                this,
                0,
                Intent(this, MainActivity::class.java),
                PendingIntent.FLAG_IMMUTABLE,
            ),
        )
        .build()

    private fun channel(): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(
                    CHANNEL,
                    getString(R.string.hub_service_channel),
                    NotificationManager.IMPORTANCE_LOW,
                ),
            )
        }
        return CHANNEL
    }

    override fun onTaskRemoved(rootIntent: Intent?) = stopSelf()

    override fun onDestroy() {
        multicast?.release()
        wifi?.release()
        super.onDestroy()
    }

    private companion object {
        const val ID = 4760
        const val TAG = "branch_hub"
        const val CHANNEL = "branch_hub"
    }
}
