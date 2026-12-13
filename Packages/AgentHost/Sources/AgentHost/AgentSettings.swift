import AgentStore
import Foundation

/// Who this agent is (`agent.json`, unsigned: nothing secret). The agent ID
/// survives restarts; the key lives in the Keychain under `identityLabel`.
public struct AgentRecord: Codable, Sendable, Equatable {
    public var agentID: UUID
    public var hardwareUUID: String?
    public var createdAt: Date

    public init(agentID: UUID = UUID(), hardwareUUID: String?, createdAt: Date = Date()) {
        self.agentID = agentID
        self.hardwareUUID = hardwareUUID
        self.createdAt = createdAt
    }
}

/// Where the agent keeps its files (docs 4.15).
public enum AgentPaths {
    public static var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacBridge", isDirectory: true)
    }
}
