#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <CoreAudio/CoreAudio.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/hidsystem/ev_keymap.h>
#import <QuartzCore/QuartzCore.h>
#import <ServiceManagement/ServiceManagement.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <os/lock.h>
#include <stdatomic.h>

enum {
    EV_KEY_DOWN = 1, EV_KEY_UP, EV_OTHER_KEY, EV_ESCAPE, EV_TEXT, EV_FAILED, EV_MIC_LOST,
    EV_MENU_HISTORY, EV_MENU_DICTIONARY, EV_MENU_RETRY, EV_MENU_QUIT, EV_MENU_ACCESS,
    EV_MENU_SETTINGS, EV_MODEL_READY, EV_MODEL_FAILED, EV_DOWNLOADED, EV_DOWNLOAD_FAILED, EV_DOWNLOAD_STOPPED, EV_FOLDER, EV_LOOK, EV_CHECKED, EV_CHECK_FAILED, EV_ACTION, EV_NOT_PASTED, EV_MENU_FILE, EV_FILE, EV_FILE_FAILED,
};

enum { TEXT_HEARD, TEXT_FOLDER, TEXT_MODEL_ERROR, TEXT_ACTION, TEXT_FILE_ERROR, TEXT_COUNT };

enum { RATE = 16000, SHORTEST = RATE * 3 / 10, MAX_SECONDS = 600, IDLE_UNLOAD_SECONDS = 120, MAX_FILE_SECONDS = 2 * 60 * 60 };

typedef struct { uint32_t kind; uint32_t pad; uint64_t ms; } Event;

static int g_pipe[2] = {-1, -1};
static _Atomic float g_level;
static _Atomic uint64_t g_first_sample_ms;

static os_unfair_lock g_audio_lock = OS_UNFAIR_LOCK_INIT;
static NSMutableData *g_audio;
static bool g_capturing;

static dispatch_queue_t g_mic_queue, g_data_queue, g_speech_queue, g_model_queue;
static os_unfair_lock g_text_lock = OS_UNFAIR_LOCK_INIT;
static NSString *g_text[TEXT_COUNT];
static NSMutableArray<NSString *> *g_actions;
static uint64_t g_use_count;

static uint64_t now_ms(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000000; }

static void post_at(uint32_t kind, uint64_t ms) {
    Event e = {kind, 0, ms};
    (void)write(g_pipe[1], &e, sizeof e);
}

static void post(uint32_t kind) { post_at(kind, now_ms()); }

static NSString *support_dir(void) {
    NSString *base = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    NSString *dir = [base stringByAppendingPathComponent:@"Vein"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

static void set_text(int slot, NSString *s) {
    os_unfair_lock_lock(&g_text_lock);
    g_text[slot] = [s copy];
    os_unfair_lock_unlock(&g_text_lock);
}

#pragma mark - Shortcut

static bool access_granted(void) { return CGPreflightPostEventAccess(); }

typedef unsigned __int128 Keys;

static Keys keys_held(void) {
    Keys held = 0;
    for (CGKeyCode code = 0; code < 128; code++)
        if ((code < kVK_RightCommand || code > kVK_Function) && CGEventSourceKeyState(kCGEventSourceStateHIDSystemState, code)) held |= (Keys)1 << code;
    return held;
}

static NSString *string_from(const uint8_t *p, size_t n) {
    return [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding] ?: @"";
}

static dispatch_queue_t g_key_queue;
static dispatch_source_t g_watch;
static Keys g_before;
static bool g_late, g_held;

static void stop_watching(void) {
    if (g_watch) dispatch_source_cancel(g_watch);
    g_watch = nil;
}

/// The keys that can be a shortcut on their own, by their bit in an event's flags.
static const struct { uint32_t bit; CGKeyCode code; } MODIFIERS[] = {
    {NX_DEVICELCTLKEYMASK, kVK_Control}, {NX_DEVICERCTLKEYMASK, kVK_RightControl}, {NX_DEVICELSHIFTKEYMASK, kVK_Shift},
    {NX_DEVICERSHIFTKEYMASK, kVK_RightShift}, {NX_DEVICELCMDKEYMASK, kVK_Command}, {NX_DEVICERCMDKEYMASK, kVK_RightCommand},
    {NX_DEVICELALTKEYMASK, kVK_Option}, {NX_DEVICERALTKEYMASK, kVK_RightOption}, {NX_SECONDARYFNMASK, kVK_Function},
};
enum { MODIFIER_COUNT = sizeof MODIFIERS / sizeof *MODIFIERS };

static uint32_t g_wanted;
static bool g_down;
static EventHotKeyRef g_hotkey;
static UInt32 g_hotkey_mods;

static bool wanted_held(void) {
    for (int i = 0; i < MODIFIER_COUNT; i++)
        if ((g_wanted & MODIFIERS[i].bit) && !CGEventSourceKeyState(kCGEventSourceStateHIDSystemState, MODIFIERS[i].code)) return false;
    return true;
}

/// Looks for another key while the shortcut is down. Runs on `g_key_queue`, so a busy main thread can't hide a quick ⌘C.
static void watch_others(void) {
    g_before = g_late ? 0 : keys_held();
    g_held = false;
    g_watch = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, g_key_queue);
    dispatch_source_set_timer(g_watch, DISPATCH_TIME_NOW, 15 * NSEC_PER_MSEC, NSEC_PER_MSEC);
    dispatch_source_set_event_handler(g_watch, ^{
        if (!g_watch) return;
        bool now = wanted_held();
        if (g_held && !now) { stop_watching(); return; }
        if (now) g_held = true;
        if (!(keys_held() & ~g_before)) return;
        post(EV_OTHER_KEY);
        stop_watching();
    });
    dispatch_resume(g_watch);
}

static void on_modifier(NSEvent *event) {
    uint32_t down = 0, changed = 0;
    for (int i = 0; i < MODIFIER_COUNT; i++) {
        down |= (uint32_t)event.modifierFlags & MODIFIERS[i].bit;
        if (event.keyCode == MODIFIERS[i].code) changed = MODIFIERS[i].bit;
    }
    if (!g_wanted) return;
    bool all = (down & g_wanted) == g_wanted, ours = changed & g_wanted;
    if (g_down && all && !ours) { post(EV_OTHER_KEY); return; }
    if (all ? !ours || (down & ~g_wanted) : !g_down) return;
    g_down = all;
    uint64_t ms = event.timestamp > 0 ? (uint64_t)(event.timestamp * 1000) : now_ms();
    dispatch_sync(g_key_queue, ^{
        stop_watching();
        if (!all && g_late && !g_held) post(EV_OTHER_KEY);
        post_at(all ? EV_KEY_DOWN : EV_KEY_UP, ms);
        if (!all) return;
        g_late = now_ms() > ms + 50;
        watch_others();
    });
}

enum { HOTKEY_ESCAPE = 1, HOTKEY_SHORTCUT };

static OSStatus on_hotkey(EventHandlerCallRef next, EventRef event, void *ctx) {
    EventHotKeyID key = {0};
    GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof key, NULL, &key);
    bool down = GetEventKind(event) == kEventHotKeyPressed;
    if (key.id == HOTKEY_ESCAPE) { if (down) post(EV_ESCAPE); }
    else {
        g_down = down;
        post_at(down ? EV_KEY_DOWN : EV_KEY_UP, (uint64_t)(GetEventTime(event) * 1000));
    }
    return noErr;
}

/// "m:16" is modifier keys alone, "k:49:2048" is a key with modifiers, and "" is no shortcut.
bool vein_shortcut(const uint8_t *text, size_t n) {
    NSArray<NSString *> *parts = [string_from(text, n) componentsSeparatedByString:@":"];
    if (g_hotkey) UnregisterEventHotKey(g_hotkey);
    g_hotkey = NULL;
    g_hotkey_mods = 0;
    if (g_down) post(EV_OTHER_KEY);
    g_down = false;
    uint32_t wanted = [parts[0] isEqual:@"m"] && parts.count == 2 ? (uint32_t)parts[1].intValue : 0;
    dispatch_sync(g_key_queue, ^{ stop_watching(); g_wanted = wanted; });
    if (![parts[0] isEqual:@"k"] || parts.count != 3) return wanted || !n;
    if (parts[1].intValue != kVK_Escape) g_hotkey_mods = (UInt32)parts[2].intValue;
    return RegisterEventHotKey((UInt32)parts[1].intValue, (UInt32)parts[2].intValue, (EventHotKeyID){'vein', HOTKEY_SHORTCUT},
        GetEventDispatcherTarget(), 0, &g_hotkey) == noErr;
}

static void watch_keys(void) {
    [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskFlagsChanged handler:^(NSEvent *event) { on_modifier(event); }];
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskFlagsChanged handler:^NSEvent *(NSEvent *event) { on_modifier(event); return event; }];
    EventTypeSpec kinds[] = {{kEventClassKeyboard, kEventHotKeyPressed}, {kEventClassKeyboard, kEventHotKeyReleased}};
    InstallEventHandler(GetEventDispatcherTarget(), on_hotkey, 2, kinds, NULL, NULL);
}

#pragma mark - Microphone

@interface VeinMic : NSObject <AVCaptureAudioDataOutputSampleBufferDelegate>
@property AVCaptureSession *session;
@end

static VeinMic *g_mic;

static bool lid_closed(void) {
    io_service_t power = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"));
    if (!power) return false;
    id closed = CFBridgingRelease(IORegistryEntryCreateCFProperty(power, CFSTR("AppleClamshellState"), NULL, 0));
    IOObjectRelease(power);
    return [closed boolValue];
}

static AVCaptureDevice *built_in_mic(void) { return [AVCaptureDevice deviceWithUniqueID:@"BuiltInMicrophoneDevice"]; }

static AVCaptureDevice *best_mic(void) {
    AVCaptureDevice *usual = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeAudio];
    if (!lid_closed()) return built_in_mic() ?: usual;
    if (usual && ![usual isEqual:built_in_mic()]) return usual;
    AVCaptureDeviceDiscoverySession *found = [AVCaptureDeviceDiscoverySession
        discoverySessionWithDeviceTypes:@[AVCaptureDeviceTypeMicrophone, AVCaptureDeviceTypeExternal] mediaType:AVMediaTypeAudio position:AVCaptureDevicePositionUnspecified];
    for (AVCaptureDevice *mic in found.devices) if (![mic isEqual:built_in_mic()]) return mic;
    return nil;
}

@implementation VeinMic

- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)buffer fromConnection:(AVCaptureConnection *)connection {
    CMBlockBufferRef block = CMSampleBufferGetDataBuffer(buffer);
    size_t bytes = block ? CMBlockBufferGetDataLength(block) : 0;
    if (!bytes) return;
    NSMutableData *chunk = [NSMutableData dataWithLength:bytes];
    if (CMBlockBufferCopyDataBytes(block, 0, bytes, chunk.mutableBytes) != kCMBlockBufferNoErr) return;
    const float *s = chunk.bytes;
    size_t n = bytes / sizeof(float);
    float sum = 0;
    for (size_t i = 0; i < n; i++) sum += s[i] * s[i];
    atomic_store(&g_level, sqrtf(sum / (float)n));
    bool full = false;
    os_unfair_lock_lock(&g_audio_lock);
    if (g_capturing) {
        if (g_audio.length == 0) atomic_store(&g_first_sample_ms, now_ms());
        [g_audio appendData:chunk];
        full = g_audio.length >= (NSUInteger)MAX_SECONDS * RATE * sizeof(float);
        if (full) g_capturing = false;
    }
    os_unfair_lock_unlock(&g_audio_lock);
    if (full) post(EV_MIC_LOST);
}

- (void)lost:(NSNotification *)note { post(EV_MIC_LOST); }

- (BOOL)open {
    [self close];
    AVCaptureDevice *device = best_mic();
    AVCaptureDeviceInput *input = device ? [AVCaptureDeviceInput deviceInputWithDevice:device error:nil] : nil;
    AVCaptureAudioDataOutput *output = [AVCaptureAudioDataOutput new];
    AVCaptureSession *session = [AVCaptureSession new];
    if (!input || ![session canAddInput:input] || ![session canAddOutput:output]) return NO;
    output.audioSettings = @{
        AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @(RATE), AVNumberOfChannelsKey: @1,
        AVLinearPCMBitDepthKey: @32, AVLinearPCMIsFloatKey: @YES, AVLinearPCMIsBigEndianKey: @NO,
        AVLinearPCMIsNonInterleaved: @NO,
    };
    [output setSampleBufferDelegate:self queue:g_data_queue];
    [session addInput:input];
    [session addOutput:output];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(lost:) name:AVCaptureSessionRuntimeErrorNotification object:session];
    [center addObserver:self selector:@selector(lost:) name:AVCaptureDeviceWasDisconnectedNotification object:device];
    self.session = session;
    [session startRunning];
    return session.running;
}

- (void)close {
    if (!self.session) return;
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [self.session stopRunning];
    self.session = nil;
    atomic_store(&g_level, 0);
}

@end

void vein_record(void) {
    os_unfair_lock_lock(&g_audio_lock);
    g_audio = [NSMutableData dataWithCapacity:RATE * sizeof(float) * 30];
    g_capturing = true;
    atomic_store(&g_first_sample_ms, 0);
    os_unfair_lock_unlock(&g_audio_lock);
    dispatch_async(g_mic_queue, ^{ if (![g_mic open]) post(EV_MIC_LOST); });
}

uint64_t vein_first_sample_ms(void) { return atomic_load(&g_first_sample_ms); }
bool vein_mic_shut(void) { return lid_closed() && !best_mic(); }
float vein_level(void) { return atomic_load(&g_level); }
/// Esc alone, and Esc with the shortcut's own ⌘ ⌥ ⌃ ⇧, which are down while it is held.
void vein_swallow_escape(bool on) {
    static EventHotKeyRef keys[2];
    for (int i = 0; i < 2; i++) {
        UInt32 mods = i ? g_hotkey_mods : 0;
        if (on && !keys[i] && (mods || !i))
            RegisterEventHotKey(kVK_Escape, mods, (EventHotKeyID){'vein', HOTKEY_ESCAPE}, GetEventDispatcherTarget(), 0, &keys[i]);
        if (!on && keys[i]) { UnregisterEventHotKey(keys[i]); keys[i] = NULL; }
    }
}

static NSData *take_audio(void) {
    os_unfair_lock_lock(&g_audio_lock);
    NSData *data = g_audio;
    g_audio = nil;
    g_capturing = false;
    os_unfair_lock_unlock(&g_audio_lock);
    return data ?: [NSData data];
}

void vein_discard(void) {
    (void)take_audio();
    dispatch_async(g_mic_queue, ^{ [g_mic close]; });
}

#pragma mark - Other sound

/// Apps that stop and start with the Play key. Pressing it for any other app can open Music.
static NSString *const PLAYERS[] = {
    @"com.apple.WebKit.", @"com.google.Chrome", @"company.thebrowser.", @"org.mozilla.", @"com.microsoft.edgemac", @"com.brave.Browser",
    @"com.operasoftware.", @"com.vivaldi.", @"com.apple.Music", @"com.apple.podcasts", @"com.apple.TV", @"com.apple.QuickTimePlayerX",
    @"com.spotify.client", @"com.tidal.", @"com.amazon.music", @"org.videolan.vlc", @"com.colliderli.iina", @"tv.plex.",
};

static dispatch_queue_t g_quiet_queue;
static AudioObjectID g_muted, g_paused;

static UInt32 audio_value(AudioObjectID object, AudioObjectPropertySelector selector, AudioObjectPropertyScope scope) {
    AudioObjectPropertyAddress address = {selector, scope, kAudioObjectPropertyElementMain};
    UInt32 value = 0, size = sizeof value;
    return AudioObjectGetPropertyData(object, &address, 0, NULL, &size, &value) ? 0 : value;
}

static AudioObjectID speaker(void) {
    return audio_value(kAudioObjectSystemObject, kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal);
}

static bool mute(AudioObjectID device, UInt32 on) {
    AudioObjectPropertyAddress address = {kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain};
    return !AudioObjectSetPropertyData(device, &address, 0, NULL, sizeof on, &on);
}

static bool set_quiet(AudioObjectID device) {
    CFStringRef name = NULL;
    UInt32 size = sizeof name;
    AudioObjectPropertyAddress address = {kAudioDevicePropertyDeviceUID, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    if (AudioObjectGetPropertyData(device, &address, 0, NULL, &size, &name) || !name) return false;
    NSString *muted = CFBridgingRelease(name);
    NSArray *others = [NSUserDefaults.standardUserDefaults stringArrayForKey:@"muted"] ?: @[];
    [NSUserDefaults.standardUserDefaults setObject:[others arrayByAddingObject:muted] forKey:@"muted"];
    if (mute(device, 1)) return true;
    [NSUserDefaults.standardUserDefaults setObject:others forKey:@"muted"];
    return false;
}

static void undo_mutes(void) {
    NSMutableArray *left = [NSMutableArray array];
    for (NSString *muted in [NSUserDefaults.standardUserDefaults stringArrayForKey:@"muted"]) {
        CFStringRef name = (__bridge CFStringRef)muted;
        AudioObjectID device = kAudioObjectUnknown;
        UInt32 size = sizeof device;
        AudioObjectPropertyAddress address = {kAudioHardwarePropertyTranslateUIDToDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
        AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, sizeof name, &name, &size, &device);
        if (device == kAudioObjectUnknown || !mute(device, 0)) [left addObject:muted];
    }
    [NSUserDefaults.standardUserDefaults setObject:left.count ? left : nil forKey:@"muted"];
}

static void press_play(void) {
    for (int state = NX_KEYDOWN; state <= NX_KEYUP; state++) {
        NSEvent *key = [NSEvent otherEventWithType:NSEventTypeSystemDefined location:NSZeroPoint modifierFlags:state << 8 timestamp:0
            windowNumber:0 context:nil subtype:NX_SUBTYPE_AUX_CONTROL_BUTTONS data1:NX_KEYTYPE_PLAY << 16 | state << 8 data2:-1];
        CGEventPost(kCGHIDEventTap, key.CGEvent);
    }
}

/// What other apps are doing: `sound` if any plays, `player` if one of them is in `PLAYERS`. False during a call.
static bool hear_others(bool *sound, bool *player) {
    AudioObjectPropertyAddress address = {kAudioHardwarePropertyProcessObjectList, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &address, 0, NULL, &size)) return false;
    NSMutableData *list = [NSMutableData dataWithLength:size];
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, &size, list.mutableBytes)) return false;
    const AudioObjectID *apps = list.bytes;
    for (UInt32 i = 0; i < size / sizeof *apps; i++) {
        if (!audio_value(apps[i], kAudioProcessPropertyIsRunningOutput, kAudioObjectPropertyScopeGlobal)) continue;
        if ((pid_t)audio_value(apps[i], kAudioProcessPropertyPID, kAudioObjectPropertyScopeGlobal) == getpid()) continue;
        if (audio_value(apps[i], kAudioProcessPropertyIsRunningInput, kAudioObjectPropertyScopeGlobal)) return false;
        *sound = true;
        CFStringRef name = NULL;
        UInt32 name_size = sizeof name;
        address.mSelector = kAudioProcessPropertyBundleID;
        if (AudioObjectGetPropertyData(apps[i], &address, 0, NULL, &name_size, &name) || !name) continue;
        NSString *bundle = CFBridgingRelease(name);
        for (size_t p = 0; p < sizeof PLAYERS / sizeof *PLAYERS; p++) if ([bundle hasPrefix:PLAYERS[p]]) *player = true;
    }
    return true;
}

/// An app counts as playing for some ten seconds after it was paused, so the key can start it instead.
/// The mute hides that, and the second press pauses it again.
void vein_quiet(void) {
    dispatch_async(g_quiet_queue, ^{
        bool sound = false, player = false;
        if (!g_muted) undo_mutes();
        if (g_muted || g_paused || !hear_others(&sound, &player) || !sound) return;
        AudioObjectID device = speaker();
        if (!audio_value(device, kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput) && set_quiet(device)) g_muted = device;
        if (player && access_granted()) { press_play(); g_paused = device; }
    });
}

void vein_unquiet(void) {
    dispatch_sync(g_quiet_queue, ^{
        if (g_paused && g_paused == speaker()) press_play();
        if (g_muted) undo_mutes();
        g_paused = g_muted = 0;
    });
}

#pragma mark - Speech

static void *g_speech;

static void *speech_symbol(const char *name) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:@"libVeinSpeech.dylib"];
        g_speech = dlopen(path.fileSystemRepresentation, RTLD_NOW);
    });
    return g_speech ? dlsym(g_speech, name) : NULL;
}

static void keep_error(const char *symbol) {
    char *(*error)(void) = speech_symbol(symbol);
    char *why = error ? error() : NULL;
    set_text(TEXT_MODEL_ERROR, why ? @(why) : @"The speech library is missing.");
    free(why);
}

static void unload_when_idle(void) {
    uint64_t mark = ++g_use_count;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, IDLE_UNLOAD_SECONDS * NSEC_PER_SEC), g_speech_queue, ^{
        if (mark != g_use_count) return;
        void (*unload)(void) = speech_symbol("vein_speech_unload");
        if (unload) unload();
    });
}

void vein_warm(void) {
    dispatch_async(g_speech_queue, ^{
        int32_t (*load)(void) = speech_symbol("vein_speech_load");
        if (load) load();
        unload_when_idle();
    });
}

void vein_model_language(const uint8_t *code, size_t n) {
    NSString *name = string_from(code, n);
    dispatch_async(g_speech_queue, ^{
        void (*speak)(const char *) = speech_symbol("vein_speech_language");
        if (speak) speak(name.UTF8String);
    });
}

void vein_model_start(const uint8_t *id, size_t n) {
    NSString *name = string_from(id, n);
    dispatch_async(g_speech_queue, ^{
        void (*select)(const char *) = speech_symbol("vein_speech_select");
        int32_t (*load)(void) = speech_symbol("vein_speech_load");
        if (select) select(name.UTF8String);
        bool ok = load && load();
        if (!ok) keep_error("vein_speech_error");
        post(ok ? EV_MODEL_READY : EV_MODEL_FAILED);
        unload_when_idle();
    });
}

static NSData *g_folder_pass;
static NSString *g_folder_path;

void vein_model_use(const uint8_t *id, size_t n) {
    NSString *name = string_from(id, n);
    dispatch_async(g_model_queue, ^{
        int32_t (*prepare)(const char *) = speech_symbol("vein_speech_prepare");
        void (*adopt)(void) = speech_symbol("vein_speech_adopt");
        if (!prepare || !adopt || !prepare(name.UTF8String)) {
            keep_error("vein_speech_error");
            post(EV_MODEL_FAILED);
            return;
        }
        dispatch_async(g_speech_queue, ^{
            adopt();
            if ([name isEqualToString:g_folder_path]) [NSUserDefaults.standardUserDefaults setObject:g_folder_pass forKey:@"folder"];
            post(EV_MODEL_READY);
            unload_when_idle();
        });
    });
}

bool vein_model_installed(const uint8_t *id, size_t n) {
    int32_t (*installed)(const char *) = speech_symbol("vein_speech_installed");
    return installed && installed(string_from(id, n).UTF8String);
}

bool vein_model_outdated(const uint8_t *id, size_t n) {
    int32_t (*outdated)(const char *) = speech_symbol("vein_speech_outdated");
    return outdated && outdated(string_from(id, n).UTF8String);
}

bool vein_model_delete(const uint8_t *id, size_t n) {
    int32_t (*delete)(const char *) = speech_symbol("vein_speech_remove");
    if (delete && delete(string_from(id, n).UTF8String)) return true;
    keep_error("vein_speech_download_error");
    return false;
}

static void checked(int32_t result) {
    if (result != 1) keep_error("vein_speech_download_error");
    post(result == 1 ? EV_CHECKED : EV_CHECK_FAILED);
}

void vein_model_check(void) {
    void (*check)(void (*)(int32_t)) = speech_symbol("vein_speech_check");
    if (check) check(checked);
    else checked(0);
}

uint64_t vein_model_bytes(const uint8_t *id, size_t n) {
    uint64_t (*bytes)(const char *) = speech_symbol("vein_speech_bytes");
    return bytes ? bytes(string_from(id, n).UTF8String) : 0;
}

static void downloaded(int32_t result) {
    if (result == 0) keep_error("vein_speech_download_error");
    post(result == 1 ? EV_DOWNLOADED : result == 2 ? EV_DOWNLOAD_STOPPED : EV_DOWNLOAD_FAILED);
}

void vein_model_download(const uint8_t *id, size_t n) {
    void (*download)(const char *, void (*)(int32_t)) = speech_symbol("vein_speech_download");
    if (download) download(string_from(id, n).UTF8String, downloaded);
    else downloaded(0);
}

void vein_model_stop_download(void) {
    void (*stop)(void) = speech_symbol("vein_speech_stop");
    if (stop) stop();
}

void vein_choose_folder(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSOpenPanel *panel = [NSOpenPanel openPanel];
        panel.canChooseFiles = NO;
        panel.canChooseDirectories = YES;
        panel.message = @"Choose the folder that holds the model's .mlmodelc files";
        [NSApp activateIgnoringOtherApps:YES];
        [panel beginWithCompletionHandler:^(NSModalResponse response) {
            if (response != NSModalResponseOK) return;
            NSData *pass = [panel.URL bookmarkDataWithOptions:NSURLBookmarkCreationWithSecurityScope | NSURLBookmarkCreationSecurityScopeAllowOnlyReadAccess
                includingResourceValuesForKeys:nil relativeToURL:nil error:nil];
            NSString *path = panel.URL.path;
            dispatch_async(g_speech_queue, ^{
                g_folder_pass = pass;
                g_folder_path = path;
                set_text(TEXT_FOLDER, path);
                post(EV_FOLDER);
            });
        }];
    });
}

static void reopen_folder(void) {
    NSData *pass = [NSUserDefaults.standardUserDefaults dataForKey:@"folder"];
    if (pass) [[NSURL URLByResolvingBookmarkData:pass options:NSURLBookmarkResolutionWithSecurityScope relativeToURL:nil
        bookmarkDataIsStale:NULL error:nil] startAccessingSecurityScopedResource];
}

static NSString *last_audio_path(void) { return [support_dir() stringByAppendingPathComponent:@"last-recording.f32"]; }

static void transcribe(NSData *audio, NSString *words) {
    dispatch_async(g_speech_queue, ^{
        char *(*run)(const float *, long, const char *) = speech_symbol("vein_speech_transcribe");
        if (!run) { post(EV_FAILED); return; }
        char *text = run(audio.bytes, (long)(audio.length / sizeof(float)), words.UTF8String);
        if (text) {
            set_text(TEXT_HEARD, @(text));
            free(text);
            post(EV_TEXT);
        } else {
            post(EV_FAILED);
        }
        unload_when_idle();
    });
}

void vein_transcribe(const uint8_t *words, size_t n) {
    NSString *terms = string_from(words, n);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_MSEC), g_mic_queue, ^{
        NSData *audio = take_audio();
        if (audio.length < SHORTEST * sizeof(float)) {
            set_text(TEXT_HEARD, @"");
            post(EV_TEXT);
        } else {
            [audio writeToFile:last_audio_path() options:NSDataWritingAtomic error:nil];
            transcribe(audio, terms);
        }
        [g_mic close];
    });
}

bool vein_retry(const uint8_t *words, size_t n) {
    NSData *audio = [NSData dataWithContentsOfFile:last_audio_path()];
    if (!audio.length) return false;
    transcribe(audio, string_from(words, n));
    return true;
}

@class VeinText;
static VeinText *g_pasting;
static NSMutableArray<NSData *> *g_files;

static NSData *read_audio(NSURL *url, NSString **why) {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    NSArray *tracks = [asset tracksWithMediaType:AVMediaTypeAudio];
    double seconds = CMTimeGetSeconds(asset.duration);
#pragma clang diagnostic pop
    *why = @"Can't read sound from that file";
    if (!tracks.count || isnan(seconds)) return nil;
    if (seconds > MAX_FILE_SECONDS) { *why = @"That file is over 2 hours"; return nil; }
    AVAssetReader *reader = [AVAssetReader assetReaderWithAsset:asset error:nil];
    AVAssetReaderAudioMixOutput *output = [AVAssetReaderAudioMixOutput assetReaderAudioMixOutputWithAudioTracks:tracks audioSettings:@{
        AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @(RATE), AVNumberOfChannelsKey: @1,
        AVLinearPCMBitDepthKey: @32, AVLinearPCMIsFloatKey: @YES, AVLinearPCMIsBigEndianKey: @NO,
        AVLinearPCMIsNonInterleaved: @NO,
    }];
    if (!reader || ![reader canAddOutput:output]) return nil;
    [reader addOutput:output];
    if (![reader startReading]) return nil;
    NSMutableData *audio = [NSMutableData data];
    CMSampleBufferRef part;
    while ((part = [output copyNextSampleBuffer])) {
        CMBlockBufferRef block = CMSampleBufferGetDataBuffer(part);
        size_t size = block ? CMBlockBufferGetDataLength(block) : 0, at = audio.length;
        audio.length += size;
        if (size) CMBlockBufferCopyDataBytes(block, 0, size, (char *)audio.mutableBytes + at);
        CFRelease(part);
    }
    return reader.status == AVAssetReaderStatusCompleted && audio.length >= SHORTEST * sizeof(float) ? audio : nil;
}

void vein_choose_file(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSOpenPanel *panel = [NSOpenPanel openPanel];
        panel.allowedContentTypes = @[UTTypeAudiovisualContent];
        panel.message = @"Choose a recording or video to turn into text";
        [NSApp activateIgnoringOtherApps:YES];
        [panel beginWithCompletionHandler:^(NSModalResponse response) {
            if (response != NSModalResponseOK) return;
            NSURL *url = panel.URL;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                NSString *why = nil;
                NSData *audio = read_audio(url, &why);
                if (!audio) { set_text(TEXT_FILE_ERROR, why); post(EV_FILE_FAILED); return; }
                @synchronized (g_files) {
                    [g_files addObject:audio];
                    post_at(EV_FILE, audio.length / sizeof(float) * 1000 / RATE);
                }
            });
        }];
    });
}

void vein_transcribe_file(const uint8_t *words, size_t n) {
    NSData *audio = nil;
    @synchronized (g_files) {
        audio = g_files.firstObject;
        if (audio) [g_files removeObjectAtIndex:0];
    }
    NSString *hints = string_from(words, n);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, g_pasting ? 800 * NSEC_PER_MSEC : 0), dispatch_get_main_queue(), ^{
        transcribe(audio, hints);
    });
}

size_t vein_text(uint32_t slot, uint8_t *out, size_t cap) {
    os_unfair_lock_lock(&g_text_lock);
    if (slot == TEXT_ACTION) {
        g_text[slot] = g_actions.firstObject;
        if (g_actions.count) [g_actions removeObjectAtIndex:0];
    }
    NSData *d = [g_text[slot] dataUsingEncoding:NSUTF8StringEncoding];
    os_unfair_lock_unlock(&g_text_lock);
    if (d.length <= cap) memcpy(out, d.bytes, d.length);
    return d.length;
}

#pragma mark - Window

static void picked(const char *action) {
    os_unfair_lock_lock(&g_text_lock);
    [g_actions addObject:@(action)];
    os_unfair_lock_unlock(&g_text_lock);
    post(EV_ACTION);
}

void vein_window(const uint8_t *json, size_t n, bool front) {
    void (*show)(const char *, bool) = speech_symbol("vein_ui_window");
    if (show) show(string_from(json, n).UTF8String, front);
}

#pragma mark - Paste

static NSArray<NSPasteboardItem *> *copy_items(NSPasteboard *board) {
    NSMutableArray *saved = [NSMutableArray array];
    for (NSPasteboardItem *item in board.pasteboardItems) {
        NSPasteboardItem *copy = [NSPasteboardItem new];
        for (NSPasteboardType type in item.types) {
            NSData *data = [item dataForType:type];
            if (data) [copy setData:data forType:type];
        }
        [saved addObject:copy];
    }
    return saved;
}

void vein_copy(const uint8_t *text, size_t n) {
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    [board clearContents];
    [board setString:string_from(text, n) forType:NSPasteboardTypeString];
}

@interface VeinText : NSObject <NSPasteboardItemDataProvider>
@property NSString *text;
@property BOOL taken;
@end

@implementation VeinText
- (void)pasteboard:(NSPasteboard *)board item:(NSPasteboardItem *)item provideDataForType:(NSPasteboardType)type {
    self.taken = YES;
    [item setString:self.text forType:type];
}
@end

static NSArray<NSPasteboardItem *> *g_saved;
static NSInteger g_stamp;

/// Puts back what the user had copied, or leaves the text there if nothing took it.
void vein_paste_done(void) {
    VeinText *mine = g_pasting;
    NSArray *saved = g_saved;
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    g_pasting = nil;
    g_saved = nil;
    if (!mine || board.changeCount != g_stamp) return;
    [board clearContents];
    if (mine.taken) {
        if (saved.count) [board writeObjects:saved];
    } else {
        [board setString:mine.text forType:NSPasteboardTypeString];
        post(EV_NOT_PASTED);
    }
}

bool vein_paste(const uint8_t *text, size_t n) {
    if (!access_granted()) { vein_copy(text, n); return false; }
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    if (!g_pasting || board.changeCount != g_stamp) g_saved = copy_items(board);
    VeinText *mine = [VeinText new];
    mine.text = string_from(text, n);
    NSPasteboardItem *item = [NSPasteboardItem new];
    [item setDataProvider:mine forTypes:@[NSPasteboardTypeString]];
    [item setString:@"" forType:@"org.nspasteboard.TransientType"];
    [board clearContents];
    [board writeObjects:@[item]];
    g_pasting = mine;
    g_stamp = board.changeCount;
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStatePrivate);
    for (int down = 1; down >= 0; down--) {
        CGEventRef key = CGEventCreateKeyboardEvent(source, kVK_ANSI_V, down);
        CGEventSetFlags(key, kCGEventFlagMaskCommand);
        CGEventPost(kCGSessionEventTap, key);
        CFRelease(key);
    }
    CFRelease(source);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 700 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (g_pasting == mine) vein_paste_done();
    });
    return true;
}

#pragma mark - Menu bar

@interface VeinMenu : NSObject <NSMenuDelegate>
@property NSStatusItem *item;
@property NSMenuItem *login, *access;
@end

static VeinMenu *g_menu;

@implementation VeinMenu

- (NSMenuItem *)add:(NSString *)title event:(int)event {
    NSMenuItem *row = [self.item.menu addItemWithTitle:title action:@selector(pick:) keyEquivalent:@""];
    row.target = self;
    row.tag = event;
    return row;
}

- (void)build {
    self.item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    NSImage *icon = [NSImage imageWithSystemSymbolName:@"drop.fill" accessibilityDescription:@"Vein"];
    icon.template = YES;
    self.item.button.image = icon;
    self.item.menu = [NSMenu new];
    self.item.menu.delegate = self;
    self.access = [self add:@"Allow paste…" event:EV_MENU_ACCESS];
    [self add:@"History" event:EV_MENU_HISTORY];
    [self add:@"Settings…" event:EV_MENU_SETTINGS];
    [self add:@"Edit dictionary" event:EV_MENU_DICTIONARY];
    [self add:@"Retry last recording" event:EV_MENU_RETRY];
    [self add:@"Transcribe a file…" event:EV_MENU_FILE];
    [self.item.menu addItem:NSMenuItem.separatorItem];
    self.login = [self.item.menu addItemWithTitle:@"Start at login" action:@selector(toggleLogin) keyEquivalent:@""];
    self.login.target = self;
    [self add:@"Quit Vein" event:EV_MENU_QUIT];
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    self.access.hidden = access_granted();
    self.login.state = SMAppService.mainAppService.status == SMAppServiceStatusEnabled ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)lookChanged { post(EV_LOOK); }

- (void)pick:(NSMenuItem *)row { post((uint32_t)row.tag); }

- (void)toggleLogin {
    SMAppService *app = SMAppService.mainAppService;
    if (app.status == SMAppServiceStatusEnabled) [app unregisterAndReturnError:nil];
    else [app registerAndReturnError:nil];
}

@end

#pragma mark - Start

int32_t vein_start(void) {
    [NSUserDefaults.standardUserDefaults setObject:@"WhenScrolling" forKey:@"AppleShowScrollBars"];
    pipe(g_pipe);
    fcntl(g_pipe[0], F_SETFL, O_NONBLOCK);
    fcntl(g_pipe[1], F_SETFL, O_NONBLOCK);
    dispatch_queue_attr_t high = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0);
    g_mic_queue = dispatch_queue_create("vein.mic", high);
    g_key_queue = dispatch_queue_create("vein.key", high);
    g_data_queue = dispatch_queue_create("vein.mic.data", high);
    g_speech_queue = dispatch_queue_create("vein.speech", high);
    g_model_queue = dispatch_queue_create("vein.model", DISPATCH_QUEUE_SERIAL);
    g_quiet_queue = dispatch_queue_create("vein.quiet", high);
    undo_mutes();
    g_mic = [VeinMic new];
    g_actions = [NSMutableArray array];
    g_files = [NSMutableArray array];
    void (*ui)(void (*)(const char *)) = speech_symbol("vein_ui_start");
    if (ui) ui(picked);
    reopen_folder();
    dispatch_async(dispatch_get_main_queue(), ^{
        watch_keys();
        g_menu = [VeinMenu new];
        [g_menu build];
        [NSDistributedNotificationCenter.defaultCenter addObserver:g_menu selector:@selector(lookChanged)
            name:@"AppleInterfaceThemeChangedNotification" object:nil];
    });
    return g_pipe[0];
}

uint32_t vein_next_event(uint64_t *ms) {
    Event e;
    if (read(g_pipe[0], &e, sizeof e) != sizeof e) return 0;
    *ms = e.ms;
    return e.kind;
}

bool vein_dark(void) {
    return [[NSUserDefaults.standardUserDefaults stringForKey:@"AppleInterfaceStyle"] isEqualToString:@"Dark"];
}

bool vein_access(void) { return access_granted(); }

void vein_request_access(void) {
    CGRequestPostEventAccess();
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}

uint32_t vein_mic_access(void) {
    AVAuthorizationStatus status = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
    return status == AVAuthorizationStatusAuthorized ? 1 : status == AVAuthorizationStatusNotDetermined ? 2 : 0;
}

void vein_ask_mic(void) {
    [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL ok) {}];
}

void vein_open_mic_settings(void) {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"]];
}

void vein_screen(float *x, float *y, float *w, float *h) {
    NSScreen *screen = NSScreen.mainScreen;
    for (NSScreen *s in NSScreen.screens) if (NSPointInRect(NSEvent.mouseLocation, s.frame)) screen = s;
    NSRect f = screen.visibleFrame;
    *x = (float)f.origin.x; *y = (float)f.origin.y; *w = (float)f.size.width; *h = (float)f.size.height;
}

// When a full-screen Space closes, macOS leaves a hidden window on the desktop only, and setting the same behaviour again does nothing.
void vein_free_pill(void) {
    for (NSWindow *w in NSApp.windows) {
        NSWindowCollectionBehavior all = w.collectionBehavior;
        if (w.visible || !(all & NSWindowCollectionBehaviorCanJoinAllSpaces) || ![w.title isEqualToString:@"Vein"]) continue;
        w.collectionBehavior = NSWindowCollectionBehaviorDefault;
        [CATransaction flush];
        w.collectionBehavior = all;
    }
}

void vein_sound(uint32_t which) {
    NSSound *sound = [NSSound soundNamed:which == 0 ? @"start" : which == 1 ? @"stop" : @"fail"];
    sound.volume = 0.25;
    [sound stop];
    [sound play];
}

void vein_open_path(const uint8_t *path, size_t n) {
    [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:string_from(path, n)]];
}
