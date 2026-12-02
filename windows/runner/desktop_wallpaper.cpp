#include "desktop_wallpaper.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <hidusage.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>
#include <utility>

namespace {
constexpr UINT kHostLost = WM_APP + 2;
constexpr UINT kCreateWallpaperLayer = 0x052C;
constexpr wchar_t kHostClass[] = L"Musaic.DesktopWallpaper";
constexpr wchar_t kDesktopIcons[] = L"SHELLDLL_DefView";

struct DesktopLayer {
  HWND parent = nullptr;
  HWND icons = nullptr;
};

struct WorkerSearch {
  DWORD shell_process;
  HWND worker = nullptr;
};

BOOL CALLBACK FindClassicWorker(HWND window, LPARAM data) {
  auto& search = *reinterpret_cast<WorkerSearch*>(data);
  DWORD process = 0;
  GetWindowThreadProcessId(window, &process);
  if (process != search.shell_process ||
      !FindWindowExW(window, nullptr, kDesktopIcons, nullptr)) {
    return TRUE;
  }
  const HWND worker = FindWindowExW(nullptr, window, L"WorkerW", nullptr);
  if (!worker || !IsWindowVisible(worker) ||
      FindWindowExW(worker, nullptr, kDesktopIcons, nullptr)) {
    return TRUE;
  }
  GetWindowThreadProcessId(worker, &process);
  if (process != search.shell_process) return TRUE;
  search.worker = worker;
  return FALSE;
}

DesktopLayer FindDesktopLayer() {
  const HWND shell = GetShellWindow();
  const HWND progman = FindWindowW(L"Progman", nullptr);
  DWORD shell_process = 0;
  DWORD progman_process = 0;
  GetWindowThreadProcessId(shell, &shell_process);
  GetWindowThreadProcessId(progman, &progman_process);
  if (!progman || !shell_process || shell_process != progman_process) return {};

  // Explorer's classic desktop creates a separate WorkerW. The raised desktop
  // in Windows 11 uses sibling icon and wallpaper layers inside Progman.
  DWORD_PTR result = 0;
  if (!SendMessageTimeoutW(progman, kCreateWallpaperLayer, 0xD, 1,
                           SMTO_ABORTIFHUNG | SMTO_BLOCK, 750, &result)) {
    return {};
  }
  if (GetWindowLongPtrW(progman, GWL_EXSTYLE) & WS_EX_NOREDIRECTIONBITMAP) {
    const HWND icons = FindWindowExW(progman, nullptr, kDesktopIcons, nullptr);
    const HWND wallpaper = FindWindowExW(progman, icons, L"WorkerW", nullptr);
    return icons && wallpaper ? DesktopLayer{progman, icons} : DesktopLayer{};
  }

  WorkerSearch search{shell_process};
  EnumWindows(FindClassicWorker, reinterpret_cast<LPARAM>(&search));
  return {search.worker, nullptr};
}

bool HasClass(HWND window, const wchar_t* name) {
  wchar_t actual[64]{};
  return GetClassNameW(window, actual, 64) && lstrcmpW(actual, name) == 0;
}

struct DesktopWindows {
  HWND shell;
  DWORD shell_pid;
};

BOOL CALLBACK CheckVisibleWindow(HWND window, LPARAM data) {
  const auto& desktop = *reinterpret_cast<const DesktopWindows*>(data);
  if (window == desktop.shell || !IsWindowVisible(window) || IsIconic(window))
    return TRUE;
  DWORD pid = 0;
  GetWindowThreadProcessId(window, &pid);
  if (pid == desktop.shell_pid &&
      (HasClass(window, L"WorkerW") || HasClass(window, L"Shell_TrayWnd") ||
       HasClass(window, L"Shell_SecondaryTrayWnd")))
    return TRUE;
  DWORD cloaked = 0;
  RECT rect{};
  if ((SUCCEEDED(DwmGetWindowAttribute(window, DWMWA_CLOAKED, &cloaked,
                                       sizeof(cloaked))) &&
       cloaked) ||
      !GetWindowRect(window, &rect) || IsRectEmpty(&rect) ||
      !MonitorFromRect(&rect, MONITOR_DEFAULTTONULL))
    return TRUE;
  // Abort enumeration as soon as a visible application window is found.
  return FALSE;
}

bool DesktopListIsEmpty(HWND front) {
  const HWND icons = FindWindowExW(front, nullptr, kDesktopIcons, nullptr);
  if (!icons) return false;
  const HWND list = FindWindowExW(icons, nullptr, L"SysListView32", nullptr);
  DWORD_PTR count = 0;
  return list &&
         SendMessageTimeoutW(list, LVM_GETITEMCOUNT, 0, 0,
                             SMTO_ABORTIFHUNG | SMTO_BLOCK, 50, &count) &&
         count == 0;
}

}  // namespace

DesktopWallpaper::DesktopWallpaper(HWND window,
                                   flutter::FlutterViewController& controller)
    : window_(window),
      view_(controller.view()->GetNativeWindow()),
      controller_(controller),
      channel_(controller.engine()->messenger(),
               "com.deskbtm.musaic/desktop_wallpaper",
               &flutter::StandardMethodCodec::GetInstance()),
      taskbar_created_(RegisterWindowMessageW(L"TaskbarCreated")) {
  channel_.SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "setWallpaperControls") {
      const auto* settings =
          std::get_if<flutter::EncodableMap>(call.arguments());
      if (!settings) {
        result->Error("invalid_controls");
        return;
      }
      const auto arrows = settings->find(flutter::EncodableValue("arrows"));
      const auto play = settings->find(flutter::EncodableValue("playback"));
      const auto* enabled = arrows == settings->end()
                                ? nullptr
                                : std::get_if<bool>(&arrows->second);
      const auto* mode = play == settings->end()
                             ? nullptr
                             : std::get_if<std::string>(&play->second);
      if (!enabled || !mode ||
          (*mode != "automatic" && *mode != "shift" && *mode != "off")) {
        result->Error("invalid_controls");
        return;
      }
      CancelShiftTap();
      arrows_enabled_ = *enabled;
      playback_key_ = *mode == "automatic" ? PlaybackKey::Automatic
                      : *mode == "shift"   ? PlaybackKey::Shift
                                           : PlaybackKey::Off;
      result->Success();
      return;
    }
    if (call.method_name() == "setCloseToBackground") {
      const auto* enabled = std::get_if<bool>(call.arguments());
      close_to_background_ = enabled && *enabled;
      result->Success();
      return;
    }
    if (call.method_name() == "setTrayReady") {
      const auto* ready = std::get_if<bool>(call.arguments());
      tray_ready_ = ready && *ready;
      result->Success();
      return;
    }
    if (call.method_name() == "quit") {
      close_to_background_ = false;
      tray_ready_ = false;
      result->Success();
      PostMessageW(window_, WM_CLOSE, 0, 0);
      return;
    }
    if (call.method_name() == "restoreWindow") {
      RestoreWindow();
      result->Success();
      return;
    }
    if (call.method_name() == "embedWindow") {
      EmbedWindow();
      result->Success();
      return;
    }
    result->NotImplemented();
  });
}

DesktopWallpaper::~DesktopWallpaper() {
  lifetime_.reset();
  channel_.SetMethodCallHandler(nullptr);
  CloseHost();
}

std::optional<LRESULT> DesktopWallpaper::HandleMessage(UINT message,
                                                       WPARAM /*wparam*/,
                                                       LPARAM /*lparam*/) {
  if (message == WM_CLOSE && (close_to_background_ || tray_ready_)) {
    ShowWindow(window_, SW_HIDE);
    return 0;
  }
  if (message == kHostLost ||
             (host_ && (message == WM_DISPLAYCHANGE ||
                        message == taskbar_created_))) {
    Restore();
    return 0;
  }
  return std::nullopt;
}

void DesktopWallpaper::EmbedWindow() {
  if (preparing_ || host_ || (!tray_ready_ && !close_to_background_) ||
      !IsWindowVisible(window_) || IsIconic(window_)) return;
  preparing_ = true;
  const std::weak_ptr<int> lifetime = lifetime_;
  using Value = flutter::EncodableValue;
  channel_.InvokeMethod("prepare", nullptr,
      std::make_unique<flutter::MethodResultFunctions<Value>>(
          [this, lifetime](const Value* response) {
            if (lifetime.expired()) return;
            preparing_ = false;
            const auto* ready = std::get_if<bool>(response);
            if (!ready || !*ready) return;
            if (!Show()) {
              channel_.InvokeMethod("didRestore", nullptr);
              MessageBoxW(window_, L"The Windows desktop wallpaper layer is unavailable.",
                          L"Musaic", MB_OK | MB_ICONWARNING);
            }
          },
          [this, lifetime](const auto&, const auto&, const Value*) {
            if (!lifetime.expired()) preparing_ = false;
          },
          [this, lifetime]() {
            if (!lifetime.expired()) preparing_ = false;
          }));
}

bool DesktopWallpaper::Show() {
  if (!IsWindowVisible(window_) || IsIconic(window_)) return false;
  const DesktopLayer layer = FindDesktopLayer();
  MONITORINFO monitor{};
  monitor.cbSize = sizeof(monitor);
  if (!layer.parent || !GetMonitorInfoW(MonitorFromWindow(window_,
      MONITOR_DEFAULTTONEAREST), &monitor)) return false;

  const HINSTANCE instance = GetModuleHandleW(nullptr);
  WNDCLASSW window_class{};
  window_class.hInstance = instance;
  window_class.lpszClassName = kHostClass;
  window_class.lpfnWndProc = HostProc;
  if (!RegisterClassW(&window_class) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
    return false;
  }

  const RECT bounds = monitor.rcMonitor;
  POINT origin{bounds.left, bounds.top};
  if (!ScreenToClient(layer.parent, &origin)) return false;
  const int width = bounds.right - bounds.left;
  const int height = bounds.bottom - bounds.top;
  const DWORD style = WS_EX_NOACTIVATE | WS_EX_TRANSPARENT |
                      (layer.icons ? WS_EX_LAYERED : 0);
  host_ = CreateWindowExW(style, kHostClass, L"Musaic Wallpaper",
                          WS_CHILD | WS_CLIPCHILDREN | WS_CLIPSIBLINGS | WS_DISABLED,
                          origin.x, origin.y, width, height,
                          layer.parent, nullptr, instance, this);
  if (!host_) return false;
  if ((layer.icons && !SetLayeredWindowAttributes(host_, 0, 255, LWA_ALPHA)) ||
      !SetWindowPos(host_, layer.icons ? layer.icons : HWND_TOP,
                    0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE) ||
      SetParent(view_, host_) != window_ ||
      !SetWindowPos(view_, nullptr, 0, 0, width, height,
                    SWP_NOZORDER | SWP_NOACTIVATE | SWP_SHOWWINDOW)) {
    AttachViewToWindow();
    CloseHost();
    return false;
  }
  ShowWindow(window_, SW_HIDE);
  ShowWindow(host_, SW_SHOWNOACTIVATE);
  // The wallpaper receives copies of keyboard input without taking focus.
  RAWINPUTDEVICE keyboard{HID_USAGE_PAGE_GENERIC, HID_USAGE_GENERIC_KEYBOARD,
                          RIDEV_INPUTSINK, host_};
  keyboard_registered_ =
      RegisterRawInputDevices(&keyboard, 1, sizeof(keyboard)) != FALSE;
  controller_.ForceRedraw();
  return true;
}

bool DesktopWallpaper::AttachViewToWindow() {
  if (GetParent(view_) != window_) {
    SetParent(view_, window_);
    if (GetParent(view_) != window_) return false;
  }
  RECT bounds{};
  if (GetClientRect(window_, &bounds)) {
    SetWindowPos(view_, nullptr, 0, 0, bounds.right, bounds.bottom,
                 SWP_NOZORDER | SWP_NOACTIVATE | SWP_SHOWWINDOW);
  }
  return true;
}

void DesktopWallpaper::Restore() {
  if (!AttachViewToWindow()) return;
  CloseHost();
  ShowWindow(window_, SW_SHOW);
  SetForegroundWindow(window_);
  controller_.ForceRedraw();
  channel_.InvokeMethod("didRestore", nullptr);
}

void DesktopWallpaper::RestoreWindow() {
  if (host_) {
    Restore();
  } else {
    ShowWindow(window_, IsIconic(window_) ? SW_RESTORE : SW_SHOW);
    SetForegroundWindow(window_);
  }
}

thread_local DesktopWallpaper* DesktopWallpaper::shift_observer_ = nullptr;

void DesktopWallpaper::CancelShiftTap() {
  if (shift_mouse_hook_) {
    UnhookWindowsHookEx(shift_mouse_hook_);
    shift_mouse_hook_ = nullptr;
    shift_observer_ = nullptr;
  }
  shift_scan_ = 0;
}

// Only observe pointer buttons while a standalone Shift tap is pending.
// A Shift-click, drag or wheel gesture belongs to Explorer.
LRESULT CALLBACK DesktopWallpaper::ObserveMouse(int code, WPARAM message,
                                                LPARAM data) {
  if (code == HC_ACTION && message != WM_MOUSEMOVE && shift_observer_) {
    shift_observer_->CancelShiftTap();
  }
  return CallNextHookEx(nullptr, code, message, data);
}

void DesktopWallpaper::HandleDesktopKey(HRAWINPUT input) {
  const HWND front = GetForegroundWindow();
  const HWND shell = GetShellWindow();
  if (!front || !shell ||
      (front != shell &&
       !(HasClass(front, L"WorkerW") &&
         FindWindowExW(front, nullptr, kDesktopIcons, nullptr)))) {
    CancelShiftTap();
    held_keys_.reset();
    return;
  }
  DWORD shell_pid = 0, front_pid = 0;
  GetWindowThreadProcessId(shell, &shell_pid);
  const DWORD thread = GetWindowThreadProcessId(front, &front_pid);
  GUITHREADINFO gui{sizeof(GUITHREADINFO)};
  if (front_pid != shell_pid || !GetGUIThreadInfo(thread, &gui) || gui.flags ||
      (gui.hwndFocus && HasClass(gui.hwndFocus, L"Edit"))) {
    CancelShiftTap();
    held_keys_.reset();
    return;
  }
  RAWINPUT raw{};
  UINT size = sizeof(raw);
  if (GetRawInputData(input, RID_INPUT, &raw, &size, sizeof(RAWINPUTHEADER)) ==
          UINT(-1) ||
      raw.header.dwType != RIM_TYPEKEYBOARD)
    return;
  const auto key = raw.data.keyboard.VKey;
  const bool released = (raw.data.keyboard.Flags & RI_KEY_BREAK) != 0;
  const bool shift = key == VK_SHIFT || key == VK_LSHIFT || key == VK_RSHIFT;
  if (!shift && key < held_keys_.size()) {
    const bool held = held_keys_.test(key);
    held_keys_.set(key, !released);
    if (key == VK_SPACE && (held || released)) {
      CancelShiftTap();
      return;
    }
  }
  const bool modified =
      ((GetAsyncKeyState(VK_CONTROL) | GetAsyncKeyState(VK_MENU) |
        GetAsyncKeyState(VK_LWIN) | GetAsyncKeyState(VK_RWIN)) &
       0x8000) != 0;
  const bool tap = shift && released && shift_scan_ != 0 &&
                   raw.data.keyboard.MakeCode == shift_scan_ &&
                   static_cast<DWORD>(GetMessageTime()) - shift_started_ <= 600;
  CancelShiftTap();
  if (modified) return;
  const char* action = nullptr;
  if (shift) {
    if (playback_key_ == PlaybackKey::Off || held_keys_.any() ||
        (released && !tap))
      return;
    if (!released &&
        ((GetAsyncKeyState(raw.data.keyboard.MakeCode == 0x36 ? VK_LSHIFT
                                                              : VK_RSHIFT) |
          GetAsyncKeyState(VK_LBUTTON) | GetAsyncKeyState(VK_RBUTTON) |
          GetAsyncKeyState(VK_MBUTTON) | GetAsyncKeyState(VK_XBUTTON1) |
          GetAsyncKeyState(VK_XBUTTON2)) &
         0x8000))
      return;
    action = "play";
  } else {
    if (released || (GetAsyncKeyState(VK_SHIFT) & 0x8000)) return;
    switch (key) {
      case VK_LEFT:
        action = "left";
        break;
      case VK_RIGHT:
        action = "right";
        break;
      case VK_UP:
        action = "up";
        break;
      case VK_DOWN:
        action = "down";
        break;
      case VK_SPACE:
        if (playback_key_ != PlaybackKey::Automatic ||
            !DesktopListIsEmpty(front))
          return;
        action = "play";
        break;
      default:
        return;
    }
    if (key != VK_SPACE && !arrows_enabled_) return;
  }
  const DesktopWindows desktop{shell, shell_pid};
  if (!EnumWindows(CheckVisibleWindow, reinterpret_cast<LPARAM>(&desktop)) ||
      front != GetForegroundWindow())
    return;
  if (shift && !released) {
    shift_mouse_hook_ = SetWindowsHookExW(WH_MOUSE_LL, ObserveMouse,
                                          GetModuleHandleW(nullptr), 0);
    if (shift_mouse_hook_) {
      shift_observer_ = this;
      shift_scan_ = raw.data.keyboard.MakeCode;
      shift_started_ = static_cast<DWORD>(GetMessageTime());
    }
    return;
  }
  channel_.InvokeMethod("wallpaperKey",
                        std::make_unique<flutter::EncodableValue>(action));
}

void DesktopWallpaper::CloseHost() {
  CancelShiftTap();
  held_keys_.reset();
  if (const HWND host = std::exchange(host_, nullptr)) DestroyWindow(host);
}

LRESULT CALLBACK DesktopWallpaper::HostProc(HWND window, UINT message,
                                            WPARAM wparam, LPARAM lparam) {
  if (message == WM_NCCREATE) {
    const auto* create = reinterpret_cast<CREATESTRUCTW*>(lparam);
    SetWindowLongPtrW(window, GWLP_USERDATA,
                      reinterpret_cast<LONG_PTR>(create->lpCreateParams));
  }
  auto* wallpaper = reinterpret_cast<DesktopWallpaper*>(
      GetWindowLongPtrW(window, GWLP_USERDATA));
  if (wallpaper && message == WM_INPUT && wallpaper->host_ == window) {
    wallpaper->HandleDesktopKey(reinterpret_cast<HRAWINPUT>(lparam));
  }
  if (wallpaper && (message == WM_SHOWWINDOW || message == WM_DESTROY)) {
    // Keep the engine's visible-window state in sync with the wallpaper host.
    wallpaper->controller_.HandleTopLevelWindowProc(window, message, wparam,
                                                    lparam);
    if (message == WM_DESTROY && wallpaper->keyboard_registered_) {
      wallpaper->CancelShiftTap();
      RAWINPUTDEVICE keyboard{HID_USAGE_PAGE_GENERIC,
                              HID_USAGE_GENERIC_KEYBOARD, RIDEV_REMOVE,
                              nullptr};
      RegisterRawInputDevices(&keyboard, 1, sizeof(keyboard));
      wallpaper->keyboard_registered_ = false;
      wallpaper->held_keys_.reset();
    }
    if (message == WM_DESTROY && wallpaper->host_ == window) {
      wallpaper->host_ = nullptr;
      wallpaper->AttachViewToWindow();
      PostMessageW(wallpaper->window_, kHostLost, 0, 0);
    }
  }
  return DefWindowProcW(window, message, wparam, lparam);
}
