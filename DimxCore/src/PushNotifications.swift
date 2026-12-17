import Foundation
import UIKit
import UserNotifications

/// Push notifications: what the platform has to tell the user of this phone while the app is closed.
///
/// Apple's push service is the one thing that reaches an app that is not running, and it knows the
/// phone by a token it gives the app. The app asks for one once the user lets notifications be shown
/// (`tellPage`); the answer comes to the host's app delegate, which hands it here; and the page, which has
/// the session, tells the platform that this phone is its account's (web-site's
/// services/PushNotifications): it asks over the bridge and is handed `deviceJson`, again once Apple
/// has answered. A message (account-svc's ApnsProvider) is an alert iOS shows by itself, except while
/// the app is in front, where the page shows it; its tap opens the url it carries (`NotificationTaps`).
public final class PushNotifications {
    static let shared = PushNotifications()

    /// What Apple knows this phone by, once it has answered in this process; empty before.
    private var token = ""

    private init() {}

    // MARK: - From the host's app delegate

    /// From `application(_:didRegisterForRemoteNotificationsWithDeviceToken:)`: iOS hands the token to the app delegate alone.
    public static func didRegister(deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        guard token != shared.token else { return }
        shared.token = token
        Logger.info("Push notifications: this phone is registered with Apple")
        if Context.isInitialized {
            Context.inst().webViewCtrl()?.tellPushDevice()
        }
    }

    /// From `application(_:didFailToRegisterForRemoteNotificationsWithError:)`. Asked for again as the page next asks.
    public static func didFailToRegister(_ error: Error) {
        Logger.warn("Push notifications: Apple has not registered this phone: \(error)")
    }

    // MARK: - For the page

    /// What the page is told of this phone, on the main queue. Where notifications may be shown and
    /// Apple has not named the phone yet, it is asked to, and the page hears the rest from
    /// `didRegister` - with no network, whenever there is one.
    func tellPage(_ tell: @escaping (String) -> Void) {
        let config = Context.inst().appConfig()
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            DispatchQueue.main.async {
                let status = settings.authorizationStatus
                let allowed = status == .authorized || status == .provisional || status == .ephemeral
                if config.pushNotificationsEnabled() && allowed && self.token.isEmpty {
                    UIApplication.shared.registerForRemoteNotifications()
                }
                tell(Self.deviceJson(enabled: config.pushNotificationsEnabled(), allowed: allowed,
                                     canAsk: status == .notDetermined, app: Bundle.main.bundleIdentifier ?? "",
                                     token: self.token, environment: Self.environment, dimensions: config.dimensions()))
            }
        }
    }

    /// The words web-site's parseShellPushDevice and core-ts's readPushDevice read; the Android shell's are the same.
    static func deviceJson(enabled: Bool, allowed: Bool, canAsk: Bool, app: String, token: String,
                           environment: String, dimensions: [String]) -> String {
        var device: [String: Any] = [
            "enabled": enabled,
            "allowed": allowed,
            "can_ask": canAsk,
            "platform": "ios",
            "app": app,
            "token": token,
            "environment": environment,
        ]
        if !dimensions.isEmpty {
            device["dimensions"] = dimensions
        }
        guard let data = try? JSONSerialization.data(withJSONObject: device),
              let json = String(data: data, encoding: .utf8) else {
            Logger.error("Push notifications: what the page is told of this phone does not serialize")
            return "{}"
        }
        return json
    }

    /// Which of Apple's two push services this build's tokens are good at: the sandbox for one signed
    /// for development, production for the rest. The profile the app was signed with says which, and
    /// a build from TestFlight or the App Store carries none.
    private static let environment: String = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let profile = try? Data(contentsOf: url),
              // The plist stands as plain text inside the profile's signature.
              let start = profile.range(of: Data("<?xml".utf8)),
              let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound..<profile.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                from: profile.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any] else {
            return "production"
        }
        return entitlements["aps-environment"] as? String == "development" ? "sandbox" : "production"
    }()
}
