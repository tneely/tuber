import TuberKit
import UserNotifications

/// Runs when iCloud reports a ride change, even if Tuber isn't, and fills in who and what.
final class NotificationService: UNNotificationServiceExtension {
    override func didReceive(
        _ request: UNNotificationRequest, withContentHandler deliver: @escaping (UNNotificationContent) -> Void
    ) {
        // Neither is used anywhere else, which the compiler can't see.
        nonisolated(unsafe) let deliver = deliver
        nonisolated(unsafe) let content = request.content.mutableCopy() as! UNMutableNotificationContent
        Task {
            // If this takes too long, iOS delivers the original.
            if let announcement = try? await CloudKitCloud().latestAnnouncement() {
                content.title = announcement.title
                content.body = announcement.body
                content.interruptionLevel = announcement.isUrgent ? .timeSensitive : .passive
                if !announcement.isUrgent { content.sound = nil }
            }
            deliver(content)
        }
    }
}
