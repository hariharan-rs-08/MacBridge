import Foundation

/// One failing test of a run (S06Developer, "Failed Tests").
public struct TestFailure: Sendable, Equatable {
    /// "testReconnectAfterSleep" (without "()").
    public var name: String
    /// The test target, when xcresulttool names it.
    public var target: String?
    /// The first line of the failure ("Timed out after 10 s waiting for the connection.").
    public var message: String

    public init(name: String, target: String? = nil, message: String) {
        self.name = name
        self.target = target
        self.message = message
    }
}

public struct TestRun: Sendable, Equatable {
    public var title: String
    public var result: String          // "Passed", "Failed", …
    public var passed: Int
    public var failed: Int
    public var skipped: Int
    public var finished: Date?
    /// Failing tests with their messages (at most `TestResults.maxFailures`).
    public var failures: [TestFailure]

    public init(title: String, result: String, passed: Int, failed: Int, skipped: Int, finished: Date?, failures: [TestFailure] = []) {
        self.title = title
        self.result = result
        self.passed = passed
        self.failed = failed
        self.skipped = skipped
        self.finished = finished
        self.failures = failures
    }

    public var total: Int { passed + failed + skipped }
}

/// The newest Xcode test results in the chosen folders, through
/// `xcresulttool get test-results summary` (documented tool, ADR-018 tier 2).
public enum TestResults {
    /// Newest `.xcresult` bundles under `folders` (DerivedData layout:
    /// `<project>/Logs/Test/*.xcresult`, or bundles directly in a folder).
    public static func newestBundles(in folders: [URL], limit: Int = 5) -> [URL] {
        let fm = FileManager.default
        var bundles: [(URL, Date)] = []
        for folder in folders {
            let candidates = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).flatMap { child -> [URL] in
                if child.pathExtension == "xcresult" { return [child] }
                let tests = child.appendingPathComponent("Logs/Test")
                return ((try? fm.contentsOfDirectory(at: tests, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "xcresult" }
            }
            for bundle in candidates {
                let date = (try? bundle.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                bundles.append((bundle, date))
            }
        }
        return bundles.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    public static func summary(of bundle: URL, timeout: TimeInterval = 15) async -> TestRun? {
        let output: ToolRunner.Output
        do {
            output = try await ToolRunner.run("/usr/bin/xcrun", ["xcresulttool", "get", "test-results", "summary", "--path", bundle.path, "--compact"],
                                              timeout: timeout)
        } catch {
            Log.developer.debug("Test summary of \(bundle.path) unavailable: \(String(describing: error), privacy: .public)")
            return nil
        }
        guard let run = parse(Data(output.text.utf8)) else {
            Log.developer.debug("Test summary of \(bundle.path) didn't decode")
            return nil
        }
        return run
    }

    public static let maxFailures = 20

    static func parse(_ data: Data) -> TestRun? {
        struct Summary: Decodable {
            struct Failure: Decodable {
                let testName: String?
                let targetName: String?
                let failureText: String?
                let testIdentifierString: String?
            }
            let title: String?
            let result: String?
            let passedTests: Int?
            let failedTests: Int?
            let skippedTests: Int?
            let finishTime: Double?
            let testFailures: [Failure]?
        }
        guard let summary = try? JSONDecoder().decode(Summary.self, from: data), let result = summary.result else { return nil }
        let title = (summary.title ?? "Tests").replacingOccurrences(of: "Test - ", with: "")
        let failures = (summary.testFailures ?? []).prefix(maxFailures).compactMap { failure -> TestFailure? in
            let raw = failure.testName ?? failure.testIdentifierString?.split(separator: "/").last.map(String.init)
            guard let raw, !raw.isEmpty else { return nil }
            return TestFailure(name: readableName(raw), target: failure.targetName, message: firstLine(failure.failureText))
        }
        return TestRun(title: title, result: result, passed: summary.passedTests ?? 0, failed: summary.failedTests ?? 0,
                       skipped: summary.skippedTests ?? 0, finished: summary.finishTime.map { Date(timeIntervalSince1970: $0) },
                       failures: Array(failures))
    }

    /// "testReconnectAfterSleep()" -> "testReconnectAfterSleep".
    static func readableName(_ name: String) -> String {
        String((name.hasSuffix("()") ? String(name.dropLast(2)) : name).prefix(120))
    }

    /// The failure's first non-empty line, shortened; "No message." when there is none.
    static func firstLine(_ text: String?) -> String {
        let line = (text ?? "").split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        guard let line else { return "No message." }
        return line.count > 180 ? String(line.prefix(179)) + "…" : line
    }
}
