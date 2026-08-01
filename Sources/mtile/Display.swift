import AppKit
import CoreGraphics

struct DisplayInfo {
    let id: CGDirectDisplayID
    let uuid: String
    let bounds: CGRect          // global top-left-origin coordinates (matches the AX API)
    let visibleBounds: CGRect   // `bounds` minus the Dock and the menu bar
    let isMain: Bool
    let name: String
}

enum Display {

    /// UUID string for a display id, e.g. "XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX".
    static func uuid(of id: CGDirectDisplayID) -> String? {
        guard let cf = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, cf) as String
    }

    static func all() -> [DisplayInfo] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        guard count > 0 else { return [] }

        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)

        let mainID = CGMainDisplayID()
        return ids.map { id in
            let bounds = CGDisplayBounds(id)   // top-left origin, y down — same space as AX
            return DisplayInfo(
                id: id,
                uuid: uuid(of: id) ?? "unknown",
                bounds: bounds,
                visibleBounds: visibleBounds(for: id) ?? bounds,
                isMain: id == mainID,
                name: localizedName(for: id)
            )
        }
    }

    /// The display's usable area — `NSScreen.visibleFrame`, which excludes the
    /// Dock and the menu bar — converted into AX coordinates.
    ///
    /// AppKit is bottom-left origin with y up and the origin at the bottom-left
    /// of the primary screen; the AX API is top-left origin with y down. Tiling
    /// against the raw display bounds is what put windows underneath the Dock.
    private static func visibleBounds(for id: CGDirectDisplayID) -> CGRect? {
        guard let screen = nsScreen(for: id),
              let primary = NSScreen.screens.first else { return nil }
        let vf = screen.visibleFrame
        return CGRect(x: vf.minX,
                      y: primary.frame.maxY - vf.maxY,
                      width: vf.width,
                      height: vf.height)
    }

    private static func nsScreen(for id: CGDirectDisplayID) -> NSScreen? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return NSScreen.screens.first {
            ($0.deviceDescription[key] as? NSNumber)?.uint32Value == id
        }
    }

    /// Resolve the display the window manager should manage, per config.
    static func resolveTarget(_ config: Config) -> DisplayInfo? {
        let displays = all()
        if let wanted = config.targetDisplayUUID, !wanted.isEmpty {
            return displays.first { $0.uuid.caseInsensitiveCompare(wanted) == .orderedSame }
        }
        // No UUID configured: fall back to the main display.
        return displays.first { $0.isMain } ?? displays.first
    }

    private static func localizedName(for id: CGDirectDisplayID) -> String {
        nsScreen(for: id)?.localizedName ?? "Display \(id)"
    }
}
