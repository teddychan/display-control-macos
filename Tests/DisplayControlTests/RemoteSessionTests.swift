import Foundation
import Testing
@testable import DisplayControl

/// `netstat -an -p tcp` listings, as macOS prints them. IPv6 addresses are cut to fit the
/// column, but the port after the last dot is always whole.
enum NetstatFixtures {
    static let header = """
    Active Internet connections (including servers)
    Proto Recv-Q Send-Q  Local Address          Foreign Address        (state)
    """

    static let inboundIPv4 = header + """

    tcp4       0      0  192.168.1.20.5900      192.168.1.31.52144     ESTABLISHED
    tcp4       0      0  192.168.1.20.60911     16.15.229.212.443      ESTABLISHED
    """

    static let inboundIPv6 = header + """

    tcp6       0      0  fe80::1c2b:3d4e:.5900  fe80::8a9b:acd:e.49311 ESTABLISHED
    """

    static let outboundOnly = header + """

    tcp4       0      0  192.168.1.20.50346     192.168.1.11.5900      ESTABLISHED
    tcp6       0      0  fe80::1c2b:3d4e:.50347 fe80::8a9b:acd:e.5900  ESTABLISHED
    """

    static let inboundAndOutbound = header + """

    tcp4       0      0  192.168.1.20.50346     192.168.1.11.5900      ESTABLISHED
    tcp4       0      0  192.168.1.20.5900      192.168.1.31.52144     ESTABLISHED
    """

    static let listeningOnly = header + """

    tcp46      0      0  *.5900                 *.*                    LISTEN
    tcp4       0      0  192.168.1.20.5900      192.168.1.31.52144     TIME_WAIT
    """

    static let noSockets = header

    static let malformed = """
    garbage
    tcp4 0 0
    tcp4       0      0  192.168.1.20.x5900     192.168.1.31.52144     ESTABLISHED
    tcp4       0      0  5900                   192.168.1.31.52144     ESTABLISHED
    udp4       0      0  192.168.1.20.5900      192.168.1.31.52144     ESTABLISHED
    """
}

struct TCPSocketListingTests {
    @Test func parsesEstablishedSocketsWithTheirLocalAndRemotePorts() {
        let sockets = TCPSocketListing.parse(NetstatFixtures.inboundIPv4)
        #expect(sockets == [
            TCPSocket(localPort: 5900, remotePort: 52144, isEstablished: true),
            TCPSocket(localPort: 60911, remotePort: 443, isEstablished: true),
        ])
    }

    @Test func parsesTruncatedIPv6Addresses() {
        #expect(TCPSocketListing.parse(NetstatFixtures.inboundIPv6) == [
            TCPSocket(localPort: 5900, remotePort: 49311, isEstablished: true),
        ])
    }

    @Test func aListeningSocketHasNoRemotePortAndIsNotEstablished() {
        #expect(TCPSocketListing.parse(NetstatFixtures.listeningOnly) == [
            TCPSocket(localPort: 5900, remotePort: nil, isEstablished: false),
            TCPSocket(localPort: 5900, remotePort: 52144, isEstablished: false),
        ])
    }

    @Test func noSocketsAndMalformedLinesParseToNothing() {
        #expect(TCPSocketListing.parse(NetstatFixtures.noSockets).isEmpty)
        #expect(TCPSocketListing.parse(NetstatFixtures.malformed).isEmpty)
        #expect(TCPSocketListing.parse("").isEmpty)
    }
}

struct RemoteSessionDecisionTests {
    @Test(arguments: [
        (NetstatFixtures.inboundIPv4, true),
        (NetstatFixtures.inboundIPv6, true),
        (NetstatFixtures.inboundAndOutbound, true),
        (NetstatFixtures.outboundOnly, false),
        (NetstatFixtures.listeningOnly, false),
        (NetstatFixtures.noSockets, false),
        (NetstatFixtures.malformed, false),
    ])
    func connectedOnlyWithAnEstablishedLocalPort5900WhileTheDaemonRuns(listing: String, expected: Bool) {
        let sockets = TCPSocketListing.parse(listing)
        #expect(RemoteSession.isConnected(daemonRunning: true, sockets: sockets) == expected)
        #expect(!RemoteSession.isConnected(daemonRunning: false, sockets: sockets), "no daemon, no session")
    }
}

@MainActor
struct RemoteSessionDetectorTests {
    /// Counts reads, so a test can see the socket listing is skipped without the daemon.
    final class Probe: @unchecked Sendable {
        /// `nil` when the process table can't be read.
        var daemonRunning: Bool? = false
        var listing: String? = NetstatFixtures.noSockets
        var listingReads = 0

        var probe: RemoteSessionProbe {
            RemoteSessionProbe(
                daemonRunning: { self.daemonRunning },
                socketListing: { self.listingReads += 1; return self.listing }
            )
        }
    }

    @Test func theSocketsAreListedOnlyWhileTheDaemonRuns() {
        let probe = Probe()
        probe.listing = NetstatFixtures.inboundIPv4
        #expect(probe.probe.read() == false)
        #expect(probe.listingReads == 0)

        probe.daemonRunning = true
        #expect(probe.probe.read() == true)
        #expect(probe.listingReads == 1)
    }

    @Test func aReadThatFailsIsUnknown() {
        let probe = Probe()
        probe.daemonRunning = nil
        #expect(probe.probe.read() == nil)

        probe.daemonRunning = true
        probe.listing = nil
        #expect(probe.probe.read() == nil)
    }

    @Test func aFailedReadDuringASessionKeepsItConnected() {
        let probe = Probe()
        probe.daemonRunning = true
        probe.listing = NetstatFixtures.inboundIPv4
        let detector = RemoteSessionDetector(probe: probe.probe)
        var changes = 0
        detector.onChange = { changes += 1 }
        detector.poll()

        probe.listing = nil
        detector.poll()
        probe.daemonRunning = nil
        detector.poll()

        #expect(detector.isConnected)
        #expect(changes == 1)
    }

    @Test func publishesConnectAndDisconnectOnceEach() {
        let probe = Probe()
        let detector = RemoteSessionDetector(probe: probe.probe)
        var changes: [Bool] = []
        detector.onChange = { [unowned detector] in changes.append(detector.isConnected) }

        detector.poll()
        probe.daemonRunning = true
        probe.listing = NetstatFixtures.inboundIPv4
        detector.poll()
        detector.poll()
        probe.listing = NetstatFixtures.outboundOnly
        detector.poll()
        detector.poll()

        #expect(changes == [true, false])
    }
}

@MainActor
final class FakeRemoteSession: RemoteSessionDetecting {
    var isConnected = false {
        didSet { if isConnected != oldValue { onChange?() } }
    }
    var onChange: (() -> Void)?
}

/// The auto-dim state machine with a Remote session, on a fake clock.
@MainActor
struct AutoDimRemoteSessionTests {
    @MainActor struct Rig {
        let autoDim: AutoDimController
        let display: DisplayController
        let monitor: FakeInputMonitor
        let remote: FakeRemoteSession
        let clock: FakeClock
        let timer: FakeAutoDimTimer
        let suite: TestSuite

        func advance(minutes: Double) { timer.advance(by: minutes * 60) }
        func advance(seconds: Double) { timer.advance(by: seconds) }
    }

    private func make() -> Rig {
        let suite = TestSuite()
        let settings = SettingsModel(suiteName: suite.name, setLoginItem: { _ in })
        let hardware = FakeDisplayHardware([(Fixtures.studio, Fixtures.studioState)])
        let display = DisplayController(hardware: hardware, store: MemoryDarkStateStore(), lock: FakeDisplayLock())
        let monitor = FakeInputMonitor()
        let input = LocalInputController(
            display: display, monitor: monitor, access: FakeInputMonitoringAccess(granted: true)
        )
        let clock = FakeClock()
        let timer = FakeAutoDimTimer(clock: clock)
        let remote = FakeRemoteSession()
        let autoDim = AutoDimController(
            display: display, input: input, settings: settings, timer: timer, remote: remote,
            now: { clock.now }
        )
        input.refreshPermission()
        return Rig(
            autoDim: autoDim, display: display, monitor: monitor, remote: remote, clock: clock, timer: timer, suite: suite
        )
    }

    @Test func aRemoteConnectWhileLightStillGoesDarkWhenIdlePasses() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.advance(minutes: 4)

        rig.remote.isConnected = true
        #expect(rig.autoDim.status.remoteSession)
        rig.advance(seconds: 59)
        #expect(!rig.display.isDark, "the connect doesn't count as input, and doesn't go Dark early")
        rig.advance(seconds: 1)

        #expect(rig.display.isDark)
    }

    @Test func darkStaysDarkThroughoutARemoteSession() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.advance(minutes: 5)
        #expect(rig.display.isDark)

        rig.remote.isConnected = true
        rig.advance(minutes: 240)

        #expect(rig.display.isDark)
    }

    @Test func localInputDuringARemoteSessionLightsTheDisplay() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.remote.isConnected = true
        rig.advance(minutes: 5)
        #expect(rig.display.isDark)

        rig.monitor.send(.keyboard)

        #expect(!rig.display.isDark)
        #expect(rig.autoDim.status.remoteSession)
    }

    @Test func afterADisconnectItStaysDarkUntilLocalInput() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.remote.isConnected = true
        rig.advance(minutes: 5)

        rig.remote.isConnected = false
        #expect(!rig.autoDim.status.remoteSession)
        rig.advance(minutes: 60)
        #expect(rig.display.isDark)

        rig.monitor.send(.pointer)
        #expect(!rig.display.isDark)
    }

    @Test func aDisconnectWhileWaitingForLocalInputDoesNotStartACountdown() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.remote.isConnected = true
        rig.advance(minutes: 5)
        // The person on the session chooses Light Now from the menu.
        rig.autoDim.lightNow()

        rig.remote.isConnected = false
        rig.advance(minutes: 60)

        #expect(!rig.display.isDark)
        #expect(rig.autoDim.status.waitsForLocalInput)
    }

    @Test func aRemoteChangeIsReported() {
        let rig = make()
        defer { rig.suite.remove() }
        var reports = 0
        rig.autoDim.onChange = { reports += 1 }

        rig.remote.isConnected = true
        rig.remote.isConnected = false

        #expect(reports == 2)
    }
}

extension AutoDimRemoteSessionTests {
    @Test func aRemoteChangeLeavesGoingDarkToTheIdleTimer() {
        let rig = make()
        defer { rig.suite.remove() }
        // Idle reached Dim after, but the timer hasn't fired yet (its tolerance window).
        rig.clock.now += 5 * 60

        rig.remote.isConnected = true
        #expect(!rig.display.isDark, "a connect is never what turns the display Dark")

        rig.advance(seconds: 1)
        #expect(rig.display.isDark)
    }
}
