import AppKit
import ApplicationServices

/// Watches left-mouse events system-wide so a tiled window can be dragged by
/// its title bar and dropped onto another tile to swap places.
///
/// Global monitors only see events aimed at *other* apps, so a local monitor
/// is installed as well (clicks on mtile's own menu-bar item).
final class MouseMonitor {
    private var tokens: [Any] = []

    init(down: @escaping (CGPoint) -> Void,
         dragged: @escaping (CGPoint) -> Void,
         up: @escaping (CGPoint) -> Void) {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        let handle: (NSEvent) -> Void = { event in
            // CGEvent locations are already in the AX coordinate space
            // (top-left origin of the primary display, y down). Use the
            // event's own location: monitors run asynchronously, and the
            // live cursor may already be elsewhere by the time we get here.
            guard let p = event.cgEvent?.location ?? CGEvent(source: nil)?.location else { return }
            switch event.type {
            case .leftMouseDown: down(p)
            case .leftMouseDragged: dragged(p)
            case .leftMouseUp: up(p)
            default: break
            }
        }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: handle) {
            tokens.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { handle($0); return $0 }) {
            tokens.append(l)
        }
    }

    deinit {
        tokens.forEach { NSEvent.removeMonitor($0) }
    }
}

/// Translucent rectangle drawn over the tile a dragged window would land in.
final class DropHighlight {
    private lazy var window: NSWindow = {
        let w = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.level = .floating
        w.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        w.isReleasedWhenClosed = false

        let view = NSView()
        view.wantsLayer = true
        view.layer?.cornerRadius = 10
        view.layer?.borderWidth = 3
        view.layer?.borderColor = NSColor.controlAccentColor.cgColor
        view.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
        w.contentView = view
        return w
    }()

    private var shownFrame: CGRect?

    /// Show over `axRect` (AX coordinates: top-left origin, y down).
    func show(_ axRect: CGRect) {
        guard shownFrame != axRect else { return }
        shownFrame = axRect
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let cocoa = CGRect(x: axRect.minX,
                           y: primaryHeight - axRect.maxY,
                           width: axRect.width,
                           height: axRect.height)
        window.setFrame(cocoa, display: true)
        window.orderFrontRegardless()
    }

    func hide() {
        guard shownFrame != nil else { return }
        shownFrame = nil
        window.orderOut(nil)
    }
}

extension AX {
    /// How long one AX query on the mouse path may block mtile's main thread.
    /// The default (~6 s) would freeze mtile on every click on a hung app.
    static let mouseTimeout: Float = 0.15

    /// The window under a point (AX coordinates), via the system-wide element.
    /// The returned window carries a short messaging timeout, so later
    /// position/size polls during the drag cannot stall either.
    static func window(at point: CGPoint) -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, mouseTimeout)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
              let element = hit else { return nil }
        // The timeout belongs to each element ref, not to the app: set it again.
        AXUIElementSetMessagingTimeout(element, mouseTimeout)

        var role: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success,
           (role as? String) == (kAXWindowRole as String) {
            return element
        }
        var win: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXWindowAttribute as CFString, &win) == .success,
              let w = win, CFGetTypeID(w) == AXUIElementGetTypeID() else { return nil }
        let window = w as! AXUIElement
        AXUIElementSetMessagingTimeout(window, mouseTimeout)
        return window
    }
}
