// 文件职责：桥接桌面窗口操作，并独立分发页面回调与 Linux 会话能力事件。

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'desktop_capabilities.dart';

export 'desktop_capabilities.dart';

enum WallpaperKey { left, right, up, down, play }

enum WallpaperPlaybackKey { automatic, shift, off }

typedef WallpaperControls = ({bool arrows, WallpaperPlaybackKey playback});
typedef TrayWindowState = ({bool restoreNeeded, bool fullScreen});

const defaultWallpaperControls = (
  arrows: true,
  playback: WallpaperPlaybackKey.automatic,
);

/// 将当前专辑视图移入原生桌面壁纸窗口，或恢复为普通窗口。
abstract final class DesktopWallpaper {
  static const _channel = OptionalMethodChannel(
    'com.deskbtm.musaic/desktop_wallpaper',
  );

  static final _capabilityChanges =
      StreamController<DesktopCapabilities>.broadcast();
  static final _trayWindowChanges =
      StreamController<TrayWindowState>.broadcast();
  static final _keys = StreamController<WallpaperKey>.broadcast(sync: true);
  static final _keyNames = WallpaperKey.values.asNameMap();
  static Stream<WallpaperKey> get keys => _keys.stream;
  static Future<bool> Function(bool needsInputMonitoringNotice)? _onPrepare;
  static VoidCallback? _onRestore;
  static bool _handlerInstalled = false;

  /// 仅表示平台提供桌面桥接；Linux 的实际能力由当前会话决定。
  static bool get isAvailable =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux);

  static bool get _isLinux =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

  static Stream<DesktopCapabilities> get capabilityChanges {
    _ensureHandler();
    return _capabilityChanges.stream;
  }

  static Stream<TrayWindowState> get trayWindowChanges {
    _ensureHandler();
    return _trayWindowChanges.stream;
  }

  static Future<TrayWindowState> getTrayWindowState() async =>
      _readTrayWindowState(
        await _channel.invokeMapMethod<Object?, Object?>('getTrayWindowState'),
      );

  static Future<void> toggleTrayWindow() =>
      _channel.invokeMethod<void>('toggleTrayWindow');

  static Future<void> toggleTrayFullScreen() =>
      _channel.invokeMethod<void>('toggleTrayFullScreen');

  static TrayWindowState _readTrayWindowState(Map<Object?, Object?>? state) => (
    restoreNeeded: state?['restoreNeeded'] == true,
    fullScreen: state?['fullScreen'] == true,
  );

  static Future<DesktopCapabilities> getCapabilities() async {
    if (!isAvailable) return DesktopCapabilities.unavailable;
    if (!_isLinux) return DesktopCapabilities.standardDesktop;
    _ensureHandler();
    final result = await _channel.invokeMethod<Object?>('getCapabilities');
    return DesktopCapabilities.fromMessage(result);
  }

  static Future<void> setCloseToBackground(bool enabled) =>
      _channel.invokeMethod<void>('setCloseToBackground', enabled);

  static Future<void> setControls(WallpaperControls controls) =>
      _channel.invokeMethod<void>('setWallpaperControls', {
        'arrows': controls.arrows,
        'playback': controls.playback.name,
      });

  static Future<void> embedWindow() =>
      _channel.invokeMethod<void>('embedWindow');

  static Future<bool> openInputMonitoringSettings() async =>
      await _channel.invokeMethod<bool>('openInputMonitoringSettings') ?? false;

  static Future<void> restoreWindow() =>
      _channel.invokeMethod<void>('restoreWindow');

  /// 托盘创建成功后才允许原生窗口依赖它作为恢复入口。
  static Future<void> setTrayReady(bool ready) =>
      _channel.invokeMethod<void>('setTrayReady', ready);

  static Future<void> quit() => _channel.invokeMethod<void>('quit');

  static void setHandlers({
    required Future<bool> Function(bool needsInputMonitoringNotice) onPrepare,
    required VoidCallback onRestore,
  }) {
    if (!isAvailable) return;
    _onPrepare = onPrepare;
    _onRestore = onRestore;
    _ensureHandler();
  }

  static void clearHandlers() {
    // 页面销毁只清理页面回调，不能中断仍属于应用生命周期的托盘监听。
    _onPrepare = null;
    _onRestore = null;
  }

  static void _ensureHandler() {
    if (!isAvailable || _handlerInstalled) return;
    _channel.setMethodCallHandler(_handleNativeCall);
    _handlerInstalled = true;
  }

  static Future<Object?> _handleNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'wallpaperKey':
        final key = _keyNames[call.arguments];
        if (key != null) _keys.add(key);
        return null;
      case 'prepare':
        return await _onPrepare?.call(call.arguments == true) ?? false;
      case 'didRestore':
        _onRestore?.call();
        return null;
      case 'trayWindowChanged':
        if (call.arguments case final Map<Object?, Object?> state) {
          _trayWindowChanges.add(_readTrayWindowState(state));
        }
        return null;
      case 'capabilitiesChanged':
        if (_isLinux) {
          _capabilityChanges.add(
            DesktopCapabilities.fromMessage(call.arguments),
          );
        }
        return null;
      default:
        throw MissingPluginException();
    }
  }
}
