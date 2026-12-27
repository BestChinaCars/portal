#include "flutter_window.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <filesystem>
#include <optional>
#include <thread>

#include <window/window_plugin_runner.h>

#include "desktop_icon.h"
#include "flutter/generated_plugin_registrant.h"

namespace {
using flutter::EncodableMap;
using flutter::EncodableValue;

// The show notification is synchronous, before ShowWindow has returned.
constexpr UINT kRedrawAfterShowMessage = WM_APP + 0x53E;

void LoadDesktopIcon(const flutter::MethodCall<>& call,
                     std::unique_ptr<flutter::MethodResult<>> result) {
  if (call.method_name() != "load") return result->NotImplemented();
  const auto* args = std::get_if<EncodableMap>(call.arguments());
  if (!args) return result->Success();
  const auto source = args->find(EncodableValue("source"));
  const auto index = args->find(EncodableValue("index"));
  if (source == args->end() || index == args->end()) return result->Success();
  const auto* path = std::get_if<std::string>(&source->second);
  const auto* id = std::get_if<int32_t>(&index->second);
  if (!path || !id) return result->Success();

  // Dart limits concurrent requests. Flutter's Windows reply handle can be
  // completed from the worker without retaining the window or controller.
  std::thread([file = std::filesystem::u8path(*path), resource = *id,
               reply = std::move(result)] {
    if (FAILED(CoInitializeEx(nullptr, COINIT_MULTITHREADED))) {
      return reply->Success();
    }
    auto png = ApplicationIcon(file.native(), resource);
    CoUninitialize();
    reply->Success(EncodableValue(std::move(png)));
  }).detach();
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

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
  flutter::MethodChannel<>(flutter_controller_->engine()->messenger(),
                           "com.follow.clashx/desktop_icons",
                           &flutter::StandardMethodCodec::GetInstance())
      .SetMethodCallHandler(LoadDesktopIcon);
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {

  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    WindowPluginForwardVisibility(*flutter_controller_, message, wparam,
                                  lparam);
    if (message == WM_SHOWWINDOW && wparam == TRUE) {
      // Dart shows the parent after its first frame, which may have been
      // rasterized while the parent was hidden. Showing it does not send a
      // WM_SIZE to the Flutter child. Defer the redraw until ShowWindow has
      // actually made the parent visible; an inline redraw can be discarded.
      PostMessageW(hwnd, kRedrawAfterShowMessage, 0, 0);
    }
    if (message == kRedrawAfterShowMessage) {
      if (IsWindowVisible(hwnd) && !IsIconic(hwnd)) {
        RedrawWindow(flutter_controller_->view()->GetNativeWindow(), nullptr,
                     nullptr, RDW_INVALIDATE | RDW_ALLCHILDREN);
        flutter_controller_->ForceRedraw();
      }
      return 0;
    }
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
