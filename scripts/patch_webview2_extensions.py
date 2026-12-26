from __future__ import annotations

import json
import re
import sys
from pathlib import Path
from urllib.parse import unquote, urlparse


PATCH_MARKER = "strasseExtensions"
NATIVE_FILE = Path("windows/webview_environment/webview_environment_channel_delegate.cpp")


CPP_BRANCH = r"""
    else if (string_equals(methodName, "strasseExtensions")) {
      const auto action = get_optional_fl_map_value<std::string>(*arguments, "action").value_or("");
      const auto extensionPath = get_optional_fl_map_value<std::string>(*arguments, "path").value_or("");
      const auto extensionId = get_optional_fl_map_value<std::string>(*arguments, "id").value_or("");
      const auto enabled = get_optional_fl_map_value<bool>(*arguments, "enabled").value_or(false);

      if (action != "list" && action != "add" && action != "setEnabled" && action != "remove") {
        result->Error("extensions", "Unknown WebView2 extension operation.", nullptr);
        return;
      }
      if (action == "add" && extensionPath.empty()) {
        result->Error("extensions", "The extension directory is missing.", nullptr);
        return;
      }
      if ((action == "setEnabled" || action == "remove") && extensionId.empty()) {
        result->Error("extensions", "The extension identifier is missing.", nullptr);
        return;
      }

      auto result_ = std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>>(std::move(result));
      webViewEnvironment->useTempWebView(
        [result_, action, extensionPath, extensionId, enabled](
          wil::com_ptr<ICoreWebView2Controller> controller,
          wil::com_ptr<ICoreWebView2> webView)
        {
          if (!webView) {
            result_->Error("extensions", "WebView2 could not create an extension-management view.", nullptr);
            return;
          }

          auto webView2_13 = webView.try_query<ICoreWebView2_13>();
          if (!webView2_13) {
            result_->Error("extensions", "The installed WebView2 runtime does not expose profile extensions.", nullptr);
            return;
          }

          wil::com_ptr<ICoreWebView2Profile> profile;
          const HRESULT profileResult = webView2_13->get_Profile(&profile);
          if (FAILED(profileResult) || !profile) {
            result_->Error("extensions", "WebView2 could not open the standard browser profile.", nullptr);
            return;
          }

          auto profile7 = profile.try_query<ICoreWebView2Profile7>();
          if (!profile7) {
            result_->Error("extensions", "The installed WebView2 runtime does not support extension profiles.", nullptr);
            return;
          }

          if (action == "add") {
            const auto widePath = utf8_to_wide(extensionPath);
            const HRESULT addResult = profile7->AddBrowserExtension(
              widePath.c_str(),
              Microsoft::WRL::Callback<ICoreWebView2ProfileAddBrowserExtensionCompletedHandler>(
                [result_](HRESULT errorCode, ICoreWebView2BrowserExtension* extension) -> HRESULT
                {
                  if (FAILED(errorCode) || !extension) {
                    result_->Error("extensions", "WebView2 refused this extension folder or its manifest.", nullptr);
                    return S_OK;
                  }
                  wil::unique_cotaskmem_string id;
                  if (FAILED(extension->get_Id(&id)) || !id) {
                    result_->Error("extensions", "WebView2 installed the extension but could not read its identifier.", nullptr);
                    return S_OK;
                  }
                  result_->Success(flutter::EncodableValue(wide_to_utf8(id.get())));
                  return S_OK;
                }).Get());
            if (FAILED(addResult)) {
              result_->Error("extensions", "WebView2 could not start installing this extension. Check that extensions are enabled and the folder contains manifest.json.", nullptr);
            }
            return;
          }

          const HRESULT listResult = profile7->GetBrowserExtensions(
            Microsoft::WRL::Callback<ICoreWebView2ProfileGetBrowserExtensionsCompletedHandler>(
              [result_, action, extensionId, enabled, profile7](
                HRESULT errorCode,
                ICoreWebView2BrowserExtensionList* extensions) -> HRESULT
              {
                if (FAILED(errorCode) || !extensions) {
                  result_->Error("extensions", "WebView2 could not enumerate the installed extensions.", nullptr);
                  return S_OK;
                }

                UINT count = 0;
                if (FAILED(extensions->get_Count(&count))) {
                  result_->Error("extensions", "WebView2 returned an invalid extension list.", nullptr);
                  return S_OK;
                }

                if (action == "list") {
                  flutter::EncodableList entries;
                  for (UINT index = 0; index < count; ++index) {
                    wil::com_ptr<ICoreWebView2BrowserExtension> extension;
                    if (FAILED(extensions->GetValueAtIndex(index, &extension)) || !extension) continue;

                    wil::unique_cotaskmem_string id;
                    wil::unique_cotaskmem_string name;
                    BOOL isEnabled = FALSE;
                    if (FAILED(extension->get_Id(&id)) || !id) continue;
                    if (FAILED(extension->get_Name(&name)) || !name) continue;
                    extension->get_IsEnabled(&isEnabled);

                    flutter::EncodableMap entry;
                    entry[flutter::EncodableValue("id")] = flutter::EncodableValue(wide_to_utf8(id.get()));
                    entry[flutter::EncodableValue("name")] = flutter::EncodableValue(wide_to_utf8(name.get()));
                    entry[flutter::EncodableValue("enabled")] = flutter::EncodableValue(isEnabled != FALSE);
                    entries.push_back(flutter::EncodableValue(std::move(entry)));
                  }
                  result_->Success(flutter::EncodableValue(std::move(entries)));
                  return S_OK;
                }

                for (UINT index = 0; index < count; ++index) {
                  wil::com_ptr<ICoreWebView2BrowserExtension> extension;
                  if (FAILED(extensions->GetValueAtIndex(index, &extension)) || !extension) continue;

                  wil::unique_cotaskmem_string id;
                  if (FAILED(extension->get_Id(&id)) || !id) continue;
                  if (wide_to_utf8(id.get()) != extensionId) continue;

                  if (action == "setEnabled") {
                    const HRESULT changeResult = extension->Enable(
                      enabled ? TRUE : FALSE,
                      Microsoft::WRL::Callback<ICoreWebView2BrowserExtensionEnableCompletedHandler>(
                        [result_, extension](HRESULT changeError) -> HRESULT
                        {
                          if (FAILED(changeError)) {
                            result_->Error("extensions", "WebView2 could not change this extension state.", nullptr);
                          } else {
                            result_->Success();
                          }
                          return S_OK;
                        }).Get());
                    if (FAILED(changeResult)) {
                      result_->Error("extensions", "WebView2 could not start changing this extension state.", nullptr);
                    }
                    return S_OK;
                  }

                  if (action == "remove") {
                    const HRESULT removeResult = extension->Remove(
                      Microsoft::WRL::Callback<ICoreWebView2BrowserExtensionRemoveCompletedHandler>(
                        [result_, extension](HRESULT removeError) -> HRESULT
                        {
                          if (FAILED(removeError)) {
                            result_->Error("extensions", "WebView2 could not remove this extension.", nullptr);
                          } else {
                            result_->Success();
                          }
                          return S_OK;
                        }).Get());
                    if (FAILED(removeResult)) {
                      result_->Error("extensions", "WebView2 could not start removing this extension.", nullptr);
                    }
                    return S_OK;
                  }
                }

                result_->Error("extensions", "The requested WebView2 extension was not found.", nullptr);
                return S_OK;
              }).Get());

          if (FAILED(listResult)) {
            result_->Error("extensions", "WebView2 could not start reading the extension list.", nullptr);
          }
        });
    }
"""


def package_directory(project_root: Path) -> Path:
    config = project_root / ".dart_tool" / "package_config.json"
    if not config.is_file():
        raise FileNotFoundError(f"Flutter package configuration is missing: {config}")

    data = json.loads(config.read_text(encoding="utf-8"))
    for package in data.get("packages", []):
        if package.get("name") != "flutter_inappwebview_windows":
            continue
        root_uri = package.get("rootUri", "")
        parsed = urlparse(root_uri)
        if parsed.scheme == "file":
            raw_path = unquote(parsed.path)
            if re.match(r"^/[A-Za-z]:/", raw_path):
                raw_path = raw_path[1:]
            root = Path(raw_path)
            if parsed.netloc:
                root = Path(f"//{parsed.netloc}{raw_path}")
        else:
            root = (config.parent / unquote(root_uri)).resolve()
        if root.name == "lib":
            root = root.parent
        if not (root / "windows").is_dir():
            raise FileNotFoundError(f"Resolved WebView2 Windows plugin has no windows directory: {root}")
        return root
    raise FileNotFoundError("flutter_inappwebview_windows is not present in .dart_tool/package_config.json.")


def patch_delegate(package_root: Path) -> None:
    target = package_root / NATIVE_FILE
    if not target.is_file():
        raise FileNotFoundError(f"WebView2 extension channel source was not found: {target}")

    content = target.read_text(encoding="utf-8")
    if "#include <wil/wrl.h>" not in content:
        content = "#include <wil/wrl.h>\n" + content

    if PATCH_MARKER not in content:
        marker = '    else if (string_equals(methodName, "getFailureReportFolderPath")) {'
        if content.count(marker) != 1:
            raise RuntimeError("The WebView2 extension channel source no longer matches the supported plugin version.")
        content = content.replace(marker, CPP_BRANCH + "\n" + marker, 1)

    if "Microsoft::WRL::Callback<ICoreWebView2ProfileAddBrowserExtensionCompletedHandler>" not in content:
        raise RuntimeError("The WebView2 extension bridge was not inserted correctly.")
    target.write_text(content, encoding="utf-8")


def main() -> int:
    project_root = Path(__file__).resolve().parents[1]
    try:
        plugin_root = package_directory(project_root)
        patch_delegate(plugin_root)
    except Exception as error:
        print(f"StrasseBrowser WebView2 extension setup failed: {error}", file=sys.stderr)
        return 1
    print("WebView2 native extension management is enabled for the standard profile.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
