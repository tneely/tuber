import CloudKit
import SwiftUI
import TuberKit
import UserNotifications

@main
struct TuberApp: App {
    /// Belongs to no scene, because iOS can relaunch Tuber in the background to follow a ride.
    static let model = AppModel(cloud: CloudKitCloud(), location: LocationFeed())

    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(Self.model)
        }
        .onChange(of: scenePhase) {
            guard scenePhase == .active else { return }
            UNUserNotificationCenter.current().removeAllDeliveredNotifications()
            Self.model.wake()
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        application.registerForRemoteNotifications()
        // Created right now, because that is what picks up a ride that iOS interrupted.
        let model = TuberApp.model
        Task { await model.start() }
        return true
    }

    func application(
        _ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        TuberApp.model.wake()
        // On screen, being passive doesn't keep an alert quiet.
        return notification.request.content.interruptionLevel == .passive ? .list : [.banner, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let party = response.notification.request.content.userInfo[Announcement.partyKey] as? String else { return }
        TuberApp.model.show(PartyID(rawValue: party))
    }
}

/// Receives invitations whose code was scanned with the Camera app instead of Tuber.
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let metadata = options.cloudKitShareMetadata else { return }
        open(metadata)
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        open(metadata)
    }

    private func open(_ metadata: CKShare.Metadata) {
        // Only the link counts. The rest can be out of date by the time Tuber joins.
        guard let link = metadata.share.url else { return }
        Task { await TuberApp.model.open(link) }
    }
}
