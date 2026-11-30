import CoreGraphics
import XCTest
@testable import FocusMonitorCore

final class MovieModeCoordinatorTests: XCTestCase {
    @MainActor
    func testManualActivationKeepsMainVisibleWhenWatchDisplayIsDisconnected() {
        let provider = FakeDisplayProvider(displays: [
            DisplaySnapshot(id: "side", frame: .zero, isMain: false),
            DisplaySnapshot(id: "main", frame: .zero, isMain: true),
        ])
        let shieldManager = FakeShieldManager()
        let controller = DisplayShieldController(displayProvider: provider, shieldManager: shieldManager)
        let settings = MovieModeSettings(displayRule: .watch, pinMainDisplay: false, watchDisplayID: "tv")
        let coordinator = MovieModeCoordinator(displayProvider: provider, shieldController: controller, settings: settings)

        coordinator.activateManualMovieMode()

        XCTAssertTrue(controller.isMovieModeActive)
        XCTAssertEqual(controller.activationSource, .manual)
        XCTAssertEqual(shieldManager.shownDisplayIDs, ["side"])
    }

    @MainActor
    func testAutoEnterAppliesShieldsOnSideDisplay() {
        let provider = FakeDisplayProvider(displays: [
            DisplaySnapshot(id: "main", frame: .zero, isMain: true),
            DisplaySnapshot(id: "side", frame: .zero, isMain: false),
        ])
        let shieldManager = FakeShieldManager()
        let controller = DisplayShieldController(displayProvider: provider, shieldManager: shieldManager)
        var settings = MovieModeSettings.defaults
        settings.autoMovieModeEnabled = true
        let coordinator = MovieModeCoordinator(
            displayProvider: provider,
            shieldController: controller,
            settings: settings
        )

        coordinator.handleFullscreenEvent(
            FullscreenPlaybackEvent(kind: .entered, displayID: "main", bundleIdentifier: "org.videolan.vlc")
        )

        XCTAssertTrue(controller.isMovieModeActive)
        XCTAssertEqual(controller.activationSource, MovieModeActivationSource.auto)
        XCTAssertEqual(Set(shieldManager.shownDisplayIDs), Set(["side"]))
        XCTAssertEqual(controller.toggleTitle, "Switch to Manual Movie Mode")
    }

    @MainActor
    func testAutoExitDeactivatesWhenAutoSourced() {
        let provider = FakeDisplayProvider(displays: [
            DisplaySnapshot(id: "main", frame: .zero, isMain: true),
            DisplaySnapshot(id: "side", frame: .zero, isMain: false),
        ])
        let shieldManager = FakeShieldManager()
        let controller = DisplayShieldController(displayProvider: provider, shieldManager: shieldManager)
        var settings = MovieModeSettings.defaults
        settings.autoMovieModeEnabled = true
        let coordinator = MovieModeCoordinator(
            displayProvider: provider,
            shieldController: controller,
            settings: settings
        )

        coordinator.handleFullscreenEvent(
            FullscreenPlaybackEvent(kind: .entered, displayID: "main", bundleIdentifier: "org.videolan.vlc")
        )
        coordinator.handleFullscreenEvent(
            FullscreenPlaybackEvent(kind: .exited, displayID: "main", bundleIdentifier: "org.videolan.vlc")
        )

        XCTAssertFalse(controller.isMovieModeActive)
        XCTAssertNil(controller.activationSource)
    }

    @MainActor
    func testPromoteToManualPreventsAutoExit() {
        let provider = FakeDisplayProvider(displays: [
            DisplaySnapshot(id: "main", frame: .zero, isMain: true),
            DisplaySnapshot(id: "side", frame: .zero, isMain: false),
        ])
        let shieldManager = FakeShieldManager()
        let controller = DisplayShieldController(displayProvider: provider, shieldManager: shieldManager)
        var settings = MovieModeSettings.defaults
        settings.autoMovieModeEnabled = true
        let coordinator = MovieModeCoordinator(
            displayProvider: provider,
            shieldController: controller,
            settings: settings
        )

        coordinator.handleFullscreenEvent(
            FullscreenPlaybackEvent(kind: .entered, displayID: "main", bundleIdentifier: "org.videolan.vlc")
        )
        coordinator.toggleManualMovieModePreservingAutoIfActive()

        coordinator.handleFullscreenEvent(
            FullscreenPlaybackEvent(kind: .exited, displayID: "main", bundleIdentifier: "org.videolan.vlc")
        )

        XCTAssertTrue(controller.isMovieModeActive)
        XCTAssertEqual(controller.activationSource, MovieModeActivationSource.manual)
    }

    @MainActor
    func testManualOverrideSurvivesPlaybackMovingUntilTheSessionEnds() {
        let provider = FakeDisplayProvider(displays: [
            DisplaySnapshot(id: "main", frame: .zero, isMain: true),
            DisplaySnapshot(id: "side", frame: .zero, isMain: false),
        ])
        let controller = DisplayShieldController(displayProvider: provider, shieldManager: FakeShieldManager())
        let settings = MovieModeSettings(autoMovieModeEnabled: true)
        let coordinator = MovieModeCoordinator(displayProvider: provider, shieldController: controller, settings: settings)
        let mainPlayback = FullscreenPlaybackEvent(kind: .entered, displayID: "main", bundleIdentifier: "org.videolan.vlc")
        let sidePlayback = FullscreenPlaybackEvent(kind: .entered, displayID: "side", bundleIdentifier: "org.videolan.vlc")

        coordinator.handleFullscreenEvent(mainPlayback)
        coordinator.toggleManualMovieModePreservingAutoIfActive()
        coordinator.handleFullscreenEvent(sidePlayback)
        XCTAssertEqual(controller.activationSource, .manual)

        coordinator.toggleManualMovieModePreservingAutoIfActive()
        coordinator.handleFullscreenEvent(mainPlayback)
        coordinator.handleDisplayConfigurationChanged()
        XCTAssertFalse(controller.isMovieModeActive)

        coordinator.handleFullscreenEvent(
            FullscreenPlaybackEvent(kind: .exited, displayID: "main", bundleIdentifier: "org.videolan.vlc")
        )
        coordinator.handleFullscreenEvent(mainPlayback)
        XCTAssertEqual(controller.activationSource, .auto)
    }

    @MainActor
    func testChangingDisplayRuleReevaluatesCurrentPlaybackAndDisablingAutoDismissesShields() {
        let provider = FakeDisplayProvider(displays: [
            DisplaySnapshot(id: "main", frame: .zero, isMain: true),
            DisplaySnapshot(id: "side", frame: .zero, isMain: false),
        ])
        let shieldManager = FakeShieldManager()
        let controller = DisplayShieldController(displayProvider: provider, shieldManager: shieldManager)
        var settings = MovieModeSettings(autoMovieModeEnabled: true, displayRule: .main, pinMainDisplay: false)
        let coordinator = MovieModeCoordinator(displayProvider: provider, shieldController: controller, settings: settings)

        coordinator.handleFullscreenEvent(
            FullscreenPlaybackEvent(kind: .entered, displayID: "side", bundleIdentifier: "org.videolan.vlc")
        )
        XCTAssertFalse(controller.isMovieModeActive)

        settings.displayRule = .playing
        coordinator.updateSettings(settings)
        XCTAssertEqual(shieldManager.shownDisplayIDs, ["main"])

        settings.displayRule = .main
        coordinator.updateSettings(settings)
        XCTAssertFalse(controller.isMovieModeActive)
        XCTAssertEqual(shieldManager.closedTokens.map(\.displayID), ["main"])

        settings.displayRule = .playing
        coordinator.updateSettings(settings)
        settings.autoMovieModeEnabled = false
        coordinator.updateSettings(settings)
        XCTAssertFalse(controller.isMovieModeActive)
        XCTAssertEqual(shieldManager.closedTokens.map(\.displayID), ["main", "main"])
    }

    @MainActor
    func testDisablingAutoKeepsManuallyControlledShieldsInPlace() {
        let provider = FakeDisplayProvider(displays: [
            DisplaySnapshot(id: "main", frame: .zero, isMain: true),
            DisplaySnapshot(id: "side", frame: .zero, isMain: false),
        ])
        let shieldManager = FakeShieldManager()
        let controller = DisplayShieldController(displayProvider: provider, shieldManager: shieldManager)
        var settings = MovieModeSettings(autoMovieModeEnabled: true, pinMainDisplay: false)
        let coordinator = MovieModeCoordinator(displayProvider: provider, shieldController: controller, settings: settings)

        coordinator.handleFullscreenEvent(
            FullscreenPlaybackEvent(kind: .entered, displayID: "side", bundleIdentifier: "org.videolan.vlc")
        )
        coordinator.toggleManualMovieModePreservingAutoIfActive()
        settings.autoMovieModeEnabled = false
        coordinator.updateSettings(settings)

        XCTAssertEqual(controller.activationSource, .manual)
        XCTAssertEqual(shieldManager.shownDisplayIDs, ["main"])
        XCTAssertTrue(shieldManager.closedTokens.isEmpty)
    }

    @MainActor
    func testDisconnectingPlaybackDisplayDismissesAutoShields() {
        let main = DisplaySnapshot(id: "main", frame: .zero, isMain: true)
        let side = DisplaySnapshot(id: "side", frame: .zero, isMain: false)
        let provider = FakeDisplayProvider(displays: [main, side])
        let shieldManager = FakeShieldManager()
        let controller = DisplayShieldController(displayProvider: provider, shieldManager: shieldManager)
        let settings = MovieModeSettings(autoMovieModeEnabled: true, pinMainDisplay: false)
        let coordinator = MovieModeCoordinator(displayProvider: provider, shieldController: controller, settings: settings)

        coordinator.handleFullscreenEvent(
            FullscreenPlaybackEvent(kind: .entered, displayID: "side", bundleIdentifier: "org.videolan.vlc")
        )
        XCTAssertEqual(shieldManager.shownDisplayIDs, ["main"])

        provider.displays = [main]
        coordinator.handleDisplayConfigurationChanged()
        XCTAssertFalse(controller.isMovieModeActive)
        XCTAssertEqual(shieldManager.closedTokens.map(\.displayID), ["main"])
    }

    @MainActor
    func testMovingFullscreenPlaybackOffTheMainDisplayDismissesAutoShields() {
        let provider = FakeDisplayProvider(displays: [
            DisplaySnapshot(id: "main", frame: .zero, isMain: true),
            DisplaySnapshot(id: "side", frame: .zero, isMain: false),
        ])
        let shieldManager = FakeShieldManager()
        let controller = DisplayShieldController(displayProvider: provider, shieldManager: shieldManager)
        let settings = MovieModeSettings(autoMovieModeEnabled: true, displayRule: .main)
        let coordinator = MovieModeCoordinator(displayProvider: provider, shieldController: controller, settings: settings)

        coordinator.handleFullscreenEvent(
            FullscreenPlaybackEvent(kind: .entered, displayID: "main", bundleIdentifier: "org.videolan.vlc")
        )
        XCTAssertEqual(controller.activationSource, .auto)

        coordinator.handleFullscreenEvent(
            FullscreenPlaybackEvent(kind: .entered, displayID: "side", bundleIdentifier: "org.videolan.vlc")
        )
        XCTAssertFalse(controller.isMovieModeActive)
        XCTAssertEqual(shieldManager.closedTokens.map(\.displayID), ["side"])
    }

    @MainActor
    func testAutoDisabledIgnoresFullscreenEvents() {
        let provider = FakeDisplayProvider(displays: [
            DisplaySnapshot(id: "main", frame: .zero, isMain: true),
            DisplaySnapshot(id: "side", frame: .zero, isMain: false),
        ])
        let shieldManager = FakeShieldManager()
        let controller = DisplayShieldController(displayProvider: provider, shieldManager: shieldManager)
        let coordinator = MovieModeCoordinator(
            displayProvider: provider,
            shieldController: controller,
            settings: .defaults
        )

        coordinator.handleFullscreenEvent(
            FullscreenPlaybackEvent(kind: .entered, displayID: "main", bundleIdentifier: "org.videolan.vlc")
        )

        XCTAssertFalse(controller.isMovieModeActive)
    }
}
