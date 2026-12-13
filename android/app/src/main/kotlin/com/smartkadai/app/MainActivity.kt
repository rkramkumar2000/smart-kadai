package com.smartkadai.app

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbEndpoint
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import android.app.PendingIntent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.UUID
import java.util.concurrent.Executors

/// Sends bills to a thermal printer (TVS and most others): a paired
/// Bluetooth printer over the classic serial port profile, or a USB
/// printer plugged into the phone with an OTG cable.
class MainActivity : FlutterActivity() {
    private val io = Executors.newSingleThreadExecutor()
    private val spp = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Opens the phone's settings page for Smart Kadai, so the owner can
        // allow the microphone after saying "Don't allow".
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "smart_kadai/system")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "appSettings" -> {
                        try {
                            startActivity(
                                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null))
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            )
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("settings", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "smart_kadai/usb_printer")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "list" -> result.success(usbPrinters().map { (d, _) ->
                        mapOf("name" to usbName(d), "id" to "${d.vendorId}:${d.productId}")
                    })
                    "print" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val id = call.argument<String>("id") ?: ""
                        if (bytes == null) {
                            result.error("args", "Nothing to print.", null)
                            return@setMethodCallHandler
                        }
                        val all = usbPrinters()
                        val found = all.firstOrNull { (d, _) -> "${d.vendorId}:${d.productId}" == id } ?: all.firstOrNull()
                        if (found == null) {
                            result.error("print", "No USB printer found. Check the cable and that the printer is on.", null)
                            return@setMethodCallHandler
                        }
                        val usb = getSystemService(Context.USB_SERVICE) as UsbManager
                        if (!usb.hasPermission(found.first)) {
                            askUsb(found.first)
                            result.error("permission", "Tap OK on the phone to allow the printer, then print again.", null)
                            return@setMethodCallHandler
                        }
                        io.execute {
                            val err = sendUsb(found.first, found.second, bytes)
                            runOnUiThread {
                                if (err == null) result.success(true)
                                else result.error("print", err, null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "smart_kadai/bt_printer")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "paired" -> {
                        if (!allowed()) {
                            ask()
                            result.error("permission", "Allow Nearby devices for Smart Kadai, then try again.", null)
                        } else {
                            result.success(paired())
                        }
                    }
                    "print" -> {
                        val address = call.argument<String>("address")
                        val bytes = call.argument<ByteArray>("bytes")
                        if (address == null || bytes == null) {
                            result.error("args", "No printer chosen.", null)
                        } else if (!allowed()) {
                            ask()
                            result.error("permission", "Allow Nearby devices for Smart Kadai, then try again.", null)
                        } else {
                            io.execute {
                                val err = send(address, bytes)
                                runOnUiThread {
                                    if (err == null) result.success(true)
                                    else result.error("print", err, null)
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun allowed(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED

    private fun ask() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            requestPermissions(arrayOf(Manifest.permission.BLUETOOTH_CONNECT), 7)
        }
    }

    @SuppressLint("MissingPermission")
    private fun paired(): List<Map<String, String>> {
        val adapter = (getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter
            ?: return emptyList()
        return adapter.bondedDevices.map { mapOf("name" to (it.name ?: it.address), "address" to it.address) }
    }

    @SuppressLint("MissingPermission")
    private fun send(address: String, bytes: ByteArray): String? {
        val adapter = (getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter
            ?: return "This phone has no Bluetooth."
        if (!adapter.isEnabled) return "Turn on Bluetooth."
        return try {
            adapter.cancelDiscovery()
            val socket = adapter.getRemoteDevice(address).createRfcommSocketToServiceRecord(spp)
            socket.use {
                it.connect()
                val out = it.outputStream
                // Small pieces: some printers drop data sent too fast.
                var i = 0
                while (i < bytes.size) {
                    val n = minOf(512, bytes.size - i)
                    out.write(bytes, i, n)
                    out.flush()
                    i += n
                    Thread.sleep(20)
                }
                Thread.sleep(300)
            }
            null
        } catch (e: Exception) {
            "Could not reach the printer. Is it on and paired? (${e.message})"
        }
    }

    // ------------------------------------------------------ USB printer

    /// USB devices that can take a bill: printers first, then any other
    /// device with a bulk "out" endpoint (some printers do not say they
    /// are printers).
    private fun usbPrinters(): List<Pair<UsbDevice, Pair<UsbInterface, UsbEndpoint>>> {
        val usb = getSystemService(Context.USB_SERVICE) as? UsbManager ?: return emptyList()
        val printers = mutableListOf<Pair<UsbDevice, Pair<UsbInterface, UsbEndpoint>>>()
        val others = mutableListOf<Pair<UsbDevice, Pair<UsbInterface, UsbEndpoint>>>()
        for (d in usb.deviceList.values) {
            var best: Pair<UsbInterface, UsbEndpoint>? = null
            var isPrinter = false
            for (i in 0 until d.interfaceCount) {
                val intf = d.getInterface(i)
                for (e in 0 until intf.endpointCount) {
                    val ep = intf.getEndpoint(e)
                    if (ep.type == UsbConstants.USB_ENDPOINT_XFER_BULK && ep.direction == UsbConstants.USB_DIR_OUT) {
                        val p = intf.interfaceClass == UsbConstants.USB_CLASS_PRINTER
                        if (best == null || (p && !isPrinter)) {
                            best = intf to ep
                            isPrinter = p
                        }
                    }
                }
            }
            if (best != null) (if (isPrinter) printers else others).add(d to best)
        }
        return printers + others
    }

    private fun usbName(d: UsbDevice): String {
        val n = listOfNotNull(d.manufacturerName, d.productName).joinToString(" ").trim()
        return n.ifEmpty { "USB printer" }
    }

    private fun askUsb(d: UsbDevice) {
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
        val intent = Intent("com.smartkadai.app.USB_PERMISSION").setPackage(packageName)
        val usb = getSystemService(Context.USB_SERVICE) as UsbManager
        usb.requestPermission(d, PendingIntent.getBroadcast(this, 0, intent, flags))
    }

    private fun sendUsb(d: UsbDevice, target: Pair<UsbInterface, UsbEndpoint>, bytes: ByteArray): String? {
        val usb = getSystemService(Context.USB_SERVICE) as UsbManager
        val conn = usb.openDevice(d) ?: return "Could not open the USB printer. Unplug it, plug it back in and try again."
        return try {
            val (intf, ep) = target
            if (!conn.claimInterface(intf, true)) return "The USB printer is busy. Try again."
            // Small pieces with a long wait: thermal printers take data
            // only as fast as they print.
            var i = 0
            val chunk = 4096
            while (i < bytes.size) {
                val n = minOf(chunk, bytes.size - i)
                val piece = bytes.copyOfRange(i, i + n)
                val sent = conn.bulkTransfer(ep, piece, n, 5000)
                if (sent <= 0) return "The printer stopped taking the bill. Is the paper in and the lid closed?"
                i += sent
            }
            conn.releaseInterface(intf)
            null
        } catch (e: Exception) {
            "Could not print on the USB printer (${e.message})"
        } finally {
            conn.close()
        }
    }
}
