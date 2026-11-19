package com.example.biocapture

import android.content.Context
import android.hardware.usb.UsbManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val airSnap by lazy { AirSnapCapture(this) }
    private val digitalPersona by lazy { DigitalPersonaCapture(this) }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        // Identifica qual leitor USB está conectado (pelo vendor ID).
        MethodChannel(messenger, SCANNER_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getConnectedScannerType" -> result.success(connectedScannerType())
                else -> result.notImplemented()
            }
        }

        // Tech5 AirSnap (captura de digitais por câmera)
        MethodChannel(messenger, AirSnapCapture.CHANNEL).setMethodCallHandler(airSnap)

        // DigitalPersona U.are.U (leitor USB)
        digitalPersona.attach(MethodChannel(messenger, DigitalPersonaCapture.CHANNEL))
    }

    private fun connectedScannerType(): String {
        val usbManager = getSystemService(Context.USB_SERVICE) as UsbManager
        for (device in usbManager.deviceList.values) {
            when (device.vendorId) {
                DigitalPersonaCapture.VENDOR_ID -> return "digital_persona"
                in FUTRONIC_VENDOR_IDS -> return "futronic"
            }
        }
        return "unknown"
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        airSnap.onRequestPermissionsResult(requestCode, grantResults)
    }

    override fun onDestroy() {
        digitalPersona.dispose()
        super.onDestroy()
    }

    companion object {
        private const val SCANNER_CHANNEL = "com.example.biocapture/scanner"
        private val FUTRONIC_VENDOR_IDS = setOf(0x0834, 0x1491)
    }
}
