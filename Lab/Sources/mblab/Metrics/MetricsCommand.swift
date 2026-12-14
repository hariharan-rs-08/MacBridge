import Darwin
import Foundation
import Synchronization

/// S6: metric readers checked against system tools.
enum MetricsCommand {
    static func run(_ arguments: [String]) {
        // mblab metrics [report] compare every metric with Apple's tools (PASS/FAIL per check)
        // mblab metrics watch    print Activity Monitor-style figures every 2 s, to compare by eye
        // mblab metrics loadtest busy a known number of cores and allocate a known amount of memory
        // mblab metrics cost [s] CPU and memory cost of sampling everything once a second


        func bytes(_ value: UInt64) -> String { Int64(value).formatted(.byteCount(style: .memory)) }
        func bytes(_ value: Int64) -> String { value.formatted(.byteCount(style: .memory)) }
        func pct(_ value: Double) -> String { String(format: "%.1f%%", value) }

        nonisolated(unsafe) var failures = 0   // single-threaded tool
        func check(_ name: String, _ ours: String, _ reference: String, _ pass: Bool?, _ note: String = "") {
            let verdict = pass.map { $0 ? "PASS" : "FAIL" } ?? "info"
            if pass == false { failures += 1 }
            print("  \(verdict.padding(toLength: 4, withPad: " ", startingAt: 0))  \(name.padding(toLength: 26, withPad: " ", startingAt: 0)) ours \(ours.padding(toLength: 18, withPad: " ", startingAt: 0)) reference \(reference)\(note.isEmpty ? "" : "   (\(note))")")
        }

        // MARK: - Report

        func report() {
            let layout = CPUSampler.coreLayout()
            let before = CPUSampler.ticks()
            print("mblab metrics report, \(Date().formatted(date: .abbreviated, time: .standard))")
            print("Cores: \(before.count)" + (layout.performance.map { " (\($0) performance + \(layout.efficiency ?? 0) efficiency)" } ?? ""))

            print("\nCPU (same ~1 s interval as top; top itself adds a little load)")
            let top = Reference.run("/usr/bin/top", ["-l", "2", "-n", "0", "-s", "1"])
            let usage = CPUSampler.usage(from: before, to: CPUSampler.ticks())
            if let ref = Reference.topCPU(top) {
                let diff = abs(usage.busy - (ref.user + ref.system))
                check("busy (user + system)", pct(usage.busy), pct(ref.user + ref.system) + " from top", diff <= 10, "diff \(pct(diff)), tolerance 10 points")
                check("user / system", "\(pct(usage.user)) / \(pct(usage.system))", "\(pct(ref.user)) / \(pct(ref.system))", nil)
            } else {
                check("busy (user + system)", pct(usage.busy), "top unreadable", false)
            }
            print("        per core: " + usage.perCore.map { String(format: "%.0f", $0) }.joined(separator: " "))

            print("\nMemory (Activity Monitor: Memory Used = App Memory + Wired + Compressed)")
            let vm = Reference.vmStat(Reference.run("/usr/bin/vm_stat", []))
            if let ours = MemorySampler.read() {
                func close(_ a: UInt64, _ b: UInt64) -> Bool { a > b ? a - b <= max(b / 50, 64 << 20) : b - a <= max(a / 50, 64 << 20) }
                if let vm {
                    check("app memory", bytes(ours.appMemory), bytes(vm.app) + " from vm_stat", close(ours.appMemory, vm.app), "within 2% or 64 MB")
                    check("wired", bytes(ours.wired), bytes(vm.wired), close(ours.wired, vm.wired))
                    check("compressed", bytes(ours.compressed), bytes(vm.compressed), close(ours.compressed, vm.compressed))
                } else {
                    check("vm_stat", "–", "unreadable", false)
                }
                check("memory used", bytes(ours.used), "compare with Activity Monitor", nil)
                check("physical / cached / swap", "\(bytes(ours.physical)) / \(bytes(ours.cached)) / \(bytes(ours.swapUsed))", "", nil)
                check("pressure", ours.pressure, "", nil)
                if let phys = Reference.topPhysMem(Reference.run("/usr/bin/top", ["-l", "1", "-n", "0"])) {
                    print("        top says: \(phys)   (top's \"used\" also counts cached files)")
                }
            } else {
                check("memory", "unreadable", "", false)
            }

            print("\nNetwork (64-bit counters)")
            let counters = NetworkSampler.counters()
            if let en0 = counters["en0"], let ref = Reference.netstatBytes(Reference.run("/usr/sbin/netstat", ["-ibn", "-I", "en0"])) {
                let ok = ref.rx >= en0.rx && ref.rx - en0.rx < 5_000_000 && ref.tx >= en0.tx && ref.tx - en0.tx < 5_000_000
                check("en0 bytes in / out", "\(bytes(en0.rx)) / \(bytes(en0.tx))", "\(bytes(ref.rx)) / \(bytes(ref.tx)) from netstat", ok, "interface MIB; read moments apart")
                if let route = NetworkSampler.routeListCounters()["en0"] {
                    let wrapped = en0.rx & 0xFFFF_FFFF
                    let truncated = en0.rx > 0xFFFF_FFFF && (route.rx > wrapped ? route.rx - wrapped : wrapped - route.rx) < 50_000_000
                    check("IFLIST2 en0 in (old)", bytes(route.rx), truncated ? "= full value mod 2^32" : "", nil,
                          truncated ? "truncated to 32 bits: don't use this route" : "not truncated here")
                }
            } else {
                check("en0 counters", counters["en0"] == nil ? "no en0" : "ok", "netstat unreadable", false)
            }

            print("\nDisk")
            if let disk = DiskSampler.capacity(), let df = Reference.dfAvailable(Reference.run("/bin/df", ["-k", "/"])) {
                let diff = abs(disk.availableNow - df)
                check("available now", bytes(disk.availableNow), bytes(df) + " from df", diff <= 1 << 30, "within 1 GB")
                check("available incl. purgeable", bytes(disk.availableForImportantUsage), "what Finder shows", nil)
                check("total", bytes(disk.total), "", nil)
            }
            let io1 = DiskSampler.ioBytes(); Thread.sleep(forTimeInterval: 1); let io2 = DiskSampler.ioBytes()
            check("I/O read / write per s", "\(bytes(io2.read &- io1.read)) / \(bytes(io2.written &- io1.written))", "", nil)

            print("\nPower and thermal")
            if let battery = PowerSampler.battery() {
                let ref = Reference.pmsetBattery(Reference.run("/usr/bin/pmset", ["-g", "batt"]))
                check("battery", "\(battery.percent)% \(battery.charging ? "charging" : "") \(battery.source)",
                      ref.map { "\($0)% from pmset" } ?? "pmset unreadable", ref.map { abs($0 - battery.percent) <= 1 })
            } else {
                check("battery", "none (desktop Mac?)", "", nil)
            }
            check("thermal state", PowerSampler.thermal, "", nil)

            print("\n\(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")")
        }

        // MARK: - Watch

        func watch() {
            print("Activity Monitor-style figures every 2 s. Compare with Activity Monitor's CPU and Memory tabs. Ctrl-C to stop.")
            var previous = CPUSampler.ticks()
            var previousNet = NetworkSampler.counters()["en0"]
            while true {
                Thread.sleep(forTimeInterval: 2)
                let now = CPUSampler.ticks()
                let usage = CPUSampler.usage(from: previous, to: now)
                previous = now
                let memory = MemorySampler.read()
                let net = NetworkSampler.counters()["en0"]
                var line = "\(Date().formatted(date: .omitted, time: .standard))  CPU system \(pct(usage.system)) user \(pct(usage.user)) idle \(pct(usage.idle))"
                if let m = memory {
                    line += " | Memory used \(bytes(m.used)) (app \(bytes(m.appMemory)), wired \(bytes(m.wired)), compressed \(bytes(m.compressed))) pressure \(m.pressure)"
                }
                if let a = previousNet, let b = net {
                    line += " | en0 down \(bytes((b.rx &- a.rx) / 2))/s up \(bytes((b.tx &- a.tx) / 2))/s"
                }
                previousNet = net
                print(line)
            }
        }

        // MARK: - Load test

        final class StopFlag: Sendable {
            let stop = Atomic<Bool>(false)
        }

        func loadTest() {
            print("Load test: busy a known number of cores, then allocate a known amount of memory.\n")

            let cores = CPUSampler.ticks().count
            let busyThreads = max(1, cores / 4)
            let base1 = CPUSampler.ticks(); Thread.sleep(forTimeInterval: 2)
            let baseline = CPUSampler.usage(from: base1, to: CPUSampler.ticks()).busy

            let flag = StopFlag()
            for _ in 0..<busyThreads {
                let thread = Thread {
                    var x: UInt64 = 0
                    while !flag.stop.load(ordering: .relaxed) { x &+= 1 }
                    _ = x
                }
                thread.start()
            }
            Thread.sleep(forTimeInterval: 0.5)
            let load1 = CPUSampler.ticks(); Thread.sleep(forTimeInterval: 2)
            let loaded = CPUSampler.usage(from: load1, to: CPUSampler.ticks())
            flag.stop.store(true, ordering: .relaxed)

            let expected = min(100, baseline + Double(busyThreads) / Double(cores) * 100)
            let fullCores = loaded.perCore.filter { $0 > 90 }.count
            print("CPU: \(busyThreads) busy thread(s) on \(cores) cores")
            check("busy with load", pct(loaded.busy), "expected ≈ \(pct(expected)) (idle \(pct(baseline)) + \(busyThreads)/\(cores))",
                  abs(loaded.busy - expected) <= 10, "tolerance 10 points")
            check("cores above 90%", "\(fullCores)", "expected ≥ \(busyThreads)", fullCores >= busyThreads)

            Thread.sleep(forTimeInterval: 1)
            guard let before = MemorySampler.read() else { print("memory unreadable"); return }
            let size = Int(min(512 << 20, before.physical / 20))
            print("\nMemory: allocating \(bytes(UInt64(size))) of random (incompressible) data; pressure before: \(before.pressure)")
            let footprintBefore = SelfUsage.footprint()
            // A repeated byte compresses to almost nothing; random data can't be compressed.
            let block = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16384)
            arc4random_buf(block, size)
            Thread.sleep(forTimeInterval: 1)
            let during = MemorySampler.read()!
            let footprintGrew = Int64(SelfUsage.footprint()) - Int64(footprintBefore)
            let vmDuring = Reference.vmStat(Reference.run("/usr/bin/vm_stat", []))
            let ours = MemorySampler.read()!
            block.deallocate()
            Thread.sleep(forTimeInterval: 1)
            let after = MemorySampler.read()!

            check("our footprint grew by", bytes(footprintGrew), "expected ≈ \(bytes(UInt64(size)))",
                  abs(footprintGrew - Int64(size)) <= Int64(size) / 10, "the allocation is resident; tolerance 10%")
            if let vm = vmDuring {
                func close(_ a: UInt64, _ b: UInt64) -> Bool { a > b ? a - b <= max(b / 50, 64 << 20) : b - a <= max(a / 50, 64 << 20) }
                check("under load: app memory", bytes(ours.appMemory), bytes(vm.app) + " from vm_stat", close(ours.appMemory, vm.app), "within 2% or 64 MB")
                check("under load: compressed", bytes(ours.compressed), bytes(vm.compressed), close(ours.compressed, vm.compressed))
            }
            let grew = Int64(during.used) - Int64(before.used)
            let released = Int64(during.used) - Int64(after.used)
            // Not a pass/fail check: on a live Mac other processes grow and shrink, and
            // macOS compresses or reclaims their memory to make room, so the system total
            // moves by less than the allocation. Accuracy is shown by the two checks
            // above (our footprint, and agreement with vm_stat under load).
            check("memory used grew / released", "\(bytes(grew)) / \(bytes(released))", "allocation \(bytes(UInt64(size)))", nil,
                  "system total also reflects other apps; pressure \(during.pressure)")
            check("app memory before/during/after", "\(bytes(before.appMemory)) / \(bytes(during.appMemory)) / \(bytes(after.appMemory))", "", nil)

            print("\n\(failures == 0 ? "ALL LOAD CHECKS PASSED" : "\(failures) CHECK(S) FAILED")")
        }

        // MARK: - Cost

        func cost(seconds: Int) {
            // 1. Each source on its own.
            var previous = CPUSampler.ticks()
            let sources: [(String, () -> Void)] = [
                ("cpu", { let now = CPUSampler.ticks(); _ = CPUSampler.usage(from: previous, to: now); previous = now }),
                ("memory", { _ = MemorySampler.read() }),
                ("network", { _ = NetworkSampler.counters() }),
                ("disk I/O", { _ = DiskSampler.ioBytes() }),
                ("disk capacity", { _ = DiskSampler.capacity() }),
                ("battery", { _ = PowerSampler.battery() }),
            ]
            print("CPU time per read (median of 5):")
            for (name, read) in sources {
                var times: [Double] = []
                for _ in 0..<5 {
                    let t0 = SelfUsage.cpuSeconds(); read(); times.append((SelfUsage.cpuSeconds() - t0) * 1000)
                    Thread.sleep(forTimeInterval: 0.2)
                }
                times.sort()
                print(String(format: "  %-14@ %.2f ms", name as NSString, times[2]))
            }

            // 2. The Balanced profile from docs 4.9: CPU, memory, network every 2 s;
            //    disk I/O every 5 s; disk capacity and power every 30 s.
            let schedule: [(String, Int)] = [("cpu", 2), ("memory", 2), ("network", 2), ("disk I/O", 5), ("disk capacity", 30), ("battery", 30)]
            print("\nBalanced profile for \(seconds) s...")
            let cpuStart = SelfUsage.cpuSeconds()
            let wallStart = Date()
            for second in 0..<seconds {
                Thread.sleep(forTimeInterval: 1)
                for (name, every) in schedule where second % every == 0 {
                    sources.first { $0.0 == name }?.1()
                }
            }
            let cpu = SelfUsage.cpuSeconds() - cpuStart
            let wall = Date().timeIntervalSince(wallStart)
            let percent = cpu / wall * 100
            print(String(format: "Average CPU: %.3f%% of one core", percent))
            check("sampling cost (Balanced)", String(format: "%.3f%%", percent), "target < 0.5% of one core (doc 1.8)", percent < 0.5)
            print("Resident memory: \(bytes(SelfUsage.residentBytes()))")
        }

        switch arguments.first {
        case "watch": watch()
        case "loadtest": loadTest(); exit(failures == 0 ? 0 : 1)
        case "cost": cost(seconds: arguments.dropFirst().first.flatMap(Int.init) ?? 60); exit(failures == 0 ? 0 : 1)
        case nil, "report": report(); exit(failures == 0 ? 0 : 1)
        default: print("usage: mblab metrics [report | watch | loadtest | cost [seconds]]"); exit(2)
        }
    }
}
