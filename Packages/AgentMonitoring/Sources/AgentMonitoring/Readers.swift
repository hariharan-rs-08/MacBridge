import Darwin
import Foundation
import IOKit
import IOKit.ps

// Readers promoted from spike S6 (Tier 1 public APIs, ADR-018). Checked
// against top, vm_stat, netstat, df and pmset in the spike.

// MARK: - CPU

/// Cumulative ticks for one core (32-bit counters that wrap).
struct CPUTicks: Sendable {
    var user: UInt32, system: UInt32, idle: UInt32, nice: UInt32
}

struct CPUUsage: Sendable {
    var user: Double, system: Double, idle: Double   // % of the whole machine
    var perCore: [Double]                            // busy % per core
    var busy: Double { user + system }
}

enum CPUSampler {
    /// `host_processor_info(PROCESSOR_CPU_LOAD_INFO)`: ticks per core.
    static func ticks() -> [CPUTicks] {
        var coreCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &coreCount, &info, &infoCount) == KERN_SUCCESS,
              let info
        else { return [] }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        let stride = Int(CPU_STATE_MAX)
        return (0..<Int(coreCount)).map { core in
            let base = core * stride
            return CPUTicks(
                user: UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
                system: UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
                idle: UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
                nice: UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
            )
        }
    }

    /// Usage between two samples. `&-` makes a counter that wrapped between the
    /// samples still give the right difference.
    static func usage(from a: [CPUTicks], to b: [CPUTicks]) -> CPUUsage {
        var user = 0.0, system = 0.0, idle = 0.0
        var perCore: [Double] = []
        for (x, y) in zip(a, b) {
            let u = Double(y.user &- x.user) + Double(y.nice &- x.nice)
            let s = Double(y.system &- x.system)
            let i = Double(y.idle &- x.idle)
            let total = u + s + i
            perCore.append(total > 0 ? (u + s) / total * 100 : 0)
            user += u; system += s; idle += i
        }
        let all = max(user + system + idle, 1)
        return CPUUsage(user: user / all * 100, system: system / all * 100, idle: idle / all * 100, perCore: perCore)
    }

    /// Performance and efficiency core counts (Apple silicon).
    static func coreLayout() -> (performance: Int?, efficiency: Int?) {
        (Sysctl.int("hw.perflevel0.logicalcpu"), Sysctl.int("hw.perflevel1.logicalcpu"))
    }
}

// MARK: - Memory

/// Memory in Activity Monitor's terms.
struct MemoryReading: Sendable {
    var physical: UInt64
    var appMemory: UInt64      // anonymous (internal) pages minus purgeable
    var wired: UInt64
    var compressed: UInt64     // pages held by the compressor
    var cached: UInt64         // file-backed + purgeable
    var swapUsed: UInt64
    var pressureLevel: Int     // 1 normal, 2 warning, 4 critical
    var used: UInt64 { appMemory + wired + compressed }   // Activity Monitor "Memory Used"

    var pressure: String {
        switch pressureLevel {
        case 1: "normal"
        case 2: "warning"
        case 4: "critical"
        default: "unknown (\(pressureLevel))"
        }
    }
}

enum MemorySampler {
    static func read() -> MemoryReading? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let page = UInt64(pageSize)

        let anonymous = UInt64(stats.internal_page_count)
        let purgeable = UInt64(stats.purgeable_count)
        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0)

        return MemoryReading(
            physical: UInt64(Sysctl.int64("hw.memsize") ?? 0),
            appMemory: (anonymous > purgeable ? anonymous - purgeable : 0) * page,
            wired: UInt64(stats.wire_count) * page,
            compressed: UInt64(stats.compressor_page_count) * page,
            cached: (UInt64(stats.external_page_count) + purgeable) * page,
            swapUsed: swap.xsu_used,
            pressureLevel: Sysctl.int("kern.memorystatus_vm_pressure_level") ?? 0
        )
    }
}

// MARK: - Network

struct InterfaceCounters: Sendable {
    var rx: UInt64, tx: UInt64
}

enum NetworkSampler {
    /// 64-bit byte counters per interface, from the interface MIB
    /// (`CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, index, IFDATA_GENERAL`).
    ///
    /// Spike finding: `NET_RT_IFLIST2` also returns `if_data64`, but on macOS 26
    /// its byte counters came back truncated to 32 bits for this (unentitled)
    /// process (53,034,514,616 read as 1,494,907,064 = value mod 2^32), so they
    /// wrap at 4 GiB. The interface MIB returns the full values, matching netstat.
    static func counters() -> [String: InterfaceCounters] {
        guard let list = if_nameindex() else { return [:] }
        defer { if_freenameindex(list) }
        var result: [String: InterfaceCounters] = [:]
        var entry = list
        while entry.pointee.if_index != 0, let namePointer = entry.pointee.if_name {
            var mib: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, Int32(entry.pointee.if_index), IFDATA_GENERAL]
            var data = ifmibdata()
            var size = MemoryLayout<ifmibdata>.size
            if sysctl(&mib, UInt32(mib.count), &data, &size, nil, 0) == 0 {
                result[String(cString: namePointer)] = InterfaceCounters(rx: data.ifmd_data.ifi_ibytes, tx: data.ifmd_data.ifi_obytes)
            }
            entry += 1
        }
        return result
    }
}

// MARK: - Disk

struct DriveCounters: Sendable {
    var read: UInt64, written: UInt64
}

struct DiskCapacity: Sendable {
    var total: Int64
    var availableForImportantUsage: Int64   // includes purgeable space the system can free
    var availableNow: Int64                 // what `df` calls available
}

/// A mounted local volume people can pick in Disk's options (S08Options).
public struct DiskVolume: Sendable, Equatable {
    /// "boot" for the startup volume, else the volume UUID (letters,
    /// digits and "-", so it can be part of a metric name).
    public var id: String
    public var name: String
    public var path: String

    public init(id: String, name: String, path: String) {
        self.id = id
        self.name = name
        self.path = path
    }

    public static let bootID = "boot"

    /// Mounted local volumes, the startup volume first.
    public static func mounted() -> [DiskVolume] { DiskSampler.volumes() }

    /// A metric-name-safe ID: "boot" for "/", else the UUID, else the name's
    /// letters and digits.
    public static func id(path: String, uuid: String?, name: String) -> String {
        if path == "/" { return bootID }
        let source = uuid ?? name
        let safe = String(source.lowercased().unicodeScalars.filter { ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || $0 == "-" }.map(Character.init))
        return safe.isEmpty ? "volume" : String(safe.prefix(64))
    }
}

enum DiskSampler {
    /// Mounted local volumes, the startup volume first (hidden system
    /// volumes, read-only and network volumes left out).
    static func volumes() -> [DiskVolume] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeUUIDStringKey, .volumeIsLocalKey, .volumeIsReadOnlyKey, .volumeIsBrowsableKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        var seen = Set<String>()
        var result: [DiskVolume] = []
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            let path = url.path
            if path != "/" {
                guard values.volumeIsLocal == true, values.volumeIsReadOnly != true, values.volumeIsBrowsable != false else { continue }
            }
            let name = values.volumeName ?? url.lastPathComponent
            let id = DiskVolume.id(path: path, uuid: values.volumeUUIDString, name: name)
            guard seen.insert(id).inserted else { continue }
            result.append(DiskVolume(id: id, name: name, path: path))
        }
        if !seen.contains(DiskVolume.bootID) {
            result.append(DiskVolume(id: DiskVolume.bootID, name: "Macintosh HD", path: "/"))
        }
        return result.sorted { ($0.id == DiskVolume.bootID ? 0 : 1, $0.name) < ($1.id == DiskVolume.bootID ? 0 : 1, $1.name) }
    }

    static func capacity(of path: String = "/") -> DiskCapacity? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        guard let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity,
              let important = values.volumeAvailableCapacityForImportantUsage,
              let now = values.volumeAvailableCapacity
        else { return nil }
        return DiskCapacity(total: Int64(total), availableForImportantUsage: important, availableNow: Int64(now))
    }

    /// Cumulative bytes read and written per physical drive (IOKit block
    /// storage drivers), by registry entry ID. Disk images are left out:
    /// their bytes are already counted on the drive holding the image.
    static func driveCounters() -> [UInt64: DriveCounters] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS else {
            return [:]
        }
        defer { IOObjectRelease(iterator) }
        var result: [UInt64: DriveCounters] = [:]
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var id: UInt64 = 0
            guard !isVirtual(service), IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS,
                  let stats = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? [String: Any] else { continue }
            result[id] = DriveCounters(read: (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0,
                                       written: (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0)
        }
        return result
    }

    /// A disk image or other virtual drive: the device above the driver
    /// says "Virtual Interface" as its physical interconnect.
    private static func isVirtual(_ service: io_object_t) -> Bool {
        let options = IOOptionBits(kIORegistryIterateParents | kIORegistryIterateRecursively)
        let found = IORegistryEntrySearchCFProperty(service, kIOServicePlane, "Protocol Characteristics" as CFString, kCFAllocatorDefault, options)
        return ((found as? [String: Any])?["Physical Interconnect"] as? String) == "Virtual Interface"
    }
}

// MARK: - Power and thermal

struct BatteryReading: Sendable {
    var percent: Int
    var charging: Bool
    var source: String
    /// Minutes until full or empty; nil while macOS is still estimating.
    var minutesToFull: Int? = nil
    var minutesToEmpty: Int? = nil
    var charged: Bool = false
}

enum PowerSampler {
    static func battery() -> BatteryReading? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let max = description[kIOPSMaxCapacityKey] as? Int, max > 0
            else { continue }
            func minutes(_ key: String) -> Int? {
                guard let value = description[key] as? Int, value >= 0 else { return nil }
                return value
            }
            return BatteryReading(
                percent: Int((Double(current) / Double(max) * 100).rounded()),
                charging: description[kIOPSIsChargingKey] as? Bool ?? false,
                source: description[kIOPSPowerSourceStateKey] as? String ?? "?",
                minutesToFull: minutes(kIOPSTimeToFullChargeKey),
                minutesToEmpty: minutes(kIOPSTimeToEmptyKey),
                charged: description[kIOPSIsChargedKey] as? Bool ?? false
            )
        }
        return nil
    }

    static var thermal: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }
}

// MARK: - sysctl helpers

enum Sysctl {
    static func int(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : nil
    }

    static func int64(_ name: String) -> Int64? {
        var value: Int64 = 0
        var size = MemoryLayout<Int64>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : nil
    }
}

/// CPU time used by this process (user + system), for the cost measurement.
enum SelfUsage {
    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    /// This process's memory footprint (what Activity Monitor shows per process).
    static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    static func residentBytes() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.stride / MemoryLayout<natural_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.resident_size : 0
    }
}
