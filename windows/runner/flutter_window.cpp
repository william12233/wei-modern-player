#include "flutter_window.h"

#include <optional>

#include <flutter/standard_method_codec.h>
#include <windows.h>
#include <dxgi.h>
#include <shlobj.h>
#pragma comment(lib, "dxgi.lib")

namespace {
// Bring |hwnd| to the foreground even when another app
// (Explorer) currently holds it. Attaching to the
// foreground thread input queue lifts the foreground
// lock for SetForegroundWindow.
void BringWindowToFront(HWND hwnd, HWND focus_hwnd = nullptr) {
  if (!hwnd) return;
  if (::IsIconic(hwnd)) {
    ::ShowWindow(hwnd, SW_RESTORE);
  } else {
    ::ShowWindow(hwnd, SW_SHOW);
  }
  HWND foreground = ::GetForegroundWindow();
  DWORD foreground_thread =
      foreground ? ::GetWindowThreadProcessId(foreground, nullptr) : 0;
  DWORD current_thread = ::GetCurrentThreadId();
  bool attached = false;
  if (foreground_thread != 0 &&
      foreground_thread != current_thread) {
    attached = ::AttachThreadInput(current_thread,
                                   foreground_thread, TRUE) != FALSE;
  }
  ::BringWindowToTop(hwnd);
  ::SetForegroundWindow(hwnd);
  ::SetActiveWindow(hwnd);
  // Focus the Flutter view, never the top level: WM_KEYDOWN sent
  // to the top-level window is not forwarded to the engine, so
  // every shortcut died when a video was opened from Explorer
  // (this ran last, overriding WM_ACTIVATE's SetFocus(child)).
  ::SetFocus(focus_hwnd ? focus_hwnd : hwnd);
  if (attached) {
    ::AttachThreadInput(current_thread, foreground_thread, FALSE);
  }
}
// DXGI adapter descriptions for diagnostics: which GPUs
// exist, in enumeration order. The discrete-GPU exports
// request the high-performance adapter; the adapter mpv
// actually rendered on is not exposed, so diagnostics
// list these instead of faking a selection.
flutter::EncodableList GpuAdapters() {
  flutter::EncodableList out;
  IDXGIFactory1* factory = nullptr;
  if (FAILED(::CreateDXGIFactory1(__uuidof(IDXGIFactory1),
                                  (void**)&factory))) {
    return out;
  }
  for (UINT i = 0;; i++) {
    IDXGIAdapter1* adapter = nullptr;
    if (factory->EnumAdapters1(i, &adapter) == DXGI_ERROR_NOT_FOUND) break;
    if (!adapter) break;
    DXGI_ADAPTER_DESC1 desc{};
    if (SUCCEEDED(adapter->GetDesc1(&desc))) {
      char name[256] = {};
      ::WideCharToMultiByte(CP_UTF8, 0, desc.Description, -1,
                            name, sizeof(name), nullptr, nullptr);
      char buf[320] = {};
      ::sprintf_s(buf, "%s (%llu MB)", name,
                  (unsigned long long)(desc.DedicatedVideoMemory / 1048576));
      out.push_back(flutter::EncodableValue(std::string(buf)));
    }
    adapter->Release();
  }
  factory->Release();
  return out;
}
}  // namespace

#include "flutter/generated_plugin_registrant.h"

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
  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "wmp/window",
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "bringToFront") {
          BringWindowToFront(GetHandle(), GetChildContent());
          result->Success();
        } else if (call.method_name() == "notifyAssocChanged") {
          // Explorer caches association type names/icons; without
          // SHCNE_ASSOCCHANGED a re-registration (e.g. per-extension
          // ProgIds replacing "WMP Video") may not show until
          // Explorer restarts.
          ::SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, nullptr,
                           nullptr);
          result->Success();
        } else if (call.method_name() == "gpuAdapters") {
          result->Success(flutter::EncodableValue(GpuAdapters()));
        } else {
          result->NotImplemented();
        }
      });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
    // Launched by Explorer (file association): come to the
    // front instead of opening behind Explorer.
    BringWindowToFront(GetHandle(), GetChildContent());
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
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_KEYDOWN:
    case WM_KEYUP:
    case WM_SYSKEYDOWN:
    case WM_SYSKEYUP:
    case WM_CHAR:
    case WM_SYSCHAR:
    case WM_DEADCHAR:
    case WM_SYSDEADCHAR:
    case WM_IME_STARTCOMPOSITION:
    case WM_IME_ENDCOMPOSITION:
    case WM_IME_COMPOSITION:
      // Belt and braces: if focus ever lands on the top level
      // (window_manager show/focus, activation races), key input
      // must still reach the Flutter view instead of dying here.
      if (HWND child = GetChildContent()) {
        ::SetFocus(child);
        return ::SendMessageW(child, message, wparam, lparam);
      }
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
