package dev.pcphonecam.phone_app

import android.content.Context
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class CameraCapabilitiesPlugin(private val context: Context) :
    MethodChannel.MethodCallHandler {

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "getCapabilities") {
            result.notImplemented()
            return
        }
        try {
            val mgr = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager
            // The camera also lists photo sizes (e.g. 4080x3060) that cannot be
            // encoded live; offer only what an H.264 encoder supports, at the
            // frame rate it supports. No encoder info: keep the camera's list.
            val encoders = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
                .filter { it.isEncoder && it.supportedTypes.any { t -> t.equals("video/avc", true) } }
                .mapNotNull { it.getCapabilitiesForType("video/avc").videoCapabilities }
            val out = HashMap<String, MutableList<Map<String, Int>>>()
            for (id in mgr.cameraIdList) {
                try {
                    val ch = mgr.getCameraCharacteristics(id)
                    val facing = when (ch.get(CameraCharacteristics.LENS_FACING)) {
                        CameraCharacteristics.LENS_FACING_FRONT -> "front"
                        CameraCharacteristics.LENS_FACING_BACK -> "back"
                        else -> continue
                    }
                    val map = ch.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
                        ?: continue
                    val list = out.getOrPut(facing) { mutableListOf() }
                    for (size in map.getOutputSizes(SurfaceTexture::class.java) ?: emptyArray()) {
                        val minDuration =
                            map.getOutputMinFrameDuration(SurfaceTexture::class.java, size)
                        val cameraFps =
                            if (minDuration > 0) (1_000_000_000L / minDuration).toInt() else 30
                        val fps = if (encoders.isEmpty()) cameraFps
                        else minOf(cameraFps, maxEncoderFps(encoders, size.width, size.height))
                        if (fps <= 0) continue
                        list.add(
                            mapOf("width" to size.width, "height" to size.height, "maxFps" to fps)
                        )
                    }
                } catch (e: Exception) {
                    // Skip a broken camera id; keep the rest.
                    continue
                }
            }
            result.success(out)
        } catch (e: Exception) {
            result.error("camera_error", e.message, null)
        }
    }

    /** Highest frame rate any encoder supports at this size; 0 if none supports it. */
    private fun maxEncoderFps(
        encoders: List<MediaCodecInfo.VideoCapabilities>, w: Int, h: Int
    ): Int = encoders.maxOfOrNull { vc ->
        runCatching {
            if (vc.isSizeSupported(w, h)) vc.getSupportedFrameRatesFor(w, h).upper.toInt() else 0
        }.getOrDefault(0)
    } ?: 0
}
