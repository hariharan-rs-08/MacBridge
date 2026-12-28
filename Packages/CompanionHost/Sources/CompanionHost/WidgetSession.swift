import BridgeProtocol
import CompanionSession
import Foundation

/// What the widgets need from the live session: requests, actions and
/// subscriptions. `CompanionSession` is the real one; tests use a fake.
public protocol WidgetSession: AnyObject, Sendable {
    /// Agent clock minus local clock (docs 4.11).
    var agentClockOffset: TimeInterval? { get async }

    func request<B: BridgeBody, R: BridgeBody>(_ op: OperationID, _ body: B, as type: R.Type,
                                               idem: UUID?) async throws(CompanionSession.RequestError) -> R
    /// An operation that may be newer than this build (a widget's action).
    func call<B: BridgeBody>(_ op: OperationID, _ body: B, idem: UUID?) async throws(CompanionSession.RequestError)
    func subscribe<B: BridgeBody>(_ op: OperationID, _ body: B) async -> AsyncStream<IncomingMessage>
}

extension WidgetSession {
    func request<B: BridgeBody, R: BridgeBody>(_ op: OperationID, _ body: B,
                                               as type: R.Type) async throws(CompanionSession.RequestError) -> R {
        try await request(op, body, as: type, idem: nil)
    }
}

extension CompanionSession: WidgetSession {}
