import Foundation

/// A settings file may contain credentials for other services. Avoid writing
/// a world-readable replacement even temporarily, and don't follow dotfile links.
enum SettingsFile {
    private static let maxSize = 16_777_216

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
              info.st_size <= maxSize else { throw SetupError.write }
        return try file.readToEnd() ?? Data()
    }

    /// Tells one saved file from another without having to read it.
    private struct Identity: Equatable {
        let inode: UInt64, size: Int64, seconds: Int, nanoseconds: Int
        init?(_ url: URL) {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { return nil }
            (inode, size, seconds, nanoseconds) = (info.st_ino, info.st_size, info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec)
        }
    }

    /// `onSwap` lets a test save in between: it gets 0 before the first exchange, then 1, 2...
    static func save(_ data: Data, to url: URL, replacing old: Data?, onSwap: ((Int) -> Void)? = nil) throws {
        // What can't be read again can't be undone either.
        guard data.count <= maxSize else { throw SetupError.write }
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
            func swap(_ count: Int) throws {
                onSwap?(count)
                guard renamex_np(temp.path, url.path, UInt32(RENAME_SWAP)) == 0 else { keepsTemp = count > 0; throw SetupError.write }
            }
            // Trade places, then look at what was really there: the app may have saved just now.
            var placed = Identity(temp)
            try swap(0)
            let displaced = Identity(temp)
            if (try? read(temp)).flatMap({ $0 }) == old {
                // An app that had the file open still writes to the old one. Give it a moment.
                var waits = 0
                while waits < 10, Identity(temp) == displaced { usleep(50_000); waits += 1 }
                if waits == 10 { return }
            }
            // It had. Its file goes back, and should it have saved yet again meanwhile, that one does.
            for count in 1...20 {
                let theirs = Identity(temp)
                try swap(count)
                if Identity(temp) == placed { throw SetupError.changed }
                placed = theirs
            }
            keepsTemp = true
            throw SetupError.write
        } else {
            guard link(temp.path, url.path) == 0 else { throw SetupError.changed }
        }
    }
}
