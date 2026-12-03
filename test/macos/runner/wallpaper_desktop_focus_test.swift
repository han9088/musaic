import Cocoa

@main
struct WallpaperDesktopFocusTest {
  static func main() {
    let finder: pid_t = 42
    let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
    func window(_ pid: pid_t, _ bounds: CGRect, level: Int = 0) -> [CFString: Any] {
      [kCGWindowOwnerPID: pid, kCGWindowLayer: level, kCGWindowBounds: bounds.dictionaryRepresentation]
    }
    let editor = window(99, screen)
    let browser = window(finder, screen.insetBy(dx: 180, dy: 60))
    let parked = window(finder, CGRect(x: 1458, y: 45, width: 1398, height: 923))
    let menu = window(finder, screen, level: Int(CGWindowLevelForKey(.popUpMenuWindow)))
    func accepts(_ windows: [[CFString: Any]], _ focus: Bool? = nil) -> Bool {
      WallpaperDesktopFocus.allowsInput(windows: windows, foregroundPID: finder,
        displays: [screen], focusedDesktop: focus)
    }
    precondition(accepts([editor, parked]), "A background window and a parked Finder window blocked desktop navigation")
    precondition(accepts([browser], true), "The desktop has keyboard focus")
    precondition(!accepts([browser]), "A Finder browser must retain its keys")
    precondition(!accepts([], false), "A focused editor must retain its keys")
    precondition(!accepts([menu], true), "An open menu must retain its keys")
    print("Desktop window and keyboard focus checks passed")
  }
}
