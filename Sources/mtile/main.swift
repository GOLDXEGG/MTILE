import AppKit

// MARK: - subcommands

let args = CommandLine.arguments

if args.contains("list-displays") {
    print("Connected displays:\n")
    for d in Display.all() {
        let mainTag = d.isMain ? "  (main)" : ""
        print("  \(d.name)\(mainTag)")
        print("    uuid:   \(d.uuid)")
        print("    bounds: \(Int(d.bounds.width))x\(Int(d.bounds.height)) @ (\(Int(d.bounds.minX)),\(Int(d.bounds.minY)))")
        print("")
    }
    print("Put the UUID of the display you want to manage into targetDisplayUUID in:")
    print("  \(Config.defaultPath.path)")
    exit(0)
}

if args.contains("init-config") {
    do {
        try Config.writeDefault()
        print("Wrote default config to \(Config.defaultPath.path)")
    } catch {
        print("Failed to write config: \(error)")
        exit(1)
    }
    exit(0)
}

if args.contains("--help") || args.contains("-h") {
    print("""
    mtile — a minimal per-display tiling window manager (PoC)

    Usage:
      mtile                 Run the window manager
      mtile list-displays   Print displays and their UUIDs
      mtile init-config     Write a default config file
      mtile --help          Show this help

    Config: \(Config.defaultPath.path)

    Hotkeys (while running):
      Cmd+Alt+R          Re-tile now (also resumes tiling if paused)
      Cmd+Alt+1 / 2 / 3  Set layout (master-stack / bsp / grid)
      Cmd+Alt+H / L      Shrink / grow master column
      Cmd+Alt+G          Randomize window sizes AND positions (press again for a new mix)
      Cmd+Alt+E          Reset to even sizes / geometry order
      Cmd+Alt+J / K      Focus next / previous window
      Cmd+Alt+Shift+J/K  Swap focused window with next / previous
      Cmd+Alt+Return     Promote focused window to master
      Cmd+Alt+F          Float / un-float the focused window
      Cmd+Alt+P          Pause / resume automatic tiling

    Mouse:
      Drag a tiled window by its title bar onto another tile to swap them.
      Dropping it anywhere else snaps it back into its tile.
    """)
    exit(0)
}

// MARK: - run the window manager

let (config, loadedFromDisk) = Config.load()
if !loadedFromDisk {
    log("no config found at \(Config.defaultPath.path) — using defaults (run 'mtile init-config' to create one)")
}

AX.waitUntilTrusted()

guard let target = Display.resolveTarget(config) else {
    log("Could not resolve a target display. Run 'mtile list-displays' and set targetDisplayUUID.")
    exit(1)
}

if config.targetDisplayUUID == nil {
    log("targetDisplayUUID not set — defaulting to main display: \(target.name)")
}
log("managing: \(target.name)  [\(target.uuid)]")

SingleInstance.killOthers()           // avoid double-launch: newest instance wins
usleep(150_000)                       // let the old instance release its menu-bar item

let app = NSApplication.shared
app.setActivationPolicy(.accessory)   // no Dock icon, menu-bar-less background agent

let manager = WindowManager(config: config, target: target)
manager.start()

let menuBar = MenuBarController(manager: manager)   // menu-bar icon + dropdown

let hotkeys = HotkeyManager()
let mod = HotkeyManager.cmd | HotkeyManager.option
hotkeys.register(keyCode: Key.r, modifiers: mod) { manager.resumeAndRetile() }
hotkeys.register(keyCode: Key.h, modifiers: mod) { manager.adjustMasterRatio(by: -0.05) }
hotkeys.register(keyCode: Key.l, modifiers: mod) { manager.adjustMasterRatio(by: 0.05) }
hotkeys.register(keyCode: Key.g, modifiers: mod) { manager.randomizeSizes() }
hotkeys.register(keyCode: Key.e, modifiers: mod) { manager.resetSizes() }

// Direct layout selection
hotkeys.register(keyCode: Key.num1, modifiers: mod) { manager.setLayout(.masterStack) }
hotkeys.register(keyCode: Key.num2, modifiers: mod) { manager.setLayout(.bsp) }
hotkeys.register(keyCode: Key.num3, modifiers: mod) { manager.setLayout(.grid) }

// Keyboard window operations
let modShift = mod | HotkeyManager.shift
hotkeys.register(keyCode: Key.j, modifiers: mod) { manager.focusRelative(1) }
hotkeys.register(keyCode: Key.k, modifiers: mod) { manager.focusRelative(-1) }
hotkeys.register(keyCode: Key.j, modifiers: modShift) { manager.swapFocused(1) }
hotkeys.register(keyCode: Key.k, modifiers: modShift) { manager.swapFocused(-1) }
hotkeys.register(keyCode: Key.ret, modifiers: mod) { manager.moveFocusedToMaster() }
hotkeys.register(keyCode: Key.f, modifiers: mod) { manager.toggleFloatingFocused() }
hotkeys.register(keyCode: Key.p, modifiers: mod) { manager.togglePause() }

// A newer instance terminates us with SIGTERM (see SingleInstance). Exiting 0
// tells launchd that was an orderly shutdown, so KeepAlive does not respawn us
// into a fight with the instance that just replaced us.
signal(SIGTERM, SIG_IGN)
let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
termSource.setEventHandler {
    log("received SIGTERM — exiting")
    exit(0)
}
termSource.resume()

log("mtile running. Cmd+Alt+R re-tile, Cmd+Alt+J/K focus, Cmd+Alt+Return master, Cmd+Alt+F float, Cmd+Alt+P pause. Ctrl+C to quit.")
app.run()
