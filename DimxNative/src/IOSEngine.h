#ifndef IOS_ENGINE_H_INCLUDED
#define IOS_ENGINE_H_INCLUDED

#include <stdbool.h>
#include <stdint.h>

//---------------------------------------------------------------
#ifdef __cplusplus
extern "C" {
#endif // __cplusplus

// Swift entry points the engine calls into. Everything here is invoked from the
// engine thread, so anything touching UIKit must hop to the main queue on the
// Swift side of the table (see Context.initEngineCallbacks).
struct SwiftEngine
{
    void (*showKeyboard)();
    void (*hideKeyboard)();
    void (*showAppScreen)(const char*);
    void (*openUrlExternal)(const char*);
    void (*requestGeolocationUpdate)();
    void (*beaconsRegisterUuid)(const char*);
    void (*beaconsStopScanning)();
    void (*updateGeolocation)(const char*);
    void (*updateBeaconStatuses)(const char*);
    // The share sheet with a captured photo or video and a text (MediaCapture, SHARE_MEDIA).
    void (*shareMedia)(const char* path, const char* text);
    // A captured photo or video into the photo library (MediaCapture, SAVE_TO_GALLERY).
    void (*saveToGallery)(const char* path);
    // A runtime permission by name - "microphone" - answered through
    // Engine_onPermissionResult under the id (Engine::requestPermission).
    void (*requestPermission)(uint64_t requestId, const char* name);
    // The Swift VideoRecorder (IOSVideoEncoder): starts a recording to `path`,
    // false when it cannot; stops it, answering VideoRecorder_onFinished(stopId)
    // once the file is complete.
    bool (*videoRecorderStart)(const char* path, long width, long height, bool audio);
    void (*videoRecorderStop)(uint64_t stopId);

    // Blocks until every command buffer the renderer has committed has
    // completed. The one callback that is deliberately synchronous: the loop
    // calls it on its way into a background park, and the whole point is that
    // no GPU work is still in flight when the park is acknowledged.
    void (*waitForGpuIdle)();
    // The engine's HTTP (res/HttpClient, IOSHttpClient): a request to send through
    // the platform's client, answered under its id through Http_onResponse
    // (core/HttpInterface.h). Left null, the engine has no HTTP and its telemetry
    // reports nothing. The headers come as one JSON object.
    void (*httpRequest)(uint64_t id, const char* method, const char* url, const char* headersJson, const char* body);
    // The engine's diagnostics policy as it changes (telemetry/TelemetryManager), for the web view.
    void (*telemetryPolicyChanged)(const char* policyJson);
    // The platform's verdict on this build, when a handshake answer carries
    // one (res/ResourceInterface), JSON:
    // {severity: Advisory|Required, reason, min_version, min_build, url, message,
    // remind_after_seconds}. `required` is an app that must not go on: its
    // requests fail from here, and the SDK refuses its screens with
    // DimxError.updateRequired.
    void (*clientUpdate)(const char* updateJson);
    // A dimension being saved for offline use, as far as it has got (res/OfflineStore),
    // JSON {dimension, env, name, state: saving|saved|failed, done, total, failed, error};
    // and the dimensions the engine keeps, JSON {dimensions: [{dimension, env, name,
    // saved, files, bytes}]}, told at every change and on request. Both for the web view.
    void (*offlineProgress)(const char* progressJson);
    void (*offlineDimensions)(const char* listJson);
    // A dimension's map visit as the page asked (MapTracker::publishVisit): JSON {dimension, map,
    // index_version, started, ended, attempts, fixes, device_tile, tiles: [{key, loaded, fixes,
    // inliers}]}, or {dimension} alone when none was kept. For the web view.
    void (*mapVisit)(const char* visitJson);
};
struct SwiftEngine* g_swiftEngine();

// Creates the engine and starts its thread. The engine lives as long as the
// process from here on - screens only lend it a surface. No url/settings/account
// here: a screen brings those with it, through reloadEngineSession.
//
// screenWidth/screenHeight seed the display, which builds UI frames from the
// moment the engine starts, long before any layer is attached.
void initEngine(const char* appInstanceId,
                const char* appDataPath,
                const char* localStoragePath,
                const char* cachePath,
                const char* extMediaPath,
                const char* appConfigData,
                long screenWidth,
                long screenHeight);
void reloadEngineSession(const char* url, const char* settingsData, const char* accountData);
// The platform's answers (SwiftEngine.requestPermission, videoRecorderStop).
void Engine_onPermissionResult(uint64_t requestId, bool granted);
void VideoRecorder_onFinished(uint64_t stopId);
void deinitEngine();
const void* getEngineConfig();

// Whether the AR screen has handed the renderer a layer to draw into, and
// whether that screen is actually on top. Live mode needs both (plus a
// foregrounded app). Safe from the main thread.
void engineSetSurfaceAttached(bool attached);
void engineSetScreenVisible(bool visible);

// The Live View cover's background (engine.json), rgba in 0..1, for the AR
// screen's stale-frame cover: what shows until the engine's first frame brings
// the cover itself. Readable as soon as the engine exists.
void engineLiveViewCoverBackground(float* rgba);

// App lifecycle. engineEnterBackground BLOCKS until the update loop has stopped
// and the GPU has drained - see IOSEngine::enterBackground.
void engineEnterBackground();
void engineEnterForeground();
// The device's network is not the one it was - another Wi-Fi, Wi-Fi to mobile data, back
// online: the engine asks its socket whether its link still moves (ResourceInterface::checkLink).
// engineEnterForeground asks the same by itself. Safe from the main thread.
void engineNetworkChanged();
// Work for the engine while the app is off screen: a route the visitor follows from the lock
// screen (DimxCore's RouteGuidance). While it is wanted, the loop the background parks is woken
// by what is queued for it - the positions and the beacons the shell goes on handing over -
// takes it and parks again; out of live mode, so no frame is made and the GPU is left alone.
// Without it the park lasts until the app returns. Safe from the main thread.
void engineSetBackgroundWork(bool wanted);

void setKeyboardTop(float top);
void processApplink(const char* rawLink);
void processQRCode(const char* code);
void processGeolocationUpdate(double lat, double lng, double alt, double hacc, double vacc);
// The compass heading of the back camera, degrees clockwise from true north, with its accuracy in degrees.
void processHeadingUpdate(double trueHeading, double accuracy);
void requestGeolocationUpdate();
void refreshNearbyBeacons();
// The page opened the dimension: its beacons are listened for for the next hour, GPS or no GPS
// (BeaconManager::watchDimension).
void watchDimensionBeacons(const char* dimension);
void updateAccount(const char* accountData);
// The key the page got for the engine to sign its socket in with, and whose account it is
// (core's AccountManager::setDeviceKey). A key is a sign-in: logged nowhere.
void setDeviceKey(const char* account, const char* key);
void requestBeaconStatuses(const char* uuid);
void processBeaconObservation(const char* uuid, int major, int minor, int rssi, int measuredPower);
void cppConvertAppUrlToWebUrl(const char* webAppHost, const char* appUrl, void* outStringObj);

#ifdef __cplusplus
} // extern "C"
#endif // __cplusplus
//---------------------------------------------------------------

#ifdef __cplusplus
#include <Engine.h>

#include <pthread.h>
#include <sys/qos.h>

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <mutex>
#include <thread>

// The engine lives as long as the process, not as long as a screen. It runs on
// its own thread and keeps updating whether or not anything is on screen: with a
// layer attached and the AR screen up it draws and the presented drawable paces
// the loop, without one it carries on at a reduced rate out of live mode, and
// with the app off screen entirely it drains what it has and parks - for good,
// or, while a route is followed from the lock screen, until the next position
// or beacon is queued for it (setBackgroundWork).
//
// The parking handshake is where this differs from AndEngine. On Android parking
// is a battery optimisation and the notification returns immediately. On iOS
// submitting GPU work after didEnterBackground gets the app killed, so
// enterBackground() blocks until the loop confirms it has stopped.
class IOSEngine: public Engine
{
public:
    using TimePoint = std::chrono::steady_clock::time_point;

    IOSEngine(VariantPtr config);
    ~IOSEngine() override;

    // Seeded from UIScreen before the thread starts, read by IOSDisplay on it.
    void setScreenSize(int width, int height) { mScreenWidth = width; mScreenHeight = height; }

    void requestPermission(const std::string& name, PermissionCallback callback) override;
    int screenWidth() const { return mScreenWidth; }
    int screenHeight() const { return mScreenHeight; }

    // Starts the engine thread. Separate from the constructor so that the
    // instance is fully published before the loop touches it.
    void start();

    // Stops the loop and joins the thread, deinitializing the engine on it.
    void shutdown();

    // Brings the update loop out of a park, or cuts an idle frame short. Safe
    // from any thread.
    void wakeLoop();

    void processCommand(const std::string& command, VariantPtr arguments = {}) override;

    void setSurfaceAttached(bool attached);
    void setScreenVisible(bool visible);

    // Blocks until the loop has parked and the GPU is idle. Must be called from
    // the main thread, from didEnterBackground and nowhere else.
    void enterBackground();
    void enterForeground();

    // Whether the parked loop takes what is queued for it while the app is off
    // screen (engineSetBackgroundWork). Safe from any thread.
    void setBackgroundWork(bool wanted);

private:
    static void* threadEntry(void* self);
    void engineThreadFunc();
    void updateLiveMode();
    void throttleFrame(TimePoint frameStart);
    void parkUntilForeground(TimePoint frameStart);
    void onEventPushed() override;

private:
    int mScreenWidth{0};
    int mScreenHeight{0};

    // A pthread rather than std::thread purely so the stack size can be set.
    // std::thread cannot, and Darwin's default for a non-main thread is 512 KB -
    // half of what quickjs is told it may use (kJsMaxStackSize in JsEnv.cpp,
    // whose comment assumes bionic's 1 MB). On the main thread, where the engine
    // used to run, that just about fit; here it would smash the stack before
    // quickjs's own overflow guard ever tripped.
    pthread_t mThread{};
    bool mThreadStarted{false};
    std::atomic_bool mRunning{false};

    // What the update loop parks on when there is nothing to do.
    std::mutex mLoopLock;
    std::condition_variable mLoopCv;
    bool mWakeRequested{false};

    // The other half of the background handshake: the loop signals it here,
    // enterBackground() waits on it.
    std::condition_variable mParkedCv;
    bool mParked{false};

    // How long the loop may keep draining pending work once the app has gone
    // off screen. Android drains until hasPendingWork() goes false with no
    // deadline; here the main thread is blocked on this and the watchdog is
    // counting, so whatever does not make the deadline stays queued for the
    // next foreground.
    TimePoint mDrainDeadline;

    // Set while the loop is waiting - parked, or sitting out an idle frame - so
    // that pushEvent() only pays for a lock and a notify when there is actually
    // someone to wake.
    std::atomic_bool mSleeping{false};

    // The engine is created while the app is on screen.
    std::atomic_bool mAppInForeground{true};

    // Off screen there is work the loop is woken for: a route being followed.
    std::atomic_bool mBackgroundWork{false};

    // The AR screen's layer, and whether that screen is on top.
    std::atomic_bool mSurfaceAttached{false};
    std::atomic_bool mScreenVisible{false};

    double mIdleFrameSec{0.1};
    double mLoadingFrameSec{1.0 / 60.0};
    // Worst case for didEnterBackground is this plus a second of slack for a
    // frame already in flight (nextDrawable blocks for up to a second once the
    // app loses the screen). The watchdog allows a handful of seconds.
    double mBackgroundDrainSec{1.5};
};

inline IOSEngine& g_iosEngine() { return static_cast<IOSEngine&>(g_engine()); }
#endif // __cplusplus

#endif // IOS_ENGINE_H_INCLUDED
