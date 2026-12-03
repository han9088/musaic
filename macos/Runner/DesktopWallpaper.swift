import Cocoa
import FlutterMacOS

final class DesktopWallpaper {
  private static let skipInputMonitoringNoticeKey = "wallpaper.continueWithoutInputMonitoring"
  private unowned let mainWindow: MainFlutterWindow
  private let channel: FlutterMethodChannel
  private var session: (window: NSWindow, originalFrame: NSRect)?
  private var localKeys: Any?
  private var activationObserver: NSObjectProtocol?
  private var finderTap: CFMachPort?
  private var finderPID: pid_t?
  private var keyboard = WallpaperKeyboard()
  private var preparing = false
  private var shortcutReady = false
  private var trayReady = false
  var closeToBackground: Bool { shortcutReady || trayReady }

  init(window: MainFlutterWindow, messenger: FlutterBinaryMessenger) {
    mainWindow = window
    channel = FlutterMethodChannel(
      name: "com.deskbtm.musaic/desktop_wallpaper", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterMethodNotImplemented)
        return
      }
      switch call.method {
      case "openInputMonitoringSettings":
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!
        result(NSWorkspace.shared.open(url))
        return
      case "setWallpaperControls":
        guard let settings = call.arguments as? [String: Any],
          let arrows = settings["arrows"] as? Bool, let name = settings["playback"] as? String,
          let playback = WallpaperKeyboard.PlaybackKey(rawValue: name)
        else {
          result(FlutterError(code: "invalid_controls", message: nil, details: nil))
          return
        }
        self.keyboard.arrowsEnabled = arrows
        self.keyboard.playbackKey = playback
        self.keyboard.cancelTap()
        if self.isActive {
          if arrows || playback != .off { self.startKeyboardNavigation() }
          else { self.stopKeyboardNavigation() }
        }
      case "setCloseToBackground": self.shortcutReady = call.arguments as? Bool == true
      case "setTrayReady": self.trayReady = call.arguments as? Bool == true
      case "quit":
        result(nil)
        DispatchQueue.main.async { NSApp.terminate(nil) }
        return
      case "embedWindow": self.embedWindow()
      case "restoreWindow": self.restoreWindow()
      case "getTrayWindowState":
        result(self.trayWindowState)
        return
      case "toggleTrayFullScreen":
        self.restoreWindow()
        self.mainWindow.toggleFullScreen(nil)
      case "toggleTrayWindow":
        if self.trayRestoreNeeded {
          self.restoreWindow()
        } else {
          self.embedWindow()
        }
      default:
        result(FlutterMethodNotImplemented)
        return
      }
      result(nil)
    }
  }

  var isActive: Bool { session != nil }

  private var trayRestoreNeeded: Bool { isActive || NSApp.activationPolicy() == .accessory }

  private var trayWindowState: [String: Bool] {
    ["restoreNeeded": trayRestoreNeeded, "fullScreen": mainWindow.isCanvasFullScreen]
  }

  func notifyTrayWindowChanged() {
    channel.invokeMethod("trayWindowChanged", arguments: trayWindowState)
  }

  private var canShow: Bool {
    mainWindow.isVisible && !mainWindow.isMiniaturized
      && !mainWindow.isCanvasFullScreen && !mainWindow.styleMask.contains(.fullScreen)
      && mainWindow.attachedSheet == nil
      && NSApp.modalWindow == nil
  }

  func embedWindow() {
    guard !isActive, !preparing, canShow, closeToBackground else { return }
    preparing = true
    let needsNotice = (keyboard.arrowsEnabled || keyboard.playbackKey != .off)
      && !UserDefaults.standard.bool(forKey: Self.skipInputMonitoringNoticeKey)
      && !CGPreflightListenEventAccess()
    if needsNotice { focusMainWindow() }
    channel.invokeMethod("prepare", arguments: needsNotice) { [weak self] response in
      guard let self else { return }
      self.preparing = false
      guard response as? Bool == true else {
        if !needsNotice { NSSound.beep() }
        return
      }
      if self.showWallpaper() {
        if needsNotice { UserDefaults.standard.set(true, forKey: Self.skipInputMonitoringNoticeKey) }
      } else {
        self.channel.invokeMethod("didRestore", arguments: nil)
        NSSound.beep()
      }
    }
  }

  private func showWallpaper() -> Bool {
    guard canShow,
      let controller = mainWindow.contentViewController,
      let screen = mainWindow.screen ?? NSScreen.main
    else { return false }

    let window = NSWindow(
      contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    // Place the live view above the system wallpaper and below Finder's icons.
    window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
    window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
    window.backgroundColor = .black
    window.hasShadow = false
    window.hidesOnDeactivate = false
    window.ignoresMouseEvents = true
    window.isExcludedFromWindowsMenu = true

    session = (window, mainWindow.frame)
    mainWindow.orderOut(nil)
    mainWindow.contentViewController = nil
    window.contentViewController = controller
    window.setFrame(screen.frame, display: false)
    window.orderFrontRegardless()
    startKeyboardNavigation()
    notifyTrayWindowChanged()
    return true
  }

  func restoreWindow() {
    if NSApp.activationPolicy() == .accessory { NSApp.setActivationPolicy(.regular) }
    if NSApp.isHidden { NSApp.unhide(nil) }
    if let session {
      stopKeyboardNavigation()
      let controller = session.window.contentViewController
      session.window.contentViewController = nil
      mainWindow.contentViewController = controller
      mainWindow.setFrame(session.originalFrame, display: false)
      session.window.orderOut(nil)
      self.session = nil
      channel.invokeMethod("didRestore", arguments: nil)
    }
    if mainWindow.isMiniaturized { mainWindow.deminiaturize(nil) }
    focusMainWindow()
    notifyTrayWindowChanged()
  }

  private func focusMainWindow() {
    mainWindow.makeKeyAndOrderFront(nil)
    if #available(macOS 14.0, *) {
      NSApp.activate()
    } else {
      NSApp.activate(ignoringOtherApps: true)
    }
  }

  private func startKeyboardNavigation() {
    guard localKeys == nil, keyboard.arrowsEnabled || keyboard.playbackKey != .off else { return }
    // While Musaic is still frontmost its own events need no system permission.
    localKeys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged,
      .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]) { [weak self] event in
      guard NSApp.keyWindow == nil else { self?.keyboard.cancelTap(); return event }
      if let key = event.cgEvent, self?.handleDesktopKey(key, local: true) == true, event.type == .keyDown {
        return nil
      }
      return event
    }
    let workspace = NSWorkspace.shared
    activationObserver = workspace.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] notification in
      self?.updateFinderTap(for: notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
    }
    // Finder owns the keyboard when the desktop is focused.
    updateFinderTap(for: workspace.frontmostApplication)
  }

  private func updateFinderTap(for app: NSRunningApplication?) {
    keyboard.cancelTap()
    if let finderTap { CFMachPortInvalidate(finderTap) }
    finderTap = nil
    finderPID = nil
    guard isActive, let app,
      app.bundleIdentifier == "com.apple.finder", CGPreflightListenEventAccess()
    else { return }
    let callback: CGEventTapCallBack = { _, type, event, context in
      if let context {
        let owner = Unmanaged<DesktopWallpaper>.fromOpaque(context).takeUnretainedValue()
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput, let tap = owner.finderTap {
          owner.keyboard.cancelTap()
          CGEvent.tapEnable(tap: tap, enable: true)
        } else if let pid = owner.finderPID, event.getIntegerValueField(.eventTargetUnixProcessID) == Int64(pid) {
          owner.handleDesktopKey(event, local: false)
        }
      }
      return Unmanaged.passUnretained(event)
    }
    guard let tap = CGEvent.tapCreate(
      tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
      eventsOfInterest: [CGEventType.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        .reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) },
      callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque())
    else { return }
    finderTap = tap
    finderPID = app.processIdentifier
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
  }

  @discardableResult
  private func handleDesktopKey(_ event: CGEvent, local: Bool) -> Bool {
    guard let action = keyboard.action(for: event, local: local, desktopHasFocus: {
      self.desktopHasFocus(local: local)
    }) else { return false }
    channel.invokeMethod("wallpaperKey", arguments: action)
    return true
  }

  private func desktopHasFocus(local: Bool) -> Bool {
    guard let window = session?.window, window.isOnActiveSpace, window.isVisible,
      let front = NSWorkspace.shared.frontmostApplication,
      local ? front.processIdentifier == ProcessInfo.processInfo.processIdentifier : front.bundleIdentifier == "com.apple.finder"
    else { return false }
    // A Finder browser, Quick Look, app window or menu must keep its own input.
    guard let windows = CGWindowListCopyWindowInfo(
      [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]]
    else { return false }
    let displays = NSScreen.screens.compactMap { screen in
      (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
        .map { CGDisplayBounds($0.uint32Value) }
    }
    return front.isActive && WallpaperDesktopFocus.allowsInput(
      windows: windows, foregroundPID: front.processIdentifier, displays: displays,
      focusedDesktop: local ? nil : WallpaperDesktopFocus.finderDesktopHasFocus(front.processIdentifier))
  }

  private func stopKeyboardNavigation() {
    keyboard.cancelTap()
    if let localKeys { NSEvent.removeMonitor(localKeys) }
    if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
    if let finderTap { CFMachPortInvalidate(finderTap) }
    localKeys = nil
    activationObserver = nil
    finderTap = nil
    finderPID = nil
  }

  deinit { stopKeyboardNavigation() }

  func updateScreenFrame() {
    guard let window = session?.window, let screen = window.screen ?? NSScreen.main else { return }
    window.setFrame(screen.frame, display: true)
  }
}
