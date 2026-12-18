import AppKit
import Carbon

// Decode only the approved wire formats. Never pass arbitrary viewer JSON to the private input adapter.
struct InternetInputGate {
    let granted: Bool
    let ready: Bool
    let unlocked: Bool
    let accessible: Bool
    let secure: Bool
    var enabled: Bool { granted && ready && unlocked && accessible && !secure }

    func decode(_ bytes: Data, reliable: Bool) -> BinaryInputFrame? {
        guard enabled, let frame = BinaryInputFrame.decode(bytes) else { return nil }
        switch frame {
        case .mouseMove: break
        case .wheel(_, _, _, _, _, let dx, let dy):
            guard reliable, abs(dx) < 100000, abs(dy) < 100000 else { return nil }
        case .mouseButton(_, _, let button, _, _, _):
            guard reliable && button <= 2 else { return nil }
        case .key(_, _, _, let code):
            guard reliable && code.utf8.count <= 32 else { return nil }
        }
        return frame
    }

    @MainActor
    static func targetsHost(_ frame: BinaryInputFrame, display: CGDirectDisplayID) -> Bool {
        let bounds = CGDisplayBounds(display)
        let point: CGPoint
        switch frame {
        case .mouseButton(_, _, _, let x, let y, _), .mouseMove(_, let x, let y, _),
             .wheel(_, _, true, let x, let y, _, _):
            point = CGPoint(x: bounds.minX + CGFloat(x) / 65535 * (bounds.width - 1),
                            y: bounds.minY + CGFloat(y) / 65535 * (bounds.height - 1))
        default:
            return NSApp.isActive
        }
        // Exclude menu bar and EasyRemote windows even though they are omitted from capture.
        if point.y - bounds.minY < max(32, NSStatusBar.system.thickness) { return true }
        let cocoa = NSPoint(x: point.x, y: CGDisplayBounds(CGMainDisplayID()).height - point.y)
        return NSApp.windows.contains { $0.isVisible && $0.frame.contains(cocoa) }
    }
}
