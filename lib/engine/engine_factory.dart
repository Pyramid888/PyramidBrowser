import 'dart:io';
import 'browser_engine_controller.dart';
import 'mobile_native_engine.dart';
import 'windows/webview2_windows_engine.dart';

/// Android : GeckoView natif · iOS : WKWebView natif · Windows : Microsoft WebView2.
BrowserEngineController createEngine() {
  if (Platform.isWindows) return WebView2WindowsEngine();
  return MobileNativeEngine();
}
