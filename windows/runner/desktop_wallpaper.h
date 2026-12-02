#ifndef RUNNER_DESKTOP_WALLPAPER_H_
#define RUNNER_DESKTOP_WALLPAPER_H_

#include <windows.h>

#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <bitset>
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
  void CancelShiftTap();
  static LRESULT CALLBACK ObserveMouse(int code, WPARAM message, LPARAM data);
  static thread_local DesktopWallpaper* shift_observer_;

  const HWND window_;
  const HWND view_;
  flutter::FlutterViewController& controller_;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  const UINT taskbar_created_;
  HWND host_ = nullptr;
  bool keyboard_registered_ = false;
  std::bitset<256> held_keys_;
  enum class PlaybackKey { Automatic, Shift, Off };
  PlaybackKey playback_key_ = PlaybackKey::Automatic;
  bool arrows_enabled_ = true;
  HHOOK shift_mouse_hook_ = nullptr;
  USHORT shift_scan_ = 0;
  DWORD shift_started_ = 0;
  bool preparing_ = false;
  bool close_to_background_ = false;
  bool tray_ready_ = false;
};

#endif  // RUNNER_DESKTOP_WALLPAPER_H_
