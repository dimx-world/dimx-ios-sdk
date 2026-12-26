//
//  RouteGuidance.swift
//  DimxCore
//

import ActivityKit
import CoreLocation
import DimxNative
import DimxRouteActivity
import Foundation
import UIKit
import WidgetKit

/// A route the visitor follows on a venue's map, kept going while the app is off screen - the
/// phone locked, or another app in front.
///
/// The page is the one place that works a route out (web-site's lib/map/venue/guide.ts). It tells
/// the shell what to show (WebInterface.js's `routeGuidance`): the route's lines, ready and in the
/// visitor's language. While it does, the shell keeps what the page needs coming - the fixes and
/// the beacon ranging go on off screen (LocationManager.setRouteGuided), and the engine takes
/// them there and hands the page its positions (IOSEngine's background work) - and shows the
/// route as a Live Activity on the Lock Screen: where to, how far, the next step, a button that
/// ends it (DimxRouteActivity, drawn by the host's widget extension).
///
/// A telling is a *session* of the page's, from its first `following` to `arrived` or `ended`.
/// The first is taken only while the page is on screen - iOS keeps location updates running
/// behind other apps, and starts a Live Activity, only for an app that began them in front -
/// and only where the phone lets the app show Live Activities: where it does not, nothing runs
/// off screen, and the route is what the map shows. One that comes with the app on its way to
/// the front waits for it to be there. The visitor's grant is the one for while the app is in
/// use; the location all the time is never asked for a route.
///
/// What ends one, beside the page's own word: the visitor's button, and their taking the
/// activity off the Lock Screen; the page's document replaced; the app closed; Live Activities
/// turned off, or iOS ending the activity itself; and, while the page is off screen and from
/// the moment it went, a page that says nothing for `silentSeconds`, asked every
/// `checkSeconds`, and no position handed to the page for `noPositionSeconds` - with the map
/// itself in front of the visitor nothing is over for want of news. The arrival stays up for
/// `arrivedSeconds` and goes by itself. The page hears each end the shell makes
/// (`DimxInterface.onRouteGuidance`), and which was the visitor's. Should the app die with a
/// route up, what the Lock Screen keeps of it loses its directions when the content's stale
/// date passes, and goes at the app's next start.
///
/// The phone makes its sound for a floor come to and for the arrival, as the page says (`alert`),
/// and not while the app is in front. Off unless the host app turns it on and declares what it
/// takes (AppConfig.setRouteGuidanceEnabled). The same rules as Android's shell (android-app's
/// RouteGuidance.java).
///
/// Everything here runs on the main queue.
public final class RouteGuidance {
    static let shared = RouteGuidance()
    private static let logPrefix = "[Route] "

    /// How often the page is asked after the route it tells.
    static let checkSeconds: TimeInterval = 15
    /// A page that has said nothing for this long is gone, or stopped: four askings unanswered.
    static let silentSeconds: TimeInterval = 60
    /// With no position handed to the page for this long there is nothing to go by.
    static let noPositionSeconds: TimeInterval = 60
    /// How long "You have arrived" stays on the Lock Screen.
    static let arrivedSeconds: TimeInterval = 120
    // What the Lock Screen shows is the page's word for this long after it: past it the activity
    // is stale and shows no directions. A little longer than the page may stay silent, so that a
    // route that is told never looks abandoned.
    private static let staleSeconds: TimeInterval = silentSeconds + 30
    // Sessions this shell ended itself, the latest of them: a late word of one starts nothing.
    private static let endedKept = 8

    // The session shown, nil when none, and its lines as last shown.
    private var session: String?
    private var lines: RouteGuidanceAttributes.ContentState?
    // The session whose activity is on the Lock Screen - the one followed, or one arrived at
    // whose last lines are still up - for the tap on it.
    private var shownSession: String?
    private var activity: Activity<RouteGuidanceAttributes>?
    // The activity's updates, one after another: each waits for the one before it.
    private var shown: Task<Void, Never>?
    private var watching: Task<Void, Never>?
    // When the page last said anything of the session, and when it was last handed a position.
    private var heardAt = Date()
    private var positionAt = Date()
    // Since the last asking: the positions handed to the page, for the log's line of it.
    private var positions = 0
    private var checkTimer: Timer?
    private var ended: [String] = []
    private var started = false
    // A session's first word that came with the app neither in front nor behind - on its way to
    // the front, or under one of iOS's own screens: begun once the app is in front, refused
    // should it go behind instead.
    private var waiting: (session: String, message: [String: Any])?
    // From iOS's word that the app is coming to the front until its word that it is there, or
    // behind again. The page hears it is shown at the first of them (WebViewCtrl), and what it
    // tells then - a route held is told again at that look - can be here before iOS's own
    // count of the app has left the background.
    private var arriving = false
    // Ends of a session whose last word to the activity is still on its way to iOS, and the
    // background task that keeps the app running until it is there (release).
    private var releasing = 0
    private var endHold = UIBackgroundTaskIdentifier.invalid
    private static var declared: Bool?

    private init() {
    }

    // MARK: - Whether the app does it

    /// Whether this app keeps a route going off screen: the host turned it on, and its Info.plist
    /// declares the `location` background mode and Live Activities. The page reads it as
    /// `route_guidance` (AppConfig.pageConfigJson) and tells no route where it is not.
    static func available(_ config: AppConfig) -> Bool {
        guard config.routeGuidanceEnabled() else { return false }
        if declared == nil {
            let activities = Bundle.main.object(forInfoDictionaryKey: "NSSupportsLiveActivities") as? Bool ?? false
            declared = LocationManager.hasBackgroundMode() && activities
            if declared == false {
                Logger.warn(logPrefix + "on in the app's AppConfig and not done: its Info.plist does not declare the location background mode (UIBackgroundModes) and Live Activities (NSSupportsLiveActivities)")
            }
        }
        return declared ?? false
    }

    /// As the SDK starts, in an app that does it: the button's way in, the app's closing, and
    /// whatever a process before this one left on the Lock Screen - no page tells that any more.
    func start() {
        if started {
            return
        }
        started = true
        RouteGuidanceLink.ended = { [weak self] session in
            self?.visitorEnded(session, reason: "closed")
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.appWillTerminate()
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.arriving = true
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.appCameToFront()
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.appWentBehind()
        }
        Task { await RouteGuidanceLink.clear() }
    }

    // MARK: - The page's word

    /// A route as the page tells it (WebViewCtrl's ROUTE_GUIDANCE).
    func said(_ json: String) {
        guard let message = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            Logger.warn(RouteGuidance.logPrefix + "the page's word could not be read")
            return
        }
        let session = message["session"] as? String ?? ""
        let state = message["state"] as? String ?? ""
        if session.isEmpty {
            Logger.warn(RouteGuidance.logPrefix + "the page's word names no session")
            return
        }
        guard Context.isInitialized, RouteGuidance.available(Context.inst().appConfig()) else {
            return
        }

        if session != self.session {
            if state != "following" {
                if waiting?.session == session {
                    waiting = nil   // over before it was begun
                }
                return   // the end of a route this shell shows no more, or never showed
            }
            if ended.contains(session) {
                // The page did not hear that this one is over: said again.
                tell(session, "ended", "ended")
                return
            }
            begin(session, message)
            return
        }

        heardAt = Date()
        switch state {
        case "following":
            show(RouteGuidance.linesOf(message, arrived: false), alert: alertOf(message))
        case "arrived":
            arrive(RouteGuidance.linesOf(message, arrived: true), alert: alertOf(message))
        case "ended":
            Logger.info(RouteGuidance.logPrefix + "ended by the page (\(message["reason"] as? String ?? ""))")
            finish(session)
        default:
            Logger.warn(RouteGuidance.logPrefix + "the page's word has a state this build does not know: [\(state)]")
        }
    }

    private static func linesOf(_ message: [String: Any], arrived: Bool) -> RouteGuidanceAttributes.ContentState {
        RouteGuidanceAttributes.ContentState(title: message["title"] as? String ?? "",
                                             summary: message["summary"] as? String ?? "",
                                             distance: message["distance"] as? String ?? "",
                                             step: message["step"] as? String ?? "",
                                             close: message["close"] as? String ?? "",
                                             arrived: arrived)
    }

    /// A sound is made for what the page says is worth one, and not while the app is in front of
    /// the visitor - the page, Live View over it, or the app on its way there or back.
    private func alertOf(_ message: [String: Any]) -> Bool {
        !(message["alert"] as? String ?? "").isEmpty && appBehind()
    }

    /// Whether the app is behind the Lock Screen or another app, and not on its way out of there.
    private func appBehind() -> Bool {
        UIApplication.shared.applicationState == .background && !arriving
    }

    /// Whether the page is what the visitor has in front of them: the app not behind, and the
    /// page's screen the one that is up.
    private func pageOnScreen() -> Bool {
        !appBehind() && pageUp()
    }

    private func pageUp() -> Bool {
        Context.inst().webViewCtrl()?.viewIfLoaded?.window != nil
    }

    /// The first word of a session: shown from here on, where the phone and the moment allow.
    private func begin(_ session: String, _ message: [String: Any]) {
        var refused: String?
        let location = Context.inst().locationManager().authorizationStatus()
        if !pageOnScreen() {
            refused = "background"
        } else if !ActivityAuthorizationInfo().areActivitiesEnabled {
            refused = "not_allowed"
        } else if location != .authorizedWhenInUse && location != .authorizedAlways {
            refused = "no_location"
        }
        if let refused = refused {
            waiting = nil
            refuse(session, refused)
            return
        }
        if UIApplication.shared.applicationState != .active {
            // Not in front yet and not behind: the app is on its way to the front - the page
            // hears it is shown a moment before iOS counts the app as there, and tells a route it
            // held again at that word - or under one of iOS's own screens. iOS starts a Live
            // Activity for an app in front, so the word waits for that (appCameToFront), the
            // latest of it; refused here, the page would hold the route with nothing to tell it
            // again while it stays on screen.
            waiting = (session, message)
            return
        }
        waiting = nil

        if let replaced = self.session {
            // Another route of the page's - another map of it - takes this one's place.
            finish(replaced)
            tell(replaced, "ended", "replaced")
        }
        dropActivity()

        let first = RouteGuidance.linesOf(message, arrived: false)
        do {
            activity = try Activity<RouteGuidanceAttributes>.request(attributes: RouteGuidanceAttributes(session: session),
                                                                     content: content(first), pushType: nil)
        } catch {
            Logger.warn(RouteGuidance.logPrefix + "the Live Activity could not be started: \(error)")
            remember(session)
            tell(session, "ended", "refused")
            return
        }
        self.session = session
        shownSession = session
        lines = first
        heardAt = Date()
        positionAt = heardAt
        positions = 0
        watch(session)
        Logger.info(RouteGuidance.logPrefix + "shown off screen from here on: [\(first.title)]")
        Context.inst().locationManager().setRouteGuided(true)
        engineSetBackgroundWork(true)
        checkTimer?.invalidate()
        checkTimer = Timer.scheduledTimer(withTimeInterval: RouteGuidance.checkSeconds, repeats: true) { [weak self] _ in
            self?.check()
        }
    }

    private func refuse(_ session: String, _ reason: String) {
        Logger.info(RouteGuidance.logPrefix + "not shown off screen: \(reason)")
        remember(session)
        tell(session, "ended", reason)
    }

    // MARK: - What the visitor and the screens say

    private func appCameToFront() {
        arriving = false
        if let word = waiting {
            waiting = nil
            begin(word.session, word.message)
        }
    }

    private func appWentBehind() {
        arriving = false
        if let word = waiting {
            waiting = nil
            refuse(word.session, "background")
        }
    }

    /// The page left the screen - the app went behind, or another of its screens came over the
    /// page (WebViewCtrl.notifyWebViewHide): what the phone shows is all the visitor has of the
    /// route from here on. The page is asked after it at once and not at the next turn of the
    /// clock, and the wait for a position starts here - none handed over while the map itself
    /// was in front is not held against the route.
    func pageHidden() {
        if session != nil {
            positionAt = Date()
            check()
        }
    }

    /// The visitor's own end of it on the Lock Screen: the button (closed), or the activity taken off it (dismissed).
    private func visitorEnded(_ session: String, reason: String) {
        guard session == self.session else {
            if session == shownSession {
                dropActivity()   // the arrival's last lines, taken off by hand
            }
            return
        }
        Logger.info(RouteGuidance.logPrefix + "ended by the visitor (\(reason))")
        finish(session)
        tell(session, "ended", reason)
    }

    /// The page that tells the route is no more - another document in its web view.
    func pageGone(_ why: String) {
        waiting = nil
        if let session = session {
            Logger.info(RouteGuidance.logPrefix + "ended: \(why)")
            finish(session)
        }
    }

    /// A position went to the page.
    func onPosition() {
        if session != nil {
            positionAt = Date()
            positions += 1
        }
    }

    /// A tap on the route's Live Activity brought the app up: the host's scene hands the activity
    /// iOS gave it over (`scene(_:continue:)`), and the page shows the route's map when another
    /// of its screens is up. Live View, when it stands, gives way to the page. Answers whether
    /// the activity was a tap on a Live Activity with a route's on the Lock Screen - the host's
    /// own links are not, nor a tap on an activity of its own while no route is shown.
    @discardableResult
    public static func opened(by userActivity: NSUserActivity) -> Bool {
        guard userActivity.activityType == NSUserActivityTypeLiveActivity, shared.shownSession != nil else {
            return false
        }
        shared.open()
        return true
    }

    private func open() {
        guard let session = shownSession, Context.isInitialized else {
            return
        }
        if Context.inst().arViewCtrl()?.isCurrentlyVisible == true {
            Context.inst().showWebScreen("")
        }
        tell(session, "open", nil)
    }

    /// The app is closing - swiped out of the recent ones: nothing of it stays on the Lock Screen.
    /// The end of an activity is asked of the system and answered later, so the closing waits for it.
    private func appWillTerminate() {
        if shownSession == nil {
            return
        }
        Logger.info(RouteGuidance.logPrefix + "ended: the app is closing")
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            await RouteGuidanceLink.clear()
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
    }

    // MARK: - The asking

    private func check() {
        guard let session = session else {
            return
        }
        if !ActivityAuthorizationInfo().areActivitiesEnabled {
            // Live Activities turned off while the route was up: iOS has taken it off the Lock
            // Screen, and nothing goes on behind a screen that shows nothing.
            Logger.info(RouteGuidance.logPrefix + "ended: the phone no longer lets the app show it")
            finish(session)
            tell(session, "ended", "not_allowed")
            return
        }
        let now = Date()
        let noPosition = now.timeIntervalSince(positionAt)
        let silent = now.timeIntervalSince(heardAt)
        // Nothing is over for want of news while the page is in front of the visitor: there they
        // have the map itself, and a page told so would hold the route with nothing to start it
        // again (guide.ts). The limits are the Lock Screen's.
        let offScreen = !pageOnScreen()
        if offScreen && noPosition >= RouteGuidance.noPositionSeconds {
            Logger.info(RouteGuidance.logPrefix + "ended: no position for \(Int(noPosition)) s")
            finish(session)
            tell(session, "ended", "no_position")
            return
        }
        if offScreen && silent >= RouteGuidance.silentSeconds {
            Logger.info(RouteGuidance.logPrefix + "ended: the page has said nothing for \(Int(silent)) s")
            finish(session)
            tell(session, "ended", "silent")
            return
        }
        Logger.debug(RouteGuidance.logPrefix + "asking the page: \(positions) position(s) handed to it since the last asking, its last word \(Int(silent)) s ago\(offScreen ? ", off screen" : "")")
        positions = 0
        tell(session, "check", nil)
    }

    private func tell(_ session: String, _ state: String, _ reason: String?) {
        var word: [String: Any] = ["session": session, "state": state]
        if let reason = reason {
            word["reason"] = reason
        }
        guard Context.isInitialized, let data = try? JSONSerialization.data(withJSONObject: word),
              let json = String(data: data, encoding: .utf8) else {
            return
        }
        Context.inst().webViewCtrl()?.notifyRouteGuidance(json)
    }

    // MARK: - Showing

    private func content(_ lines: RouteGuidanceAttributes.ContentState) -> ActivityContent<RouteGuidanceAttributes.ContentState> {
        ActivityContent(state: lines, staleDate: Date().addingTimeInterval(RouteGuidance.staleSeconds))
    }

    /// The page's lines on the Lock Screen. Every word of the page's is shown, new or not: it
    /// moves the date past which the lines are no longer vouched for.
    private func show(_ lines: RouteGuidanceAttributes.ContentState, alert: Bool) {
        if alert || lines != self.lines {
            Logger.debug(RouteGuidance.logPrefix + "shows [\(lines.step.isEmpty ? lines.summary : lines.step)]\(lines.step.isEmpty ? "" : ", \(lines.distance) in all")\(alert ? ", with its sound" : "")")
        }
        self.lines = lines
        guard let activity = activity else {
            return
        }
        let content = content(lines)
        let sound = alert ? RouteGuidance.alert(lines) : nil
        after { await activity.update(content, alertConfiguration: sound) }
    }

    /// There: the positions stop, and the last lines stay a while for the visitor to see.
    private func arrive(_ lines: RouteGuidanceAttributes.ContentState, alert: Bool) {
        guard let session = session else {
            return
        }
        Logger.info(RouteGuidance.logPrefix + "arrived\(alert ? ", with its sound" : "")")
        self.lines = lines
        stopFollowing(session)
        if let activity = activity {
            let until = Date().addingTimeInterval(RouteGuidance.arrivedSeconds)
            // Stale at the moment they are due to go: should iOS not take them off then, they
            // do not stand there saying so for hours.
            let last = ActivityContent(state: lines, staleDate: until)
            let sound = alert ? RouteGuidance.alert(lines) : nil
            after {
                if let sound = sound {
                    await activity.update(last, alertConfiguration: sound)
                }
                await activity.end(last, dismissalPolicy: .after(until))
            }
        }
        release()
    }

    /// What a watch shows of the moment the phone sounds for; the phone itself shows the activity.
    private static func alert(_ lines: RouteGuidanceAttributes.ContentState) -> AlertConfiguration {
        AlertConfiguration(title: "\(lines.title)", body: "\(lines.step.isEmpty ? lines.summary : lines.step)", sound: .default)
    }

    /// The session is over and nothing of it is shown.
    private func finish(_ session: String) {
        guard session == self.session else {
            return
        }
        stopFollowing(session)
        lines = nil
        dropActivity()
        release()
    }

    /// The session is followed no more: no word of it is taken, and nothing is asked of the page.
    private func stopFollowing(_ session: String) {
        remember(session)
        self.session = nil
        checkTimer?.invalidate()
        checkTimer = nil
    }

    /// Lets go of what kept the app running behind the lock - the fixes, the engine's work -
    /// once the session's last word to the activity is with iOS, which takes each later
    /// (after). An app that stopped its fixes first is put to sleep with that word unsent, and
    /// the route's last line is left on the Lock Screen; a background task covers the wait too.
    private func release() {
        releasing += 1
        if endHold == .invalid {
            endHold = UIApplication.shared.beginBackgroundTask(withName: "dimx.route_guidance.end") {
                // Out of time, on the main thread: iOS wants the task back, sent or not.
                RouteGuidance.shared.letGo()
            }
        }
        after {
            await MainActor.run { RouteGuidance.shared.released() }
        }
    }

    private func released() {
        releasing -= 1
        if releasing == 0 {
            letGo()
        }
    }

    private func letGo() {
        if session == nil {   // no other route began meanwhile
            if Context.isInitialized {
                Context.inst().locationManager().setRouteGuided(false)
            }
            engineSetBackgroundWork(false)
        }
        if endHold != .invalid {
            UIApplication.shared.endBackgroundTask(endHold)
            endHold = .invalid
        }
    }

    /// Takes the activity off the Lock Screen, at once.
    private func dropActivity() {
        watching?.cancel()
        watching = nil
        shownSession = nil
        guard let activity = activity else {
            return
        }
        self.activity = nil
        after { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    /// One thing done to the activity after the one before it: iOS answers each later, and an
    /// update that overtook the end before it would show a route that is over.
    private func after(_ work: @escaping () async -> Void) {
        let before = shown
        shown = Task {
            await before?.value
            await work()
        }
    }

    /// The visitor taking the activity off the Lock Screen ends the route, as the button does;
    /// so does iOS ending it while it is followed, which this shell never does - Live Activities
    /// turned off for the app, or one that has stood its eight hours.
    private func watch(_ session: String) {
        guard let activity = activity else {
            return
        }
        watching?.cancel()
        watching = Task { @MainActor [weak self] in
            for await state in activity.activityStateUpdates {
                if Task.isCancelled {
                    return
                }
                if state == .dismissed {
                    self?.dismissed(session)
                    return
                }
                if state == .ended {
                    self?.endedByPhone(session)
                }
            }
        }
    }

    /// The activity ended. This shell's own end of one comes after the session is followed no
    /// more - the arrival's - and says nothing here.
    private func endedByPhone(_ session: String) {
        guard session == self.session else {
            return
        }
        let allowed = ActivityAuthorizationInfo().areActivitiesEnabled
        Logger.info(RouteGuidance.logPrefix + "ended: iOS ended the Live Activity\(allowed ? "" : ", which the phone no longer lets the app show")")
        finish(session)
        tell(session, "ended", allowed ? "ended" : "not_allowed")
    }

    private func dismissed(_ session: String) {
        if session == shownSession {
            activity = nil   // gone already
            visitorEnded(session, reason: "dismissed")
        }
    }

    private func remember(_ session: String) {
        ended.removeAll { $0 == session }
        ended.append(session)
        if ended.count > RouteGuidance.endedKept {
            ended.removeFirst(ended.count - RouteGuidance.endedKept)
        }
    }
}
