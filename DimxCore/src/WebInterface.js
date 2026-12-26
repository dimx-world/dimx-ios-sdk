
class IOSNativeInterface
{

    showAR(url, settings, account)
    {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "SHOW_AR", url: url, settings: settings, account: account});
    }

    getAppInstanceId() {
        return window.DIMX_APP_INSTANCE_ID;
    }
    // What the shell knows about itself for the page's telemetry (JSON text, injected at
    // document start beside the app instance id): the app and its version, the OS, the device.
    getAppInfo() {
        return window.DIMX_APP_INFO;
    }
    // What the host app's AppConfig says of the page (JSON text, injected at document start):
    // whether back from a dimension's front leads to the list of all dimensions.
    getAppConfig() {
        return window.DIMX_APP_CONFIG;
    }
    // The engine's diagnostics policy at document start; changes come through
    // window.DimxInterface.onTelemetryPolicy.
    getTelemetryPolicy() {
        return window.DIMX_TELEMETRY_POLICY;
    }
    // The diagnostics switch of a page from before November 2026: the install's policy asked of the
    // platform on the engine's connection, verbose for this many seconds, 0 ends it.
    setDiagnostics(seconds) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "SET_DIAGNOSTICS", seconds: Number(seconds) || 0});
    }

    // Whether the device has a network, as the shell last said (WebViewCtrl puts it on the
    // window at every document and every change; changes also come through
    // window.DimxInterface.onNetworkChange).
    isOnline() {
        return typeof window.DIMX_NETWORK_ONLINE === 'boolean' ? window.DIMX_NETWORK_ONLINE : true;
    }

    // Dimensions kept for offline use by the engine: everything Live View needs of one,
    // fetched and held. The progress comes through window.DimxInterface.onOfflineProgress,
    // the list of what is kept through window.DimxInterface.onOfflineDimensions.
    saveDimensionOffline(dimension) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "SAVE_DIMENSION_OFFLINE", dimension: String(dimension)});
    }

    removeDimensionOffline(dimension, env) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "REMOVE_DIMENSION_OFFLINE", dimension: String(dimension), env: String(env || '')});
    }

    requestOfflineDimensions() {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "REQUEST_OFFLINE_DIMENSIONS"});
    }

    // The dimension's map index and the packs around the device into the engine's cache,
    // ahead of a visit - asked as a dimension's page opens, so Live View opens on what is there.
    prefetchMap(dimension) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "PREFETCH_MAP", dimension: String(dimension)});
    }

    // The page opened the dimension: the engine listens for its beacons for the next hour
    // whatever the GPS says - a fix kilometres out inside a mall never names the mall.
    watchDimensionBeacons(dimension) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "WATCH_DIMENSION_BEACONS", dimension: String(dimension)});
    }

    // The dimension's map visit as the engine kept it - the tiles loaded and the ones the fixes
    // matched in - for the studio's map; the answer comes through window.DimxInterface.onMapVisit.
    requestMapVisit(dimension) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "REQUEST_MAP_VISIT", dimension: String(dimension)});
    }
    
    // The venue tracking (VenueTracker): the page hands a venue's tracking config over and the
    // visitor's choice for it ({dimension, enabled, auto_start, account}), and takes the sessions
    // the phone recorded. The standing comes through window.DimxInterface.onVenueTracking - on
    // request and at every change - the list of sessions through onVenueSessions, a piece of one
    // ({id, offset, next, eof, text}) through onVenueSession. The same calls as Android's.
    setVenueTrackingConfig(json) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "SET_VENUE_TRACKING_CONFIG", json: String(json)});
    }

    removeVenueTrackingConfig(dimension) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "REMOVE_VENUE_TRACKING_CONFIG", dimension: String(dimension)});
    }

    setVenueTracking(json) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "SET_VENUE_TRACKING", json: String(json)});
    }

    requestVenueTracking() {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "REQUEST_VENUE_TRACKING"});
    }

    requestVenueSessions() {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "REQUEST_VENUE_SESSIONS"});
    }

    requestVenueSession(id, offset) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "REQUEST_VENUE_SESSION", id: String(id), offset: Number(offset) || 0});
    }

    removeVenueSession(id) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "REMOVE_VENUE_SESSION", id: String(id)});
    }

    setWebAppHost(value) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "SET_WEB_APP_HOST", value: value});
    }

    // The page has its own content on screen: the cover the web screen holds over the
    // web view while a page loads comes off (WebViewCtrl.liftCover). The page says so
    // itself because nothing the web view reports can - its first commit and the
    // document's load both come before a page's bundle has rendered anything.
    pageReady() {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "PAGE_READY"});
    }
    
    requestGeolocationUpdate() {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "REQUEST_GEOLOCATION_UPDATE"});
    }

    refreshNearbyBeacons() {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "REFRESH_NEARBY_BEACONS"});
    }

    updateAccount(accountData) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "UPDATE_ACCOUNT", accountData: accountData});
    }

    // The key the page signed in got for this install's engine (the backend's CREATE_DEVICE_KEY):
    // the engine signs its own socket in with it, and the tracker sends a visit with it. The same
    // call as Android's. A page that finds this method hands a key over; one that does not - an
    // app from before December 2026 - has an engine that names its account and is believed.
    setDeviceKey(account, key) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "SET_DEVICE_KEY", account: String(account), key: String(key)});
    }

    requestBeaconStatuses(uuid) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "REQUEST_BEACON_STATUSES", uuid: uuid});
    }

    // Asks for the permissions behind a feature ("map": location, with beacon
    // ranging reported) as the user goes there - another chance after a refusal
    // at the start. Returns nothing; a grant shows up as geolocation updates.
    requestPermissions(feature) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "REQUEST_PERMISSIONS", feature: feature});
    }

    // The page's Permissions section: what this app may use on this phone - every permission it asks
    // for, held or not and whether iOS would still ask, and the phone's location and Bluetooth - comes
    // through window.DimxInterface.onPermissionsStatus, on request and at every change after.
    requestPermissionsStatus() {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "REQUEST_PERMISSIONS_STATUS"});
    }

    // One permission by its id there ("location", "camera", ...), asked the way iOS asks for it;
    // the standing comes back through onPermissionsStatus once the user has answered.
    requestPermission(id) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "REQUEST_PERMISSION", id: String(id)});
    }

    // What phone this is to the platform's push notifications (PushNotifications.swift): whether the
    // app takes them, whether the phone lets them be shown or would still ask, and the token Apple
    // gave it - through window.DimxInterface.onPushDevice, at once and again when Apple answers or
    // the standing changes. The same call as Android's.
    requestPushDevice() {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "REQUEST_PUSH_DEVICE"});
    }

    // What the user has read of their messages, here or on another phone ({dimension, refs, unread}):
    // this phone shows it no more, and the number on the icon of an app made for one dimension is of
    // those left (PushNotifications.swift). The same call as Android's.
    messagesRead(json) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "MESSAGES_READ", json: String(json)});
    }

    // A route that follows the device, as the page tells it ({session, state, title, summary,
    // distance, step, close, alert} - web-site's lib/map/venue/guide.ts): the shell shows its lines
    // as a Live Activity on the Lock Screen and keeps the positions coming with the app off screen
    // (RouteGuidance.swift); its own word comes back through window.DimxInterface.onRouteGuidance.
    // The page tells a route only where the page config says the app does it (route_guidance). The
    // same call as Android's.
    routeGuidance(json) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "ROUTE_GUIDANCE", json: String(json)});
    }

    // The app's page in the Settings app - its notification settings for "notifications" - where a
    // permission iOS no longer asks for is turned on.
    openSettings(target) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "OPEN_SETTINGS", target: String(target || '')});
    }

    // A link a dimension's app hands out (the page's OPEN_EXTERNAL_URL) - a prize draw's rules, a PDF
    // on the files host - opened outside the app, by Safari. The page's window.open is refused in this
    // web view: the tap was in the dimension's frame, and the page opens the window a message later.
    openExternalUrl(url) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "OPEN_EXTERNAL_URL", url: String(url || '')});
    }

    // Synchronous by contract, so it cannot go through a message handler - those are
    // one-way. The list is injected at document start alongside this script and holds the
    // providers the app is actually configured to run; the page uses its own popup for
    // anything missing from it.
    canSignInWithProvider(providerId) {
        const providers = window.DIMX_NATIVE_SIGNIN_PROVIDERS;
        return Array.isArray(providers) && providers.indexOf(providerId) >= 0;
    }

    // Returns nothing: the result arrives later through
    // window.DimxInterface.onProviderSignInResult, exactly once per call.
    startProviderSignIn(providerId) {
        window.webkit.messageHandlers.WebViewCtrl.postMessage({command: "START_PROVIDER_SIGN_IN", providerId: providerId});
    }

    // The QR code in a picture of the page's scanner, read by the engine (PageQrDecoder): this web
    // view has no reader of its own. `image` is the picture as a JPEG, base64. The one call here
    // with an answer of its own - its handler replies - so it returns a promise of {text}, text
    // null where the picture shows no code, rejected where the picture could not be read.
    decodeQrCode(image) {
        return window.webkit.messageHandlers.DimxQrDecode.postMessage({image: String(image)});
    }
} // class IOSNativeInterface

window.Native = new IOSNativeInterface()
