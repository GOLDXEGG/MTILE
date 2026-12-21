import AppKit
import ImageIO
import UniformTypeIdentifiers

/// A menu-bar icon "theme": one or more SF Symbol frames. Multiple frames +
/// interval > 0 makes it animate (RunCat-style).
struct IconTheme {
    let key: String
    let title: String
    let frames: [String]
    let interval: TimeInterval
}

/// A menu-bar (status bar) icon with a dropdown menu of mtile actions and settings.
final class MenuBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let manager: WindowManager

    private let gapPresets = [0, 4, 8, 12, 16, 24]
    private let paddingPresets = [0, 4, 8, 12, 16, 24]
    private let ratioPresets = [40, 50, 55, 60, 70]

    private let iconThemes: [IconTheme] = [
        IconTheme(key: "rectangle.split.3x1", title: "タイル", frames: ["rectangle.split.3x1"], interval: 0),
        IconTheme(key: "square.grid.2x2", title: "グリッド", frames: ["square.grid.2x2"], interval: 0),
        IconTheme(key: "macwindow", title: "ウィンドウ", frames: ["macwindow"], interval: 0),
        IconTheme(key: "menubar.rectangle", title: "バー", frames: ["menubar.rectangle"], interval: 0),
        IconTheme(key: "runner", title: "ランナー(動く)", frames: ["figure.walk", "figure.run"], interval: 0.45),
        IconTheme(key: "sparkles", title: "きらきら(動く)", frames: ["sparkle", "sparkles"], interval: 0.5),
    ]
    private var iconTimer: Timer?
    private var iconFrame = 0
    private var currentTheme: IconTheme?

    // Animated custom image (e.g. GIF) state.
    private var customFrames: [NSImage] = []
    private var customDurations: [TimeInterval] = []
    private var customFrameIdx = 0
    private var customAnimTimer: Timer?

    init(manager: WindowManager) {
        self.manager = manager
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        rebuild(menu)

        applyIcon(manager.menuIcon)
        manager.onActivity = { [weak self] in self?.iconTick() }
        manager.onConfigReloaded = { [weak self] in
            guard let self else { return }
            self.applyIcon(self.manager.menuIcon)
        }
    }

    // Refresh labels/checkmarks every time the menu opens.
    func menuNeedsUpdate(_ menu: NSMenu) { rebuild(menu) }

    private func rebuild(_ menu: NSMenu) {
        menu.removeAllItems()

        header(menu, "管理中: \(manager.targetName)")

        // Settings (submenus with live checkmarks)
        submenu(menu, "ディスプレイ", displayMenu())
        submenu(menu, "レイアウト: \(manager.currentLayout.rawValue)", layoutMenu())
        submenu(menu, "すき間: \(Int(manager.gap)) pt", intMenu(gapPresets, current: Int(manager.gap), #selector(pickGap(_:))))
        submenu(menu, "外側の余白: \(Int(manager.outerPadding)) pt", intMenu(paddingPresets, current: Int(manager.outerPadding), #selector(pickPadding(_:))))
        submenu(menu, "マスター比: \(Int(manager.masterRatio * 100))%", ratioMenu())
        submenu(menu, "アイコン", iconMenu())
        submenu(menu, "除外アプリ (チェック=除外)", ignoredAppsMenu())

        menu.addItem(.separator())

        // Actions
        add(menu, "サイズと位置をランダム", #selector(randomize), key: "g")
        add(menu, "均等・元の順に戻す", #selector(reset), key: "e")
        add(menu, "今すぐ再タイル", #selector(retile), key: "r")

        let pause = NSMenuItem(title: "タイリングを一時停止", action: #selector(togglePauseAction), keyEquivalent: "p")
        pause.keyEquivalentModifierMask = [.command, .option]
        pause.target = self
        pause.state = manager.isPaused ? .on : .off
        menu.addItem(pause)

        let dragSwap = NSMenuItem(title: "ドラッグでタイルを入れ替え", action: #selector(toggleDragSwap), keyEquivalent: "")
        dragSwap.target = self
        dragSwap.state = manager.dragToSwap ? .on : .off
        menu.addItem(dragSwap)

        let soloItem = NSMenuItem(title: "ウィンドウ1枚のときはタイルしない",
                                  action: #selector(toggleSkipSingleWindow), keyEquivalent: "")
        soloItem.target = self
        soloItem.state = manager.skipSingleWindow ? .on : .off
        menu.addItem(soloItem)

        menu.addItem(.separator())

        submenu(menu, "ショートカット一覧", shortcutsMenu())

        menu.addItem(.separator())

        let autosave = NSMenuItem(title: "設定は自動保存されます", action: nil, keyEquivalent: "")
        autosave.isEnabled = false
        menu.addItem(autosave)
        add(menu, "設定ファイルを開く…", #selector(openConfig), key: "")

        menu.addItem(.separator())

        let login = NSMenuItem(title: "ログイン時に自動起動", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = LoginItem.isEnabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "mtile を終了", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    // MARK: - submenu builders

    private func displayMenu() -> NSMenu {
        let m = NSMenu()
        for d in Display.all() {
            let title = d.name + (d.isMain ? " (main)" : "")
            let item = NSMenuItem(title: title, action: #selector(pickDisplay(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = d.uuid
            item.state = (d.uuid == manager.targetUUID) ? .on : .off
            m.addItem(item)
        }
        return m
    }

    private func layoutMenu() -> NSMenu {
        let m = NSMenu()
        for kind in [LayoutKind.masterStack, .bsp, .grid] {
            let item = NSMenuItem(title: kind.rawValue, action: #selector(pickLayout(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = kind.rawValue
            item.state = (kind == manager.currentLayout) ? .on : .off
            m.addItem(item)
        }
        return m
    }

    private func intMenu(_ values: [Int], current: Int, _ action: Selector) -> NSMenu {
        let m = NSMenu()
        for v in values {
            let item = NSMenuItem(title: "\(v) pt", action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = v
            item.state = (v == current) ? .on : .off
            m.addItem(item)
        }
        return m
    }

    private func ratioMenu() -> NSMenu {
        let m = NSMenu()
        let current = Int((manager.masterRatio * 100).rounded())
        for v in ratioPresets {
            let item = NSMenuItem(title: "\(v)%", action: #selector(pickRatio(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = v
            item.state = (v == current) ? .on : .off
            m.addItem(item)
        }
        return m
    }

    private func iconMenu() -> NSMenu {
        let m = NSMenu()
        let current = manager.menuIcon
        for t in iconThemes {
            let item = NSMenuItem(title: t.title, action: #selector(pickIcon(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = t.key
            item.state = (t.key == current) ? .on : .off
            if let img = NSImage(systemSymbolName: t.frames[0], accessibilityDescription: nil) {
                img.isTemplate = true
                item.image = img
            }
            m.addItem(item)
        }

        m.addItem(.separator())
        let customItem = NSMenuItem(title: "カスタム画像 / GIF", action: #selector(pickIcon(_:)), keyEquivalent: "")
        customItem.target = self
        customItem.representedObject = "custom"
        customItem.state = (current == "custom") ? .on : .off
        customItem.isEnabled = (manager.customIconPath != nil)   // enabled once one is imported
        m.addItem(customItem)

        let importItem = NSMenuItem(title: "画像をインポート…", action: #selector(importIcon), keyEquivalent: "")
        importItem.target = self
        m.addItem(importItem)
        return m
    }

    private func shortcutsMenu() -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false   // keep display-only rows readable (not greyed)
        for s in Shortcuts.all {
            let item = NSMenuItem(title: "\(s.keys)   \(s.action)", action: nil, keyEquivalent: "")
            item.isEnabled = true
            m.addItem(item)
        }
        return m
    }

    private func ignoredAppsMenu() -> NSMenu {
        let m = NSMenu()
        for app in manager.runningAppChoices() {
            let item = NSMenuItem(title: app.name, action: #selector(toggleIgnoredApp(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = app.token
            item.state = app.ignored ? .on : .off
            m.addItem(item)
        }
        if m.items.isEmpty { header(m, "(起動中のアプリなし)") }
        return m
    }

    // MARK: - icon animation

    private func applyIcon(_ key: String) {
        iconTimer?.invalidate()
        iconTimer = nil
        iconFrame = 0
        stopCustomAnimation()

        if key == "custom", let path = manager.customIconPath {
            currentTheme = nil
            // Animated (GIF / multi-frame) → play; otherwise draw a single frame.
            if let (frames, durations) = Self.loadAnimatedFrames(path: path), frames.count > 1 {
                startCustomAnimation(frames: frames, durations: durations)
            } else if let img = NSImage(contentsOfFile: path) {
                setCustomImage(img)
            }
            return
        }

        let theme = iconThemes.first { $0.key == key } ?? iconThemes[0]
        currentTheme = theme
        setSymbol(theme.frames[0])
        guard theme.frames.count > 1, theme.interval > 0 else { return }
        iconTimer = Timer.scheduledTimer(withTimeInterval: theme.interval, repeats: true) { [weak self] _ in
            guard let self, let t = self.currentTheme else { return }
            self.iconFrame = (self.iconFrame + 1) % t.frames.count
            self.setSymbol(t.frames[self.iconFrame])
        }
    }

    /// Draw an imported image at menu-bar height, preserving aspect and color.
    private func setCustomImage(_ image: NSImage) {
        statusItem.button?.image = resizeToBar(image)
        statusItem.button?.title = ""
    }

    private func resizeToBar(_ image: NSImage) -> NSImage {
        let h: CGFloat = 18
        let w = image.size.height > 0 ? h * (image.size.width / image.size.height) : h
        let resized = NSImage(size: NSSize(width: w, height: h))
        resized.lockFocus()
        image.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
        resized.unlockFocus()
        resized.isTemplate = false
        return resized
    }

    // MARK: - animated custom image (GIF)

    /// Extract frames + per-frame durations from an animated image file (GIF, etc.).
    private static func loadAnimatedFrames(path: String) -> (frames: [NSImage], durations: [TimeInterval])? {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let src = CGImageSourceCreateWithURL(url, nil) else { return nil }
        let count = CGImageSourceGetCount(src)
        guard count > 1 else { return nil }   // static image
        var frames: [NSImage] = []
        var durations: [TimeInterval] = []
        for i in 0..<count {
            guard let cg = CGImageSourceCreateImageAtIndex(src, i, nil) else { continue }
            frames.append(NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)))
            durations.append(gifFrameDuration(src, i))
        }
        return frames.isEmpty ? nil : (frames, durations)
    }

    private static func gifFrameDuration(_ src: CGImageSource, _ index: Int) -> TimeInterval {
        guard let props = CGImageSourceCopyPropertiesAtIndex(src, index, nil) as? [CFString: Any],
              let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] else { return 0.1 }
        let unclamped = gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double
        let clamped = gif[kCGImagePropertyGIFDelayTime] as? Double
        let d = unclamped ?? clamped ?? 0.1
        return d < 0.02 ? 0.1 : d   // clamp absurdly fast frames
    }

    private func startCustomAnimation(frames: [NSImage], durations: [TimeInterval]) {
        customFrames = frames.map { resizeToBar($0) }
        customDurations = durations
        customFrameIdx = 0
        showCustomFrame(0)
        scheduleNextCustomFrame()
    }

    private func stopCustomAnimation() {
        customAnimTimer?.invalidate()
        customAnimTimer = nil
        customFrames = []
        customDurations = []
        customFrameIdx = 0
    }

    private func showCustomFrame(_ i: Int) {
        guard i < customFrames.count else { return }
        statusItem.button?.image = customFrames[i]
        statusItem.button?.title = ""
    }

    private func scheduleNextCustomFrame() {
        guard !customFrames.isEmpty else { return }
        let d = max(0.03, customDurations[customFrameIdx])
        customAnimTimer = Timer.scheduledTimer(withTimeInterval: d, repeats: false) { [weak self] _ in
            guard let self, !self.customFrames.isEmpty else { return }
            self.customFrameIdx = (self.customFrameIdx + 1) % self.customFrames.count
            self.showCustomFrame(self.customFrameIdx)
            self.scheduleNextCustomFrame()
        }
    }

    private func setSymbol(_ name: String) {
        guard let button = statusItem.button else { return }
        if let img = NSImage(systemSymbolName: name, accessibilityDescription: "mtile") {
            img.isTemplate = true
            button.image = img
            button.title = ""
        } else {
            button.image = nil
            button.title = "▦"
        }
    }

    /// Advance an animated icon one frame on tiling activity (a little "step").
    private func iconTick() {
        guard let t = currentTheme, t.frames.count > 1 else { return }
        iconFrame = (iconFrame + 1) % t.frames.count
        setSymbol(t.frames[iconFrame])
    }

    // MARK: - menu helpers

    private func header(_ menu: NSMenu, _ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    private func submenu(_ menu: NSMenu, _ title: String, _ sub: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = sub
        menu.addItem(item)
    }

    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, key: String) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        if !key.isEmpty { item.keyEquivalentModifierMask = [.command, .option] }
        item.target = self
        menu.addItem(item)
    }

    // MARK: - actions

    @objc private func toggleLayout() { manager.toggleLayout() }
    @objc private func randomize() { manager.randomizeSizes() }
    @objc private func reset() { manager.resetSizes() }
    @objc private func retile() { manager.resumeAndRetile() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func saveConfig() { manager.saveConfig() }
    @objc private func toggleLogin() { LoginItem.setEnabled(!LoginItem.isEnabled) }
    @objc private func togglePauseAction() { manager.togglePause() }
    @objc private func toggleDragSwap() { manager.setDragToSwap(!manager.dragToSwap) }
    @objc private func toggleSkipSingleWindow() { manager.setSkipSingleWindow(!manager.skipSingleWindow) }

    @objc private func pickIcon(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        manager.setMenuIcon(key)
        applyIcon(key)
    }

    @objc private func toggleIgnoredApp(_ sender: NSMenuItem) {
        if let token = sender.representedObject as? String { manager.toggleIgnored(app: token) }
    }

    @objc private func importIcon() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .gif, .tiff, .pdf, .image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "メニューバーに使う画像を選択(PNG・透過推奨、GIF はアニメ再生)"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if manager.setCustomIcon(fromFile: url) {
            applyIcon("custom")
        }
    }

    @objc private func pickDisplay(_ sender: NSMenuItem) {
        if let uuid = sender.representedObject as? String { manager.setTargetDisplay(uuid: uuid) }
    }
    @objc private func pickLayout(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let kind = LayoutKind(rawValue: raw) {
            manager.setLayout(kind)
        }
    }
    @objc private func pickGap(_ sender: NSMenuItem) {
        if let v = sender.representedObject as? Int { manager.setGap(Double(v)) }
    }
    @objc private func pickPadding(_ sender: NSMenuItem) {
        if let v = sender.representedObject as? Int { manager.setOuterPadding(Double(v)) }
    }
    @objc private func pickRatio(_ sender: NSMenuItem) {
        if let v = sender.representedObject as? Int { manager.setMasterRatio(Double(v) / 100.0) }
    }

    @objc private func openConfig() {
        let path = Config.defaultPath
        if !FileManager.default.fileExists(atPath: path.path) {
            // Write what is in effect now, not the stock defaults, so opening
            // the file does not silently revert settings changed this session.
            if !manager.saveConfig() { try? Config.writeDefault() }
        }
        manager.ensureWatchingConfig()   // edits to a just-created file must apply too
        NSWorkspace.shared.open(path)
    }
}
