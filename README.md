# DimxWorld

The DimX iOS SDK: a Swift package wrapping the DimX engine.

Everything native is a prebuilt xcframework downloaded from the DimX release
server, so a plain checkout builds without any extra setup:

```
https://dl.dimx.world/sdk/ios/<lib>/<version>/<Framework>.xcframework.zip
```

* `dxcore` - the DimX engine (`dimx-core`, `dimx-core-headers`, `dimx-net`,
  `dimx-vision`, `dxaudio`, `dxvideo`), published from the `ios-dev` workspace
  with `ios-app/publish_core_frameworks.sh`.
* the third party libraries (ffmpeg, openal, quickjs, yoga, zstd, ZXing, ozz,
  jsoncpp), built and published from the `external-libs-dev` workspace with
  `scripts/publish_frameworks.sh`.

Both publishing scripts print the `.binaryTarget` lines - including the checksum
of the archive they uploaded - that belong in `Package.swift`. The third party
lines are pasted in by hand; for `dxcore`, `publish_core_frameworks.sh` updates
`coreVersion` and the six checksums in place (the urls interpolate `coreVersion`).

## Using the SDK in an app

Add the package to the app (`https://github.com/dimx-world/dimx-ios-sdk.git`,
an exact version) and link the `DimxCore` product. Then, in the app target:

1. **iOS 16.4 or newer** as the deployment target - the SDK's floor.
2. **Purpose strings in Info.plist** for the camera
   (`NSCameraUsageDescription`), location when in use
   (`NSLocationWhenInUseUsageDescription`), the photo library
   (`NSPhotoLibraryUsageDescription`) and Bluetooth
   (`NSBluetoothAlwaysUsageDescription`). App Store Connect refuses a binary
   linking the SDK without them (ITMS-90683), by email.
3. **A real device** - the engine ships device-only binaries.
4. **`WKAppBoundDomains` in Info.plist, optionally**, for a web screen that opens
   with no network: an array of these domains - `dimx.world`, `dimx-world.firebaseapp.com`, `dimx-world.web.app`, `microsoftonline.com`, `live.com`, `microsoft.com`, `google.com`, `apple.com`, `youtube.com` (the
   platform's, the hosts the web screen keeps a link in, and where the page's
   Microsoft sign-in goes; WebKit takes ten at most). With the key present WebKit
   exposes service workers to the page, which keeps a copy of itself and starts
   from it offline; the SDK limits its web view to those domains while the page's
   host is one of them, and opens a link to any other host in the browser. The
   cost is Apple's rule for the key: script injection and message handlers -
   the SDK's bridge included - work on no page outside the list, in any web view
   of the app, so a development build pointed at a desk's address must not carry
   the key (the DimensionX app drops it from such a build in a script phase).
   A Microsoft work account whose sign-in goes through its company's own
   identity provider cannot finish inside the popup. Without the key the web
   screen works as before and starts offline from the web view's own cache when
   it still has the page.

Initialise once the window exists: `Context.initialize(window, AppConfig())`,
then `Context.inst().showARScreen(url, "", "", onDenied:)` and
`showWebScreen(url)`. The sample app in
[dimx-sdk-samples](https://github.com/dimx-world/dimx-sdk-samples) is the
smallest working project.

## Working on the engine

Inside the `ios-dev` workspace the package can be pointed at the engine built
there instead of the published archives. Both scripts are run by hand:

```
ios-dev/scripts/build_core.sh          # -> install/nativecore/frameworks
ios-dev/scripts/sync_libs_to_sdk.sh    # -> Libs/*.xcframework (git-ignored)
```

The frameworks have to be copied into `Libs/` rather than referenced in place,
because SwiftPM rejects a binaryTarget `path:` outside the package root.

`Package.swift` carries both sets of `dxcore` targets, one of them commented out
- move the `/*` and `//*` to switch:

```swift
//*                                      <- active block
        .binaryTarget(name: "dimx-core", path: "Libs/dimx-core.xcframework"),
        ...
//*/
/*                                       <- commented out block
        .binaryTarget(name: "dimx-core", url: "...\(coreVersion)/dimx-core.xcframework.zip", checksum: "..."),
        ...
*/
```

The package is committed with the published archives active. Editing
`Package.swift` makes SwiftPM re-resolve on its own; if Xcode still shows the
previous frameworks, use *File > Packages > Reset Package Caches*.

## Troubleshooting

Error: `the path does not point to a valid library: .../libdimx-core.a` - delete
the `CONFIGURATION_BUILD_DIR` parameter in the build settings. It should be used
from the project, not from a specific target.

## When a build must update

Every connection the SDK opens begins by telling the platform what this
build is - app, version, build number and the protocol it speaks - and the
platform answers with its verdict on the build, if it has one. Nothing is
sent about the holder, and this happens whether or not telemetry is on.
Nothing waits for it either; the verdict arrives at the one handler the app sets:

```swift
Context.inst().clientUpdateHandler = { update in
    if update.isRequired { /* stop and say so */ }
    else if update.shouldPrompt() { /* a nudge, at your own pace */ update.markPrompted() }
}
```

`required` is a rare case: the platform has moved past this build. The SDK
refuses every request from then on (`E1003`), and `showARScreen` opens
nothing - it runs `onUpdateRequired:` when the app passed one, and shows its
own alert with the store link when it did not:

```swift
Context.inst().showARScreen(url, settings, account, onUpdateRequired: { update in
    // update.displayMessage, update.url - the store page, when the platform named one
})
```

`Context.updateStatus` says where the build stands at any time - `.unknown`
until the platform has answered on this run (offline, or not yet connected),
`.none`, `.advisory(update)`, `.required(update)` - and `Context.clientUpdate`
is the verdict itself, or nil. `DimxError.updateRequired(ClientUpdate)` is
the same verdict as an error, for code that would rather catch than listen.

## Telemetry

The engine can report to the DimensionX platform: a marker when a session
ends in a crash, its errors, session and frame-rate records - and, when the
platform's operators switch one install to verbose for a while, its full log
stream, ending on its own. It is off unless the app turns it on:

```swift
let appConfig = AppConfig()
appConfig.setTelemetryEnabled(true)            // reports as "ios-sdk"
Context.initialize(window, appConfig)
```

What is sent is tied to an install id the SDK mints (never a device
identifier) and the signed-in DimensionX account; the package's
`PrivacyInfo.xcprivacy` declares it. Nothing is sent while it is off.

## Push notifications

What DimensionX has to tell a user - a receipt was checked, a prize is
waiting, a venue has news they agreed to hear - can reach the phone while the
app is closed. It is off unless the app turns it on:

```swift
let appConfig = AppConfig()
appConfig.setPushNotificationsEnabled(true)
Context.initialize(window, appConfig)
```

It takes four things more:

1. **A push key of your Apple team on our side.** Apple takes messages for an
   app only from a key of the team that publishes it. If that is not the
   DimensionX team, talk to us first.
2. **The Push Notifications capability** on the app's target (*Signing &
   Capabilities*).
3. **Apple's two answers passed on from the app delegate**, which is the only
   place iOS gives them:

   ```swift
   func application(_ application: UIApplication,
                    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
       PushNotifications.didRegister(deviceToken: deviceToken)
   }

   func application(_ application: UIApplication,
                    didFailToRegisterForRemoteNotificationsWithError error: Error) {
       PushNotifications.didFailToRegister(error)
   }
   ```

4. **The tap that started the app opened by its scene**, once the SDK is
   initialised:

   ```swift
   if let response = connectionOptions.notificationResponse,
      let url = NotificationTaps.appUrl(of: response) {
       Context.inst().showWebScreen(url)
   }
   ```

An app's notifications are off until the user allows them. The DimensionX page
puts the system's question at the first start, after the one about the
location. iOS puts it once. A signed-in user who refused is reminded by a small
card on the page, a week later and then every 30 days, which leads to the app's
notification settings. A user who is signed out gets no messages, and nothing is shown
while the app is in front. A tap while the app runs opens the message's page by
itself.

Every message is in the user's wallet too, under Messages, and one they have
read there, or on another phone, is taken off this one. In an app made for one
dimension (`appConfig.addDimension`) the number on the app's icon is of those
they have not read: the SDK sets it, so leave the number alone in such an app.

The tap is opened by the SDK's notification center delegate, which it sets when
the app has none. An app with a `UNUserNotificationCenterDelegate` of its own
keeps it, and opens our messages from it: a response that has a
`NotificationTaps.appUrl(of:)` is one of ours.

With push notifications on, the app collects a device identifier - the token
Apple gives it, kept with the signed-in account to send its messages to. The
package's `PrivacyInfo.xcprivacy` declares it; declare it in the app's privacy
details in App Store Connect too, as a *Device ID* linked to the user, for *App
Functionality* and for *Developer's Advertising or Marketing*: a venue's news is
sent to it as well as a user's own receipts and prizes.

## Routes on the Lock Screen

On a venue's map a visitor can ask for the way to a shop, and the route follows
them as they walk. With this on, it goes on while the iPhone is locked or
another app is in front: the app keeps receiving the location and ranging the
venue's beacons, and the route shows as a Live Activity on the Lock Screen and
in the Dynamic Island - where to, the distance left, the next step, and on iOS
17 and later a button that ends it - with a sound at a new floor and on arrival.
It is off unless the app turns it on:

```swift
let appConfig = AppConfig()
appConfig.setRouteGuidanceEnabled(true)
Context.initialize(window, appConfig)
```

It takes four things more, and does nothing without the first:

1. **The `location` background mode and Live Activities** in the app's
   `Info.plist`:

   ```xml
   <key>UIBackgroundModes</key>
   <array>
       <string>location</string>
   </array>
   <key>NSSupportsLiveActivities</key>
   <true/>
   ```

2. **A widget extension that draws the activity.** Add a Widget Extension
   target to the app, link it with this package's `DimxRouteActivity` product -
   the part of the SDK that has no engine in it - and put this in place of what
   Xcode's template wrote:

   ```swift
   import AppIntents
   import DimxRouteActivity
   import SwiftUI
   import WidgetKit

   @main
   struct RouteActivityBundle: WidgetBundle {
       var body: some Widget {
           RouteGuidanceWidget()
       }
   }

   @available(iOS 17.0, *)
   struct RouteActivityIntents: AppIntentsPackage {
       static var includedPackages: [any AppIntentsPackage.Type] {
           [RouteGuidancePackage.self]
       }
   }
   ```

3. **The button's intent listed in the app too**, where it runs. Link the app
   with `DimxRouteActivity` beside `DimxCore`, and anywhere in it:

   ```swift
   import AppIntents
   import DimxRouteActivity

   @available(iOS 17.0, *)
   struct RouteIntents: AppIntentsPackage {
       static var includedPackages: [any AppIntentsPackage.Type] {
           [RouteGuidancePackage.self]
       }
   }
   ```

4. **The tap on the activity handed over by the scene**, which is the only
   place iOS gives it:

   ```swift
   func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
       if RouteGuidance.opened(by: userActivity) { return }
       // links of your own
   }
   ```

The updates behind the Lock Screen begin only when the visitor starts a route
that follows them, while the app is on screen, and under the permission for
while the app is in use: the location all the time is never asked for a route.
They end with the route - at the shop, when the visitor ends it on the map or
with the activity's button, takes the activity off the Lock Screen or closes
the app - and by themselves when, with the page off screen, it has had no
position for a minute. Where the user has turned Live Activities off for the
app, nothing runs off screen and a route is what the map shows; turned off
while a route is up, they end it there. A route whose activity the visitor took
off the Lock Screen stays on the map and is not put back there; the next route
they start is. The sound is made only while the app is behind the Lock Screen
or another app.

App Review asks every app with the `location` background mode what it is for.
The answer is this feature: say so in the review notes, with a video of a route
followed with the phone locked where the reviewer cannot be at the venue, and
have the app's `NSLocationWhenInUseUsageDescription` say that the location is
used with the phone locked while a route is followed.
