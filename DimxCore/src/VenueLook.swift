import CoreLocation
import Foundation

/// The look for a venue while the app is in front: one fix as it comes there, and one every five
/// minutes while it stays. A fix inside the fence of a venue the visitor tracks is told as a sign of
/// the stay - the venue, the time and how accurate the fix was; where the phone is goes no further
/// than this class. It is all the detection there is for a visitor who allowed the location only while
/// the app is in use; with the fence watched, it notices the visit whose crossing iOS missed. The iOS
/// twin of android-app's VenueLook.
///
/// A look only ever says that the phone is there. One that puts it elsewhere ends nothing: leaving is
/// the fence's to tell, and a fix may be a faked one (VenueVisit.FixGate).
///
/// Main thread only, with a location manager of its own: the tracker's belongs to its regions and,
/// where the host records, to the recording.
final class VenueLook: NSObject, CLLocationManagerDelegate {
    private static let everyS: TimeInterval = 5 * 60
    /// A fix this old is still where the phone is, and the engine will have asked for one.
    private static let fixMaxAgeS: TimeInterval = 60
    /// A fix less sure of itself than this says nothing of a circle a few hundred metres wide.
    private static let maxAccuracyM = 100.0

    private let store: VenueTrackingStore
    private let seen: (_ venue: VenueTrackingConfig, _ accuracy: Double) -> Void
    private var manager: CLLocationManager?
    private var timer: Timer?

    init(store: VenueTrackingStore, seen: @escaping (_ venue: VenueTrackingConfig, _ accuracy: Double) -> Void) {
        self.store = store
        self.seen = seen
    }

    /// The app is in front: looks now, and again while it stays there. Called again, begins again.
    func start() {
        if manager == nil {
            let manager = CLLocationManager()
            manager.delegate = self
            manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
            self.manager = manager
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: VenueLook.everyS, repeats: true) { [weak self] _ in self?.look() }
        look()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        manager?.stopUpdatingLocation()   // a fix asked for and not come yet is not wanted any more
    }

    private func look() {
        guard let manager = manager, !venues().isEmpty else { return }
        let status = manager.authorizationStatus
        guard status == .authorizedWhenInUse || status == .authorizedAlways, manager.accuracyAuthorization == .fullAccuracy else {
            return   // not allowed to: that may have changed by the next
        }
        manager.requestLocation()
    }

    private func venues() -> [VenueTrackingConfig] {
        let desired = store.desired()
        let state = store.state()
        return VenueTrackingStore.dimensions(desired)
            .filter { VenueTrackingStore.tracked(desired, state, $0) }
            .compactMap { VenueTrackingStore.config(desired, $0) }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard timer != nil, let fix = locations.last, fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= VenueLook.maxAccuracyM,
              -fix.timestamp.timeIntervalSinceNow <= VenueLook.fixMaxAgeS else { return }
        for venue in venues()
        where venue.fence.distance(toLat: fix.coordinate.latitude, lng: fix.coordinate.longitude) <= venue.fence.radius {
            seen(venue, fix.horizontalAccuracy)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // No fix to be had now (kCLErrorLocationUnknown): the next look asks again. The rest is worth a line.
        if (error as? CLError)?.code != .locationUnknown {
            store.log("the look for a venue got no fix: \(error.localizedDescription)")
        }
    }
}
