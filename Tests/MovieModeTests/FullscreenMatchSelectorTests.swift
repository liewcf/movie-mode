import ApplicationServices
import XCTest
@testable import MovieMode

final class FullscreenMatchSelectorTests: XCTestCase {
    func testWindowScanResolvesEachOwnerOnceAndKeepsBrowserCoverage() {
        let chrome = "com.google.Chrome"
        let vlc = "org.videolan.vlc"
        let main = FullscreenMatchSelector.Display(id: "main", bounds: CGRect(x: 0, y: 0, width: 1000, height: 1000))
        let side = FullscreenMatchSelector.Display(id: "side", bounds: CGRect(x: -1000, y: 0, width: 1000, height: 1000))
        var queriedPIDs: [pid_t] = []

        let evidence = FullscreenMatchSelector.inspectWindows(
            [
                window(pid: 20, layer: 1, bounds: CGRect(x: -1000, y: 0, width: 900, height: 1000)),
                window(pid: 20, layer: 0, bounds: CGRect(x: 0, y: 0, width: 500, height: 500)),
                window(pid: 30, layer: 0, bounds: main.bounds),
                window(pid: 40, layer: 0, bounds: main.bounds),
                window(pid: 40, layer: 0, bounds: side.bounds),
                window(pid: Int.max, layer: 0, bounds: main.bounds),
            ],
            displays: [main, side],
            allowlist: [chrome, vlc],
            frontmostBundleIdentifier: chrome,
            resolveBundleIdentifier: { pid in
                queriedPIDs.append(pid)
                return [20: chrome, 30: vlc][pid]
            }
        )

        XCTAssertEqual(queriedPIDs, [20, 30, 40])
        XCTAssertEqual(evidence.bestCandidate?.bundleIdentifier, chrome)
        XCTAssertEqual(evidence.bestCandidate?.displayID, side.id)
        XCTAssertEqual(evidence.browserWindows, [
            .init(bundleIdentifier: chrome, displayID: side.id): .init(coverage: 0.9, hasPresentationOverlay: true),
            .init(bundleIdentifier: chrome, displayID: main.id): .init(coverage: 0.25),
        ])
    }

    func testAccessibilityInspectionRequiresOptInAndAnAllowlistedBrowser() {
        let chrome = "com.google.Chrome"
        let vlc = "org.videolan.vlc"
        let allowlist: Set<String> = [chrome, vlc]

        XCTAssertTrue(FullscreenMatchSelector.shouldInspectAccessibility(
            bundleIdentifier: chrome, allowlist: allowlist, enabled: true
        ))
        XCTAssertFalse(FullscreenMatchSelector.shouldInspectAccessibility(
            bundleIdentifier: chrome, allowlist: allowlist, enabled: false
        ))
        XCTAssertFalse(FullscreenMatchSelector.shouldInspectAccessibility(
            bundleIdentifier: "com.apple.Safari", allowlist: allowlist, enabled: true
        ))
        XCTAssertFalse(FullscreenMatchSelector.shouldInspectAccessibility(
            bundleIdentifier: vlc, allowlist: allowlist, enabled: true
        ))
    }

    func testAccessibilityFrameRequiresFullscreenAndValidGeometryFromTheFocusedWindow() throws {
        var position = CGPoint(x: -100, y: 20)
        var size = CGSize(width: 900, height: 600)
        let positionValue = try XCTUnwrap(AXValueCreate(.cgPoint, &position))
        let sizeValue = try XCTUnwrap(AXValueCreate(.cgSize, &size))

        XCTAssertEqual(
            FullscreenMatchSelector.focusedFullscreenFrame(
                attributeValues: [kCFNull, kCFBooleanTrue, positionValue, sizeValue]
            ),
            CGRect(origin: position, size: size)
        )
        XCTAssertNil(FullscreenMatchSelector.focusedFullscreenFrame(
            attributeValues: [kCFBooleanFalse, kCFNull, positionValue, sizeValue]
        ))
        XCTAssertNil(FullscreenMatchSelector.focusedFullscreenFrame(
            attributeValues: [kCFBooleanTrue, kCFNull, kCFBooleanTrue, sizeValue]
        ))
        XCTAssertNil(FullscreenMatchSelector.focusedFullscreenFrame(
            attributeValues: [kCFBooleanTrue, kCFNull, sizeValue, positionValue]
        ))
    }

    func testBrowserSessionStaysActiveWhileOverlayIsVisible() {
        XCTAssertFalse(
            FullscreenMatchSelector.browserPlaybackLikelyEnded(
                currentCoverage: 0.5,
                peakCoverage: 1,
                overlayVisible: true,
                strictFullscreenVisible: false
            )
        )
    }

    func testBrowserSessionStaysActiveWhileStrictFullscreenIsVisible() {
        XCTAssertFalse(
            FullscreenMatchSelector.browserPlaybackLikelyEnded(
                currentCoverage: 0.5,
                peakCoverage: 1,
                overlayVisible: false,
                strictFullscreenVisible: true
            )
        )
    }

    func testBrowserSessionEndsAfterFullCoverageDropsBelowExitThreshold() {
        XCTAssertTrue(
            FullscreenMatchSelector.browserPlaybackLikelyEnded(
                currentCoverage: 0.95,
                peakCoverage: 0.99,
                overlayVisible: false,
                strictFullscreenVisible: false
            )
        )
    }

    func testBrowserSessionEndsAfterPresentationCoverageDropsMaterially() {
        XCTAssertTrue(
            FullscreenMatchSelector.browserPlaybackLikelyEnded(
                currentCoverage: 0.9,
                peakCoverage: 0.95,
                overlayVisible: false,
                strictFullscreenVisible: false
            )
        )
    }

    func testBrowserSessionDoesNotEndForStablePresentationCoverage() {
        XCTAssertFalse(
            FullscreenMatchSelector.browserPlaybackLikelyEnded(
                currentCoverage: 0.93,
                peakCoverage: 0.95,
                overlayVisible: false,
                strictFullscreenVisible: false
            )
        )
    }

    private func window(pid: Int, layer: Int, bounds: CGRect) -> [String: Any] {
        [
            kCGWindowOwnerPID as String: NSNumber(value: pid),
            kCGWindowLayer as String: NSNumber(value: layer),
            kCGWindowBounds as String: [
                "X": bounds.origin.x, "Y": bounds.origin.y,
                "Width": bounds.width, "Height": bounds.height,
            ],
        ]
    }
}
