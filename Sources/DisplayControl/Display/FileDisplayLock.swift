import Foundation

/// A `flock` on one empty file per display, in a folder every copy of the app shares.
///
/// The kernel drops a `flock` when its process dies, so a copy that crashed or was killed never
/// blocks another one. The lock files stay behind until uninstall, and live in Application Support
/// rather than a temporary folder: a file purged while another copy holds it would let a third
/// copy lock a new file of the same name at the same time. Uninstall removes only the files no
/// copy holds (`removeUnheldFiles`).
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

    /// Runs between opening a lock file and locking it. Tests only.
    var afterOpen: (() -> Void)?

    /// An open file descriptor holding the display's lock, or `nil` with `errno` set.
    ///
    /// Uninstall may remove the file between the open and the lock, and a lock on a removed file
    /// guards nothing: the next copy creates a new file of the same name. So the lock counts only
    /// while the path still names the locked file; otherwise it starts over with a new file, a
    /// few times at most, so a path that never checks out can't hang the app.
    private func lockedFile(_ display: DisplayKey) -> Int32? {
        let path = path(for: display)
        for _ in 0..<3 {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // No symlinks: the path must name the locked file itself, or the check below never passes.
            let fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { return nil }
            afterOpen?()
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
                let error = errno
                close(fd)
                errno = error
                return nil
            }
            if Self.isFile(fd, at: path) { return fd }
            close(fd)
        }
        return nil
    }

    /// Removes every lock file no running copy holds, then the folder once it is empty. Uninstall
    /// runs it; another copy that has a display Dark keeps its file, and with it its lock.
    ///
    /// Each file is removed while locked, so a copy that opened it a moment earlier finds the
    /// path gone once it gets the lock, and starts over with a new file (`lockedFile`).
    func removeUnheldFiles() {
        // Everything relative to the folder, opened once without following a symlink: through a
        // symlink, even one swapped in midway, this would remove someone else's `.lock` files.
        let dir = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dir >= 0 else { return }
        defer { close(dir) }
        for name in Self.names(in: dir) where name.hasSuffix(".lock") {
            let fd = openat(dir, name, O_RDWR | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { continue }
            var locked = stat()
            var named = stat()
            if flock(fd, LOCK_EX | LOCK_NB) == 0,
               fstat(fd, &locked) == 0, fstatat(dir, name, &named, AT_SYMLINK_NOFOLLOW) == 0,
               locked.st_dev == named.st_dev, locked.st_ino == named.st_ino {
                unlinkat(dir, name, 0)
            }
            close(fd)
        }
        rmdir(folder.path)
    }

    /// The entries of the folder open as `dir`, read through a copy of the descriptor.
    private static func names(in dir: Int32) -> [String] {
        let copy = dup(dir)
        guard copy >= 0 else { return [] }
        guard let stream = fdopendir(copy) else {
            close(copy)
            return []
        }
        defer { closedir(stream) }
        var names: [String] = []
        while let entry = readdir(stream) {
            var name = entry.pointee.d_name
            names.append(withUnsafePointer(to: &name) {
                String(cString: UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self))
            })
        }
        return names
    }

    /// The path still names the file open as `fd`.
    private static func isFile(_ fd: Int32, at path: String) -> Bool {
        var open = stat()
        var named = stat()
        guard fstat(fd, &open) == 0, lstat(path, &named) == 0 else { return false }
        return open.st_dev == named.st_dev && open.st_ino == named.st_ino
    }

    func release(_ display: DisplayKey) {
        // Closing the file drops the lock.
        guard let fd = held.removeValue(forKey: display) else { return }
        close(fd)
    }
}
