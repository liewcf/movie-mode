public enum DisplayRule: String, Codable, CaseIterable, Sendable {
    case playing
    case main
    case watch
}

public struct DisplayVisibilityPolicy: Equatable, Sendable {
    public var rule: DisplayRule
    public var pinMainDisplay: Bool
    public var watchDisplayID: String?

    public init(rule: DisplayRule, pinMainDisplay: Bool, watchDisplayID: String?) {
        self.rule = rule
        self.pinMainDisplay = pinMainDisplay
        self.watchDisplayID = watchDisplayID
    }

    public func visibleDisplayIDs(displays: [DisplaySnapshot], playingDisplayID: String?) -> Set<String> {
        var visible = Set<String>()

        switch rule {
        case .playing:
            if let playingDisplayID {
                visible.insert(playingDisplayID)
            }
        case .main:
            if let mainID = displays.first(where: \.isMain)?.id {
                visible.insert(mainID)
            }
        case .watch:
            if let watchDisplayID {
                visible.insert(watchDisplayID)
            }
        }

        if pinMainDisplay, let mainID = displays.first(where: \.isMain)?.id {
            visible.insert(mainID)
        }

        return visible
    }

    public func shieldDisplayIDs(displays: [DisplaySnapshot], playingDisplayID: String?) -> Set<String> {
        let allIDs = Set(displays.map(\.id))
        var shieldIDs = allIDs.subtracting(visibleDisplayIDs(displays: displays, playingDisplayID: playingDisplayID))
        if shieldIDs == allIDs, let fallbackDisplay = displays.first(where: \.isMain) ?? displays.first {
            shieldIDs.remove(fallbackDisplay.id)
        }
        return shieldIDs
    }

    public func shouldAutoActivate(displays: [DisplaySnapshot], playingDisplayID: String?) -> Bool {
        guard let playingDisplayID, displays.contains(where: { $0.id == playingDisplayID }) else {
            return false
        }

        switch rule {
        case .playing:
            return true
        case .main:
            return displays.first(where: \.isMain)?.id == playingDisplayID
        case .watch:
            return watchDisplayID == playingDisplayID
        }
    }

    /// Applies the display rule before a fullscreen playback display is known.
    public func manualShieldDisplayIDs(displays: [DisplaySnapshot]) -> Set<String> {
        shieldDisplayIDs(displays: displays, playingDisplayID: nil)
    }
}
