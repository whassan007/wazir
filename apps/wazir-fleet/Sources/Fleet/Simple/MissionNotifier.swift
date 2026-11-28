import AppKit
import FleetCore
import Foundation
import UserNotifications

/// Native notifications for mission events, safe for unbundled CLI and test launches.
@MainActor
final class MissionNotifier {
    static let shared = MissionNotifier()
    private var authorizationTask: Task<Bool, Never>?

    private init() {}

    private var canNotify: Bool {
        guard Bundle.main.bundleIdentifier != nil,
              Bundle.main.bundleURL.pathExtension == "app",
              NSApp?.isActive == false else { return false }
        let defaults = UserDefaults.standard
        let key = "fleet.simple.notificationsEnabled"
        return defaults.object(forKey: key) == nil || defaults.bool(forKey: key)
    }

    func notify(missionTitle: String, status: Mission.Status) {
        let title: String
        switch status {
        case .readyForReview: title = "Mission ready to review"
        case .needsDecision: title = "Mission needs a decision"
        case .needsApproval: title = "Mission needs approval"
        default: return
        }
        // Even obtaining the notification center can crash an unbundled process.
        guard canNotify else { return }
        if authorizationTask == nil {
            authorizationTask = Task { @MainActor in
                do {
                    return try await UNUserNotificationCenter.current()
                        .requestAuthorization(options: [.alert, .sound])
                } catch {
                    return false
                }
            }
        }
        guard let authorizationTask else { return }
        Task { @MainActor in
            guard await authorizationTask.value, canNotify else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = missionTitle
            content.sound = .default
            let request = UNNotificationRequest(
                identifier: "fleet.mission.\(UUID().uuidString)",
                content: content,
                trigger: nil
            )
            // Delivery failure must never interfere with recording the mission result.
            try? await UNUserNotificationCenter.current().add(request)
        }
    }
}
