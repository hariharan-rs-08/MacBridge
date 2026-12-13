import Darwin
import Foundation

public struct BuildTask: Sendable, Equatable {
    public var pid: Int32
    public var name: String
    public var seconds: Int

    public init(pid: Int32, name: String, seconds: Int) {
        self.pid = pid
        self.name = name
        self.seconds = seconds
    }
}

/// Long-running developer tasks of this user (FR-08): builds and tests in
/// progress, from the process table (libproc, public).
public enum BuildTasks {
    static let names: Set<String> = ["xcodebuild", "swift-build", "swift-test", "swift-frontend", "xctest", "carthage", "pod", "fastlane"]

    public static func running(now: Date = Date()) -> [BuildTask] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(count) + 32)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard filled > 0 else { return [] }
        let uid = getuid()
        var tasks: [BuildTask] = []
        var seen = Set<String>()
        for pid in pids.prefix(Int(filled)) where pid > 0 {
            var info = proc_bsdinfo()
            let size = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
            guard size == Int32(MemoryLayout<proc_bsdinfo>.size), info.pbi_uid == uid else { continue }
            let name = withUnsafeBytes(of: info.pbi_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            guard names.contains(name) else { continue }
            // swift-frontend runs many at once; show it once.
            guard name != "swift-frontend" || seen.insert(name).inserted else { continue }
            let started = Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec))
            tasks.append(BuildTask(pid: pid, name: name, seconds: max(0, Int(now.timeIntervalSince(started)))))
        }
        return tasks.sorted { $0.seconds > $1.seconds }
    }
}
