import Foundation
import UserNotifications

/// Posts the "update installed, reboot needed" notice as a normal macOS
/// notification with one visible "Reboot Now" button.  macOS shows a single
/// action directly on the notification (like the system "Details" button);
/// two or more actions would be hidden under "Options".  Closing the notice
/// means "do it later".  There is no dialog or popup.  The background worker
/// prepares the delegate and handles the action the user chooses.  macOS asks
/// for notification permission the first time the worker posts a reboot notice.
enum UpdateNotifier {
    static let categoryID = "HORIDRIVER_UPDATE_RESTART"
    static let restartActionID = "HORIDRIVER_RESTART_NOW"
    static let doItLaterActionID = "HORIDRIVER_DO_IT_LATER"
    static let requestIDPrefix = "horidriver-update-restart"
    static let threadID = "horidriver-update"
    static let title = "Update installed"
    static let restartTitle = "Reboot Now"

    enum RestartChoice: Equatable {
        case restartNow
        case doItLater
        case dismissed
        case opened
        case unknown
    }

    static func body(version: String) -> String {
        "HORIDriver Tool \(version) is installed. Reboot now, or close this notice to do it later."
    }

    /// Map a notification action identifier to what the worker should do.
    /// Only the explicit "Reboot Now" action restarts the Mac.
    static func restartChoice(for actionIdentifier: String) -> RestartChoice {
        switch actionIdentifier {
        case restartActionID: return .restartNow
        case doItLaterActionID: return .doItLater
        case UNNotificationDefaultActionIdentifier: return .opened
        case UNNotificationDismissActionIdentifier: return .dismissed
        default: return .unknown
        }
    }

    /// The category with one action.  A single action is shown as a visible
    /// button on the notification; adding "Do it later" here would push both
    /// actions into the hidden "Options" menu.
    static func makeCategory() -> UNNotificationCategory {
        let reboot = UNNotificationAction(identifier: restartActionID, title: restartTitle, options: [])
        return UNNotificationCategory(
            identifier: categoryID,
            actions: [reboot],
            intentIdentifiers: [],
            options: [.customDismissAction]
        )
    }

    /// Add (or refresh) the notification category.  The category is what makes
    /// the "Reboot Now" button appear on the notification.
    static func configureCategories(_ center: UNUserNotificationCenter) {
        center.setNotificationCategories([makeCategory()])
    }

    /// Prepare the background worker to post update notifications and receive
    /// the chosen action from the notification.
    static func setUp() {
        // UNUserNotificationCenter.current() crashes in an unbundled binary.
        guard Bundle.main.bundleIdentifier != nil else {
            AppLog.log("Update notification setup skipped: no app bundle identifier", source: "agent")
            return
        }
        let center = UNUserNotificationCenter.current()
        configureCategories(center)
        center.delegate = sharedDelegate
    }

    /// Post the restart notice.  No dialog is shown; the user chooses in the
    /// notification, or ignores it and restarts later.  The first call asks
    /// macOS for notification permission; later calls use the saved answer.
    static func notifyUpdateInstalled(version: String) {
        guard Bundle.main.bundleIdentifier != nil else {
            AppLog.log("Update notification skipped: no app bundle identifier", source: "agent")
            return
        }
        let center = UNUserNotificationCenter.current()
        configureCategories(center)
        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error = error {
                AppLog.log("Update notification permission error: \(error.localizedDescription)", source: "agent")
                return
            }
            guard granted else {
                AppLog.log("Update notification not shown: notifications are not allowed in System Settings", source: "agent")
                return
            }
            addUpdateNotification(center: center, version: version)
        }
    }

    private static func addUpdateNotification(center: UNUserNotificationCenter, version: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body(version: version)
        content.sound = .default
        content.categoryIdentifier = categoryID
        content.threadIdentifier = threadID
        content.userInfo = ["version": version]
        let request = UNNotificationRequest(
            identifier: "\(requestIDPrefix)-\(version)",
            content: content,
            trigger: nil
        )
        center.add(request) { error in
            if let error = error {
                AppLog.log("Could not show update notification: \(error.localizedDescription)", source: "agent")
            } else {
                AppLog.log("Update notification posted for \(version)", source: "agent")
            }
        }
    }

    /// Retained for the lifetime of the process: UNUserNotificationCenter keeps
    /// only a weak reference to its delegate.
    private static let sharedDelegate = Delegate()

    private final class Delegate: NSObject, UNUserNotificationCenterDelegate {
        func userNotificationCenter(
            _ center: UNUserNotificationCenter,
            willPresent notification: UNNotification,
            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
        ) {
            // Show the banner and play the sound even while HORIDriver Tool is open.
            completionHandler([.banner, .list, .sound])
        }

        func userNotificationCenter(
            _ center: UNUserNotificationCenter,
            didReceive response: UNNotificationResponse,
            withCompletionHandler completionHandler: @escaping () -> Void
        ) {
            UpdateNotifier.handle(
                choice: UpdateNotifier.restartChoice(for: response.actionIdentifier),
                version: response.notification.request.content.userInfo["version"] as? String
            )
            completionHandler()
        }
    }

    static func handle(choice: RestartChoice, version: String?) {
        let label = version ?? UpdateChecker.loadState().installedVersion ?? "update"
        switch choice {
        case .restartNow:
            AppLog.log("Reboot now chosen from update notification", source: "agent")
            DispatchQueue.global(qos: .userInitiated).async {
                UpdateChecker.restartNow()
            }
        case .doItLater:
            AppLog.log("Restart postponed by user after installing \(label)", source: "agent")
        case .dismissed:
            AppLog.log("Update notification dismissed; restart postponed after installing \(label)", source: "agent")
        case .opened:
            AppLog.log("Update notification opened without choosing Reboot Now; restart postponed after installing \(label)", source: "agent")
        case .unknown:
            AppLog.log("Update notification returned an unknown action; restart postponed", source: "agent")
        }
    }
}
