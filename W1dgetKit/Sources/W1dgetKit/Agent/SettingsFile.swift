import Foundation

/// A settings file may contain credentials for other services. Avoid writing
/// a world-readable replacement even temporarily, and don't follow dotfile links.
enum SettingsFile {
    static func read(_ url: URL) throws -> Data? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw SetupError.write
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size <= 16_777_216 else { throw SetupError.write }
        return try file.readToEnd() ?? Data()
    }

    /// `beforeReplacing` lets a test save in between.
    static func save(_ data: Data, to url: URL, replacing old: Data?, beforeReplacing: (() -> Void)? = nil) throws {
        var keepsTemp = false
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temp = directory.appendingPathComponent(".w1dget-\(UUID().uuidString)")
        let fd = open(temp.path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
        guard fd >= 0 else { throw SetupError.write }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer {
            try? handle.close()
            if !keepsTemp { try? FileManager.default.removeItem(at: temp) }
        }
        try handle.write(contentsOf: data)
        try handle.synchronize()
        guard try read(url) == old else { throw SetupError.changed }
        if old != nil {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_uid == getuid(), info.st_nlink == 1, fchmod(fd, info.st_mode & 0o777) == 0,
                  copyfile(url.path, temp.path, nil, copyfile_flags_t(COPYFILE_ACL | COPYFILE_XATTR)) == 0 else { throw SetupError.write }
            beforeReplacing?()
            // Trade places, then look at what was really there: the app may have saved just now.
            guard renamex_np(temp.path, url.path, UInt32(RENAME_SWAP)) == 0 else { throw SetupError.write }
            // Anything unexpected, even a file that can't be read, goes back where it was.
            if (try? read(temp)).flatMap({ $0 }) != old {
                guard renamex_np(temp.path, url.path, UInt32(RENAME_SWAP)) == 0 else { keepsTemp = true; throw SetupError.write }
                throw SetupError.changed
            }
        } else {
            guard link(temp.path, url.path) == 0 else { throw SetupError.changed }
        }
    }
}
