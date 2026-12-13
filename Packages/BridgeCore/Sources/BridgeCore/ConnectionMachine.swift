import BridgeProtocol
import Foundation

public enum TransportKind: String, Sendable, Equatable {
    case wifi, usb
}

public enum FailureReason: Sendable, Equatable {
    case unreachable           // nothing answered for the whole failure window
    case versionUnsupported    // no common protocol version: one of the apps needs an update
}

/// Why the Mac is temporarily away (from its goodbye message).
public enum UnavailableReason: Sendable, Equatable {
    case sleeping, userSwitched, paused
}

/// The companion's connection to one Mac (docs 4.6).
public enum ConnectionState: Sendable, Equatable {
    case idle
    case discovering
    case claiming
    case awaitingApproval(comparisonCode: String)
    case connecting
    case authenticating
    case negotiating
    case connected(TransportKind)
    case suspended
    case reconnecting(attempt: Int)
    case failed(FailureReason)
    case unpaired
    case identityChanged
    case macUnavailable(UnavailableReason)
}

public enum ConnectionEvent: Sendable, Equatable {
    case start(hasPairedMac: Bool)
    case pairedMacFound
    case qrScanned
    case claimAccepted(comparisonCode: String)
    case claimRefused(ErrorCode)            // bad or expired code, key mismatch
    case approved
    case approvalEnded                      // rejected, timed out or cancelled
    case transportUp(TransportKind)
    case transportFailed
    case tlsEstablished
    case agentKeyMismatch                   // the Mac's key doesn't match the pin
    case helloAccepted
    case deviceUnknownOrRevoked
    case versionUnsupported
    case connectionLost                     // includes 3 missed heartbeats
    case goodbye(GoodbyeReason)             // from the agent
    case backgrounded
    case foregrounded
    case userDisconnected
    case retryDue                           // the backoff delay has passed
    case networkChanged                     // path change or USB link up: skip the wait
    case macReappeared                      // Bonjour, USB or the slow probe found it
    case userRetry
    case chooseOtherMac
    case credentialsDeleted
    case removeMac
}

/// What the app must do after a transition. The machine itself has no
/// timers or I/O, so every transition can be tested on its own.
public enum ConnectionEffect: Sendable, Equatable {
    case startDiscovery
    case stopDiscovery
    case sendPairClaim
    case awaitPairResult
    case openConnection
    case sendHello
    case raiseFrameLimit                    // BridgeFramer: 4 KiB -> 1 MiB once authenticated
    case resubscribe                        // re-open every stream the UI still shows (5.5)
    case scheduleRetry(after: TimeInterval)
    case cancelRetry
    case startSlowProbe(every: TimeInterval)
    case stopSlowProbe
    case closeConnection(goodbye: GoodbyeReason?)
    case deleteCredentials
    case showIdentityWarning
}

/// Bookkeeping that isn't part of the visible state.
public struct ConnectionContext: Sendable, Equatable {
    /// When the current run of failures started (goodbyes don't start one).
    public var failureStartedAt: TimeInterval?
    /// Retry attempts in the current run, for the backoff ceiling.
    public var attempt = 0
    public var transport: TransportKind?

    public init() {}
}

/// The connection state machine of docs 4.6, as a pure function of
/// (state, event, time, random source). Events that don't apply to the
/// current state are ignored: the state is unchanged and no effects run.
public struct ConnectionMachine: Sendable {
    public private(set) var state: ConnectionState
    public private(set) var context = ConnectionContext()
    public let policy: BackoffPolicy

    public init(policy: BackoffPolicy = .standard, state: ConnectionState = .idle) {
        self.policy = policy
        self.state = state
    }

    @discardableResult
    public mutating func handle(_ event: ConnectionEvent, now: TimeInterval) -> [ConnectionEffect] {
        var random = SystemRandomNumberGenerator()
        return handle(event, now: now, random: &random)
    }

    @discardableResult
    public mutating func handle<R: RandomNumberGenerator>(
        _ event: ConnectionEvent, now: TimeInterval, random: inout R
    ) -> [ConnectionEffect] {
        switch (state, event) {
        // Starting
        case (.idle, .start(hasPairedMac: true)):
            return go(.connecting, [.openConnection])
        case (.idle, .start(hasPairedMac: false)):
            return go(.discovering, [.startDiscovery])
        case (.discovering, .pairedMacFound):
            return go(.connecting, [.stopDiscovery, .openConnection])

        // Pairing
        case (.discovering, .qrScanned):
            return go(.claiming, [.stopDiscovery, .sendPairClaim])
        case (.identityChanged, .qrScanned):
            return go(.claiming, [.sendPairClaim])
        case let (.claiming, .claimAccepted(code)):
            return go(.awaitingApproval(comparisonCode: code), [.awaitPairResult])
        case (.claiming, .claimRefused):
            return go(.discovering, [.startDiscovery])
        case (.awaitingApproval, .approved):
            return go(.connecting, [.openConnection])
        case (.awaitingApproval, .approvalEnded):
            return go(.discovering, [.startDiscovery])

        // Connecting and authenticating
        case let (.connecting, .transportUp(kind)):
            context.transport = kind
            return go(.authenticating, [])
        case (.connecting, .transportFailed), (.authenticating, .transportFailed),
             (.authenticating, .connectionLost), (.negotiating, .connectionLost):
            return fail(now: now, random: &random, first: [.closeConnection(goodbye: nil)])
        case (.authenticating, .tlsEstablished):
            return go(.negotiating, [.sendHello])
        // Network.framework runs TCP and TLS as one step, so a pin mismatch can
        // arrive while still connecting (found by the end-to-end tests).
        case (.connecting, .agentKeyMismatch), (.authenticating, .agentKeyMismatch):
            return go(.identityChanged, [.closeConnection(goodbye: nil), .showIdentityWarning])
        case (.negotiating, .helloAccepted):
            context.failureStartedAt = nil
            context.attempt = 0
            return go(.connected(context.transport ?? .wifi), [.raiseFrameLimit, .resubscribe])
        case (.negotiating, .deviceUnknownOrRevoked):
            return go(.unpaired, [.closeConnection(goodbye: nil), .deleteCredentials])
        case (.negotiating, .versionUnsupported):
            return go(.failed(.versionUnsupported), [.closeConnection(goodbye: nil)])

        // Connected
        case (.connected, .connectionLost):
            return fail(now: now, random: &random, first: [.closeConnection(goodbye: nil)])
        case let (.connected, .goodbye(reason)):
            return agentSaidGoodbye(reason, random: &random)
        case (.connected, .userDisconnected):
            return go(.idle, [.closeConnection(goodbye: nil)])

        // App lifecycle
        case (.connected, .backgrounded), (.connecting, .backgrounded), (.authenticating, .backgrounded),
             (.negotiating, .backgrounded):
            return go(.suspended, [.closeConnection(goodbye: .backgrounding), .cancelRetry, .stopSlowProbe])
        case (.reconnecting, .backgrounded), (.failed(.unreachable), .backgrounded), (.macUnavailable, .backgrounded):
            return go(.suspended, [.cancelRetry, .stopSlowProbe])
        case (.suspended, .foregrounded):
            context.failureStartedAt = nil      // returning to the foreground resets the window
            context.attempt = 0
            return go(.connecting, [.openConnection])

        // Waiting to retry
        case (.reconnecting, .retryDue):
            return go(.connecting, [.openConnection])
        case (.reconnecting, .networkChanged):
            return go(.connecting, [.cancelRetry, .openConnection])

        // Failed
        case (.failed(.unreachable), .userRetry), (.failed(.unreachable), .macReappeared):
            context.failureStartedAt = nil
            context.attempt = 0
            return go(.connecting, [.stopSlowProbe, .openConnection])
        case (.failed(.versionUnsupported), .userRetry):
            return go(.connecting, [.openConnection])
        case (.failed, .chooseOtherMac):
            return go(.discovering, [.stopSlowProbe, .startDiscovery])

        // Mac away (asleep, another user, sharing paused)
        case (.macUnavailable, .macReappeared), (.macUnavailable, .networkChanged):
            return go(.connecting, [.stopSlowProbe, .openConnection])

        // Unpaired and identity changed
        case (.unpaired, .credentialsDeleted):
            return go(.discovering, [.startDiscovery])
        case (.identityChanged, .removeMac):
            return go(.discovering, [.deleteCredentials, .startDiscovery])

        default:
            return []
        }
    }

    private mutating func go(_ next: ConnectionState, _ effects: [ConnectionEffect]) -> [ConnectionEffect] {
        state = next
        return effects
    }

    /// A failure: retry with backoff, or give up once the window has passed.
    private mutating func fail<R: RandomNumberGenerator>(
        now: TimeInterval, random: inout R, first: [ConnectionEffect]
    ) -> [ConnectionEffect] {
        let started = context.failureStartedAt ?? now
        context.failureStartedAt = started
        if now - started >= policy.failureWindow {
            return go(.failed(.unreachable), first + [.startSlowProbe(every: policy.slowProbeInterval)])
        }
        let delay = policy.delay(attempt: context.attempt, random: &random)
        context.attempt += 1
        return go(.reconnecting(attempt: context.attempt), first + [.scheduleRetry(after: delay)])
    }

    /// A planned close by the agent never counts towards the failure window.
    private mutating func agentSaidGoodbye<R: RandomNumberGenerator>(
        _ reason: GoodbyeReason, random: inout R
    ) -> [ConnectionEffect] {
        context.failureStartedAt = nil
        context.attempt = 0
        switch reason {
        case .sleeping:
            return go(.macUnavailable(.sleeping), [.closeConnection(goodbye: nil), .startSlowProbe(every: policy.slowProbeInterval)])
        case .userSwitched:
            return go(.macUnavailable(.userSwitched), [.closeConnection(goodbye: nil), .startSlowProbe(every: policy.slowProbeInterval)])
        case .paused:
            return go(.macUnavailable(.paused), [.closeConnection(goodbye: nil), .startSlowProbe(every: policy.slowProbeInterval)])
        case .revoked:
            return go(.unpaired, [.closeConnection(goodbye: nil), .deleteCredentials])
        case .restarting, .transportSwitch, .backgrounding, .protocolViolation, .unknown:
            context.attempt = 1
            return go(.reconnecting(attempt: 1), [.closeConnection(goodbye: nil),
                                                  .scheduleRetry(after: policy.delay(attempt: 0, random: &random))])
        }
    }
}
