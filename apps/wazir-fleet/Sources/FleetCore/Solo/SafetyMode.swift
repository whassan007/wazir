import Foundation

/// One global answer to "will Fleet touch my machines, repos, or wallet?"
///
/// Replaces three independent switches (`dryRunByDefault`, `autoRunByDefault`, Flow live mode)
/// that could disagree with each other.
public enum SafetyMode: String, CaseIterable, Codable, Sendable, Identifiable {
    /// Simulate everything. Nothing is sent to any host or provider.
    case rehearse
    /// Live, but every mutation waits for an explicit approval.
    case askMe
    /// Live and auto-run, bounded by budgets and permissions.
    case autopilot

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .rehearse: "Rehearse"
        case .askMe: "Ask Me"
        case .autopilot: "Autopilot"
        }
    }

    public var explanation: String {
        switch self {
        case .rehearse: "Simulated. Nothing is sent to your machines or cloud accounts."
        case .askMe: "Live. Fleet shows you every change and waits for your approval."
        case .autopilot: "Live. Fleet runs approved kinds of work on its own, within your budgets."
        }
    }

    public var systemImage: String {
        switch self {
        case .rehearse: "theatermasks"
        case .askMe: "hand.raised"
        case .autopilot: "airplane"
        }
    }

    /// The legacy settings this mode implies.
    public var dryRunByDefault: Bool { self == .rehearse }
    public var autoRunByDefault: Bool { self == .autopilot }
    public var flowLiveMode: Bool { self != .rehearse }

    /// Derives the effective mode from the legacy switches. Any simulated component wins,
    /// because the honest answer to "is anything simulated?" must never be "no" when it is.
    public static func derive(dryRunByDefault: Bool, autoRunByDefault: Bool, flowLiveMode: Bool) -> SafetyMode {
        if dryRunByDefault || !flowLiveMode { return .rehearse }
        return autoRunByDefault ? .autopilot : .askMe
    }

    /// True when the legacy switches disagree (e.g. plans dry-run but Flow live).
    public static func isInconsistent(dryRunByDefault: Bool, autoRunByDefault: Bool, flowLiveMode: Bool) -> Bool {
        let mode = derive(dryRunByDefault: dryRunByDefault, autoRunByDefault: autoRunByDefault, flowLiveMode: flowLiveMode)
        return mode.dryRunByDefault != dryRunByDefault
            || mode.flowLiveMode != flowLiveMode
            || (mode != .rehearse && mode.autoRunByDefault != autoRunByDefault)
    }
}
