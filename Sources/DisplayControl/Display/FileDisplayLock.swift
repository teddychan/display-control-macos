import Foundation

/// A `flock` on one empty file per display, in a folder every copy of the app shares.
///
/// The kernel drops a `flock` when its process dies, so a copy that crashed or was killed never
/// blocks another one. The lock files stay behind, and live in Application Support rather than a
/// temporary folder: a file deleted or purged while another copy has it open would let a third
/// copy lock a new file of the same name at the same time.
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
        guard let fd = lockedFile(display) else { return false }
        held[display] = fd
        return true
    }

    /// Asks with `F_GETLK`, which on macOS also reports a `flock` held through another open file,
    /// without taking the lock: asking never makes another copy's Dark or restore find the
    /// display held.
    func isHeldElsewhere(_ display: DisplayKey) -> Bool {
        guard held[display] == nil else { return false }
        let fd = open(path(for: display), O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var query = flock(l_start: 0, l_len: 0, l_pid: 0, l_type: Int16(F_WRLCK), l_whence: Int16(SEEK_SET))
        guard fcntl(fd, F_GETLK, &query) == 0 else { return false }
        return query.l_type != Int16(F_UNLCK)
    }

    /// An open file descriptor holding the display's lock, or `nil` with `errno` set.
    private func lockedFile(_ display: DisplayKey) -> Int32? {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fd = open(path(for: display), O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let error = errno
            close(fd)
            errno = error
            return nil
        }
        return fd
    }

    func release(_ display: DisplayKey) {
        // Closing the file drops the lock.
        guard let fd = held.removeValue(forKey: display) else { return }
        close(fd)
    }
}
