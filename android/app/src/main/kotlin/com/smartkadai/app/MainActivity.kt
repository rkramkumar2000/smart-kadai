package com.smartkadai.app

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.UUID
import java.util.concurrent.Executors

/// Sends bills to a paired Bluetooth thermal printer (TVS and most
/// others) over the classic serial port profile.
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
}
