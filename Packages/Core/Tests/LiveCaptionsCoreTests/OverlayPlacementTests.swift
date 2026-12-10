import Foundation
import Testing

@testable import LiveCaptionsCore

@Suite("Overlay placement")
struct OverlayPlacementTests {
    /// 14-inch MacBook Pro at the default scaled resolution: 1512 x 982 points,
    /// 32-point menu bar, 204-point notch.
    static let builtIn = ScreenGeometry(
        frame: OverlayRect(x: 0, y: 0, width: 1512, height: 982),
        visibleFrame: OverlayRect(x: 0, y: 70, width: 1512, height: 880),
        safeAreaTop: 32,
        auxiliaryTopLeftArea: OverlayRect(x: 0, y: 950, width: 654, height: 32),
        auxiliaryTopRightArea: OverlayRect(x: 858, y: 950, width: 654, height: 32)
    )

    /// External 2560 x 1440 display to the right of the built-in one.
    static let external = ScreenGeometry(
        frame: OverlayRect(x: 1512, y: -200, width: 2560, height: 1440),
        visibleFrame: OverlayRect(x: 1512, y: -200, width: 2560, height: 1415)
    )

    @Test("detects the notch from the auxiliary areas and safe-area inset")
    func notchDetection() throws {
        let notch = try #require(Self.builtIn.notch)
        #expect(notch == OverlayRect(x: 654, y: 950, width: 204, height: 32))
        #expect(Self.external.notch == nil)

        var oneSided = Self.builtIn
        oneSided.auxiliaryTopRightArea = nil
        #expect(oneSided.notch == nil)

        var noInset = Self.builtIn
        noInset.safeAreaTop = 0
        #expect(noInset.notch == nil)

        // Zero-width auxiliary areas are not a notch, even if the frame
        // minus them would leave a positive width.
        var zeroLeft = Self.builtIn
        zeroLeft.auxiliaryTopLeftArea = OverlayRect(x: 0, y: 950, width: 0, height: 32)
        #expect(zeroLeft.notch == nil)
        var zeroRight = Self.builtIn
        zeroRight.auxiliaryTopRightArea = OverlayRect(x: 1512, y: 950, width: 0, height: 32)
        #expect(zeroRight.notch == nil)
    }

    @Test("hangs from the notch, centred on it, touching the top edge")
    func notchPlacement() {
        let placement = OverlayPlacement.place(captionWidth: 440, captionHeight: 60, on: Self.builtIn)
        #expect(placement.style == .notch(notchWidth: 204, notchHeight: 32))
        #expect(placement.frame == OverlayRect(x: 536, y: 890, width: 440, height: 92))
        #expect(placement.frame.midX == 756)
        #expect(placement.frame.maxY == 982)
        #expect(placement.style.topInset == 32)
    }

    @Test("is never narrower than the notch plus its shoulders")
    func narrowCaptions() {
        let placement = OverlayPlacement.place(captionWidth: 100, captionHeight: 60, on: Self.builtIn)
        // 204-point notch plus a 24-point shoulder on each side. A literal, so
        // the test fails if the shoulder constant changes or disappears.
        #expect(placement.frame.width == 252)
        #expect(placement.frame.midX == 756)
    }

    @Test("falls back to a top-centre pill below the menu bar without a notch")
    func pillPlacement() {
        let placement = OverlayPlacement.place(captionWidth: 440, captionHeight: 60, on: Self.external)
        #expect(placement.style == .pill)
        #expect(placement.style.topInset == 0)
        #expect(placement.frame.midX == Self.external.frame.midX)
        #expect(placement.frame.maxY == Self.external.visibleFrame.maxY - OverlayPlacement.pillGap)
        #expect(placement.frame.height == 60)
    }

    @Test("pill moves to the top edge when the menu bar is hidden")
    func pillWithoutMenuBar() {
        var fullScreen = Self.external
        fullScreen.visibleFrame = fullScreen.frame
        let placement = OverlayPlacement.place(captionWidth: 440, captionHeight: 60, on: fullScreen)
        #expect(placement.frame.maxY == fullScreen.frame.maxY - OverlayPlacement.pillGap)
    }

    @Test("stays on screen when the captions are wider than the display")
    func clamped() {
        let small = ScreenGeometry(
            frame: OverlayRect(x: 100, y: 0, width: 300, height: 200),
            visibleFrame: OverlayRect(x: 100, y: 0, width: 300, height: 176)
        )
        let placement = OverlayPlacement.place(captionWidth: 440, captionHeight: 60, on: small)
        #expect(placement.frame.minX == 100)
        #expect(placement.frame.width == 300)
    }

    @Test("bottom position: a centred pill above the Dock, notch or not")
    func bottomPlacement() {
        for screen in [Self.builtIn, Self.external] {
            let placement = OverlayPlacement.place(captionWidth: 440, captionHeight: 60, on: screen, position: .bottom)
            #expect(placement.style == .pill)
            #expect(placement.frame.midX == screen.frame.midX)
            #expect(placement.frame.minY == screen.visibleFrame.minY + OverlayPlacement.bottomGap)
            #expect(placement.frame.height == 60)
        }
    }

    @Test("bottom position stays on a screen too short for the gap")
    func bottomClamped() {
        let tiny = ScreenGeometry(
            frame: OverlayRect(x: 0, y: 0, width: 300, height: 80),
            visibleFrame: OverlayRect(x: 0, y: 0, width: 300, height: 80)
        )
        let placement = OverlayPlacement.place(captionWidth: 440, captionHeight: 60, on: tiny, position: .bottom)
        #expect(placement.frame.maxY == 80)
        #expect(placement.frame.width == 300)
    }

    @Test("top position is the default")
    func topIsDefault() {
        let explicit = OverlayPlacement.place(captionWidth: 440, captionHeight: 60, on: Self.builtIn, position: .top)
        let implicit = OverlayPlacement.place(captionWidth: 440, captionHeight: 60, on: Self.builtIn)
        #expect(explicit == implicit)
    }

    @Test("custom position places a pill centred at the dragged point")
    func customPlacementOnPrimary() throws {
        let center = OverlayPoint(x: 400, y: 300)
        let placement = try #require(
            OverlayPlacement.place(
                captionWidth: 440,
                captionHeight: 60,
                screens: [Self.builtIn, Self.external],
                position: .top,
                customCenter: center
            )
        )
        #expect(placement.style == .pill)
        #expect(placement.frame == OverlayRect(x: 180, y: 270, width: 440, height: 60))
    }

    @Test("custom position follows onto a secondary display and falls back when unplugged")
    func customPlacementMultiScreen() throws {
        let onExternal = OverlayPoint(x: 2800, y: 500)
        let externalPlacement = try #require(
            OverlayPlacement.place(
                captionWidth: 440,
                captionHeight: 60,
                screens: [Self.builtIn, Self.external],
                customCenter: onExternal
            )
        )
        #expect(externalPlacement.style == .pill)
        #expect(externalPlacement.frame.midX == 2800)
        #expect(externalPlacement.frame.midY == 500)

        // When the external display is disconnected, the pill clamps onto the
        // remaining display instead of disappearing off-screen.
        let fallback = try #require(
            OverlayPlacement.place(
                captionWidth: 440,
                captionHeight: 60,
                screens: [Self.builtIn],
                customCenter: onExternal
            )
        )
        #expect(fallback.style == .pill)
        #expect(fallback.frame.maxX == Self.builtIn.frame.maxX)
        #expect(fallback.frame.midY == 500)
    }

    @Test("custom position stays clear of a physical notch")
    func customPlacementAvoidsNotch() throws {
        let overNotch = OverlayPoint(x: 756, y: 970)
        let placement = try #require(
            OverlayPlacement.place(
                captionWidth: 440,
                captionHeight: 60,
                screens: [Self.builtIn],
                customCenter: overNotch
            )
        )
        let notch = try #require(Self.builtIn.notch)
        #expect(placement.style == .pill)
        #expect(!placement.frame.intersects(notch))
        #expect(placement.frame.maxY == notch.minY)
    }

    @Test("detaching from the notch keeps the caption text in place")
    func detachFromNotch() {
        let notchPlacement = OverlayPlacement.place(captionWidth: 376, captionHeight: 60, on: Self.builtIn)
        let detached = OverlayPlacement.detachedPillFrame(
            from: notchPlacement.frame,
            captionWidth: 376,
            captionHeight: 60
        )
        #expect(detached.midX == notchPlacement.frame.midX)
        #expect(detached.minY == notchPlacement.frame.minY)
        #expect(detached.width == 376)
        #expect(detached.height == 60)
    }

    @Test("live drag clamps on a single display and glides across dual displays")
    func dragFrameBehavior() {
        let base = OverlayRect(x: 500, y: 500, width: 440, height: 60)
        let singleClamped = OverlayPlacement.dragFrame(
            startingAt: base,
            deltaX: -1000,
            deltaY: 1000,
            screens: [Self.builtIn]
        )
        #expect(singleClamped.minX == 0)
        #expect(singleClamped.maxY == Self.builtIn.frame.maxY)

        // Crossing the boundary x = 1512 from builtIn into external should not jump.
        let acrossSeam = OverlayPlacement.dragFrame(
            startingAt: OverlayRect(x: 1300, y: 400, width: 440, height: 60),
            deltaX: 100,
            deltaY: 0,
            screens: [Self.builtIn, Self.external]
        )
        #expect(acrossSeam.x == 1400)
        #expect(acrossSeam.y == 400)
    }

    @Test("releasing over the primary notch snaps back to the notch; releasing below keeps a custom pill")
    func commitDragNotchSnapAndCustom() throws {
        let overNotch = OverlayRect(x: 536, y: 910, width: 440, height: 60)
        let snapped = OverlayPlacement.commitDrag(
            frame: overNotch,
            captionWidth: 440,
            captionHeight: 60,
            screens: [Self.builtIn]
        )
        #expect(snapped == .snappedToNotch)

        let justBelowNotch = OverlayRect(x: 536, y: 880, width: 440, height: 60)
        let custom = OverlayPlacement.commitDrag(
            frame: justBelowNotch,
            captionWidth: 440,
            captionHeight: 60,
            screens: [Self.builtIn]
        )
        #expect(custom == .custom(OverlayPoint(x: 756, y: 910)))

        // On a secondary display that has a notch, dropping over it does not
        // snap to the primary display's notch; it pushes the pill below the notch.
        let onSecondaryNotch = OverlayPlacement.commitDrag(
            frame: overNotch,
            captionWidth: 440,
            captionHeight: 60,
            screens: [Self.external, Self.builtIn]
        )
        let notch = try #require(Self.builtIn.notch)
        #expect(onSecondaryNotch == .custom(OverlayPoint(x: 756, y: notch.minY - 30)))
    }
}
