import BridgeProtocol
import CompanionRenderer
import CompanionSession
import Foundation
import Observation

/// An action waiting for the user's confirmation (UX I9).
public struct ActionConfirmation: Identifiable, Sendable {
    public let id = UUID()
    public let action: ActionRef
    public let value: ParamValue?
    public let row: Row?
    /// The sheet's title ("Quit “Xcode” on Studio Mac?").
    public let title: String
    /// The sentence under it ("This happens on Studio Mac. Unsaved work in the app may be lost.").
    public let body: String
    /// The red button, saying what it does ("Quit Xcode").
    public let buttonTitle: String
    /// False when nothing stops or is removed (Restart): the button is the app colour.
    public var isDestructive: Bool { ActionWording.isDestructive(action.op) }
}

/// Runs the widgets' actions on the Mac: which are offered, the native
/// confirmation, one at a time per operation, and where each one stands.
@MainActor
@Observable
final class ActionRunner {
    private(set) var confirmation: ActionConfirmation?
    /// Why the last action failed, as a sentence for the line below the
    /// dashboard ("Couldn’t quit Xcode. …", design S14Fail). It stays until
    /// the next action.
    private(set) var lastError: String?
    /// The Mac's name for the wording. Nil reads as "the Mac".
    var macName: String?

    private var available: Set<String> = []
    /// Operations that need the native confirmation sheet (docs 6.7).
    private var needsConfirmation: Set<String> = []
    private var pending: Set<String> = []
    /// The newest change waiting while the same operation is in flight
    /// (S5 finding 6: fast repeats send only the latest).
    private var queued: [String: (action: ActionRef, value: ParamValue?, row: Row?, confirmed: Bool)] = [:]
    /// Per row: where its newest action stands (design S14), keyed by
    /// `actionKey(op, rowID)`.
    private var actionStates: [String: ActionState] = [:]
    /// Bumped per action so an old "done" timer doesn't clear a newer state.
    private var actionGeneration: [String: Int] = [:]
    private var session: (any WidgetSession)?
    /// Goes up on every `reset()`: an answer from before it (another Mac's) is ignored.
    @ObservationIgnored private var epoch = 0
    @ObservationIgnored private let states: StateStore

    init(states: StateStore) { self.states = states }

    var operations: Set<String> { available }

    func connected(to session: any WidgetSession, capabilities: [CapabilityDescriptor]) {
        self.session = session
        // A missing macOS permission (Accessibility for the media keys) leaves
        // the control enabled: tapping it shows the Mac's answer saying which
        // permission to turn on, and it works as soon as it is on.
        available = Set(capabilities.filter { $0.availability == .available || $0.availability == .osPermissionRequired }.map(\.id.rawValue))
        let missing = capabilities.filter { $0.availability == .osPermissionRequired }.map(\.id.rawValue)
        if !missing.isEmpty {
            Log.widgets.notice("Operations waiting for a macOS permission on the Mac: \(missing.joined(separator: ", "), privacy: .public)")
        }
        needsConfirmation = Set(capabilities.filter(\.requiresConfirmation).map(\.id.rawValue))
    }

    /// Another Mac, or forgotten: nothing waiting may reach the next one.
    func reset() {
        epoch += 1
        session = nil
        macName = nil
        available = []
        needsConfirmation = []
        confirmation = nil
        queued = [:]
        pending = []
        // `actionGeneration` stays: a "done" timer from before must not match.
        actionStates = [:]
        lastError = nil
    }

    func isAvailable(_ operation: String) -> Bool { available.contains(operation) }

    func isPending(_ operation: String) -> Bool { pending.contains(operation) }

    func perform(_ action: ActionRef, controlValue: ParamValue?, row: Row?) {
        guard session != nil, isAvailable(action.op) else {
            Log.widgets.info("Action \(action.op, privacy: .public) ignored: \(self.session == nil ? "not connected" : "not available on this Mac", privacy: .public)")
            return
        }
        if needsConfirmation.contains(action.op) {
            Log.widgets.info("Action \(action.op, privacy: .public) needs confirmation")
            let copy = ActionWording.confirmation(action, row, macName: macName)
            confirmation = ActionConfirmation(action: action, value: controlValue, row: row,
                                              title: copy.title, body: copy.body, buttonTitle: copy.button)
            return
        }
        send(action, controlValue: controlValue, row: row, confirmed: false)
    }

    /// The user confirmed in the native sheet (with Face ID or the passcode).
    func confirm() {
        guard let request = confirmation else { return }
        confirmation = nil
        Log.widgets.info("Action \(request.action.op, privacy: .public) confirmed")
        send(request.action, controlValue: request.value, row: request.row, confirmed: true)
    }

    func cancelConfirmation() {
        if let op = confirmation?.action.op { Log.widgets.info("Action \(op, privacy: .public) not confirmed") }
        confirmation = nil
    }

    // MARK: - Action states

    static func actionKey(_ operation: String, _ rowID: String?) -> String {
        operation + "|" + (rowID ?? "")
    }

    func actionState(_ operation: String, rowID: String?) -> ActionState {
        actionStates[Self.actionKey(operation, rowID)] ?? .idle
    }

    private func setState(_ state: ActionState, _ op: String, _ row: Row?) {
        let key = Self.actionKey(op, row?.stableID)
        let generation = (actionGeneration[key] ?? 0) + 1
        actionGeneration[key] = generation
        actionStates[key] = state
        guard state == .done else { return }
        // The tick shows for 2 s, then the row shows its new state (S14Done).
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.actionGeneration[key] == generation else { return }
            self.actionStates[key] = nil
        }
    }

    private func send(_ action: ActionRef, controlValue: ParamValue?, row: Row?, confirmed: Bool) {
        guard let session else { return }
        guard !pending.contains(action.op) else {
            Log.widgets.debug("Action \(action.op, privacy: .public) queued behind one in flight")
            if let replaced = queued[action.op], replaced.row?.stableID != row?.stableID {
                actionStates[Self.actionKey(action.op, replaced.row?.stableID)] = nil
            }
            queued[action.op] = (action, controlValue, row, confirmed)
            setState(.sending, action.op, row)
            return
        }
        pending.insert(action.op)
        let expectation = states.expect(action.expect)
        // A new action clears the last failure (S14Fail: "until the next action").
        for (key, state) in actionStates where state == .failed { actionStates[key] = nil }
        lastError = nil
        setState(.sending, action.op, row)
        var values = action.resolvedParams(controlValue: controlValue, row: row)
        if confirmed { values["confirmed"] = .bool(true) }
        let params = ActionParams(values)
        let op = action.op
        let epoch = self.epoch
        Log.widgets.info("Action \(op, privacy: .public) sent")
        Task {
            do throws(CompanionSession.RequestError) {
                try await session.call(OperationID(rawValue: action.op), params, idem: UUID())
                guard epoch == self.epoch else { return }
                Log.widgets.info("Action \(op, privacy: .public) succeeded")
                self.setState(.done, op, row)
            } catch {
                guard epoch == self.epoch else { return }
                Log.widgets.error("Action \(op, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                let message: String? = if case let .refused(wire) = error { wire.message } else { nil }
                self.lastError = ActionWording.failure(action, row, macMessage: message, macName: self.macName)
                self.setState(.failed, op, row)
                self.states.drop(expectation)
            }
            self.finished(action.op)
        }
    }

    private func finished(_ op: String) {
        pending.remove(op)
        if let next = queued.removeValue(forKey: op) {
            send(next.action, controlValue: next.value, row: next.row, confirmed: next.confirmed)
        }
    }
}

