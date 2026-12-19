import Foundation

/// One visit as the venue's fence tells it: the phone came, went, came back. What the phone was told
/// goes in as signs, each with its time; what comes out is whether the sign is worth a record,
/// whether the stay is a visit, and when it is over if nothing more is heard. Pure, and the same on
/// Android (android-app's VenueStay.java): both are held to env/venue-tracking/scenarios.json.
///
/// The rules are three times. Less inside than `min_stay_s` is passing by, and no visit. Back within
/// `rejoin_s` is the same visit: the shop across the road, the car park - and a satellite signal
/// faked for some minutes, which takes a phone out of the fence and back without its moving. And a
/// phone that gave no sign for `stay_lost_s` is not taken to be there any more. Nothing is claimed
/// past the last sign: a stay ends when the phone left, or when it was last known to be inside. A
/// phone that was switched off in between knows less (`brokenOff`).
///
/// iOS tells of no stay inside, as Android does (`dwell`): of a visitor who does not open the app
/// there, the ten minutes are known as the phone leaves.
///
/// A leaving is told only of a phone the system has inside the fence, by its own word: it crossed it,
/// or it was inside as iOS was asked. Where nothing but the app's own looks while it is in front
/// (VenueLook) says so - nobody watches the fence without the location allowed all the time, and
/// somebody may walk past with the app open - there is no leaving to wait for, and the stay is over
/// `rejoin_s` after the last look.
final class VenueStay {
    /// What the phone was told, or found; the names are the records' events, the same on Android.
    enum Sign: String {
        case enter = "fence_enter"
        case exit = "fence_exit"
        /// Still inside `min_stay_s` after it came: Android's own word that this is a stay.
        case dwell = "fence_dwell"
        /// The app, in front, found the phone inside the fence.
        case seen = "seen"
    }

    struct Rules {
        var minStayMs: Int64 = 10 * 60_000
        var rejoinMs: Int64 = 30 * 60_000
        var lostMs: Int64 = 12 * 3_600_000

        static func from(_ json: [String: Any]?) -> Rules {
            var rules = Rules()
            guard let json = json else { return rules }
            rules.minStayMs = seconds(json, "min_stay_s", rules.minStayMs, 60, 2 * 3_600)
            rules.rejoinMs = seconds(json, "rejoin_s", rules.rejoinMs, 60, 4 * 3_600)
            rules.lostMs = seconds(json, "stay_lost_s", rules.lostMs, 3_600, 24 * 3_600)
            return rules
        }

        /// Into the venue's `rules`, beside the recording's (VenueVisit.Rules).
        func add(to json: inout [String: Any]) {
            json["min_stay_s"] = minStayMs / 1000
            json["rejoin_s"] = rejoinMs / 1000
            json["stay_lost_s"] = lostMs / 1000
        }

        private static func seconds(_ json: [String: Any], _ key: String, _ fallbackMs: Int64, _ minS: Double, _ maxS: Double) -> Int64 {
            let value = VenueVisit.number(json, key, .nan)
            return value.isNaN ? fallbackMs : Int64(VenueVisit.roundHalfUp(max(minS, min(maxS, value)))) * 1000
        }
    }

    /// A sign that changes nothing is put on record this often and no more: that the phone is still
    /// there. Under the five minutes between the app's looks, each of which is as late as its fix.
    static let noteEveryMs: Int64 = 4 * 60_000

    let id: String
    /// What began it: `geofence`, or `app_open` - the app was opened there and no crossing was told.
    let reason: String
    let began: Int64
    /// The stay is a visit and its file has been begun: what is noted from then on goes there.
    var kept = false
    /// Whose visit the file says it is.
    var account = ""
    /// What was noted before there was a file.
    var notes: [[String: Any]] = []

    private let rules: Rules
    private var insideSince: Int64
    /// The time inside before the last coming in.
    private var insideMs: Int64 = 0
    /// When the phone left; 0 while it is inside.
    private var leftAt: Int64 = 0
    /// The last sign of its being inside.
    private var lastAt: Int64
    private var notedAt: Int64 = 0
    /// The system said the phone stayed, or the app was open there: a visit whatever the minutes between the signs.
    private var certain = false
    /// The system has the phone inside the fence and watches it: a leaving would be told.
    private var held = false

    convenience init(id: String, first: Sign, at t: Int64, rules: Rules) {
        self.init(id: id, reason: first == .seen ? "app_open" : "geofence", began: t, insideSince: t, rules: rules)
    }

    private init(id: String, reason: String, began: Int64, insideSince: Int64, rules: Rules) {
        self.id = id
        self.reason = reason
        self.began = began
        self.rules = rules
        self.insideSince = insideSince
        lastAt = insideSince
    }

    /// Takes a sign told before the stay is over. `watched` is whether the fence is being watched.
    /// Answers whether the sign is worth a record.
    func take(_ sign: Sign, at t: Int64, watched: Bool) -> Bool {
        if sign == .exit {
            held = false
            if leftAt != 0 {
                return false   // told twice: it left when it was first told
            }
            lastAt = max(lastAt, t)
            insideMs += lastAt - insideSince
            leftAt = lastAt
            notedAt = t
            return true
        }
        let nowHeld = watched && (held || sign != .seen)
        // Whether a leaving would be told moves the stay's end by hours, and the backend goes by what it was last told of it.
        var news = sign == .dwell || nowHeld != held || notedAt == 0 || t - notedAt >= VenueStay.noteEveryMs
        held = nowHeld
        if leftAt != 0 {
            leftAt = 0
            insideSince = t
            news = true
        }
        lastAt = max(lastAt, t)
        if !certain && (sign == .dwell || sign == .seen) {
            certain = true
            news = true
        }
        if news {
            notedAt = t
        }
        return news
    }

    /// Whether a sign at `t` cannot be of this stay, because the phone was switched off during it:
    /// started again at `booted`, with no sign since. Told soon after its start that it left, it left
    /// while it was off - the battery empty at the venue, the phone charged at home - and nobody knows
    /// when. Told that it came when it has been on for longer, it was not there as it was started, or
    /// it would have been told so then. Either way the stay was over at its last sign.
    func brokenOff(_ sign: Sign, at t: Int64, booted: Int64) -> Bool {
        if leftAt != 0 || booted <= lastAt {
            return false
        }
        let atItsStart = t - booted < rules.rejoinMs
        return sign == .exit ? atItsStart : sign == .enter && !atItsStart
    }

    /// Whether it is a visit: long enough inside, as far as the signs say, or certain without.
    var isVisit: Bool {
        certain || insideMs + (leftAt == 0 ? lastAt - insideSince : 0) >= rules.minStayMs
    }

    /// When the stay is over if the phone gives no further sign.
    var overAt: Int64 {
        leftAt != 0 ? leftAt + rules.rejoinMs : lastAt + (held ? rules.lostMs : rules.rejoinMs)
    }

    /// Whether the stay is over at `now`: its time has come - or its last sign is later than now, by
    /// more than a visitor may be away. The phone's clock was ahead as that was told and has been set
    /// right since; the stay would wait for that hour, and take every visit until then for its own.
    func isOver(_ now: Int64) -> Bool {
        now >= overAt || lastAt - now > rules.rejoinMs
    }

    /// When it ended, once it is over: the leaving, or the last sign of being inside.
    var endAt: Int64 {
        leftAt != 0 ? leftAt : lastAt
    }

    /// How a stay that is over by time ended: `departed`; `lost`, where a leaving would have been
    /// told; `last_seen`, where it would not.
    var endWhy: String {
        leftAt != 0 ? "departed" : held ? "lost" : "last_seen"
    }

    var endBy: String {
        leftAt != 0 ? "fence" : held ? "silence" : "app"
    }

    func toJson() -> [String: Any] {
        var json: [String: Any] = [
            "id": id, "reason": reason, "began": began, "account": account, "kept": kept,
            "inside_since": insideSince, "inside_ms": insideMs, "left_at": leftAt, "last_at": lastAt, "noted_at": notedAt,
            "certain": certain, "held": held,
            // For whoever reads the state without the venue's rules: the sending, the page's standing.
            "over_at": overAt,
        ]
        if !notes.isEmpty {
            json["notes"] = notes
        }
        return json
    }

    static func from(_ json: [String: Any]?, rules: Rules) -> VenueStay? {
        guard let json = json else { return nil }
        let id = VenueVisit.string(json, "id")
        guard VenueSessionFile.validId(id) else { return nil }
        let stay = VenueStay(id: id, reason: VenueVisit.string(json, "reason"), began: VenueVisit.int64(json, "began"),
                             insideSince: VenueVisit.int64(json, "inside_since"), rules: rules)
        stay.account = VenueVisit.string(json, "account")
        stay.kept = VenueVisit.bool(json, "kept")
        stay.notes = (json["notes"] as? [[String: Any]]) ?? []
        stay.insideMs = VenueVisit.int64(json, "inside_ms")
        stay.leftAt = VenueVisit.int64(json, "left_at")
        stay.lastAt = VenueVisit.int64(json, "last_at")
        stay.notedAt = VenueVisit.int64(json, "noted_at")
        stay.certain = VenueVisit.bool(json, "certain")
        stay.held = VenueVisit.bool(json, "held")
        return stay
    }
}
