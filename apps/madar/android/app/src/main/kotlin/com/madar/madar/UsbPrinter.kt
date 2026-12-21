package com.madar.madar

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbEndpoint
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import com.hoho.android.usbserial.driver.UsbSerialPort
import com.hoho.android.usbserial.driver.UsbSerialProber
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.concurrent.Executors

/**
 * Native USB (OTG host) bridge for receipt printers.
 *
 * Three ways to reach a head, the same as the Rust crate `madar-usbprint`:
 *  - `printer`: USB printer class (7) interface, raw bulk OUT;
 *  - `vendor`: vendor-specific (0xFF) interface with a bulk OUT (many cheap
 *    Xprinter-style heads);
 *  - `serial`: a USB-serial bridge (CH340, CP210x, FTDI, PL2303, CDC) written
 *    as a serial port at a baud rate, through usb-serial-for-android.
 *
 * The saved id string, [classify], [isSerialBridge], [displayName] and
 * [refind] MIRROR `rust-core/crates/madar-usbprint/src/model.rs`; change them
 * together.
 *
 * Android asks the user once per device (the system dialog); there is no
 * permission without it. All device I/O runs on a single background thread;
 * replies go back on the main thread (Flutter requires that).
 */
class UsbPrinter(private val context: Context) {
    companion object {
        const val CHANNEL = "com.madar.madar/usb_printer"

        private const val ACTION_PERMISSION = "com.madar.madar.USB_PERMISSION"
        private const val ID_TAG = "usb1"
        private const val PLATFORM = "android"

        /** Largest single write, like the Rust MAX_CHUNK. */
        private const val MAX_CHUNK = 16 * 1024
        private const val WRITE_TIMEOUT_MS = 10_000
        private const val DEFAULT_BAUD = 9600
        private const val PERMISSION_TIMEOUT_MS = 60_000L

        private const val CLASS_PRINTER = 0x07
        private const val CLASS_VENDOR = 0xFF

        /** Interface classes of devices that are not printers: audio, CDC,
         *  HID, image, mass storage, hub, CDC data, smart card, video,
         *  wireless. */
        private val NOT_PRINTER_CLASSES = setOf(0x01, 0x02, 0x03, 0x06, 0x08, 0x09, 0x0A, 0x0B, 0x0E, 0xE0)

        /** Phones and tablets (ADB, iAP): Apple, Google. */
        private val NOT_PRINTER_VENDORS = setOf(0x05ac, 0x18d1)

        /** USB-serial bridge vendors: WCH CH340, Silicon Labs CP210x, FTDI, Prolific PL2303. */
        private val SERIAL_VENDORS = setOf(0x1a86, 0x10c4, 0x0403, 0x067b)

        fun isSerialBridge(vid: Int) = vid in SERIAL_VENDORS

        private fun escape(s: String) = s.replace("%", "%25").replace(";", "%3B")
        private fun unescape(s: String) = s.replace("%3B", ";").replace("%25", "%")
        private fun hex4(v: Int) = "%04x".format(v and 0xffff)

        /** "Manufacturer Product", just the product when it names the maker. */
        fun displayName(manufacturer: String?, product: String?, vid: Int, pid: Int): String {
            fun clean(s: String?) = s?.trim { it.isWhitespace() || it == '\u0000' }?.takeIf { it.isNotEmpty() }
            val m = clean(manufacturer)
            val p = clean(product)
            return when {
                m != null && p != null ->
                    if (p.lowercase().contains(m.lowercase())) p else "$m $p"
                p != null -> p
                m != null -> "$m USB printer"
                else -> "USB printer ${hex4(vid)}:${hex4(pid)}"
            }
        }
    }

    /** A device failure with one of the reason codes the Dart side maps:
     *  unplugged | permission | busy | timeout | unsupported | io. */
    private class UsbFail(val code: String, message: String) : Exception(message)

    /** A printer id, the same string form as Rust `PrinterId`. */
    private data class Id(
        val kind: String,
        val vid: Int,
        val pid: Int,
        val serial: String,
        val hint: String,
    ) {
        fun encode() = "$ID_TAG;$PLATFORM;$kind;${hex4(vid)};${hex4(pid)};${escape(serial)};${escape(hint)}"

        /** Printer and vendor can be one head seen two ways; serial never crosses. */
        val family: Int get() = if (kind == "serial") 1 else 0
    }

    private fun decode(s: String): Id? {
        val p = s.split(';')
        if (p.size != 7 || p[0] != ID_TAG) return null
        if (p[2] !in setOf("printer", "vendor", "serial")) return null
        val vid = if (p[3].isEmpty()) -1 else p[3].toIntOrNull(16) ?: return null
        val pid = if (p[4].isEmpty()) -1 else p[4].toIntOrNull(16) ?: return null
        return Id(p[2], vid, pid, unescape(p[5]), unescape(p[6]))
    }

    /** One printer on the cable now. [intf]/[endpoint] are set for printer/vendor. */
    private class Found(
        val id: Id,
        val device: UsbDevice,
        val name: String,
        val intf: UsbInterface?,
        val endpoint: UsbEndpoint?,
    )

    private val manager = context.getSystemService(Context.USB_SERVICE) as UsbManager
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    /** The one permission request in flight (main thread only). */
    private var pendingPermission: MethodChannel.Result? = null
    private var permissionReceiver: BroadcastReceiver? = null
    private var permissionTimeout: Runnable? = null

    /** Dispatch a MethodChannel call. Never throws. */
    fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "list" -> result.success(scan().map { it.toMap() })
                "requestPermission" -> {
                    val id = call.argument<String>("id")
                    if (id == null) result.error("io", "id required", null) else requestPermission(id, result)
                }
                "write" -> {
                    val id = call.argument<String>("id")
                    val bytes = call.argument<ByteArray>("bytes")
                    val baud = call.argument<Int>("baud") ?: DEFAULT_BAUD
                    if (id == null || bytes == null) {
                        result.error("io", "id and bytes required", null)
                    } else {
                        onIo(result) { write(id, bytes, if (baud > 0) baud else DEFAULT_BAUD) }
                    }
                }
                else -> result.notImplemented()
            }
        } catch (e: Throwable) {
            result.error("io", e.message ?: "USB error", null)
        }
    }

    /** Run [work] on the I/O thread; deliver its value (or the failure code) on the main thread. */
    private fun onIo(result: MethodChannel.Result, work: () -> Unit) {
        io.execute {
            try {
                work()
                main.post { result.success(true) }
            } catch (e: UsbFail) {
                main.post { result.error(e.code, e.message, null) }
            } catch (e: Throwable) {
                main.post { result.error("io", e.message ?: "USB write failed", null) }
            }
        }
    }

    private fun Found.toMap(): Map<String, Any?> = mapOf(
        "id" to id.encode(),
        "name" to name,
        "kind" to id.kind,
        "vendorId" to id.vid,
        "productId" to id.pid,
        "path" to id.hint,
        "hasPermission" to manager.hasPermission(device),
    )

    // ── discovery (mirrors model.rs classify) ─────────────────────────────────

    /** Android lists every alternate setting as its own [UsbInterface]. Pick the
     *  lowest (interface, alt) of [cls] with a bulk OUT endpoint. */
    private fun pick(d: UsbDevice, cls: Int): Pair<UsbInterface, UsbEndpoint>? {
        var best: Pair<UsbInterface, UsbEndpoint>? = null
        for (i in 0 until d.interfaceCount) {
            val intf = d.getInterface(i)
            if (intf.interfaceClass != cls) continue
            val ep = (0 until intf.endpointCount).map { intf.getEndpoint(it) }.firstOrNull {
                it.type == UsbConstants.USB_ENDPOINT_XFER_BULK && it.direction == UsbConstants.USB_DIR_OUT
            } ?: continue
            val b = best
            if (b == null || (intf.id to intf.alternateSetting) < (b.first.id to b.first.alternateSetting)) {
                best = intf to ep
            }
        }
        return best
    }

    private operator fun Pair<Int, Int>.compareTo(o: Pair<Int, Int>): Int =
        if (first != o.first) first.compareTo(o.first) else second.compareTo(o.second)

    private fun scan(): List<Found> {
        val out = ArrayList<Found>()
        for (d in manager.deviceList.values.sortedBy { it.deviceName }) {
            val vid = d.vendorId
            var kind: String? = null
            var route: Pair<UsbInterface, UsbEndpoint>? = null
            if (isSerialBridge(vid)) {
                kind = "serial"
            } else {
                route = pick(d, CLASS_PRINTER)
                if (route != null) {
                    kind = "printer"
                } else if (vid !in NOT_PRINTER_VENDORS) {
                    val otherKind = (0 until d.interfaceCount).map { d.getInterface(it) }.any {
                        it.interfaceClass in NOT_PRINTER_CLASSES ||
                            (it.interfaceClass == CLASS_VENDOR && it.interfaceSubclass == 0x42)
                    }
                    if (!otherKind) {
                        route = pick(d, CLASS_VENDOR)
                        if (route != null) kind = "vendor"
                    }
                }
                // Not raw-bulk: a serial driver may still drive it (CDC, odd bridges).
                if (kind == null && probe(d) != null) kind = "serial"
            }
            if (kind == null) continue
            // serialNumber needs the user's permission on API 29+.
            val serial = if (manager.hasPermission(d)) {
                try { d.serialNumber ?: "" } catch (_: SecurityException) { "" }
            } else ""
            out.add(
                Found(
                    Id(kind, vid, d.productId, serial, d.deviceName),
                    d,
                    displayName(d.manufacturerName, d.productName, vid, d.productId),
                    route?.first,
                    route?.second,
                ),
            )
        }
        return out
    }

    private fun probe(d: UsbDevice) =
        try { UsbSerialProber.getDefaultProber().probeDevice(d) } catch (_: Exception) { null }

    // ── re-find after a replug (mirrors model.rs refind) ──────────────────────

    /** Exact id; else same kind family + vid/pid: saved serial, else saved path,
     *  else the first; no vid/pid saved: same family on the saved path. */
    private fun refind(saved: Id, now: List<Found>): Found? {
        val encoded = saved.encode()
        now.firstOrNull { it.id.encode() == encoded }?.let { return it }
        val sameFamily = now.filter { it.id.family == saved.family }
        if (saved.vid >= 0 && saved.pid >= 0) {
            val same = sameFamily.filter { it.id.vid == saved.vid && it.id.pid == saved.pid }
            if (saved.serial.isNotEmpty()) {
                same.firstOrNull { it.id.serial == saved.serial }?.let { return it }
            }
            return same.firstOrNull { it.id.hint == saved.hint } ?: same.firstOrNull()
        }
        return sameFamily.firstOrNull { it.id.hint == saved.hint }
    }

    private fun find(id: String): Found {
        val saved = decode(id) ?: throw UsbFail("io", "Unreadable USB printer id")
        return refind(saved, scan()) ?: throw UsbFail("unplugged", "USB printer is not connected")
    }

    // ── permission ────────────────────────────────────────────────────────────

    /** Ask Android to let this app use the printer; the answer comes with the
     *  system dialog's broadcast. One request at a time, 60 s at most. */
    private fun requestPermission(id: String, result: MethodChannel.Result) {
        val found = try { find(id) } catch (e: UsbFail) {
            result.error(e.code, e.message, null)
            return
        }
        val device = found.device
        if (manager.hasPermission(device)) {
            result.success(true)
            return
        }
        if (pendingPermission != null) {
            result.error("busy", "Another USB permission request is open", null)
            return
        }
        pendingPermission = result
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(c: Context, intent: Intent) {
                if (intent.action != ACTION_PERMISSION) return
                finishPermission(intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false))
            }
        }
        permissionReceiver = receiver
        val filter = IntentFilter(ACTION_PERMISSION)
        if (Build.VERSION.SDK_INT >= 33) {
            context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            context.registerReceiver(receiver, filter)
        }
        val timeout = Runnable { finishPermission(false) }
        permissionTimeout = timeout
        main.postDelayed(timeout, PERMISSION_TIMEOUT_MS)
        try {
            // The system fills the extras, so the PendingIntent must be mutable
            // (Android 12+); the Intent is explicit (Android 14 rejects a
            // mutable one with no package).
            val intent = Intent(ACTION_PERMISSION).setPackage(context.packageName)
            var flags = PendingIntent.FLAG_UPDATE_CURRENT
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) flags = flags or PendingIntent.FLAG_MUTABLE
            manager.requestPermission(device, PendingIntent.getBroadcast(context, 0, intent, flags))
        } catch (e: Throwable) {
            finishPermission(false)
        }
    }

    private fun finishPermission(granted: Boolean) {
        val result = pendingPermission ?: return
        pendingPermission = null
        permissionTimeout?.let { main.removeCallbacks(it) }
        permissionTimeout = null
        permissionReceiver?.let { try { context.unregisterReceiver(it) } catch (_: Exception) {} }
        permissionReceiver = null
        result.success(granted)
    }

    // ── writing ───────────────────────────────────────────────────────────────

    private fun write(id: String, bytes: ByteArray, baud: Int) {
        val found = find(id)
        val device = found.device
        if (!manager.hasPermission(device)) {
            throw UsbFail("permission", "Android has not allowed Madar to use this USB printer")
        }
        if (found.id.kind == "serial") writeSerial(device, bytes, baud) else writeBulk(found, bytes)
    }

    private fun writeBulk(found: Found, bytes: ByteArray) {
        val intf = found.intf ?: throw UsbFail("io", "No printer interface")
        val ep = found.endpoint ?: throw UsbFail("io", "No printer endpoint")
        val conn = manager.openDevice(found.device)
            ?: throw UsbFail("unplugged", "Could not open the USB printer")
        var claimed = false
        try {
            if (!conn.claimInterface(intf, true)) {
                throw UsbFail("busy", "Another app or driver is using the USB printer")
            }
            claimed = true
            if (intf.alternateSetting != 0) conn.setInterface(intf)
            var off = 0
            while (off < bytes.size) {
                val len = minOf(MAX_CHUNK, bytes.size - off)
                var sent = 0
                var retried = false
                while (sent < len) {
                    val n = conn.bulkTransfer(ep, bytes, off + sent, len - sent, WRITE_TIMEOUT_MS)
                    if (n < 0) throw UsbFail("timeout", "The USB printer did not take the data in time")
                    sent += n
                    if (sent < len) {
                        // A short write: offer the rest once more, then give up.
                        if (retried) throw UsbFail("io", "The USB printer took only part of the data")
                        retried = true
                    }
                }
                off += len
            }
        } finally {
            if (claimed) try { conn.releaseInterface(intf) } catch (_: Exception) {}
            try { conn.close() } catch (_: Exception) {}
        }
    }

    private fun writeSerial(device: UsbDevice, bytes: ByteArray, baud: Int) {
        val driver = probe(device) ?: throw UsbFail("unsupported", "No serial driver for this USB device")
        val port: UsbSerialPort = driver.ports.firstOrNull()
            ?: throw UsbFail("unsupported", "This USB device has no serial port")
        val conn = manager.openDevice(device) ?: throw UsbFail("unplugged", "Could not open the USB printer")
        var opened = false
        try {
            port.open(conn)
            opened = true
            port.setParameters(baud, 8, UsbSerialPort.STOPBITS_1, UsbSerialPort.PARITY_NONE)
            // Some chips have no control lines; ignore that.
            try { port.setDTR(true) } catch (_: Exception) {}
            try { port.setRTS(true) } catch (_: Exception) {}
            var off = 0
            while (off < bytes.size) {
                val end = minOf(off + MAX_CHUNK, bytes.size)
                val chunk = bytes.copyOfRange(off, end)
                // 10 bits per byte on the wire, doubled; 16 KiB at 9600 baud is ~17 s.
                val timeout = maxOf(WRITE_TIMEOUT_MS, chunk.size * 10 * 1000 / baud * 2)
                port.write(chunk, timeout)
                off = end
            }
        } catch (e: UsbFail) {
            throw e
        } catch (e: IOException) {
            val m = e.message ?: ""
            when {
                e.javaClass.simpleName.contains("Timeout") || m.contains("timeout", true) ->
                    throw UsbFail("timeout", "The USB printer did not take the data in time")
                m.contains("closed", true) || m.contains("disconnect", true) || m.contains("no such", true) ->
                    throw UsbFail("unplugged", "The USB printer was unplugged")
                else -> throw UsbFail("io", "USB serial write failed: $m")
            }
        } finally {
            if (opened) try { port.close() } catch (_: Exception) {}
            try { conn.close() } catch (_: Exception) {}
        }
    }
}
