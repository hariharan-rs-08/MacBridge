import Foundation

/// Test summaries by bundle and modification date: `xcresulttool` starts a
/// process per bundle, and a finished bundle never changes.
public actor TestRunCache {
    private struct Entry {
        let modified: Date
        /// Nil when the bundle couldn't be read (a run still being written).
        let run: TestRun?
        let readAt: Date
    }

    /// A bundle that couldn't be read is tried again after this.
    static let retryAge: TimeInterval = 30

    private var entries: [URL: Entry] = [:]
    private let bundles: @Sendable ([URL]) -> [URL]
    private let modified: @Sendable (URL) -> Date
    private let summary: @Sendable (URL) async -> TestRun?
    private let now: @Sendable () -> Date

    public init() {
        self.init(bundles: { TestResults.newestBundles(in: $0) },
                  modified: { (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast },
                  summary: { await TestResults.summary(of: $0) })
    }

    init(bundles: @escaping @Sendable ([URL]) -> [URL], modified: @escaping @Sendable (URL) -> Date,
         summary: @escaping @Sendable (URL) async -> TestRun?, now: @escaping @Sendable () -> Date = { Date() }) {
        self.bundles = bundles
        self.modified = modified
        self.summary = summary
        self.now = now
    }

    /// The newest runs under `folders`, reading only new or changed bundles.
    public func runs(in folders: [URL]) async -> [TestRun] {
        let newest = bundles(folders)
        var kept: [URL: Entry] = [:]
        for bundle in newest {
            let date = modified(bundle)
            if let entry = entries[bundle], entry.modified == date,
               entry.run != nil || now().timeIntervalSince(entry.readAt) < Self.retryAge {
                kept[bundle] = entry
            } else {
                kept[bundle] = Entry(modified: date, run: await summary(bundle), readAt: now())
            }
        }
        entries = kept          // bundles no longer among the newest are forgotten
        return newest.compactMap { kept[$0]?.run }
    }
}
