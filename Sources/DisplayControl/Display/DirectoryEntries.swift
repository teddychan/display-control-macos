import Foundation

/// The entries of the folder open as `dir`, read through a copy of the descriptor, without `.`
/// and `..`. Uninstall's cleanups list a folder this way so that every step stays relative to the
/// one folder they opened without following a symlink.
func entryNames(ofDirectory dir: Int32) -> [String] {
    // Not `dup`, which drops close-on-exec: a process spawned meanwhile would keep the copy.
    let copy = fcntl(dir, F_DUPFD_CLOEXEC, 0)
    guard copy >= 0 else { return [] }
    guard let stream = fdopendir(copy) else {
        close(copy)
        return []
    }
    defer { closedir(stream) }
    var names: [String] = []
    while let entry = readdir(stream) {
        var name = entry.pointee.d_name
        let string = withUnsafePointer(to: &name) {
            String(cString: UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self))
        }
        if string != ".", string != ".." { names.append(string) }
    }
    return names
}
