package dev.tvremote.tv_remote

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Lets the app share itself: where its installed APK is, and whether
        // the install is a single APK (split installs can't be shared as one
        // file).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.tvremote/app")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "apkInfo" -> {
                        val info = applicationInfo
                        result.success(
                            mapOf(
                                "path" to info.sourceDir,
                                "split" to !info.splitSourceDirs.isNullOrEmpty(),
                            )
                        )
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
