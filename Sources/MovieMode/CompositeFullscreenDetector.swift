import AppKit
import FocusMonitorCore

@MainActor
final class CompositeFullscreenDetector: FullscreenPlaybackDetecting {
    struct FrontmostApplication {
        let processIdentifier: pid_t
        let bundleIdentifier: String
    }

    struct WindowSample {
        let frontmost: FrontmostApplication?
        let displays: [FullscreenMatchSelector.Display]
        let evidence: FullscreenMatchSelector.WindowEvidence
    }

    var onEvent: ((FullscreenPlaybackEvent) -> Void)?

    private var scheduler: FullscreenScanScheduler?
    private var workspaceObserver: NSObjectProtocol?
    private var accessibilityScan: Task<Void, Never>?
    private var activeSession: FullscreenMatchSelector.Candidate?
    private var consecutiveNoPlaybackCount = 0
    private var sessionStartedAt: TimeInterval?
    private var lastExitedAt: TimeInterval?
    private var peakBrowserCoverage: CGFloat = 0
    /// Suppress false exits while Chrome finishes entering fullscreen and shields settle.
    private let activationGraceDuration: TimeInterval = 3
    /// Ignore new auto-enter briefly after exit (YouTube exit animation looks like fullscreen).
    private let enterCooldownAfterExit: TimeInterval = 4
    private let browserExitScansWhenBackgrounded = 3
    private let browserExitScansPlaybackEnded = 8
    private let nativeExitScansWhileFrontmost = 6
    private let nativeExitScansWhenBackgrounded = 2
    private let settingsProvider: () -> MovieModeSettings
    private let sampleWindows: @MainActor (Set<String>) -> WindowSample
    private let uptime: () -> TimeInterval

    init(
        settingsProvider: @escaping () -> MovieModeSettings,
        sampleWindows: @escaping @MainActor (Set<String>) -> WindowSample = {
            CompositeFullscreenDetector.sampleSystemWindows(allowlist: $0)
        },
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.settingsProvider = settingsProvider
        self.sampleWindows = sampleWindows
        self.uptime = uptime
    }

    func start() {
        guard scheduler == nil else {
            return
        }

        let scheduler = FullscreenScanScheduler { [weak self] in
            self?.scan()
        }
        self.scheduler = scheduler
        scheduler.start()

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scan()
            }
        }

        scan()
    }

    func stop() {
        scheduler?.stop()
        scheduler = nil
        accessibilityScan?.cancel()

        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }

        emitExitedIfNeeded()
        lastExitedAt = nil
    }

    func resetTracking() {
        accessibilityScan?.cancel()
        activeSession = nil
        consecutiveNoPlaybackCount = 0
        sessionStartedAt = nil
        peakBrowserCoverage = 0
    }

    func scanNow() {
        accessibilityScan?.cancel()
        scan()
    }

    func resync() {
        // Preserve the session so missed fullscreen exits during sleep can still be emitted.
        scanNow()
    }

    private func scan() {
        guard scheduler != nil, accessibilityScan == nil else {
            return
        }

        let settings = settingsProvider()
        let allowlist = MovieModeBundleAllowlist.resolvedIdentifiers(from: settings)
        let sample = sampleWindows(allowlist)

        guard let frontmost = sample.frontmost,
              FullscreenMatchSelector.shouldInspectAccessibility(
                  bundleIdentifier: frontmost.bundleIdentifier,
                  allowlist: allowlist,
                  enabled: settings.useAccessibilityDetection
              )
        else {
            process(sample)
            return
        }

        // Only one request may run at a time, including across stop/start.
        let displays = sample.displays
        let processIdentifier = frontmost.processIdentifier
        let bundleIdentifier = frontmost.bundleIdentifier
        accessibilityScan = Task { [weak self] in
            guard !Task.isCancelled,
                  self?.isCurrentAccessibilityScan(settings: settings, processIdentifier: processIdentifier) == true
            else {
                self?.accessibilityScan = nil
                self?.scan()
                return
            }

            let query = Task.detached(priority: .utility) {
                FullscreenMatchSelector.accessibilityCandidate(
                    processIdentifier: processIdentifier,
                    bundleIdentifier: bundleIdentifier,
                    displays: displays
                )
            }
            let candidate = await withTaskCancellationHandler {
                await query.value
            } onCancel: {
                query.cancel()
            }

            guard let self else {
                return
            }
            self.accessibilityScan = nil
            guard !Task.isCancelled,
                  self.isCurrentAccessibilityScan(settings: settings, processIdentifier: processIdentifier)
            else {
                self.scan()
                return
            }

            self.process(sample, accessibilityCandidate: candidate)
        }
    }

    private func isCurrentAccessibilityScan(settings: MovieModeSettings, processIdentifier: pid_t) -> Bool {
        scheduler != nil
            && settingsProvider() == settings
            && NSWorkspace.shared.frontmostApplication?.processIdentifier == processIdentifier
    }

    private func process(
        _ sample: WindowSample,
        accessibilityCandidate: FullscreenMatchSelector.Candidate? = nil
    ) {
        let now = uptime()
        if let match = accessibilityCandidate ?? sample.evidence.bestCandidate {
            if activeSession == nil, let lastExitedAt, now - lastExitedAt < enterCooldownAfterExit {
                return
            }

            consecutiveNoPlaybackCount = 0
            applyMatch(match, evidence: sample.evidence, now: now)
            return
        }

        guard let session = activeSession else {
            return
        }

        let isFrontmost = sample.frontmost?.bundleIdentifier == session.bundleIdentifier
        let isBrowser = FullscreenMatchSelector.browserBundleIdentifiers.contains(session.bundleIdentifier)
        if isBrowser {
            let browserDisplay = FullscreenMatchSelector.BrowserDisplay(
                bundleIdentifier: session.bundleIdentifier, displayID: session.displayID
            )
            let window = sample.evidence.browserWindows[browserDisplay, default: .init()]
            if isFrontmost {
                peakBrowserCoverage = max(peakBrowserCoverage, window.coverage)
            }

            if window.hasPresentationOverlay || (isFrontmost && !FullscreenMatchSelector.browserPlaybackLikelyEnded(
                currentCoverage: window.coverage,
                peakCoverage: peakBrowserCoverage,
                overlayVisible: false,
                strictFullscreenVisible: false
            )) {
                consecutiveNoPlaybackCount = 0
                return
            }
        }

        if let sessionStartedAt, now - sessionStartedAt < activationGraceDuration {
            return
        }

        consecutiveNoPlaybackCount += 1
        let exitThreshold: Int
        if isBrowser {
            exitThreshold = isFrontmost ? browserExitScansPlaybackEnded : browserExitScansWhenBackgrounded
        } else {
            exitThreshold = isFrontmost ? nativeExitScansWhileFrontmost : nativeExitScansWhenBackgrounded
        }

        if consecutiveNoPlaybackCount >= exitThreshold {
            emitExitedIfNeeded()
        }
    }

    private func applyMatch(
        _ match: FullscreenMatchSelector.Candidate,
        evidence: FullscreenMatchSelector.WindowEvidence,
        now: TimeInterval
    ) {
        let browserDisplay = FullscreenMatchSelector.BrowserDisplay(
            bundleIdentifier: match.bundleIdentifier, displayID: match.displayID
        )
        let coverage = evidence.browserWindows[browserDisplay]?.coverage ?? 0

        if let activeSession {
            if activeSession.bundleIdentifier == match.bundleIdentifier, activeSession.displayID == match.displayID {
                peakBrowserCoverage = max(peakBrowserCoverage, coverage)
                return
            }

            if activeSession.bundleIdentifier != match.bundleIdentifier {
                emitExitedIfNeeded()
            }
        }

        if activeSession == nil {
            sessionStartedAt = now
        }

        peakBrowserCoverage = coverage
        activeSession = match
        onEvent?(FullscreenPlaybackEvent(kind: .entered, displayID: match.displayID, bundleIdentifier: match.bundleIdentifier))
    }

    private func emitExitedIfNeeded() {
        guard let activeSession else {
            return
        }

        resetTracking()
        lastExitedAt = uptime()
        onEvent?(
            FullscreenPlaybackEvent(
                kind: .exited,
                displayID: activeSession.displayID,
                bundleIdentifier: activeSession.bundleIdentifier
            )
        )
    }

    private static func sampleSystemWindows(allowlist: Set<String>) -> WindowSample {
        let frontmost: FrontmostApplication?
        if let app = NSWorkspace.shared.frontmostApplication, let bundleID = app.bundleIdentifier {
            frontmost = FrontmostApplication(processIdentifier: app.processIdentifier, bundleIdentifier: bundleID)
        } else {
            frontmost = nil
        }

        let displays: [FullscreenMatchSelector.Display] = NSScreen.screens.compactMap { screen in
            guard let bounds = ScreenIdentity.quartzDisplayBounds(for: screen) else {
                return nil
            }
            return FullscreenMatchSelector.Display(id: screen.movieModeScreenID, bounds: bounds)
        }
        let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] ?? []

        return WindowSample(
            frontmost: frontmost,
            displays: displays,
            evidence: FullscreenMatchSelector.inspectWindows(
                windowList,
                displays: displays,
                allowlist: allowlist,
                frontmostBundleIdentifier: frontmost?.bundleIdentifier
            )
        )
    }
}
