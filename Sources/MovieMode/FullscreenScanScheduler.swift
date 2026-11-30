import Foundation

@MainActor
final class FullscreenScanScheduler {
    private var timer: Timer?
    private let interval: TimeInterval
    private let scan: () -> Void

    init(interval: TimeInterval = 0.5, scan: @escaping () -> Void) {
        self.interval = interval
        self.scan = scan
    }

    func start() {
        guard timer == nil else {
            return
        }

        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.timer != nil else {
                    return
                }
                self.scan()
            }
        }
        timer.tolerance = interval * 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }
}
