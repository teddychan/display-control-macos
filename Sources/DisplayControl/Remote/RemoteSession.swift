import Darwin
import Foundation

/// One TCP socket from a socket listing: only the ports and whether it is established.
struct TCPSocket: Equatable {
    var localPort: Int
    /// `nil` for a socket with no peer, such as a listening one (`*.*`).
    var remotePort: Int?
    var isEstablished: Bool
}

/// Reads the output of `netstat -an -p tcp`, which lists every TCP socket on the Mac, root's
/// included, with no privileges. (`lsof` lists only the caller's own sockets, so it can't see
/// `screensharingd`'s.)
enum TCPSocketListing {
    /// One socket per `tcp4`, `tcp6` or `tcp46` line. Lines that don't parse are skipped.
    static func parse(_ listing: String) -> [TCPSocket] {
        listing.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count >= 6, fields[0].hasPrefix("tcp"),
                  let localPort = port(fields[3])
            else { return nil }
            return TCPSocket(
                localPort: localPort,
                remotePort: port(fields[4]),
                isEstablished: fields[5] == "ESTABLISHED"
            )
        }
    }

    /// The port is everything after the last dot, for IPv4 (`192.168.1.20.5900`) and IPv6
    /// (`fe80::1%en0.5900`, often cut short by netstat but always ending in the whole port).
    private static func port(_ address: Substring) -> Int? {
        guard let dot = address.lastIndex(of: ".") else { return nil }
        let digits = address[address.index(after: dot)...]
        guard !digits.isEmpty, digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber) else { return nil }
        return Int(digits)
    }
}

/// An inbound Apple Screen Sharing or Remote Management session.
enum RemoteSession {
    /// Both serve VNC on port 5900 through this daemon.
    static let daemonName = "screensharingd"
    static let port = 5900

    /// Inbound means the daemon runs and a socket on this Mac's port 5900 is established. A
    /// session from this Mac out to another Mac has 5900 as its remote port, so it never counts.
    /// A client still at the login prompt counts too: a connect changes no Dark or Light, so the
    /// socket-level signal is enough.
    static func isConnected(daemonRunning: Bool, sockets: [TCPSocket]) -> Bool {
        daemonRunning && sockets.contains { $0.isEstablished && $0.localPort == port }
    }
}

/// The two system reads the detector makes, injectable for tests.
struct RemoteSessionProbe: Sendable {
    /// `nil` when the process table couldn't be read.
    var daemonRunning: @Sendable () -> Bool?
    /// The socket listing, or `nil` when it couldn't be read.
    var socketListing: @Sendable () -> String?

    /// Lists sockets only while the daemon runs, which it does only during a session, so the
    /// usual cost is one process-table read. `nil` when a read failed: the answer is unknown.
    func read() -> Bool? {
        guard let running = daemonRunning() else { return nil }
        guard running else { return false }
        guard let listing = socketListing() else { return nil }
        return RemoteSession.isConnected(daemonRunning: true, sockets: TCPSocketListing.parse(listing))
    }

    static let system = RemoteSessionProbe(
        daemonRunning: { processIsRunning(named: RemoteSession.daemonName) },
        socketListing: { runNetstat() }
    )

    /// Reads the process table with `sysctl`, as `ps` does. It sees root's processes without
    /// privileges, unlike `proc_name`.
    private static func processIsRunning(named name: String) -> Bool? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0 else { return nil }
        // Room for processes started between the two calls.
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 32)
        size = procs.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, u_int(mib.count), &procs, &size, nil, 0) == 0 else { return nil }
        let target = Array(name.utf8)
        return procs.prefix(size / MemoryLayout<kinfo_proc>.stride).contains { proc in
            withUnsafeBytes(of: proc.kp_proc.p_comm) { raw in
                raw.prefix(while: { $0 != 0 }).elementsEqual(target)
            }
        }
    }

    /// `nil` when netstat fails, takes over `timeout` seconds (it's killed), or writes anything
    /// to stderr: it can exit 0 after failing to read the socket table, with the rows missing.
    private static func runNetstat(timeout: TimeInterval = 2) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/netstat")
        process.arguments = ["-an", "-p", "tcp"]
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        do { try process.run() } catch { return nil }
        // SIGKILL, not `terminate()`'s SIGTERM: it also ends a stopped process, so the pipe
        // reads below always return and the next poll can run.
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let diagnostics = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0, diagnostics.isEmpty
        else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
