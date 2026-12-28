import BridgeProtocol
import CompanionSession
import Foundation
@testable import CompanionHost

/// A session without a Mac: records what the widgets ask, and answers when
/// the test says so.
actor FakeWidgetSession: WidgetSession {
    private(set) var calls: [String] = []
    private(set) var subscriptions: [(op: OperationID, body: any BridgeBody)] = []
    private var waiting: [CheckedContinuation<CompanionSession.RequestError?, Never>] = []
    private var streams: [AsyncStream<IncomingMessage>.Continuation] = []
    var holdsCalls = false
    var catalog: WidgetCatalog?
    var agentClockOffset: TimeInterval? { 0 }

    init(catalog: WidgetCatalog? = nil, holdsCalls: Bool = false) {
        self.catalog = catalog
        self.holdsCalls = holdsCalls
    }

    func request<B: BridgeBody, R: BridgeBody>(_ op: OperationID, _ body: B, as type: R.Type,
                                               idem: UUID?) async throws(CompanionSession.RequestError) -> R {
        if op == .uiCatalog, let catalog, let answer = try? UICatalog.encoding(catalog) as? R { return answer }
        throw .notConnected
    }

    func call<B: BridgeBody>(_ op: OperationID, _ body: B, idem: UUID?) async throws(CompanionSession.RequestError) {
        calls.append(op.rawValue)
        guard holdsCalls else { return }
        if let error = await withCheckedContinuation({ waiting.append($0) }) { throw error }
    }

    func subscribe<B: BridgeBody>(_ op: OperationID, _ body: B) async -> AsyncStream<IncomingMessage> {
        subscriptions.append((op, body))
        let (stream, continuation) = AsyncStream.makeStream(of: IncomingMessage.self)
        streams.append(continuation)
        return stream
    }

    /// Answers every call that waits.
    func answer(_ error: CompanionSession.RequestError? = nil) {
        let all = waiting
        waiting = []
        for continuation in all { continuation.resume(returning: error) }
    }

    /// The newest subscription of `op`: metric groups or state topics.
    func subscribed(_ op: OperationID) -> Set<String> {
        switch subscriptions.last(where: { $0.op == op })?.body {
        case let body as MetricsSubscription: Set(body.groups.map(\.rawValue))
        case let body as StateSubscription: Set(body.topics)
        default: []
        }
    }
}

/// Polls until `condition` holds or 3 s pass.
@MainActor
func eventually(_ condition: () async -> Bool) async -> Bool {
    for _ in 0..<300 {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}

func capability(_ op: String, confirms: Bool = false) -> CapabilityDescriptor {
    CapabilityDescriptor(id: OperationID(rawValue: op), version: 1, permission: nil, availability: .available, apiTier: .publicAPI,
                         requiresConfirmation: confirms, allowedWhileLocked: true)
}
