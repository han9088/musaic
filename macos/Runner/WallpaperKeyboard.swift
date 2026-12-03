import Carbon.HIToolbox
import Cocoa

// WindowServer also reports windows parked at the edge by Show Desktop.
enum WallpaperDesktopFocus {
  static func allowsInput(windows: [[CFString: Any]], foregroundPID: pid_t,
                          displays: [CGRect], focusedDesktop: Bool?) -> Bool {
    if focusedDesktop == false { return false }
    let dock = Int(CGWindowLevelForKey(.dockWindow))
    let menu = Int(CGWindowLevelForKey(.popUpMenuWindow))
    return !windows.contains { info in
      guard let level = info[kCGWindowLayer] as? Int,
        (info[kCGWindowAlpha] as? Double ?? 1) > 0 else { return false }
      if level == menu { return true }
      guard focusedDesktop == nil, (0..<dock).contains(level),
        info[kCGWindowOwnerPID] as? pid_t == foregroundPID else { return false }
      guard let rawBounds = info[kCGWindowBounds] as? NSDictionary,
        let bounds = CGRect(dictionaryRepresentation: rawBounds) else { return true }
      // Show Desktop leaves a narrow strip of each displaced window onscreen.
      return displays.contains { $0.insetBy(dx: 16, dy: 16).intersects(bounds) }
    }
  }

  static func finderDesktopHasFocus(_ pid: pid_t) -> Bool? {
    // Use the precise focus when already available. Input Monitoring alone is sufficient.
    guard AXIsProcessTrusted() else { return nil }
    let finder = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(finder, 0.05)
    func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
      var value: CFTypeRef?
      return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
    guard let focus = attribute(finder, kAXFocusedUIElementAttribute),
      CFGetTypeID(focus) == AXUIElementGetTypeID() else { return nil }
    var element = focus as! AXUIElement
    while let role = attribute(element, kAXRoleAttribute) as? String {
      if attribute(element, kAXSubroleAttribute) as? String == "AXDesktop" { return true }
      switch role {
      case kAXTextFieldRole, kAXTextAreaRole, kAXMenuRole, kAXMenuItemRole, kAXWindowRole: return false
      case kAXApplicationRole: return nil
      default: break
      }
      guard let parent = attribute(element, kAXParentAttribute),
        CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
      let next = parent as! AXUIElement
      if CFEqual(element, next) { break }
      element = next
    }
    return nil
  }
}

/// Maps events that reached Musaic or Finder to wallpaper commands.
struct WallpaperKeyboard {
  enum PlaybackKey: String { case automatic, shift, off }
  var arrowsEnabled = true
  var playbackKey = PlaybackKey.automatic
  private var shiftHeld = false
  private var heldKeyCount = 0
  private var shiftTap: (code: Int, time: UInt64)?

  mutating func cancelTap() {
    shiftHeld = false
    heldKeyCount = 0
    shiftTap = nil
  }

  mutating func action(for event: CGEvent, local: Bool, desktopHasFocus: () -> Bool) -> String? {
    let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
    if event.type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
      heldKeyCount += 1
    } else if event.type == .keyUp {
      heldKeyCount = max(0, heldKeyCount - 1)
    }
    if event.type == .flagsChanged && (code == kVK_Shift || code == kVK_RightShift) {
      let down = event.flags.contains(.maskShift)
      let tap = shiftTap
      shiftTap = nil
      defer { shiftHeld = down }
      guard playbackKey != .off,
        event.flags.intersection([.maskControl, .maskCommand, .maskAlternate, .maskSecondaryFn]).isEmpty
      else { return nil }
      if down && !shiftHeld && heldKeyCount == 0 && NSEvent.pressedMouseButtons == 0 && desktopHasFocus() {
        shiftTap = (code, event.timestamp)
      } else if !down, shiftHeld, let tap, tap.code == code,
        event.timestamp >= tap.time, event.timestamp - tap.time <= 600_000_000, desktopHasFocus() {
        return "play"
      }
      return nil
    }
    // Another key, modifier, click or scroll makes this a chord or gesture.
    shiftTap = nil
    guard event.type == .keyDown,
      event.flags.intersection([.maskControl, .maskCommand, .maskAlternate, .maskShift]).isEmpty
    else { return nil }
    let action: String
    switch code {
    case kVK_LeftArrow where arrowsEnabled: action = "left"
    case kVK_RightArrow where arrowsEnabled: action = "right"
    case kVK_UpArrow where arrowsEnabled: action = "up"
    case kVK_DownArrow where arrowsEnabled: action = "down"
    // A listen-only Finder tap cannot consume Space before Quick Look gets it.
    case kVK_Space where local && playbackKey == .automatic && event.getIntegerValueField(.keyboardEventAutorepeat) == 0:
      action = "play"
    default: return nil
    }
    return desktopHasFocus() ? action : nil
  }
}
