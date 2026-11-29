import Foundation

/// A `flock` on one file per display, in a folder every copy of the app shares. While held, the
/// file also holds the owner's pre-dark state.
///
/// The kernel drops a `flock` when its process dies, so a copy that crashed or was killed never
/// blocks another one, and the state it leaves in the file tells the next owner what the display
/// looked like before it went Dark. The lock files stay behind, empty, and live in Application
/// Support rather than a temporary folder: a file deleted or purged while another copy has it
/// open would let a third copy lock a new file of the same name at the same time.
final class FileDisplayLock: DisplayLock {
    private let folder: URL
    private var held: [DisplayKey: Int32] = [:]

    init(folder: URL) {
        self.folder = folder
    }

    deinit {
        held.values.forEach { close($0) }
    }

    /// Named after the release bundle id rather than the running one: the Release and Debug
    /// builds must find the same files.
    static func shared() -> FileDisplayLock {
        FileDisplayLock(folder: URL.applicationSupportDirectory
            .appending(path: "\(AppIdentity.releaseBundleID).locks", directoryHint: .isDirectory))
    }

    func path(for display: DisplayKey) -> String {
        folder.appending(path: "\(display.vendor)-\(display.model)-\(display.serial).lock").path
    }

    func acquire(_ display: DisplayKey) -> Bool {
        if held[display] != nil { return true }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fd = open(path(for: display), O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return false
        }
        held[display] = fd
        return true
    }

    func release(_ display: DisplayKey) {
        // Closing the file drops the lock.
        guard let fd = held.removeValue(forKey: display) else { return }
        close(fd)
    }

    func savedState(of display: DisplayKey) -> SavedDarkState? {
        guard let fd = held[display] else { return nil }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        var offset: off_t = 0
        while true {
            let count = pread(fd, &buffer, buffer.count, offset)
            guard count > 0 else { break }
            data.append(contentsOf: buffer[0..<count])
            offset += off_t(count)
        }
        // A write cut short by a crash reads as nothing saved. It happened before Dark changed
        // anything, so the display itself is still the pre-dark state.
        guard let state = try? JSONDecoder().decode(SavedDarkState.self, from: data),
              state.display == display else { return nil }
        return state
    }

    func save(_ state: SavedDarkState) throws {
        let fd = try heldFile(state.display)
        let data = try JSONEncoder().encode(state)
        guard ftruncate(fd, 0) == 0 else { throw POSIXError.current }
        let written = data.withUnsafeBytes { pwrite(fd, $0.baseAddress, $0.count, 0) }
        guard written == data.count, fsync(fd) == 0 else { throw POSIXError.current }
    }

    func clearSavedState(of display: DisplayKey) throws {
        let fd = try heldFile(display)
        guard ftruncate(fd, 0) == 0, fsync(fd) == 0 else { throw POSIXError.current }
    }

    private func heldFile(_ display: DisplayKey) throws -> Int32 {
        guard let fd = held[display] else { throw POSIXError(.ENOLCK) }
        return fd
    }
}

private extension POSIXError {
    static var current: POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
