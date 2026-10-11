package dev.pcphonecam.phone_app

import android.content.Context
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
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
                        val fps =
                            if (minDuration > 0) (1_000_000_000L / minDuration).toInt() else 30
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
}
