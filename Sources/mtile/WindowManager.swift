import AppKit
import ApplicationServices

final class WindowManager {
    private(set) var config: Config
    private var layoutKind: LayoutKind
    private var target: DisplayInfo

    private var observers: [pid_t: AppObserver] = [:]
    private var pendingRetile: DispatchWorkItem?

    /// Random per-window size weights. nil = even distribution.
    private var randomWeights: [Double]?
    /// Shuffled window order (which window goes into which tile). nil = geometry order.
    private var randomOrder: [AXUIElement]?
    private let defaultMasterRatio: Double

    /// When true, tiling is suspended (windows are left alone).
    private var paused = false
    /// Windows explicitly excluded from tiling (float freely).
    private var floating: [AXUIElement] = []

    /// Fired after each successful tile — used by the menu bar to animate its icon.
    var onActivity: (() -> Void)?
    /// Fired after config.json is reloaded from disk (external edit).
    var onConfigReloaded: (() -> Void)?

    // MARK: drag-to-swap state
    /// Windows and the frames they were last tiled into, in slot order.
    private var lastTiled: [(window: AXUIElement, frame: CGRect)] = []
    private struct DragState {
        let window: AXUIElement
        let slot: Int
        /// The window's frame when the button went down. Moves and resizes are
        /// measured from here, not from the tile: apps may sit slightly off
        /// their tile (Terminal snaps to its character grid, others clamp).
        let start: CGRect
        var moving = false
        var lastPoll: TimeInterval = 0
    }
    private var drag: DragState?
    /// A retile was requested while a window was held; run it on mouse-up.
    private var retileDeferred = false
    private var mouseMonitor: MouseMonitor?
    private let dropHighlight = DropHighlight()

    private var pendingSave: DispatchWorkItem?
    private var configWatch: DispatchSourceFileSystemObject?
    private var configFD: Int32 = -1

    init(config: Config, target: DisplayInfo) {
        self.config = config
        self.target = target
        self.layoutKind = LayoutKind(rawValue: config.layout) ?? .masterStack
        self.defaultMasterRatio = config.masterRatio
    }

    var targetName: String { target.name }
    var targetUUID: String { target.uuid }
    var currentLayout: LayoutKind { layoutKind }
    var gap: Double { config.gap }
    var outerPadding: Double { config.outerPadding }
    var masterRatio: Double { config.masterRatio }
    var isPaused: Bool { paused }
    var menuIcon: String { config.menuIcon ?? "rectangle.split.3x1" }

    // MARK: - settings mutators (used by the menu bar UI)

    func setLayout(_ kind: LayoutKind) {
        layoutKind = kind
        config.layout = kind.rawValue
        persistSoon()
        retileNow()
    }

    func setGap(_ value: Double) {
        config.gap = max(0, value)
        persistSoon()
        retileNow()
    }

    func setOuterPadding(_ value: Double) {
        config.outerPadding = max(0, value)
        persistSoon()
        retileNow()
    }

    func setMasterRatio(_ value: Double) {
        config.masterRatio = min(0.85, max(0.15, value))
        persistSoon()
        retileNow()
    }

    func setTargetDisplay(uuid: String) {
        config.targetDisplayUUID = uuid
        persistSoon()
        refreshTarget()
        retileNow()
    }

    func setMenuIcon(_ name: String) {
        config.menuIcon = name
        persistSoon()
    }

    var customIconPath: String? { config.customIconPath }

    /// Copy an image into mtile's config dir and select it as the menu-bar icon.
    @discardableResult
    func setCustomIcon(fromFile url: URL) -> Bool {
        let dir = Config.defaultPath.deletingLastPathComponent()   // ~/.config/mtile
        let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension
        let dest = dir.appendingPathComponent("icon.\(ext)")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: url, to: dest)
            config.customIconPath = dest.path
            config.menuIcon = "custom"
            persistSoon()
            log("imported custom icon: \(dest.path)")
            return true
        } catch {
            log("failed to import icon: \(error)")
            return false
        }
    }

    /// Add/remove an app (bundle id or name) from the ignore list.
    func toggleIgnored(app token: String) {
        if let idx = config.ignoredApps.firstIndex(where: { $0.caseInsensitiveCompare(token) == .orderedSame }) {
            config.ignoredApps.remove(at: idx)
        } else {
            config.ignoredApps.append(token)
        }
        persistSoon()
        retileNow()
    }

    /// Running regular apps with their ignore state, for the menu.
    func runningAppChoices() -> [(name: String, token: String, ignored: Bool)] {
        var seen = Set<String>()
        return regularApps().compactMap { app -> (String, String, Bool)? in
            guard let name = app.localizedName else { return nil }
            let token = app.bundleIdentifier ?? name
            guard seen.insert(token).inserted else { return nil }
            return (name, token, isIgnored(app))
        }
        .sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
        .map { (name: $0.0, token: $0.1, ignored: $0.2) }
    }

    /// Persist the current in-memory settings to config.json.
    @discardableResult
    func saveConfig() -> Bool {
        config.layout = layoutKind.rawValue
        do {
            try config.save()
            log("saved settings to \(Config.defaultPath.path)")
            return true
        } catch {
            log("failed to save config: \(error)")
            return false
        }
    }

    // MARK: - lifecycle

    func start() {
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(appLaunched(_:)),
                       name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        ws.addObserver(self, selector: #selector(appTerminated(_:)),
                       name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        ws.addObserver(self, selector: #selector(anyChange),
                       name: NSWorkspace.didActivateApplicationNotification, object: nil)

        for app in regularApps() {
            attachObserver(to: app.processIdentifier)
        }
        startWatchingConfig()
        mouseMonitor = MouseMonitor(
            down: { [weak self] p in self?.mouseDown(at: p) },
            dragged: { [weak self] p in self?.mouseDragged(at: p) },
            up: { [weak self] p in self?.mouseUp(at: p) })
        retileSoon()
    }

    // MARK: - drag a tile onto another tile to swap them

    var dragToSwap: Bool { config.dragSwapEnabled }

    func setDragToSwap(_ on: Bool) {
        config.dragToSwap = on
        persistSoon()
    }

    var skipSingleWindow: Bool { config.skipsSingleWindow }

    func setSkipSingleWindow(_ on: Bool) {
        config.skipSingleWindow = on
        persistSoon()
        retileNow()
    }

    private func mouseDown(at p: CGPoint) {
        drag = nil
        guard !paused, config.dragSwapEnabled, lastTiled.count > 1,
              let win = AX.window(at: p),
              let slot = lastTiled.firstIndex(where: { CFEqual($0.window, win) }),
              let pos = AX.position(of: win), let size = AX.size(of: win) else { return }
        drag = DragState(window: win, slot: slot, start: CGRect(origin: pos, size: size))
    }

    /// A drag whose mouse-up we never saw (e.g. swallowed by secure input)
    /// must not keep tiling deferred: drop it once the button is up again.
    @discardableResult
    private func clearStaleDrag() -> Bool {
        guard drag != nil, NSEvent.pressedMouseButtons & 1 == 0 else { return false }
        drag = nil
        dropHighlight.hide()
        return true
    }

    private func mouseDragged(at p: CGPoint) {
        if clearStaleDrag() { flushDeferredRetile(); return }
        guard var d = drag else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - d.lastPoll > 1.0 / 30 else { return }   // AX calls are IPC: throttle
        d.lastPoll = now
        if !d.moving {
            switch dragKind(d) {
            case .moved: d.moving = true
            case .resized: drag = nil; dropHighlight.hide(); flushDeferredRetile(); return
            case .none: break
            }
        }
        drag = d
        guard d.moving else { return }
        if let target = slot(at: p), target != d.slot {
            dropHighlight.show(lastTiled[target].frame)
        } else {
            dropHighlight.hide()
        }
    }

    private func mouseUp(at p: CGPoint) {
        dropHighlight.hide()
        guard let d = drag else { flushDeferredRetile(); return }
        drag = nil
        guard d.moving || dragKind(d) == .moved else { flushDeferredRetile(); return }

        if let target = slot(at: p), target != d.slot {
            var order = lastTiled.map { $0.window }
            order.swapAt(d.slot, target)
            randomOrder = order
            log("swapped tile \(d.slot + 1) ↔ \(target + 1)")
        }
        // Swap, or snap back into place when dropped outside any other tile.
        retileDeferred = false
        retileNow()
        AX.focus(d.window)
    }

    private enum DragKind { case none, moved, resized }

    /// Compare a held window's live frame against its frame at mouse-down.
    private func dragKind(_ d: DragState) -> DragKind {
        guard let pos = AX.position(of: d.window), let size = AX.size(of: d.window) else { return .none }
        if abs(size.width - d.start.width) > 4 || abs(size.height - d.start.height) > 4 { return .resized }
        if hypot(pos.x - d.start.minX, pos.y - d.start.minY) > 8 { return .moved }
        return .none
    }

    private func slot(at p: CGPoint) -> Int? {
        lastTiled.firstIndex { $0.frame.contains(p) }
    }

    private func flushDeferredRetile() {
        guard retileDeferred else { return }
        retileDeferred = false
        retileSoon()
    }

    // MARK: - hotkey actions

    func toggleLayout() {
        setLayout(layoutKind.next)
        log("layout -> \(layoutKind.rawValue)")
    }

    func adjustMasterRatio(by delta: Double) {
        setMasterRatio(config.masterRatio + delta)
    }

    /// Shuffle both window order (position) and sizes, then re-tile. Press
    /// repeatedly to cycle through arrangements until one looks right.
    func randomizeSizes() {
        let managed = managedWindows()
        guard !managed.isEmpty else { return }
        randomOrder = managed.shuffled()
        randomWeights = (0..<managed.count).map { _ in Double.random(in: 0.5...2.2) }
        if layoutKind == .masterStack {
            config.masterRatio = Double.random(in: 0.35...0.7)
        }
        log("randomized size + position for \(managed.count) window(s)")
        retileNow()
    }

    /// Drop randomization and return to even sizes in geometry order.
    func resetSizes() {
        randomWeights = nil
        randomOrder = nil
        config.masterRatio = defaultMasterRatio
        log("reset to even distribution")
        retileNow()
    }

    /// "Re-tile now": also lifts a pause, so tiling stays on afterwards.
    func resumeAndRetile() {
        if paused {
            paused = false
            log("tiling resumed")
        }
        retileNow()
    }

    /// Suspend/resume all tiling.
    func togglePause() {
        paused.toggle()
        log(paused ? "tiling paused" : "tiling resumed")
        if !paused { retileNow() }
    }

    /// Toggle whether the focused window floats (is excluded from tiling).
    func toggleFloatingFocused() {
        guard let win = AX.focusedWindow() else { log("no focused window"); return }
        if let idx = floating.firstIndex(where: { CFEqual($0, win) }) {
            floating.remove(at: idx)
            log("window un-floated")
        } else {
            floating.append(win)
            log("window floated (excluded from tiling)")
        }
        retileNow()
    }

    /// Move keyboard focus to the next (+1) / previous (-1) tiled window.
    func focusRelative(_ delta: Int) {
        let ordered = orderedManagedWindows()
        guard !ordered.isEmpty else { return }
        let idx = AX.focusedWindow().flatMap { c in ordered.firstIndex { CFEqual($0, c) } } ?? -1
        let n = ordered.count
        AX.focus(ordered[((idx + delta) % n + n) % n])
    }

    /// Promote the focused window to the master slot.
    func moveFocusedToMaster() {
        reorderFocused { ordered, i in
            var o = ordered
            o.insert(o.remove(at: i), at: 0)
            return o
        }
    }

    /// Swap the focused window with its next (+1) / previous (-1) neighbor.
    func swapFocused(_ delta: Int) {
        reorderFocused { ordered, i in
            var o = ordered
            let n = o.count
            o.swapAt(i, ((i + delta) % n + n) % n)
            return o
        }
    }

    private func reorderFocused(_ transform: ([AXUIElement], Int) -> [AXUIElement]) {
        let ordered = orderedManagedWindows()
        guard ordered.count > 1, let win = AX.focusedWindow(),
              let i = ordered.firstIndex(where: { CFEqual($0, win) }) else { return }
        randomOrder = transform(ordered, i)
        retileNow()
        AX.focus(win)
    }

    private func orderedManagedWindows() -> [AXUIElement] {
        applyRandomOrder(to: managedWindows())
    }

    /// Retile immediately. Called for deliberate user actions (Re-tile now,
    /// layout/gap changes, swaps…), so it runs once even while paused; pause
    /// only stops the automatic re-tiling driven by window events.
    func retileNow() {
        pendingRetile?.cancel()
        retile(force: true)
    }

    /// Re-read which display our UUID currently maps to (handles unplug/replug).
    func refreshTarget() {
        if let t = Display.resolveTarget(config) { target = t }
    }

    // MARK: - persistence (auto-save + external reload)

    /// Debounced auto-save of deliberate settings changes to config.json.
    private func persistSoon() {
        pendingSave?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            do {
                try self.config.save()
                if self.configWatch == nil { self.startWatchingConfig() }  // file now exists
            } catch {
                log("auto-save failed: \(error)")
            }
        }
        pendingSave = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    /// Start watching config.json if that is not already happening — e.g. the
    /// file was only just created by "設定ファイルを開く".
    func ensureWatchingConfig() {
        if configWatch == nil { startWatchingConfig() }
    }

    /// Watch config.json so external edits (e.g. via "設定ファイルを開く") apply live.
    func startWatchingConfig() {
        let path = Config.defaultPath.path
        guard FileManager.default.fileExists(atPath: path) else { return }
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }
        configFD = fd
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .delete, .rename, .extend], queue: .main)
        src.setEventHandler { [weak self] in self?.handleConfigFileEvent() }
        src.setCancelHandler { [weak self] in
            if let fd = self?.configFD, fd >= 0 { close(fd) }
            self?.configFD = -1
        }
        src.resume()
        configWatch = src
    }

    private func handleConfigFileEvent() {
        reloadConfigFromDisk()
        // Editors often replace the file (rename), so re-arm the watch on a fresh fd.
        configWatch?.cancel()
        configWatch = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.startWatchingConfig()
        }
    }

    private func reloadConfigFromDisk() {
        let (disk, ok) = Config.load()
        guard ok, disk != config else { return }   // ignore our own writes / transient deletes
        config = disk
        layoutKind = LayoutKind(rawValue: disk.layout) ?? layoutKind
        refreshTarget()
        onConfigReloaded?()
        retileNow()
        log("reloaded config from disk")
    }

    // MARK: - core

    private func retile(force: Bool = false) {
        guard force || !paused else { return }
        // Clicking a window activates its app, which requests a retile; moving
        // windows under a held mouse would fight the user's drag.
        clearStaleDrag()
        if drag != nil {
            retileDeferred = true
            return
        }
        refreshTarget()
        let managed = managedWindows()
        guard !managed.isEmpty else { lastTiled = []; return }

        // A lone window is left exactly as the user placed it. Tiling one
        // window only ever means blowing it up to fill the whole display,
        // which is rarely what is wanted — and it fights with manually sized
        // windows every time the second one is closed.
        if managed.count == 1, config.skipsSingleWindow {
            lastTiled = []
            return
        }

        let ordered = applyRandomOrder(to: managed)
        let weights = (randomWeights?.count == ordered.count) ? randomWeights : nil

        let frames = Layout.frames(
            kind: layoutKind,
            count: ordered.count,
            area: config.avoidsDockAndMenuBar ? target.visibleBounds : target.bounds,
            gap: CGFloat(config.gap),
            outerPadding: CGFloat(config.outerPadding),
            masterRatio: CGFloat(config.masterRatio),
            weights: weights
        )

        for (window, frame) in zip(ordered, frames) {
            AX.setFrame(window, frame)
        }
        lastTiled = zip(ordered, frames).map { (window: $0, frame: $1) }
        log("tiled \(ordered.count) window(s) on \(target.name) [\(layoutKind.rawValue)]")
        onActivity?()
    }

    /// Keep the shuffled order stable across normal re-tiles: preserve stored
    /// order for windows still present, append any new windows at the end.
    private func applyRandomOrder(to managed: [AXUIElement]) -> [AXUIElement] {
        guard let order = randomOrder else { return managed }
        let kept = order.filter { w in managed.contains { CFEqual($0, w) } }
        let extras = managed.filter { w in !kept.contains { CFEqual($0, w) } }
        return kept + extras
    }

    /// Standard, non-minimized windows whose center is on the target display,
    /// excluding ignored apps. Sorted top-left → bottom-right for stable ordering.
    private func managedWindows() -> [AXUIElement] {
        var result: [(AXUIElement, CGPoint)] = []
        for app in regularApps() {
            if isIgnored(app) { continue }
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            for window in AX.windows(of: axApp) {
                guard AX.isStandard(window), !AX.isMinimized(window),
                      !floating.contains(where: { CFEqual($0, window) }),
                      let pos = AX.position(of: window),
                      let size = AX.size(of: window) else { continue }
                let center = CGPoint(x: pos.x + size.width / 2, y: pos.y + size.height / 2)
                if target.bounds.contains(center) {
                    result.append((window, pos))
                }
            }
        }
        result.sort { a, b in
            if abs(a.1.y - b.1.y) > 20 { return a.1.y < b.1.y }
            return a.1.x < b.1.x
        }
        return result.map { $0.0 }
    }

    private func regularApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
    }

    private func isIgnored(_ app: NSRunningApplication) -> Bool {
        for id in config.ignoredApps {
            if app.bundleIdentifier?.caseInsensitiveCompare(id) == .orderedSame { return true }
            if app.localizedName?.caseInsensitiveCompare(id) == .orderedSame { return true }
        }
        return false
    }

    // MARK: - observers / debounce

    private func attachObserver(to pid: pid_t) {
        guard observers[pid] == nil else { return }
        if let obs = AppObserver(pid: pid, onChange: { [weak self] in self?.retileSoon() }) {
            observers[pid] = obs
        }
    }

    private func retileSoon() {
        pendingRetile?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.retile() }
        pendingRetile = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: item)
    }

    @objc private func appLaunched(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        // Give the app a moment to create its first window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.attachObserver(to: app.processIdentifier)
            self?.retileSoon()
        }
    }

    @objc private func appTerminated(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        observers[app.processIdentifier] = nil
        retileSoon()
    }

    @objc private func anyChange() { retileSoon() }
}

/// Observes one application's window lifecycle via the AX API.
final class AppObserver {
    private let onChange: () -> Void
    private var observer: AXObserver?
    private let element: AXUIElement

    private static let notifications: [String] = [
        kAXWindowCreatedNotification as String,
        kAXUIElementDestroyedNotification as String,
        kAXFocusedWindowChangedNotification as String,
        kAXWindowMiniaturizedNotification as String,
        kAXWindowDeminiaturizedNotification as String,
        kAXApplicationHiddenNotification as String,
        kAXApplicationShownNotification as String
    ]

    init?(pid: pid_t, onChange: @escaping () -> Void) {
        self.onChange = onChange
        self.element = AXUIElementCreateApplication(pid)

        var obs: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon = refcon else { return }
            let me = Unmanaged<AppObserver>.fromOpaque(refcon).takeUnretainedValue()
            me.onChange()
        }
        guard AXObserverCreate(pid, callback, &obs) == .success, let obs else { return nil }
        self.observer = obs

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for name in Self.notifications {
            AXObserverAddNotification(obs, element, name as CFString, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(obs), .defaultMode)
    }

    deinit {
        if let obs = observer {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(obs), .defaultMode)
        }
    }
}

func log(_ message: String) {
    let ts = ISO8601DateFormatter().string(from: Date())
    FileHandle.standardError.write(Data("[\(ts)] \(message)\n".utf8))
}
