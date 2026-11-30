import AppKit
import ApplicationServices
import CoreGraphics

enum FullscreenMatchSelector {
    struct Candidate: Equatable, Sendable {
        let displayID: String
        let bundleIdentifier: String
        let score: Int
    }

    struct Display: Sendable {
        let id: String
        let bounds: CGRect
    }

    struct WindowEvidence {
        var bestCandidate: Candidate?
        var browserWindows: [BrowserDisplay: BrowserWindowEvidence] = [:]
    }

    struct BrowserDisplay: Hashable {
        let bundleIdentifier: String
        let displayID: String
    }

    struct BrowserWindowEvidence: Equatable {
        var coverage: CGFloat = 0
        var hasPresentationOverlay = false
    }

    static let nativePlayerBundleIdentifiers: Set<String> = [
        "org.videolan.vlc",
        "com.colliderli.iina",
    ]

    static let browserBundleIdentifiers: Set<String> = [
        "com.apple.Safari",
        "com.google.Chrome",
        "com.brave.Browser",
        "company.thebrowser.Browser",
        "org.mozilla.firefox",
        "org.mozilla.nightly",
        "com.microsoft.edgemac",
        "com.operasoftware.Opera",
    ]

    private static let browserMinCoverage: CGFloat = 0.98
    private static let browserPresentationMinCoverage: CGFloat = 0.85
    private static let browserFullscreenTolerance: CGFloat = 24
    private static let nativePlayerStrictMinCoverage: CGFloat = 0.98
    private static let nativePlayerFullscreenTolerance: CGFloat = 8
    private static let accessibilityMessageTimeout: Float = 0.15
    private static let focusedWindowAttributes = ["AXFullScreen", "AXFullscreen", kAXPositionAttribute, kAXSizeAttribute]

    static func inspectWindows(
        _ windowList: [[String: Any]],
        displays: [Display],
        allowlist: Set<String>,
        frontmostBundleIdentifier: String?,
        resolveBundleIdentifier: (pid_t) -> String? = { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
    ) -> WindowEvidence {
        var evidence = WindowEvidence()
        // Cache failed lookups too. Some system windows have no application bundle.
        var bundleIdentifiers: [pid_t: String?] = [:]

        for info in windowList {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? Int,
                  let pid = pid_t(exactly: ownerPID), pid > 0
            else {
                continue
            }

            let bundleID: String?
            if let cached = bundleIdentifiers[pid] {
                bundleID = cached
            } else {
                bundleID = resolveBundleIdentifier(pid)
                bundleIdentifiers.updateValue(bundleID, forKey: pid)
            }

            guard let bundleID, allowlist.contains(bundleID),
                  let boundsDict = info[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = boundsDict["X"], let y = boundsDict["Y"],
                  let width = boundsDict["Width"], let height = boundsDict["Height"],
                  x.isFinite, y.isFinite, width.isFinite, height.isFinite, width > 0, height > 0
            else {
                continue
            }

            let layer = info[kCGWindowLayer as String] as? Int ?? 0
            let bounds = CGRect(x: x, y: y, width: width, height: height)
            let isBrowser = browserBundleIdentifiers.contains(bundleID)
            var bestDisplay: Display?
            var bestCoverage: CGFloat = 0

            for display in displays {
                let coverage = coverageRatio(windowBounds: bounds, screenFrame: display.bounds)
                if isBrowser && coverage > 0 {
                    let key = BrowserDisplay(bundleIdentifier: bundleID, displayID: display.id)
                    var browserWindow = evidence.browserWindows[key, default: BrowserWindowEvidence()]
                    browserWindow.coverage = max(browserWindow.coverage, coverage)
                    if layer >= 1 && coverage >= browserPresentationMinCoverage {
                        browserWindow.hasPresentationOverlay = true
                    }
                    evidence.browserWindows[key] = browserWindow
                }
                if coverage > bestCoverage && layerIsEligible(
                    layer,
                    bundleID: bundleID,
                    coverage: coverage,
                    windowBounds: bounds,
                    displayBounds: display.bounds
                ) {
                    bestDisplay = display
                    bestCoverage = coverage
                }
            }

            guard let bestDisplay else {
                continue
            }

            let score = score(
                bundleID: bundleID,
                frontmostBundleIdentifier: frontmostBundleIdentifier,
                coverage: bestCoverage,
                layer: layer,
                accessibilityConfirmed: false
            )
            if evidence.bestCandidate.map({ score > $0.score }) ?? true {
                evidence.bestCandidate = Candidate(displayID: bestDisplay.id, bundleIdentifier: bundleID, score: score)
            }
        }

        return evidence
    }

    static func shouldInspectAccessibility(
        bundleIdentifier: String,
        allowlist: Set<String>,
        enabled: Bool
    ) -> Bool {
        enabled && allowlist.contains(bundleIdentifier) && browserBundleIdentifiers.contains(bundleIdentifier)
    }

    /// Call off the main actor. AX requests can block while the target app is unresponsive.
    static func accessibilityCandidate(
        processIdentifier: pid_t,
        bundleIdentifier: String,
        displays: [Display]
    ) -> Candidate? {
        guard !Task.isCancelled, AXIsProcessTrusted() else {
            return nil
        }

        let application = AXUIElementCreateApplication(processIdentifier)
        AXUIElementSetMessagingTimeout(application, accessibilityMessageTimeout)

        var focusedWindowValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            application, kAXFocusedWindowAttribute as CFString, &focusedWindowValue
        ) == .success,
            !Task.isCancelled,
            let focusedWindowValue,
            CFGetTypeID(focusedWindowValue) == AXUIElementGetTypeID()
        else {
            return nil
        }

        let window = focusedWindowValue as! AXUIElement
        AXUIElementSetMessagingTimeout(window, accessibilityMessageTimeout)
        var valueArray: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(
            window, focusedWindowAttributes as CFArray, [], &valueArray
        ) == .success,
            !Task.isCancelled,
            let values = valueArray as? [CFTypeRef],
            let bounds = focusedFullscreenFrame(attributeValues: values)
        else {
            return nil
        }

        var bestDisplay: Display?
        var bestCoverage: CGFloat = 0
        for display in displays {
            let coverage = coverageRatio(windowBounds: bounds, screenFrame: display.bounds)
            if coverage > bestCoverage && (
                coverage >= browserMinCoverage || ScreenIdentity.isQuartzWindowApproximatelyFullscreen(
                    windowBounds: bounds,
                    displayBounds: display.bounds,
                    tolerance: browserFullscreenTolerance
                )
            ) {
                bestDisplay = display
                bestCoverage = coverage
            }
        }

        guard let bestDisplay else {
            return nil
        }

        let score = score(
            bundleID: bundleIdentifier,
            frontmostBundleIdentifier: bundleIdentifier,
            coverage: bestCoverage,
            layer: 0,
            accessibilityConfirmed: true
        )
        return Candidate(displayID: bestDisplay.id, bundleIdentifier: bundleIdentifier, score: score)
    }

    /// True when a browser session likely ended (exited YouTube f-key / double-click fullscreen).
    static func browserPlaybackLikelyEnded(
        currentCoverage: CGFloat,
        peakCoverage: CGFloat,
        overlayVisible: Bool,
        strictFullscreenVisible: Bool
    ) -> Bool {
        if overlayVisible || strictFullscreenVisible {
            return false
        }

        if peakCoverage >= 0.98 && currentCoverage < 0.955 {
            return true
        }

        if currentCoverage < 0.90 {
            return true
        }

        if peakCoverage >= 0.85 && currentCoverage < peakCoverage - 0.04 {
            return true
        }

        return false
    }

    static func focusedFullscreenFrame(attributeValues: [CFTypeRef]) -> CGRect? {
        guard attributeValues.count == focusedWindowAttributes.count else {
            return nil
        }

        let fullscreen = attributeValues.prefix(2).contains { value in
            CFGetTypeID(value) == CFBooleanGetTypeID() && CFEqual(value, kCFBooleanTrue)
        }
        guard fullscreen else {
            return nil
        }

        return windowFrame(positionValue: attributeValues[2], sizeValue: attributeValues[3])
    }

    private static func windowFrame(positionValue: CFTypeRef, sizeValue: CFTypeRef) -> CGRect? {
        // Core Foundation reference casts require checking the runtime type first.
        guard CFGetTypeID(positionValue) == AXValueGetTypeID(),
              CFGetTypeID(sizeValue) == AXValueGetTypeID()
        else {
            return nil
        }

        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &position),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size),
              position.x.isFinite, position.y.isFinite,
              size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0
        else {
            return nil
        }

        return CGRect(origin: position, size: size)
    }

    private static func layerIsEligible(
        _ layer: Int,
        bundleID: String,
        coverage: CGFloat,
        windowBounds: CGRect,
        displayBounds: CGRect
    ) -> Bool {
        guard (0...25).contains(layer) else {
            return false
        }

        if nativePlayerBundleIdentifiers.contains(bundleID) {
            return coverage >= nativePlayerStrictMinCoverage
                || ScreenIdentity.isQuartzWindowApproximatelyFullscreen(
                    windowBounds: windowBounds,
                    displayBounds: displayBounds,
                    tolerance: nativePlayerFullscreenTolerance
                )
        }

        if browserBundleIdentifiers.contains(bundleID) {
            return (layer >= 1 && coverage >= browserPresentationMinCoverage)
                || ScreenIdentity.isQuartzWindowApproximatelyFullscreen(
                    windowBounds: windowBounds,
                    displayBounds: displayBounds,
                    tolerance: browserFullscreenTolerance
                )
        }

        return layer == 0 && coverage >= browserMinCoverage
    }

    private static func coverageRatio(windowBounds: CGRect, screenFrame: CGRect) -> CGFloat {
        let intersection = screenFrame.intersection(windowBounds)
        guard !intersection.isNull else {
            return 0
        }

        let screenArea = screenFrame.width * screenFrame.height
        guard screenArea.isFinite, screenArea > 0 else {
            return 0
        }

        return (intersection.width * intersection.height) / screenArea
    }

    private static func score(
        bundleID: String,
        frontmostBundleIdentifier: String?,
        coverage: CGFloat,
        layer: Int,
        accessibilityConfirmed: Bool
    ) -> Int {
        var total = Int(coverage * 100)

        if bundleID == frontmostBundleIdentifier {
            total += 1_000
        }

        if nativePlayerBundleIdentifiers.contains(bundleID) {
            total += 500
        } else if browserBundleIdentifiers.contains(bundleID) {
            total += 100
        }

        if accessibilityConfirmed {
            total += 2_000
        }

        if layer == 0 {
            total += 10
        }

        return total
    }
}
