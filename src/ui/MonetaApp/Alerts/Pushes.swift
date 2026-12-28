import Moneta
import UIKit
import os

final class Pushes: NSObject, UIApplicationDelegate {
    private static let log = Logger(subsystem: "app.moneta", category: "pushes")
    #if DEBUG
    private static let sandbox = true
    #else
    private static let sandbox = false
    #endif

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        Task {
            do {
                try await moneta.backend.registerDevice(token, sandbox: Self.sandbox, bundleID: bundleID)
            } catch {
                Self.log.error("Registering for pushes failed: \(error.localizedDescription)")
            }
        }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        Self.log.error("Apple gave no push token: \(error.localizedDescription)")
    }

    func application(
        _ application: UIApplication, didReceiveRemoteNotification push: [AnyHashable: Any], fetchCompletionHandler done: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        guard ["calendarsDirty", "records"].contains(push["type"] as? String), application.applicationState != .active else { return done(.noData) }
        Task {
            await eventAlerts.refresh()
            done(.newData)
        }
    }
}
