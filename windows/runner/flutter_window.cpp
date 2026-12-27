#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <winhttp.h>
#include <optional>
#include <variant>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "system_fonts_channel.h"
#include "utils.h"

namespace {
using Value = flutter::EncodableValue;

// CF_DIB is understood by both desktop chat apps and native image editors.
// Composite transparent pixels onto white for consumers ignoring alpha.
bool WriteBitmap(HWND owner, const Value* arguments) {
  const auto* map = arguments ? std::get_if<flutter::EncodableMap>(arguments) : nullptr;
  if (!map) return false;
  const auto w = map->find(Value("width"));
  const auto h = map->find(Value("height"));
  const auto data = map->find(Value("rgba"));
  if (w == map->end() || h == map->end() || data == map->end()) return false;
  const auto* width = std::get_if<int32_t>(&w->second);
  const auto* height = std::get_if<int32_t>(&h->second);
  const auto* rgba = std::get_if<std::vector<uint8_t>>(&data->second);
  if (!width || !height || !rgba || *width <= 0 || *height <= 0 ||
      static_cast<uint64_t>(*width) * *height * 4 != rgba->size()) return false;

  HGLOBAL memory = GlobalAlloc(GHND, sizeof(BITMAPINFOHEADER) + rgba->size());
  if (!memory) return false;
  auto* header = static_cast<BITMAPINFOHEADER*>(GlobalLock(memory));
  if (!header) {
    GlobalFree(memory);
    return false;
  }
  header->biSize = sizeof(BITMAPINFOHEADER);
  header->biWidth = *width;
  header->biHeight = -*height;  // top-down
  header->biPlanes = 1;
  header->biBitCount = 32;
  header->biCompression = BI_RGB;
  auto* pixels = reinterpret_cast<uint8_t*>(header + 1);
  for (size_t i = 0; i < rgba->size(); i += 4) {
    const int alpha = (*rgba)[i + 3];
    for (size_t c = 0; c < 3; ++c) {
      pixels[i + c] = static_cast<uint8_t>(
          255 - (255 - (*rgba)[i + 2 - c]) * alpha / 255);
    }
    pixels[i + 3] = 255;
  }
  GlobalUnlock(memory);
  bool copied = false;
  if (OpenClipboard(owner)) {
    copied = EmptyClipboard() && SetClipboardData(CF_DIB, memory) != nullptr;
    CloseClipboard();
  }
  if (!copied) GlobalFree(memory);
  return copied;
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {
  // Tear the engine down while virtual dispatch can still reach OnDestroy.
  // Win32Window also guards finalization, so WM_DESTROY cannot clean it twice.
  Destroy();
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  fonts_channel_ =
      SystemFontsChannel::Register(flutter_controller_->engine()->messenger());
  system_proxy_ = std::make_unique<flutter::MethodChannel<Value>>(
      flutter_controller_->engine()->messenger(), "mithka/system_proxy",
      &flutter::StandardMethodCodec::GetInstance());
  system_proxy_->SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() != "resolve") {
      result->NotImplemented();
      return;
    }
    WINHTTP_CURRENT_USER_IE_PROXY_CONFIG config{};
    if (!WinHttpGetIEProxyConfigForCurrentUser(&config)) {
      if (GetLastError() == ERROR_FILE_NOT_FOUND) {
        result->Success(Value("direct://"));
      } else {
        result->Error("proxy_settings");
      }
      return;
    }
    const auto proxy = Utf8FromUtf16(config.lpszProxy);
    const bool script = config.lpszAutoConfigUrl != nullptr;
    GlobalFree(config.lpszAutoConfigUrl);
    GlobalFree(config.lpszProxy);
    GlobalFree(config.lpszProxyBypass);
    if (script) {
      result->Error("proxy_script");
    } else {
      result->Success(Value(proxy.empty() ? "direct://" : "win:" + proxy));
    }
  });
  clipboard_ = std::make_unique<flutter::MethodChannel<Value>>(
      flutter_controller_->engine()->messenger(), "mithka/clipboard",
      &flutter::StandardMethodCodec::GetInstance());
  clipboard_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "writeBitmap") {
      result->Success(Value(WriteBitmap(GetHandle(), call.arguments())));
    } else {
      result->NotImplemented();
    }
  });
  appearance_ = std::make_unique<flutter::MethodChannel<Value>>(
      flutter_controller_->engine()->messenger(), "mithka/windows_appearance",
      &flutter::StandardMethodCodec::GetInstance());
  appearance_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "isDark") {
      result->NotImplemented();
      return;
    }
    appearance_requested_ = true;
    last_dark_mode_ = SystemDarkMode();
    if (last_dark_mode_) {
      result->Success(Value(*last_dark_mode_));
    } else {
      result->Success();
    }
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  appearance_.reset();
  system_proxy_.reset();
  clipboard_.reset();
  fonts_channel_.reset();

  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // The primary window must hide before multi_window_manager observes close;
  // that plugin's normal primary close path posts WM_QUIT for the process.
  if (auto tray_result =
          HandleBackgroundTrayMessage(hwnd, message, wparam, lparam)) {
    return *tray_result;
  }

  // Check before plugins consume the broadcast. Recheck when restored from
  // the tray in case the system changed appearance while the app was hidden.
  if (appearance_requested_ && appearance_ &&
      (message == WM_SETTINGCHANGE || message == WM_THEMECHANGED ||
       message == WM_DWMCOLORIZATIONCOLORCHANGED ||
       (message == WM_ACTIVATE && LOWORD(wparam) != WA_INACTIVE))) {
    auto dark = SystemDarkMode();
    if (dark && dark != last_dark_mode_) {
      last_dark_mode_ = dark;
      appearance_->InvokeMethod("changed", std::make_unique<Value>(*dark));
    }
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
