//
//  AppSettings.swift
//  dimx-ios-app
//
//  Created by Sergii Romanov on 10/12/2022.
//  Copyright © 2022 Dimensions. All rights reserved.
//

import Foundation

public class AppSettings {
    static private let WEB_APP_HOST_KEY = "web_app_host"

    /// Where the app's page is served from.
    static private let WEB_APP_HOST = "https://app.dimx.world"

    /// Whether the page's host may be pointed elsewhere: in a Debug build alone, which is how a
    /// desk's page is reached (the app's applyWebAppHostOverride, the page's own settings). A
    /// released build loads its page from WEB_APP_HOST and nowhere else - the host is the page
    /// the bridge takes messages from, with the camera and the sign-in, and until December 2026
    /// a value a page had once set was kept for good, on every build.
    #if DEBUG
    static private let hostMovable = true
    #else
    static private let hostMovable = false
    #endif

    // The install id has a file and a class of its own: it is the one setting here
    // that must not be restored onto another device, and the one two threads ask
    // for at once. See AppInstanceId.
    private let mAppInstanceId = AppInstanceId()
    private var mWebAppHost: String!

    func appInstanceId() -> String {
        return mAppInstanceId.id()
    }

    public func webAppHost() -> String {
        if !AppSettings.hostMovable {
            return AppSettings.WEB_APP_HOST
        }
        if mWebAppHost != nil {
            return mWebAppHost
        }
        mWebAppHost = UserDefaults.standard.string(forKey: AppSettings.WEB_APP_HOST_KEY)
        if mWebAppHost == nil {
            setWebAppHost(AppSettings.WEB_APP_HOST)
        } else {
            Logger.info("Loaded existing web app host: \(String(describing: mWebAppHost))")
        }
        return mWebAppHost
    }

    /// Public for the app's own override: a debug build of dimx-ios-app applies the
    /// host Cockpit compiled into its Info.plist here, before the first screen opens.
    public func setWebAppHost(_ value: String) {
        if !AppSettings.hostMovable {
            Logger.warn("web app host [\(value)] refused - a released build loads its page from \(AppSettings.WEB_APP_HOST)")
            return
        }
        if value.isEmpty {
            Logger.warn("web app host refused - no host given")
            return
        }
        mWebAppHost = value
        UserDefaults.standard.setValue(mWebAppHost, forKey: AppSettings.WEB_APP_HOST_KEY)
        Logger.info("Setting web app host: \(String(describing: mWebAppHost))")
    }
}
