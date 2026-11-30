import AppKit
import FocusMonitorCore
import XCTest
@testable import MovieMode

final class PlaybackIntegrationTests: XCTestCase {
    @MainActor
    func testSupportedPlayersShieldAndRestoreWithWindowMetadataOnly() {
        let displays = TestDisplays()
        let screen = FullscreenMatchSelector.Display(id: "main", bounds: displays.currentDisplays()[0].frame)
        for bundleID in ["org.videolan.vlc", "com.colliderli.iina", "com.google.Chrome"] {
            let shields = TestShields()
            let controller = DisplayShieldController(displayProvider: displays, shieldManager: shields)
            let settings = MovieModeSettings(autoMovieModeEnabled: true)
            let coordinator = MovieModeCoordinator(displayProvider: displays, shieldController: controller, settings: settings)
            var windowBounds = CGRect(x: 80, y: 40, width: 720, height: 440)
            var uptime: TimeInterval = 10
            let detector = CompositeFullscreenDetector(
                settingsProvider: { settings },
                sampleWindows: { allowlist in
                    let row: [String: Any] = [
                        kCGWindowOwnerPID as String: 100,
                        kCGWindowLayer as String: 0,
                        kCGWindowBounds as String: windowBounds.dictionaryRepresentation,
                    ]
                    let evidence = FullscreenMatchSelector.inspectWindows(
                        [row], displays: [screen], allowlist: allowlist,
                        frontmostBundleIdentifier: bundleID, resolveBundleIdentifier: { _ in bundleID }
                    )
                    return .init(frontmost: .init(processIdentifier: 100, bundleIdentifier: bundleID),
                                 displays: [screen], evidence: evidence)
                },
                uptime: { uptime }
            )
            detector.onEvent = coordinator.handleFullscreenEvent
            detector.start()
            XCTAssertTrue(shields.visible.isEmpty, bundleID)

            let windowed = windowBounds
            windowBounds = screen.bounds
            detector.scanNow()
            XCTAssertEqual(controller.activationSource, .auto, bundleID)
            XCTAssertEqual(shields.visible, ["side"], bundleID)

            windowBounds = windowed
            for _ in 0..<18 {
                uptime += 0.5
                detector.scanNow()
            }
            XCTAssertFalse(controller.isMovieModeActive, bundleID)
            XCTAssertTrue(shields.visible.isEmpty, bundleID)
            detector.stop()
        }
    }
}

@MainActor
private struct TestDisplays: DisplayProviding {
    func currentDisplays() -> [DisplaySnapshot] {
        [
            .init(id: "main", frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), isMain: true),
            .init(id: "side", frame: CGRect(x: 1920, y: 0, width: 1280, height: 720), isMain: false),
        ]
    }
}

@MainActor
private final class TestShields: ShieldManaging {
    var visible = Set<String>()

    func showShield(on display: DisplaySnapshot) -> DisplayShieldToken? {
        visible.insert(display.id)
        return .init(displayID: display.id)
    }

    func closeShield(_ token: DisplayShieldToken) {
        visible.remove(token.displayID)
    }
}
