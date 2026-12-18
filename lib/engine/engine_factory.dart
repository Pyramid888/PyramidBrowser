import 'dart:io';
import 'browser_engine_controller.dart';
import 'mobile_native_engine.dart';
import 'windows/firefox_windows_engine.dart';

/// Android : GeckoView (Kotlin) · iOS : WKWebView (Swift) · Windows : Gecko (Firefox piloté).
BrowserEngineController createEngine() {
  if (Platform.isWindows) return FirefoxWindowsEngine();
  return MobileNativeEngine();
}
