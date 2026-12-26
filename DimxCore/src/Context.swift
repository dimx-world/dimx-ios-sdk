//
//  Context.swift
//  DimxCore
//
//  Created by Sergii Romanov on 21/07/2023.
//  Copyright © 2023 Dimensions. All rights reserved.
//

import Foundation
import UIKit
import Metal
import AVFoundation
import DimxNative

func topMostViewController() -> UIViewController? {
    var topController: UIViewController? = UIApplication.shared.keyWindow?.rootViewController
    while let presentedViewController = topController?.presentedViewController {
        topController = presentedViewController
    }
    return topController
}

// NSObject so the app-lifecycle notifications below can target it with a
// selector - the engine's foreground/background handshake hangs off them.
public class Context: NSObject
{
    static var sInstance: Context!

    private let mSettings = AppSettings()
    private var mAppConfig: AppConfig!
    private var mLocationManager: LocationManager!
    private var mPermissions: PermissionsManager!
    private var mWindow: UIWindow!

    private var mARViewCtrl: ARViewCtrl!
    /**
     * The one handler of the platform's verdict on this build - told whenever
     * it changes, and at once of the one that stands, if one does, when it is
     * set; nil removes it.
     */
    /// Where the engine keeps what it fetched of the dimensions (res/ResourceCache) - the
    /// files a dimension seen before opens from with no network, and the dimensions saved for
    /// offline use. Under Application Support rather than Caches, which iOS purges when it is
    /// short of room, and excluded from backups: it is this device's copy of what the
    /// platform holds. Until 2026-10-08 the whole of Library/Caches was the engine's cache.
    static func engineCachePath(_ libPath: String) -> String {
        let path = libPath + "/Application Support/world.dimx/Cache"
        var url = URL(fileURLWithPath: path)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        } catch {
            Logger.error("The engine's cache directory could not be made at [\(path)]: \(error) - nothing is kept for offline use")
        }
        return path
    }

    public var clientUpdateHandler: ((ClientUpdate) -> Void)? {
        didSet {
            if let handler = clientUpdateHandler, let update = clientUpdate {
                handler(update)
            }
        }
    }
    private var mWebViewCtrl: WebViewCtrl?

    // The engine thread reads the interface orientation every frame (camera
    // projection, background plane) and must not go near UIKit for it. Cached
    // here and refreshed from the main thread on every event that can change it.
    private let mOrientationLock = NSLock()
    private var mInterfaceOrientation: UIInterfaceOrientation = .portrait

    static public func initialize(_ window: UIWindow, _ appConfig: AppConfig) {
        if sInstance != nil {
            fatalError("Context already initialized")
        }
        sInstance = Context()
        sInstance.initializeInternal(window, appConfig)
    }

    static public func inst() -> Context {
        return sInstance
    }

    /// Whether `initialize` has run: what a caller that may be reached before the host's scene connects asks first.
    static var isInitialized: Bool {
        return sInstance != nil
    }
    
    override init() { super.init() }

    func initializeInternal(_ window: UIWindow, _ appConfig: AppConfig) {
        mAppConfig = appConfig
        mLocationManager = LocationManager()
        mPermissions = PermissionsManager(mLocationManager,
                                          usesNotifications: appConfig.visitRecordingEnabled() || appConfig.pushNotificationsEnabled())
        mWindow = window

        refreshInterfaceOrientation()

        // The category now, the session when the app is in front (activateAudioSession). Activated here it was
        // refused whenever iOS launched the app in the background - for a region the venue tracking watches -
        // since an app without the audio background mode may not take the audio there; the engine opens its
        // own audio with the first sound, and asks again while it is refused.
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback)
        } catch {
            Logger.error("The audio session refuses the playback category: \(error)")
        }

        NotificationCenter.default.addObserver(self, selector: #selector(appDidEnterBackground),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appWillEnterForeground),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appDidBecomeActive),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(audioSessionInterrupted(_:)),
                                               name: AVAudioSession.interruptionNotification, object: nil)

        initEngineInternal()

        // A host that initializes the SDK with the app already in front hears no didBecomeActive until the next.
        if UIApplication.shared.applicationState == .active {
            activateAudioSession()
        }

        // The venue tracking: its switches and who this install is, kept for the app delegate's
        // VenueTracker.launch, which a relaunch by iOS for a region event reaches and this does not.
        VenueTracker.applyConfig(enabled: appConfig.venueTrackingEnabled(), recording: appConfig.visitRecordingEnabled(),
                                 appInstance: mSettings.appInstanceId())

        if appConfig.pushNotificationsEnabled() {
            // A push tapped from here on; the one that started the app is the host's scene's to open.
            NotificationTaps.install()
        }

        if RouteGuidance.available(appConfig) {
            RouteGuidance.shared.start()
        }
    }

    // The engine belongs to the app, not to a screen: it is created here, runs on
    // its own thread for the life of the process and keeps updating whether or
    // not anything is on screen. ARViewCtrl only lends it a layer.
    private func initEngineInternal() {
        guard let device = MTLCreateSystemDefaultDevice() else {
            fatalError("Metal is not supported on this device")
        }

        let screenBounds = mWindow.screen.bounds
        let scale = mWindow.screen.scale
        let screenSize = CGSize(width: screenBounds.width * scale, height: screenBounds.height * scale)

        Renderer.initSingleton(device, screenSize)

        initEngineCallbacks()
        initAnalyticsInfo()

        let libPath = try! FileManager.default.url(for: .libraryDirectory, in: .userDomainMask, appropriateFor: nil, create: false).path

        Logger.info("SWIFT: initializing engine, screen \(screenSize)")
        initEngine(mSettings.appInstanceId(),
                   Bundle.module.bundlePath.appending("/data"),
                   DeviceKeyFile.engineStorage(libPath),
                   Context.engineCachePath(libPath),
                   "ExtMedia",
                   mAppConfig.toJsonString(),
                   Int(screenSize.width),
                   Int(screenSize.height))
        // What iOS recorded of previous runs' deaths, delivered by MetricKit now that the engine can take them.
        CrashReports.shared.start()
    }

    // Every one of these is called from the engine thread. The ones that touch
    // UIKit hop to the main queue here, at the boundary - the C++ side has no
    // business knowing which of them do. The C strings are only valid for the
    // duration of the call, so they are copied before the hop.
    private func initEngineCallbacks() {
        g_swiftEngine().pointee.showKeyboard = {
            DispatchQueue.main.async { Context.inst().arViewCtrl()?.showKeyboard() }
        }
        g_swiftEngine().pointee.hideKeyboard = {
            DispatchQueue.main.async { Context.inst().arViewCtrl()?.hideKeyboard() }
        }
        g_swiftEngine().pointee.showAppScreen = { (url: UnsafePointer<CChar>!) -> Void in
            let url = String(cString: url)
            DispatchQueue.main.async { Context.inst().showAppScreen(url) }
        }
        g_swiftEngine().pointee.openUrlExternal = { (url: UnsafePointer<CChar>!) -> Void in
            let url = String(cString: url)
            DispatchQueue.main.async { Context.inst().openUrlExternal(url) }
        }
        g_swiftEngine().pointee.requestGeolocationUpdate = {
            // CLLocationManager belongs to the thread it was created on.
            DispatchQueue.main.async { Context.inst().locationManager().onRequestGeolocatinUpdate() }
        }
        g_swiftEngine().pointee.beaconsRegisterUuid = { (rawUuid: UnsafePointer<CChar>!) -> Void in
            let uuid = String(cString: rawUuid)
            DispatchQueue.main.async { Context.inst().locationManager().beaconsRegisterUuid(uuid) }
        }
        g_swiftEngine().pointee.beaconsStopScanning = {
            DispatchQueue.main.async { Context.inst().locationManager().beaconsStopScanning() }
        }
        g_swiftEngine().pointee.updateGeolocation = { (rawValue: UnsafePointer<CChar>!) -> Void in
            let value = String(cString: rawValue)
            DispatchQueue.main.async {
                guard let page = Context.inst().webViewCtrl() else { return }
                page.onsGeolocationUpdate(value)
                // A route followed off screen goes by these (RouteGuidance's limit on their silence).
                RouteGuidance.shared.onPosition()
            }
        }
        g_swiftEngine().pointee.updateBeaconStatuses = { (rawValue: UnsafePointer<CChar>!) -> Void in
            guard let rawValue = rawValue else { return }
            // The C++ string ends with this call; copy it before crossing queues.
            let value = String(cString: rawValue)
            DispatchQueue.main.async { Context.inst().webViewCtrl()?.updateBeaconStatuses(value) }
        }
        g_swiftEngine().pointee.shareMedia = { (path: UnsafePointer<CChar>!, text: UnsafePointer<CChar>!) -> Void in
            let path = String(cString: path)
            let text = String(cString: text)
            DispatchQueue.main.async { Context.inst().arViewCtrl()?.shareMedia(path, text) }
        }
        // On the engine thread: the file is set aside before this returns (ExtMediaStore).
        g_swiftEngine().pointee.saveToGallery = { (path: UnsafePointer<CChar>!) -> Void in
            ExtMediaStore.saveToPhotos(String(cString: path))
        }
        // A runtime permission the engine asks for by name, answered under the request's id.
        g_swiftEngine().pointee.requestPermission = { (requestId: UInt64, name: UnsafePointer<CChar>!) -> Void in
            let name = String(cString: name)
            DispatchQueue.main.async {
                switch name {
                case "microphone":
                    PermissionsManager.requestMicrophone { granted in
                        Engine_onPermissionResult(requestId, granted)
                    }
                default:
                    Logger.error("requestPermission: unknown permission [\(name)]")
                    Engine_onPermissionResult(requestId, false)
                }
            }
        }
        // The video recorder (VideoRecorder.swift), for the engine's IOSVideoEncoder, with
        // the microphone of its own. Engine thread, where the frames come from.
        g_swiftEngine().pointee.videoRecorderStart = { (path: UnsafePointer<CChar>!, width: Int, height: Int, audio: Bool) -> Bool in
            return VideoRecorder.shared.start(path: String(cString: path), width: width, height: height, audio: audio)
        }
        g_swiftEngine().pointee.videoRecorderStop = { (stopId: UInt64) -> Void in
            VideoRecorder.shared.stop(id: stopId)
        }
        // Deliberately synchronous, and deliberately touches nothing but Metal:
        // the engine thread calls this to drain the GPU before it parks.
        g_swiftEngine().pointee.waitForGpuIdle = {
            Renderer.instance.waitForGpuIdle()
        }

        Renderer.initCallbacks()
        DeviceAR.initCallbacks()
        // HTTP for the engine (res/HttpClient, IOSHttpClient): the platform's client off the
        // engine thread, the answer handed back under the request's id through Http_onResponse.
        // The headers come as one JSON object. A policy change is told to the web page on the
        // main queue.
        g_swiftEngine().pointee.httpRequest = { (id: UInt64, method: UnsafePointer<CChar>!, url: UnsafePointer<CChar>!, headersJson: UnsafePointer<CChar>!, body: UnsafePointer<CChar>!) -> Void in
            let urlText = String(cString: url)
            guard let parsed = URL(string: urlText) else {
                Http_onResponse(id, 0, nil, 0, "not a url: \(urlText)")
                return
            }
            var headers: [String: String] = [:]
            if let data = String(cString: headersJson).data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
                headers = object
            }
            let text = String(cString: body)
            let request = HttpClient.Request(method: String(cString: method), url: parsed, headers: headers, body: text.isEmpty ? nil : text.data(using: .utf8))
            HttpClient.shared.send(request) { result in
                switch result {
                case .success(let response):
                    // The bytes as they came: a map's pack is binary, and as text it came apart.
                    response.body.withUnsafeBytes { bytes in
                        Http_onResponse(id, Int32(response.status), bytes.baseAddress, bytes.count, "")
                    }
                case .failure(let error):
                    Http_onResponse(id, 0, nil, 0, error.localizedDescription)
                }
            }
        }
        g_swiftEngine().pointee.telemetryPolicyChanged = { (json: UnsafePointer<CChar>!) -> Void in
            let policy = String(cString: json)
            DispatchQueue.main.async { Context.inst().webViewCtrl()?.notifyTelemetryPolicy(policy) }
        }
        g_swiftEngine().pointee.clientUpdate = { (json: UnsafePointer<CChar>!) -> Void in
            let update = ClientUpdate(json: String(cString: json))
            DispatchQueue.main.async { Context.inst().clientUpdateReceived(update) }
        }
        // Dimensions kept for offline use, for the page: the progress of a save, and the list.
        g_swiftEngine().pointee.offlineProgress = { (json: UnsafePointer<CChar>!) -> Void in
            let progress = String(cString: json)
            DispatchQueue.main.async { Context.inst().webViewCtrl()?.notifyOfflineProgress(progress) }
        }
        g_swiftEngine().pointee.offlineDimensions = { (json: UnsafePointer<CChar>!) -> Void in
            let list = String(cString: json)
            DispatchQueue.main.async { Context.inst().webViewCtrl()?.notifyOfflineDimensions(list) }
        }
        // A dimension's map visit, as the page asked: the studio's map draws its tiles.
        g_swiftEngine().pointee.mapVisit = { (json: UnsafePointer<CChar>!) -> Void in
            let visit = String(cString: json)
            DispatchQueue.main.async { Context.inst().webViewCtrl()?.notifyMapVisit(visit) }
        }
        Texture.initCallbacks()
        Material.initCallbacks()
        Mesh.initCallbacks()
        Renderable.initCallbacks()
    }

    private func initAnalyticsInfo() {
        AnalyticsManager_setOSVersion(UIDevice.current.systemVersion)

        var systemInfo = utsname()
        uname(&systemInfo)
        let deviceModel = withUnsafePointer(to: &systemInfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) {
                ptr in String.init(validatingUTF8: ptr)
            }
        }
        AnalyticsManager_setDeviceModel(deviceModel)
    }

    // MARK: - App lifecycle

    // This must not return until the update loop has stopped and the GPU has
    // gone idle. Submitting GPU work after the app is backgrounded is what the
    // iOS watchdog kills apps for, so unlike Android's setAppInForeground(false)
    // the handshake here is synchronous. engineEnterBackground blocks.
    @objc private func appDidEnterBackground() {
        Logger.info("Context: app did enter background")
        if mARViewCtrl != nil && mARViewCtrl.isCurrentlyVisible {
            // Android prints this from ARActivity.onPause, which a backgrounding
            // fires too; here viewWillDisappear does not, so it is said here.
            Logger.info("================================================================================")
            Logger.info("Swift ARViewCtrl: exiting AR mode (app backgrounded)")
            Logger.info("================================================================================")
        }
        engineEnterBackground()
    }

    @objc private func appWillEnterForeground() {
        Logger.info("Context: app will enter foreground")
        refreshInterfaceOrientation()
        engineEnterForeground()

        if mARViewCtrl != nil && mARViewCtrl.isCurrentlyVisible {
            mARViewCtrl.onScreenResume()
        }
    }

    // Every time the app comes to the front, not once: iOS leaves an interrupted session inactive, and a
    // call that held the audio when the app started holds it until it ends. Active already, this costs nothing.
    @objc private func appDidBecomeActive() {
        activateAudioSession()
    }

    @objc private func audioSessionInterrupted(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: raw) == .ended else {
            return
        }
        // In the background the audio is not the app's to take; the return to the front takes it.
        DispatchQueue.main.async {
            if UIApplication.shared.applicationState == .active {
                self.activateAudioSession()
            }
        }
    }

    // Main queue. A refusal is said and waited out: the engine's sounds wait for their device, which asks
    // again by itself, and the next return to the front asks here again.
    private func activateAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            Logger.warn("Context: the audio session does not activate - no sound until it does: \(error)")
        }
    }

    func openUrlExternal(_ urlString: String) {
        guard let url = URL(string: urlString) else {
            Logger.error("Invalid external URL: \(urlString)")
            return
        }
        // A web address alone, for the browser: the string is a dimension's script's
        // (dimx.host.openUrl). The engine refuses the rest already (AppUtils::scriptOpenUrl).
        let scheme = url.scheme?.lowercased() ?? ""
        guard scheme == "http" || scheme == "https", !(url.host ?? "").isEmpty else {
            Logger.error("Not a web address, not opened: \(urlString)")
            return
        }
        guard UIApplication.shared.canOpenURL(url) else {
            Logger.error("Unable to open external URL: \(urlString)")
            return
        }
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }

    /// Asks for and reports the permissions the AR screen needs. Nothing is
    /// cached: `showARScreen` asks on every call, so a denial is recovered
    /// from by tapping the camera button again once Settings has changed.
    public func permissions() -> PermissionsManager {
        return mPermissions
    }

    public func settings() -> AppSettings {
        return mSettings
    }

    func appConfig() -> AppConfig {
        return mAppConfig
    }

    func locationManager() -> LocationManager {
        return mLocationManager
    }

    // Optional now: the engine starts with the app and can call back before any
    // AR screen has ever been created.
    func arViewCtrl() -> ARViewCtrl? {
        return mARViewCtrl;
    }

    func webViewCtrl() -> WebViewCtrl? {
        return mWebViewCtrl;
    }

    public func showAppScreen(_ args: String) {
        mAppConfig.showAppScreenAction()?(args)
    }

    /**
     * The platform's verdict on this build as the engine last handed it over,
     * with every handshake answer - or nil while it has nothing to say, or has
     * not answered yet; `updateStatus` tells those two apart.
     */
    public private(set) var clientUpdate: ClientUpdate?
    private var mUpdateAnswered = false

    /// Where this build stands: `.unknown` until a registration has been answered on this run, `.none` when it said nothing.
    public var updateStatus: UpdateStatus {
        if let update = clientUpdate {
            return update.isRequired ? .required(update) : .advisory(update)
        }
        return mUpdateAnswered ? .none : .unknown
    }

    /// From the engine (CLIENT_UPDATE_REQUEST), on the main queue: the verdict a handshake answer carried.
    func clientUpdateReceived(_ update: ClientUpdate?) {
        let previous = clientUpdate
        clientUpdate = update
        mUpdateAnswered = true
        guard let update = update, update.json != previous?.json else {
            return   // nothing to say, or the same verdict again - a reconnect - is not news
        }
        clientUpdateHandler?(update)
    }

    /// What a host app that handles nothing itself sees: the platform's wording,
    /// and the store when it named one - the same shape as the camera-denied alert.
    private func presentUpdateRequiredAlert(_ update: ClientUpdate) {
        guard let top = topMostViewController() else {
            Logger.error("Client update: no view controller to present the alert on")
            return
        }
        let alert = UIAlertController(title: "Update required", message: update.displayMessage, preferredStyle: .alert)
        if let link = update.url, let storeUrl = URL(string: link) {
            alert.addAction(UIAlertAction(title: "Update", style: .default) { _ in
                UIApplication.shared.open(storeUrl)
            })
        }
        alert.addAction(UIAlertAction(title: "Not now", style: .cancel))
        top.present(alert, animated: true)
    }

    /// Opens the AR screen once the user has granted what it needs, asking for
    /// whatever is still undecided. Only the camera is required: a refusal
    /// shows an alert with a way to Settings, then runs `onDenied` - a deep
    /// link falls back to the web screen there, the camera button on the web
    /// screen has nothing to fall back to. Location is recommended: without it
    /// the screen still opens, with a toast saying it cannot find nearby
    /// content. Beacon ranging is only logged when Bluetooth is off.
    public func showARScreen(_ url: String, _ settingsData: String, _ accountData: String,
                             onDenied: (() -> Void)? = nil,
                             onUpdateRequired: ((ClientUpdate) -> Void)? = nil) {
        // A build the platform has refused opens nothing: the screens talk to
        // a backend that has moved past this version, so the holder is told to
        // update instead. The host app decides how - it hears the error, and
        // without a handler the SDK says it itself.
        if let update = clientUpdate, update.isRequired {
            Logger.warn("AR screen refused: \(DimxError.updateRequired(update).localizedDescription)")
            if let handler = onUpdateRequired {
                handler(update)
            } else {
                presentUpdateRequiredAlert(update)
            }
            return
        }
        mPermissions.requestAR { [self] outcome in
            if !outcome.camera {
                Logger.warn("AR screen refused: camera access denied")
                mPermissions.presentCameraDeniedAlert(outcome) { onDenied?() }
                return
            }
            if !outcome.bluetooth {
                Logger.warn("Bluetooth is off: beacon ranging unavailable, positioning falls back to GPS")
            }
            presentARScreen(url, settingsData, accountData)
            if !outcome.location {
                Logger.warn("Location access denied: Live View opens without nearby content")
                Toast.show("Access to your location is off for this app, so Live View cannot find nearby content.\(outcome.settingsHint)")
            }
        }
    }

    private func presentARScreen(_ url: String, _ settingsData: String, _ accountData: String) {
        if (mARViewCtrl == nil) {
            mARViewCtrl = ARViewCtrl()
            mARViewCtrl.modalPresentationStyle = .fullScreen //or .overFullScreen for transparency
        }

        // The session is handed to the screen and applied when it comes
        // up, rather than reloaded from here - the engine is already
        // running and the screen is what decides it is live.
        mARViewCtrl.pendingUrl = url
        mARViewCtrl.pendingSettingsData = settingsData
        mARViewCtrl.pendingAccountData = accountData

        if mARViewCtrl.isCurrentlyVisible {
            mARViewCtrl.onScreenResume()
            return
        }

        // The AR screen cross-fades in over the web screen, showing the engine's Live
        // View cover (LiveViewCover in core) until the camera's first frame, instead of
        // replacing it in one frame. The camera starts meanwhile.
        UIView.transition(with: mWindow, duration: 0.3, options: [.transitionCrossDissolve], animations: { [self] in
            mWindow.rootViewController!.dismiss(animated: false)
            mWindow.rootViewController!.present(mARViewCtrl, animated: false, completion: nil)
        })
    }

    public func showWebScreen(_ webUrl: String) {
        if (mWebViewCtrl == nil) {
            mWebViewCtrl = WebViewCtrl()
            mWebViewCtrl!.modalPresentationStyle = .fullScreen
        }

        mWindow.rootViewController!.dismiss(animated: false)
        mWindow.rootViewController!.present(mWebViewCtrl!, animated: false, completion: {[self, webUrl] in
            mWebViewCtrl!.loadWebUrl(webUrl)
        })
    }

    public func convertAppUrlToWebUrl(_ appUrl: String) -> String {
        let stringObj = String_create(UnsafeRawPointer(bitPattern: 0))
        cppConvertAppUrlToWebUrl(mSettings.webAppHost(), appUrl, stringObj)
        let webUrl = String(cString: String_cstr(stringObj))
        String_delete(stringObj)
        return webUrl
    }
    
    public func reloadARSession(_ url: String, _ settingsData: String, _ accountData: String) {
        DeviceAR.instance.restartSession()
        reloadEngineSession(url, settingsData, accountData)
    }

    // Read from the engine thread every frame - the cached value, never UIKit.
    public func getInterfaceOrientation() -> UIInterfaceOrientation {
        mOrientationLock.lock()
        defer { mOrientationLock.unlock() }
        return mInterfaceOrientation
    }

    // Main thread only.
    func refreshInterfaceOrientation() {
        let orientation = mARViewCtrl?.view.window?.windowScene?.interfaceOrientation
            ?? mWindow?.windowScene?.interfaceOrientation
            ?? .portrait

        mOrientationLock.lock()
        let changed = mInterfaceOrientation != orientation
        mInterfaceOrientation = orientation
        mOrientationLock.unlock()

        if changed {
            Logger.info("Context: interface orientation is now \(orientation.rawValue)")
        }
    }
}
