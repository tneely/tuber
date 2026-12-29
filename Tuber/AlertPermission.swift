import Observation
import UserNotifications

@Observable
final class AlertPermission {
    private(set) var isDenied = false

    /// Only asks the first time. After that it finds out what the answer is now.
    func request() async {
        let isGranted = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        isDenied = isGranted == false
    }
}
