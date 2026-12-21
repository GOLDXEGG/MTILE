import AppKit
import ApplicationServices
import Foundation

// Thin, Swift-friendly wrappers over the C Accessibility API.
enum AX {

    /// The currently focused window of the frontmost app, if any.
    static func focusedWindow() -> AXUIElement? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var win: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &win) == .success,
              let w = win, CFGetTypeID(w) == AXUIElementGetTypeID() else { return nil }
        return (w as! AXUIElement)
    }

    static func pid(of window: AXUIElement) -> pid_t {
        var pid: pid_t = 0
        AXUIElementGetPid(window, &pid)
        return pid
    }

    /// Raise, focus, and activate the owning app of a window.
    static func focus(_ window: AXUIElement) {
        NSRunningApplication(processIdentifier: pid(of: window))?.activate(options: [])
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(window, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    }

    /// Prompt (if needed) and return whether this process is trusted for the AX API.
    static func ensureTrusted(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options: CFDictionary = [key: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Block until this process is trusted for the AX API.
    ///
    /// The system prompt is shown at most once per process: exiting and letting
    /// launchd respawn us would put one dialog on screen per restart, so we stay
    /// alive and poll silently instead (`AXIsProcessTrusted()` never prompts).
    static func waitUntilTrusted(pollInterval: TimeInterval = 2) {
        // After a re-exec (below) the user has already seen the prompt.
        let reexeced = ProcessInfo.processInfo.environment[reexecEnv] != nil
        unsetenv(reexecEnv)
        if ensureTrusted(prompt: !reexeced) { return }
        if reexeced {
            log("Still no Accessibility permission after the list changed — waiting.")
            waitForTrustChange(pollInterval: pollInterval)
            return
        }

        // Inside an .app, point at the bundle — that is what System Settings
        // wants dropped on it, not the executable buried in Contents/MacOS.
        // Not argv[0] either: launched through PATH the shell passes a bare
        // "mtile", which would resolve against the CWD and reveal nothing.
        let binary = (Bundle.main.bundleIdentifier != nil
            ? Bundle.main.bundleURL
            : URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0]))
            .resolvingSymlinksInPath()
        log("Accessibility permission is required.")
        log("System Settings → Privacy & Security → Accessibility: switch on \"mtile\".")
        log("If it is not listed, drag this file into the list: \(binary.path)")
        log("Waiting for permission — mtile starts automatically once it is granted.")

        // /opt/homebrew/bin is invisible in the file picker, so hand the user
        // both halves of the task: the right settings pane, and the binary
        // already selected in Finder for drag & drop.
        openAccessibilitySettings()
        NSWorkspace.shared.activateFileViewerSelecting([binary])

        waitForTrustChange(pollInterval: pollInterval)
    }

    private static let reexecEnv = "MTILE_AX_REEXEC"

    /// Poll for the grant, and react to the system's "accessibility list
    /// changed" broadcast. A process that started untrusted does not always see
    /// a later grant (AXIsProcessTrusted keeps answering false until restart),
    /// so on that broadcast we re-exec ourselves: same pid, so launchd keeps
    /// tracking us, and a fresh process that reads the new TCC state.
    private static func waitForTrustChange(pollInterval: TimeInterval) {
        var listChanged = false
        let token = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: nil
        ) { _ in listChanged = true }
        defer { DistributedNotificationCenter.default().removeObserver(token) }

        while !AXIsProcessTrusted() {
            // Run the loop (not sleep) so the distributed notification arrives.
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(pollInterval))
            if listChanged {
                listChanged = false
                // TCC writes the change a moment after the broadcast.
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(1))
                if AXIsProcessTrusted() { break }
                reexec()
            }
        }
        log("Accessibility permission granted.")
    }

    private static func reexec() {
        guard let exe = Bundle.main.executablePath else { return }
        log("Accessibility list changed — restarting to pick up the new permission.")
        setenv(reexecEnv, "1", 1)
        var argv: [UnsafeMutablePointer<CChar>?] = CommandLine.arguments.map { strdup($0) }
        argv.append(nil)
        execv(exe, argv)
        // Only reached if execv failed: keep waiting in this process.
        unsetenv(reexecEnv)
        log("re-exec failed (errno \(errno)); still waiting for permission.")
    }

    private static func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    /// All windows belonging to an application element.
    static func windows(of app: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let array = value as? [AXUIElement] else { return [] }
        return array
    }

    static func position(of window: AXUIElement) -> CGPoint? {
        guard let ref = copyValue(window, kAXPositionAttribute),
              CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        AXValueGetValue((ref as! AXValue), .cgPoint, &point)
        return point
    }

    static func size(of window: AXUIElement) -> CGSize? {
        guard let ref = copyValue(window, kAXSizeAttribute),
              CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        AXValueGetValue((ref as! AXValue), .cgSize, &size)
        return size
    }

    static func setPosition(_ window: AXUIElement, _ point: CGPoint) {
        var p = point
        if let v = AXValueCreate(.cgPoint, &p) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, v)
        }
    }

    static func setSize(_ window: AXUIElement, _ size: CGSize) {
        var s = size
        if let v = AXValueCreate(.cgSize, &s) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, v)
        }
    }

    static func setFrame(_ window: AXUIElement, _ rect: CGRect) {
        // Set size first, then position; some apps clamp against the old frame otherwise.
        setSize(window, rect.size)
        setPosition(window, rect.origin)
        setSize(window, rect.size)
    }

    static func isMinimized(_ window: AXUIElement) -> Bool {
        boolValue(window, kAXMinimizedAttribute) ?? false
    }

    /// A "real", user-tileable window: standard subrole with a title bar.
    static func isStandard(_ window: AXUIElement) -> Bool {
        stringValue(window, kAXSubroleAttribute) == (kAXStandardWindowSubrole as String)
    }

    // MARK: - low-level helpers

    private static func copyValue(_ element: AXUIElement, _ attr: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &value) == .success else { return nil }
        return value
    }

    private static func stringValue(_ element: AXUIElement, _ attr: String) -> String? {
        copyValue(element, attr) as? String
    }

    private static func boolValue(_ element: AXUIElement, _ attr: String) -> Bool? {
        copyValue(element, attr) as? Bool
    }
}
