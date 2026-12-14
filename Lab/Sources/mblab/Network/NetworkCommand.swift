import CryptoKit
import Darwin
import Foundation
import Network

/// S3: network fingerprint from the router.
enum NetworkCommand {
    static func run(_ arguments: [String]) {
        // mblab net          fingerprint of the current network, once
        // mblab net watch    print a line on every network change (NWPathMonitor)
        // mblab net --show   print the router's full hardware address (default: masked)
        //
        // Fingerprint (ADR-019): SHA-256(localSalt ‖ interfaceType ‖ routerHardwareAddress ‖ subnet).
        // Falls back to interfaceType ‖ subnet ("less certain") when the router's
        // hardware address can't be read.

        let showFull = arguments.contains("--show")

        struct Fingerprint {
            let interface: String
            let interfaceType: String
            let family: String
            let gateway: String
            let routerAddress: [UInt8]?
            let subnet: String
            let hash: String
            let certain: Bool
            let readMs: Double
        }

        @Sendable func localSalt() -> Data {
            let dir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/MacBridgeLab", isDirectory: true)
            let file = dir.appendingPathComponent("netfp-salt")
            if let data = try? Data(contentsOf: file), data.count == 32 { return data }
            var bytes = [UInt8](repeating: 0, count: 32)
            _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? Data(bytes).write(to: file, options: .atomic)
            chmod(file.path, 0o600)
            return Data(bytes)
        }

        @Sendable func hex(_ bytes: [UInt8], masked: Bool) -> String {
            bytes.enumerated().map { i, b in masked && i >= 3 ? "xx" : String(format: "%02x", b) }.joined(separator: ":")
        }

        @Sendable func interfaceType(_ name: String, path: NWPath?) -> String {
            if let match = path?.availableInterfaces.first(where: { $0.name == name }) {
                switch match.type {
                case .wifi: return "wifi"
                case .wiredEthernet: return "ethernet"
                case .cellular: return "cellular"
                case .loopback: return "loopback"
                default: return "other"
                }
            }
            return "unknown"
        }

        @Sendable func currentFingerprint(path: NWPath?, salt: Data) -> Fingerprint? {
            let start = DispatchTime.now()
            for family in [AF_INET, AF_INET6] {
                guard let gateway = RoutingTable.defaultGateway(family: family),
                      let interface = Interfaces.name(index: gateway.interfaceIndex),
                      // VPN and tunnel interfaces are trusted separately (ADR-019).
                      !["utun", "ipsec", "ppp", "gif", "stf"].contains(where: { interface.hasPrefix($0) })
                else { continue }
                var router = RoutingTable.linkLayerAddress(of: gateway)
                if router == nil {
                    // Entry expired: make the kernel resolve it, then retry briefly.
                    NeighbourProbe.poke(gateway)
                    for _ in 0..<10 where router == nil {
                        usleep(100_000)
                        router = RoutingTable.linkLayerAddress(of: gateway)
                    }
                }
                let type = interfaceType(interface, path: path)
                let subnet = Interfaces.ipv4Subnet(of: interface) ?? "v6-only"
                var input = salt
                input.append(Data(type.utf8))
                if let router { input.append(Data(router)) }
                input.append(Data(subnet.utf8))
                let digest = SHA256.hash(data: input).map { String(format: "%02x", $0) }.joined()
                let ms = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
                return Fingerprint(
                    interface: interface, interfaceType: type, family: family == AF_INET ? "IPv4" : "IPv6",
                    gateway: gateway.text, routerAddress: router, subnet: subnet,
                    hash: String(digest.prefix(16)), certain: router != nil, readMs: ms
                )
            }
            return nil
        }

        @Sendable func describe(_ fp: Fingerprint?) -> String {
            guard let fp else { return "no default route (offline, or no gateway on this network)" }
            let router = fp.routerAddress.map { hex($0, masked: !showFull) } ?? "unreadable"
            return "fingerprint \(fp.hash)\(fp.certain ? "" : " (less certain)")  "
                + "[\(fp.interface) \(fp.interfaceType), \(fp.family) gateway \(fp.gateway), router \(router), subnet \(fp.subnet), read in \(String(format: "%.1f", fp.readMs)) ms]"
        }

        let timestamp: DateFormatter = {
            let f = DateFormatter()
            f.dateFormat = "HH:mm:ss.SSS"
            return f
        }()

        let salt = localSalt()

        if arguments.first == "watch" {
            print("Watching network changes. Ctrl-C to stop.")
            let monitor = NWPathMonitor()
            let queue = DispatchQueue(label: "lab.net")
            nonisolated(unsafe) var last: String?
            monitor.pathUpdateHandler = { path in
                let received = DispatchTime.now()
                let fp = path.status == .satisfied ? currentFingerprint(path: path, salt: salt) : nil
                let line = path.status == .satisfied ? describe(fp) : "no network (\(path.status))"
                let total = Double(DispatchTime.now().uptimeNanoseconds - received.uptimeNanoseconds) / 1_000_000
                let changed = last.map { $0 != fp?.hash } ?? true
                print("\(timestamp.string(from: Date()))  \(changed ? "CHANGE" : "same  ")  \(line)  (path update → fingerprint \(String(format: "%.0f", total)) ms)")
                last = fp?.hash
            }
            monitor.start(queue: queue)
            dispatchMain()
        } else {
            // The interface type (Wi-Fi/Ethernet) is part of the fingerprint, so read
            // it from the system first, exactly as watch mode does.
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in
                print(describe(currentFingerprint(path: path, salt: salt)))
                exit(0)
            }
            monitor.start(queue: DispatchQueue(label: "lab.net"))
            dispatchMain()
        }
    }
}
