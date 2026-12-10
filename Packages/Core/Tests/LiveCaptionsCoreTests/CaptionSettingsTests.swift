import Testing

@testable import LiveCaptionsCore

@Suite("CaptionSettings")
struct CaptionSettingsTests {
    @Test("defaults: medium text at the top, sharing not hidden")
    func defaults() {
        let settings = CaptionSettings()
        #expect(settings.fontSize == .medium)
        #expect(settings.position == .top)
        #expect(settings.customPosition == nil)
        #expect(!settings.hideFromScreenSharing)
        #expect(CaptionFontSize.medium.scale == 1)
    }

    @Test("stored values round-trip; unknown or missing ones fall back to defaults")
    func storedValues() {
        let stored = CaptionSettings(
            fontSize: "large",
            position: "bottom",
            customPositionX: 640,
            customPositionY: 220,
            hideFromScreenSharing: true
        )
        #expect(
            stored
                == CaptionSettings(
                    fontSize: .large,
                    position: .bottom,
                    customPosition: OverlayPoint(x: 640, y: 220),
                    hideFromScreenSharing: true
                )
        )

        let unknown = CaptionSettings(fontSize: "huge", position: nil, hideFromScreenSharing: false)
        #expect(unknown == CaptionSettings())

        // Half-written or non-finite coordinates are ignored.
        let partial = CaptionSettings(
            fontSize: "medium",
            position: "top",
            customPositionX: 100,
            customPositionY: nil,
            hideFromScreenSharing: false
        )
        #expect(partial.customPosition == nil)

        let nanValue = CaptionSettings(
            fontSize: "medium",
            position: "top",
            customPositionX: .nan,
            customPositionY: 200,
            hideFromScreenSharing: false
        )
        #expect(nanValue.customPosition == nil)
    }

    @Test("font sizes grow monotonically")
    func fontSizes() {
        let points = CaptionFontSize.allCases.map(\.points)
        #expect(points == points.sorted())
        #expect(Set(points).count == points.count)
    }
}
