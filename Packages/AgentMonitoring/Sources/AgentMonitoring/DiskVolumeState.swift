import AgentRuntime
import BridgeProtocol
import AppKit
import Foundation

/// The `disk` state topic: `disk.volumes`, the choices of Disk's volume
/// option (rows `id`, `label`; the startup volume is `boot`, the option's
/// default). Each volume's space is published as metrics with its ID
/// (`disk.available.<id>`, `disk.usedPercent.<id>`, …). Register it with
/// the `StateHub` beside the other providers.
public final class DiskVolumeState: StateProvider, @unchecked Sendable {
    public let changes: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation
    private let list: @Sendable () -> [DiskVolume]
    private var observers: [NSObjectProtocol] = []

    public init(volumes: @escaping @Sendable () -> [DiskVolume] = { DiskVolume.mounted() }, watchMounts: Bool = true) {
        list = volumes
        (changes, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        guard watchMounts else { return }
        // Mounting or ejecting a disk changes the choices.
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { [continuation] _ in
                Log.monitoring.info("Volumes changed; Disk's volume choices will be sent again")
                continuation.yield()
            })
        }
    }

    deinit {
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        continuation.finish()
    }

    public var topics: [String: Set<PermissionID>] { ["disk": [.metricsRead]] }

    public func values(for topic: String) async -> [String: StateItem] {
        guard topic == "disk" else { return [:] }
        return ["disk.volumes": .rows(Self.rows(list()))]
    }

    static func rows(_ volumes: [DiskVolume]) -> [[String: ParamValue]] {
        volumes.map { ["id": .string($0.id), "label": .string($0.name)] }
    }
}
