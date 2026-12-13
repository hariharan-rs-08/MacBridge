import Foundation

/// Apple's command-line tools, used only to check our numbers (never by the agent).
enum Reference {
    static func run(_ path: String, _ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    /// `top -l 2 -n 0 -s 1`: busy % (user + sys) from the second sample.
    static func topCPU(_ output: String) -> (user: Double, system: Double)? {
        guard let line = output.split(separator: "\n").last(where: { $0.hasPrefix("CPU usage:") }) else { return nil }
        let numbers = line.matches(of: /([\d.]+)%/).compactMap { Double($0.output.1) }
        return numbers.count >= 2 ? (numbers[0], numbers[1]) : nil
    }

    /// `top -l 1 -n 0`: the PhysMem line, for context ("used" there includes cached files).
    static func topPhysMem(_ output: String) -> String? {
        output.split(separator: "\n").first { $0.hasPrefix("PhysMem:") }.map(String.init)
    }

    /// `vm_stat`: Activity Monitor's components rebuilt from vm_stat's page counts.
    static func vmStat(_ output: String) -> (app: UInt64, wired: UInt64, compressed: UInt64)? {
        guard let pageMatch = output.firstMatch(of: /page size of (\d+) bytes/),
              let page = UInt64(pageMatch.output.1) else { return nil }
        var pages: [String: UInt64] = [:]
        for line in output.split(separator: "\n") {
            if let match = line.firstMatch(of: /^"?(.+?)"?:\s+(\d+)\.?$/) {
                pages[String(match.output.1)] = UInt64(match.output.2)
            }
        }
        guard let anonymous = pages["Anonymous pages"], let purgeable = pages["Pages purgeable"],
              let wired = pages["Pages wired down"], let compressor = pages["Pages occupied by compressor"]
        else { return nil }
        return ((anonymous > purgeable ? anonymous - purgeable : 0) * page, wired * page, compressor * page)
    }

    /// `netstat -ibn -I <if>`: the link row's Ibytes/Obytes.
    static func netstatBytes(_ output: String) -> (rx: UInt64, tx: UInt64)? {
        let lines = output.split(separator: "\n").map { $0.split(separator: " ", omittingEmptySubsequences: true).map(String.init) }
        guard let header = lines.first, let rxIndex = header.firstIndex(of: "Ibytes"), let txIndex = header.firstIndex(of: "Obytes"),
              let row = lines.dropFirst().first(where: { $0.count > 2 && $0[2].hasPrefix("<Link") })
        else { return nil }
        // The link row has the same columns as the header when it carries an address.
        let shift = row.count - header.count
        guard rxIndex + shift < row.count, txIndex + shift < row.count,
              let rx = UInt64(row[rxIndex + shift]), let tx = UInt64(row[txIndex + shift]) else { return nil }
        return (rx, tx)
    }

    /// `df -k /`: available bytes.
    static func dfAvailable(_ output: String) -> Int64? {
        let lines = output.split(separator: "\n")
        guard lines.count >= 2 else { return nil }
        let columns = lines[1].split(separator: " ", omittingEmptySubsequences: true)
        return columns.count >= 4 ? Int64(columns[3]).map { $0 * 1024 } : nil
    }

    /// `pmset -g batt`: battery %.
    static func pmsetBattery(_ output: String) -> Int? {
        output.firstMatch(of: /(\d+)%;/).flatMap { Int($0.output.1) }
    }
}
