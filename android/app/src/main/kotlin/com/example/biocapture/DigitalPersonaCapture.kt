package com.example.biocapture

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import com.digitalpersona.uareu.Fid
import com.digitalpersona.uareu.Reader
import com.digitalpersona.uareu.UareUGlobal
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Captura com leitores DigitalPersona U.are.U via USB.
 *
 * Métodos do canal: `startCapture` -> {success, imageBytes (PNG), width, height, quality};
 * `stopCapture`. O nativo envia `dpStatus` (String) para o Dart durante a captura.
 */
class DigitalPersonaCapture(private val activity: Activity) : MethodChannel.MethodCallHandler {

    private val mainHandler = Handler(Looper.getMainLooper())

    // Uma thread só: o SDK é bloqueante e o leitor é aberto em modo EXCLUSIVE.
    private val executor: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "digitalpersona-capture").apply { isDaemon = true }
    }

    private var channel: MethodChannel? = null
    private var pendingResult: MethodChannel.Result? = null

    private val usbReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action != ACTION_USB_PERMISSION) return
            if (intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false)) {
                startCapture()
            } else {
                finishWithError("PERMISSION_DENIED", "Permissão USB negada pelo usuário")
            }
        }
    }

    fun attach(channel: MethodChannel) {
        this.channel = channel
        channel.setMethodCallHandler(this)
        val filter = IntentFilter(ACTION_USB_PERMISSION)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            activity.registerReceiver(usbReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            activity.registerReceiver(usbReceiver, filter)
        }
    }

    fun dispose() {
        runCatching { activity.unregisterReceiver(usbReceiver) }
        executor.shutdownNow()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "startCapture" -> {
                if (pendingResult != null) {
                    result.error("BUSY", "Já existe uma captura em andamento", null)
                    return
                }
                pendingResult = result
                requestPermissionAndStart()
            }
            "stopCapture" -> executor.execute {
                runCatching {
                    UareUGlobal.GetReaderCollection(activity.applicationContext)?.let { readers ->
                        readers.GetReaders()
                        if (readers.size > 0) {
                            runCatching { readers.get(0).CancelCapture() }
                            runCatching { readers.get(0).Close() }
                        }
                    }
                }
                mainHandler.post { result.success(null) }
            }
            else -> result.notImplemented()
        }
    }

    private fun requestPermissionAndStart() {
        val usbManager = activity.getSystemService(Context.USB_SERVICE) as UsbManager
        val device: UsbDevice? = usbManager.deviceList.values.firstOrNull { it.vendorId == VENDOR_ID }
        if (device == null) {
            finishWithError("NO_READER", "Nenhum leitor Digital Persona conectado via USB")
            return
        }
        if (usbManager.hasPermission(device)) {
            startCapture()
            return
        }
        // Intent explícita (setPackage): Intents implícitas em PendingIntent mutável são
        // bloqueadas a partir do targetSdk 34. MUTABLE é necessário para o UsbManager anexar os extras.
        val intent = Intent(ACTION_USB_PERMISSION).setPackage(activity.packageName)
        var flags = PendingIntent.FLAG_UPDATE_CURRENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            flags = flags or PendingIntent.FLAG_MUTABLE
        }
        usbManager.requestPermission(device, PendingIntent.getBroadcast(activity, 0, intent, flags))
    }

    private fun startCapture() {
        if (pendingResult == null) return
        executor.execute {
            try {
                val readers = UareUGlobal.GetReaderCollection(activity.applicationContext)
                if (readers == null) {
                    finishWithError("SDK_ERROR", "Não foi possível inicializar o SDK Digital Persona")
                    return@execute
                }
                readers.GetReaders()
                if (readers.size == 0) {
                    finishWithError("NO_READER", "Nenhum leitor Digital Persona encontrado pelo SDK")
                    return@execute
                }

                val reader = readers.get(0)
                status("Abrindo leitor: ${reader.GetDescription().name}")
                reader.Open(Reader.Priority.EXCLUSIVE)
                try {
                    status("Aguardando digital...")
                    val caps = reader.GetCapabilities()
                    val dpi = caps.resolutions.firstOrNull() ?: 500
                    val capture = reader.Capture(
                        Fid.Format.ANSI_381_2004,
                        Reader.ImageProcessing.IMG_PROC_DEFAULT,
                        dpi,
                        -1, // sem timeout
                    )
                    if (capture == null || capture.quality != Reader.CaptureQuality.GOOD) {
                        val quality = capture?.quality?.name ?: "UNKNOWN"
                        finishWithError("CAPTURE_QUALITY", "Qualidade insuficiente: $quality")
                        return@execute
                    }
                    val view = capture.image?.getViews()?.firstOrNull()
                    if (view == null) {
                        finishWithError("CAPTURE_EMPTY", "Imagem capturada está vazia")
                        return@execute
                    }
                    val png = grayscaleToPng(view.getImageData(), view.getWidth(), view.getHeight())
                    finishWithSuccess(
                        mapOf(
                            "success" to true,
                            "imageBytes" to png,
                            "width" to view.getWidth(),
                            "height" to view.getHeight(),
                            "quality" to capture.quality.name,
                        )
                    )
                } finally {
                    runCatching { reader.Close() }
                }
            } catch (e: Exception) {
                finishWithError("DP_ERROR", e.toString())
            }
        }
    }

    private fun grayscaleToPng(raw: ByteArray, width: Int, height: Int): ByteArray {
        val pixels = IntArray(width * height)
        for (i in pixels.indices) {
            val v = raw[i].toInt() and 0xFF
            pixels[i] = (0xFF shl 24) or (v shl 16) or (v shl 8) or v
        }
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        try {
            bitmap.setPixels(pixels, 0, width, 0, 0, width, height)
            return ByteArrayOutputStream().use { stream ->
                bitmap.compress(Bitmap.CompressFormat.PNG, 100, stream)
                stream.toByteArray()
            }
        } finally {
            bitmap.recycle()
        }
    }

    private fun status(message: String) = mainHandler.post { channel?.invokeMethod("dpStatus", message) }

    private fun finishWithSuccess(value: Any) = mainHandler.post {
        pendingResult?.success(value)
        pendingResult = null
    }

    private fun finishWithError(code: String, message: String) = mainHandler.post {
        pendingResult?.error(code, message, null)
        pendingResult = null
    }

    companion object {
        const val CHANNEL = "com.example.biocapture/digitalpersona"
        private const val ACTION_USB_PERMISSION = "com.example.biocapture.USB_PERMISSION"
        const val VENDOR_ID = 0x05BA
    }
}
