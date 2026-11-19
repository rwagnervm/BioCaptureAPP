package com.example.biocapture

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.util.Base64
import ai.tech5.finger.utils.CaptureMode
import ai.tech5.finger.utils.CaptureSpeed
import ai.tech5.finger.utils.FingerCaptureResult
import ai.tech5.finger.utils.ImageConfiguration
import ai.tech5.finger.utils.ImageType
import ai.tech5.finger.utils.SegmentationMode
import ai.tech5.finger.utils.T5FingerCaptureController
import ai.tech5.finger.utils.T5FingerCapturedListener
import ai.tech5.sdk.abis.T5AirSnap.T5AirSnap
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Captura touchless de digitais com o Tech5 T5AirSnap (portado do projeto airsnap_datavalid).
 *
 * Métodos do canal:
 *  - `sdkVersion` -> String?
 *  - `capture` {mode: RIGHT_THUMB|LEFT_THUMB|RIGHT_SLAP|LEFT_SLAP, liveness?: Boolean}
 *      -> {fingers: [{pos (NIST 1..10), nfiq2: 0..100?, wsq: base64, png: base64?}], liveness: [...]}
 */
class AirSnapCapture(private val activity: Activity) : MethodChannel.MethodCallHandler, T5FingerCapturedListener {

    private val mainHandler = Handler(Looper.getMainLooper())
    private var pendingResult: MethodChannel.Result? = null
    private var pendingCall: MethodCall? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "sdkVersion" -> result.success(sdkVersion())
            "capture" -> startCapture(call, result)
            else -> result.notImplemented()
        }
    }

    /** Deve ser chamado pelo onRequestPermissionsResult da Activity. */
    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != CAMERA_REQUEST) return false
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            launchCapture()
        } else {
            finishWithError("PERMISSION_DENIED", "Permissão de câmera negada")
        }
        return true
    }

    // O T5AirSnap carrega as libs nativas no construtor; carregamos aqui para o getVersion() estático funcionar.
    private fun sdkVersion(): String? = runCatching {
        listOf("c++_shared", "opencv_world", "T5NistLibrary", "T5AirSnap").forEach(System::loadLibrary)
        T5AirSnap.getVersion()
    }.getOrNull()

    private fun startCapture(call: MethodCall, result: MethodChannel.Result) {
        if (pendingResult != null) {
            result.error("BUSY", "Já existe uma captura em andamento", null)
            return
        }
        pendingResult = result
        pendingCall = call

        if (ContextCompat.checkSelfPermission(activity, Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            ActivityCompat.requestPermissions(activity, arrayOf(Manifest.permission.CAMERA), CAMERA_REQUEST)
            return
        }
        launchCapture()
    }

    private fun launchCapture() {
        val call = pendingCall ?: return
        val mode = when (call.argument<String>("mode")) {
            "LEFT_THUMB" -> SegmentationMode.SEGMENTATION_MODE_LEFT_THUMB
            "RIGHT_SLAP" -> SegmentationMode.SEGMENTATION_MODE_RIGHT_SLAP
            "LEFT_SLAP" -> SegmentationMode.SEGMENTATION_MODE_LEFT_SLAP
            else -> SegmentationMode.SEGMENTATION_MODE_RIGHT_THUMB
        }

        // Dedos segmentados: WSQ (enviado ao BioCapture/Datavalid) + PNG (apenas pré-visualização)
        val fingerImages = ImageConfiguration().apply {
            primaryImageType = ImageType.IMAGE_TYPE_WSQ
            setIsCropImage(false)
            isRequireDisplayImage = true
            displayImageType = ImageType.IMAGE_TYPE_PNG
        }
        val slapImages = ImageConfiguration().apply {
            primaryImageType = ImageType.IMAGE_TYPE_PNG
            setIsCropImage(false)
        }

        try {
            T5FingerCaptureController.getInstance().apply {
                setLicense(call.argument<String>("license") ?: "")
                setSegmentationModes(linkedSetOf(mode))
                setCaptureMode(CaptureMode.CAPTURE_MODE_SELF)
                setCaptureSpeed(CaptureSpeed.CAPTURE_SPEED_NORMAL)
                setLivenessCheck(call.argument<Boolean>("liveness") ?: true)
                setIsGetQuality(true)
                // NFIQ2 (modelo NIST em assets/models/finger_nfiq2_cv.txt + .yaml). Se não carregar,
                // a FingerCaptureActivity segue sem NFIQ2 em vez de abortar a captura.
                setIsGetNist2Quality(true)
                setDetectorThreshold(0.9f)
                setTimeoutInSecs(60)
                setTitle("Captura de digitais")
                setShowBackButton(true)
                setMissingFingers(arrayListOf())
                setSegmentedFingerImagesConfig(fingerImages)
                setSlapImagesConfig(slapImages)
                showElipses(true)
                captureFingers(activity, this@AirSnapCapture)
            }
        } catch (e: Exception) {
            finishWithError("CAPTURE_ERROR", e.message ?: e.toString())
        }
    }

    // O Tech5 pode chamar estes callbacks fora da main thread; respostas do MethodChannel precisam estar nela.
    override fun onSuccess(captureResult: FingerCaptureResult) {
        val fingers = captureResult.fingers.orEmpty().map { f ->
            mapOf(
                "pos" to f.pos,
                // NFIQ2 do NIST (0..100, maior = melhor); -1 quando não calculado.
                "nfiq2" to f.nist2Quality.takeIf { it in 0..100 },
                "wsq" to f.primaryImage?.let { Base64.encodeToString(it, Base64.NO_WRAP) },
                "png" to f.displayImage?.let { Base64.encodeToString(it, Base64.NO_WRAP) },
            )
        }
        val liveness = captureResult.livenessScores.orEmpty().map { mapOf("pos" to it.pos, "score" to it.score.toDouble()) }
        mainHandler.post {
            pendingResult?.success(mapOf("fingers" to fingers, "liveness" to liveness))
            clearPending()
        }
    }

    override fun onFailure(errorMessage: String?) = finishWithError("CAPTURE_FAILED", errorMessage ?: "Falha na captura")

    override fun onTimedout() = finishWithError("TIMEOUT", "Tempo de captura esgotado")

    override fun onCancelled() = finishWithError("CANCELLED", "Captura cancelada")

    private fun finishWithError(code: String, message: String) {
        mainHandler.post {
            pendingResult?.error(code, message, null)
            clearPending()
        }
    }

    private fun clearPending() {
        pendingResult = null
        pendingCall = null
    }

    companion object {
        const val CHANNEL = "com.example.biocapture/airsnap"
        private const val CAMERA_REQUEST = 4201
    }
}
