import SwiftUI

/// Which interface the app shows.
///
/// - `simple`: the default for everyone. Five outcome-centred destinations for a one-person company.
/// - `wired`: the full control plane (every workspace, diagnostic and advanced tool).
enum InterfaceMode: String, CaseIterable, Identifiable {
    case simple
    case wired

    static let storageKey = "fleet.interfaceMode"
    static let defaultMode: InterfaceMode = .simple

    var id: String { rawValue }

    var title: String {
        switch self {
        case .simple: "Simple"
        case .wired: "Wired (Advanced)"
        }
    }

    var explanation: String {
        switch self {
        case .simple: "Today, Missions, Ship, Team and Business. Everything a one-person company needs."
        case .wired: "The full control plane: every workspace, audit, diagnostic and machine."
        }
    }
}

/// The five destinations of the Simple interface.
enum SimpleDestination: String, CaseIterable, Identifiable, Hashable {
    case today
    case missions
    case ship
    case team
    case business

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: "Today"
        case .missions: "Missions"
        case .ship: "Ship"
        case .team: "Team"
        case .business: "Business"
        }
    }

    var systemImage: String {
        switch self {
        case .today: "tray.full"
        case .missions: "target"
        case .ship: "shippingbox"
        case .team: "person.3"
        case .business: "chart.line.uptrend.xyaxis"
        }
    }

    var question: String {
        switch self {
        case .today: "What needs me?"
        case .missions: "What is my team working on?"
        case .ship: "Can I deliver this to my client?"
        case .team: "Who's on my team and how good are they?"
        case .business: "What did it cost and what did it earn?"
        }
    }

    /// ⌘1 … ⌘5
    var shortcut: KeyEquivalent {
        switch self {
        case .today: "1"
        case .missions: "2"
        case .ship: "3"
        case .team: "4"
        case .business: "5"
        }
    }
}
