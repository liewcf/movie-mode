import Combine

@MainActor
public final class MovieModeCoordinator: ObservableObject {
    public let shieldController: DisplayShieldController

    private let displayProvider: DisplayProviding
    private var settings: MovieModeSettings
    private var currentPlayback: FullscreenPlaybackEvent?
    private var userControlsCurrentPlayback = false

    public init(
        displayProvider: DisplayProviding,
        shieldController: DisplayShieldController,
        settings: MovieModeSettings = .defaults
    ) {
        self.displayProvider = displayProvider
        self.shieldController = shieldController
        self.settings = settings
    }

    public func updateSettings(_ settings: MovieModeSettings) {
        let visibilityChanged = self.settings.visibilityPolicy != settings.visibilityPolicy
        self.settings = settings
        if !settings.autoMovieModeEnabled {
            clearPlayback()
            if shieldController.activationSource == .auto {
                shieldController.deactivateMovieMode()
            }
        }
        if visibilityChanged {
            reconcileMovieMode()
        }
    }

    public func handleFullscreenEvent(_ event: FullscreenPlaybackEvent) {
        switch event.kind {
        case .entered:
            guard settings.autoMovieModeEnabled else {
                return
            }
            if currentPlayback?.bundleIdentifier != event.bundleIdentifier {
                userControlsCurrentPlayback = false
            }
            currentPlayback = event
            reconcileMovieMode()

        case .exited:
            guard currentPlayback?.bundleIdentifier == event.bundleIdentifier,
                  currentPlayback?.displayID == event.displayID else {
                return
            }
            clearPlayback()
            if shieldController.activationSource == .auto {
                shieldController.deactivateMovieMode()
            }
        }
    }

    public func toggleManualMovieMode() {
        userControlsCurrentPlayback = currentPlayback != nil
        if shieldController.isMovieModeActive {
            shieldController.deactivateMovieMode()
            return
        }

        activateManualMovieMode()
    }

    public func activateManualMovieMode() {
        let displays = displayProvider.currentDisplays()
        let policy = settings.visibilityPolicy
        let shieldIDs = policy.shieldDisplayIDs(displays: displays, playingDisplayID: currentPlayback?.displayID)
        shieldController.activateMovieMode(shieldDisplayIDs: shieldIDs, activationSource: .manual)
    }

    public func toggleManualMovieModePreservingAutoIfActive() {
        if shieldController.activationSource == .auto {
            userControlsCurrentPlayback = currentPlayback != nil
            shieldController.promoteToManualActivation()
            return
        }

        toggleManualMovieMode()
    }

    public func refreshActiveShields() {
        if shieldController.isMovieModeActive {
            reconcileMovieMode()
        }
    }

    public func handleDisplayConfigurationChanged() {
        reconcileMovieMode()
    }

    private func reconcileMovieMode() {
        let playingDisplayID = currentPlayback?.displayID
        guard shieldController.isMovieModeActive || playingDisplayID != nil else {
            return
        }

        let displays = displayProvider.currentDisplays()
        let policy = settings.visibilityPolicy
        let shouldActivateAutomatically = settings.autoMovieModeEnabled
            && !userControlsCurrentPlayback
            && policy.shouldAutoActivate(displays: displays, playingDisplayID: playingDisplayID)

        if shouldActivateAutomatically {
            let shieldIDs = policy.shieldDisplayIDs(displays: displays, playingDisplayID: playingDisplayID)
            if shieldController.activationSource == .auto {
                shieldController.refreshDisplayConfiguration(shieldDisplayIDs: shieldIDs)
            } else {
                shieldController.activateMovieMode(shieldDisplayIDs: shieldIDs, activationSource: .auto)
            }
        } else if shieldController.activationSource == .auto {
            shieldController.deactivateMovieMode()
        } else if shieldController.isMovieModeActive {
            let shieldIDs = policy.shieldDisplayIDs(displays: displays, playingDisplayID: playingDisplayID)
            shieldController.refreshDisplayConfiguration(shieldDisplayIDs: shieldIDs)
        }
    }

    private func clearPlayback() {
        currentPlayback = nil
        userControlsCurrentPlayback = false
    }
}
