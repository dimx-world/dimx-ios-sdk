import Foundation

/// The stays at the venues the visitor tracks (VenueStay), kept between the moments the phone is told
/// something: each one's state in the tracking's `state.json` under `stays`, by dimension, and - from
/// when it is a visit - its file among the sessions' (VenueSessionFile), which the backend is sent
/// (VenueUpload). Until then nothing of it is in a file and nothing leaves the phone: whoever walks
/// past a venue has not been there. The iOS twin of android-app's VenueStays.
///
/// The file is a session's like any other: a header, which says that the fence told it
/// (`by: "fence"`), the signs as events, and its end. No position is in it, only when the phone came
/// and went (core-ts services/loyalty VisitTypes has the contract).
///
/// A stay ends by time, and nothing wakes the phone for that: whoever comes next - a sign, the app's
/// start, a sending - closes what is over (`settle`), and the backend, told with every piece when that
/// will be, has by then closed its own. Main thread, like everything that writes `state.json`; the
/// caller writes the state back.
struct VenueStays {
    private static let key = "stays"

    let sessionsDirectory: URL
    /// What a header says of the phone: its model and its iOS.
    let device: [String: Any]
    /// When the phone was last started.
    let bootedAt: Int64
    let log: (String) -> Void

    /// Takes a sign of a tracked venue's, at `t`. `watched` is whether its fence is being watched;
    /// `accuracy` the fix's that a look judged by, negative for none. Answers whether the backend has
    /// something to hear.
    func sign(_ desired: [String: Any], _ state: inout [String: Any], _ config: VenueTrackingConfig, _ sign: VenueStay.Sign,
              at t: Int64, watched: Bool, accuracy: Double = -1) -> Bool {
        var closed = settle(desired, &state, now: t)
        var stays = VenueStays.stays(state)
        defer { state[VenueStays.key] = stays }
        let account = VenueStays.account(desired, config.dimension)
        var known = VenueStay.from(stays[config.dimension] as? [String: Any], rules: config.stay)
        if let broken = known, broken.brokenOff(sign, at: t, booted: bootedAt) {
            log("stay \(broken.id): the phone was switched off during it, and \(sign.rawValue) is none of it")
            end(&stays, config.dimension, broken, why: broken.endWhy, by: broken.endBy, now: t)
            closed = true
            known = nil
        }
        if known == nil && sign == .exit {
            return closed   // of a stay that was never noticed, or is over: there is nothing to say of it
        }
        let stay = known ?? VenueStay(id: VenueSessionFile.newId(dimension: config.dimension, now: t), first: sign, at: t, rules: config.stay)
        var written = false
        if stay.take(sign, at: t, watched: watched) {
            var note = VenueVisit.Records.event(t, sign.rawValue)
            if accuracy >= 0 {
                note["acc"] = Int(accuracy.rounded())
            }
            if stay.kept {
                written = append(stay.id, [note])
            } else {
                stay.notes.append(note)
            }
        }
        // Whose visit it is has to be known: the file of nobody's would be sent nowhere.
        if !stay.kept && stay.isVisit && !account.isEmpty {
            stay.account = account
            if append(stay.id, [header(stay, config, desired)] + stay.notes) {
                stay.kept = true
                stay.notes = []
                written = true
                log("stay \(stay.id) at \(config.name) is a visit (\(sign.rawValue))")
            }
        }
        stays[config.dimension] = stay.toJson()
        return written || closed
    }

    /// Ends what is over: the stays whose time has come, and those whose venue is tracked no more or
    /// whose visits are another account's now. Answers whether anything was ended - the state is to be
    /// written then, and a file may be waiting to be sent.
    @discardableResult
    func settle(_ desired: [String: Any], _ state: inout [String: Any], now: Int64) -> Bool {
        var stays = VenueStays.stays(state)
        var ended = false
        for dimension in stays.keys.sorted() {
            let config = VenueTrackingStore.config(desired, dimension)
            guard let stay = VenueStay.from(stays[dimension] as? [String: Any], rules: config?.stay ?? VenueStay.Rules()) else {
                stays.removeValue(forKey: dimension)
                ended = true
                continue
            }
            if !VenueTrackingStore.tracked(desired, state, dimension) {
                end(&stays, dimension, stay, why: config == nil ? "config_removed" : "disabled", by: "visitor", now: now)
            } else if stay.kept && stay.account != VenueStays.account(desired, dimension) {
                end(&stays, dimension, stay, why: "disabled", by: "account", now: now)
            } else if stay.isOver(now) {
                end(&stays, dimension, stay, why: stay.endWhy, by: stay.endBy, now: now)
            } else {
                continue
            }
            ended = true
        }
        if ended {
            state[VenueStays.key] = stays
        }
        return ended
    }

    private func end(_ stays: inout [String: Any], _ dimension: String, _ stay: VenueStay, why: String, by: String, now: Int64) {
        stays.removeValue(forKey: dimension)
        guard stay.kept else { return }   // passing by, or nobody's: nothing was kept of it, and nothing is
        _ = append(stay.id, [["k": "end", "t": stay.endAt, "why": why, "by": by, "closed_at": now]])
        log("stay \(stay.id) is over: \(why) by \(by), \((stay.endAt - stay.began) / 60_000) min from its first sign")
    }

    /// A visit going on, as its sending has it: how far its file goes, and when it is over if the phone gives no further sign.
    struct Open {
        let bytes: Int64
        let overAt: Int64
    }

    /// The visits going on, by their files' ids. Taken on the thread that writes the state and the
    /// files, so that the two agree; a sending goes by what it was handed, and a sign that comes while
    /// it is under way is the next one's, with a time of its own.
    static func open(_ state: [String: Any], _ sessionsDirectory: URL) -> [String: Open] {
        var open: [String: Open] = [:]
        for case let stay as [String: Any] in stays(state).values where VenueVisit.bool(stay, "kept") {
            let id = VenueVisit.string(stay, "id")
            open[id] = Open(bytes: VenueSessionFile.length(VenueSessionFile.file(sessionsDirectory, id)), overAt: VenueVisit.int64(stay, "over_at"))
        }
        return open
    }

    /// Whether the system has the phone inside the venue's fence, so that a leaving would be told (VenueStay).
    static func held(_ state: [String: Any], _ dimension: String) -> Bool {
        VenueVisit.bool((stays(state)[dimension] as? [String: Any]) ?? [:], "held")
    }

    /// The venues a stay is at, or was some minutes ago.
    static func dimensions(_ state: [String: Any]) -> [String] {
        Array(stays(state).keys)
    }

    /// A venue's stay for the standing (VenueTracker.statusJson), without what it has yet to write; nil for none.
    static func status(_ state: [String: Any], _ dimension: String) -> [String: Any]? {
        var stay = stays(state)[dimension] as? [String: Any]
        stay?.removeValue(forKey: "notes")
        return stay
    }

    private static func stays(_ state: [String: Any]) -> [String: Any] {
        (state[key] as? [String: Any]) ?? [:]
    }

    private static func account(_ desired: [String: Any], _ dimension: String) -> String {
        VenueVisit.string(VenueTrackingStore.venue(desired, dimension) ?? [:], "account")
    }

    private func append(_ id: String, _ records: [[String: Any]]) -> Bool {
        do {
            let writer = try VenueSessionFile.Writer(dir: sessionsDirectory, id: id)
            for record in records {
                writer.write(record)
            }
            try writer.close()
            return true
        } catch {
            log("stay \(id) could not be written: \(error)")
            return false
        }
    }

    private func header(_ stay: VenueStay, _ config: VenueTrackingConfig, _ desired: [String: Any]) -> [String: Any] {
        var header: [String: Any] = [
            "k": "session",
            "v": VenueVisit.Records.version,
            "id": stay.id,
            "t": stay.began,
            "venue": config.dimension,
            "name": config.name,
            "platform": "ios",
            "by": "fence",
            "reason": stay.reason,
            "account": stay.account,
            "app_instance": VenueVisit.string(desired, "app_instance"),
            "device": device,
            "tz_offset_min": TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: Double(stay.began) / 1000)) / 60,
            "config": config.fenceJson(),
        ]
        if let app = desired["app"] as? [String: Any] {
            header["app"] = app
        }
        return header
    }
}
