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
