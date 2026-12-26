//
//  AppConfig.swift
//  DimxCore
//
//  Created by Sergii Romanov on 21/07/2023.
//  Copyright © 2023 Dimensions. All rights reserved.
//

import Foundation
import UIKit

public class AppConfig
{
    private var mDimensions: [String] = []
    private var mShowAppScreenAction: ((String) -> Void)?
    private var mSharePhotoEnabled: Bool = false
    private var mShareVideoEnabled: Bool = false
    private var mAppScreenSplash: String = ""
    private var mGoogleClientId: String = ""
    private var mAppleSignInEnabled: Bool = true
    // Telemetry (the engine's TelemetryManager, posting to the platform's
    // receiver): off unless the host app turns it on - an SDK consumer's data
    // is theirs to send. The app name is what the receiver files it under.
    private var mTelemetryEnabled: Bool = false
    private var mTelemetryApp: String = "ios-sdk"
    private var mVenueTrackingEnabled: Bool = false
    private var mVisitRecordingEnabled: Bool = false
    // Push notifications (PushNotifications): off unless the host app turns them on - they take
    // the push capability, and the phone's question to its user.
    private var mPushNotificationsEnabled: Bool = false
    // Back from a dimension's front to the app's home, the list of all dimensions: there
    // unless the host app is one dimension alone and turns it off.
    private var mBackToDimensionListEnabled: Bool = true
    // A route followed with the app off screen (RouteGuidance): off unless the host app turns it
    // on - it takes the location background mode and a widget extension of the host's.
    private var mRouteGuidanceEnabled: Bool = false

    public init() {}

    /// Makes the engine this app's dimensions alone - an app of one dimension calls it once,
    /// with that dimension's id. The engine then lists, enters, preloads and looks for nearby
    /// no other: Live View shows only these, whatever else is around, a code or link of
    /// another dimension enters nothing, and the account's other dimensions are not loaded.
    /// Each named dimension keeps the account's own record of it (its env, the user's role,
    /// the language chosen for it) and is on in Live View even where the account has switched
    /// it off. Not called, the engine is every dimension's, as in the DimensionX app.
    public func addDimension(_ id: String) {
        mDimensions.append(id)
    }

    /// The dimensions the app is made for, as the host named them; empty for an app of every dimension.
    func dimensions() -> [String] {
        return mDimensions
    }

    public func setShowAppScreenAction(_ callback: ((String) -> Void)?) {
        mShowAppScreenAction = callback
    }

    func showAppScreenAction() -> ((String) -> Void)? {
        return mShowAppScreenAction
    }

    // Does nothing since 2026-10-04: the AR screen's QR scan button is gone, the
    // camera reads a code by itself. Kept so an app built against an older SDK
    // keeps compiling.
    @available(*, deprecated, message: "The QR scan button is gone; codes are read from the camera by themselves. This does nothing.")
    public func setQRCodeEnabled(_ value: Bool) {
    }

    public func setSharePhotoEnabled(_ value: Bool) {
        mSharePhotoEnabled = value
    }
    
    public func setShareVideoEnabled(_ value: Bool) {
        mShareVideoEnabled = value
    }
    
    /// The app's launch screen, by its storyboard's name ("LaunchScreen"), for the web
    /// screen to show while its first page loads. The system shows that screen while
    /// the app starts; an app that opens on the web screen names it here, and the
    /// screen holds the same picture over the web view until the page has its content
    /// up - one picture from the tap on the icon to the page, with no blank web view
    /// in between. Unset, and for any page loaded again later, the screen covers a
    /// loading page with a plain surface and its spinner.
    public func setAppScreenSplash(_ storyboardName: String) {
        mAppScreenSplash = storyboardName
    }

    func appScreenSplash() -> String {
        return mAppScreenSplash
    }
    
    // Overrides the OAuth client id used for native Google sign-in. Left unset, it comes
    // from GoogleService-Info.plist (CLIENT_ID) or the GIDClientID Info.plist key; with
    // none of the three, the web page falls back to its own popup for Google - which
    // Google then refuses with disallowed_useragent.
    public func setGoogleClientId(_ value: String) {
        mGoogleClientId = value
    }

    func googleClientId() -> String {
        return mGoogleClientId
    }

    // Native Sign in with Apple needs the com.apple.developer.applesignin entitlement and
    // a provisioning profile that carries it. A build without the capability must turn
    // this off, so the page uses its own popup instead of a sheet that fails immediately.
    public func setAppleSignInEnabled(_ value: Bool) {
        mAppleSignInEnabled = value
    }

    func appleSignInEnabled() -> Bool {
        return mAppleSignInEnabled
    }

    /// Turns the engine's telemetry on: crash markers, errors, session and
    /// frame-rate records to the platform's receiver, verbose on request from
    /// the platform's diagnostics switch. `app` names the build to the receiver
    /// (the DimensionX app is "ios-app"; a consumer leaves the default).
    public func setTelemetryEnabled(_ value: Bool, app: String = "ios-sdk") {
        mTelemetryEnabled = value
        mTelemetryApp = app
    }

    func telemetryEnabled() -> Bool {
        return mTelemetryEnabled
    }

    /// Turns the venue tracking on: for a venue the page configures and the visitor enables, the
    /// platform hears when they came and when they left - times, and no position. iOS tells it by a
    /// region round the venue, whatever the app is doing; where the visitor allowed the location only
    /// while the app is in use, the app itself notices that it was opened there (VenueTracker). The
    /// host also calls `VenueTracker.launch` from its app delegate, so that a relaunch by iOS for the
    /// region finds the tracker, and declares the location usage strings (When In Use, and Always for
    /// the region) and a `VenueTracking` purpose under NSLocationTemporaryUsageDescriptionDictionary.
    public func setVenueTrackingEnabled(_ value: Bool) {
        mVenueTrackingEnabled = value
    }

    func venueTrackingEnabled() -> Bool {
        return mVenueTrackingEnabled
    }

    /// Turns the recording of visits on, beside the venue tracking and in the region's place: from the
    /// arrival until the departure is confirmed the app records its fixes, the venue's beacons and what
    /// was not observed, through app switches and the locked screen, in a background location session
    /// iOS shows on the status bar. Off: the recordings were not reliable enough to go by (2026-12-19),
    /// and the code is kept for experiments. The host then declares the `location` background mode
    /// too, which Apple takes only from an app that goes on using the location behind others.
    public func setVisitRecordingEnabled(_ value: Bool) {
        mVisitRecordingEnabled = value
    }

    func visitRecordingEnabled() -> Bool {
        return mVenueTrackingEnabled && mVisitRecordingEnabled
    }

    /// Turns push notifications on: what the platform has to tell the user - a receipt was checked, a
    /// prize is waiting, a venue has news they agreed to hear - shown by the phone while the app is
    /// closed. Nothing is asked at the start: the page puts its question when the user has just done
    /// something they will be told of, and the phone's own follows a yes. Signed out, the phone gets none.
    ///
    /// The host adds the Push Notifications capability to its target, forwards the two answers iOS
    /// gives its app delegate to `PushNotifications.didRegister` and `didFailToRegister`, and opens
    /// the url of a tap that started the app (`NotificationTaps.appUrl(of:)`). Apple takes a message
    /// only from a key of the app's own team, so the platform has to hold one for it.
    public func setPushNotificationsEnabled(_ value: Bool) {
        mPushNotificationsEnabled = value
    }

    func pushNotificationsEnabled() -> Bool {
        return mPushNotificationsEnabled
    }

    /// Keeps a route going while the app is off screen: a visitor who starts a route on a venue's
    /// map and locks the phone, or opens another app, is still guided - the route is a Live
    /// Activity on the Lock Screen with where to, how far and the next step, and the positions it
    /// goes by keep coming until they arrive, end it or stop moving (RouteGuidance). It begins
    /// only while the app is on screen, under the grant for while the app is in use, and where the
    /// phone does not allow Live Activities nothing runs off screen.
    ///
    /// The host declares the `location` background mode (UIBackgroundModes) and
    /// NSSupportsLiveActivities in its Info.plist, adds a widget extension that lists
    /// `RouteGuidanceWidget` of the DimxRouteActivity product, and hands the tap on the activity
    /// to `RouteGuidance.opened(by:)` from its scene's `scene(_:continue:)`. Without the two
    /// Info.plist entries this does nothing, and says so in the log.
    public func setRouteGuidanceEnabled(_ value: Bool) {
        mRouteGuidanceEnabled = value
    }

    func routeGuidanceEnabled() -> Bool {
        return mRouteGuidanceEnabled
    }

    /// Whether the dimension page's back arrow, at the dimension's front, leaves for the app's
    /// home - the list of all dimensions. An app that is one dimension alone, opening on its
    /// page, turns it off: there the front has no arrow, and the app's own back does nothing.
    /// Further in - a page of the dimension's app, a tab - the arrow still leads back to the
    /// front, and through the page's history where it has some.
    public func setBackToDimensionListEnabled(_ value: Bool) {
        mBackToDimensionListEnabled = value
    }

    func backToDimensionListEnabled() -> Bool {
        return mBackToDimensionListEnabled
    }

    /// What the page acts on of this config, as JSON text: put on the window at document start
    /// (WebViewCtrl), where WebInterface.js's getAppConfig hands it to the page.
    func pageConfigJson() -> String {
        let page: [String: Any] = ["back_to_dimension_list": mBackToDimensionListEnabled,
                                   // Whether the page tells its routes to the shell (Native.routeGuidance).
                                   "route_guidance": RouteGuidance.available(self)]
        guard let data = try? JSONSerialization.data(withJSONObject: page),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    /// The identity the engine reports under: this app's bundle version, the
    /// OS, the device model - read here on the Swift side, where they are known.
    private func telemetryJson() -> [String: Any] {
        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String) ?? "unknown"
        let build = (info?["CFBundleVersion"] as? String) ?? ""
        var systemInfo = utsname()
        uname(&systemInfo)
        let model = withUnsafePointer(to: &systemInfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(validatingUTF8: $0) ?? "" }
        }
        let osVersion = UIDevice.current.systemVersion
        return [
            "enabled": mTelemetryEnabled,
            "app": mTelemetryApp,
            // The version as the store shows it, the receiver's version label; the build beside it, never in it.
            "version": version,
            "build": build,
            "platform": "ios",
            "os": "iOS \(osVersion)",
            "os_major": String(osVersion.split(separator: ".").first ?? ""),
            "device_model": model
        ]
    }

    func toJsonString() -> String {
        var jsonObject: [String: Any] = [
            "back_enabled": mShowAppScreenAction != nil,
            "share_photo_enabled": mSharePhotoEnabled,
            "share_video_enabled": mShareVideoEnabled
        ]
        if mDimensions.count > 0 {
            jsonObject["dimensions"] = mDimensions
        }
        jsonObject["telemetry"] = telemetryJson()
        // The device's language, for a dimension's scene when neither the user's choice for
        // it nor the user's language is known - all an app with no page of ours has (the
        // engine's Settings::deviceLanguage).
        jsonObject["device_language"] = Locale.preferredLanguages.first ?? ""
        do {
            let jsonData = try JSONSerialization.data(withJSONObject: jsonObject)
            let str = String(data: jsonData, encoding: .utf8)
            return str != nil ? str! : ""
        } catch {
            Logger.error("Error creating AppConfig JSON data: \(error)")
        }
        return ""
    }
}
