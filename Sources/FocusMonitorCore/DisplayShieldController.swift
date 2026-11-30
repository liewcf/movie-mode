import Combine
import CoreGraphics

@MainActor
public protocol DisplayProviding {
    func currentDisplays() -> [DisplaySnapshot]
}

@MainActor
public protocol ShieldManaging {
    func showShield(on display: DisplaySnapshot) -> DisplayShieldToken?
    func closeShield(_ token: DisplayShieldToken)
}

public struct DisplayShieldToken: Equatable {
    public let displayID: String

    public init(displayID: String) {
        self.displayID = displayID
    }
}

@MainActor
public final class DisplayShieldController: ObservableObject {
    @Published public private(set) var isMovieModeActive = false
    @Published public private(set) var shieldedDisplayCount = 0
    @Published public private(set) var activationSource: MovieModeActivationSource?

    private let displayProvider: DisplayProviding
    private let shieldManager: ShieldManaging
    private var activeShields: [String: (token: DisplayShieldToken, frame: CGRect)] = [:]

    public init(displayProvider: DisplayProviding, shieldManager: ShieldManaging) {
        self.displayProvider = displayProvider
        self.shieldManager = shieldManager
    }

    public var toggleTitle: String {
        switch activationSource {
        case .auto: return "Switch to Manual Movie Mode"
        case .manual: return "Stop Movie Mode"
        case nil: return "Start Movie Mode"
        }
    }

    public var menuBarSymbolName: String {
        isMovieModeActive ? "moon.fill" : "moon"
    }

    public var statusText: String {
        if !isMovieModeActive {
            return "Movie Mode Off"
        }

        if shieldedDisplayCount == 0 {
            return "No extra displays"
        }

        if shieldedDisplayCount == 1 {
            return "Shielding 1 display"
        }

        return "Shielding \(shieldedDisplayCount) displays"
    }

    public func toggleMovieMode(shieldDisplayIDs: Set<String>, activationSource: MovieModeActivationSource) {
        if isMovieModeActive {
            deactivateMovieMode()
        } else {
            activateMovieMode(shieldDisplayIDs: shieldDisplayIDs, activationSource: activationSource)
        }
    }

    public func activateMovieMode(shieldDisplayIDs: Set<String>, activationSource: MovieModeActivationSource) {
        isMovieModeActive = true
        self.activationSource = activationSource
        applyShields(shieldDisplayIDs: shieldDisplayIDs)
    }

    public func deactivateMovieMode() {
        closeActiveShields()
        isMovieModeActive = false
        activationSource = nil
    }

    public func promoteToManualActivation() {
        guard isMovieModeActive else {
            return
        }

        activationSource = .manual
    }

    public func refreshDisplayConfiguration(shieldDisplayIDs: Set<String>) {
        guard isMovieModeActive else {
            return
        }

        applyShields(shieldDisplayIDs: shieldDisplayIDs)
    }

    private func applyShields(shieldDisplayIDs: Set<String>) {
        let displaysByID = Dictionary(
            displayProvider.currentDisplays().map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for (displayID, shield) in activeShields {
            if !shieldDisplayIDs.contains(displayID) || displaysByID[displayID]?.frame != shield.frame {
                shieldManager.closeShield(shield.token)
                activeShields.removeValue(forKey: displayID)
            }
        }

        for displayID in shieldDisplayIDs where activeShields[displayID] == nil {
            guard let display = displaysByID[displayID], let token = shieldManager.showShield(on: display) else {
                continue
            }
            activeShields[displayID] = (token, display.frame)
        }

        if shieldedDisplayCount != activeShields.count {
            shieldedDisplayCount = activeShields.count
        }
    }

    private func closeActiveShields() {
        for shield in activeShields.values {
            shieldManager.closeShield(shield.token)
        }
        activeShields.removeAll()
        shieldedDisplayCount = 0
    }
}
