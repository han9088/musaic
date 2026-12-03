import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private(set) var desktopWallpaper: DesktopWallpaper?
  private var settingsWindow: MacSettingsWindow?
  private var windowedState: (
    frame: NSRect, style: NSWindow.StyleMask, movable: Bool,
    presentation: NSApplication.PresentationOptions
  )?

  var isCanvasFullScreen: Bool { windowedState != nil }
  override var canBecomeKey: Bool { isCanvasFullScreen || super.canBecomeKey }
  override var canBecomeMain: Bool { isCanvasFullScreen || super.canBecomeMain }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let engine = flutterViewController.engine
    let enableMultiView = NSSelectorFromString("enableMultiView")
    let supportsMultiView = engine.responds(to: enableMultiView)
    if supportsMultiView {
      // Enable secondary views before attaching the implicit view used by the main window.
      engine.viewController = nil
      _ = engine.perform(enableMultiView)
      engine.viewController = flutterViewController
    }
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.minSize = NSSize(width: 360, height: 400)
    collectionBehavior.insert(.fullScreenPrimary)
    applyMusaicChrome()

    RegisterGeneratedPlugins(registry: flutterViewController)
    ExtensionCookieLogin.register(flutterViewController.engine.binaryMessenger)
    AppIconPlugin.register(with: flutterViewController.registrar(forPlugin: "AppIconPlugin"))
    MacAlbumTickSoundPlugin.register(with: flutterViewController.registrar(forPlugin: "MacAlbumTickSoundPlugin"))
    desktopWallpaper = DesktopWallpaper(window: self, messenger: flutterViewController.engine.binaryMessenger)
    if supportsMultiView {
      settingsWindow = MacSettingsWindow(engine: engine)
    }

    super.awakeFromNib()
  }

  func requestSettings() {
    settingsWindow?.requestOpen()
  }

  override func toggleFullScreen(_ sender: Any?) {
    if let state = windowedState {
      windowedState = nil
      styleMask = state.style
      isMovable = state.movable
      applyMusaicChrome()
      NSApp.presentationOptions = state.presentation
      setFrame(state.frame, display: true)
      desktopWallpaper?.notifyTrayWindowChanged()
      return
    }

    guard isVisible, !isMiniaturized, attachedSheet == nil,
      desktopWallpaper?.isActive != true, let screen
    else { return }

    windowedState = (frame, styleMask, isMovable, NSApp.presentationOptions)
    // AppKit's full-screen Space fits below the camera housing. Use the full display frame.
    NSApp.presentationOptions = [.autoHideMenuBar, .autoHideDock]
    styleMask = .borderless
    isMovable = false
    setFrame(screen.frame, display: true)
    desktopWallpaper?.notifyTrayWindowChanged()
  }

  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    isCanvasFullScreen ? frameRect : super.constrainFrameRect(frameRect, to: screen)
  }

  override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
    if item.action == #selector(toggleFullScreen(_:)) {
      (item as? NSMenuItem)?.title = isCanvasFullScreen ? "Exit Full Screen" : "Enter Full Screen"
      return isVisible && !isMiniaturized && desktopWallpaper?.isActive != true
    }
    return super.validateUserInterfaceItem(item)
  }

  func fitCanvasFullScreenToDisplay() {
    if isCanvasFullScreen, let display = screen ?? NSScreen.main {
      setFrame(display.frame, display: true)
    }
  }

  override func close() {
    if isCanvasFullScreen { toggleFullScreen(nil) }
    super.close()
  }
}

private final class MacSettingsWindow: NSObject, NSWindowDelegate {
  private let engine: FlutterEngine
  private let channel: FlutterMethodChannel
  private var window: NSWindow?

  init(engine: FlutterEngine) {
    self.engine = engine
    self.channel = FlutterMethodChannel(
      name: "com.deskbtm.musaic/settings_window", binaryMessenger: engine.binaryMessenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(FlutterMethodNotImplemented) }
      switch call.method {
      case "prepare":
        result(self.prepare(title: call.arguments as? String ?? ""))
      case "setTitle":
        if let title = call.arguments as? String { self.window?.title = title }
        result(nil)
      case "show", "close":
        let viewId = (self.window?.contentViewController as? FlutterViewController)?.viewIdentifier
        guard let window = self.window, let id = call.arguments as? NSNumber,
          id.int64Value == viewId
        else {
          result(nil)
          return
        }
        if call.method == "show" {
          if NSApp.isHidden { NSApp.unhide(nil) }
          if window.isMiniaturized { window.deminiaturize(nil) }
          window.makeKeyAndOrderFront(nil)
          if #available(macOS 14.0, *) {
            NSApp.activate()
          } else {
            NSApp.activate(ignoringOtherApps: true)
          }
        } else {
          window.close()
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func requestOpen() {
    channel.invokeMethod("open", arguments: nil)
  }

  private func prepare(title: String) -> FlutterViewIdentifier {
    if let window, let controller = window.contentViewController as? FlutterViewController {
      window.title = title
      return controller.viewIdentifier
    }

    let controller = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
    controller.backgroundColor = .black
    // The Flutter regular-window factory orders the window front during creation.
    let contentSize = NSSize(width: 720, height: 560)
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: contentSize),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.applyMusaicChrome()
    window.title = title
    window.contentMinSize = NSSize(width: 460, height: 380)
    window.isReleasedWhenClosed = false
    window.contentViewController = controller
    window.setContentSize(contentSize)
    window.delegate = self
    window.center()
    self.window = window
    return controller.viewIdentifier
  }

  func windowDidBecomeKey(_ notification: Notification) {
    forwardFocus("windowDidBecomeKey:")
  }

  func windowDidResignKey(_ notification: Notification) {
    forwardFocus("windowDidResignKey:")
  }

  private func forwardFocus(_ name: String) {
    let selector = NSSelectorFromString(name)
    guard engine.responds(to: selector),
      let controller = window?.contentViewController as? FlutterViewController,
      let method = engine.method(for: selector)
    else { return }
    // Match the Flutter window delegate's focus events on the shared engine.
    typealias FocusCallback = @convention(c) (FlutterEngine, Selector, FlutterViewIdentifier) -> Void
    unsafeBitCast(method, to: FocusCallback.self)(engine, selector, controller.viewIdentifier)
  }

  func windowWillClose(_ notification: Notification) {
    guard let window, let controller = window.contentViewController as? FlutterViewController
    else { return }
    let viewId = controller.viewIdentifier
    self.window = nil
    window.contentViewController = nil
    channel.invokeMethod("closed", arguments: viewId)
  }
}

private extension NSWindow {
  func applyMusaicChrome() {
    backgroundColor = .black
    styleMask.insert(.fullSizeContentView)
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    isMovableByWindowBackground = false
  }
}
