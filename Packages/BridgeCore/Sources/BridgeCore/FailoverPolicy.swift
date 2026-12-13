import Foundation

/// Choosing among several paired Macs (docs 7.7, adapted from PhoneBox's
/// tested rules):
/// - One failed request doesn't trigger failover. Only when the active Mac
///   has answered nothing for 30 s are the other paired Macs probed.
/// - Probes that find nobody back off: 4 s, 8 s, 16 s, 32 s, then every 60 s.
/// - While showing a Mac other than the user's choice, the user's choice is
///   probed every 15 s, and the app switches back as soon as it answers.
/// - Returning to the foreground resets the silence window.
/// - A request is never resent to a different Mac (the caller's rule).
public struct FailoverPolicy: Sendable, Equatable {
    public struct Timing: Sendable, Equatable {
        public var silenceBeforeProbing: TimeInterval = 30
        public var probeBackoff: [TimeInterval] = [4, 8, 16, 32]
        public var steadyProbeInterval: TimeInterval = 60
        public var preferredProbeInterval: TimeInterval = 15
        public init() {}
    }

    public enum Action: Sendable, Equatable {
        case probeOthers
        case probePreferred
        case switchTo(UUID)
    }

    public let timing: Timing
    public private(set) var preferred: UUID
    public private(set) var active: UUID
    private var lastHeardFromActive: TimeInterval
    private var probesSent = 0
    private var nextProbeAt: TimeInterval?
    private var nextPreferredProbeAt: TimeInterval?

    public init(preferred: UUID, now: TimeInterval, timing: Timing = Timing()) {
        self.timing = timing
        self.preferred = preferred
        self.active = preferred
        self.lastHeardFromActive = now
    }

    /// The user picked a Mac: it becomes both preferred and active.
    public mutating func userSelected(_ mac: UUID, at now: TimeInterval) {
        preferred = mac
        active = mac
        resetSilence(at: now)
        nextPreferredProbeAt = nil
    }

    /// Any answer (response, event or heartbeat) from a Mac.
    public mutating func heard(from mac: UUID, at now: TimeInterval) -> [Action] {
        if mac == active {
            resetSilence(at: now)
            return []
        }
        if mac == preferred {
            active = preferred
            resetSilence(at: now)
            nextPreferredProbeAt = nil
            return [.switchTo(preferred)]
        }
        // Another Mac answered a probe while the active one is silent.
        guard isSilent(at: now) else { return [] }
        active = mac
        resetSilence(at: now)
        nextPreferredProbeAt = now + timing.preferredProbeInterval
        return [.switchTo(mac)]
    }

    /// Call regularly (for example every second); returns the probes due now.
    public mutating func tick(at now: TimeInterval) -> [Action] {
        var actions: [Action] = []
        if isSilent(at: now), now >= (nextProbeAt ?? 0) {
            actions.append(.probeOthers)
            let delay = probesSent < timing.probeBackoff.count ? timing.probeBackoff[probesSent] : timing.steadyProbeInterval
            nextProbeAt = now + delay
            probesSent += 1
        }
        if active != preferred, let due = nextPreferredProbeAt, now >= due {
            actions.append(.probePreferred)
            nextPreferredProbeAt = now + timing.preferredProbeInterval
        }
        return actions
    }

    /// Back in the foreground: start the silence window again, and check the
    /// preferred Mac at once if another one is showing.
    public mutating func foregrounded(at now: TimeInterval) {
        resetSilence(at: now)
        if active != preferred { nextPreferredProbeAt = now }
    }

    private func isSilent(at now: TimeInterval) -> Bool {
        now - lastHeardFromActive >= timing.silenceBeforeProbing
    }

    private mutating func resetSilence(at now: TimeInterval) {
        lastHeardFromActive = now
        probesSent = 0
        nextProbeAt = nil
    }
}
