import AppKit
import CoreGraphics

struct DisplayInfo {
    let id: CGDirectDisplayID
    let uuid: String
    let bounds: CGRect      // global top-left-origin coordinates (matches the AX API)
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
            DisplayInfo(
                id: id,
                uuid: uuid(of: id) ?? "unknown",
                bounds: CGDisplayBounds(id),   // top-left origin, y down — same space as AX
                isMain: id == mainID,
                name: localizedName(for: id)
            )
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
        for screen in NSScreen.screens {
            let key = NSDeviceDescriptionKey("NSScreenNumber")
            if let num = screen.deviceDescription[key] as? NSNumber,
               num.uint32Value == id {
                return screen.localizedName
            }
        }
        return "Display \(id)"
    }
}
