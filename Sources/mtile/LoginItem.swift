import Foundation

/// Toggles "launch at login" by writing/removing a LaunchAgent plist.
/// macOS loads ~/Library/LaunchAgents/*.plist at session start, so enabling
/// takes effect from the next login.
enum LoginItem {
    static let label = "com.mtile.agent"

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        enabled ? enable() : disable()
    }

    private static func enable() -> Bool {
        let exe = Bundle.main.executablePath ?? "/opt/homebrew/bin/mtile"
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [exe],
            "RunAtLoad": true,
            "KeepAlive": true,
            "ProcessType": "Interactive",
            "StandardOutPath": "/tmp/mtile.out.log",
            "StandardErrorPath": "/tmp/mtile.err.log",
        ]
        do {
            try FileManager.default.createDirectory(
                at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: plistURL)
            log("login item enabled (effective next login): \(exe)")
            return true
        } catch {
            log("failed to enable login item: \(error)")
            return false
        }
    }

    private static func disable() -> Bool {
        do {
            if FileManager.default.fileExists(atPath: plistURL.path) {
                try FileManager.default.removeItem(at: plistURL)
            }
            log("login item disabled")
            return true
        } catch {
            log("failed to disable login item: \(error)")
            return false
        }
    }
}
