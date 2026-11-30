import FocusMonitorCore
import XCTest
@testable import MovieMode

final class CompositeFullscreenDetectorTests: XCTestCase {
    private let vlc = "org.videolan.vlc"
    private let chrome = "com.google.Chrome"

    @MainActor
    func testRepeatedStartDoesNotRescanOrExitPlayback() {
        var scanCount = 0
        let detector = CompositeFullscreenDetector(
            settingsProvider: { MovieModeSettings(autoMovieModeEnabled: true) },
            sampleWindows: { _ in
                scanCount += 1
                return self.sample(candidate: self.nativeCandidate)
            }
        )
        defer { detector.stop() }
        var events: [FullscreenPlaybackEvent.Kind] = []
        detector.onEvent = { events.append($0.kind) }

        detector.start()
        detector.start()

        XCTAssertEqual(scanCount, 1)
        XCTAssertEqual(events, [.entered])
    }

    @MainActor
    func testResyncCanExitAFullscreenSessionThatEndedWhileAsleep() {
        var match: FullscreenMatchSelector.Candidate? = nativeCandidate
        var uptime: TimeInterval = 10
        let detector = CompositeFullscreenDetector(
            settingsProvider: { MovieModeSettings(autoMovieModeEnabled: true) },
            sampleWindows: { _ in self.sample(candidate: match) },
            uptime: { uptime }
        )
        defer { detector.stop() }
        var events: [FullscreenPlaybackEvent.Kind] = []
        detector.onEvent = { events.append($0.kind) }

        detector.start()
        uptime += 4
        match = nil
        detector.resync()
        detector.scanNow()

        XCTAssertEqual(events, [.entered, .exited])
    }

    @MainActor
    func testStopClearsExitCooldownAndSkipsScansUntilRestarted() {
        var scanCount = 0
        let detector = CompositeFullscreenDetector(
            settingsProvider: { MovieModeSettings(autoMovieModeEnabled: true) },
            sampleWindows: { _ in
                scanCount += 1
                return self.sample(candidate: self.nativeCandidate)
            },
            uptime: { 10 }
        )
        defer { detector.stop() }
        var events: [FullscreenPlaybackEvent.Kind] = []
        detector.onEvent = { events.append($0.kind) }

        detector.start()
        detector.stop()
        detector.scanNow()
        detector.start()

        XCTAssertEqual(scanCount, 2)
        XCTAssertEqual(events, [.entered, .exited, .entered])
    }

    @MainActor
    func testBrowserWindowsOnAnotherDisplayDoNotHoldThePlaybackSessionOpen() {
        var sample = browserSample(matchDisplayID: "main", observedDisplayID: "main", coverage: 1)
        var uptime: TimeInterval = 10
        let detector = CompositeFullscreenDetector(
            settingsProvider: { MovieModeSettings(autoMovieModeEnabled: true) },
            sampleWindows: { _ in sample },
            uptime: { uptime }
        )
        defer { detector.stop() }
        var events: [FullscreenPlaybackEvent.Kind] = []
        detector.onEvent = { events.append($0.kind) }

        detector.start()
        uptime += 4
        sample = browserSample(observedDisplayID: "side", coverage: 0.99, overlayVisible: true)
        for _ in 0..<8 {
            detector.scanNow()
        }

        XCTAssertEqual(events, [.entered, .exited])
    }

    @MainActor
    func testBrowserPlaybackUsesTheNewDisplaysCoverageAfterMoving() {
        var sample = browserSample(matchDisplayID: "main", observedDisplayID: "main", coverage: 1)
        var uptime: TimeInterval = 10
        let detector = CompositeFullscreenDetector(
            settingsProvider: { MovieModeSettings(autoMovieModeEnabled: true) },
            sampleWindows: { _ in sample },
            uptime: { uptime }
        )
        defer { detector.stop() }
        var events: [FullscreenPlaybackEvent] = []
        detector.onEvent = { events.append($0) }

        detector.start()
        uptime += 4
        sample = browserSample(matchDisplayID: "side", observedDisplayID: "side", coverage: 0.95, overlayVisible: true)
        detector.scanNow()
        sample = browserSample(observedDisplayID: "side", coverage: 0.93)
        for _ in 0..<8 {
            detector.scanNow()
        }
        XCTAssertEqual(events.map(\.kind), [.entered, .entered])
        XCTAssertEqual(events.last?.displayID, "side")

        sample = browserSample(observedDisplayID: "side", coverage: 0.8)
        for _ in 0..<8 {
            detector.scanNow()
        }
        XCTAssertEqual(events.map(\.kind), [.entered, .entered, .exited])
        XCTAssertEqual(events.last?.displayID, "side")
    }

    @MainActor
    func testBrowserPlaybackUsesPeakCoverageReachedAfterFirstDetection() {
        var sample = browserSample(matchDisplayID: "main", observedDisplayID: "main", coverage: 0.9, overlayVisible: true)
        var uptime: TimeInterval = 10
        let detector = CompositeFullscreenDetector(
            settingsProvider: { MovieModeSettings(autoMovieModeEnabled: true) },
            sampleWindows: { _ in sample },
            uptime: { uptime }
        )
        defer { detector.stop() }
        var events: [FullscreenPlaybackEvent.Kind] = []
        detector.onEvent = { events.append($0.kind) }

        detector.start()
        sample = browserSample(matchDisplayID: "main", observedDisplayID: "main", coverage: 1)
        detector.scanNow()
        uptime += 4
        sample = browserSample(observedDisplayID: "main", coverage: 0.94)
        for _ in 0..<8 {
            detector.scanNow()
        }

        XCTAssertEqual(events, [.entered, .exited])
    }

    private var nativeCandidate: FullscreenMatchSelector.Candidate {
        FullscreenMatchSelector.Candidate(displayID: "main", bundleIdentifier: vlc, score: 600)
    }

    private func sample(candidate: FullscreenMatchSelector.Candidate?) -> CompositeFullscreenDetector.WindowSample {
        CompositeFullscreenDetector.WindowSample(
            frontmost: nil,
            displays: [],
            evidence: FullscreenMatchSelector.WindowEvidence(bestCandidate: candidate)
        )
    }

    private func browserSample(
        matchDisplayID: String? = nil,
        observedDisplayID: String,
        coverage: CGFloat,
        overlayVisible: Bool = false
    ) -> CompositeFullscreenDetector.WindowSample {
        CompositeFullscreenDetector.WindowSample(
            frontmost: .init(processIdentifier: 20, bundleIdentifier: chrome),
            displays: [],
            evidence: .init(
                bestCandidate: matchDisplayID.map { .init(displayID: $0, bundleIdentifier: chrome, score: 1200) },
                browserWindows: [
                    .init(bundleIdentifier: chrome, displayID: observedDisplayID):
                        .init(coverage: coverage, hasPresentationOverlay: overlayVisible),
                ]
            )
        )
    }
}
