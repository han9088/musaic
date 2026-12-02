#ifndef RUNNER_DESKTOP_WALLPAPER_H_
#define RUNNER_DESKTOP_WALLPAPER_H_

#include <windows.h>

#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <optional>

class DesktopWallpaper {
 public:
  DesktopWallpaper(HWND window, flutter::FlutterViewController& controller);
  ~DesktopWallpaper();

  std::optional<LRESULT> HandleMessage(UINT message, WPARAM wparam,
                                       LPARAM lparam);

 private:
  static LRESULT CALLBACK HostProc(HWND window, UINT message, WPARAM wparam,
                                  LPARAM lparam);
  void EmbedWindow();
  void RestoreWindow();

  bool Show();
  void Restore();
  bool AttachViewToWindow();
  void CloseHost();
  void HandleDesktopKey(HRAWINPUT input);

  const HWND window_;
  const HWND view_;
  flutter::FlutterViewController& controller_;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  const UINT taskbar_created_;
  HWND host_ = nullptr;
  bool keyboard_registered_ = false;
  bool space_down_ = false;
  bool preparing_ = false;
  bool close_to_background_ = false;
  bool tray_ready_ = false;
};

#endif  // RUNNER_DESKTOP_WALLPAPER_H_
