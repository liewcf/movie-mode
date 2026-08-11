import XCTest
@testable import MovieMode

final class FullscreenMatchSelectorTests: XCTestCase {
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
}
