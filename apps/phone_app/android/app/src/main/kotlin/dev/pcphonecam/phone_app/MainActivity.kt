package dev.pcphonecam.phone_app

import android.os.Build
import android.provider.Settings
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import com.cloudwebrtc.webrtc.video.LocalVideoTrack
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.webrtc.VideoFrame

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.pcphonecam/camera")
            .setMethodCallHandler(CameraCapabilitiesPlugin(this))
        // The name the user gave the phone (Settings > About phone), else the model.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.pcphonecam/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getDeviceName" -> result.success(
                        Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME)
                            ?: Build.MODEL
                    )
                    "sendUnrotated" -> {
                        val id = call.argument<String>("trackId")
                        // Not FlutterWebRTCPlugin.sharedSingleton: that is the instance
                        // created last, and the foreground service starts an engine of
                        // its own with its own plugins, which do not know this track.
                        val webrtc = flutterEngine.plugins
                            .get(FlutterWebRTCPlugin::class.java) as? FlutterWebRTCPlugin
                        val track = id?.let { webrtc?.getLocalTrack(it) } as? LocalVideoTrack
                        if (track == null) {
                            result.error("no_track", "video track $id not found", null)
                        } else {
                            // Same pixels, rotation tag 0: independent of the screen's
                            // rotation, even while the app is in the background.
                            track.addProcessor { f -> VideoFrame(f.buffer, 0, f.timestampNs) }
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
