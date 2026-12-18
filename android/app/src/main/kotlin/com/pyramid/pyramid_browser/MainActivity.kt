package com.pyramid.pyramid_browser

import android.content.Intent
import android.content.pm.PackageManager
import androidx.core.app.ActivityCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

/** FlutterFragmentActivity est exigé par local_auth (BiometricPrompt). */
class MainActivity : FlutterFragmentActivity() {
    var engine: PyramidEngine? = null
        private set

    private var permissionCallback: ((Boolean) -> Unit)? = null
    private var fileCallback: ((Int, Intent?) -> Unit)? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val e = PyramidEngine(this, flutterEngine.dartExecutor.binaryMessenger)
        engine = e
        val registry = flutterEngine.platformViewsController.registry
        registry.registerViewFactory("pyramid/engine_view", TabViewFactory(e))
        registry.registerViewFactory("pyramid/popup_view", PopupViewFactory(e))
    }

    fun requestPermissions(perms: Array<String>, cb: (Boolean) -> Unit) {
        permissionCallback = cb
        ActivityCompat.requestPermissions(this, perms, REQ_PERMS)
    }

    fun startForResult(intent: Intent, cb: (Int, Intent?) -> Unit) {
        fileCallback = cb
        @Suppress("DEPRECATION")
        startActivityForResult(intent, REQ_FILE)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_PERMS) {
            val ok = grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            permissionCallback?.invoke(ok)
            permissionCallback = null
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_FILE) {
            fileCallback?.invoke(resultCode, data)
            fileCallback = null
        } else {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
    }

    override fun onDestroy() {
        engine?.shutdown()
        super.onDestroy()
    }

    companion object {
        private const val REQ_PERMS = 7001
        private const val REQ_FILE = 7002
    }
}
