import Carbon.HIToolbox
import Cocoa
import FlutterMacOS

final class DesktopWallpaper {
  private unowned let mainWindow: NSWindow
  private let channel: FlutterMethodChannel
  private var session: (window: NSWindow, originalFrame: NSRect)?
  private var localKeys: Any?
  private var activationObserver: NSObjectProtocol?
  private var finderTap: CFMachPort?
  private var preparing = false
  private var shortcutReady = false
  private var trayReady = false
  var closeToBackground: Bool { shortcutReady || trayReady }

  init(window: NSWindow, messenger: FlutterBinaryMessenger) {
    mainWindow = window
    channel = FlutterMethodChannel(
      name: "com.deskbtm.musaic/desktop_wallpaper", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterMethodNotImplemented)
        return
      }
      switch call.method {
      case "setCloseToBackground": self.shortcutReady = call.arguments as? Bool == true
      case "setTrayReady": self.trayReady = call.arguments as? Bool == true
      case "quit":
        result(nil)
        DispatchQueue.main.async { NSApp.terminate(nil) }
        return
      case "embedWindow": self.embedWindow()
      case "restoreWindow": self.restoreWindow()
      case "getTrayRestoreNeeded":
        result(self.trayRestoreNeeded)
        return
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

  func notifyTrayRestoreChanged() {
    channel.invokeMethod("trayRestoreChanged", arguments: trayRestoreNeeded)
  }

  private var canShow: Bool {
    mainWindow.isVisible && !mainWindow.isMiniaturized
      && !mainWindow.styleMask.contains(.fullScreen) && mainWindow.attachedSheet == nil
      && NSApp.modalWindow == nil
  }

  func embedWindow() {
    guard !isActive, !preparing, canShow, closeToBackground else { return }
    preparing = true
    channel.invokeMethod("prepare", arguments: nil) { [weak self] response in
      guard let self else { return }
      self.preparing = false
      guard response as? Bool == true else {
        NSSound.beep()
        return
      }
      if !self.showWallpaper() {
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
    notifyTrayRestoreChanged()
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
    mainWindow.makeKeyAndOrderFront(nil)
    if #available(macOS 14.0, *) {
      NSApp.activate()
    } else {
      NSApp.activate(ignoringOtherApps: true)
    }
    notifyTrayRestoreChanged()
  }

  private func startKeyboardNavigation() {
    // While Musaic is still frontmost its own events need no system permission.
    localKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      if NSApp.keyWindow == nil, let key = event.cgEvent, self?.handleDesktopKey(key) == true {
        return nil
      }
      return event
    }
    let workspace = NSWorkspace.shared
    activationObserver = workspace.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.updateFinderTap() }
    // Finder owns the keyboard when the desktop is focused.
    if !CGPreflightListenEventAccess() { _ = CGRequestListenEventAccess() }
    updateFinderTap()
  }

  private func updateFinderTap() {
    if let finderTap { CFMachPortInvalidate(finderTap) }
    finderTap = nil
    guard isActive, let app = NSWorkspace.shared.frontmostApplication,
      app.bundleIdentifier == "com.apple.finder", CGPreflightListenEventAccess()
    else { return }
    let callback: CGEventTapCallBack = { _, type, event, context in
      if let context {
        let owner = Unmanaged<DesktopWallpaper>.fromOpaque(context).takeUnretainedValue()
        if type == .keyDown { owner.handleDesktopKey(event) }
        if type == .tapDisabledByTimeout, let tap = owner.finderTap {
          CGEvent.tapEnable(tap: tap, enable: true)
        }
      }
      return Unmanaged.passUnretained(event)
    }
    guard let tap = CGEvent.tapCreateForPid(
      pid: app.processIdentifier, place: .tailAppendEventTap, options: .listenOnly,
      eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue),
      callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque())
    else { return }
    finderTap = tap
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
  }

  @discardableResult
  private func handleDesktopKey(_ event: CGEvent) -> Bool {
    guard let window = session?.window, window.isOnActiveSpace, window.isVisible,
      event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty,
      let front = NSWorkspace.shared.frontmostApplication,
      front.bundleIdentifier == "com.apple.finder" || front.processIdentifier == ProcessInfo.processInfo.processIdentifier
    else { return false }
    let action: String
    switch Int(event.getIntegerValueField(.keyboardEventKeycode)) {
    case kVK_LeftArrow: action = "left"
    case kVK_RightArrow: action = "right"
    case kVK_UpArrow: action = "up"
    case kVK_DownArrow: action = "down"
    case kVK_Space where event.getIntegerValueField(.keyboardEventAutorepeat) == 0: action = "space"
    default: return false
    }
    // A Finder browser, Quick Look, app window or menu must keep its own input.
    guard let windows = CGWindowListCopyWindowInfo(
      [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]]
    else { return false }
    let dock = Int(CGWindowLevelForKey(.dockWindow))
    let menu = Int(CGWindowLevelForKey(.popUpMenuWindow))
    let occupied = windows.contains { info in
      guard let level = info[kCGWindowLayer] as? Int,
        (info[kCGWindowAlpha] as? Double ?? 1) > 0 else { return false }
      return (0..<dock).contains(level) || level == menu
    }
    guard !occupied, front.isActive else { return false }
    channel.invokeMethod("wallpaperKey", arguments: action)
    return true
  }

  private func stopKeyboardNavigation() {
    if let localKeys { NSEvent.removeMonitor(localKeys) }
    if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
    if let finderTap { CFMachPortInvalidate(finderTap) }
    localKeys = nil
    activationObserver = nil
    finderTap = nil
  }

  deinit { stopKeyboardNavigation() }

  func updateScreenFrame() {
    guard let window = session?.window, let screen = window.screen ?? NSScreen.main else { return }
    window.setFrame(screen.frame, display: true)
  }
}
