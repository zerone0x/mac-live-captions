import Foundation

/// A point in global screen coordinates (origin at the bottom left, y grows
/// upwards, as in AppKit).
public struct OverlayPoint: Sendable, Hashable, Codable, CustomStringConvertible {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public var description: String { "(\(x), \(y))" }
}

/// A rectangle in global screen coordinates (origin at the bottom left, y grows
/// upwards, as in AppKit). Core only imports Foundation, so it has its own
/// small type instead of `CGRect`; the app converts at the boundary.
public struct OverlayRect: Sendable, Hashable, CustomStringConvertible {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var midX: Double { x + width / 2 }
    public var minY: Double { y }
    public var maxY: Double { y + height }
    public var midY: Double { y + height / 2 }
    public var center: OverlayPoint { OverlayPoint(x: midX, y: midY) }

    public func contains(_ point: OverlayPoint) -> Bool {
        point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY
    }

    public func intersects(_ other: OverlayRect) -> Bool {
        minX < other.maxX && maxX > other.minX && minY < other.maxY && maxY > other.minY
    }

    public var description: String { "(\(x), \(y), \(width), \(height))" }
}

/// The parts of an `NSScreen` that overlay placement needs, in global screen
/// coordinates. The app copies these values from `NSScreen`.
public struct ScreenGeometry: Sendable, Hashable {
    public var frame: OverlayRect
    /// `NSScreen.visibleFrame`: the frame minus the menu bar and the Dock.
    public var visibleFrame: OverlayRect
    /// `NSScreen.safeAreaInsets.top`: the notch height on a notched display.
    public var safeAreaTop: Double
    /// `NSScreen.auxiliaryTopLeftArea` / `auxiliaryTopRightArea`: the menu
    /// bar space left and right of the notch. `nil` on displays without one.
    public var auxiliaryTopLeftArea: OverlayRect?
    public var auxiliaryTopRightArea: OverlayRect?

    public init(
        frame: OverlayRect,
        visibleFrame: OverlayRect,
        safeAreaTop: Double = 0,
        auxiliaryTopLeftArea: OverlayRect? = nil,
        auxiliaryTopRightArea: OverlayRect? = nil
    ) {
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.safeAreaTop = safeAreaTop
        self.auxiliaryTopLeftArea = auxiliaryTopLeftArea
        self.auxiliaryTopRightArea = auxiliaryTopRightArea
    }

    /// The notch, if the display has one: both auxiliary areas exist and the
    /// top safe-area inset is positive (the same test DynamicNotchKit uses).
    public var notch: OverlayRect? {
        guard
            safeAreaTop > 0,
            let left = auxiliaryTopLeftArea, let right = auxiliaryTopRightArea,
            left.width > 0, right.width > 0
        else { return nil }
        let width = frame.width - left.width - right.width
        guard width > 0 else { return nil }
        return OverlayRect(x: frame.minX + left.width, y: frame.maxY - safeAreaTop, width: width, height: safeAreaTop)
    }
}

/// How the overlay is drawn.
public enum OverlayStyle: Sendable, Hashable {
    /// Hangs from the notch: a black shape as wide as the captions, with the
    /// notch area (`notchHeight` points) left empty at the top.
    case notch(notchWidth: Double, notchHeight: Double)
    /// A floating pill centred under the menu bar, for displays without a notch.
    case pill

    /// Empty space above the captions inside the panel.
    public var topInset: Double {
        switch self {
        case .notch(_, let notchHeight): notchHeight
        case .pill: 0
        }
    }
}

/// Where the overlay panel goes on a screen.
public struct OverlayPlacement: Sendable, Hashable {
    public var style: OverlayStyle
    /// Panel frame in global screen coordinates.
    public var frame: OverlayRect

    public init(style: OverlayStyle, frame: OverlayRect) {
        self.style = style
        self.frame = frame
    }

    /// Extra width on each side of the notch, so the overlay reads as the
    /// notch growing rather than a box stuck under it.
    public static let notchShoulder: Double = 24
    /// Gap between the menu bar and the pill.
    public static let pillGap: Double = 8
    /// Gap between the bottom of the visible frame (the Dock, or the screen
    /// edge) and the pill in the bottom position.
    public static let bottomGap: Double = 48

    /// Places a caption block of `captionWidth` x `captionHeight` points on
    /// `screen`.
    ///
    /// With a notch, the panel is centred on the notch, touches the top edge
    /// and reserves the notch height above the captions. Without one, it is a
    /// pill centred horizontally just below the menu bar (or the top edge when
    /// the menu bar is hidden, as in full-screen apps).
    ///
    /// With `position` `.bottom`, it is a pill centred horizontally
    /// `bottomGap` points above the bottom of the visible frame, notch or not.
    public static func place(
        captionWidth: Double,
        captionHeight: Double,
        on screen: ScreenGeometry,
        position: OverlayPosition = .top
    ) -> OverlayPlacement {
        let bounds = screen.frame
        if position == .bottom {
            let width = min(captionWidth, bounds.width)
            let x = clamp(bounds.midX - width / 2, bounds.minX, bounds.maxX - width)
            let bottom = max(screen.visibleFrame.minY, bounds.minY) + bottomGap
            let y = clamp(bottom, bounds.minY, bounds.maxY - captionHeight)
            return OverlayPlacement(
                style: .pill,
                frame: OverlayRect(x: x, y: y, width: width, height: captionHeight)
            )
        }
        if let notch = screen.notch {
            let width = min(max(captionWidth, notch.width + 2 * notchShoulder), bounds.width)
            let height = notch.height + captionHeight
            let x = clamp(notch.midX - width / 2, bounds.minX, bounds.maxX - width)
            return OverlayPlacement(
                style: .notch(notchWidth: notch.width, notchHeight: notch.height),
                frame: OverlayRect(x: x, y: bounds.maxY - height, width: width, height: height)
            )
        }

        let width = min(captionWidth, bounds.width)
        let top = min(screen.visibleFrame.maxY, bounds.maxY) - pillGap
        let x = clamp(bounds.midX - width / 2, bounds.minX, bounds.maxX - width)
        return OverlayPlacement(
            style: .pill,
            frame: OverlayRect(x: x, y: top - captionHeight, width: width, height: captionHeight)
        )
    }

    /// Outcome of finishing a user drag of the overlay panel.
    public enum DragResult: Sendable, Hashable {
        /// The user dropped the pill onto the menu-bar screen's notch, so it
        /// docks back into the notch at the top position.
        case snappedToNotch
        /// The user placed the pill at a custom centre point in global screen
        /// coordinates.
        case custom(OverlayPoint)
    }

    /// Places a caption block across the available displays (`screens.first` is
    /// the menu-bar screen). When `customCenter` is set, places a floating pill
    /// centred on it on the containing (or nearest) screen, clamped on screen
    /// and kept clear of any physical notch.
    public static func place(
        captionWidth: Double,
        captionHeight: Double,
        screens: [ScreenGeometry],
        position: OverlayPosition = .top,
        customCenter: OverlayPoint? = nil
    ) -> OverlayPlacement? {
        guard let primary = screens.first else { return nil }
        guard let center = customCenter else {
            return place(captionWidth: captionWidth, captionHeight: captionHeight, on: primary, position: position)
        }
        let target = screen(for: center, in: screens)
        let frame = clampedPillFrame(
            centeredAt: center,
            captionWidth: captionWidth,
            captionHeight: captionHeight,
            on: target,
            avoidNotch: true
        )
        return OverlayPlacement(style: .pill, frame: frame)
    }

    /// Converts the panel's current frame (notch or pill) into a floating pill
    /// frame that keeps the caption text at the exact same screen coordinates
    /// when a drag begins.
    public static func detachedPillFrame(
        from panelFrame: OverlayRect,
        captionWidth: Double,
        captionHeight: Double
    ) -> OverlayRect {
        OverlayRect(
            x: panelFrame.midX - captionWidth / 2,
            y: panelFrame.minY,
            width: captionWidth,
            height: captionHeight
        )
    }

    /// Computes the live frame while the user drags a detached pill by
    /// `(deltaX, deltaY)` from `baseFrame`. On a single display the pill is
    /// clamped inside the screen; with multiple displays the pill glides across
    /// screen borders while its centre stays inside the nearest display.
    public static func dragFrame(
        startingAt baseFrame: OverlayRect,
        deltaX: Double,
        deltaY: Double,
        screens: [ScreenGeometry]
    ) -> OverlayRect {
        let proposed = OverlayRect(
            x: baseFrame.x + deltaX,
            y: baseFrame.y + deltaY,
            width: baseFrame.width,
            height: baseFrame.height
        )
        guard !screens.isEmpty else { return proposed }
        if screens.count == 1 {
            let bounds = screens[0].frame
            let x = clamp(proposed.x, bounds.minX, bounds.maxX - proposed.width)
            let y = clamp(proposed.y, bounds.minY, bounds.maxY - proposed.height)
            return OverlayRect(x: x, y: y, width: proposed.width, height: proposed.height)
        }
        let target = screen(for: proposed.center, in: screens)
        let centerX = clamp(proposed.midX, target.frame.minX, target.frame.maxX)
        let centerY = clamp(proposed.midY, target.frame.minY, target.frame.maxY)
        return OverlayRect(
            x: centerX - proposed.width / 2,
            y: centerY - proposed.height / 2,
            width: proposed.width,
            height: proposed.height
        )
    }

    /// Resolves where a dragged pill lands when the user releases the pointer.
    /// Dropping onto the menu-bar screen's physical notch snaps the overlay
    /// back to the notch; otherwise it stays as a floating pill clamped inside
    /// the target display (and pushed below any secondary display's notch).
    public static func commitDrag(
        frame: OverlayRect,
        captionWidth: Double,
        captionHeight: Double,
        screens: [ScreenGeometry]
    ) -> DragResult? {
        guard let primary = screens.first else { return nil }
        let target = screen(for: frame.center, in: screens)
        let clamped = clampedPillFrame(
            centeredAt: frame.center,
            captionWidth: captionWidth,
            captionHeight: captionHeight,
            on: target,
            avoidNotch: false
        )
        if target == primary, let notch = target.notch, clamped.intersects(notch) {
            return .snappedToNotch
        }
        let finalFrame = clampedPillFrame(
            centeredAt: clamped.center,
            captionWidth: captionWidth,
            captionHeight: captionHeight,
            on: target,
            avoidNotch: true
        )
        return .custom(finalFrame.center)
    }

    private static func clampedPillFrame(
        centeredAt center: OverlayPoint,
        captionWidth: Double,
        captionHeight: Double,
        on screen: ScreenGeometry,
        avoidNotch: Bool
    ) -> OverlayRect {
        let bounds = screen.frame
        let width = min(captionWidth, bounds.width)
        let height = min(captionHeight, bounds.height)
        let x = clamp(center.x - width / 2, bounds.minX, bounds.maxX - width)
        var y = clamp(center.y - height / 2, bounds.minY, bounds.maxY - height)
        if avoidNotch, let notch = screen.notch {
            let candidate = OverlayRect(x: x, y: y, width: width, height: height)
            if candidate.intersects(notch) {
                y = clamp(notch.minY - height, bounds.minY, bounds.maxY - height)
            }
        }
        return OverlayRect(x: x, y: y, width: width, height: height)
    }

    private static func screen(for point: OverlayPoint, in screens: [ScreenGeometry]) -> ScreenGeometry {
        if let containing = screens.first(where: { $0.frame.contains(point) }) {
            return containing
        }
        return screens.min { lhs, rhs in
            squaredDistance(from: point, to: lhs.frame) < squaredDistance(from: point, to: rhs.frame)
        } ?? screens[0]
    }

    private static func squaredDistance(from point: OverlayPoint, to rect: OverlayRect) -> Double {
        let dx = point.x - clamp(point.x, rect.minX, rect.maxX)
        let dy = point.y - clamp(point.y, rect.minY, rect.maxY)
        return dx * dx + dy * dy
    }

    private static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
        max(low, min(value, high))
    }
}
