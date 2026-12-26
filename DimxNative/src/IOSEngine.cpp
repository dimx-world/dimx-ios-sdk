#include <LiveViewCover.h>
#include "IOSEngine.h"

#include "IOSDisplay.h"
#include "IOSInput.h"
#include "render/IOSRenderer.h"
#include "IOSDeviceAR.h"
#include "IOSAnalyticsManager.h"
#include "IOSHttpClient.h"
#include "IOSVideoEncoder.h"
#include <multimedia/MediaCapture.h>
#include <res/HttpClient.h>
#include <res/ResourceInterface.h>
#include <telemetry/TelemetryManager.h>

#include <FileSystem.h>
#include <CrossFactory.h>
#include <WebResourceInterface.h>
#include <config/ConfigUtils.h>
#include <AvMultimediaManager.h>
#include <AlAudioDevice.h>
#include <ui/imgui/ImGuiManager.h>
#include <AppUtils.h>
#include <BeaconManager.h>
#include <Clock.h>
#include <GeolocationManager.h>
#include <world/World.h>
#include <dimensions/app/AppDimension.h>
#include <Log.h>
#include <Profiler.h>

#include "utils/IString.h"

#include <algorithm>

struct SwiftEngine* g_swiftEngine()
{
    static struct SwiftEngine callbacks;
    return &callbacks;
}

// libobjc's pool primitives. @autoreleasepool is Objective-C syntax and this is a
// plain .cpp; these are the same thing underneath and are what the Swift runtime
// itself uses.
extern "C" {
void* objc_autoreleasePoolPush(void);
void  objc_autoreleasePoolPop(void* context);
}

namespace {

std::unique_ptr<IOSEngine> g_engine_instance;

// The engine thread is ours, not Cocoa's, so nothing drains autoreleased objects
// on it: a run loop would do it every turn, and a raw pthread never does. Left
// alone, everything the loop touches through ObjC - Metal command buffers and
// drawables, and above all the ARFrames snapshotted out of DeviceAR - stays
// alive for the life of the process. ARKit counts those as still held by its
// delegate, and once about a dozen pile up it stops delivering camera images
// altogether: the camera freezes while the loop carries on presenting the last
// texture at a perfectly healthy 60 fps.
//
// One pool per iteration, so a frame's garbage dies with the frame.
class AutoreleasePoolGuard
{
public:
    AutoreleasePoolGuard(): mPool(objc_autoreleasePoolPush()) {}
    ~AutoreleasePoolGuard() { objc_autoreleasePoolPop(mPool); }

    AutoreleasePoolGuard(const AutoreleasePoolGuard&) = delete;
    AutoreleasePoolGuard& operator=(const AutoreleasePoolGuard&) = delete;

private:
    void* mPool;
};

// The engine thread runs JS, and quickjs is configured to allow itself a 1 MB C
// stack (kJsMaxStackSize in JsEnv.cpp). Darwin gives a non-main thread 512 KB by
// default, so the JS budget alone would overrun the real stack before quickjs
// noticed - and native frames beneath the JS entry point spend from the same
// budget. Sized well clear of both.
constexpr size_t kEngineThreadStackSize = 4 * 1024 * 1024;

} // namespace

void initEngine(const char* appInstanceId,
                const char* appDataPath,
                const char* localStoragePath,
                const char* cachePath,
                const char* extMediaPath,
                const char* appConfigData,
                long screenWidth,
                long screenHeight)
{
    ASSERT(!g_engine_instance, "Engine already initialized!");

    g_crossFactory().registerTypeOverride<Display, IOSDisplay>(CrossType::Display);
    g_crossFactory().registerTypeOverride<Renderer, IOSRenderer>(CrossType::Renderer);
    g_crossFactory().registerTypeOverride<RemoteResourceInterface, WebResourceInterface>(CrossType::RemoteResourceInterface);
    g_crossFactory().registerTypeOverride<DeviceAR, IOSDeviceAR>(CrossType::DeviceAR);
    // Physics is not overridden here: dimx-core registers its Jolt backend
    // itself when built with it (CrossFactory.cpp); the Jolt xcframework is a
    // dependency of this target in Package.swift.
    g_crossFactory().registerTypeOverride<AnalyticsManager, IOSAnalyticsManager>(CrossType::AnalyticsManager);
    g_crossFactory().registerTypeOverride<Input, IOSInput>(CrossType::Input);
    g_crossFactory().registerTypeOverride<MultimediaManager, IOSMultimediaManager>(CrossType::MultimediaManager);
    g_crossFactory().registerTypeOverride<AudioDevice, AlAudioDevice>(CrossType::AudioDevice);
    g_crossFactory().registerTypeOverride<HttpClient, IOSHttpClient>(CrossType::HttpClient);


    Settings::setAppInstanceId(appInstanceId);
    std::string appConfigStr(appConfigData);
    Settings::setAppConfig(ConfigUtils::parseText(appConfigStr.c_str(), appConfigStr.size()));

    // No url/settings/account: the engine is created with the app now, not with
    // a screen. Whichever screen wants a session brings one through
    // reloadEngineSession.
    g_engine_instance = AppUtils::createEngine<IOSEngine>(appDataPath,
                                                          localStoragePath,
                                                          cachePath,
                                                          extMediaPath,
                                                          /*url*/ {},
                                                          /*settingsData*/ {},
                                                          /*accountData*/ {});

    // The diagnostics policy as it changes, for the web view (SwiftEngine.telemetryPolicyChanged).
    g_telemetry().addPolicyListener([](const std::string& json) {
        if (g_swiftEngine()->telemetryPolicyChanged) {
            g_swiftEngine()->telemetryPolicyChanged(json.c_str());
        }
    });
    g_engine_instance->setScreenSize(static_cast<int>(screenWidth), static_cast<int>(screenHeight));
    g_engine_instance->pushEvent(AppUtils::subscribeWebViewToGeolocation);
    g_engine_instance->start();
}

void reloadEngineSession(const char* url, const char* settingsData, const char* accountData)
{
    if (!g_engine_instance) { return; }

    LOGI("--------------------------------------------------------------------------------");
    LOGI("C++ IOSEngine: entering AR mode");
    LOGI("--------------------------------------------------------------------------------");

    // Deferred to the engine thread: this reloads settings, the account and the
    // world, all of which belong to it. AfterInit keeps it in order while the
    // engine is still starting up - the same as AndEngine::onActivityResume.
    g_engine_instance->pushEvent([url = std::string(url),
                                  settingsData = std::string(settingsData),
                                  accountData = std::string(accountData)] {
        LOGI("-------------------- C++ IOSEngine thread: entering AR mode");
        AppUtils::mobileSessionReload(url, settingsData, accountData);
        LOGI("-------------------- C++ IOSEngine thread: entering AR mode - done");
    }, ExecOpts::AfterInit);
}

void deinitEngine()
{
    g_engine_instance.reset();
}

const void* getEngineConfig()
{
    return &g_engine_instance->config();
}

void engineSetSurfaceAttached(bool attached)
{
    if (!g_engine_instance) { return; }
    g_engine_instance->setSurfaceAttached(attached);
}

void engineSetScreenVisible(bool visible)
{
    if (!g_engine_instance) { return; }
    g_engine_instance->setScreenVisible(visible);
}

void engineLiveViewCoverBackground(float* rgba)
{
    const Vec4 c = LiveViewCover::configuredBackground(g_config());
    rgba[0] = c.x; rgba[1] = c.y; rgba[2] = c.z; rgba[3] = c.w;
}

void engineEnterBackground()
{
    if (!g_engine_instance) { return; }
    g_engine_instance->enterBackground();
}

void engineEnterForeground()
{
    if (!g_engine_instance) { return; }
    g_engine_instance->enterForeground();
}

void engineNetworkChanged()
{
    if (!g_engine_instance) { return; }
    g_engine_instance->resourceInterface().checkLink(LinkCheckReason::NetworkChanged);
}

void engineSetBackgroundWork(bool wanted)
{
    if (!g_engine_instance) { return; }
    g_engine_instance->setBackgroundWork(wanted);
}

void setKeyboardTop(float top)
{
    if (!g_engine_instance) { return; }
    g_imgui().setKeyboardTop(top);
}

void processApplink(const char* rawLink)
{
    ASSERT(g_engine_instance, "processLink: null engine instance!");
    g_engine_instance->processUrl(std::string(rawLink));
}

void processQRCode(const char* code)
{
    if (!g_engine_instance || !code || !*code) { return; }
    // Called from the Swift QR-scanner background queue; pushEvent is mutex-guarded and the
    // lambda runs later on the engine's event-drain thread.
    g_engine_instance->pushEvent([s = std::string(code)]() {
        g_world().appDimension()->onQRCode(s);
    });
}

void processGeolocationUpdate(double lat, double lng, double alt, double hacc, double vacc)
{
    if (!g_engine_instance) { return; }

    // CoreLocation delivers on the main thread; the geolocation manager belongs
    // to the engine thread.
    g_engine_instance->pushEvent([lat, lng, alt, hacc, vacc]() {
        g_geolocation().onDeviceLocationUpdate({lat, lng, alt, hacc, vacc, std::nullopt, GeoCoordsSource::System});
    });
}

void processHeadingUpdate(double trueHeading, double accuracy)
{
    if (!g_engine_instance) { return; }
    g_engine_instance->pushEvent([trueHeading, accuracy]() {
        g_geolocation().onDeviceHeadingUpdate(trueHeading, accuracy);
    });
}

void requestGeolocationUpdate()
{
    if (!g_engine_instance) { return; }

    // Reply through the core's GPS/BLE selection after its subscribers exist.
    g_engine_instance->pushEvent([] {
        g_geolocation().forceUpdate();
    }, ExecOpts::AfterInit);
}

void refreshNearbyBeacons()
{
    if (!g_engine_instance) { return; }

    g_engine_instance->pushEvent([] {
        g_beacons().refreshNearbyBeacons();
    }, ExecOpts::AfterInit);
}

void watchDimensionBeacons(const char* dimension)
{
    if (!g_engine_instance || !dimension) { return; }

    const std::optional<ObjectId> dimId = ObjectId::tryParse(dimension);
    if (!dimId) {
        LOGW("watchDimensionBeacons: not a dimension id");
        return;
    }
    g_engine_instance->pushEvent([id = *dimId] {
        g_beacons().watchDimension(id);
    }, ExecOpts::AfterInit);
}

void updateAccount(const char* accountData)
{
    if (!g_engine_instance || !accountData) { return; }

    g_engine_instance->pushEvent([data = std::string(accountData)] {
        AppUtils::updateAccount(data);
    }, ExecOpts::AfterInit);
}

void setDeviceKey(const char* account, const char* key)
{
    if (!g_engine_instance || !account || !key) { return; }

    g_engine_instance->pushEvent([account = std::string(account), key = std::string(key)] {
        AppUtils::setDeviceKey(account, key);
    }, ExecOpts::AfterInit);
}

void requestBeaconStatuses(const char* uuid)
{
    if (!g_engine_instance || !uuid) { return; }

    g_engine_instance->pushEvent([uuid = std::string(uuid)] {
        VariantPtr response = g_beacons().getStatuses(uuid);
        g_engine().processCommand("UPDATE_BEACON_STATUSES", std::move(response));
    }, ExecOpts::AfterInit);
}

void processBeaconObservation(const char* uuid,
                              int major,
                              int minor,
                              int rssi,
                              int measuredPower)
{
    if (!g_engine_instance || !uuid || !*uuid) { return; }

    g_engine_instance->pushEvent([uuid = std::string(uuid), major, minor, rssi, measuredPower]() mutable {
        g_beacons().onObservation(std::move(uuid), major, minor, rssi, measuredPower);
    });
}

void cppConvertAppUrlToWebUrl(const char* webAppHost, const char* appUrl, void* outStringObj)
{
    std::string res = AppUtils::convertAppUrlToWebUrl(webAppHost, appUrl);
    String_assign(outStringObj, res.c_str());
}

//---------------------------------------------------------------------

IOSEngine::IOSEngine(VariantPtr config)
: Engine(config)
{
    const double idleFps = this->config().at("engine.idle_fps", Variant::Empty).getOr(10.0);
    mIdleFrameSec = 1.0 / std::max(idleFps, 1.0);
    mBackgroundDrainSec = this->config().at("engine.background_drain_sec", Variant::Empty).getOr(mBackgroundDrainSec);
}

IOSEngine::~IOSEngine()
{
    shutdown();
}

//------------------------------- Engine thread ------------------------------//

void* IOSEngine::threadEntry(void* self)
{
    pthread_setname_np("dimx-engine");
    static_cast<IOSEngine*>(self)->engineThreadFunc();
    return nullptr;
}

void IOSEngine::requestPermission(const std::string& name, PermissionCallback callback)
{
    if (!g_swiftEngine()->requestPermission) {
        callback(false);
        return;
    }
    const uint64_t id = addPermissionRequest(std::move(callback));
    g_swiftEngine()->requestPermission(id, name.c_str());
}

void IOSEngine::start()
{
    ASSERT(!mRunning, "IOSEngine: already started");

    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setstacksize(&attr, kEngineThreadStackSize);

    // This thread drives the display at 60 Hz. Left at the default it is an
    // ordinary worker as far as the scheduler is concerned and gets demoted
    // under contention or thermal pressure - which the engine never was while it
    // ran on the main thread. Same band as the main thread, for the same reason.
    pthread_attr_set_qos_class_np(&attr, QOS_CLASS_USER_INTERACTIVE, 0);

    mRunning = true;
    const int rc = pthread_create(&mThread, &attr, &IOSEngine::threadEntry, this);
    pthread_attr_destroy(&attr);

    ASSERT(rc == 0, "IOSEngine: failed to create the engine thread [" << rc << "]");
    mThreadStarted = (rc == 0);
    if (!mThreadStarted) {
        mRunning = false;
        return;
    }

    LOGI("IOSEngine: engine thread created with a " << (kEngineThreadStackSize / 1024) << " KB stack");
}

void IOSEngine::shutdown()
{
    if (!mThreadStarted) {
        return;
    }

    LOGI("IOSEngine: shutting down");
    mRunning = false;

    // The loop may be parked with nothing else coming to wake it.
    wakeLoop();

    pthread_join(mThread, nullptr);
    mThreadStarted = false;
    LOGI("IOSEngine: shutdown complete");
}

void IOSEngine::engineThreadFunc()
{
    LOGI("IOSEngine: engine thread started");

    while (mRunning) {
        // First thing in the iteration, so it covers every path out of it -
        // including the `continue` that a presented frame takes.
        AutoreleasePoolGuard autoreleasePool;

        PROFILER_SCOPE("EngineIteration");

        const auto frameStart = std::chrono::steady_clock::now();

        updateLiveMode();

        // Asked, not assumed. Only a presented drawable paces the loop to the
        // display refresh (CAMetalLayer blocks in nextDrawable once the pool is
        // empty - at the top of the frame, in IOSDisplay::beginFrame, ahead of
        // the ARKit read); a frame the renderer dropped for want of a layer or a
        // drawable blocks on nothing, and treating it as presented would spin
        // this thread flat out. Everything that did not present has to pace
        // itself below.
        auto& iosRenderer = static_cast<IOSRenderer&>(renderer());
        iosRenderer.clearFramePresented();

        updateMain();

        if (iosRenderer.framePresented()) {
            continue;
        }

        if (mAppInForeground) {
            throttleFrame(frameStart);
        } else {
            parkUntilForeground(frameStart);
        }
    }

    // Has to happen here, on the thread that owns the engine's state and that
    // every Metal object was created and used from.
    {
        AutoreleasePoolGuard autoreleasePool;
        deinitialize();
    }

    // Nothing will ever park again; release anyone still waiting on the
    // background handshake.
    {
        std::lock_guard<std::mutex> lock(mLoopLock);
        mParked = true;
        mParkedCv.notify_all();
    }

    LOGI("IOSEngine: engine thread finished");
}

void IOSEngine::throttleFrame(TimePoint frameStart)
{
    // Nothing is being presented, so nothing paces the loop. While the engine is
    // still loading it should run as fast as it reasonably can; once it is up
    // and merely ticking behind a screen it does not own, it should stay out of
    // the way.
    const double targetSec = currentState() == EngineState::Running ? mIdleFrameSec : mLoadingFrameSec;

    const auto target = std::chrono::duration_cast<std::chrono::steady_clock::duration>(
        std::chrono::duration<double>(targetSec));
    const auto elapsed = std::chrono::steady_clock::now() - frameStart;

    if (elapsed >= target) {
        return;
    }

    // Sleeping on the loop condition rather than plain sleep_for: an arriving AR
    // screen must not wait out an idle frame, and neither must an event that is
    // about to bring the engine back to life, a backgrounding, or shutdown.
    std::unique_lock<std::mutex> lock(mLoopLock);

    mSleeping = true;
    mLoopCv.wait_for(lock, target - elapsed, [this] {
        return mWakeRequested || !mRunning || !mAppInForeground;
    });
    mSleeping = false;
    mWakeRequested = false;
}

void IOSEngine::parkUntilForeground(TimePoint frameStart)
{
    // The app is off screen, but whatever it has already queued still has to
    // come out: keep ticking until the engine has drained. Unlike Android this
    // drain is on a deadline - the main thread is sitting in didEnterBackground
    // waiting for the park, and the watchdog is counting. Work that does not
    // make the deadline stays queued and resumes on the next foreground.
    bool mayDrain = false;
    {
        std::lock_guard<std::mutex> lock(mLoopLock);
        mayDrain = std::chrono::steady_clock::now() < mDrainDeadline;
    }

    if (mayDrain && hasPendingWork()) {
        throttleFrame(frameStart);
        return;
    }

    // Live mode is already off, so nothing new is being submitted; wait for what
    // is still in flight. This is the whole reason enterBackground() blocks -
    // once it returns, the app must not have GPU work outstanding.
    if (g_swiftEngine()->waitForGpuIdle) {
        g_swiftEngine()->waitForGpuIdle();
    }

    std::unique_lock<std::mutex> lock(mLoopLock);

    mSleeping = true;

    // Everything is re-checked under the lock: a foregrounding that landed
    // between the check above and here would otherwise be slept through.
    if (mRunning && !mAppInForeground) {
        if (!mParked) {
            LOGI("IOSEngine: app is in the background, parking the update loop");

            mParked = true;
            mParkedCv.notify_all();
        }

        if (mBackgroundWork && hasPendingWork()) {
            // A route is followed off screen and something waits to be taken:
            // an event queued since the loop last looked - whoever queued it saw
            // mSleeping still false and woke nobody - or work that events do not
            // move, a dimension on the loader thread. Taken at the idle rate,
            // as AndEngine ticks while it has work in the background.
            mLoopCv.wait_for(lock, std::chrono::duration<double>(mIdleFrameSec), [this] {
                return mWakeRequested || !mRunning || mAppInForeground;
            });
        } else {
            // The engine clock stops with the loop, so the frame that follows the
            // park sees an ordinary delta instead of the whole time spent asleep.
            StopClockGuard clockGuard(&clock());

            // Deliberately not woken by events, unlike AndEngine: an event that
            // arrives while the app is backgrounded is picked up on the next
            // foreground. iOS suspends most processes a moment after this, and
            // waking to run engine code in that window buys nothing. A process a
            // visit is tracked in is not suspended - it runs on for hours - so a
            // source that would keep handing the engine readings there stops
            // itself (BeaconScanner): held in the queue, they would all be taken at
            // the return as that moment's.
            //
            // The one exception is a route followed from the lock screen
            // (setBackgroundWork): there the positions and the beacons go on
            // being handed over, each wakes the loop, and the turn it then takes
            // is updateMain() out of live mode - events and the managers'
            // bookkeeping, no frame, nothing submitted to the GPU - after which
            // it is back here. mParked stays set through those turns: what
            // enterBackground() waited for still holds.
            mLoopCv.wait(lock, [this] {
                return !mRunning || mAppInForeground || (mBackgroundWork && mWakeRequested);
            });
        }

        if (!mRunning || mAppInForeground) {
            mParked = false;
            LOGI("IOSEngine: update loop woken");
        }
    }

    mSleeping = false;
    mWakeRequested = false;
}

void IOSEngine::onEventPushed()
{
    // Called on every pushEvent from every thread, so the common case - a
    // running loop that will see the event on its own - must stay free.
    if (!mSleeping) {
        return;
    }
    wakeLoop();
}

void IOSEngine::wakeLoop()
{
    // Both the flag and the notify go under the lock: signalling outside it can
    // slip through the window between the loop testing its predicate and
    // actually parking, and the loop would then sleep with work waiting.
    std::lock_guard<std::mutex> lock(mLoopLock);
    mWakeRequested = true;
    mLoopCv.notify_all();
}

void IOSEngine::updateLiveMode()
{
    // Live mode needs somewhere to draw, a screen showing it, and an app that is
    // allowed to touch the GPU at all.
    const bool live = mSurfaceAttached && mScreenVisible && mAppInForeground;

    // The counterpart of AndEngine's onActivityResume/onActivityPause banners.
    // iOS has no single activity pause: the screen going away, the layer being
    // taken back and the app backgrounding each arrive on their own, so the line
    // is printed here, where the three are weighed together.
    if (live != liveMode()) {
        LOGI("-------------------- C++ IOSEngine: " << (live ? "entering" : "exiting")
             << " AR mode [surface " << mSurfaceAttached.load()
             << " screen " << mScreenVisible.load()
             << " foreground " << mAppInForeground.load() << "]");
        if (!live) {
            // A recording ends with the screen - the screen dismissed, the app
            // backgrounded; its file completes and the share panel shows it
            // when the screen is back. The share sheet is not a step out of
            // live mode here, and ends a recording itself (MediaCapture::share).
            g_mediaCapture().interruptVideo("the AR screen going away");
        }
    }
    setLiveMode(live);
}

//---------------------------- Screen lifecycle ------------------------------//

void IOSEngine::setSurfaceAttached(bool attached)
{
    LOGI("IOSEngine::setSurfaceAttached: " << attached);
    mSurfaceAttached = attached;
    wakeLoop();
}

void IOSEngine::setScreenVisible(bool visible)
{
    LOGI("IOSEngine::setScreenVisible: " << visible);
    mScreenVisible = visible;
    wakeLoop();
}

void IOSEngine::enterBackground()
{
    LOGI("IOSEngine::enterBackground");

    if (!mThreadStarted) {
        return;
    }

    const auto deadline = std::chrono::steady_clock::now() +
        std::chrono::duration_cast<std::chrono::steady_clock::duration>(
            std::chrono::duration<double>(mBackgroundDrainSec));

    std::unique_lock<std::mutex> lock(mLoopLock);

    // Deadline before the flag, both under the lock: the loop only looks at the
    // deadline once it has seen the flag, so this way it cannot read a stale one
    // and skip the drain.
    mDrainDeadline = deadline;
    mAppInForeground = false;
    mWakeRequested = true;
    mLoopCv.notify_all();

    // Block until the loop confirms it has stopped and the GPU has drained. The
    // watchdog gives us a few seconds; the drain deadline above is what keeps
    // this inside them. The extra second is slack for the frame that was already
    // in flight when the notification arrived.
    const auto waitUntil = deadline + std::chrono::seconds(1);
    if (!mParkedCv.wait_until(lock, waitUntil, [this] { return mParked || !mRunning; })) {
        LOGE("IOSEngine: timed out waiting for the update loop to park");
    }
}

void IOSEngine::enterForeground()
{
    LOGI("IOSEngine::enterForeground");
    // Before the loop wakes and asks for anything: the app has been away, and the network has
    // usually changed under its socket meanwhile, which a socket does not say. Asked first,
    // the link is probed ahead of the first request made on the way back
    // (ResourceInterface::checkLink).
    resourceInterface().checkLink(LinkCheckReason::AppReturned);
    {
        // The park ends here and not only where the loop wakes from it: a turn
        // taken in the background (setBackgroundWork) may be running this
        // moment, would go on as a foreground one without passing the park
        // again, and the next enterBackground() must not find it acknowledged.
        std::lock_guard<std::mutex> lock(mLoopLock);
        mAppInForeground = true;
        mParked = false;
        mWakeRequested = true;
        mLoopCv.notify_all();
    }
}

void IOSEngine::setBackgroundWork(bool wanted)
{
    LOGI("IOSEngine::setBackgroundWork: " << wanted);
    mBackgroundWork = wanted;
    // A parked loop looks again: with work wanted it takes what is queued, and
    // with none wanted any more it parks until the app returns.
    wakeLoop();
}

//------------------------------ Engine commands -----------------------------//

void IOSEngine::processCommand(const std::string& command, VariantPtr arguments)
{
    // Base now hands arguments as a VariantPtr (may be null); read keys off a
    // null-safe empty node instead of a raw string.
    static const Variant kEmpty;
    const Variant& args = arguments ? *arguments : kEmpty;

    if (command == "BEACONS_REGISTER_UUID") {
        if (g_swiftEngine()->beaconsRegisterUuid) {
            g_swiftEngine()->beaconsRegisterUuid(args.get("uuid", "").c_str());
        }
        return;
    }

    // The platform's verdict on this build, for the app to action (TelemetryManager).
    if (command == "CLIENT_UPDATE_REQUEST") {
        if (g_swiftEngine()->clientUpdate) {
            g_swiftEngine()->clientUpdate(args.toString().c_str());
        }
        return;
    }

    // A dimension being saved for offline use, and the dimensions kept (res/OfflineStore): for the web view.
    if (command == "OFFLINE_PROGRESS") {
        if (g_swiftEngine()->offlineProgress) {
            g_swiftEngine()->offlineProgress(args.toString().c_str());
        }
        return;
    }
    if (command == "OFFLINE_DIMENSIONS") {
        if (g_swiftEngine()->offlineDimensions) {
            g_swiftEngine()->offlineDimensions(args.toString().c_str());
        }
        return;
    }
    // A dimension's map visit - the tiles loaded and the ones the fixes matched in: for the web view.
    if (command == "MAP_VISIT") {
        if (g_swiftEngine()->mapVisit) {
            g_swiftEngine()->mapVisit(args.toString().c_str());
        }
        return;
    }

    if (command == "BEACONS_STOP_SCANNING") {
        if (g_swiftEngine()->beaconsStopScanning) {
            g_swiftEngine()->beaconsStopScanning();
        }
        return;
    }

    if (command == "UPDATE_BEACON_STATUSES") {
        if (g_swiftEngine()->updateBeaconStatuses) {
            const std::string value = args.toString();
            g_swiftEngine()->updateBeaconStatuses(value.c_str());
        }
        return;
    }

    if (command == "UPDATE_GEOLOCATION") {
        if (g_swiftEngine()->updateGeolocation) {
            const std::string value = args.get<std::string>("value", {});
            g_swiftEngine()->updateGeolocation(value.c_str());
        }
        return;
    }

    // All of these run on the engine thread and all of them end up in UIKit, so
    // the Swift side of the table dispatches to the main queue.
    if (command == "SHOW_APP_SCREEN") {
        g_swiftEngine()->showAppScreen(args.get("url", "").c_str());
        return;
    }

    if (command == "OPEN_URL") {
        g_swiftEngine()->openUrlExternal(args.get("url", "").c_str());
        return;
    }

    if (command == "REQUEST_GEOLOCATION_UPDATE") {
        g_swiftEngine()->requestGeolocationUpdate();
        return;
    }

    if (command == "SHARE_MEDIA") {
        if (g_swiftEngine()->shareMedia) {
            g_swiftEngine()->shareMedia(args.get("path", "").c_str(), args.get("text", "").c_str());
        }
        return;
    }

    if (command == "SAVE_TO_GALLERY") {
        if (g_swiftEngine()->saveToGallery) {
            g_swiftEngine()->saveToGallery(args.get("path", "").c_str());
        }
        return;
    }

    Engine::processCommand(command, arguments);
}
