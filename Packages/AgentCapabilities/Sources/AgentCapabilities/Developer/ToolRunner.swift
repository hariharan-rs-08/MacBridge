import Foundation

/// Runs a developer tool the way docs 6.7 requires: an absolute path, a
/// fixed argument list, no shell, a reduced environment, a timeout and an
/// output cap.
public enum ToolRunner {
    public struct Output: Sendable {
        public var status: Int32
        public var text: String
    }

    public enum Failure: Error, Sendable, Equatable {
        case couldNotStart
        case timedOut
        case failed(Int32)
    }

    /// `directory`: the working folder (default: the app's).
    public static func run(_ executable: String, _ arguments: [String], environment: [String: String] = [:],
                           directory: URL? = nil, timeout: TimeInterval, outputLimit: Int = 1 << 20) async throws(Failure) -> Output {
        let started = Date()
        let tool = URL(fileURLWithPath: executable).lastPathComponent
        let result: Result<Output, Failure> = await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            if let directory { process.currentDirectoryURL = directory }
            process.environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory(), "LANG": "en_US.UTF-8"].merging(environment) { _, new in new }
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            let lock = NSLock()
            nonisolated(unsafe) var finished = false
            let collected = Collected()
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty { handle.readabilityHandler = nil } else { collected.append(chunk, limit: outputLimit) }
            }
            @Sendable func finish(_ result: Result<Output, Failure>) {
                let first = lock.withLock { () -> Bool in defer { finished = true }; return !finished }
                if first { continuation.resume(returning: result) }
            }
            process.terminationHandler = { process in
                pipe.fileHandleForReading.readabilityHandler = nil
                if let rest = try? pipe.fileHandleForReading.readToEnd() { collected.append(rest, limit: outputLimit) }
                let text = String(decoding: collected.data, as: UTF8.self)
                finish(process.terminationStatus == 0 ? .success(Output(status: 0, text: text)) : .failure(.failed(process.terminationStatus)))
            }
            do { try process.run() } catch { finish(.failure(.couldNotStart)) }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning { process.terminate() }
                finish(.failure(.timedOut))
            }
        }
        let seconds = Date().timeIntervalSince(started)
        switch result {
        case let .success(output):
            Log.developer.debug("Tool \(tool, privacy: .public) (\(arguments.joined(separator: " "))) exited 0 in \(seconds, format: .fixed(precision: 3), privacy: .public) s, \(output.text.utf8.count, privacy: .public) bytes")
        case .failure(.failed(let status)):
            Log.developer.info("Tool \(tool, privacy: .public) (\(arguments.joined(separator: " "))) exited \(status, privacy: .public) in \(seconds, format: .fixed(precision: 3), privacy: .public) s")
        case .failure(.timedOut):
            Log.developer.error("Tool \(tool, privacy: .public) (\(arguments.joined(separator: " "))) timed out after \(timeout, privacy: .public) s")
        case .failure(.couldNotStart):
            Log.developer.error("Tool \(tool, privacy: .public) couldn't start (\(executable))")
        }
        return try result.get()
    }

    final class Collected: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var data = Data()
        func append(_ chunk: Data, limit: Int) {
            lock.withLock {
                guard data.count < limit else { return }
                data.append(chunk.prefix(limit - data.count))
            }
        }
    }
}
