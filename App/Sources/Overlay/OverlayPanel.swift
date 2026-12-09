import AppKit

/// Borderless, draggable, non-activating panel for the captions.
///
/// - Non-activating and never key or main: showing, hovering, or dragging it
///   never takes focus from the app you are using.
/// - Handles left-click drags directly in screen coordinates so the overlay can
///   detach from the notch, move across displays, and draw over the menu bar.
/// - Joins all Spaces, including full-screen ones, and stays put in Mission
///   Control.
/// - Level `.mainMenu + 3` (as boring.notch) so it can draw over the menu bar
///   around the notch.
///
/// See docs/DECISIONS.md, 0007.
final class OverlayPanel: NSPanel {
    /// Minimum pointer movement (in points) before a press becomes a drag, so
    /// an accidental click on the notch does not detach the overlay.
    private static let dragThreshold: CGFloat = 3

    var onDragStart: (() -> Void)?
    var onDragMove: ((CGFloat, CGFloat) -> Void)?
    var onDragEnd: (() -> Void)?
    var onContextMenu: ((NSEvent) -> Void)?

    private(set) var isDragging = false
    var isHovering = false
    private var pointerDownScreenPoint: NSPoint?

    static func make() -> OverlayPanel {
        let panel = OverlayPanel(
            contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.configure()
        return panel
    }

    private func configure() {
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        ignoresMouseEvents = false
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        isMovable = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // Keep full control over placement (including over the menu bar and notch).
        frameRect
    }

    override func orderOut(_ sender: Any?) {
        cancelDragIfNeeded()
        super.orderOut(sender)
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            pointerDownScreenPoint = NSEvent.mouseLocation
            isDragging = false
            return
        case .leftMouseDragged:
            guard let start = pointerDownScreenPoint else { return }
            let current = NSEvent.mouseLocation
            let deltaX = current.x - start.x
            let deltaY = current.y - start.y
            if !isDragging {
                guard hypot(deltaX, deltaY) >= Self.dragThreshold else { return }
                isDragging = true
                NSCursor.closedHand.set()
                onDragStart?()
            }
            onDragMove?(deltaX, deltaY)
            return
        case .leftMouseUp:
            let wasDragging = isDragging
            pointerDownScreenPoint = nil
            isDragging = false
            updateCursor()
            if wasDragging {
                onDragEnd?()
            }
            return
        case .rightMouseDown:
            if !isDragging {
                onContextMenu?(event)
            }
            return
        default:
            super.sendEvent(event)
        }
    }

    private func cancelDragIfNeeded() {
        let wasDragging = isDragging
        pointerDownScreenPoint = nil
        isDragging = false
        isHovering = false
        if wasDragging {
            NSCursor.arrow.set()
            onDragEnd?()
        }
    }

    func updateCursor() {
        if isDragging {
            NSCursor.closedHand.set()
        } else if isHovering {
            NSCursor.openHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }
}
