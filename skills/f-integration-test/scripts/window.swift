// Finds an app's window, or clicks in it. Coordinates are window pixels, as in a
// screenshot of that window. Used by native.sh.
//   window.swift bounds <pid>          prints: id x y width height (in points)
//   window.swift click <pid> <x> <y>
import AppKit

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(1)
}

let args = CommandLine.arguments
guard args.count >= 3, let pid = Int32(args[2]) else { fail("usage: window.swift bounds|click <pid> [x y]") }

// The largest normal window, so palettes and tooltips are not picked by mistake.
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
let found = windows.compactMap { w -> (id: Int, rect: CGRect)? in
    guard w["kCGWindowOwnerPID"] as? Int32 == pid, w["kCGWindowLayer"] as? Int == 0,
          let id = w["kCGWindowNumber"] as? Int, let bounds = w["kCGWindowBounds"] as? NSDictionary,
          let rect = CGRect(dictionaryRepresentation: bounds) else { return nil }
    return (id, rect)
}.max { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }
guard let window = found else { fail("No visible window for pid \(pid)") }

switch args[1] {
case "bounds":
    let r = window.rect
    print(window.id, Int(r.minX), Int(r.minY), Int(r.width), Int(r.height))
case "click":
    guard args.count == 5, let x = Double(args[3]), let y = Double(args[4]) else { fail("click needs <x> <y>") }
    guard AXIsProcessTrusted() else { fail("Clicking needs Accessibility permission for this terminal") }
    // Screenshots are in device pixels, events in points: use the scale of the window's display.
    var display = CGMainDisplayID(), count: UInt32 = 0
    CGGetDisplaysWithPoint(CGPoint(x: window.rect.midX, y: window.rect.midY), 1, &display, &count)
    let mode = CGDisplayCopyDisplayMode(display)
    let scale = mode.map { Double($0.pixelWidth) / Double($0.width) } ?? 1
    let point = CGPoint(x: window.rect.minX + x / scale, y: window.rect.minY + y / scale)
    guard window.rect.contains(point) else { fail("\(x),\(y) is outside the window") }
    NSRunningApplication(processIdentifier: pid)?.activate()
    usleep(300_000)
    for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(80_000)
    }
default:
    fail("unknown command \(args[1])")
}
