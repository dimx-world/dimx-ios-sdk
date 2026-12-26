//
//  LocationManager.swift
//  dimx-ios-app
//
//  Created by Sergii Romanov on 03/08/2022.
//  Copyright © 2022 Dimensions. All rights reserved.
//

import Foundation
import CoreLocation
import DimxNative

class LocationManager: NSObject, CLLocationManagerDelegate {
    private let mManager = CLLocationManager()
    private let mBeaconScanner = BeaconScanner()
    private var mLocation: CLLocation?
    // Everyone waiting on the one prompt that can be up at a time; a second
    // request while it shows joins the list instead of replacing the first.
    private var mAuthCallbacks: [(Bool) -> Void] = []
    // A route is followed off screen (RouteGuidance): the fixes and the ranging go on behind
    // other apps and the lock, with what iOS wants held for it - a CLBackgroundActivitySession.
    private var mRouteGuided = false
    private var mBackgroundSession: AnyObject?
    
    override init() {
        super.init()
        mManager.delegate = self
        mManager.desiredAccuracy = kCLLocationAccuracyBest
        // Every fix CoreLocation has, as Android's LocationProvider takes every
        // fix from its fused client: no displacement gate, since the engine's
        // GeolocationManager already keeps a "significant move" subscriber list
        // for the consumers that want one, while the web view's position dot is
        // on its every-fix list and a gate on top of GPS jitter made the dot
        // move in steps. The filter suppressed delivery only; the receiver runs
        // at this accuracy either way, so nothing is saved by it.
        mManager.distanceFilter = kCLDistanceFilterNone
        mManager.startUpdatingLocation()
        // The compass, where the device has one: the heading of the back camera with the
        // phone upright (headingOrientation's portrait default), handed to the engine
        // at every degree of change.
        if CLLocationManager.headingAvailable() {
            mManager.headingFilter = 1
            mManager.startUpdatingHeading()
        } else {
            Logger.info("location manager: no heading available on this device")
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        // A negative accuracy is a reading CoreLocation does not vouch for; a negative true
        // heading one it cannot correct from magnetic north (no fix yet), handed on as magnetic.
        if newHeading.headingAccuracy < 0 {
            return
        }
        let heading = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        processHeadingUpdate(heading, newHeading.headingAccuracy)
    }
    
    func location() -> CLLocation? {
        return mLocation;
    }
    
    func handleAuthorizationStatus(_ status: CLAuthorizationStatus) {
        Logger.info("location manager authorization status changed: \(status.rawValue)")
        NotificationCenter.default.post(name: PermissionsManager.changedNotification, object: nil)
        switch status {
        case .authorizedWhenInUse, .authorizedAlways:
            answerAuthCallbacks(true)
        case .denied, .restricted:
            answerAuthCallbacks(false)
        case .notDetermined:
            break
        @unknown default:
            break
        }
    }

    private func answerAuthCallbacks(_ granted: Bool) {
        let callbacks = mAuthCallbacks
        mAuthCallbacks.removeAll()
        for callback in callbacks {
            callback(granted)
        }
    }

    /// Location allowed without Precise Location: beacon ranging and the map's fixes get nothing exact.
    func accuracyReduced() -> Bool {
        return mManager.accuracyAuthorization == .reducedAccuracy
    }

    /// The upgrade to Always - or, undecided, the first question with Always to follow (iOS's own order).
    func requestAlways() {
        mManager.requestAlwaysAuthorization()
    }

    func authorizationStatus() -> CLAuthorizationStatus {
        if #available(iOS 14.0, *) {
            return mManager.authorizationStatus
        } else {
            return CLLocationManager.authorizationStatus()
        }
    }
    
    //For iOS >= 14
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        handleAuthorizationStatus(manager.authorizationStatus)
    }
    
    //For iOS < 14
    func locationManager(_ manager: CLLocationManager, didChangeAuthorization status: CLAuthorizationStatus) {
        handleAuthorizationStatus(status)
    }
    
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Logger.error("location manager error: \(error.localizedDescription)")
    }
    
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let loc = locations.last {
            mLocation = loc
            //Logger.info("SWIFT Geolocation update: \(mLocation!)")
            processGeolocationUpdate(mLocation!.coordinate.latitude,
                                     mLocation!.coordinate.longitude,
                                     mLocation!.altitude,
                                     mLocation!.horizontalAccuracy,
                                     mLocation!.verticalAccuracy)
        }
    }
    
    func onRequestGeolocatinUpdate() {
        //Logger.info("SWIFT onRequestGeolocatinUpdate: \(mLocation!)")
        if mLocation != nil {
            processGeolocationUpdate(mLocation!.coordinate.latitude,
                                     mLocation!.coordinate.longitude,
                                     mLocation!.altitude,
                                     mLocation!.horizontalAccuracy,
                                     mLocation!.verticalAccuracy)
        }
    }

    /// Whether the app's Info.plist declares the `location` background mode, without which iOS
    /// stops the fixes as the app leaves the screen - and raises on being asked to keep them.
    static func hasBackgroundMode() -> Bool {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
        return modes.contains("location")
    }

    /// A route the visitor follows is told off screen from here on, or no more (RouteGuidance).
    /// While it is, the fixes this manager has been taking since the app started go on with the
    /// app behind others and the phone locked - iOS keeps to that only for updates that were
    /// running while the app was in front, which is when a route begins - and the beacons go on
    /// being ranged (BeaconScanner). The visitor's grant stays the one for while the app is in
    /// use: iOS counts the app as in use for as long as the session stands, and says so with its
    /// own mark on the status bar. Nothing changes for an app without the background mode.
    func setRouteGuided(_ guided: Bool) {
        if guided == mRouteGuided {
            return
        }
        mRouteGuided = guided
        let background = LocationManager.hasBackgroundMode()
        if guided {
            if !background {
                Logger.warn("location manager: a route is followed and the app's Info.plist has no location background mode - its positions stop with the screen")
            } else {
                if #available(iOS 17.0, *) {
                    mBackgroundSession = CLBackgroundActivitySession()
                }
                mManager.pausesLocationUpdatesAutomatically = false
                mManager.allowsBackgroundLocationUpdates = true
                mManager.showsBackgroundLocationIndicator = true
            }
        } else if background {
            mManager.allowsBackgroundLocationUpdates = false
            mManager.showsBackgroundLocationIndicator = false
            mManager.pausesLocationUpdatesAutomatically = true
            if #available(iOS 17.0, *), let held = mBackgroundSession as? CLBackgroundActivitySession {
                held.invalidate()
            }
            mBackgroundSession = nil
        }
        Logger.info("location manager: fixes \(guided ? (background ? "go on off screen for a route" : "wanted off screen for a route, without the background mode") : "stop with the screen again")")
        mBeaconScanner.setRouteGuided(guided && background)
    }

    /// The engine names a beacon UUID it wants observations for. Ranging is not
    /// started until the first one arrives, and covers exactly the UUIDs registered.
    func beaconsRegisterUuid(_ uuid: String) {
        mBeaconScanner.register(uuid)
    }

    /// The engine has no beacons nearby; ranging and its UUIDs are dropped until the next registration.
    func beaconsStopScanning() {
        mBeaconScanner.stop()
    }
    
    /// Answers at once when the user has already decided, and after the prompt
    /// when they have not. Only `.notDetermined` can be prompted for: iOS never
    /// shows the alert twice, so a denial stands until changed in Settings.
    func requestPermission(_ callback: @escaping (Bool) -> Void) {
        switch authorizationStatus() {
        case .notDetermined:
            let prompting = !mAuthCallbacks.isEmpty
            mAuthCallbacks.append(callback)
            if !prompting {
                mManager.requestWhenInUseAuthorization()
            }
            return
        case .authorizedWhenInUse, .authorizedAlways:
            callback(true)
            return
        case .denied, .restricted:
            callback(false)
            return
        @unknown default:
            break
        }
        callback(false)
    }
}
