import Foundation
import os

/// Reports whether an inbound Remote session is connected, and when that changes.
@MainActor
protocol RemoteSessionDetecting: AnyObject {
    var isConnected: Bool { get }
    /// Called after `isConnected` changes.
    var onChange: (() -> Void)? { get set }
}

/// Polls the probe every `interval` seconds (3 by default, so a connect or disconnect shows
/// within about 4 s with the timer's tolerance). Each poll is one process-table read, plus one
/// `netstat` run (killed after 2 s) while `screensharingd` is running, one poll at a time on a
/// background queue. A poll that can't read keeps the last answer.
///
/// While Dark, the gamma watch keeps the app out of App Nap, so polls stay on time. While Light,
/// App Nap may stretch them; that only delays the status, since a connect or disconnect never
/// changes Dark or Light.
@MainActor
final class RemoteSessionDetector: RemoteSessionDetecting {
    static let defaultInterval: TimeInterval = 3

    private let probe: RemoteSessionProbe
    private let interval: TimeInterval
    private var timer: Timer?
    private let queue = DispatchQueue(label: "remote-session-probe", qos: .utility)
    /// A probe is running on `queue`; at most one is.
    private var probing = false
    private let log: Logger?

    private(set) var isConnected = false
    var onChange: (() -> Void)?

    init(probe: RemoteSessionProbe = .system, interval: TimeInterval = defaultInterval, log: Logger? = nil) {
        self.probe = probe
        self.interval = interval
        self.log = log
    }

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollInBackground() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        pollInBackground()
    }

    /// Reads the probe now, on the caller's thread, and publishes a change.
    func poll() {
        publish(probe.read())
    }

    /// Skips the tick while the last probe is still running, so a slow read never queues more.
    private func pollInBackground() {
        guard !probing else { return }
        probing = true
        let probe = probe
        queue.async { [weak self] in
            let connected = probe.read()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.probing = false
                    self?.publish(connected)
                }
            }
        }
    }

    private func publish(_ connected: Bool?) {
        guard let connected, connected != isConnected else { return }
        isConnected = connected
        log?.info("Remote session \(connected ? "connected" : "not connected", privacy: .public)")
        onChange?()
    }
}
