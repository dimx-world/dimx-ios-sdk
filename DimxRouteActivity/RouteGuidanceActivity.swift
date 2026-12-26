//
//  RouteGuidanceActivity.swift
//  DimxRouteActivity
//
//  What an app and its widget extension share of a route followed from the Lock Screen: the
//  Live Activity's data, its look, and the button that ends the route. A product of its own,
//  so that the extension - which iOS runs in a small process of its own to draw the activity -
//  links this and not the engine.
//
//  The app's side is DimxCore's RouteGuidance: it starts the activity when the page begins to
//  tell a route, hands it the page's lines as they change and ends it. The extension's side is
//  three lines of the host's, which list RouteGuidanceWidget in its widget bundle (README,
//  "Routes on the Lock Screen").
//

import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// A route as its Live Activity shows it. Every word is the page's, in the visitor's language
/// (web-site's lib/map/venue/guide.ts): nothing here is worded by the phone.
public struct RouteGuidanceAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        /// Where the route goes: "Route to Books".
        public var title: String
        /// How far and how long - "250 m · about 4 min" - and "You have arrived" once there.
        public var summary: String
        /// How far alone: "250 m".
        public var distance: String
        /// What comes next on this floor: "40 m, then the escalator to L2". Empty on the way's last floor.
        public var step: String
        /// The words of the button that ends the route; empty for none.
        public var close: String
        /// There: the last lines, left up a while with no button.
        public var arrived: Bool

        public init(title: String, summary: String, distance: String, step: String, close: String, arrived: Bool) {
            self.title = title
            self.summary = summary
            self.distance = distance
            self.step = step
            self.close = close
            self.arrived = arrived
        }

        /// The line under the title: the next step where there is one, else how far it is.
        var line: String { step.isEmpty ? summary : step }
        /// The whole way's length, where the line under the title does not say it already.
        var length: String { step.isEmpty || arrived ? "" : distance }
    }

    /// The page's telling this activity is of (RouteGuidanceMessage.session).
    public var session: String

    public init(session: String) {
        self.session = session
    }
}

/// The app's end of the button on the activity. The button's intent runs in the app's own
/// process, where DimxCore's RouteGuidance has put its handler here; in a process iOS started
/// for the button alone there is none - no page tells a route there - and what is still on the
/// Lock Screen is taken off it.
public enum RouteGuidanceLink {
    /// The visitor ended the route of this session on the Lock Screen. Set once, as the app
    /// starts, and called on the main queue.
    public static var ended: ((String) -> Void)?

    static func end(_ session: String) async {
        let taken = await MainActor.run { () -> Bool in
            guard let ended = ended else { return false }
            ended(session)
            return true
        }
        if !taken {
            await clear()
        }
    }

    /// Takes every route's activity off the Lock Screen at once: none is told by anyone any more.
    public static func clear() async {
        for activity in Activity<RouteGuidanceAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}

/// The button that ends the route, on the Lock Screen and in the Dynamic Island: iOS 17's, the
/// first that takes a button in a Live Activity.
@available(iOS 17.0, *)
public struct EndRouteIntent: LiveActivityIntent {
    public static var title: LocalizedStringResource = "End the route"
    public static var isDiscoverable: Bool = false

    @Parameter(title: "Session")
    public var session: String

    public init() {
        self.session = ""
    }

    public init(session: String) {
        self.session = session
    }

    public func perform() async throws -> some IntentResult {
        await RouteGuidanceLink.end(session)
        return .result()
    }
}

/// Names this module's intent to the build of whoever links it: the host's app and its widget
/// extension each list it among their own (`AppIntentsPackage.includedPackages`).
@available(iOS 17.0, *)
public struct RouteGuidancePackage: AppIntentsPackage {
}

/// The route's Live Activity. A host's widget extension lists it in its bundle and adds nothing.
public struct RouteGuidanceWidget: Widget {
    public init() {}

    public var body: some WidgetConfiguration {
        ActivityConfiguration(for: RouteGuidanceAttributes.self) { context in
            RouteGuidanceBanner(session: context.attributes.session, state: context.state, stale: context.isStale)
                .padding(16)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    RouteGuidanceMark(arrived: context.state.arrived)
                        .font(.title2)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.title)
                        .font(.headline)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !context.isStale {
                        Text(context.state.length)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if !context.isStale {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(context.state.line)
                                .font(.subheadline)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            RouteGuidanceEndButton(session: context.attributes.session, state: context.state)
                        }
                    }
                }
            } compactLeading: {
                RouteGuidanceMark(arrived: context.state.arrived)
            } compactTrailing: {
                if !context.isStale && !context.state.arrived {
                    Text(context.state.distance)
                        .font(.caption)
                }
            } minimal: {
                RouteGuidanceMark(arrived: context.state.arrived)
            }
        }
    }
}

/// The route on the Lock Screen: where to, the next step, how far - and, once the page has said
/// nothing for longer than it may (the content's stale date), where to alone: directions nobody
/// vouches for any more are not left standing there.
///
/// The Lock Screen gives a Live Activity 160 points of height and cuts off what is over them,
/// which here would be the button. At the phone's usual text sizes two lines of the title and
/// two of the step stand over it within that; at the larger ones the title keeps to one line -
/// the step is what the visitor walks by - and the sizes past xxLarge are drawn at xxLarge.
struct RouteGuidanceBanner: View {
    let session: String
    let state: RouteGuidanceAttributes.ContentState
    let stale: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                RouteGuidanceMark(arrived: state.arrived)
                    .font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    // The whole way's length stands beside the title alone: the step under them
                    // has the banner's width to itself.
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(state.title)
                            .font(.headline)
                            .lineLimit(typeSize > .large ? 1 : 2)
                        Spacer(minLength: 0)
                        if !stale && !state.length.isEmpty {
                            Text(state.length)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    if !stale {
                        Text(state.line)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
            if !stale {
                RouteGuidanceEndButton(session: session, state: state)
            }
        }
        .opacity(stale ? 0.6 : 1)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

struct RouteGuidanceMark: View {
    let arrived: Bool

    var body: some View {
        Image(systemName: arrived ? "mappin.circle.fill" : "figure.walk")
    }
}

/// The button that ends the route, where iOS has one for a Live Activity and the page worded it.
struct RouteGuidanceEndButton: View {
    let session: String
    let state: RouteGuidanceAttributes.ContentState

    var body: some View {
        if #available(iOS 17.0, *), !state.arrived, !state.close.isEmpty {
            Button(intent: EndRouteIntent(session: session)) {
                Text(state.close)
                    .font(.subheadline)
                    .lineLimit(1)
            }
            .buttonStyle(.bordered)
        }
    }
}
