import AppKit
import LiveCaptionsCore
import Observation
import SwiftUI

/// State the overlay view renders.
@MainActor
@Observable
final class OverlayViewModel {
    var frame: CaptionFrame = .empty
    var style: OverlayStyle = .pill
    var metrics = OverlayMetrics()
    var displayOptions = OverlayDisplayOptions.standard
}

private struct OverlayRootView: View {
    let model: OverlayViewModel

    var body: some View {
        CaptionOverlayView(
            frame: model.frame,
            style: model.style,
            metrics: model.metrics,
            displayOptions: model.displayOptions
        )
    }
}

/// Hosting view that tracks hover even while another app is active so the
/// pointer shows a grab cursor over the non-activating overlay panel.
private final class OverlayHostingView<Content: View>: NSHostingView<Content> {
    var onHoverChanged: ((Bool) -> Void)?
    var onCursorUpdate: (() -> Void)?
    private var hoverTrackingArea: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    override func cursorUpdate(with event: NSEvent) {
        onCursorUpdate?()
    }
}

/// Shows caption snapshots in a panel at the notch of the menu-bar screen
/// (or as a pill on displays without a notch, near the bottom of the screen,
/// or wherever the user dragged it) and hides it when idle.
///
/// Layout and timing decisions come from `CaptionComposer` and
/// `OverlayPlacement` in Core; this class only drives AppKit.
@MainActor
final class NotchOverlayController: CaptionPresenter {
    private var composer = CaptionComposer()
    private let model = OverlayViewModel()
    private var panel: OverlayPanel?
    private var screenObserver: (any NSObjectProtocol)?
    private var displayOptionsObserver: (any NSObjectProtocol)?
    private var collapseTask: Task<Void, Never>?
    private var isShowing = false
    private var isDragging = false
    private var isContextMenuOpen = false
    private var dragBaseFrame: OverlayRect?
    private let clockStart = ContinuousClock.now

    /// Called when the user finishes dragging the overlay panel.
    var onDragCommitted: ((OverlayPlacement.DragResult) -> Void)?

    /// Called when the user chooses a preset position from the overlay's
    /// context menu.
    var onPresetSelected: ((OverlayPosition) -> Void)?

    /// Best effort only: sets `NSWindow.sharingType` to `.none`. Apple calls
    /// that a legacy constant and ScreenCaptureKit-based capture may ignore it
    /// (docs/research/ux-and-privacy.md, 1.4). Sharing a single window instead
    /// of the whole screen is the reliable way to keep captions private.
    var hidesFromScreenSharing = false {
        didSet { panel?.sharingType = hidesFromScreenSharing ? .none : .readOnly }
    }

    /// Caption text size (Settings).
    var fontSize: CaptionFontSize = .default {
        didSet {
            guard fontSize != oldValue else { return }
            model.metrics = OverlayMetrics(fontSize: fontSize)
            reposition()
        }
    }

    /// Top (notch) or bottom of the screen (Settings).
    var position: OverlayPosition = .default {
        didSet {
            guard position != oldValue else { return }
            reposition()
        }
    }

    /// Custom dragged centre in global screen coordinates, or `nil` to follow
    /// `position`.
    var customPosition: OverlayPoint? {
        didSet {
            guard customPosition != oldValue else { return }
            reposition()
        }
    }

    init() {}

    // MARK: CaptionPresenter

    func present(_ snapshot: CaptionSnapshot) {
        let now = self.now
        model.frame = composer.apply(snapshot, at: now)
        update(at: now)
    }

    // MARK: Visibility

    private var now: TimeInterval {
        let elapsed = ContinuousClock.now - clockStart
        return Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
    }

    private func update(at now: TimeInterval) {
        collapseTask?.cancel()
        collapseTask = nil
        if isDragging || isContextMenuOpen {
            return
        }
        guard composer.isExpanded(at: now), let deadline = composer.collapseDeadline else {
            hide()
            return
        }
        show()
        collapseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, deadline - now)))
            guard !Task.isCancelled, let self else { return }
            self.update(at: self.now)
        }
    }

    private func show() {
        let panel = makePanelIfNeeded()
        reposition()
        guard !isShowing else { return }
        isShowing = true
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.reduceMotion ? 0 : 0.15
            panel.animator().alphaValue = 1
        }
    }

    private func hide() {
        guard isShowing, let panel else { return }
        isShowing = false
        NSAnimationContext.runAnimationGroup(
            { context in
                context.duration = Self.reduceMotion ? 0 : 0.3
                panel.animator().alphaValue = 0
            },
            completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    // A new caption may have arrived during the fade.
                    guard let self, !self.isShowing else { return }
                    self.panel?.orderOut(nil)
                }
            })
    }

    private static var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private static var currentDisplayOptions: OverlayDisplayOptions {
        OverlayDisplayOptions(
            increaseContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast,
            reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        )
    }

    // MARK: Panel and placement

    private func makePanelIfNeeded() -> OverlayPanel {
        if let panel { return panel }
        let panel = OverlayPanel.make()
        let hosting = OverlayHostingView(rootView: OverlayRootView(model: model))
        hosting.sizingOptions = []
        hosting.onHoverChanged = { [weak panel] hovering in
            panel?.isHovering = hovering
            panel?.updateCursor()
        }
        hosting.onCursorUpdate = { [weak panel] in
            panel?.updateCursor()
        }
        panel.contentView = hosting
        panel.sharingType = hidesFromScreenSharing ? .none : .readOnly
        panel.onDragStart = { [weak self] in self?.handleDragStart() }
        panel.onDragMove = { [weak self] dx, dy in self?.handleDragMove(deltaX: dx, deltaY: dy) }
        panel.onDragEnd = { [weak self] in self?.handleDragEnd() }
        panel.onContextMenu = { [weak self] event in self?.showContextMenu(for: event) }
        self.panel = panel

        // Increase Contrast / Reduce Transparency can change while the app
        // runs; the SwiftUI environment of a hosting view in a non-activating
        // panel is not guaranteed to follow, so read NSWorkspace as well.
        model.displayOptions = Self.currentDisplayOptions
        displayOptionsObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.displayOptions = Self.currentDisplayOptions }
        }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        }
        return panel
    }

    // MARK: Dragging and context menu

    private func handleDragStart() {
        guard let panel else { return }
        isDragging = true
        collapseTask?.cancel()
        collapseTask = nil

        let caption = model.metrics.captionSize(maxLines: composer.configuration.maxLines)
        let detached = OverlayPlacement.detachedPillFrame(
            from: OverlayRect(panel.frame),
            captionWidth: Double(caption.width),
            captionHeight: Double(caption.height)
        )
        dragBaseFrame = detached
        if model.style != .pill {
            model.style = .pill
        }
        panel.setFrame(NSRect(detached), display: true)
    }

    private func handleDragMove(deltaX: CGFloat, deltaY: CGFloat) {
        guard isDragging, let panel, let baseFrame = dragBaseFrame else { return }
        let next = OverlayPlacement.dragFrame(
            startingAt: baseFrame,
            deltaX: Double(deltaX),
            deltaY: Double(deltaY),
            screens: Self.screenGeometries()
        )
        panel.setFrame(NSRect(next), display: true)
    }

    private func handleDragEnd() {
        guard isDragging, let panel else { return }
        isDragging = false
        dragBaseFrame = nil

        let caption = model.metrics.captionSize(maxLines: composer.configuration.maxLines)
        let screens = Self.screenGeometries()
        if let result = OverlayPlacement.commitDrag(
            frame: OverlayRect(panel.frame),
            captionWidth: Double(caption.width),
            captionHeight: Double(caption.height),
            screens: screens
        ) {
            switch result {
            case .snappedToNotch:
                position = .top
                customPosition = nil
            case .custom(let center):
                customPosition = center
            }
            onDragCommitted?(result)
        }
        reposition()
        update(at: now)
    }

    private func showContextMenu(for event: NSEvent) {
        guard let panel, let contentView = panel.contentView else { return }
        let hasNotch = Self.screenGeometries().first?.notch != nil
        let menu = NSMenu()

        let topItem = NSMenuItem(
            title: hasNotch ? "Snap to Top (Notch)" : "Snap to Top",
            action: #selector(snapToTop),
            keyEquivalent: ""
        )
        topItem.target = self
        topItem.state = customPosition == nil && position == .top ? .on : .off
        menu.addItem(topItem)

        let bottomItem = NSMenuItem(
            title: "Snap to Bottom",
            action: #selector(snapToBottom),
            keyEquivalent: ""
        )
        bottomItem.target = self
        bottomItem.state = customPosition == nil && position == .bottom ? .on : .off
        menu.addItem(bottomItem)

        isContextMenuOpen = true
        collapseTask?.cancel()
        collapseTask = nil
        NSMenu.popUpContextMenu(menu, with: event, for: contentView)
        isContextMenuOpen = false
        update(at: now)
    }

    @objc private func snapToTop() {
        selectPreset(.top)
    }

    @objc private func snapToBottom() {
        selectPreset(.bottom)
    }

    private func selectPreset(_ preset: OverlayPosition) {
        position = preset
        customPosition = nil
        onPresetSelected?(preset)
        reposition()
    }

    /// Places the panel using `OverlayPlacement` across connected displays
    /// (`NSScreen.screens.first` is the menu-bar screen, not `NSScreen.main`,
    /// which follows keyboard focus).
    private func reposition() {
        guard !isDragging, let panel else { return }
        let screens = Self.screenGeometries()
        let caption = model.metrics.captionSize(maxLines: composer.configuration.maxLines)
        guard
            let placement = OverlayPlacement.place(
                captionWidth: Double(caption.width),
                captionHeight: Double(caption.height),
                screens: screens,
                position: position,
                customCenter: customPosition
            )
        else { return }
        if model.style != placement.style {
            model.style = placement.style
        }
        let frame = NSRect(placement.frame)
        if panel.frame != frame {
            panel.setFrame(frame, display: true)
        }
    }

    private static func screenGeometries() -> [ScreenGeometry] {
        NSScreen.screens.map { screen in
            ScreenGeometry(
                frame: OverlayRect(screen.frame),
                visibleFrame: OverlayRect(screen.visibleFrame),
                safeAreaTop: Double(screen.safeAreaInsets.top),
                auxiliaryTopLeftArea: screen.auxiliaryTopLeftArea.map { OverlayRect($0) },
                auxiliaryTopRightArea: screen.auxiliaryTopRightArea.map { OverlayRect($0) }
            )
        }
    }
}

extension OverlayRect {
    init(_ rect: NSRect) {
        self.init(x: Double(rect.minX), y: Double(rect.minY), width: Double(rect.width), height: Double(rect.height))
    }
}

extension NSRect {
    init(_ rect: OverlayRect) {
        self.init(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
    }
}
