package com.pyramid.pyramid_browser

import android.content.Context
import android.view.View
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import org.mozilla.geckoview.GeckoView

class TabViewFactory(private val engine: StrasseEngine) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val id = (args as? Map<*, *>)?.get("tabId") as? String ?: ""
        return TabPlatformView(context, engine, id)
    }
}

class TabPlatformView(context: Context, private val engine: StrasseEngine, private val tabId: String) : PlatformView {
    private val geckoView = GeckoView(context)

    init {
        engine.attachView(tabId, geckoView)
    }

    override fun getView(): View = geckoView

    override fun dispose() {
        engine.detachView(tabId, geckoView)
    }
}

class PopupViewFactory(private val engine: StrasseEngine) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val extId = (args as? Map<*, *>)?.get("extId") as? String ?: ""
        return PopupPlatformView(context, engine, extId)
    }
}

class PopupPlatformView(context: Context, private val engine: StrasseEngine, extId: String) : PlatformView {
    private val geckoView = GeckoView(context)

    init {
        engine.popupSessions[extId]?.let { geckoView.setSession(it) }
    }

    override fun getView(): View = geckoView

    override fun dispose() {
        geckoView.releaseSession()
    }
}
