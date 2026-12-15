import Darwin
import Foundation

public enum StoreIOError: Error, Sendable, Equatable {
    case posix(step: String, errno: Int32)
}

/// Crash-safe writes (docs 4.15): write a temporary file in the same folder,
/// `fsync`, rename over the target, `fsync` the folder. A crash leaves either
/// the old file or the new one, never half of either. Files are 0600, folders 0700.
public enum AtomicFile {
    public static func write(_ data: Data, to url: URL) throws(StoreIOError) {
        do {
            try writeUnlogged(data, to: url)
        } catch {
            Log.store.error("Atomic write to \(url.path) failed: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    private static func writeUnlogged(_ data: Data, to url: URL) throws(StoreIOError) {
        let folder = url.deletingLastPathComponent()
        try makeFolder(folder)
        let temporary = folder.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw .posix(step: "open", errno: errno) }
        var failure: StoreIOError?
        data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    failure = .posix(step: "write", errno: errno)
                    return
                }
                offset += written
            }
        }
        if failure == nil, fcntl(fd, F_FULLFSYNC) != 0, fsync(fd) != 0 { failure = .posix(step: "fsync", errno: errno) }
        close(fd)
        if let failure {
            unlink(temporary.path)
            throw failure
        }
        guard rename(temporary.path, url.path) == 0 else {
            let code = errno
            unlink(temporary.path)
            throw .posix(step: "rename", errno: code)
        }
        let dirFD = open(folder.path, O_RDONLY | O_CLOEXEC)
        if dirFD >= 0 {
            fsync(dirFD)
            close(dirFD)
        }
    }

    public static func makeFolder(_ folder: URL) throws(StoreIOError) {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            throw .posix(step: "mkdir", errno: Int32((error as NSError).code))
        }
    }
}
