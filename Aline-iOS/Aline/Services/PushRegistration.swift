import Foundation
#if canImport(UIKit)
import UIKit
import UserNotifications

@MainActor
final class PushRegistration {
    static let shared = PushRegistration()
    private var deviceToken: String?
    private var pendingRoute: [String: String]?
    private var registeredAccount: String?
    static var enabled: Bool { Bundle.main.object(forInfoDictionaryKey: "ALINE_REMOTE_PUSH_ENABLED") as? Bool ?? false }
    private var environment: String { Bundle.main.object(forInfoDictionaryKey: "ALINE_APNS_ENVIRONMENT") as? String ?? "sandbox" }

    struct Configuration: Decodable { let configured: Bool; let environment: String }
    struct Device: Encodable { let deviceId: String; let token: String; let environment: String }

    func synchronize(alertsEnabled: Bool) async {
        guard Self.enabled else { return }
        guard alertsEnabled else { await unregister(); return }
        do {
            let configuration: Configuration = try await APIClient.get("push/configuration")
            guard configuration.configured, configuration.environment == environment else { return }
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            var allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            if settings.authorizationStatus == .notDetermined {
                allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            }
            if allowed { UIApplication.shared.registerForRemoteNotifications() }
            else { await unregister() }
        } catch {
            // Retry on next authenticated app activation; no fabricated registration success.
        }
    }

    func receivedToken(_ data: Data) {
        // Fresh token each launch/registration; never cache an APNs token on disk.
        deviceToken = data.map { String(format: "%02x", $0) }.joined()
        guard let token = deviceToken, AuthSessionStorage.shared.read() != nil else { return }
        BackendSession.shared.write("Register notifications") {
            let _: EmptyResponse = try await APIClient.send("push/devices", method: "PUT", body: Device(deviceId: DeviceIdentity.deviceID, token: token, environment: self.environment))
            return { self.registeredAccount = AuthSessionStorage.shared.read()?.user.id }
        }
    }

    func unregister() async {
        guard let token = deviceToken, let session = AuthSessionStorage.shared.read() else { return }
        await Self.unregister(token: token, environment: environment, session: session)
        registeredAccount = nil
    }

    func detachForSignOut(session: AuthSession?) {
        guard let token = deviceToken, let session else { return }
        let environment = self.environment
        registeredAccount = nil; pendingRoute = nil
        // Capture the old bearer before local sign-out; never select a new account's token.
        Task { await Self.unregister(token: token, environment: environment, session: session) }
    }

    private static func unregister(token: String, environment: String, session: AuthSession) async {
        guard let url = try? APIClient.url("push/devices") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"; request.timeoutInterval = 15
        request.setValue("Bearer " + session.accessToken, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? APIClient.encoder.encode(Device(deviceId: session.user.id, token: token, environment: environment))
        _ = try? await URLSession.shared.data(for: request)
    }

    func receiveRoute(_ payload: [AnyHashable: Any]) {
        var route: [String: String] = [:]
        for key in ["account_id", "kind", "post_id", "job_id", "notification_id"] { if let value = payload[key] as? String { route[key] = value } }
        pendingRoute = route
        NotificationCenter.default.post(name: .remotePushRouteAvailable, object: nil)
    }
    func takeRoute() -> [String: String]? {
        guard let route = pendingRoute, let account = AuthSessionStorage.shared.read()?.user.id else { return nil }
        pendingRoute = nil
        guard route["account_id"] == account else { return nil }
        return route
    }
}

extension Notification.Name { static let remotePushRouteAvailable = Notification.Name("AlineRemotePushRouteAvailable") }

@MainActor
final class AlinePushDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) { PushRegistration.shared.receivedToken(token) }
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        #if DEBUG
        NSLog("Aline remote notification registration unavailable (%ld)", (error as NSError).code)
        #endif
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        let account = notification.request.content.userInfo["account_id"] as? String
        let ownAccount = AuthSessionStorage.shared.read()?.user.id
        completion(account == ownAccount && ownAccount != nil ? [.banner, .sound, .badge] : [])
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completion: @escaping () -> Void) {
        let payload = response.notification.request.content.userInfo
        Task { @MainActor in PushRegistration.shared.receiveRoute(payload) }
        completion()
    }
}
#endif
