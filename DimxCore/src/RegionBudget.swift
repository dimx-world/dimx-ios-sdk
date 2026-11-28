import CoreLocation

/// iOS monitors at most twenty regions for an app - circular and beacon regions together, across
/// every CLLocationManager of the process, whoever registered them: a twenty-first is refused with
/// a monitoring failure, and nothing says which feature lost. The venue tracking (VenueTracker)
/// registers the SDK's, and a host app may register its own, so the tracking asks here how much
/// room is left before it registers - and takes no more than four venues' worth however much is
/// left, a fence and a beacon region each (VenueTracker.maxWatchedVenues).
enum RegionBudget {
    static let limit = 20

    /// How many more regions may be registered. `replacing` names regions about to be registered
    /// again under the identifiers they have: iOS replaces a region of the same identifier, so
    /// those take no new room.
    static func room(_ manager: CLLocationManager, replacing: Set<String> = []) -> Int {
        limit - manager.monitoredRegions.filter { !replacing.contains($0.identifier) }.count
    }
}
