import Foundation
import AppKit
import UserNotifications

/// Thin wrapper around UserNotifications.
///
/// UNUserNotificationCenter requires a bundled application; when Tauge runs as a
/// bare executable (self-check suite, development) every call becomes a no-op
/// instead of trapping. Authorization is requested lazily — the first time a
/// notification would be delivered, or when the user turns the setting on — so a
/// fresh launch never shows a permission prompt on its own.
@MainActor
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationService()

    private var delegateInstalled = false

    private var isAvailable: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    /// Installs the delegate so notifications show even while Tauge is frontmost.
    func configure() {
        guard isAvailable, !delegateInstalled else { return }
        delegateInstalled = true
        UNUserNotificationCenter.current().delegate = self
    }

    /// Asks for permission when the user enables notifications in Settings.
    func requestAuthorization() {
        guard isAvailable else { return }
        configure()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func send(title: String, body: String, tabID: UUID? = nil) {
        guard isAvailable else { return }
        configure()
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    guard granted else { return }
                    Self.add(title: title, body: body, tabID: tabID)
                }
            case .authorized, .provisional, .ephemeral:
                Self.add(title: title, body: body, tabID: tabID)
            default:
                break
            }
        }
    }

    private static func add(title: String, body: String, tabID: UUID?) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let tabID {
            content.userInfo = ["tabID": tabID.uuidString]
        }
        let request = UNNotificationRequest(identifier: UUID().uuidString,
                                            content: content,
                                            trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                NSLog("Tauge notification failed: %@", error.localizedDescription)
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let raw = response.notification.request.content.userInfo["tabID"] as? String
        Task { @MainActor in
            NSApp.activate(ignoringOtherApps: true)
            if let raw, let id = UUID(uuidString: raw) {
                AppState.shared.focusSession(id: id)
            }
        }
        completionHandler()
    }
}
