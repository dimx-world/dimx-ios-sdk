import Foundation
import UserNotifications

/// The taps on the SDK's notifications - the venue tracking's notice (VenueTracker) and the platform's
/// push notifications (PushNotifications) - each of which carries the app url it opens under
/// `appUrlKey`. The delegate of the app's notification center unless the host has set its own: a tap
/// opens its url on the context's web screen, and before there is a context keeps it for the host's
/// scene to open as it becomes active (`takePendingOpenUrl`). A cold start from a tap hands the
/// response to the scene too, which reads the url with `appUrl(of:)`.
///
/// It says nothing of a notification that arrives while the app is in front, which is how iOS is told
/// to show none: a push message is on the page there already.
public final class NotificationTaps: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationTaps()
    /// The key of a notification's app url in its userInfo.
    static let appUrlKey = "dimx_app_url"

    private var pendingOpenUrl: String?

    private override init() {
        super.init()
    }

    /// From a feature that posts notifications, as it starts: before the app has finished launching
    /// when iOS launches it for a tap, so the tap finds the delegate in place.
    static func install() {
        let center = UNUserNotificationCenter.current()
        if center.delegate == nil {
            center.delegate = shared
        }
    }

    /// The app url a notification of the SDK's carries, for a host handling the tap itself (a cold start's `connectionOptions.notificationResponse`).
    public static func appUrl(of response: UNNotificationResponse) -> String? {
        response.notification.request.content.userInfo[appUrlKey] as? String
    }

    /// A url a notification's tap asked for before a screen could open it; the host's scene opens it as it becomes active.
    public static func takePendingOpenUrl() -> String? {
        let url = shared.pendingOpenUrl
        shared.pendingOpenUrl = nil
        return url
    }

    /// The tap: its url opened by the context when there is one, kept for the host's scene otherwise.
    public func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                       withCompletionHandler completionHandler: @escaping () -> Void) {
        if let url = NotificationTaps.appUrl(of: response) {
            Logger.info("NotificationTaps: tapped, opening \(url)")
            if Context.isInitialized {
                Context.inst().showWebScreen(url)
            } else {
                pendingOpenUrl = url
            }
        }
        completionHandler()
    }
}
