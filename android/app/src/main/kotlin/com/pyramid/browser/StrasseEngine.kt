package com.pyramid.browser

import android.app.AlertDialog
import android.content.ActivityNotFoundException
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.text.InputType
import android.widget.EditText
import android.widget.LinearLayout
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import org.mozilla.geckoview.AllowOrDeny
import org.mozilla.geckoview.ContentBlocking
import org.mozilla.geckoview.GeckoPreferenceController
import org.mozilla.geckoview.ExperimentalGeckoViewApi
import org.mozilla.geckoview.GeckoResult
import org.mozilla.geckoview.GeckoRuntime
import org.mozilla.geckoview.GeckoRuntimeSettings
import org.mozilla.geckoview.GeckoSession
import org.mozilla.geckoview.GeckoSessionSettings
import org.mozilla.geckoview.GeckoView
import org.mozilla.geckoview.StorageController
import org.mozilla.geckoview.WebExtension
import org.mozilla.geckoview.WebExtensionController
import org.mozilla.geckoview.WebRequestError
import org.mozilla.geckoview.WebResponse
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.URI
import java.net.InetAddress
import android.app.PictureInPictureParams
import android.app.PendingIntent
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.util.Rational
import androidx.core.app.NotificationCompat
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import org.mozilla.geckoview.WebNotification
import org.mozilla.geckoview.WebNotificationDelegate

class TabHolder(val id: String, val session: GeckoSession, val secret: Boolean) {
    var url: String = ""
    var desktop: Boolean = false
    var zoom: Double = 1.0
    var view: GeckoView? = null
}

private fun <T> GeckoResult<T>.done(ok: (T?) -> Unit, err: (Throwable) -> Unit = {}) {
    this.then(
        GeckoResult.OnValueListener<T, Void> { v -> ok(v); null },
        GeckoResult.OnExceptionListener<Void> { e -> err(e); null }
    )
}

class StrasseEngine(private val activity: MainActivity, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val main = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null
    private var runtime: GeckoRuntime? = null
    private val tabs = LinkedHashMap<String, TabHolder>()
    private var selectedId: String? = null
    private var shieldRules: String = "{\"domains\":[],\"patterns\":[],\"cosmetic\":[],\"version\":0}"
    private var shieldVersion: Long = 0
    private var darkScript: String = ""
    private var textScale: Double = 1.0
    private var configuredIsolation: Boolean = false
    private val actions = HashMap<String, WebExtension.Action>()
    private val pendingPopup = HashMap<String, MethodChannel.Result>()
    val popupSessions = HashMap<String, GeckoSession>()
    private val ports = HashMap<String, WebExtension.Port>()
    private val pendingEval = HashMap<Int, MethodChannel.Result>()
    private var evalCounter = 0
    private var toolsExt: WebExtension? = null
    private val sitePermissions = HashMap<String, String>()
    private var notifId = 100

    init {
        MethodChannel(messenger, "strasse/engine").setMethodCallHandler(this)
        EventChannel(messenger, "strasse/engine/events").setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) { sink = events }
    override fun onCancel(arguments: Any?) { sink = null }

    private fun emit(m: Map<String, Any?>) { main.post { sink?.success(m) } }
    private fun notice(msg: String) = emit(mapOf("type" to "notice", "message" to msg))
    private fun tabPatch(id: String, patch: Map<String, Any?>) = emit(mapOf("type" to "tab", "tabId" to id, "patch" to patch))

    fun shutdown() {
        tabs.values.toList().forEach { tab ->
            tab.view?.releaseSession()
            tab.session.stop()
            tab.session.close()
            tab.view = null
        }
        tabs.clear()
        popupSessions.values.toList().forEach { it.close() }
        popupSessions.clear()
        runtime?.shutdown()
        runtime = null
        selectedId = null
        actions.clear()
        pendingPopup.clear()
        ports.clear()
        pendingEval.clear()
        toolsExt = null
        sitePermissions.clear()
    }

    // ------------------------------------------------------------------------------ appels Dart
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "androidApiLevel" -> result.success(Build.VERSION.SDK_INT)
                "shutdown" -> { shutdown(); result.success(null) }
                "init" -> { initRuntime(call.arguments as Map<*, *>); result.success(null) }
                "applyConfig" -> { applyConfig(call.arguments as Map<*, *>); result.success(null) }
                "createTab" -> {
                    createTab(call.argument("id")!!, call.argument<String>("url") ?: "", call.argument<Boolean>("secret") ?: false, call.argument<Boolean>("desktop") ?: false, call.argument<String>("container") ?: "")
                    result.success(null)
                }
                "closeTab" -> { closeTab(call.argument("id")!!); result.success(null) }
                "selectTab" -> {
                    val t = tabs[call.argument<String>("id")!!]
                    if (t != null) { selectedId = t.id; applyZoom(t) }
                    result.success(null)
                }
                "load" -> {
                    val t = tabs[call.argument<String>("id")!!]
                    t?.session?.loadUri(call.argument<String>("url")!!)
                    result.success(null)
                }
                "back" -> { tabs[call.argument<String>("id")!!]?.session?.goBack(); result.success(null) }
                "forward" -> { tabs[call.argument<String>("id")!!]?.session?.goForward(); result.success(null) }
                "reload" -> { tabs[call.argument<String>("id")!!]?.session?.reload(); result.success(null) }
                "stop" -> { tabs[call.argument<String>("id")!!]?.session?.stop(); result.success(null) }
                "setZoom" -> {
                    val t = tabs[call.argument<String>("id")!!]
                    if (t != null) { t.zoom = call.argument<Double>("zoom") ?: 1.0; applyZoom(t) }
                    result.success(null)
                }
                "setDesktop" -> {
                    val t = tabs[call.argument<String>("id")!!]
                    if (t != null) {
                        val on = call.argument<Boolean>("enabled") ?: false
                        t.desktop = on
                        t.session.settings.userAgentMode = if (on) GeckoSessionSettings.USER_AGENT_MODE_DESKTOP else GeckoSessionSettings.USER_AGENT_MODE_MOBILE
                        t.session.settings.viewportMode = if (on) GeckoSessionSettings.VIEWPORT_MODE_DESKTOP else GeckoSessionSettings.VIEWPORT_MODE_MOBILE
                        t.session.reload()
                    }
                    result.success(null)
                }
                "setDark" -> {
                    val t = tabs[call.argument<String>("id")!!]
                    if (t != null) runScript(t, darkJs(call.argument<Boolean>("enabled") ?: false))
                    result.success(null)
                }
                "find" -> find(call.argument("id")!!, call.argument("text")!!, call.argument<Boolean>("forward") ?: true, result)
                "clearFind" -> { tabs[call.argument<String>("id")!!]?.session?.finder?.clear(); result.success(null) }
                "thumbnail" -> thumbnail(call.argument("id")!!, result)
                "clearData" -> clearData(call.argument<Boolean>("secretOnly") ?: false, result)
                "evaluate" -> evaluate(call.argument("id")!!, call.argument("js")!!, result)
                "pdf" -> exportPdf(call.argument("id")!!, result)
                "devtools" -> {
                    if (((activity.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0)) {
                        runtime?.settings?.setRemoteDebuggingEnabled(true)
                        notice("Débogage distant activé pour cette build de développement.")
                        result.success(null)
                    } else {
                        result.error("disabled", "Le débogage distant est désactivé dans les builds sécurisées.", null)
                    }
                }
                "perm.set" -> {
                    val key = call.argument<String>("host") + "|" + call.argument<String>("type")
                    val v = call.argument<String>("value") ?: "ask"
                    if (v == "ask") sitePermissions.remove(key) else sitePermissions[key] = v
                    result.success(null)
                }
                "pip" -> {
                    if (Build.VERSION.SDK_INT >= 26) {
                        activity.enterPictureInPictureMode(PictureInPictureParams.Builder().setAspectRatio(Rational(16, 9)).build())
                    }
                    result.success(null)
                }
                "pinShortcut" -> result.success(pinShortcut(call.argument("title") ?: "Web", call.argument("url") ?: ""))
                "ext.list" -> extList(result)
                "ext.installUrl" -> extInstall(call.argument("url")!!, WebExtensionController.INSTALLATION_METHOD_MANAGER, result)
                "ext.installFile" -> {
                    val src = File(call.argument<String>("path")!!)
                    val dst = File(activity.cacheDir, "install_${System.currentTimeMillis()}.xpi")
                    src.copyTo(dst, overwrite = true)
                    extInstall(
                        Uri.fromFile(dst).toString(),
                        WebExtensionController.INSTALLATION_METHOD_FROM_FILE,
                        result
                    ) { dst.delete() }
                }
                "ext.setEnabled" -> extSetEnabled(call.argument("id")!!, call.argument<Boolean>("enabled") ?: true, result)
                "ext.uninstall" -> extUninstall(call.argument("id")!!, result)
                "ext.openPopup" -> extOpenPopup(call.argument("id")!!, result)
                else -> result.notImplemented()
            }
        } catch (e: Throwable) {
            result.error("engine", e.message ?: e.javaClass.simpleName, null)
        }
    }

    // ------------------------------------------------------------------------------ runtime
    private fun initRuntime(cfg: Map<*, *>) {
        runtime?.let {
            applyConfig(cfg)
            return
        }
        val cb = ContentBlocking.Settings.Builder()
            .antiTracking(ContentBlocking.AntiTracking.STRICT)
            .enhancedTrackingProtectionLevel(ContentBlocking.EtpLevel.STRICT)
            .cookieBehavior(ContentBlocking.CookieBehavior.ACCEPT_FIRST_PARTY_AND_ISOLATE_OTHERS)
            .cookieBehaviorPrivateMode(ContentBlocking.CookieBehavior.ACCEPT_FIRST_PARTY_AND_ISOLATE_OTHERS)
            .strictSocialTrackingProtection(true)
            .build()
        val rs = GeckoRuntimeSettings.Builder()
            .contentBlocking(cb)
            .javaScriptEnabled(true)
            .remoteDebuggingEnabled(false)
            .crashPullNeverShowAgain(true)
            .consoleOutput(false)
            .aboutConfigEnabled(false)
            .build()
        val rt = GeckoRuntime.create(activity.applicationContext, rs)
        runtime = rt
        rt.webNotificationDelegate = object : WebNotificationDelegate {
            override fun onShowNotification(notification: WebNotification) = showWebNotification(notification)
            override fun onCloseNotification(notification: WebNotification) {}
        }
        rt.webExtensionController.promptDelegate = object : WebExtensionController.PromptDelegate {
            override fun onInstallPromptRequest(
                extension: WebExtension,
                permissions: Array<String>,
                origins: Array<String>,
                dataCollectionPermissions: Array<String>
            ): GeckoResult<WebExtension.PermissionPromptResponse> =
                extensionPermissionPrompt(
                    extension.id,
                    permissions,
                    origins,
                    dataCollectionPermissions
                ).then(
                    GeckoResult.OnValueListener<Boolean, WebExtension.PermissionPromptResponse> { allowed ->
                        GeckoResult.fromValue<WebExtension.PermissionPromptResponse>(
                            WebExtension.PermissionPromptResponse(allowed, allowed, allowed)
                        )
                    }
                )

            override fun onOptionalPrompt(
                extension: WebExtension,
                permissions: Array<String>,
                origins: Array<String>,
                dataCollectionPermissions: Array<String>
            ): GeckoResult<AllowOrDeny> =
                extensionOptionalPermissionPrompt(
                    extension.id,
                    permissions,
                    origins,
                    dataCollectionPermissions
                )

            override fun onUpdatePrompt(
                extension: WebExtension,
                newPermissions: Array<String>,
                newOrigins: Array<String>,
                newDataCollectionPermissions: Array<String>
            ): GeckoResult<AllowOrDeny> =
                extensionOptionalPermissionPrompt(
                    extension.id,
                    newPermissions,
                    newOrigins,
                    newDataCollectionPermissions
                )
        }
        applyConfig(cfg)
        rt.webExtensionController.installBuiltIn("resource://android/assets/extensions/pyramid-shield/").done({ ext ->
            ext?.let { installed ->
                enforceStandardOnly(installed, allowInPrivate = true) { safe ->
                    safe.setMessageDelegate(shieldDelegate, "pyramidShield")
                    toolsExt = safe
                    tabs.values.forEach { t -> bindTools(t) }
                }
            }
        }, { e -> notice("Pyramid Shield non chargé : ${e.message}") })
        rt.webExtensionController.list().done({ list ->
            list?.filterNot { it.isBuiltIn }?.forEach { enforceStandardOnly(it) }
        })
    }

    @OptIn(ExperimentalGeckoViewApi::class)
    private fun applyConfig(cfg: Map<*, *>) {
        val rt = runtime ?: return
        val https = cfg["httpsOnly"] as? Boolean ?: true
        val doh = cfg["dohUri"] as? String ?: ""
        val rfp = cfg["resistFingerprinting"] as? Boolean ?: true
        textScale = (cfg["textScale"] as? Double) ?: 1.0
        darkScript = cfg["darkScript"] as? String ?: ""
        shieldRules = cfg["shieldRules"] as? String ?: shieldRules
        shieldVersion = try { JSONObject(shieldRules).optLong("version", 0) } catch (e: Exception) { 0 }
        rt.settings.setAllowInsecureConnections(if (https) GeckoRuntimeSettings.HTTPS_ONLY else GeckoRuntimeSettings.ALLOW_ALL)
        rt.settings.setAutomaticFontSizeAdjustment(false)
        rt.settings.setFontSizeFactor(textScale.toFloat())
        rt.settings.setTrustedRecursiveResolverMode(if (doh.isEmpty()) GeckoRuntimeSettings.TRR_MODE_OFF else GeckoRuntimeSettings.TRR_MODE_FIRST)
        if (doh.isNotEmpty()) rt.settings.setTrustedRecursiveResolverUri(doh)
        val cp = (cfg["cookiePolicy"] as? Int) ?: 0
        rt.settings.contentBlocking.setCookieBehavior(
            when (cp) {
                1 -> ContentBlocking.CookieBehavior.ACCEPT_FIRST_PARTY
                2 -> ContentBlocking.CookieBehavior.ACCEPT_NONE
                else -> ContentBlocking.CookieBehavior.ACCEPT_FIRST_PARTY_AND_ISOLATE_OTHERS
            }
        )
        rt.settings.setRemoteDebuggingEnabled(((activity.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0) && (cfg["remoteDebugging"] as? Boolean ?: false))
        GeckoPreferenceController.setGeckoPref("privacy.resistFingerprinting", rfp, GeckoPreferenceController.PREF_BRANCH_USER)
        configuredIsolation = cfg["isolationMode"] as? Boolean ?: false
        updateIsolationPreferences()
        GeckoPreferenceController.setGeckoPref("toolkit.telemetry.enabled", false, GeckoPreferenceController.PREF_BRANCH_USER)
        GeckoPreferenceController.setGeckoPref("toolkit.telemetry.unified", false, GeckoPreferenceController.PREF_BRANCH_USER)
        GeckoPreferenceController.setGeckoPref("toolkit.telemetry.archive.enabled", false, GeckoPreferenceController.PREF_BRANCH_USER)
        GeckoPreferenceController.setGeckoPref("datareporting.healthreport.uploadEnabled", false, GeckoPreferenceController.PREF_BRANCH_USER)
        GeckoPreferenceController.setGeckoPref("datareporting.policy.dataSubmissionEnabled", false, GeckoPreferenceController.PREF_BRANCH_USER)
        GeckoPreferenceController.setGeckoPref("app.shield.optoutstudies.enabled", false, GeckoPreferenceController.PREF_BRANCH_USER)
        GeckoPreferenceController.setGeckoPref("app.normandy.enabled", false, GeckoPreferenceController.PREF_BRANCH_USER)
        GeckoPreferenceController.setGeckoPref("toolkit.crashreporter.enabled", false, GeckoPreferenceController.PREF_BRANCH_USER)
        GeckoPreferenceController.setGeckoPref("browser.crashReports.unsubmittedCheck.autoSubmit2", false, GeckoPreferenceController.PREF_BRANCH_USER)
    }

    @OptIn(ExperimentalGeckoViewApi::class)
    private fun updateIsolationPreferences() {
        val isolated = configuredIsolation || tabs.values.any { it.secret }
        GeckoPreferenceController.setGeckoPref("javascript.options.baselinejit", !isolated, GeckoPreferenceController.PREF_BRANCH_USER)
        GeckoPreferenceController.setGeckoPref("javascript.options.ion", !isolated, GeckoPreferenceController.PREF_BRANCH_USER)
        GeckoPreferenceController.setGeckoPref("webgl.disabled", isolated, GeckoPreferenceController.PREF_BRANCH_USER)
        GeckoPreferenceController.setGeckoPref("media.peerconnection.enabled", !isolated, GeckoPreferenceController.PREF_BRANCH_USER)
        GeckoPreferenceController.setGeckoPref("device.sensors.enabled", !isolated, GeckoPreferenceController.PREF_BRANCH_USER)
        GeckoPreferenceController.setGeckoPref("privacy.firstparty.isolate", true, GeckoPreferenceController.PREF_BRANCH_USER)
        GeckoPreferenceController.setGeckoPref("privacy.partition.network_state", true, GeckoPreferenceController.PREF_BRANCH_USER)
        GeckoPreferenceController.setGeckoPref("browser.display.use_document_fonts", !isolated, GeckoPreferenceController.PREF_BRANCH_USER)
        GeckoPreferenceController.setGeckoPref("dom.gamepad.enabled", !isolated, GeckoPreferenceController.PREF_BRANCH_USER)
    }

    private fun applyZoom(t: TabHolder) {
        runtime?.settings?.setFontSizeFactor((textScale * t.zoom).toFloat())
    }

    // ------------------------------------------------------------------------------ onglets
    private fun createTab(id: String, url: String, secret: Boolean, desktop: Boolean, container: String) {
        val rt = runtime ?: throw IllegalStateException("Runtime Gecko non initialisé")
        val sb = GeckoSessionSettings.Builder()
            .usePrivateMode(secret)
            .userAgentMode(if (desktop) GeckoSessionSettings.USER_AGENT_MODE_DESKTOP else GeckoSessionSettings.USER_AGENT_MODE_MOBILE)
            .viewportMode(if (desktop) GeckoSessionSettings.VIEWPORT_MODE_DESKTOP else GeckoSessionSettings.VIEWPORT_MODE_MOBILE)
        if (container.isNotEmpty()) sb.contextId(container)
        val session = GeckoSession(sb.build())
        val holder = TabHolder(id, session, secret)
        holder.desktop = desktop
        installDelegates(holder)
        session.open(rt)
        bindTools(holder)
        tabs[id] = holder
        updateIsolationPreferences()
        if (url.isNotEmpty()) session.loadUri(url)
    }

    private fun closeTab(id: String) {
        val t = tabs.remove(id) ?: return
        try {
            t.session.stop()
        } finally {
            t.view?.releaseSession()
            t.view = null
            ports.remove(id)
            t.session.close()
        }
        if (selectedId == id) selectedId = null
        if (t.secret) updateIsolationPreferences()
    }

    fun attachView(id: String, view: GeckoView) {
        val t = tabs[id] ?: return
        t.view?.releaseSession()
        view.setSession(t.session)
        t.view = view
        t.session.setActive(true)
    }

    fun detachView(id: String, view: GeckoView) {
        val t = tabs[id] ?: return
        if (t.view === view) {
            view.releaseSession()
            t.view = null
        } else {
            view.releaseSession()
        }
    }

    private fun darkJs(on: Boolean): String {
        val body = darkScript.trim().removeSuffix(";")
        val fn = body.replace(Regex("\\((true|false)\\)$"), "(${if (on) "true" else "false"})")
        return fn
    }

    private fun runScript(t: TabHolder, js: String) {
        if (js.isEmpty()) return
        val port = ports[t.id] ?: return
        port.postMessage(JSONObject().put("id", -1).put("code", js))
    }

    private fun bindTools(t: TabHolder) {
        val ext = toolsExt ?: return
        t.session.webExtensionController.setMessageDelegate(ext, object : WebExtension.MessageDelegate {
            override fun onConnect(port: WebExtension.Port) {
                ports[t.id] = port
                port.setDelegate(object : WebExtension.PortDelegate {
                    override fun onPortMessage(message: Any, port: WebExtension.Port) {
                        val j = message as? JSONObject ?: return
                        val r = pendingEval.remove(j.optInt("id", -1)) ?: return
                        r.success(if (j.isNull("result")) null else j.optString("result"))
                    }

                    override fun onDisconnect(port: WebExtension.Port) {
                        if (ports[t.id] === port) ports.remove(t.id)
                    }
                })
            }
        }, "pyramidTools")
    }

    private fun evaluate(id: String, js: String, result: MethodChannel.Result, tries: Int = 0) {
        val port = ports[id]
        if (port == null) {
            if (tries < 15 && tabs.containsKey(id)) main.postDelayed({ evaluate(id, js, result, tries + 1) }, 120) else result.success(null)
            return
        }
        val n = ++evalCounter
        pendingEval[n] = result
        port.postMessage(JSONObject().put("id", n).put("code", js))
        main.postDelayed({ pendingEval.remove(n)?.success(null) }, 12000)
    }

    private fun exportPdf(id: String, result: MethodChannel.Result) {
        val t = tabs[id]
        if (t == null) { result.success(null); return }
        t.session.saveAsPdf().done({ stream ->
            if (stream == null) { result.success(null); return@done }
            Thread {
                val bytes = try { stream.readBytes() } catch (e: Exception) { null }
                main.post { result.success(bytes) }
            }.start()
        }, { result.success(null) })
    }

    private fun letterBitmap(title: String): Bitmap {
        val bmp = Bitmap.createBitmap(192, 192, Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        val p = Paint(Paint.ANTI_ALIAS_FLAG)
        p.color = Color.parseColor("#6B3FE0")
        c.drawCircle(96f, 96f, 96f, p)
        p.color = Color.WHITE
        p.textSize = 104f
        p.textAlign = Paint.Align.CENTER
        c.drawText((title.firstOrNull() ?: 'W').uppercaseChar().toString(), 96f, 132f, p)
        return bmp
    }

    private fun pinShortcut(title: String, url: String): Boolean {
        if (url.isEmpty() || !ShortcutManagerCompat.isRequestPinShortcutSupported(activity)) return false
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse("pyramid://app?url=" + Uri.encode(url))).setClass(activity, MainActivity::class.java)
        val info = ShortcutInfoCompat.Builder(activity, "app-" + url.hashCode())
            .setShortLabel(title)
            .setIcon(IconCompat.createWithBitmap(letterBitmap(title)))
            .setIntent(intent)
            .build()
        return ShortcutManagerCompat.requestPinShortcut(activity, info, null)
    }

    private fun showWebNotification(n: WebNotification) {
        try {
            val nm = activity.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (Build.VERSION.SDK_INT >= 26) nm.createNotificationChannel(NotificationChannel("web", "Notifications des sites", NotificationManager.IMPORTANCE_DEFAULT))
            val open = PendingIntent.getActivity(activity, 0, Intent(activity, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), PendingIntent.FLAG_IMMUTABLE)
            val notif = NotificationCompat.Builder(activity, "web")
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .setContentTitle(n.title ?: "")
                .setContentText(n.text ?: "")
                .setContentIntent(open)
                .setAutoCancel(true)
                .build()
            nm.notify(notifId++, notif)
        } catch (e: SecurityException) {
            notice("Autorisez les notifications de StrasseBrowser dans les réglages Android.")
        }
    }

    private fun setImmersive(on: Boolean) {
        val w = activity.window
        WindowCompat.setDecorFitsSystemWindows(w, !on)
        val c = WindowInsetsControllerCompat(w, w.decorView)
        if (on) {
            c.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            c.hide(WindowInsetsCompat.Type.systemBars())
        } else {
            c.show(WindowInsetsCompat.Type.systemBars())
        }
    }

    private fun storedPerm(host: String, type: String): String? = sitePermissions["$host|$type"]

    private fun find(id: String, text: String, forward: Boolean, result: MethodChannel.Result) {
        val t = tabs[id]
        if (t == null) { result.success(listOf(0, 0)); return }
        val finder = t.session.finder
        finder.displayFlags = GeckoSession.FINDER_DISPLAY_HIGHLIGHT_ALL
        val flags = if (forward) 0 else GeckoSession.FINDER_FIND_BACKWARDS
        finder.find(text, flags).done({ r ->
            val cur = r?.current ?: 0
            val tot = r?.total ?: 0
            result.success(listOf(cur, tot))
            emit(mapOf("type" to "find", "tabId" to id, "current" to cur, "total" to tot))
        }, { result.success(listOf(0, 0)) })
    }

    private fun thumbnail(id: String, result: MethodChannel.Result) {
        val view = tabs[id]?.view
        if (view == null) { result.success(null); return }
        view.capturePixels().done({ bmp ->
            if (bmp == null) { result.success(null); return@done }
            val w = 360
            val h = (bmp.height * w.toFloat() / bmp.width).toInt().coerceAtLeast(1)
            val scaled = Bitmap.createScaledBitmap(bmp, w, h, true)
            val out = ByteArrayOutputStream()
            scaled.compress(Bitmap.CompressFormat.JPEG, 72, out)
            result.success(out.toByteArray())
        }, { result.success(null) })
    }

    private fun clearData(secretOnly: Boolean, result: MethodChannel.Result) {
        if (secretOnly) {
            val secretIds = tabs.values.filter { it.secret }.map { it.id }
            try {
                secretIds.forEach { closeTab(it) }
                result.success(null)
            } catch (error: Throwable) {
                result.error("secret_cleanup", error.message ?: "Impossible de fermer toutes les sessions privées.", null)
            }
            return
        }
        val rt = runtime
        if (rt == null) { result.success(null); return }
        rt.storageController.clearData(StorageController.ClearFlags.ALL).done(
            { result.success(null) },
            { error -> result.error("clear_data", error.message ?: "Impossible d'effacer les données du navigateur.", null) }
        )
    }

    // ------------------------------------------------------------------------------ délégués de session
    private fun hostOf(url: String): String = try { URI(url).host ?: "" } catch (e: Exception) { "" }

    private fun isNonPublicIpv4(bytes: ByteArray): Boolean {
        if (bytes.size != 4) return false
        val a = bytes[0].toInt() and 0xff
        val b = bytes[1].toInt() and 0xff
        val c = bytes[2].toInt() and 0xff
        return a == 0 || a == 10 || a == 127 ||
            (a == 100 && b in 64..127) ||
            (a == 169 && b == 254) ||
            (a == 172 && b in 16..31) ||
            (a == 192 && b == 0) ||
            (a == 192 && b == 2) ||
            (a == 192 && b == 88 && c == 99) ||
            (a == 192 && b == 168) ||
            (a == 198 && (b == 18 || b == 19)) ||
            (a == 198 && b == 51 && c == 100) ||
            (a == 203 && b == 0 && c == 113) ||
            a >= 224
    }

    private fun isPrivateNetworkHost(rawHost: String): Boolean {
        val host = rawHost.trim().lowercase()
            .removePrefix("[").removeSuffix("]")
            .substringBefore('%').trimEnd('.')
        if (host.isEmpty()) return true
        if (host == "localhost" || host.endsWith(".localhost") ||
            host.endsWith(".local") || host.endsWith(".lan") ||
            host.endsWith(".internal") || host.endsWith(".localdomain") ||
            host.endsWith(".home") || host.endsWith(".private") ||
            host == "home.arpa" || host.endsWith(".home.arpa") ||
            (!host.contains('.') && !host.contains(':'))) {
            return true
        }

        // Parse IPv4 numerically to avoid DNS resolution or legacy numeric forms.
        if (!host.contains(':')) {
            if (!host.all { it.isDigit() || it == '.' }) {
                return host.startsWith("0x")
            }
            val parts = host.split('.')
            if (parts.size != 4) return true
            val values = IntArray(4)
            for (index in parts.indices) {
                val part = parts[index]
                if (part.isEmpty() || (part.length > 1 && part.startsWith("0")) ||
                    !part.all { it in '0'..'9' }) return true
                val value = part.toIntOrNull() ?: return true
                if (value !in 0..255) return true
                values[index] = value
            }
            return isNonPublicIpv4(ByteArray(4) { values[it].toByte() })
        }

        // A colon makes this an IPv6 literal; hostnames are never resolved here.
        val address = try { InetAddress.getByName(host) } catch (_: Exception) { return true }
        val bytes = address.address
        if (bytes.size != 16) return true

        val mappedV4 = bytes.take(10).all { it == 0.toByte() } &&
            bytes[10] == 0xff.toByte() && bytes[11] == 0xff.toByte()
        val compatibleV4 = bytes.take(12).all { it == 0.toByte() }
        val nat64WellKnown = bytes[0] == 0x00.toByte() &&
            bytes[1] == 0x64.toByte() &&
            bytes[2] == 0xff.toByte() &&
            bytes[3] == 0x9b.toByte() &&
            bytes.sliceArray(4..11).all { it == 0.toByte() }
        if (mappedV4 || compatibleV4 || nat64WellKnown) {
            return isNonPublicIpv4(bytes.copyOfRange(12, 16))
        }

        val uniqueLocal = (bytes[0].toInt() and 0xfe) == 0xfc
        val documentation = bytes[0] == 0x20.toByte() &&
            bytes[1] == 0x01.toByte() &&
            bytes[2] == 0x0d.toByte() &&
            bytes[3] == 0xb8.toByte()
        return address.isAnyLocalAddress ||
            address.isLoopbackAddress ||
            address.isLinkLocalAddress ||
            address.isSiteLocalAddress ||
            address.isMulticastAddress ||
            uniqueLocal ||
            documentation
    }

    private fun installDelegates(t: TabHolder) {
        val id = t.id
        val s = t.session

        s.navigationDelegate = object : GeckoSession.NavigationDelegate {
            override fun onLocationChange(
                session: GeckoSession,
                url: String?,
                perms: MutableList<GeckoSession.PermissionDelegate.ContentPermission>,
                hasUserGesture: Boolean
            ) {
                t.url = url ?: ""
                tabPatch(id, mapOf("url" to (url ?: "")))
            }

            override fun onCanGoBack(session: GeckoSession, canGoBack: Boolean) = tabPatch(id, mapOf("canGoBack" to canGoBack))
            override fun onCanGoForward(session: GeckoSession, canGoForward: Boolean) = tabPatch(id, mapOf("canGoForward" to canGoForward))

            override fun onLoadRequest(session: GeckoSession, request: GeckoSession.NavigationDelegate.LoadRequest): GeckoResult<AllowOrDeny>? {
                val uri = request.uri
                val parsed = Uri.parse(uri)
                val scheme = parsed.scheme?.lowercase() ?: return GeckoResult.fromValue(AllowOrDeny.DENY)
                if ((scheme == "http" || scheme == "https") &&
                    isPrivateNetworkHost(parsed.host ?: "")) {
                    return GeckoResult.fromValue(AllowOrDeny.DENY)
                }

                // Only well-known external protocols may leave the browser.
                // Arbitrary intent:// URIs can carry component, package and selector data.
                val external = setOf("market", "mailto", "tel", "sms", "geo")
                if (scheme in external) {
                    if (!request.hasUserGesture) {
                        return GeckoResult.fromValue(AllowOrDeny.DENY)
                    }
                    try {
                        activity.startActivity(Intent(Intent.ACTION_VIEW, parsed).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    } catch (e: ActivityNotFoundException) {
                        notice("Aucune application pour ouvrir ce lien")
                    } catch (e: Exception) {
                        notice("Lien non pris en charge")
                    }
                    return GeckoResult.fromValue(AllowOrDeny.DENY)
                }

                // Remote pages remain supported. Local file/content URLs, script
                // URLs and privileged engine schemes are not web origins.
                val allowed = when (scheme) {
                    "http", "https" -> !parsed.host.isNullOrBlank()
                    "blob" -> true
                    "about" -> uri.equals("about:blank", ignoreCase = true)
                    else -> false
                }
                return GeckoResult.fromValue(if (allowed) AllowOrDeny.ALLOW else AllowOrDeny.DENY)
            }

            override fun onNewSession(session: GeckoSession, uri: String): GeckoResult<GeckoSession>? {
                if (storedPerm(hostOf(t.url), "popups") == "deny") return GeckoResult.fromValue(null)
                emit(mapOf("type" to "newTab", "tabId" to id, "url" to uri))
                return GeckoResult.fromValue(null)
            }

            override fun onLoadError(session: GeckoSession, uri: String?, error: WebRequestError): GeckoResult<String>? {
                val safe = (uri ?: "").replace("<", "&lt;")
                val html = "<html><head><meta name='viewport' content='width=device-width,initial-scale=1'>" +
                    "<style>body{font-family:sans-serif;padding:32px;color:#222}h2{color:#6B3FE0}code{word-break:break-all}</style></head><body>" +
                    "<h2>Connexion impossible</h2><p>La page n'a pas pu être chargée de façon sécurisée.</p>" +
                    "<p><code>$safe</code></p><p>Code d'erreur : ${error.code}</p>" +
                    "<p>Si le mode « HTTPS uniquement » est actif, ce site ne propose peut-être pas de connexion chiffrée.</p></body></html>"
                return GeckoResult.fromValue("data:text/html;charset=utf-8," + Uri.encode(html))
            }
        }

        s.progressDelegate = object : GeckoSession.ProgressDelegate {
            override fun onPageStart(session: GeckoSession, url: String) = tabPatch(id, mapOf("isLoading" to true, "progress" to 0.05))
            override fun onProgressChange(session: GeckoSession, progress: Int) = tabPatch(id, mapOf("progress" to progress / 100.0, "isLoading" to (progress < 100)))
            override fun onPageStop(session: GeckoSession, success: Boolean) = tabPatch(id, mapOf("isLoading" to false, "progress" to 1.0))
            override fun onSecurityChange(session: GeckoSession, securityInfo: GeckoSession.ProgressDelegate.SecurityInformation) =
                tabPatch(id, mapOf("isSecure" to securityInfo.isSecure))
        }

        s.contentDelegate = object : GeckoSession.ContentDelegate {
            override fun onTitleChange(session: GeckoSession, title: String?) = tabPatch(id, mapOf("title" to (title ?: "")))

            override fun onExternalResponse(session: GeckoSession, response: WebResponse) {
                val headers = response.headers
                var name: String? = null
                headers["content-disposition"]?.let { cd ->
                    Regex("filename\\*?=(?:UTF-8'')?\"?([^\";]+)\"?", RegexOption.IGNORE_CASE).find(cd)?.let { name = Uri.decode(it.groupValues[1]) }
                }
                emit(
                    mapOf(
                        "type" to "download", "tabId" to id, "url" to response.uri, "fileName" to name,
                        "mime" to headers["content-type"], "length" to (headers["content-length"]?.toLongOrNull() ?: -1L)
                    )
                )
                try { response.body?.close() } catch (e: Exception) { /* ignoré */ }
            }

            override fun onContextMenu(session: GeckoSession, screenX: Int, screenY: Int, element: GeckoSession.ContentDelegate.ContextElement) {
                if (element.linkUri != null || element.srcUri != null) {
                    emit(mapOf("type" to "contextMenu", "tabId" to id, "link" to element.linkUri, "image" to (if (element.type == GeckoSession.ContentDelegate.ContextElement.TYPE_IMAGE) element.srcUri else null)))
                }
            }

            override fun onFullScreen(session: GeckoSession, fullScreen: Boolean) {
                main.post { setImmersive(fullScreen) }
                emit(mapOf("type" to "fullscreen", "tabId" to id, "value" to fullScreen))
            }

            override fun onCrash(session: GeckoSession) {
                runtime?.let { session.open(it) }
                if (t.url.isNotEmpty()) session.loadUri(t.url)
            }

            override fun onKill(session: GeckoSession) {
                runtime?.let { session.open(it) }
                if (t.url.isNotEmpty()) session.loadUri(t.url)
            }
        }

        s.contentBlockingDelegate = object : ContentBlocking.Delegate {
            override fun onContentBlocked(session: GeckoSession, event: ContentBlocking.BlockEvent) {
                emit(mapOf("type" to "blocked", "tabId" to id, "count" to 1))
            }
        }

        s.promptDelegate = object : GeckoSession.PromptDelegate {
            override fun onAlertPrompt(session: GeckoSession, prompt: GeckoSession.PromptDelegate.AlertPrompt): GeckoResult<GeckoSession.PromptDelegate.PromptResponse>? {
                val res = GeckoResult<GeckoSession.PromptDelegate.PromptResponse>()
                AlertDialog.Builder(activity).setTitle(prompt.title ?: "").setMessage(prompt.message)
                    .setPositiveButton(android.R.string.ok) { _, _ -> res.complete(prompt.dismiss()) }
                    .setOnCancelListener { res.complete(prompt.dismiss()) }.show()
                return res
            }

            override fun onButtonPrompt(session: GeckoSession, prompt: GeckoSession.PromptDelegate.ButtonPrompt): GeckoResult<GeckoSession.PromptDelegate.PromptResponse>? {
                val res = GeckoResult<GeckoSession.PromptDelegate.PromptResponse>()
                AlertDialog.Builder(activity).setTitle(prompt.title ?: "").setMessage(prompt.message)
                    .setPositiveButton(android.R.string.ok) { _, _ -> res.complete(prompt.confirm(GeckoSession.PromptDelegate.ButtonPrompt.Type.POSITIVE)) }
                    .setNegativeButton(android.R.string.cancel) { _, _ -> res.complete(prompt.confirm(GeckoSession.PromptDelegate.ButtonPrompt.Type.NEGATIVE)) }
                    .setOnCancelListener { res.complete(prompt.dismiss()) }.show()
                return res
            }

            override fun onTextPrompt(session: GeckoSession, prompt: GeckoSession.PromptDelegate.TextPrompt): GeckoResult<GeckoSession.PromptDelegate.PromptResponse>? {
                val res = GeckoResult<GeckoSession.PromptDelegate.PromptResponse>()
                val input = EditText(activity)
                input.setText(prompt.defaultValue ?: "")
                AlertDialog.Builder(activity).setTitle(prompt.title ?: "").setMessage(prompt.message).setView(input)
                    .setPositiveButton(android.R.string.ok) { _, _ -> res.complete(prompt.confirm(input.text.toString())) }
                    .setNegativeButton(android.R.string.cancel) { _, _ -> res.complete(prompt.dismiss()) }
                    .setOnCancelListener { res.complete(prompt.dismiss()) }.show()
                return res
            }

            override fun onChoicePrompt(session: GeckoSession, prompt: GeckoSession.PromptDelegate.ChoicePrompt): GeckoResult<GeckoSession.PromptDelegate.PromptResponse>? {
                val res = GeckoResult<GeckoSession.PromptDelegate.PromptResponse>()
                val choices = prompt.choices.filter { !it.separator }
                val labels = choices.map { it.label ?: "" }.toTypedArray()
                AlertDialog.Builder(activity).setTitle(prompt.title ?: "")
                    .setItems(labels) { _, which -> res.complete(prompt.confirm(choices[which].id)) }
                    .setOnCancelListener { res.complete(prompt.dismiss()) }.show()
                return res
            }

            override fun onAuthPrompt(session: GeckoSession, prompt: GeckoSession.PromptDelegate.AuthPrompt): GeckoResult<GeckoSession.PromptDelegate.PromptResponse>? {
                val res = GeckoResult<GeckoSession.PromptDelegate.PromptResponse>()
                val box = LinearLayout(activity)
                box.orientation = LinearLayout.VERTICAL
                val user = EditText(activity); user.hint = "Identifiant"
                val pass = EditText(activity); pass.hint = "Mot de passe"
                pass.inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
                box.addView(user); box.addView(pass)
                AlertDialog.Builder(activity).setTitle(prompt.title ?: "Authentification").setMessage(prompt.message).setView(box)
                    .setPositiveButton(android.R.string.ok) { _, _ -> res.complete(prompt.confirm(user.text.toString(), pass.text.toString())) }
                    .setNegativeButton(android.R.string.cancel) { _, _ -> res.complete(prompt.dismiss()) }
                    .setOnCancelListener { res.complete(prompt.dismiss()) }.show()
                return res
            }

            override fun onFilePrompt(session: GeckoSession, prompt: GeckoSession.PromptDelegate.FilePrompt): GeckoResult<GeckoSession.PromptDelegate.PromptResponse>? {
                val res = GeckoResult<GeckoSession.PromptDelegate.PromptResponse>()
                val intent = Intent(Intent.ACTION_GET_CONTENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
                val multiple = prompt.type == GeckoSession.PromptDelegate.FilePrompt.Type.MULTIPLE
                intent.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, multiple)
                val mimes = prompt.mimeTypes
                if (mimes != null && mimes.isNotEmpty() && mimes.all { it.contains("/") }) intent.putExtra(Intent.EXTRA_MIME_TYPES, mimes)
                activity.startForResult(Intent.createChooser(intent, "Choisir un fichier")) { code, data ->
                    if (code != android.app.Activity.RESULT_OK || data == null) {
                        res.complete(prompt.dismiss())
                    } else {
                        val clip = data.clipData
                        if (multiple && clip != null) {
                            val uris = Array(clip.itemCount) { clip.getItemAt(it).uri }
                            res.complete(prompt.confirm(activity, uris))
                        } else {
                            val uri = data.data
                            res.complete(if (uri != null) prompt.confirm(activity, uri) else prompt.dismiss())
                        }
                    }
                }
                return res
            }
        }

        s.permissionDelegate = object : GeckoSession.PermissionDelegate {
            override fun onAndroidPermissionsRequest(session: GeckoSession, permissions: Array<out String>?, callback: GeckoSession.PermissionDelegate.Callback) {
                if (t.secret) { callback.reject(); return }
                val perms = permissions?.map { it }?.toTypedArray() ?: emptyArray()
                activity.requestPermissions(perms) { ok -> if (ok) callback.grant() else callback.reject() }
            }

            override fun onContentPermissionRequest(session: GeckoSession, perm: GeckoSession.PermissionDelegate.ContentPermission): GeckoResult<Int>? {
                if (t.secret) {
                    return GeckoResult.fromValue(GeckoSession.PermissionDelegate.ContentPermission.VALUE_DENY)
                }
                if (perm.permission == GeckoSession.PermissionDelegate.PERMISSION_AUTOPLAY_AUDIBLE ||
                    perm.permission == GeckoSession.PermissionDelegate.PERMISSION_AUTOPLAY_INAUDIBLE) {
                    return GeckoResult.fromValue(GeckoSession.PermissionDelegate.ContentPermission.VALUE_DENY)
                }
                val ptype = when (perm.permission) {
                    GeckoSession.PermissionDelegate.PERMISSION_GEOLOCATION -> "geolocation"
                    GeckoSession.PermissionDelegate.PERMISSION_DESKTOP_NOTIFICATION -> "notifications"
                    else -> "other"
                }
                when (storedPerm(hostOf(perm.uri), ptype)) {
                    "allow" -> return GeckoResult.fromValue(GeckoSession.PermissionDelegate.ContentPermission.VALUE_ALLOW)
                    "deny" -> return GeckoResult.fromValue(GeckoSession.PermissionDelegate.ContentPermission.VALUE_DENY)
                }
                val res = GeckoResult<Int>()
                val what = when (perm.permission) {
                    GeckoSession.PermissionDelegate.PERMISSION_GEOLOCATION -> "accéder à votre position"
                    GeckoSession.PermissionDelegate.PERMISSION_DESKTOP_NOTIFICATION -> "vous envoyer des notifications"
                    else -> "utiliser une fonction de l'appareil"
                }
                AlertDialog.Builder(activity).setTitle(hostOf(perm.uri)).setMessage("Ce site souhaite $what.")
                    .setPositiveButton("Autoriser") { _, _ -> res.complete(GeckoSession.PermissionDelegate.ContentPermission.VALUE_ALLOW) }
                    .setNegativeButton("Refuser") { _, _ -> res.complete(GeckoSession.PermissionDelegate.ContentPermission.VALUE_DENY) }
                    .setOnCancelListener { res.complete(GeckoSession.PermissionDelegate.ContentPermission.VALUE_DENY) }.show()
                return res
            }

            override fun onMediaPermissionRequest(
                session: GeckoSession,
                uri: String,
                video: Array<out GeckoSession.PermissionDelegate.MediaSource>?,
                audio: Array<out GeckoSession.PermissionDelegate.MediaSource>?,
                callback: GeckoSession.PermissionDelegate.MediaCallback
            ) {
                if (t.secret) { callback.reject(); return }
                val h = hostOf(uri)
                val needVideo = video != null && video.isNotEmpty()
                val needAudio = audio != null && audio.isNotEmpty()
                val vv = if (needVideo) storedPerm(h, "camera") else "allow"
                val aa = if (needAudio) storedPerm(h, "microphone") else "allow"
                if (vv == "deny" || aa == "deny") { callback.reject(); return }
                if (vv == "allow" && aa == "allow") { callback.grant(video?.firstOrNull(), audio?.firstOrNull()); return }
                AlertDialog.Builder(activity).setTitle(hostOf(uri)).setMessage("Ce site souhaite utiliser la caméra ou le microphone.")
                    .setPositiveButton("Autoriser") { _, _ -> callback.grant(video?.firstOrNull(), audio?.firstOrNull()) }
                    .setNegativeButton("Refuser") { _, _ -> callback.reject() }
                    .setOnCancelListener { callback.reject() }.show()
            }
        }
    }

    // ------------------------------------------------------------------------------ Pyramid Shield (EasyList)
    private val shieldDelegate = object : WebExtension.MessageDelegate {
        override fun onMessage(nativeApp: String, message: Any, sender: WebExtension.MessageSender): GeckoResult<Any>? {
            val j = message as? JSONObject ?: return null
            return when (j.optString("t")) {
                "rules" -> GeckoResult.fromValue<Any>(shieldRules)
                "version" -> GeckoResult.fromValue<Any>(shieldVersion)
                "blocked" -> {
                    val items = j.optJSONArray("items")
                    val perTab = HashMap<String, Int>()
                    if (items != null) {
                        for (i in 0 until items.length()) {
                            val origin = hostOf(items.getJSONObject(i).optString("origin"))
                            val tab = tabs.values.firstOrNull { hostOf(it.url) == origin }?.id ?: selectedId ?: continue
                            perTab[tab] = (perTab[tab] ?: 0) + 1
                        }
                    }
                    perTab.forEach { (tab, n) -> emit(mapOf("type" to "blocked", "tabId" to tab, "count" to n)) }
                    GeckoResult.fromValue<Any>(true)
                }
                else -> null
            }
        }
    }

    // ------------------------------------------------------------------------------ extensions WebExtensions (.xpi)
    private fun enforceStandardOnly(
        ext: WebExtension,
        allowInPrivate: Boolean = false,
        onReady: (WebExtension) -> Unit = {}
    ) {
        val controller = runtime?.webExtensionController
        if (controller == null) {
            notice("Extension ${ext.id} refusée : le contrôleur GeckoView n'est pas disponible.")
            return
        }
        controller.setAllowedInPrivateBrowsing(ext, allowInPrivate).done({ secured ->
            val safe = secured ?: ext
            setupExtension(safe)
            onReady(safe)
        }, { error ->
            notice("Extension ${ext.id} désactivée : son accès à StrasseVault n'a pas pu être restreint (${error.message}).")
            controller.disable(ext, WebExtensionController.EnableSource.USER).done({ disabled ->
                if (disabled != null) {
                    setupExtension(disabled)
                    onReady(disabled)
                } else {
                    controller.uninstall(ext).done({
                        notice("Extension ${ext.id} supprimée : GeckoView n'a pas confirmé sa désactivation.")
                    }, { uninstallError ->
                        notice("Extension ${ext.id} bloquée : désactivation et désinstallation impossibles (${uninstallError.message}).")
                    })
                }
            }, { disableError ->
                controller.uninstall(ext).done({
                    notice("Extension ${ext.id} supprimée après échec de désactivation (${disableError.message}).")
                }, { uninstallError ->
                    notice("Extension ${ext.id} bloquée : désactivation et désinstallation impossibles (${uninstallError.message}).")
                })
            })
        })
    }

    private fun setupExtension(ext: WebExtension) {
        ext.setActionDelegate(object : WebExtension.ActionDelegate {
            override fun onBrowserAction(extension: WebExtension, session: GeckoSession?, action: WebExtension.Action) {
                actions[extension.id] = action
                emit(mapOf("type" to "extensions"))
            }

            override fun onOpenPopup(extension: WebExtension, action: WebExtension.Action): GeckoResult<GeckoSession>? = openPopupSession(extension)
            override fun onTogglePopup(extension: WebExtension, action: WebExtension.Action): GeckoResult<GeckoSession>? = openPopupSession(extension)
        })
    }

    private fun openPopupSession(extension: WebExtension): GeckoResult<GeckoSession> {
        val s = GeckoSession()
        runtime?.let { s.open(it) }
        popupSessions[extension.id] = s
        pendingPopup.remove(extension.id)?.success(true)
        return GeckoResult.fromValue(s)
    }

    private fun extList(result: MethodChannel.Result) {
        val rt = runtime
        if (rt == null) { result.success(emptyList<Any>()); return }
        rt.webExtensionController.list().done({ list ->
            val exts = (list ?: emptyList()).filter { !it.isBuiltIn || it.id == "shield@pyramid.browser" }
            val iconResults: List<GeckoResult<Bitmap>> = exts.map { e ->
                val img = e.metaData?.icon
                if (img != null) img.getBitmap(96) else GeckoResult.fromValue<Bitmap>(null)
            }
            GeckoResult.allOf(iconResults).done({ bitmaps ->
                val out = exts.mapIndexed { i, e ->
                    val bmp = bitmaps?.getOrNull(i)
                    val bytes = bmp?.let { b -> ByteArrayOutputStream().also { o -> b.compress(Bitmap.CompressFormat.PNG, 100, o) }.toByteArray() }
                    val a = actions[e.id]
                    mapOf(
                        "id" to e.id,
                        "name" to (e.metaData?.name ?: e.id),
                        "version" to (e.metaData?.version ?: ""),
                        "description" to (e.metaData?.description ?: ""),
                        "enabled" to (e.metaData?.enabled ?: true),
                        "icon" to bytes,
                        "badge" to (a?.badgeText ?: ""),
                        "hasPopup" to (a != null && a.enabled == true),
                        "removable" to (e.id != "shield@pyramid.browser"),
                        "kind" to (if (e.id == "shield@pyramid.browser") "builtin" else "xpi")
                    )
                }
                result.success(out)
            }, { result.success(emptyList<Any>()) })
        }, { result.error("ext", it.message, null) })
    }

    private fun extensionPermissionMessage(
        permissions: Array<String>,
        origins: Array<String>,
        dataCollectionPermissions: Array<String>
    ): String = buildString {
        if (permissions.isNotEmpty()) {
            append("Permissions")
            append("\\n")
            permissions.distinct().sorted().forEach { append("• ").append(it).append("\\n") }
            append("\\n")
        }
        if (origins.isNotEmpty()) {
            append("Sites auxquels l’extension demande l’accès")
            append("\\n")
            origins.distinct().sorted().forEach { append("• ").append(it).append("\\n") }
            append("\\n")
        }
        if (dataCollectionPermissions.isNotEmpty()) {
            append("Utilisation des données")
            append("\\n")
            dataCollectionPermissions.distinct().sorted().forEach { append("• ").append(it).append("\\n") }
            append("\\n")
        }
        if (permissions.isEmpty() && origins.isEmpty() && dataCollectionPermissions.isEmpty()) {
            append("Cette extension ne déclare aucune permission supplémentaire.")
        }
    }

    private fun extensionPermissionPrompt(
        extensionId: String,
        permissions: Array<String>,
        origins: Array<String>,
        dataCollectionPermissions: Array<String>
    ): GeckoResult<Boolean> {
        val result = GeckoResult<Boolean>()
        val message = extensionPermissionMessage(permissions, origins, dataCollectionPermissions) + "\n\nLes extensions sont toujours interdites dans StrasseVault et ne peuvent pas accéder à ses onglets, ses cookies ou ses données."
        activity.runOnUiThread {
            if (activity.isFinishing || activity.isDestroyed) {
                result.complete(false)
                return@runOnUiThread
            }
            AlertDialog.Builder(activity)
                .setTitle("Autoriser l’extension ?")
                .setMessage("$extensionId\\n\\n$message")
                .setPositiveButton("Autoriser") { _, _ -> result.complete(true) }
                .setNegativeButton("Refuser") { _, _ -> result.complete(false) }
                .setOnCancelListener { result.complete(false) }
                .show()
        }
        return result
    }

    private fun extensionOptionalPermissionPrompt(
        extensionId: String,
        permissions: Array<String>,
        origins: Array<String>,
        dataCollectionPermissions: Array<String>
    ): GeckoResult<AllowOrDeny> {
        val result = GeckoResult<AllowOrDeny>()
        val message = extensionPermissionMessage(permissions, origins, dataCollectionPermissions)
        activity.runOnUiThread {
            if (activity.isFinishing || activity.isDestroyed) {
                result.complete(AllowOrDeny.DENY)
                return@runOnUiThread
            }
            AlertDialog.Builder(activity)
                .setTitle("Nouvelles permissions : $extensionId")
                .setMessage(message)
                .setPositiveButton("Autoriser") { _, _ -> result.complete(AllowOrDeny.ALLOW) }
                .setNegativeButton("Refuser") { _, _ -> result.complete(AllowOrDeny.DENY) }
                .setOnCancelListener { result.complete(AllowOrDeny.DENY) }
                .show()
        }
        return result
    }

    private fun extInstall(
        uri: String,
        method: String,
        result: MethodChannel.Result,
        cleanup: () -> Unit = {}
    ) {
        val rt = runtime ?: run {
            cleanup()
            result.error("ext", "Moteur non prêt", null)
            return
        }
        if (tabs.values.any { it.secret }) {
            cleanup()
            result.error("ext", "La gestion des extensions est désactivée tant que StrasseVault est ouvert.", null)
            return
        }
        rt.webExtensionController.install(uri, method).done({ ext ->
            cleanup()
            if (ext == null) {
                result.error("ext", "GeckoView n'a pas retourné l'extension installée.", null)
            } else {
                enforceStandardOnly(ext) {
                    emit(mapOf("type" to "extensions"))
                    result.success(null)
                }
            }
        }, { error ->
            cleanup()
            result.error("ext", error.message ?: "Installation refusée", null)
        })
    }

    private fun withExtension(id: String, result: MethodChannel.Result, block: (WebExtension) -> GeckoResult<WebExtension>) {
        val rt = runtime ?: run { result.error("ext", "Moteur non prêt", null); return }
        rt.webExtensionController.list().done({ list ->
            val ext = list?.firstOrNull { it.id == id }
            if (ext == null) { result.error("ext", "Extension introuvable", null); return@done }
            block(ext).done({ emit(mapOf("type" to "extensions")); result.success(null) }, { result.error("ext", it.message, null) })
        }, { result.error("ext", it.message, null) })
    }

    private fun extSetEnabled(id: String, enabled: Boolean, result: MethodChannel.Result) {
        val c = runtime?.webExtensionController
        if (c == null) { result.error("ext", "Moteur non prêt", null); return }
        if (tabs.values.any { it.secret }) {
            result.error("ext", "La gestion des extensions est désactivée tant que StrasseVault est ouvert.", null)
            return
        }
        withExtension(id, result) { ext ->
            if (enabled) c.enable(ext, WebExtensionController.EnableSource.USER) else c.disable(ext, WebExtensionController.EnableSource.USER)
        }
    }

    private fun extUninstall(id: String, result: MethodChannel.Result) {
        val c = runtime?.webExtensionController
        if (c == null) { result.error("ext", "Moteur non prêt", null); return }
        if (tabs.values.any { it.secret }) {
            result.error("ext", "La gestion des extensions est désactivée tant que StrasseVault est ouvert.", null)
            return
        }
        withExtension(id, result) { ext -> c.uninstall(ext).then(GeckoResult.OnValueListener<Void, WebExtension> { GeckoResult.fromValue(ext) }) }
    }

    private fun extOpenPopup(id: String, result: MethodChannel.Result) {
        if (tabs[selectedId]?.secret == true) {
            result.success(false)
            return
        }
        val action = actions[id]
        if (action == null) { result.success(false); return }
        pendingPopup[id] = result
        action.click()
        main.postDelayed({ pendingPopup.remove(id)?.success(false) }, 1500)
    }
}
