import Foundation

struct Config: Codable, Equatable {
    /// UUID of the display to manage. Get it from `mtile list-displays`.
    /// If nil/empty, mtile falls back to the main display.
    var targetDisplayUUID: String?

    /// "master-stack" or "bsp".
    var layout: String

    /// Gap between tiled windows, in points.
    var gap: Double

    /// Padding between the screen edge and the tiled area, in points.
    var outerPadding: Double

    /// Master column width as a fraction of the usable width (master-stack only).
    var masterRatio: Double

    /// Apps to never touch, by bundle id (e.g. "com.apple.systempreferences")
    /// or by localized name (e.g. "System Settings").
    var ignoredApps: [String]

    /// SF Symbol name or theme key for the menu-bar icon ("custom" = use an
    /// imported image at `customIconPath`). Optional for backward compatibility.
    var menuIcon: String?

    /// Path to an imported custom menu-bar image (used when menuIcon == "custom").
    var customIconPath: String?

    /// Keep tiled windows clear of the Dock and the menu bar. Optional so that
    /// configs written before this existed still decode; nil means enabled.
    var avoidDockAndMenuBar: Bool?

    var avoidsDockAndMenuBar: Bool { avoidDockAndMenuBar ?? true }

    /// Drag a tiled window onto another tile to swap them. nil means enabled.
    var dragToSwap: Bool?

    var dragSwapEnabled: Bool { dragToSwap ?? true }

    /// Leave a lone window alone instead of resizing it to fill the screen.
    /// nil means enabled.
    var skipSingleWindow: Bool?

    var skipsSingleWindow: Bool { skipSingleWindow ?? true }

    static let `default` = Config(
        targetDisplayUUID: nil,
        layout: "master-stack",
        gap: 8,
        outerPadding: 8,
        masterRatio: 0.55,
        ignoredApps: [
            "com.apple.systempreferences",
            "com.apple.finder"
        ],
        menuIcon: "rectangle.split.3x1",
        customIconPath: nil,
        avoidDockAndMenuBar: true,
        dragToSwap: true,
        skipSingleWindow: true
    )

    static var defaultPath: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/mtile/config.json")
    }

    static func load(from url: URL = defaultPath) -> (config: Config, loadedFromDisk: Bool) {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(Config.self, from: data) else {
            return (.default, false)
        }
        return (decoded, true)
    }

    /// Write the current defaults to disk so the user has something to edit.
    static func writeDefault(to url: URL = defaultPath) throws {
        try Config.default.save(to: url)
    }

    /// Persist this config to disk (pretty-printed JSON).
    func save(to url: URL = defaultPath) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url)
    }
}
